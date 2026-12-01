#!/usr/bin/env bats
# The settings that the browser check of the panel (scripts/ui-check) is given
# must be the keys of the schema, or a key added later is never drawn by CI.
# Regenerate the fixture with:
#   DPISTACK_ROOT=$(mktemp -d) tests/helpers/verbs settings list --json >scripts/ui-check/settings.json

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	mkdir -p "$DPISTACK_ROOT/etc"
	printf 'ID=ubuntu\nID_LIKE=debian\n' >"$DPISTACK_ROOT/etc/os-release"
}

teardown() { rm -rf "$DPISTACK_ROOT"; }

@test "ui-check fixture: settings.json has exactly the keys of the schema" {
	"$REPO_DIR/tests/helpers/verbs" settings list --json | jq -r '.keys[].key' | sort >"$DPISTACK_ROOT/real"
	jq -r '.keys[].key' "$REPO_DIR/scripts/ui-check/settings.json" | sort >"$DPISTACK_ROOT/fixture"
	run diff "$DPISTACK_ROOT/fixture" "$DPISTACK_ROOT/real"
	[ "$status" -eq 0 ] || {
		echo "regenerate scripts/ui-check/settings.json (see the top of this file)"
		echo "$output"
		false
	}
}

@test "ui-check fixture: the browser check looks at every setting" {
	grep -q "settings-advanced" "$REPO_DIR/scripts/ui-check/check.mjs"
	grep -q "label\[for\^=" "$REPO_DIR/scripts/ui-check/check.mjs"
}

@test "ui-check fixture: the browser check visits every screen of the menu" {
	for v in $(grep -o 'data-view="[a-z0-9_-]*"' "$REPO_DIR/panel/web/index.html" | cut -d'"' -f2 | sort -u); do
		grep -q "^const VIEWS = .*\"$v\"" "$REPO_DIR/scripts/ui-check/check.mjs" || {
			echo "check.mjs does not visit: $v"
			false
		}
	done
}
