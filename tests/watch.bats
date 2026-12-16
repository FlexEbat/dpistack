#!/usr/bin/env bats
# Covers the watchdog, criteria 1-8: dpistack-watch and `dpistack health`.
# systemctl, ss and df are fakes; the clock is pinned with DPISTACK_NOW
# and file ages are set with touch, so threshold edges are exact.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	WATCH="$REPO_DIR/bin/dpistack-watch"
	CTL="$REPO_DIR/tests/helpers/verbs"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	NOW=1790000000
	export DPISTACK_NOW="$NOW"
	CONF_FILE="$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	EVE="$DPISTACK_ROOT/var/log/suricata/eve.json"
	RULES="$DPISTACK_ROOT/var/lib/suricata/rules/suricata.rules"
	HEALTH="$DPISTACK_ROOT/var/lib/dpistack/health.json"
	EVENTS="$DPISTACK_ROOT/var/lib/dpistack/events.jsonl"
	mkdir -p "$(dirname "$CONF_FILE")" "$(dirname "$EVE")" "$(dirname "$RULES")" \
		"$DPISTACK_ROOT/var/lib/evebox"
	: >"$CONF_FILE"
	echo '{"event_type":"stats"}' >"$EVE"
	: >"$RULES"
	touch -d "@$((NOW - 10))" "$EVE" "$RULES"

	FAKE_BIN="$(mktemp -d)"
	CALLS="$(mktemp)"
	export CALLS
	FAKE_UNITS="suricata.service evebox.service ntopng.service redis-server.service dpistack-panel.service"
	export FAKE_UNITS
	cat >"$FAKE_BIN/systemctl" <<'FAKE'
#!/usr/bin/env bash
case "$1" in
show)
	unit="${@: -1}"
	if [[ " $FAKE_UNITS " == *" $unit "* ]]; then echo loaded; else echo not-found; fi
	;;
is-active)
	if [[ " ${FAKE_FAILED:-} " == *" ${@: -1} "* ]]; then echo failed; exit 3; fi
	if [[ " ${FAKE_STOPPED:-} " == *" ${@: -1} "* ]]; then echo inactive; exit 3; fi
	echo active
	;;
is-enabled) exit 0 ;;
*) echo "systemctl $*" >>"$CALLS" ;;
esac
FAKE
	# ss -ltn: listens on the ports named in FAKE_LISTEN.
	cat >"$FAKE_BIN/ss" <<'FAKE'
#!/usr/bin/env bash
echo "State Recv-Q Send-Q Local Address:Port Peer Address:Port"
for p in ${FAKE_LISTEN:-5636 3000 6379 9800}; do
	echo "LISTEN 0 128 127.0.0.1:$p 0.0.0.0:*"
done
FAKE
	# df -P <dir>: 10000 blocks total; the free share comes from the
	# variable named after the directory (suricata log dir or evebox data).
	cat >"$FAKE_BIN/df" <<'FAKE'
#!/usr/bin/env bash
dir="${@: -1}"
avail=5000
[[ "$dir" == *suricata* ]] && avail="${FAKE_DF_SURICATA:-5000}"
[[ "$dir" == *evebox* ]] && avail="${FAKE_DF_EVEBOX:-5000}"
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/fake 10000 $((10000 - avail)) $avail 50% $dir"
FAKE
	printf '#!/usr/bin/env bash\nexit 0\n' >"$FAKE_BIN/logger"
	chmod +x "$FAKE_BIN"/*
	ln -s "$REPO_DIR/tests/mocks/ip" "$FAKE_BIN/ip"
	PATH="$FAKE_BIN:$PATH"
	export PATH
}

teardown() {
	rm -rf "$DPISTACK_ROOT" "$FAKE_BIN"
	rm -f "$CALLS"
}

# field <check-id> <field> - one value from health.json
field() {
	jq -r --arg id "$1" ".checks[] | select(.id == \$id) | .$2" "$HEALTH"
}

stats_line() {
	echo "{\"timestamp\":\"t\",\"event_type\":\"stats\",\"stats\":{\"capture\":{\"kernel_packets\":$1,\"kernel_drops\":$2}}}" >>"$EVE"
}

@test "criterion 2: a stopped suricata is crit in one run, a running one is ok" {
	run "$WATCH"
	[ "$status" -eq 0 ]
	[ "$(field suricata.process status)" = "ok" ]

	FAKE_STOPPED="suricata.service" run "$WATCH"
	[ "$(field suricata.process status)" = "crit" ]
	[ "$(field suricata.process value)" = "inactive" ]
	FAKE_FAILED="suricata.service" run "$WATCH"
	[ "$(field suricata.process status)" = "crit" ]
}

@test "criterion 1: a component that is not installed gets na" {
	FAKE_UNITS="suricata.service" run "$WATCH"
	[ "$(field evebox.process status)" = "na" ]
	[ "$(field evebox.port status)" = "na" ]
	[ "$(jq -r '.overall' "$HEALTH")" = "ok" ]
}

@test "criterion 1: ports are warn for the first two missing runs, crit from the third" {
	FAKE_LISTEN="3000 6379 9800" run "$WATCH"
	[ "$(field evebox.port status)" = "warn" ]
	FAKE_LISTEN="3000 6379 9800" run "$WATCH"
	[ "$(field evebox.port status)" = "warn" ]
	FAKE_LISTEN="3000 6379 9800" run "$WATCH"
	[ "$(field evebox.port status)" = "crit" ]
	# Listening again resets the count.
	run "$WATCH"
	[ "$(field evebox.port status)" = "ok" ]
	FAKE_LISTEN="3000 6379 9800" run "$WATCH"
	[ "$(field evebox.port status)" = "warn" ]
}

@test "criterion 1 and 3: eve age exactly at WATCH_EVE_STALE_SEC is crit, one second less is ok" {
	touch -d "@$((NOW - 299))" "$EVE"
	run "$WATCH"
	[ "$(field suricata.eve_fresh status)" = "ok" ]
	touch -d "@$((NOW - 300))" "$EVE"
	run "$WATCH"
	[ "$(field suricata.eve_fresh status)" = "crit" ]
	rm -f "$EVE"
	run "$WATCH"
	[ "$(field suricata.eve_fresh status)" = "warn" ]
}

@test "criterion 3: EVE_FILE=no or no stats in EVE_TYPES gives na, and overall ignores it" {
	touch -d "@$((NOW - 9999))" "$EVE"
	echo 'EVE_FILE=no' >"$CONF_FILE"
	run "$WATCH"
	[ "$(field suricata.eve_fresh status)" = "na" ]
	[ "$(field suricata.drop_rate status)" = "na" ]
	[ "$(jq -r '.overall' "$HEALTH")" = "ok" ]

	echo 'EVE_TYPES=alert,dns' >"$CONF_FILE"
	run "$WATCH"
	[ "$(field suricata.eve_fresh status)" = "na" ]
	[ "$(field suricata.drop_rate status)" = "na" ]
}

@test "capture warns only on own traffic and recovers without replacing manual test results" {
	export MOCK_IP_OWN="inet 192.168.10.5/24"
	echo 'EVE_TYPES=flow' >"$CONF_FILE"
	run "$WATCH"
	[ "$status" -eq 0 ]
	[ "$(field suricata.capture status)" = na ]
	ts="$(date -u -d "@$NOW" +%Y-%m-%dT%H:%M:%S+0000)"
	echo "{\"timestamp\":\"$ts\",\"src_ip\":\"192.168.10.5\",\"dest_ip\":\"192.168.10.8\"}" >>"$EVE"
	run "$WATCH"
	[ "$status" -eq 0 ]
	[ "$(field suricata.capture status)" = warn ]
	[[ "$(field suricata.capture detail)" == *"other hosts are not seen"* ]]
	echo "{\"timestamp\":\"$ts\",\"src_ip\":\"192.168.10.7\",\"dest_ip\":\"192.168.10.8\"}" >>"$EVE"
	run "$WATCH"
	[ "$status" -eq 0 ]
	[ "$(field suricata.capture status)" = ok ]
	[[ "$(field suricata.capture detail)" == *"2 local hosts"* ]]
	[ ! -e "$DPISTACK_ROOT/var/lib/dpistack/tests-last.json" ]
	echo 'EVE_FILE=no' >"$CONF_FILE"
	run "$WATCH"
	[ "$(field suricata.capture status)" = na ]
}

@test "criterion 1: drop rate edges, WARN 1 and CRIT 5" {
	for case in "99 ok" "100 warn" "499 warn" "500 crit"; do
		set -- $case
		echo '{"event_type":"stats"}' >"$EVE"
		stats_line 1000 0
		stats_line 11000 "$1"
		touch -d "@$((NOW - 10))" "$EVE"
		run "$WATCH"
		[ "$(field suricata.drop_rate status)" = "$2" ]
	done
	[ "$(field suricata.drop_rate value)" = "5.00" ]
	[ "$(jq -r '.overall' "$HEALTH")" = "crit" ]
	# task 59: the message says which keys reduce drops
	[[ "$(field suricata.drop_rate detail)" == *"drops 5.00%; to reduce them raise CAPTURE_THREADS, CAPTURE_RING_SIZE or the memcaps, and set NIC_OFFLOADS_OFF=yes"* ]]
}

@test "criterion 4: a counter reset is not a false drop rate" {
	echo '{"event_type":"stats"}' >"$EVE"
	stats_line 5000000 40000
	stats_line 1200 10
	touch -d "@$((NOW - 10))" "$EVE"
	run "$WATCH"
	[ "$(field suricata.drop_rate status)" = "ok" ]
	[[ "$(field suricata.drop_rate detail)" == *"were reset"* ]]

	# One stats event is not enough to compute anything.
	echo '{"event_type":"stats"}' >"$EVE"
	stats_line 1000 0
	touch -d "@$((NOW - 10))" "$EVE"
	run "$WATCH"
	[ "$(field suricata.drop_rate status)" = "na" ]
}

@test "criterion 5: disk.free takes the worst of several paths and names it" {
	FAKE_DF_SURICATA=6000 FAKE_DF_EVEBOX=1400 run "$WATCH"
	[ "$(field disk.free status)" = "warn" ]
	[[ "$(field disk.free detail)" == *"/var/lib/evebox"* ]]
	[ "$(field disk.free value)" = "14.00" ]

	FAKE_DF_SURICATA=400 FAKE_DF_EVEBOX=9000 run "$WATCH"
	[ "$(field disk.free status)" = "crit" ]
	[[ "$(field disk.free detail)" == *"/var/log/suricata"* ]]
}

@test "criterion 1 and 5: disk edges, WARN 15 and CRIT 5 percent free" {
	for case in "1501 ok" "1500 warn" "501 warn" "500 crit"; do
		set -- $case
		FAKE_DF_SURICATA="$1" run "$WATCH"
		[ "$(field disk.free status)" = "$2" ]
	done
	# EveBox on elasticsearch has no local data dir to watch.
	echo 'EVEBOX_DB=elasticsearch' >"$CONF_FILE"
	echo 'EVEBOX_ES_URL=http://127.0.0.1:9200' >>"$CONF_FILE"
	FAKE_DF_EVEBOX=100 FAKE_DF_SURICATA=9000 run "$WATCH"
	[ "$(field disk.free status)" = "ok" ]
}

@test "criterion 1: rules age edges, WARN 10 and CRIT 30 days" {
	day=86400
	for case in "$((10 * day - 1)) ok" "$((10 * day)) warn" "$((30 * day - 1)) warn" "$((30 * day)) crit"; do
		set -- $case
		touch -d "@$((NOW - $1))" "$RULES"
		run "$WATCH"
		[ "$(field rules.age status)" = "$2" ]
	done
	echo 'RULES_UPDATE=off' >"$CONF_FILE"
	run "$WATCH"
	[ "$(field rules.age status)" = "na" ]
}

@test "criterion 6: health.json is valid, atomic, and since moves only when the status changes" {
	run "$WATCH"
	[ "$status" -eq 0 ]
	jq -e '.ts and .overall and (.checks | length > 0)' "$HEALTH" >/dev/null
	[ "$(field suricata.process since)" = "$(date -u -d "@$NOW" +%Y-%m-%dT%H:%M:%SZ)" ]
	[ -z "$(find "$(dirname "$HEALTH")" -name '.tmp.*' -o -name 'tmp.*')" ]
	for f in id status value detail since; do
		[ "$(jq "[.checks[] | has(\"$f\")] | all" "$HEALTH")" = "true" ]
	done

	DPISTACK_NOW=$((NOW + 60)) run "$WATCH"
	[ "$(jq -r '.ts' "$HEALTH")" = "$(date -u -d "@$((NOW + 60))" +%Y-%m-%dT%H:%M:%SZ)" ]
	[ "$(field suricata.process since)" = "$(date -u -d "@$NOW" +%Y-%m-%dT%H:%M:%SZ)" ]

	FAKE_STOPPED="suricata.service" DPISTACK_NOW=$((NOW + 120)) run "$WATCH"
	[ "$(field suricata.process since)" = "$(date -u -d "@$((NOW + 120))" +%Y-%m-%dT%H:%M:%SZ)" ]
}

@test "criterion 6: a status change writes one events.jsonl line, a steady status none" {
	run "$WATCH"
	[ ! -s "$EVENTS" ]
	FAKE_STOPPED="suricata.service" DPISTACK_NOW=$((NOW + 60)) run "$WATCH"
	FAKE_STOPPED="suricata.service" DPISTACK_NOW=$((NOW + 120)) run "$WATCH"
	[ "$(grep -c '"check":"suricata.process"' "$EVENTS")" -eq 1 ]
	line="$(grep '"check":"suricata.process"' "$EVENTS")"
	[ "$(echo "$line" | jq -r '.from')" = "ok" ]
	[ "$(echo "$line" | jq -r '.to')" = "crit" ]
}

@test "criterion 7: WATCH_AUTORESTART=yes restarts a failed component at most 3 times an hour" {
	echo 'WATCH_AUTORESTART=yes' >"$CONF_FILE"
	for i in 0 1 2 3 4; do
		FAKE_FAILED="suricata.service" DPISTACK_NOW=$((NOW + i * 60)) run "$WATCH"
	done
	[ "$(grep -c '^systemctl restart suricata.service$' "$CALLS")" -eq 3 ]

	# An hour after the first restart the window frees up again.
	FAKE_FAILED="suricata.service" DPISTACK_NOW=$((NOW + 3601)) run "$WATCH"
	[ "$(grep -c '^systemctl restart suricata.service$' "$CALLS")" -eq 4 ]
}

@test "criterion 7: with WATCH_AUTORESTART=no nothing is restarted" {
	FAKE_FAILED="suricata.service" run "$WATCH"
	FAKE_FAILED="suricata.service" DPISTACK_NOW=$((NOW + 60)) run "$WATCH"
	! grep -q '^systemctl restart' "$CALLS"
}

@test "criterion 8: ctl health runs the watchdog once and prints the same JSON" {
	run "$CTL" health --json
	[ "$status" -eq 0 ]
	[ "$output" = "$(cat "$HEALTH")" ]
	echo "$output" | jq -e '.checks | length > 0' >/dev/null

	run "$CTL" health
	[ "$status" -eq 0 ]
	[[ "$output" == *"suricata.process"* ]]
	run "$CTL" health --bogus
	[ "$status" -eq 2 ]
}

@test "two overlapping runs do not both write: the second exits quietly" {
	exec 9>"$DPISTACK_ROOT/var/lib/dpistack/.watch.lock" 2>/dev/null || {
		mkdir -p "$DPISTACK_ROOT/var/lib/dpistack"
		exec 9>"$DPISTACK_ROOT/var/lib/dpistack/.watch.lock"
	}
	flock -n 9
	run "$WATCH"
	[ "$status" -eq 0 ]
	[ ! -e "$HEALTH" ]
	exec 9>&-
}

@test "with ACCESS_MODE=nginx the port checks look at the services, not at nginx in front of them" {
	echo "ACCESS_MODE=nginx" >"$CONF_FILE"
	# Only nginx answers on the public ports: the services behind it are down.
	FAKE_LISTEN="3000 5636 9800 6379" run "$WATCH"
	[ "$(field ntopng.port status)" = "warn" ]
	[ "$(field ntopng.port value)" = "13000" ]
	[ "$(field panel.port value)" = "19800" ]
	FAKE_LISTEN="13000 15636 19800 6379" run "$WATCH"
	[ "$(field ntopng.port status)" = "ok" ]
	[ "$(field evebox.port status)" = "ok" ]
	[ "$(field panel.port status)" = "ok" ]
}

@test "redis.eve_stream is na when the Redis output is off" {
	run "$WATCH"
	[ "$(field redis.eve_stream status)" = "na" ]
}

@test "redis.eve_stream is ok while the stream is near its bound, warn at twice the bound or when it cannot be read" {
	printf 'EVE_REDIS=yes\nEVE_REDIS_MAXLEN=1000\n' >"$CONF_FILE"
	cat >"$FAKE_BIN/redis-cli" <<'FAKE'
#!/usr/bin/env bash
[[ "${FAKE_XLEN:-}" == "fail" ]] && exit 1
echo "${FAKE_XLEN:-0}"
FAKE
	chmod +x "$FAKE_BIN/redis-cli"
	FAKE_XLEN=1500 run "$WATCH"
	[ "$(field redis.eve_stream status)" = "ok" ]
	[ "$(field redis.eve_stream value)" = "1500" ]
	FAKE_XLEN=2000 run "$WATCH"
	[ "$(field redis.eve_stream status)" = "warn" ]
	[[ "$(field redis.eve_stream detail)" == *"the bound is 1000"* ]]
	FAKE_XLEN=fail run "$WATCH"
	[ "$(field redis.eve_stream status)" = "warn" ]
	[[ "$(field redis.eve_stream detail)" == *"cannot be read"* ]]
}

@test "redis.eve_stream is a warning when EVE_REDIS is set but this Suricata has no hiredis" {
	printf 'EVE_REDIS=yes\n' >"$CONF_FILE"
	printf '#!/usr/bin/env bash\necho 0\n' >"$FAKE_BIN/redis-cli"
	printf '#!/usr/bin/env bash\n[[ "$1" == "--build-info" ]] && echo "  hiredis support:   no"\nexit 0\n' >"$FAKE_BIN/suricata"
	chmod +x "$FAKE_BIN/redis-cli" "$FAKE_BIN/suricata"
	run "$WATCH"
	[ "$(field redis.eve_stream status)" = "warn" ]
	[[ "$(field redis.eve_stream detail)" == *"built without hiredis"* ]]
	# with hiredis the same empty stream is fine
	printf '#!/usr/bin/env bash\n[[ "$1" == "--build-info" ]] && echo "  hiredis support:   yes"\nexit 0\n' >"$FAKE_BIN/suricata"
	run "$WATCH"
	[ "$(field redis.eve_stream status)" = "ok" ]
}

@test "migrate.pending is na without an install, warn when an upgrade left work, ok when it is done" {
	run "$WATCH"
	[ "$(field migrate.pending status)" = "na" ]
	mkdir -p "$DPISTACK_ROOT/var/lib/dpistack"
	printf 'install.finished=yes\ninstall.version=0.49.0\n' >>"$DPISTACK_ROOT/var/lib/dpistack/state"
	run "$WATCH"
	[ "$(field migrate.pending status)" = "warn" ]
	[[ "$(field migrate.pending detail)" == *"sudo dpistack migrate"* ]]
	sed -i 's/^install.version=.*/install.version=99.0.0/' "$DPISTACK_ROOT/var/lib/dpistack/state"
	run "$WATCH"
	[ "$(field migrate.pending status)" = "ok" ]
}

@test "a status that cannot be read is a warning, not a healthy host" {
	local bad
	bad="$(mktemp)"
	printf '#!/usr/bin/env bash\necho "dpistack: broken" >&2\nexit 1\n' >"$bad"
	chmod +x "$bad"
	DPISTACK_BIN="$bad" FAKE_STOPPED="suricata.service" run "$WATCH"
	[ "$status" -eq 0 ]
	[ "$(field watch.status status)" = "warn" ]
	[ "$(jq -r '.overall' "$HEALTH")" = "warn" ]
	# the stopped Suricata could not be seen, and the host is not called ok
	rm -f "$bad"

	# the next run reads the states again: the warning clears and says so
	run "$WATCH"
	[ "$(field watch.status status)" = "ok" ]
	[ "$(field suricata.process status)" = "ok" ]
	[ "$(jq -r 'select(.check == "watch.status") | .kind' "$EVENTS" | tail -n 1)" = "recovery" ]
}

@test "a status that prints something that is not the component list is also a warning" {
	local bad
	bad="$(mktemp)"
	printf '#!/usr/bin/env bash\necho "not json"\n' >"$bad"
	chmod +x "$bad"
	DPISTACK_BIN="$bad" run "$WATCH"
	[ "$(field watch.status status)" = "warn" ]
	rm -f "$bad"
}

# geoip.age: the databases the timer renews by itself.
geoip_fixture() {
	# geoip_fixture <age in days> [last error]
	local dir="$DPISTACK_ROOT/var/lib/dpistack/geoip"
	mkdir -p "$dir/current"
	head -c 100 /dev/zero >"$dir/current/city.mmdb"
	jq -n --argjson u "$((NOW - $1 * 86400))" --arg e "${2:-}" '{version: 2, updated_epoch: $u, last_error: $e}' >"$dir/geoip.json"
}

@test "geoip.age: ok below 45 days, warn from 45, crit from 90" {
	day=86400
	for case in "44 ok" "45 warn" "89 warn" "90 crit"; do
		set -- $case
		geoip_fixture "$1"
		run "$WATCH"
		[ "$(field geoip.age status)" = "$2" ]
	done
	geoip_fixture 3
	run "$WATCH"
	[ "$(field geoip.age value)" = "3.00" ]
}

@test "geoip.age: a failed update is a warning with its reason, and a good one after it clears it" {
	geoip_fixture 2 "could not download the asn database"
	run "$WATCH"
	[ "$(field geoip.age status)" = "warn" ]
	[[ "$(field geoip.age detail)" == *"could not download the asn database"* ]]
	geoip_fixture 2
	run "$WATCH"
	[ "$(field geoip.age status)" = "ok" ]
}

@test "geoip.age: not set up is not applicable, tried without databases is a warning, GEOIP=off and GEOIP_UPDATE=off are not applicable" {
	run "$WATCH"
	[ "$(field geoip.age status)" = "na" ]
	mkdir -p "$DPISTACK_ROOT/var/lib/dpistack/geoip"
	jq -n '{version: 2, updated_epoch: 0, last_error: "could not download the city database"}' >"$DPISTACK_ROOT/var/lib/dpistack/geoip/geoip.json"
	run "$WATCH"
	[ "$(field geoip.age status)" = "warn" ]
	[[ "$(field geoip.age detail)" == *"no GeoIP databases yet: could not download the city database"* ]]
	geoip_fixture 100
	echo 'GEOIP=off' >"$CONF_FILE"
	run "$WATCH"
	[ "$(field geoip.age status)" = "na" ]
	echo 'GEOIP_UPDATE=off' >"$CONF_FILE"
	run "$WATCH"
	[ "$(field geoip.age status)" = "na" ]
}
