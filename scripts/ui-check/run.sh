#!/usr/bin/env bash
# run.sh [output directory] - builds the panel, starts it with a stub of the
# dpistack command (canned answers) and runs check.mjs against it. Needs Go and
# Node; the browser comes from the npm package @sparticuz/chromium.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="${1:-$here/shots}"
port="${UI_CHECK_PORT:-9800}"
work="$(mktemp -d)"
panel_pid=""
cleanup() {
	[[ -z "$panel_pid" ]] || kill "$panel_pid" 2>/dev/null || true
	rm -rf "$work"
}
trap cleanup EXIT

# UI_CHECK_GOFLAGS: extra flags for go build (a sandbox without the module proxy)
# shellcheck disable=SC2086
(cd "$root/panel" && go build ${UI_CHECK_GOFLAGS:-} -o "$work/panel" ./cmd/panel)

# the password of the Go tests ("correct horse") and a stub of the command
# shellcheck disable=SC2016 # a hash, not an expansion
printf '%s\n' '$argon2id$v=19$m=16384,t=3,p=4$c2FsdHNhbHRzYWx0c2FsdA$06P4n5MT+1p4xkEaN81bac/LFLj2y/TdZ8HFiBx7mOc' >"$work/panel.auth"
cat >"$work/ctl" <<'STUB'
#!/bin/sh
case "$*" in
*pcap*status*) echo '{"mode":"off"}' ;;
*exceptions*mark*) cat >/dev/null; echo "[]" ;;
*settings*list*) cat "$(dirname "$0")/settings.json" ;;
*alerts*deliveries*) echo '{"deliveries":[]}' ;;
*alerts*test*) exit 0 ;;
*alerts*list*) cat "$(dirname "$0")/alerts-list.sample.json" ;;
*alerts*history*) cat "$(dirname "$0")/alerts-history.sample.json" ;;
*config-read*suricata.yaml*) cat "$(dirname "$0")/suricata.sample.yaml" ;;
*config-read*ntopng.conf*) cat "$(dirname "$0")/ntopng.sample.conf" ;;
*config-read*local.rules*) cat "$(dirname "$0")/local.sample.rules" ;;
*config-read*) cat "$(dirname "$0")/dpistack.sample.conf" ;;
*rules-local*check*) cat >/dev/null; echo '{"ok":true,"rules":4,"problems":[],"warnings":[],"suricata":{"ok":true,"run":true}}' ;;
*rules*stats*) cat "$(dirname "$0")/rules-stats.sample.json" ;;
*rules*history*) cat "$(dirname "$0")/rules-history.sample.json" ;;
*rules*facets*) cat "$(dirname "$0")/rules-facets.sample.json" ;;
*rules*find*) cat "$(dirname "$0")/rules-find.sample.json" ;;
*security*check*) cat "$(dirname "$0")/security-check.sample.json" ;;
*mode*status*) echo '{"mode":"ips","method":"nfq","pending":false,"remaining_sec":0}' ;;
*ips*status*) cat "$(dirname "$0")/ips-status.sample.json" ;;
report*) cat "$(dirname "$0")/report.sample.json" ;;
devices*) cat "$(dirname "$0")/devices.sample.json" ;;
*backup*list*) cat "$(dirname "$0")/backups.sample.json" ;;
logs*) cat "$(dirname "$0")/logs.sample.txt" ;;
*status*) cat <<'JSON'
{"components":[
{"id":"suricata","runtime":"native","state":"active","enabled":true,"version":"8.0.8"},
{"id":"evebox","runtime":"native","state":"active","enabled":true,"version":"1:0.31.0"},
{"id":"ntopng","runtime":"native","state":"active","enabled":true,"version":"7.0.261106-29868"},
{"id":"redis","runtime":"native","state":"active","enabled":true,"version":"5:8.0.2"},
{"id":"panel","runtime":"native","state":"active","enabled":true,"version":""},
{"id":"watch","runtime":"native","state":"inactive","enabled":true,"version":""},
{"id":"rules","runtime":"native","state":"failed","enabled":true,"version":""}],"ndpi_plugin":"loaded"}
JSON
	;;
*) echo '{}' ;;
esac
STUB
cp "$here/settings.json" "$work/settings.json"
# The history of the panel keeps 7 days, answers for 1 hour to 7 days and drops
# a flow from the future, so the sample has to sit close to now whatever day
# and hour the check runs: every timestamp moves by the same amount, to put
# the newest event one hour back (the order and the spaces between them stay).
newest=$(jq -rs '[.[] | .timestamp | sub("\\.[0-9]+\\+0000$"; "Z") | fromdate] | max' "$here/eve.sample.json")
shift_by=$(($(date -u +%s) - 3600 - newest))
jq -c --argjson d "$shift_by" '.timestamp |= ((sub("\\.[0-9]+\\+0000$"; "Z") | fromdate) + $d | strftime("%Y-%m-%dT%H:%M:%S.000000+0000"))' "$here/eve.sample.json" >"$work/eve.json"
# A rotated flow with adjacent 64-bit IDs, outside the live reader.
# Write decimal literals directly so jq cannot round the fixture.
past=$(date -u -d '8 days ago' +%FT%TZ)
gzip >"$work/eve.json.1.gz" <<JSON
{"timestamp":"$past","event_type":"alert","flow_id":18446744073709551615,"src_ip":"192.0.2.1","dest_port":8443,"alert":{"signature":"Archive fixture","signature_id":9997771,"category":"Parity fixture","severity":2}}
{"timestamp":"$past","event_type":"flow","flow_id":18446744073709551615,"src_ip":"192.0.2.1","dest_port":8443}
{"timestamp":"$past","event_type":"flow","flow_id":18446744073709551614,"src_ip":"192.0.2.2","dest_port":8443}
JSON
cp "$here/audit.sample.jsonl" "$work/audit.jsonl"
cp "$here/suricata.sample.yaml" "$here/local.sample.rules" "$here/dpistack.sample.conf" "$here/alerts-list.sample.json" "$here/alerts-history.sample.json" "$here/logs.sample.txt" "$here/backups.sample.json" "$here/ips-status.sample.json" "$here/report.sample.json" "$here/devices.sample.json" "$here/ntopng.sample.conf" "$here/rules-stats.sample.json" "$here/rules-history.sample.json" "$here/rules-facets.sample.json" "$here/rules-find.sample.json" "$here/security-check.sample.json" "$work/"
chmod +x "$work/ctl"
cat >"$work/health.json" <<JSON
{"ts":"$(date -u +%FT%TZ)","overall":"ok","checks":[{"id":"suricata.capture","status":"ok","value":"","detail":"traffic between other hosts is seen: 12 of 20 events in the last 15 minutes, 3 local hosts other than this machine","since":"$(date -u +%FT%TZ)"}]}
JSON

"$work/panel" -addr "127.0.0.1:$port" -auth-file "$work/panel.auth" -users-file "$work/none.json" \
	-audit-file "$work/audit.jsonl" -eve-file "$work/eve.json" -health-file "$work/health.json" -ctl "$work/ctl" -sudo=false \
	-flow-store-dir "$work/flow-store" -iface-step 1s -version 0.0.0 -update-url off >"$work/panel.log" 2>&1 &
panel_pid=$!
sleep 2

(cd "$here" && npm ci --silent --no-audit --no-fund)
(cd "$here" && node check.mjs "http://127.0.0.1:$port/" "$out")
