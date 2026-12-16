#!/usr/bin/env bats
# Guards the CI/CD files and the version bookkeeping that a release
# depends on.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	WF="$REPO_DIR/.github/workflows"
	SPEC="$REPO_DIR/tech.md"
}

# list_actions - the action of every `uses:` key. Anchored at the start of
# the line: "statuses: write" also contains the text "uses: write".
list_actions() {
	sed -nE 's/^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]+([^ ]+).*/\2/p' "$WF"/*.yml
}

@test "every workflow is valid YAML and sets explicit permissions" {
	for f in "$WF"/*.yml; do
		python3 -c "import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); assert 'jobs' in d" "$f"
		grep -q '^permissions:' "$f"
	done
}

@test "no workflow uses pull_request_target or untrusted event text in run steps" {
	if grep -q 'pull_request_target' "$WF"/*.yml; then false; fi
	! grep -nE 'run:.*\$\{\{ *github\.(head_ref|event\.(issue|pull_request|comment))' "$WF"/*.yml
}

@test "every third-party action is pinned to a version, not a branch" {
	run list_actions
	[ "$status" -eq 0 ]
	while read -r action; do
		[[ "$action" == *@* ]]
		[[ "${action##*@}" != "main" && "${action##*@}" != "master" ]]
	done <<<"$output"
}

@test "the CI gate and the release gate run the same script" {
	grep -q 'bash scripts/gate.sh' "$WF/ci.yml"
	grep -q 'bash scripts/gate.sh' "$WF/release.yml"
}

@test "the release tag check compares with the version in lib/common.sh" {
	grep -q 'DPISTACK_VERSION' "$WF/release.yml"
	grep -qE '^DPISTACK_VERSION="[0-9]+\.[0-9]+\.[0-9]+"$' "$REPO_DIR/lib/common.sh"
}

@test "the program version in the specification is the one in the code" {
	code="$(sed -n 's/^DPISTACK_VERSION="\(.*\)"$/\1/p' "$REPO_DIR/lib/common.sh")"
	doc="$(sed -n 's/.*Program version: v\([0-9.]*\)\*\*.*/\1/p' "$SPEC" | head -1)"
	[ -n "$code" ]
	[ "$code" = "$doc" ]
}

@test "every action is pinned to a full commit SHA, not a movable tag" {
	run list_actions
	[ "$status" -eq 0 ]
	while read -r action; do
		[[ "${action##*@}" =~ ^[0-9a-f]{40}$ ]] || {
			echo "not pinned by SHA: $action"
			return 1
		}
	done <<<"$output"
}

@test "no workflow pipes a download into a shell" {
	if grep -nE '(curl|wget)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba)?sh' "$WF"/*.yml; then false; fi
	! grep -nE 'bash <\((curl|wget)' "$WF"/*.yml
}

@test "a release tag must be on main" {
	grep -q 'merge-base --is-ancestor' "$WF/release.yml"
}

@test "files the release archive copies exist" {
	for f in README.md LICENSE dpistack.conf.example install.sh lib templates bin tests/data; do
		[ -e "$REPO_DIR/$f" ]
	done
}

@test "the release publishes the single-file installer and the panel binaries with checksums" {
	grep -q 'cp dpistack-install.sh dist/' "$WF/release.yml"
	grep -q 'dist/dpistack-install.sh ' "$WF/release.yml"
	grep -q 'dpistack-install.sh.sha256' "$WF/release.yml"
	[ -f "$REPO_DIR/dpistack-install.sh" ]
}

@test "the gate runs the panel screen tests with node" {
	grep -q 'node --test' "$REPO_DIR/scripts/gate.sh"
	[ -f "$REPO_DIR/panel/web/test/mode.test.mjs" ]
}

@test "the gate runs as root in every workflow: the installer refuses to run otherwise" {
	run grep -n 'scripts/gate.sh' "$WF"/ci.yml "$WF"/release.yml
	[ "$status" -eq 0 ]
	while IFS= read -r line; do
		[[ "$line" == *"sudo -E env"* ]] || {
			echo "gate not run through sudo: $line"
			return 1
		}
	done <<<"$output"
}

@test "gitleaks runs as a binary pinned by SHA-256, not through gitleaks-action" {
	run grep -c 'gitleaks/gitleaks-action' "$WF/security.yml"
	[ "$output" = "0" ]
	grep -qE 'GITLEAKS_SHA256: [0-9a-f]{64}$' "$WF/security.yml"
	grep -q 'sha256sum -c' "$WF/security.yml"
}

@test "dpistack.conf.example matches the section 4.3 key table and lib/schema.sh defaults" {
	run bash "$REPO_DIR/scripts/check-conf-example.sh"
	[ "$status" -eq 0 ]
}

@test "the conf example check catches a key missing from the example" {
	work="$(mktemp -d)"
	mkdir -p "$work/scripts" "$work/lib"
	cp "$REPO_DIR/scripts/check-conf-example.sh" "$work/scripts/"
	cp "$REPO_DIR/lib/schema.sh" "$work/lib/"
	cp "$SPEC" "$work/"
	grep -v '^EVE_KEEP=' "$REPO_DIR/dpistack.conf.example" >"$work/dpistack.conf.example"
	run bash "$work/scripts/check-conf-example.sh"
	rm -rf "$work"
	[ "$status" -eq 1 ]
	[[ "$output" == *"EVE_KEEP"* ]]
}

@test "the conf example check catches a default that differs from the schema" {
	work="$(mktemp -d)"
	mkdir -p "$work/scripts" "$work/lib"
	cp "$REPO_DIR/scripts/check-conf-example.sh" "$work/scripts/"
	cp "$REPO_DIR/lib/schema.sh" "$work/lib/"
	cp "$SPEC" "$work/"
	sed 's/^PANEL_PORT=.*/PANEL_PORT=9999/' "$REPO_DIR/dpistack.conf.example" >"$work/dpistack.conf.example"
	run bash "$work/scripts/check-conf-example.sh"
	rm -rf "$work"
	[ "$status" -eq 1 ]
	[[ "$output" == *"default differs for PANEL_PORT"* ]]
}

@test "README covers what README and LICENSE requires" {
	for needle in "Topology limit" "Threat model" "Quick install" "dpistack.conf" "reconfigure" "dpistack" "scrape_configs" "VictoriaMetrics" "vmagent" "Prometheus"; do
		grep -q "$needle" "$REPO_DIR/README.md" || {
			echo "README lacks: $needle"
			return 1
		}
	done
}

@test "every local link in README points to an existing file" {
	while IFS= read -r target; do
		[ -e "$REPO_DIR/$target" ] || {
			echo "broken link: $target"
			return 1
		}
	done < <(grep -oE '\]\([^)#:]+\)' "$REPO_DIR/README.md" | sed -E 's/^\]\((.*)\)$/\1/')
}

@test "no test has a bare '! command' before its last line: bats ignores it there (R138)" {
	local bad
	bad=$(awk '
		/^@test/ { intest = 1; pending = ""; next }
		intest && /^}/ { intest = 0; pending = ""; next }
		intest {
			if ($0 ~ /^[ \t]*(#|$)/) next
			if (pending != "") { print FILENAME ":" pend_line ": " pending; pending = "" }
			if ($0 ~ /^\t! /) { pending = $0; pend_line = FNR }
		}' "$REPO_DIR"/tests/*.bats)
	[ -z "$bad" ] || {
		echo "$bad" >&2
		false
	}
}

@test "every bats file is in exactly one of the four shards, and the shards are close in size" {
	local k all
	all=$(for k in 1 2 3 4; do bash "$REPO_DIR/scripts/bats-shard.sh" "$k" 4; done | sort)
	[ "$(wc -l <<<"$all")" -eq "$(ls "$REPO_DIR"/tests/*.bats | wc -l)" ]
	[ -z "$(uniq -d <<<"$all")" ]
	local min=999999999 max=0 size
	for k in 1 2 3 4; do
		size=$(bash "$REPO_DIR/scripts/bats-shard.sh" "$k" 4 | xargs wc -c | tail -1 | awk '{print $1}')
		((size < min)) && min=$size
		((size > max)) && max=$size
	done
	# the largest shard is less than a fifth bigger than the smallest
	((max * 5 < min * 6))
}

@test "the shard script refuses a shard outside 1..N" {
	run bash "$REPO_DIR/scripts/bats-shard.sh" 0 4
	[ "$status" -eq 2 ]
	run bash "$REPO_DIR/scripts/bats-shard.sh" 5 4
	[ "$status" -eq 2 ]
	run bash "$REPO_DIR/scripts/bats-shard.sh" x 4
	[ "$status" -eq 2 ]
}

@test "gate.sh takes --no-bats and --bats-shard I/N and refuses anything else" {
	run bash "$REPO_DIR/scripts/gate.sh" --nonsense
	[ "$status" -eq 2 ]
	run bash "$REPO_DIR/scripts/gate.sh" --bats-shard 1
	[ "$status" -eq 2 ]
	grep -q -- '--no-bats' "$REPO_DIR/scripts/gate.sh"
	grep -q -- '--bats-shard' "$REPO_DIR/scripts/gate.sh"
}

@test "the check the branch protection asks for keeps its name and waits for every shard" {
	grep -q 'name: gate (ubuntu-24.04)' "$WF/ci.yml"
	grep -Eq 'needs: \[bats, checks\]' "$WF/ci.yml"
	grep -Eq 'needs: \[bats, checks\]' "$WF/release.yml"
	grep -q 'shard: \[1, 2, 3, 4\]' "$WF/ci.yml"
	grep -q 'shard: \[1, 2, 3, 4\]' "$WF/release.yml"
	# the number of shards in the matrix is the number the script is asked for
	grep -q '"${{ matrix.shard }}/4"' "$WF/ci.yml"
	grep -q '"${{ matrix.shard }}/4"' "$WF/release.yml"
	# the release is published only after the gate
	grep -Eq 'needs: gate' "$WF/release.yml"
}

# fake_tool <name> <output> - a tool on a private PATH that prints its version
fake_tool() {
	mkdir -p "$BATS_TEST_TMPDIR/bin"
	printf '#!/usr/bin/env bash\necho "%s"\n' "$2" >"$BATS_TEST_TMPDIR/bin/$1"
	chmod +x "$BATS_TEST_TMPDIR/bin/$1"
}

@test "dev-tools --check passes with the versions of the CI and names a tool that differs or is missing" {
	fake_tool shellcheck $'ShellCheck - shell script analysis tool\nversion: 0.9.0\nlicense: GNU General Public License, version 3'
	fake_tool shfmt "v3.8.0"
	PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin" run bash "$REPO_DIR/scripts/dev-tools.sh" --check
	[ "$status" -eq 0 ]
	[[ "$output" == *"ok: shellcheck 0.9.0"* && "$output" == *"ok: shfmt 3.8.0"* ]]
	fake_tool shellcheck $'ShellCheck\nversion: 0.11.0'
	PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin" run bash "$REPO_DIR/scripts/dev-tools.sh"
	[ "$status" -eq 1 ]
	[[ "$output" == *"different: shellcheck is 0.11.0, the CI uses 0.9.0"* ]]
	rm "$BATS_TEST_TMPDIR/bin/shfmt"
	mkdir -p "$BATS_TEST_TMPDIR/empty"
	PATH="$BATS_TEST_TMPDIR/empty:/nonexistent" run /bin/bash "$REPO_DIR/scripts/dev-tools.sh" --check
	[ "$status" -eq 1 ]
	[[ "$output" == *"missing: shfmt (the CI uses 3.8.0)"* ]]
}

@test "the versions that dev-tools names are the ones of the Ubuntu 24.04 runner packages, and it refuses an unknown option" {
	run bash "$REPO_DIR/scripts/dev-tools.sh" --nonsense
	[ "$status" -eq 2 ]
	grep -q 'ubuntu-24.04' "$WF/ci.yml"
	grep -q 'scripts/ci-install.sh bats shellcheck shfmt' "$WF/ci.yml"
}

@test "workflow tools use only Ubuntu sources and a failed refresh stops installation" {
	mkdir -p "$BATS_TEST_TMPDIR/bin"
	cat >"$BATS_TEST_TMPDIR/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "$*"
exit "${APT_RC:-0}"
STUB
	chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
	export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
	run bash "$REPO_DIR/scripts/ci-install.sh" bats jq
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 2 ]
	for call in "${lines[@]}"; do
		[[ "$call" == "apt-get "*"-o Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources "* ]]
		[[ "$call" == *"-o Dir::Etc::sourceparts=- "* ]]
	done
	[[ "${lines[0]}" == *" update "* ]]
	[[ "${lines[1]}" == *" install -y bats jq" ]]
	APT_RC=100 run bash "$REPO_DIR/scripts/ci-install.sh" bats jq
	[ "$status" -eq 100 ]
	[ "${#lines[@]}" -eq 1 ]
}

@test "the ui check is in the CI, not in the gate, and its scripts are in order" {
	grep -q 'name: ui (headless screenshots)' "$WF/ci.yml"
	grep -q 'scripts/ui-check/run.sh' "$WF/ci.yml"
	# informational: the gate does not wait for it
	run grep -E 'needs: \[.*ui' "$WF/ci.yml"
	[ "$status" -ne 0 ]
	bash -n "$REPO_DIR/scripts/ui-check/run.sh"
	[ -f "$REPO_DIR/scripts/ui-check/package-lock.json" ]
	# the browser and the driver are pinned to an exact version
	grep -q '"@sparticuz/chromium": "[0-9]' "$REPO_DIR/scripts/ui-check/package.json"
	grep -q '"puppeteer-core": "[0-9]' "$REPO_DIR/scripts/ui-check/package.json"
	if command -v node >/dev/null 2>&1; then node --check "$REPO_DIR/scripts/ui-check/check.mjs"; fi
}

@test "the upgrade from the last release runs in the CI, not in the gate, and the test skips without a tag" {
	grep -q 'name: upgrade (from the last release)' "$WF/ci.yml"
	grep -q 'tests/upgrade_from_release.bats' "$WF/ci.yml"
	run grep -E 'needs: \[.*upgrade' "$WF/ci.yml"
	[ "$status" -ne 0 ]
	grep -q 'skip "set DPISTACK_UPGRADE_FROM' "$REPO_DIR/tests/upgrade_from_release.bats"
}
