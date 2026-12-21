#!/usr/bin/env bats
# v0.25.0: components chosen one by one, an exit on every screen, the guided
# setup that asks everything. v0.26.1: a question only where something is lost
# or hard to undo; edits are a draft until Apply, so they are not asked.
# These tests do NOT set DPISTACK_MENU_ASSUME_YES: the questions are real.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	mkdir -p "$DPISTACK_ROOT/etc"
	printf 'ID=ubuntu\nID_LIKE=debian\n' >"$DPISTACK_ROOT/etc/os-release"
	PATH="$REPO_DIR/tests/mocks:$PATH"
	export PATH
	MOCK_IP_EXISTING_IFACES="enp2s0"
	export MOCK_IP_EXISTING_IFACES
	unset DPISTACK_MENU_ASSUME_YES
}

teardown() {
	rm -rf "$DPISTACK_ROOT"
}

run_menu() {
	local f
	f="$(mktemp)"
	printf '%b' "$1" >"$f"
	shift
	run env DPISTACK_INPUT="$f" bash "$REPO_DIR/install.sh" install \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no "$@"
	rm -f "$f"
}

# Fresh install: "n" to the guided setup question goes to the main menu.

@test "a fresh install offers the guided setup first, and n skips it" {
	run_menu "n\nq\n"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Run the guided setup first"* ]]
	[[ "$output" == *"Quick install"* ]]
}

@test "the components screen lists every part and has an exit" {
	run_menu "n\nm\n0\nq\n"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Choose components"* ]]
	[[ "$output" == *"Suricata (IDS/IPS engine)"* ]]
	[[ "$output" == *"with the nDPI plugin"* ]]
	[[ "$output" == *"EveBox (alert viewer)"* ]]
	[[ "$output" == *"ntopng with Redis"* ]]
	[[ "$output" == *"Metrics storage"* ]]
	[[ "$output" == *"0) back"* ]]
}

@test "switching a component off takes effect at once as a draft edit, without a question" {
	run_menu "n\nm\n4\n0\nq\ny\n"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Switch EveBox (alert viewer) off?"* ]]
	[[ "$output" == *"[ ] EveBox (alert viewer)"* ]]
}

@test "leaving with unapplied edits is still asked, and n keeps the menu open" {
	run_menu "n\nm\n4\n0\nq\nn\nq\ny\n"
	[ "$status" -eq 0 ]
	[[ "$output" == *"unapplied"* || "$output" == *"Discard"* || "$output" == *"leave"* ]]
}

@test "switching Suricata off takes nDPI and the rules with it" {
	run_menu "n\nm\n1\n0\nq\ny\n" --set NDPI_ENABLE=yes --set SURICATA_SOURCE=source
	[ "$status" -eq 0 ]
	[[ "$output" == *"nDPI and the rules go off with it"* ]]
	[[ "$output" == *"[ ]    with the nDPI plugin"* ]]
	[[ "$output" == *"[ ] Rules and their update"* ]]
}

@test "nDPI cannot be switched on while Suricata is off" {
	run_menu "n\nm\n1\n2\n0\nq\ny\n"
	[ "$status" -eq 0 ]
	[[ "$output" == *"works only together with Suricata"* ]]
}

@test "editing a key takes effect at once as a draft; the value was typed, so nothing is asked again" {
	run_menu "n\n3\n1\nno\n0\nq\ny\n"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Set SURICATA_ENABLE = no?"* ]]
}

@test "the key editor can be left with the word cancel" {
	run_menu "n\n3\n1\ncancel\n0\nq\n"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Enter or cancel = leave"* ]]
}

@test "check and plan run at once, they only read; save asks only before overwriting" {
	run_menu "n\nc\n\np\n\nq\n"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Check the system (nothing is changed)?"* ]]
	[[ "$output" != *"Show the plan (nothing is changed)?"* ]]
	[[ "$output" == *"preflight"* || "$output" == *"Plan"* || "$output" == *"plan"* ]]
	local target="$BATS_TEST_TMPDIR/out.conf"
	echo old >"$target"
	run_menu "n\ns\n$target\nn\nq\n"
	[[ "$output" == *"exists. Overwrite it?"* ]]
	[ "$(cat "$target")" = "old" ]
	rm -f "$target"
	run_menu "n\ns\n$target\nq\n"
	[[ "$output" != *"Overwrite it?"* ]]
	[ -f "$target" ]
}

@test "the panel password screen can be left" {
	run_menu "n\n10\n!cancel\nq\n"
	[ "$status" -eq 0 ]
	[[ "$output" == *"!cancel = leave without setting"* ]]
}

@test "a password typed twice is taken without a third question" {
	run_menu "n\n10\nsecret-pass-123\nsecret-pass-123\nq\ny\n"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Use this password for the panel?"* ]]
	[[ "$output" == *"Panel password"*"set"* ]]
}

@test "the guided setup goes through every group without asking, s skips a group" {
	# components screen: leave at once; s skips each of the 8 groups; no password
	run_menu "y\n0\ns\ns\ns\ns\ns\ns\ns\ns\nn\nq\n" --set EVEBOX_ENABLE=no
	[ "$status" -eq 0 ]
	[[ "$output" == *"Guided setup"* ]]
	[[ "$output" == *"== Capture and mode =="* ]]
	[[ "$output" != *"Go through this group?"* ]]
}

@test "the guided setup asks the advanced keys too, and x leaves it without a question" {
	run_menu "y\n0\n\n\n\nx\nq\n"
	[ "$status" -eq 0 ]
	[[ "$output" == *"SURICATA_MODE"* ]]
	[[ "$output" != *"Leave the guided setup"* ]]
}

@test "the guided setup skips the keys of a part that is switched off" {
	# Accept the defaults for all thirteen behaviour thresholds in the EVE group.
	local thresholds
	printf -v thresholds '\n%.0s' {1..13}
	run_menu "y\n0\ns\ns\n\n\n\n\n\n\n\n\n\n\n${thresholds}s\ns\ns\ns\ns\nn\nq\n" --set EVEBOX_ENABLE=no
	[ "$status" -eq 0 ]
	[[ "$output" == *"EVE_KEEP (now"* ]]
	[[ "$output" == *"FLOW_STORE_DAYS (now"* ]]
	[[ "$output" == *"BEHAVIOUR_DEVICE_DAYS (now"* ]]
	[[ "$output" == *"BEHAVIOUR_TLS_MIN (now"* ]]
	[[ "$output" == *"FLOW_STORE_MAX (now"* ]]
	[[ "$output" != *"EVEBOX_PORT (now"* ]]
	[[ "$output" != *"EVEBOX_RETENTION_DAYS (now"* ]]
}

@test "install -y with a part switched off reports it as skipped in the plan" {
	run bash "$REPO_DIR/install.sh" install -y --dry-run \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no \
		--set EVEBOX_ENABLE=no --set NTOPNG_ENABLE=no --set PANEL_ENABLE=no --set RULES_ENABLE=no
	[ "$status" -eq 0 ]
	[[ "$output" == *"[5/16] rules ... no changes"* ]]
	[[ "$output" == *"[7/16] redis ... no changes"* ]]
	[[ "$output" == *"[8/16] ntopng ... no changes"* ]]
	[[ "$output" == *"[9/16] evebox ... no changes"* ]]
	[[ "$output" == *"[14/16] panel ... no changes"* ]]
}

@test "Suricata off with nDPI or rules on is refused with a clear text" {
	run bash "$REPO_DIR/install.sh" install -y --dry-run --set SURICATA_ENABLE=no
	[ "$status" -eq 2 ]
	[[ "$output" == *"SURICATA_ENABLE=no with NDPI_ENABLE=yes"* ]]
	[[ "$output" == *"SURICATA_ENABLE=no with RULES_ENABLE=yes"* ]]
}

@test "Suricata off together with nDPI and rules off plans no suricata step" {
	run bash "$REPO_DIR/install.sh" install -y --dry-run \
		--set SURICATA_ENABLE=no --set NDPI_ENABLE=no --set RULES_ENABLE=no
	[ "$status" -eq 0 ]
	[[ "$output" == *"[4/16] suricata ... no changes"* ]]
	[[ "$output" == *"[16/16] verify ... no changes"* ]]
}

@test "the guided setup reaches every key of the components group and the rest, nothing is left out" {
	# Enter answers every question and every "go through this group" with the
	# default; the components screen is left with 0; the input then ends.
	local f
	f="$(mktemp)"
	{
		printf '\n0\n'
		for _ in $(seq 1 400); do printf '\n'; done
	} >"$f"
	run env DPISTACK_INPUT="$f" bash "$REPO_DIR/install.sh" install
	rm -f "$f"
	local k
	for k in SURICATA_RUNTIME SURICATA_SOURCE SURICATA_VERSION SURICATA_MODE IFACES NDPI_SOURCE NDPI_VERSION \
		NTOPNG_RUNTIME NTOPNG_VERSION EVEBOX_RUNTIME EVEBOX_VERSION PIN_VERSIONS PANEL_RUNTIME PANEL_SOURCE \
		RULES_GROUPS EVE_KEEP ACCESS_MODE METRICS_BACKEND WATCH_INTERVAL_SEC; do
		[[ "$output" == *"$k (now"* ]] || {
			echo "not asked: $k" >&2
			return 1
		}
	done
	# a component switch is asked on its own screen, not a second time
	[[ "$output" != *"SURICATA_ENABLE (now"* ]]
	[[ "$output" != *"WATCH_ENABLE (now"* ]]
}

# --fast and the options-first form (v0.25.1)

@test "install.sh --fast opens the quick install at once, without the guided setup question" {
	f="$(mktemp)"
	printf '\n\n\n\n\n\n\n\n' >"$f"
	run env DPISTACK_INPUT="$f" bash "$REPO_DIR/install.sh" --fast --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	rm -f "$f"
	[[ "$output" == *"Quick install"* ]]
	[[ "$output" != *"Run the guided setup first"* ]]
}

@test "install.sh without a command on a terminal opens the install menu with the guided setup question" {
	f="$(mktemp)"
	printf 'n\nq\n' >"$f"
	run env DPISTACK_INPUT="$f" bash "$REPO_DIR/install.sh"
	rm -f "$f"
	[[ "$output" == *"Run the guided setup first"* ]]
}

@test "install.sh without a command and without a terminal prints the usage with the exit code 2" {
	run env -u DPISTACK_INPUT DPISTACK_TTY_DEV=/nonexistent bash "$REPO_DIR/install.sh" </dev/null
	[ "$status" -eq 2 ]
	[[ "$output" == *"Usage: install.sh [command] [options]"* ]]
	[[ "$output" == *"--fast"* ]]
}

@test "--help still prints the usage and is not taken for an option of install" {
	run bash "$REPO_DIR/install.sh" --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"Usage: install.sh"* ]]
}

@test "choosing the docker runtime for Suricata switches the nDPI plugin off at once and says so" {
	f="$(mktemp)"
	# guided setup: yes; components screen: back; capture group: skipped; components group: runtime docker
	printf '%b' 'y\n0\ns\ndocker\n' >"$f"
	run env DPISTACK_INPUT="$f" bash "$REPO_DIR/install.sh" install --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=yes
	rm -f "$f"
	[[ "$output" == *"not in the Suricata docker image"* ]]
}
