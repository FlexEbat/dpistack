#!/usr/bin/env bats

setup() {
	ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	CTL="$ROOT/tests/helpers/verbs"
	export DPISTACK_ROOT="$BATS_TEST_TMPDIR"
	export DPISTACK_CALLER=panel
	mkdir -p "$DPISTACK_ROOT/etc/dpistack" "$DPISTACK_ROOT/var/lib/dpistack"
}

@test "behaviour findings are idempotent and actionable" {
	local batch
	batch='[{"check":"scan","host":"10.0.0.1","time":'$(date +%s%N)',"peer":"10.0.0.2","value":"120"}]'
	"$CTL" alerts behaviour <<<"$batch"
	"$CTL" alerts behaviour <<<"$batch"
	"$CTL" alerts ack behaviour:scan:10.0.0.1 --by admin
	"$CTL" alerts list --range 24h --source behaviour --json | jq -e '.alerts|length==1 and .[0].state=="acknowledged" and .[0].range_count==1 and .[0].count_24h==1'
	"$CTL" exceptions preview suppress 0 --behaviour scan --scope panel --track src --ip 10.0.0.1 | jq -e '.total==1 and .hidden==1'
	run "$CTL" alerts behaviour <<<'[{"check":"bogus"}]'
	[ "$status" -ne 0 ]
}

@test "behaviour exceptions cannot affect another check or install engine suppressions" {
	run "$CTL" exceptions add suppress 0 --behaviour scan --scope engine
	[ "$status" -ne 0 ]
	"$CTL" exceptions add suppress 0 --behaviour scan --scope panel --track src --ip 10.0.0.1
	local stamp
	stamp=$(date +%s%N)
	"$CTL" alerts behaviour <<<"[{\"check\":\"scan\",\"host\":\"10.0.0.1\",\"value\":\"100\",\"time\":$stamp},{\"check\":\"dns\",\"host\":\"10.0.0.1\",\"value\":\"200\",\"time\":$stamp}]"
	"$CTL" exceptions suppressed 0 | jq -e '.size==1 and .rows[0].event.check=="scan"'
	"$CTL" alerts list --source behaviour --json | jq -e '.alerts|length==1 and .[0].key=="behaviour:dns:10.0.0.1"'
}
