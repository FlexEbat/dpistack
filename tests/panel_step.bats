#!/usr/bin/env bats
# Covers the user and sudoers part of the panel step: user and sudoers rule.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	# Own scratch dir: BATS_TEST_TMPDIR does not exist before bats 1.4
	# (Ubuntu 22.04 has 1.2.1), and a shared one leaks files between tests.
	WORK="$(mktemp -d)"
	mkdir -p "$DPISTACK_ROOT/etc"
	cat >"$DPISTACK_ROOT/etc/os-release" <<'EOF_OS'
ID=ubuntu
ID_LIKE=debian
EOF_OS
	PATH="$REPO_DIR/tests/mocks:$PATH"
	export PATH
	MOCK_IP_EXISTING_IFACES="enp2s0"
	export MOCK_IP_EXISTING_IFACES
	MOCK_CALLS_LOG="$(mktemp)"
	export MOCK_CALLS_LOG
	SUDOERS="$DPISTACK_ROOT/etc/sudoers.d/dpistack"
}

teardown() {
	rm -rf "$DPISTACK_ROOT" "$WORK"
	rm -f "$MOCK_CALLS_LOG"
}

install_base() {
	bash "$REPO_DIR/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no "$@"
}

@test "sudoers rule names only dpistack, mode 0440, checked by visudo" {
	run install_base
	[ "$status" -eq 0 ]
	[ "$(grep -v '^#' "$SUDOERS")" = "dpistack ALL=(root) NOPASSWD: $DPISTACK_ROOT/usr/local/sbin/dpistack" ]
	[ "$(stat -c %a "$SUDOERS")" = "440" ]
	grep -q "^visudo -cf " "$MOCK_CALLS_LOG"
}

@test "a rejected sudoers file is not written and the install stops with code 1" {
	# A failing visudo only for this test; the other mocks stay healthy.
	bad_bin="$(mktemp -d)"
	printf '#!/usr/bin/env bash\necho "visudo: parse error" >&2\nexit 1\n' >"$bad_bin/visudo"
	chmod +x "$bad_bin/visudo"
	PATH="$bad_bin:$PATH" run install_base
	rm -rf "$bad_bin"
	[ "$status" -eq 1 ]
	[ ! -e "$SUDOERS" ]
}

@test "second run reports panel unchanged; hand-edited sudoers needs --force" {
	run install_base
	[ "$status" -eq 0 ]
	run bash "$REPO_DIR/install.sh" status --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[[ "$output" == *"panel: ok"* ]]

	echo "# hand edit" >>"$SUDOERS"
	run install_base
	[ "$status" -eq 0 ]
	grep -q "hand edit" "$SUDOERS"
}

@test "dry-run writes no sudoers file and calls no useradd" {
	run bash "$REPO_DIR/install.sh" install -y --dry-run \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[ "$status" -eq 0 ]
	[ ! -e "$SUDOERS" ]
	run grep -c "^useradd\|^visudo" "$MOCK_CALLS_LOG"
	[ "$output" = "0" ]
}

@test "install -y writes the panel password as argon2id, 0640, group set once the user exists" {
	run install_base
	[ "$status" -eq 0 ]
	auth="$DPISTACK_ROOT/etc/dpistack/panel.auth"
	[[ "$(cat "$auth")" == '$argon2id$'* ]]
	[ "$(stat -c %a "$auth")" = "640" ]
	grep -q "^chown root:dpistack $auth" "$MOCK_CALLS_LOG"

	# A second run keeps the existing hash.
	before="$(cat "$auth")"
	run install_base
	[ "$(cat "$auth")" = "$before" ]
}

# installer_copy <dir> - a copy of the installer that can hold a ready
# dpistack-panel next to install.sh without touching the repository.
installer_copy() {
	mkdir -p "$1"
	(cd "$REPO_DIR" && cp -a --parents install.sh lib templates bin tests/data panel "$1")
}

unit_file() {
	echo "$DPISTACK_ROOT/etc/systemd/system/dpistack-panel.service"
}

@test "criterion 1: install builds the panel, writes the unit and starts it" {
	run install_base
	[ "$status" -eq 0 ]
	[ -x "$DPISTACK_ROOT/usr/local/bin/dpistack-panel" ]
	grep -q "^go build .* -o .* ./cmd/panel" "$MOCK_CALLS_LOG"
	ver=$(sed -n 's/^DPISTACK_VERSION="\(.*\)"/\1/p' "$REPO_DIR/lib/common.sh")
	grep -qx "ExecStart=$DPISTACK_ROOT/usr/local/bin/dpistack-panel -addr 127.0.0.1:9800 -access localhost -auth-file $DPISTACK_ROOT/etc/dpistack/panel.auth -users-file $DPISTACK_ROOT/etc/dpistack/users.json -health-file $DPISTACK_ROOT/var/lib/dpistack/health.json -ctl $DPISTACK_ROOT/usr/local/sbin/dpistack -metrics-file $DPISTACK_ROOT/var/lib/dpistack/metrics.json -audit-file $DPISTACK_ROOT/var/lib/dpistack/audit/audit.jsonl -backups-dir $DPISTACK_ROOT/var/lib/dpistack/archives -version $ver -tls-cert $DPISTACK_ROOT/etc/dpistack/tls/panel.crt -tls-key $DPISTACK_ROOT/etc/dpistack/tls/panel.key -eve-file $DPISTACK_ROOT/var/log/suricata/eve.json -traffic-file $DPISTACK_ROOT/var/lib/dpistack/traffic/traffic.json -flow-store-dir $DPISTACK_ROOT/var/lib/dpistack/flow-store -flow-store-days 30d -flow-store-max 10GB -prefs-file $DPISTACK_ROOT/var/lib/dpistack/prefs/prefs.json -geoip-dir $DPISTACK_ROOT/var/lib/dpistack/geoip -geoip-show full -tests-file $DPISTACK_ROOT/var/lib/dpistack/tests-last.json -events-file $DPISTACK_ROOT/var/lib/dpistack/events.jsonl -metrics-token-file $DPISTACK_ROOT/etc/dpistack/metrics.token -rules-file $DPISTACK_ROOT/var/lib/suricata/rules/suricata.rules -disk-paths $DPISTACK_ROOT/var/log/suricata,$DPISTACK_ROOT/var/lib/evebox" "$(unit_file)"
	grep -q "^systemctl enable --now dpistack-panel.service" "$MOCK_CALLS_LOG"
}

@test "metrics.json is created for the panel user and an existing history is kept" {
	run install_base
	[ "$status" -eq 0 ]
	mfile="$DPISTACK_ROOT/var/lib/dpistack/metrics.json"
	[ -f "$mfile" ]
	[ "$(stat -c %a "$mfile")" = "640" ]
	grep -q "^chown dpistack:dpistack $mfile" "$MOCK_CALLS_LOG"
	echo '{"version":1}' >"$mfile"
	run install_base --force
	[ "$status" -eq 0 ]
	grep -q '"version":1' "$mfile"
}

@test "the panel unit gets the metrics file, and nothing else in the state directory is handed over" {
	run install_base
	[ "$status" -eq 0 ]
	grep -q -- "-metrics-file $DPISTACK_ROOT/var/lib/dpistack/metrics.json" "$(unit_file)"
	if grep -E "^chown .*dpistack:dpistack .*/var/lib/dpistack/?( |$)" "$MOCK_CALLS_LOG"; then false; fi
	! grep -E "^chown .*dpistack:dpistack .*(health.json|/state|backups|staging)" "$MOCK_CALLS_LOG"
}

token_of() { grep '^METRICS_TOKEN=' "$DPISTACK_ROOT/etc/dpistack/secrets.conf" | cut -d= -f2-; }

@test "the token reaches the panel through a 0640 root:dpistack file, never through a flag, the unit or dpistack.conf" {
	run install_base
	[ "$status" -eq 0 ]
	tfile="$DPISTACK_ROOT/etc/dpistack/metrics.token"
	token=$(token_of)
	[ "${#token}" -eq 64 ]
	[ "$(cat "$tfile")" = "$token" ]
	[ "$(stat -c %a "$tfile")" = "640" ]
	grep -q "^chown root:dpistack $tfile" "$MOCK_CALLS_LOG"
	grep -q -- "-metrics-token-file $tfile" "$(unit_file)"
	! grep -rq "$token" "$(unit_file)" "$DPISTACK_ROOT/etc/dpistack/dpistack.conf" "$MOCK_CALLS_LOG"
}

@test "the report shows the token with a ready scrape_config entry, once" {
	run install_base
	[ "$status" -eq 0 ]
	token=$(token_of)
	[[ "$output" == *"METRICS_TOKEN created for GET /metrics"*"$token"* ]]
	[[ "$output" == *"job_name: dpistack"* ]]
	[[ "$output" == *"credentials: $token"* ]]
	[[ "$output" == *"targets: ['127.0.0.1:9800']"* ]]
	[[ "$output" == *"scheme: http"* ]]
	# A second run has no new token and shows none.
	run install_base
	[ "$status" -eq 0 ]
	[[ "$output" != *"$token"* ]]
	[[ "$output" != *"job_name: dpistack"* ]]
}

@test "a dry run neither writes nor prints the token" {
	run bash "$REPO_DIR/install.sh" install -y --dry-run --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[ "$status" -eq 0 ]
	[ ! -e "$DPISTACK_ROOT/etc/dpistack/metrics.token" ]
	[ ! -e "$DPISTACK_ROOT/etc/dpistack/secrets.conf" ]
	if echo "$output" | grep -Eq '[0-9a-f]{64}'; then false; fi
	[[ "$output" != *"METRICS_TOKEN created"* ]]
	[[ "$output" != *"credentials:"* ]]
}

@test "METRICS_EXPORT=no leaves no token file and no flags, and the panel unit says so" {
	run install_base --set METRICS_EXPORT=no
	[ "$status" -eq 0 ]
	[ ! -e "$DPISTACK_ROOT/etc/dpistack/metrics.token" ]
	if grep -q -- "-metrics-token-file\|-rules-file\|-disk-paths" "$(unit_file)"; then false; fi
	# The screens of tests and alerts do not depend on /metrics.
	grep -q -- "-tests-file $DPISTACK_ROOT/var/lib/dpistack/tests-last.json -events-file $DPISTACK_ROOT/var/lib/dpistack/events.jsonl" "$(unit_file)"
	[[ "$output" != *"job_name: dpistack"* ]]
}

@test "reconfigure turns /metrics on and off, and shows the new token once" {
	run install_base --set METRICS_EXPORT=no
	[ "$status" -eq 0 ]
	run bash "$REPO_DIR/install.sh" reconfigure -y --set METRICS_EXPORT=yes
	[ "$status" -eq 0 ]
	token=$(token_of)
	[ "$(cat "$DPISTACK_ROOT/etc/dpistack/metrics.token")" = "$token" ]
	grep -q -- "-metrics-token-file" "$(unit_file)"
	[[ "$output" == *"credentials: $token"* ]]
	run bash "$REPO_DIR/install.sh" reconfigure -y --set METRICS_EXPORT=no
	[ "$status" -eq 0 ]
	[ ! -e "$DPISTACK_ROOT/etc/dpistack/metrics.token" ]
	! grep -q -- "-metrics-token-file" "$(unit_file)"
}

@test "EVE_FILE=no leaves -eve-file out of the unit, so the panel says viewing is off" {
	run install_base --set EVE_FILE=no --set EVEBOX_DB=elasticsearch --set EVEBOX_ES_URL=http://es.local:9200
	[ "$status" -eq 0 ]
	grep -q "^ExecStart=.*dpistack-panel " "$(unit_file)"
	! grep -q -- "-eve-file" "$(unit_file)"
}

@test "changing EVE_FILE on reconfigure rewrites the panel unit" {
	run install_base --set EVEBOX_DB=elasticsearch --set EVEBOX_ES_URL=http://es.local:9200
	[ "$status" -eq 0 ]
	grep -q -- "-eve-file" "$(unit_file)"
	run bash "$REPO_DIR/install.sh" reconfigure -y --set EVE_FILE=no
	[ "$status" -eq 0 ]
	! grep -q -- "-eve-file" "$(unit_file)"
}

@test "criterion 1: the generated password is shown once and never stored in plain text" {
	run install_base
	[ "$status" -eq 0 ]
	pw="$(printf '%s\n' "$output" | sed -n 's/^Panel password created .*: \([A-Za-z0-9]\{24\}\)$/\1/p')"
	[ -n "$pw" ]
	[ "$(printf '%s\n' "$output" | grep -c "$pw")" -eq 1 ]
	if grep -rqF "$pw" "$DPISTACK_ROOT"; then false; fi
	if grep -qF "$pw" "$MOCK_CALLS_LOG"; then false; fi

	run install_base
	[[ "$output" != *"Panel password created"* ]]
}

@test "criterion 1: a password from DPISTACK_PANEL_PASSWORD is not printed" {
	DPISTACK_PANEL_PASSWORD="my-own-secret-pass" run install_base
	[ "$status" -eq 0 ]
	[[ "$output" != *"my-own-secret-pass"* ]]
	[[ "$output" != *"Panel password created"* ]]
}

@test "criterion 4: the unit has no resource limits, no NoNewPrivileges, no ProtectSystem" {
	run install_base
	[ "$status" -eq 0 ]
	! grep -qE '^(MemoryMax|CPUQuota|NoNewPrivileges|ProtectSystem)' "$(unit_file)"
}

@test "the unit follows ACCESS_MODE: lan binds all addresses with the resolved CIDR" {
	MOCK_IP_DEFAULT_IFACE=enp2s0 MOCK_IP_LINK_ROUTE=192.168.10.0/24 \
		run install_base --set ACCESS_MODE=lan --set ACCESS_CONFIRM=yes
	[ "$status" -eq 0 ]
	grep -q ' -addr 0.0.0.0:9800 -access lan -lan-cidr 192.168.10.0/24 ' "$(unit_file)"
}

@test "lan with an undetectable LAN_CIDR keeps the panel closed to everyone but the host" {
	run install_base --set ACCESS_MODE=lan --set ACCESS_CONFIRM=yes
	[ "$status" -eq 0 ]
	grep -q ' -addr 0.0.0.0:9800 -access lan -lan-cidr 127.0.0.1/32 ' "$(unit_file)"
}

@test "the unit follows ACCESS_MODE: nginx keeps the panel on loopback, behind nginx, and passes the CIDR" {
	run install_base --set ACCESS_MODE=nginx --set ACCESS_CONFIRM=yes --set NGINX_MANAGE=snippet \
		--set LAN_CIDR=10.1.0.0/16 --set PANEL_PORT=9900
	[ "$status" -eq 0 ]
	# nginx takes 9900, the panel itself moves to 19900.
	grep -q ' -addr 127.0.0.1:19900 -access nginx -lan-cidr 10.1.0.0/16 ' "$(unit_file)"
}

@test "criterion 5: PANEL_SOURCE=prebuilt without a ready binary stops preflight with code 3" {
	run install_base --set PANEL_SOURCE=prebuilt
	[ "$status" -eq 3 ]
	[[ "$output" == *"no ready dpistack-panel binary"* ]]
	[ ! -e "$(unit_file)" ]
	! grep -q "^apt-get install" "$MOCK_CALLS_LOG"
}

@test "criterion 5: PANEL_SOURCE=prebuilt installs the binary that lies next to install.sh" {
	installer_copy "$WORK/inst"
	printf '#!/bin/sh\necho prebuilt\n' >"$WORK/inst/dpistack-panel"
	chmod 0755 "$WORK/inst/dpistack-panel"
	run bash "$WORK/inst/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set PANEL_SOURCE=prebuilt
	[ "$status" -eq 0 ]
	cmp "$WORK/inst/dpistack-panel" "$DPISTACK_ROOT/usr/local/bin/dpistack-panel"
	! grep -q "^go build" "$MOCK_CALLS_LOG"
}

@test "a Go older than panel/go.mod and no ready binary stop preflight with code 3" {
	MOCK_DOCKER_INFO_EXIT=1 MOCK_GO_VERSION=go1.20.1 run install_base
	[ "$status" -eq 3 ]
	[[ "$output" == *"Go 1.20.1 is older than the required"* ]]
	[[ "$output" == *"ready binary"* ]]
	# the failed preflight still leaves the persistent command and the saved answers
	[ -L "$DPISTACK_ROOT/usr/local/sbin/dpistack" ]
	[ -f "$DPISTACK_ROOT/etc/dpistack/dpistack.conf" ]
	[[ "$output" == *"sudo dpistack install"* ]]
}

@test "a Go older than panel/go.mod is no reason to stop when Docker can build the panel" {
	MOCK_GO_VERSION=go1.24.4 run install_base
	[ "$status" -eq 0 ]
	grep -q "^docker run --rm .*golang:1.26 go build" "$MOCK_CALLS_LOG"
	run grep -q "^go build" "$MOCK_CALLS_LOG"
	[ "$status" -ne 0 ]
	[ -x "$DPISTACK_ROOT/usr/local/bin/dpistack-panel" ]
}

@test "a failing build in the Go container stops the install and installs no panel" {
	MOCK_DOCKER_RUN_FAIL=1 MOCK_GO_VERSION=go1.24.4 run install_base
	[ "$status" -ne 0 ]
	[ ! -e "$DPISTACK_ROOT/usr/local/bin/dpistack-panel" ]
	[[ "$output" == *"build in the container golang:1.26 failed"* ]]
}

@test "a failing build stops the install and leaves no unit behind" {
	MOCK_GO_BUILD_FAIL=1 run install_base
	[ "$status" -ne 0 ]
	[ ! -e "$(unit_file)" ]
	[ ! -e "$DPISTACK_ROOT/usr/local/bin/dpistack-panel" ]
}

@test "criterion 6: a second run changes nothing and builds nothing" {
	run install_base
	[ "$status" -eq 0 ]
	: >"$MOCK_CALLS_LOG"
	run install_base
	[ "$status" -eq 0 ]
	if grep -q "^go build" "$MOCK_CALLS_LOG"; then false; fi
	if grep -q "dpistack-panel.service" "$MOCK_CALLS_LOG"; then false; fi
	run bash "$REPO_DIR/install.sh" status --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[[ "$output" == *"panel: ok"* ]]
}

@test "a changed source rebuilds the binary and restarts the unit" {
	installer_copy "$WORK/inst"
	inst() {
		bash "$WORK/inst/install.sh" install -y \
			--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	}
	run inst
	[ "$status" -eq 0 ]
	: >"$MOCK_CALLS_LOG"
	echo "// changed" >>"$WORK/inst/panel/internal/api/api.go"
	run inst
	[ "$status" -eq 0 ]
	grep -q "^go build" "$MOCK_CALLS_LOG"
	grep -q "^systemctl restart dpistack-panel.service" "$MOCK_CALLS_LOG"
}

@test "a changed PANEL_PORT rewrites the unit and restarts the panel" {
	run install_base
	[ "$status" -eq 0 ]
	: >"$MOCK_CALLS_LOG"
	run install_base --set PANEL_PORT=9911
	[ "$status" -eq 0 ]
	grep -q ' -addr 127.0.0.1:9911 ' "$(unit_file)"
	grep -q "^systemctl restart dpistack-panel.service" "$MOCK_CALLS_LOG"
	! grep -q "^go build" "$MOCK_CALLS_LOG"
}

@test "dry-run writes no unit and builds nothing" {
	run bash "$REPO_DIR/install.sh" install -y --dry-run \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[ "$status" -eq 0 ]
	[ ! -e "$(unit_file)" ]
	[ ! -e "$DPISTACK_ROOT/usr/local/bin/dpistack-panel" ]
	! grep -q "^go build" "$MOCK_CALLS_LOG"
}

@test "uninstall stops the panel and removes its unit and binary" {
	run install_base
	[ "$status" -eq 0 ]
	: >"$MOCK_CALLS_LOG"
	run bash "$REPO_DIR/install.sh" uninstall
	[ "$status" -eq 0 ]
	[ ! -e "$(unit_file)" ]
	[ ! -e "$DPISTACK_ROOT/usr/local/bin/dpistack-panel" ]
	grep -q "^systemctl disable --now dpistack-panel.service" "$MOCK_CALLS_LOG"
}

# The ready binary a release archive ships for this CPU.
release_binary_name() {
	case "$(uname -m)" in
	x86_64) echo dpistack-panel-linux-amd64 ;;
	aarch64 | arm64) echo dpistack-panel-linux-arm64 ;;
	*) echo "dpistack-panel-linux-$(uname -m)" ;;
	esac
}

@test "PANEL_SOURCE=auto (the default) installs the release binary for this CPU and builds nothing" {
	installer_copy "$WORK/inst"
	printf '#!/bin/sh\necho release\n' >"$WORK/inst/$(release_binary_name)"
	chmod 0755 "$WORK/inst/$(release_binary_name)"
	# A binary of another CPU lies there too and must be ignored.
	printf '#!/bin/sh\necho other\n' >"$WORK/inst/dpistack-panel-linux-riscv64"
	run bash "$WORK/inst/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[ "$status" -eq 0 ]
	cmp "$WORK/inst/$(release_binary_name)" "$DPISTACK_ROOT/usr/local/bin/dpistack-panel"
	! grep -q "^go build" "$MOCK_CALLS_LOG"
}

@test "PANEL_SOURCE=auto builds from panel/ when no ready binary lies next to install.sh" {
	run install_base
	[ "$status" -eq 0 ]
	grep -q "^go build" "$MOCK_CALLS_LOG"
}

@test "PANEL_SOURCE=build builds even when a ready binary lies next to install.sh" {
	installer_copy "$WORK/inst"
	printf '#!/bin/sh\necho release\n' >"$WORK/inst/$(release_binary_name)"
	chmod 0755 "$WORK/inst/$(release_binary_name)"
	run bash "$WORK/inst/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set PANEL_SOURCE=build
	[ "$status" -eq 0 ]
	grep -q "^go build" "$MOCK_CALLS_LOG"
}

@test "an old dpistack.conf with PANEL_EDITION still loads: the retired key is dropped and no -lite flag is passed" {
	mkdir -p "$DPISTACK_ROOT/etc/dpistack"
	printf 'PANEL_EDITION=lite\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run install_base
	[ "$status" -eq 0 ]
	run grep -q -- ' -lite' "$(unit_file)"
	[ "$status" -ne 0 ]
	grep -q -- ' -metrics-file ' "$(unit_file)"
	run grep -qE '^(MemoryMax|CPUQuota)=' "$(unit_file)"
	[ "$status" -ne 0 ]
}

@test "an old dpistack.conf with PANEL_MODE still loads: the retired key is dropped" {
	mkdir -p "$DPISTACK_ROOT/etc/dpistack"
	printf 'PANEL_MODE=unlimited\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run install_base
	[ "$status" -eq 0 ]
}

@test "the audit directory is the panel user's, 0770, and an existing log is kept" {
	mkdir -p "$DPISTACK_ROOT/var/lib/dpistack/audit"
	printf '{"ts":"2026-11-01T00:00:00Z","user":"root","action":"cli test","result":"ok"}\n' >"$DPISTACK_ROOT/var/lib/dpistack/audit/audit.jsonl"
	run install_base
	[ "$status" -eq 0 ]
	[ -d "$DPISTACK_ROOT/var/lib/dpistack/audit" ]
	[ "$(stat -c %a "$DPISTACK_ROOT/var/lib/dpistack/audit")" = "770" ]
	grep -q "^chown dpistack:dpistack $DPISTACK_ROOT/var/lib/dpistack/audit\$" "$MOCK_CALLS_LOG"
	[ "$(grep -c 'cli test' "$DPISTACK_ROOT/var/lib/dpistack/audit/audit.jsonl")" -eq 1 ]
	grep -q -- "-audit-file $DPISTACK_ROOT/var/lib/dpistack/audit/audit.jsonl" "$(unit_file)"
}

@test "the traffic directory is the panel user's, 0750, an existing history is kept, and the unit names the file" {
	mkdir -p "$DPISTACK_ROOT/var/lib/dpistack/traffic"
	echo '{"version":1,"buckets":{}}' >"$DPISTACK_ROOT/var/lib/dpistack/traffic/traffic.json"
	run install_base
	[ "$status" -eq 0 ]
	[ "$(stat -c %a "$DPISTACK_ROOT/var/lib/dpistack/traffic")" = "750" ]
	grep -q "^chown dpistack:dpistack $DPISTACK_ROOT/var/lib/dpistack/traffic\$" "$MOCK_CALLS_LOG"
	grep -q '"version":1' "$DPISTACK_ROOT/var/lib/dpistack/traffic/traffic.json"
	grep -q -- "-traffic-file $DPISTACK_ROOT/var/lib/dpistack/traffic/traffic.json" "$(unit_file)"
	# the directory, not the state directory: the state directory stays root's
	if grep -E "^chown .*dpistack:dpistack .*/var/lib/dpistack/?( |$)" "$MOCK_CALLS_LOG"; then false; fi
}

@test "without eve.json (EVE_FILE=no) the unit has no eve file but still names the traffic file, the interface history is saved there" {
	run install_base --set EVE_FILE=no --set EVEBOX_DB=elasticsearch --set EVEBOX_ES_URL=http://127.0.0.1:9200
	[ "$status" -eq 0 ]
	if grep -q -- ' -eve-file ' "$(unit_file)"; then false; fi
	grep -q -- "-traffic-file $DPISTACK_ROOT/var/lib/dpistack/traffic/traffic.json" "$(unit_file)"
}

@test "LAN_CIDR list: the panel gets every network in -lan-cidr, auto inside the list is resolved" {
	MOCK_IP_DEFAULT_IFACE="enp2s0" MOCK_IP_LINK_ROUTE="192.168.1.0/24" run install_base --set ACCESS_MODE=lan \
		--set ACCESS_CONFIRM=yes --set LAN_CIDR=auto,172.18.0.0/16
	[ "$status" -eq 0 ]
	grep -q ' -access lan -lan-cidr 192.168.1.0/24,172.18.0.0/16 ' "$(unit_file)"
}

# The Build info window: the commit and its date are stamped into the panel
# binary from BUILD_INFO (release archives) or from git (a checkout).
ldflags_of() {
	bash -c 'ORIGIN_DIR="$1"; source "$2/lib/step_panel.sh"; panel_ldflags' _ "$1" "$REPO_DIR"
}

@test "panel_ldflags stamps the commit and the date from BUILD_INFO" {
	printf 'commit=%s\ndate=%s\n' a70ec9a1b2c3d4e5f60718293a4b5c6d7e8f9012 2026-11-03T12:00:00Z >"$WORK/BUILD_INFO"
	run ldflags_of "$WORK"
	[ "$status" -eq 0 ]
	[ "$output" = "-s -w -X main.buildCommit=a70ec9a1b2c3d4e5f60718293a4b5c6d7e8f9012 -X main.buildTime=2026-11-03T12:00:00Z" ]
}

@test "panel_ldflags stamps nothing from an unsubstituted or missing BUILD_INFO" {
	printf 'commit=$Format:%%H$\ndate=$Format:%%cI$\n' >"$WORK/BUILD_INFO"
	run ldflags_of "$WORK"
	[ "$output" = "-s -w" ]
	rm "$WORK/BUILD_INFO"
	run ldflags_of "$WORK"
	[ "$output" = "-s -w" ]
}

panel_override_warning() {
	bash -c 'SCRIPT_DIR="$1"; source "$1/lib/paths.sh"; source "$1/lib/common.sh"; source "$1/lib/step_panel.sh"; panel_warn_unit_overrides' _ "$REPO_DIR" 2>&1
}

@test "R212: a drop-in that sets ExecStart is named in a warning and is left alone" {
	local d="$DPISTACK_ROOT/etc/systemd/system/dpistack-panel.service.d"
	mkdir -p "$d"
	printf '[Service]\nExecStart=\nExecStart=/usr/local/bin/dpistack-panel -version 0.32.1\n' >"$d/10-bind-lan.conf"
	run panel_override_warning
	[ "$status" -eq 0 ]
	[[ "$output" == *"10-bind-lan.conf sets ExecStart"* ]]
	[ -f "$d/10-bind-lan.conf" ]
}

@test "R212: a drop-in without a replacement ExecStart, and no drop-in at all, say nothing" {
	run panel_override_warning
	[ -z "$output" ]
	local d="$DPISTACK_ROOT/etc/systemd/system/dpistack-panel.service.d"
	mkdir -p "$d"
	printf '[Service]\nEnvironment=GOGC=50\nExecStart=\n' >"$d/20-env.conf"
	run panel_override_warning
	[ -z "$output" ]
}

@test "the preferences directory is the panel user's, 0750, existing preferences are kept, and the unit names the file" {
	mkdir -p "$DPISTACK_ROOT/var/lib/dpistack/prefs"
	echo '{"version":1,"users":{"an":{"lang":"ru"}}}' >"$DPISTACK_ROOT/var/lib/dpistack/prefs/prefs.json"
	run install_base
	[ "$status" -eq 0 ]
	[ "$(stat -c %a "$DPISTACK_ROOT/var/lib/dpistack/prefs")" = "750" ]
	grep -q "^chown dpistack:dpistack $DPISTACK_ROOT/var/lib/dpistack/prefs\$" "$MOCK_CALLS_LOG"
	grep -q '"lang":"ru"' "$DPISTACK_ROOT/var/lib/dpistack/prefs/prefs.json"
	grep -q -- "-prefs-file $DPISTACK_ROOT/var/lib/dpistack/prefs/prefs.json" "$(unit_file)"
}

@test "the unit names the GeoIP directory, and not when GEOIP=off" {
	run install_base
	[ "$status" -eq 0 ]
	grep -q -- "-geoip-dir $DPISTACK_ROOT/var/lib/dpistack/geoip -geoip-show full" "$(unit_file)"
	run install_base --set GEOIP_SHOW=owner
	[ "$status" -eq 0 ]
	grep -q -- "-geoip-show owner" "$(unit_file)"
	run install_base --set GEOIP=off
	[ "$status" -eq 0 ]
	run grep -q -- "-geoip-dir" "$(unit_file)"
	[ "$status" -eq 1 ]
}

@test "flow store: canonical units reach the panel and daily history stays private" {
	run install_base --set 'FLOW_STORE_DAYS=6 weeks' --set 'FLOW_STORE_MAX=500 MiB'
	[ "$status" -eq 0 ]
	grep -Fxq 'FLOW_STORE_DAYS=6w' "$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	grep -Fxq 'FLOW_STORE_MAX=500MiB' "$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	grep -Fq -- "-flow-store-dir $DPISTACK_ROOT/var/lib/dpistack/flow-store -flow-store-days 6w -flow-store-max 500MiB" "$DPISTACK_ROOT/etc/systemd/system/dpistack-panel.service"
	[ "$(stat -c %a "$DPISTACK_ROOT/var/lib/dpistack/flow-store")" = 700 ]
}
