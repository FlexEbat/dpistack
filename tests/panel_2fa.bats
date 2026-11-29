#!/usr/bin/env bats
# PANEL_2FA_REQUIRED: the key reaches the panel as -require-2fa,
# and nothing changes while it is off.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	PATH="$REPO_DIR/tests/mocks:$PATH"
	export PATH
	MOCK_CALLS_LOG="$DPISTACK_ROOT/calls.log"
	export MOCK_CALLS_LOG
	MOCK_IP_EXISTING_IFACES="enp2s0"
	export MOCK_IP_EXISTING_IFACES
	E="$DPISTACK_ROOT/etc"
	mkdir -p "$E"
	printf 'ID=ubuntu\nID_LIKE=debian\n' >"$E/os-release"
}

teardown() {
	rm -rf "$DPISTACK_ROOT"
}

install_base() {
	bash "$REPO_DIR/install.sh" install -y --set SURICATA_SOURCE=oisf \
		--set NDPI_ENABLE=no --set TEST_ON_INSTALL=no "$@"
}

unit() { cat "$E/systemd/system/dpistack-panel.service"; }

@test "off by default: the panel is not started with -require-2fa" {
	run install_base
	[ "$status" -eq 0 ]
	! unit | grep -q -- '-require-2fa'
}

@test "yes: the unit starts the panel with -require-2fa" {
	run install_base --set PANEL_2FA_REQUIRED=yes
	[ "$status" -eq 0 ]
	unit | grep -q -- ' -require-2fa=yes'
}

@test "turning it off again takes the flag out of the unit" {
	install_base --set PANEL_2FA_REQUIRED=yes
	run install_base --set PANEL_2FA_REQUIRED=no
	[ "$status" -eq 0 ]
	! unit | grep -q -- '-require-2fa'
}

@test "a value that is not yes or no is refused" {
	run install_base --dry-run --set PANEL_2FA_REQUIRED=maybe
	[ "$status" -ne 0 ]
	[[ "$output" == *"PANEL_2FA_REQUIRED"* ]]
}

@test "the panel in a container gets the flag too" {
	run install_base --set PANEL_RUNTIME=docker --set PANEL_2FA_REQUIRED=yes
	[ "$status" -eq 0 ]
	grep -rq -- 'require-2fa' "$E/dpistack" "$DPISTACK_ROOT" 2>/dev/null
}

@test "privileged: the unit starts the panel with -require-2fa=privileged" {
	run install_base --set PANEL_2FA_REQUIRED=privileged
	[ "$status" -eq 0 ]
	unit | grep -q -- ' -require-2fa=privileged'
	! unit | grep -q -- ' -require-2fa=yes'
}

@test "yes is passed with its value, so the panel reads it the same way" {
	run install_base --set PANEL_2FA_REQUIRED=yes
	[ "$status" -eq 0 ]
	unit | grep -q -- ' -require-2fa=yes'
}
