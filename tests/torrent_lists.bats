#!/usr/bin/env bats
# Task 89: the torrent lists (lib/torrent.sh), the `torrent-lists` verb, the
# rules step and the watchdog check torrent_lists.age. The downloads are the
# mocked curl of tests/mocks; Suricata is the mock too.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	CTL="$REPO_DIR/tests/helpers/verbs"
	WATCH="$REPO_DIR/bin/dpistack-watch"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	mkdir -p "$DPISTACK_ROOT/etc/dpistack"
	printf 'ID=ubuntu\nID_LIKE=debian\n' >"$DPISTACK_ROOT/etc/os-release"
	CONF_FILE="$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	RULES="$DPISTACK_ROOT/var/lib/suricata/rules/dpistack-torrent.rules"
	TDIR="$DPISTACK_ROOT/var/lib/dpistack/torrent"
	PATH="$REPO_DIR/tests/mocks:$PATH"
	export PATH
	MOCK_IP_EXISTING_IFACES="enp2s0"
	export MOCK_IP_EXISTING_IFACES
	MOCK_CALLS_LOG="$(mktemp)"
	export MOCK_CALLS_LOG
	LIST="$(mktemp)"
	cat >"$LIST" <<'LIST'
udp://tracker.example-one.org:1337/announce

http://tracker.example-one.org:6969/announce
https://tracker.example-two.net/announce
wss://tracker.example-three.com
udp://93.184.216.34:6969/announce
udp://93.184.216.34:1337/announce
udp://10.0.0.5:6969/announce
udp://127.0.0.1:1337/announce
udp://192.168.1.9:80/announce
udp://[2606:2800:220:1::1]:6969/announce
udp://bad_host!.org:80/announce
udp://localhost:80/announce
# a comment
router.bittorrent.com:6881
LIST
	export MOCK_CURL_BODY_FILE="$LIST"
}

teardown() {
	rm -rf "$DPISTACK_ROOT"
	rm -f "$MOCK_CALLS_LOG" "$LIST"
}

# the library, for the pure functions
lib() {
	(
		set -u
		# shellcheck disable=SC1091
		for f in paths common os state schema config torrent; do source "$REPO_DIR/lib/$f.sh" 2>/dev/null; done
		"$@"
	)
}

@test "task 89: torrent_parse keeps public hosts and addresses, drops private ones and junk" {
	run lib bash -c "source $REPO_DIR/lib/torrent.sh; torrent_parse <'$LIST' | sort -u"
	[ "$status" -eq 0 ]
	[[ "$output" == *"host tracker.example-one.org"* ]]
	[[ "$output" == *"host tracker.example-two.net"* ]]
	[[ "$output" == *"host tracker.example-three.com"* ]]
	[[ "$output" == *"host router.bittorrent.com"* ]]
	[[ "$output" == *"ip 93.184.216.34 6969"* ]]
	[[ "$output" == *"ip 93.184.216.34 1337"* ]]
	[[ "$output" == *"ip 2606:2800:220:1::1 6969"* ]]
	[[ "$output" != *"10.0.0.5"* ]]
	[[ "$output" != *"127.0.0.1"* ]]
	[[ "$output" != *"192.168.1.9"* ]]
	[[ "$output" != *"bad_host"* ]]
	[[ "$output" != *"localhost"* ]]
}

@test "task 89: the rules always hold the rules that need no list, and sids stay in the range" {
	: >"$DPISTACK_ROOT/h"
	: >"$DPISTACK_ROOT/i"
	run lib torrent_render_rules "$DPISTACK_ROOT/h" "$DPISTACK_ROOT/i" 0
	[ "$status" -eq 0 ]
	[[ "$output" == *"BitTorrent peer handshake"* ]]
	[[ "$output" == *"UDP tracker request"* ]]
	[[ "$output" == *"HTTP tracker announce"* ]]
	[[ "$output" != *"nDPI classified"* ]]
	[[ "$output" != *"bittorrent-dht"* ]]
	for sid in $(grep -o 'sid:[0-9]*' <<<"$output" | cut -d: -f2); do
		[ "$sid" -ge 9200000 ] && [ "$sid" -le 9299999 ]
	done
}

@test "task 89: nDPI and DHT keyword rules appear only when asked for" {
	: >"$DPISTACK_ROOT/h"
	: >"$DPISTACK_ROOT/i"
	run lib torrent_render_rules "$DPISTACK_ROOT/h" "$DPISTACK_ROOT/i" 1 1
	[[ "$output" == *"nDPI classified a TCP flow"* ]]
	[[ "$output" == *"nDPI classified a UDP flow"* ]]
	[[ "$output" == *"DHT announce_peer request"* ]]
}

@test "task 89: hosts and addresses become DNS, TLS, HTTP and address rules" {
	printf 'dht router.bittorrent.com\nhost tracker.example-one.org\n' >"$DPISTACK_ROOT/h"
	printf '93.184.216.34 1337,6969\n' >"$DPISTACK_ROOT/i"
	run lib torrent_render_rules "$DPISTACK_ROOT/h" "$DPISTACK_ROOT/i" 0
	[[ "$output" == *'DNS lookup of router.bittorrent.com'* ]]
	[[ "$output" != *'TLS to tracker router.bittorrent.com'* ]]
	[[ "$output" == *'TLS to tracker tracker.example-one.org'* ]]
	[[ "$output" == *'HTTP to tracker tracker.example-one.org'* ]]
	[[ "$output" == *'-> 93.184.216.34 [1337,6969]'* ]]
}

@test "task 89: update downloads, writes the rules, status and the age mark; a second run changes nothing" {
	run "$CTL" torrent-lists update
	[ "$status" -eq 0 ]
	[[ "$output" == *"updated"* ]]
	[ -f "$RULES" ]
	grep -q 'DNS lookup of router.bittorrent.com' "$RULES"
	grep -q 'DNS lookup of tracker.example-one.org' "$RULES"
	[ -f "$TDIR/updated" ]
	[ "$(jq -r .result "$TDIR/status.json")" = "ok" ]
	run "$CTL" torrent-lists update
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
}

@test "task 89: the verb is audited only for update, status says what is there" {
	run "$CTL" torrent-lists status
	[ "$status" -eq 0 ]
	[[ "$output" == *"not downloaded yet"* ]]
	"$CTL" torrent-lists update
	run "$CTL" torrent-lists status --json
	[ "$(jq -r .enabled <<<"$output")" = "true" ]
	[ "$(jq -r '.hosts > 3' <<<"$output")" = "true" ]
	[ "$(jq -r '.age_seconds != null' <<<"$output")" = "true" ]
}

@test "task 89: no list reachable and no earlier copy fails and leaves no age mark" {
	MOCK_CURL_FAIL_MATCH="https://" run "$CTL" torrent-lists update
	[ "$status" -eq 1 ]
	[ ! -f "$TDIR/updated" ]
	[ "$(jq -r .result "$TDIR/status.json")" = "failed" ]
}

@test "task 89: a source that fails later keeps its last good copy" {
	"$CTL" torrent-lists update
	before=$(grep -c '^alert' "$RULES")
	MOCK_CURL_FAIL_MATCH="https://" run "$CTL" torrent-lists update
	[ "$status" -eq 0 ]
	[ "$(grep -c '^alert' "$RULES")" -eq "$before" ]
}

@test "task 89: a page that holds no tracker is not taken as a list" {
	printf '<html>blocked</html>\n' >"$LIST"
	run "$CTL" torrent-lists update
	[ "$status" -eq 1 ]
}

@test "task 89: Suricata refusing the new file puts the old one back" {
	"$CTL" torrent-lists update
	cp "$RULES" "$DPISTACK_ROOT/good"
	# a suricata that rejects the rules; the curl mock keeps working
	mkdir -p "$DPISTACK_ROOT/fakebin"
	printf '#!/usr/bin/env bash\n[[ "$1" == "-T" ]] && exit 1\nexit 0\n' >"$DPISTACK_ROOT/fakebin/suricata"
	chmod +x "$DPISTACK_ROOT/fakebin/suricata"
	printf 'udp://tracker.another-one.org:80/announce\n' >"$LIST"
	PATH="$DPISTACK_ROOT/fakebin:$PATH" run "$CTL" torrent-lists update
	[ "$status" -eq 1 ]
	cmp "$RULES" "$DPISTACK_ROOT/good"
}

@test "task 89: TORRENT_LISTS=off makes the verb say so and exit 4" {
	echo 'TORRENT_LISTS=off' >"$CONF_FILE"
	run "$CTL" torrent-lists update
	[ "$status" -eq 4 ]
	[ ! -f "$RULES" ]
}

@test "task 89: own lists replace the standard ones; unsafe addresses are refused by the schema" {
	echo 'TORRENT_LISTS_URLS=https://lists.example.org/a.txt' >"$CONF_FILE"
	"$CTL" torrent-lists update
	grep -q 'https://lists.example.org/a.txt' "$MOCK_CALLS_LOG"
	run grep -q 'ngosang' "$MOCK_CALLS_LOG"
	[ "$status" -ne 0 ]
	run "$CTL" settings set TORRENT_LISTS_URLS 'https://x.org/a;rm -rf /'
	[ "$status" -ne 0 ]
	run "$CTL" settings set TORRENT_LISTS_CALENDAR hourly
	[ "$status" -ne 0 ]
}

@test "task 89: install lists the file in suricata.yaml and sets the daily timer" {
	run bash "$REPO_DIR/install.sh" install -y --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[ "$status" -eq 0 ]
	grep -q '^  - dpistack-torrent.rules$' "$DPISTACK_ROOT/etc/suricata/suricata.yaml"
	[ -f "$RULES" ]
	grep -q '^OnCalendar=daily$' "$DPISTACK_ROOT/etc/systemd/system/dpistack-torrent.timer"
	grep -q 'torrent-lists update' "$DPISTACK_ROOT/etc/systemd/system/dpistack-torrent.service"
}

@test "task 89: install with TORRENT_LISTS=off lists no file and makes no timer" {
	run bash "$REPO_DIR/install.sh" install -y --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set TORRENT_LISTS=off
	[ "$status" -eq 0 ]
	run grep -q 'dpistack-torrent.rules' "$DPISTACK_ROOT/etc/suricata/suricata.yaml"
	[ "$status" -ne 0 ]
	[ ! -f "$DPISTACK_ROOT/etc/systemd/system/dpistack-torrent.timer" ]
}

@test "task 89: a weekly calendar reaches the timer" {
	run bash "$REPO_DIR/install.sh" install -y --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set TORRENT_LISTS_CALENDAR=weekly
	[ "$status" -eq 0 ]
	grep -q '^OnCalendar=weekly$' "$DPISTACK_ROOT/etc/systemd/system/dpistack-torrent.timer"
}

@test "task 89: install does not fail when the lists cannot be downloaded" {
	MOCK_CURL_FAIL_MATCH="raw.githubusercontent.com" run bash "$REPO_DIR/install.sh" install -y --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[ "$status" -eq 0 ]
	[ -f "$RULES" ]
	grep -q 'BitTorrent peer handshake' "$RULES"
}

@test "task 89: uninstall removes the torrent timer and its service" {
	run bash "$REPO_DIR/install.sh" install -y --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[ "$status" -eq 0 ]
	[ -f "$DPISTACK_ROOT/etc/systemd/system/dpistack-torrent.timer" ]
	run bash "$REPO_DIR/install.sh" uninstall -y
	[ "$status" -eq 0 ]
	[ ! -f "$DPISTACK_ROOT/etc/systemd/system/dpistack-torrent.timer" ]
	[ ! -f "$DPISTACK_ROOT/etc/systemd/system/dpistack-torrent.service" ]
}
