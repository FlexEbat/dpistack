#!/usr/bin/env bats
# Covers rules, criteria 2, 3, 4, 5 (per the note, on the
# mocked suricata-update from tests/mocks).

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	mkdir -p "$DPISTACK_ROOT/etc"
	cat >"$DPISTACK_ROOT/etc/os-release" <<'EOF'
ID=ubuntu
ID_LIKE=debian
EOF
	PATH="$REPO_DIR/tests/mocks:$PATH"
	export PATH
	MOCK_IP_EXISTING_IFACES="enp2s0"
	export MOCK_IP_EXISTING_IFACES
	MOCK_CALLS_LOG="$(mktemp)"
	export MOCK_CALLS_LOG
	RULESET="$DPISTACK_ROOT/var/lib/suricata/rules/suricata.rules"
	TIMER_FILE="$DPISTACK_ROOT/etc/systemd/system/dpistack-rules.timer"
}

teardown() {
	rm -rf "$DPISTACK_ROOT"
	rm -f "$MOCK_CALLS_LOG"
}

install_base() {
	bash "$REPO_DIR/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no "$@"
}

@test "criterion 2: RULES_UPDATE_CALENDAR=daily sets OnCalendar in the timer" {
	run install_base --set RULES_UPDATE_CALENDAR=daily
	[ "$status" -eq 0 ]
	[ -f "$TIMER_FILE" ]
	grep -q '^OnCalendar=daily$' "$TIMER_FILE"
}

@test "criterion 3: a failed suricata -T after update keeps the old ruleset and fails" {
	mkdir -p "$(dirname "$RULESET")"
	echo "# old trusted ruleset" >"$RULESET"

	MOCK_SURICATA_UPDATE_FAIL=1 run install_base
	[ "$status" -ne 0 ]
	[ "$(cat "$RULESET")" = "# old trusted ruleset" ]
}

@test "criterion 4: RULES_UPDATE=off does not create a timer" {
	run install_base --set RULES_UPDATE=off
	[ "$status" -eq 0 ]
	[ ! -f "$TIMER_FILE" ]
}

@test "criterion 4: RULES_UPDATE=off removes a pre-existing timer" {
	run install_base
	[ "$status" -eq 0 ]
	[ -f "$TIMER_FILE" ]

	run install_base --set RULES_UPDATE=off
	[ "$status" -eq 0 ]
	[ ! -f "$TIMER_FILE" ]
}

@test "criterion 5: a custom URL in RULES_URLS is registered and lands in the set" {
	run install_base --set RULES_URLS=https://example.com/my-custom.rules
	[ "$status" -eq 0 ]
	run grep -c "add-source.*https://example.com/my-custom.rules" "$MOCK_CALLS_LOG"
	[ "$output" = "1" ]
	[ -f "$RULESET" ]
	grep -q "add-source" "$RULESET"
}

@test "the periodic update unit reloads the running Suricata after suricata-update (R133)" {
	run install_base
	[ "$status" -eq 0 ]
	svc="$DPISTACK_ROOT/etc/systemd/system/dpistack-rules.service"
	grep -Fxq "ExecStart=$DPISTACK_ROOT/usr/local/sbin/dpistack rules-update" "$svc"
	grep -Fxq 'TimeoutStartSec=1800' "$svc"
	run grep '^ExecStartPost=' "$svc"
	[ "$status" -eq 1 ]
	sed -i 's|^ExecStart=.*|ExecStart=/bin/sh -c suricata-update|' "$svc"
	run install_base
	[ "$status" -eq 0 ]
	grep -Fxq "ExecStart=$DPISTACK_ROOT/usr/local/sbin/dpistack rules-update" "$svc"
}

@test "the placeholder ruleset of the suricata step does not count as done rules" {
	mkdir -p "$(dirname "$RULESET")"
	echo "# dpistack placeholder: the rules step replaces this file (suricata-update)" >"$RULESET"
	run bash -c "source '$REPO_DIR/lib/paths.sh'; source '$REPO_DIR/lib/common.sh'; source '$REPO_DIR/lib/state.sh'; source '$REPO_DIR/lib/config.sh'; source '$REPO_DIR/lib/step_rules.sh'; step_rules_check"
	[ "$status" -ne 0 ]
}

@test "the index of sources is updated before the sources are enabled" {
	run install_base
	[ "$status" -eq 0 ]
	local upd en
	upd=$(grep -n "update-sources" "$MOCK_CALLS_LOG" | head -n 1 | cut -d: -f1)
	en=$(grep -n "enable-source" "$MOCK_CALLS_LOG" | head -n 1 | cut -d: -f1)
	[ -n "$upd" ]
	[ -n "$en" ]
	[ "$upd" -lt "$en" ]
}

@test "an index that cannot be fetched is a warning, the install goes on" {
	MOCK_UPDATE_SOURCES_FAIL=1 run install_base
	[ "$status" -eq 0 ]
	[[ "$output" == *"the index of rule sources could not be updated"* ]]
	[ -f "$RULESET" ]
}

@test "the lists that suricata-update is given exist, empty and with a comment" {
	run install_base
	[ "$status" -eq 0 ]
	local f
	for f in disable modify drop; do
		[ -f "$DPISTACK_ROOT/etc/suricata/$f.conf" ]
		grep -q "^# $f.conf" "$DPISTACK_ROOT/etc/suricata/$f.conf"
		! grep -Eqs '^[[:space:]]*[^#[:space:]]' "$DPISTACK_ROOT/etc/suricata/$f.conf"
	done
}

@test "a list file that already has entries is not touched" {
	mkdir -p "$DPISTACK_ROOT/etc/suricata"
	echo "2100498" >"$DPISTACK_ROOT/etc/suricata/disable.conf"
	run install_base
	[ "$status" -eq 0 ]
	[ "$(cat "$DPISTACK_ROOT/etc/suricata/disable.conf")" = "2100498" ]
	[ -f "$DPISTACK_ROOT/etc/suricata/modify.conf" ]
}
