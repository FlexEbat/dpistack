#!/usr/bin/env bats

setup() {
	ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	CTL="$ROOT/tests/helpers/verbs"
	export DPISTACK_ROOT="$BATS_TEST_TMPDIR"
	export DPISTACK_CALLER=panel
	mkdir -p "$DPISTACK_ROOT/etc/dpistack" "$DPISTACK_ROOT/var/lib/dpistack"
}

@test "assets tag stores a set and an empty set clears it" {
	file="$DPISTACK_ROOT/var/lib/dpistack/assets.json"
	"$CTL" assets tag <<<'{"address":"10.0.0.1","tags":["lab","lab"]}'
	jq -e '.["10.0.0.1"]==["lab"]' "$file"
	run "$CTL" assets tag <<<'{"address":"10.0.0.1","tags":["two words"]}'
	[ "$status" -ne 0 ]
	"$CTL" assets tag <<<'{"address":"10.0.0.1","tags":[]}'
	jq -e 'length==0' "$file"
}

@test "internal SNMP operations preserve other secrets and reject ordinary CLI reads" {
	file="$DPISTACK_ROOT/etc/dpistack/secrets.conf"
	echo 'METRICS_TOKEN=keep' >"$file"
	"$CTL" snmp set <<<'{"name":"lab","credentials":{"Community":"example"}}'
	[ "$(stat -c %a "$file")" = 600 ]
	"$CTL" snmp get <<<'{"name":"lab"}' | jq -e '.Community=="example"'
	run env -u DPISTACK_CALLER "$CTL" snmp get <<<'{"name":"lab"}'
	[ "$status" -ne 0 ]
	"$CTL" snmp delete <<<'{"name":"lab"}'
	[ "$(cat "$file")" = METRICS_TOKEN=keep ]
}

@test "a monitor failure is one actionable alert until recovery" {
	for i in 1 2; do
		"$CTL" alerts monitor <<<'{"kind":"tcp","name":"lab","failing":true}'
	done
	file="$DPISTACK_ROOT/var/lib/dpistack/monitor-alerts.json"
	jq -e 'length==1 and .["monitor:tcp:lab"].source=="monitor"' "$file"
	"$CTL" alerts list --source monitor --json | jq -e '.. | objects | select(.key=="monitor:tcp:lab")'
	"$CTL" alerts monitor <<<'{"kind":"tcp","name":"lab","failing":false}'
	jq -e 'length==0' "$file"
}
