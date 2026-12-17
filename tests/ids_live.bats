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

@test "Suricata loads the editor templates supported by the standalone engine" {
	command -v suricata >/dev/null || skip "Suricata is not installed"
	printf '192.0.2.1\n' >watchlist.lst
	touch classification.config reference.config
	cat >templates.yaml <<EOF2
%YAML 1.1
---
vars:
  address-groups:
    HOME_NET: "10.0.0.0/8"
    EXTERNAL_NET: "!\$HOME_NET"
classification-file: $PWD/classification.config
reference-config-file: $PWD/reference.config
app-layer:
  protocols:
    tls:
      ja3-fingerprints: yes
EOF2
	# 7.0.3 ignores "requires: keyword". Only load plugin rules if the
	# standalone engine exposes the keyword. All samples also run in rules_v2.
	suricata --list-keywords >keywords.txt
	jq -rs --rawfile keywords keywords.txt 'to_entries[]|select(.value.needs!="geoip")
		|select(.value.needs!="ndpi" or (.value.text | capture("requires: keyword (?<kw>[^;]+);").kw as $kw | $keywords | contains($kw)))|. as $e|.value|.sample.sid=(9001000+$e.key|tostring)|. as $r|.text|gsub("\\$\\{(?<n>\\w+)\\}";$r.sample[.n])' "$SCRIPT_DIR"/panel/web/rules/templates/*.json >templates.rules
	suricata -T -l "$PWD" -c "$PWD/templates.yaml" -S "$PWD/templates.rules"
}
