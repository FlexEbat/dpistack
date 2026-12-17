#!/usr/bin/env bats

setup() {
	SCRIPT_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
	export DPISTACK_ROOT="$BATS_TEST_TMPDIR"
	cd "$DPISTACK_ROOT"
}

@test "fresh IDS defaults preserve explicit choices, bypass and offloads, IPS uses base values" {
	bash "$SCRIPT_DIR/tests/helpers/ids_live.sh" "$SCRIPT_DIR" defaults
}

@test "live Suricata validates three templates and decodes offline GRE and ERSPAN" {
	command -v suricata >/dev/null || skip "Suricata is not installed"
	bash "$SCRIPT_DIR/tests/helpers/ids_live.sh" "$SCRIPT_DIR" replay
}
