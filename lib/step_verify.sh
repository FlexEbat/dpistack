#!/usr/bin/env bash
# "verify" step and the checks behind `dpistack test` (section 10).
# The same functions serve the step (TEST_ON_INSTALL=yes) and the ctl
# command, so the two cannot drift apart.
#
# Callers set before verify_run:
#   VERIFY_HTTPS_URL  TEST_HTTPS_URL
#   VERIFY_BT_LIVE    TEST_BT_LIVE (yes|no)
#   VERIFY_IFACES     IFACES (comma list)

VERIFY_TESTS=(bittorrent https)

# The window of the capture check, and the most lines of eve.json it reads.
VERIFY_CAPTURE_MINUTES=15
VERIFY_CAPTURE_LINES=200000

# The panel cannot open netlink sockets. Only a fixed address listing
# runs in a separate, unprivileged unit. Discard partial output on error.
verify_capture_addresses() {
	local addresses
	if addresses=$(ip -o addr show 2>/dev/null); then
		printf '%s\n' "$addresses"
	elif declare -F restricted_caller >/dev/null && restricted_caller; then
		addresses=$(systemd-run --quiet --pipe --collect --wait \
			--property=DynamicUser=yes --property=NoNewPrivileges=yes \
			--property=CapabilityBoundingSet= --property=RestrictAddressFamilies=AF_NETLINK \
			--property=RuntimeMaxSec=5s -- /usr/sbin/ip -o addr show 2>/dev/null) || return 1
		printf '%s\n' "$addresses"
	else
		return 1
	fi
}

# verify_test_capture - does the sensor see traffic of other hosts, or only
# its own? A switch that does not mirror gives an interface the traffic of
# this machine plus broadcast and multicast. The proof of more is a unicast
# flow of which neither end is an address of this machine: counting "other
# addresses" would not do, because every connection of the machine itself has
# a remote end. Not in VERIFY_TESTS: it needs some minutes of real traffic,
# which a fresh install does not have.
verify_test_capture() {
	local eve own res total foreign lan now="${1:-$(date +%s)}"
	# The watchdog distinguishes an inconclusive window from own traffic.
	VERIFY_CAPTURE_STATE=na
	eve=$(path_suricata_eve_json)
	if [[ ! -f "$eve" ]]; then
		verify_set fail "$eve not found: Suricata writes no events, check that it is running and EVE_FILE is on"
		return 0
	fi
	# every address of this machine, and the broadcast addresses
	own=$(verify_capture_addresses |
		awk '{ for (i = 1; i < NF; i++) if ($i == "inet" || $i == "inet6" || $i == "brd") print $i, $(i + 1) }')
	if ! grep -q '^inet' <<<"$own"; then
		verify_set fail "the addresses of this machine could not be read (ip addr), so its own traffic cannot be told apart"
		return 0
	fi
	res=$(tail -n "$VERIFY_CAPTURE_LINES" "$eve" | jq -Rrn --arg own "$own" \
		--argjson since "$((now - VERIFY_CAPTURE_MINUTES * 60))" --argjson now "$now" '
		# Suricata may write an IPv6 address in full, ip writes it short
		def norm: ascii_downcase | split("/")[0] | split("%")[0]
			| if test(":") then
				(if test("::") then
					split("::") as $p
					| (($p[0] // "") | if . == "" then [] else split(":") end) as $a
					| (($p[1] // "") | if . == "" then [] else split(":") end) as $b
					| $a + [range(8 - ($a | length) - ($b | length)) | "0"] + $b
				else split(":") end)
				| map(("0000" + .)[-4:]) | join(":")
			  else . end;
		def epoch: (.[0:19] + "Z" | fromdateiso8601) as $t
			| (.[-5:] | if test("^[+-][0-9]{4}$") then
					(if .[0:1] == "-" then -1 else 1 end) * ((.[1:3] | tonumber) * 3600 + (.[3:5] | tonumber) * 60)
				else 0 end) as $off
			| $t - $off;
		def group: if test(":") then startswith("ff") or test("^[0:]+$")
			else . == "0.0.0.0" or endswith(".255") or ((split(".")[0] | tonumber? // 0) >= 224) end;
		def private: test("^(10\\.|192\\.168\\.|169\\.254\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|f[cd]|fe[89ab])");
		($own | split("\n") | map(split(" ")[1] // empty | norm) | map({(.): true}) | add // {}) as $mine
		| reduce (inputs | fromjson?
				| objects
				| select((.src_ip | type) == "string" and (.dest_ip | type) == "string")
				| (.timestamp // "" | try epoch catch 0) as $ts
				| select($ts >= $since and $ts <= $now)
				| [(.src_ip | norm), (.dest_ip | norm)]) as [$a, $b]
			({total: 0, foreign: 0, lan: {}};
				.total += 1
				| if ($a | group) or ($b | group) or $mine[$a] or $mine[$b] then .
				  else .foreign += 1
					| reduce ($a, $b | select(private)) as $h (.; .lan[$h] = true)
				  end)
		| "\(.total) \(.foreign) \(.lan | length)"' 2>/dev/null) || res=""
	read -r total foreign lan <<<"$res"
	if [[ -z "${lan:-}" ]]; then
		verify_set fail "$eve could not be read (jq is needed)"
	elif ((total == 0)); then
		verify_set fail "no events with addresses in the last $VERIFY_CAPTURE_MINUTES minutes: check that Suricata is running and that traffic reaches the capture interface"
	elif ((foreign == 0)); then
		VERIFY_CAPTURE_STATE=warn
		verify_set fail "only the traffic of this machine, broadcast and multicast in the last $VERIFY_CAPTURE_MINUTES minutes ($total events): other hosts are not seen. Use a switch mirror (SPAN) for local capture or choose gateway, bridge or tunnel in CAPTURE_TOPOLOGY"
	else
		# shellcheck disable=SC2034 # read by dpistack-watch
		VERIFY_CAPTURE_STATE=ok
		verify_set pass "traffic between other hosts is seen: $foreign of $total events in the last $VERIFY_CAPTURE_MINUTES minutes, $lan local hosts other than this machine"
	fi
}
VERIFY_DATA_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../tests/data" &>/dev/null && pwd)"
VERIFY_TEMPLATE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../templates" &>/dev/null && pwd)"
VERIFY_FAILED_NAMES=()
# Seconds to wait for a live event. The variable exists so tests do not
# sit through the 20 s of a real run.
VERIFY_WAIT="${DPISTACK_TEST_WAIT:-20}"

# shellcheck disable=SC2034 # set by the callers, read by the tests below
VERIFY_HTTPS_URL="" VERIFY_BT_LIVE="no" VERIFY_IFACES=""

# Result of the test that just ran.
VERIFY_STATUS=""
VERIFY_DETAIL=""

verify_json_escape() {
	local s="$1"
	s="${s//\\/\\\\}"
	s="${s//\"/\\\"}"
	s="${s//$'\n'/ }"
	s="${s//$'\t'/ }"
	printf '%s' "$s"
}

verify_set() {
	VERIFY_STATUS="$1"
	VERIFY_DETAIL="$2"
}

verify_p2p_enabled() {
	[[ -f "$(path_suricata_enable_conf)" ]] &&
		grep -qx 'group:emerging-p2p.rules' "$(path_suricata_enable_conf)"
}

verify_plugin_loaded() {
	[[ -e "$(path_suricata_ndpi_plugin)" ]]
}

verify_eve_size() {
	stat -c %s "$(path_suricata_eve_json)" 2>/dev/null || echo 0
}

# verify_eve_since <offset> - the part of the main eve.json written
# after <offset>; a shrunk file means rotation, so read it whole.
verify_eve_since() {
	local offset="$1" eve size
	eve=$(path_suricata_eve_json)
	size=$(verify_eve_size)
	((size < offset)) && offset=0
	tail -c +$((offset + 1)) "$eve" 2>/dev/null
}

# verify_bt_signature <eve-file> - first BitTorrent alert signature.
verify_bt_signature() {
	grep -E '"event_type": *"alert"' "$1" 2>/dev/null |
		grep -oE '"signature": *"[^"]*BitTorrent[^"]*"' | head -1 |
		sed -E 's/^"signature": *"//; s/"$//'
}

verify_test_bittorrent() {
	local p2p=0 plugin=0
	verify_p2p_enabled && p2p=1
	verify_plugin_loaded && plugin=1
	if ((!p2p && !plugin)); then
		verify_set skip "there are neither emerging-p2p rules nor the nDPI plugin: enable emerging-p2p (RULES_GROUPS) or NDPI_ENABLE=yes"
		return 0
	fi
	# The replay runs the host's suricata on a pcap. With Suricata in a
	# container there is none on the host and the container is busy
	# capturing: say so, do not report a missing package.
	if [[ "${CONF[SURICATA_RUNTIME]:-native}" == "docker" ]]; then
		verify_set skip "Suricata in a container: pcap replay on the host is unavailable; check events and alerts on live traffic (TEST_BT_LIVE=yes)"
		return 0
	fi
	if ! command -v suricata >/dev/null 2>&1; then
		verify_set fail "suricata is not installed"
		return 0
	fi
	local pcap="$VERIFY_DATA_DIR/bittorrent.pcap"
	if [[ ! -r "$pcap" ]]; then
		verify_set fail "$pcap not found"
		return 0
	fi

	local tmp rule_files plugins
	tmp=$(mktemp -d)
	rule_files=""
	if [[ -f "$(path_suricata_ruleset)" ]]; then
		rule_files="  - $(path_suricata_ruleset)"
	fi
	plugins=""
	if ((plugin)); then
		# With the plugin loaded the test brings its own rule: the plugin
		# adds no ndpi.* fields to EVE (A2), only the rule keywords.
		cat >"$tmp/dpistack-test.rules" <<'RULES'
alert tcp any any -> any any (msg:"dpistack test nDPI BitTorrent"; requires: keyword ndpi-protocol; ndpi-protocol:BitTorrent; sid:9000001; rev:1;)
RULES
		rule_files+="${rule_files:+$'\n'}  - $tmp/dpistack-test.rules"
		plugins=$'plugins:\n'"  - $(path_suricata_ndpi_plugin)"
	fi
	render_template "$VERIFY_TEMPLATE_DIR/suricata-test.yaml.tpl" \
		"RULE_DIR=$(dirname "$(path_suricata_ruleset)")" \
		"RULE_FILES=$rule_files" \
		"PLUGINS=$plugins" >"$tmp/suricata-test.yaml" || {
		rm -rf "$tmp"
		verify_set fail "could not prepare suricata-test.yaml"
		return 0
	}

	local out rc sig
	out=$(suricata -r "$pcap" -c "$tmp/suricata-test.yaml" -l "$tmp" -k none 2>&1)
	rc=$?
	sig=$(verify_bt_signature "$tmp/eve.json")
	rm -rf "$tmp"

	if [[ -z "$sig" ]]; then
		if ((rc != 0)); then
			verify_set fail "suricata -r exited with code $rc: $(printf '%s' "$out" | tail -1)"
		else
			verify_set fail "replaying bittorrent.pcap gave no BitTorrent alert: check that the emerging-p2p rules are loaded into suricata.rules or the nDPI plugin is connected"
		fi
		return 0
	fi
	verify_set pass "signature: $sig"
	[[ "$VERIFY_BT_LIVE" == "yes" ]] && verify_bittorrent_live "$pcap"
	return 0
}

# TEST_BT_LIVE=yes: the same pcap goes out of the first capture
# interface and the event is looked for in the main eve.json.
verify_bittorrent_live() {
	local pcap="$1" iface="${VERIFY_IFACES%%,*}" offset i
	if ! command -v tcpreplay >/dev/null 2>&1; then
		verify_set fail "TEST_BT_LIVE=yes, but tcpreplay is not installed"
		return 0
	fi
	offset=$(verify_eve_size)
	local -a replay=(tcpreplay)
	# The panel unit cannot open packet sockets. Keep that restriction and
	# delegate only this opt-in replay of the installed fixture to systemd.
	if [[ -z "${DPISTACK_ROOT:-}" ]] && restricted_caller; then
		[[ "$iface" =~ ^[[:alnum:]_.:-]{1,15}$ && "$pcap" == "$VERIFY_DATA_DIR/bittorrent.pcap" ]] || return 1
		replay=(systemd-run --quiet --wait --collect --pipe --property=RuntimeMaxSec=30s --property=NoNewPrivileges=yes --property=CapabilityBoundingSet=CAP_NET_RAW -- /usr/bin/tcpreplay)
	fi
	if ! "${replay[@]}" -i "$iface" "$pcap" >/dev/null 2>&1; then
		verify_set fail "tcpreplay could not send the pcap to $iface"
		return 0
	fi
	for ((i = 0; i < VERIFY_WAIT; i++)); do
		if verify_eve_since "$offset" | grep -E '"event_type": *"alert"' | grep -qF 'BitTorrent'; then
			verify_set pass "$VERIFY_DETAIL; live run through $iface: an event in eve.json"
			return 0
		fi
		sleep 1
	done
	verify_set fail "the offline check passed, but the live eve.json has no alert after tcpreplay on $iface: check that Suricata captures $iface (IFACES) and that $(path_suricata_test_rules) is loaded (run dpistack reconfigure after setting TEST_BT_LIVE=yes)"
}

verify_url_host() {
	printf '%s' "$1" | sed -E 's#^[A-Za-z][A-Za-z0-9+.-]*://##; s#^[^@/]*@##; s#[/?\#].*$##; s#:[0-9]+$##'
}

verify_test_https() {
	local url="$VERIFY_HTTPS_URL" host eve offset i cerr rc
	host=$(verify_url_host "$url")
	if [[ -z "$host" ]]; then
		verify_set fail "TEST_HTTPS_URL has no host: $url"
		return 0
	fi
	eve=$(path_suricata_eve_json)
	if [[ ! -f "$eve" ]]; then
		verify_set fail "$eve not found: Suricata writes no events, check that it is running and EVE_FILE is on"
		return 0
	fi

	offset=$(verify_eve_size)
	# --max-time keeps a hung network from blocking the panel request.
	# `--` so a URL can never be read as an option.
	cerr=$(curl -sS --max-time 15 -o /dev/null -- "$url" 2>&1)
	rc=$?
	if ((rc != 0)); then
		verify_set fail "curl failed (code $rc): $(printf '%s' "$cerr" | head -1)"
		return 0
	fi

	for ((i = 0; i < VERIFY_WAIT; i++)); do
		if verify_eve_since "$offset" | grep -F '"event_type":"tls"' | grep -qF "\"sni\":\"$host\""; then
			verify_set pass "tls event with sni=$host received"
			return 0
		fi
		sleep 1
	done

	local default_if hint="" seen
	default_if=$(ip -4 route show default 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "dev") {print $(i + 1); exit}}')
	if [[ -n "$default_if" && ",$VERIFY_IFACES," != *",$default_if,"* ]]; then
		hint="curl goes through $default_if, while Suricata listens on $VERIFY_IFACES: the packets are not seen"
	else
		# The count tells a capture that sees nothing from a capture whose packets
		# are not parsed as TLS; both used to end in the same sentence.
		seen=$(verify_eve_since "$offset" | grep -c '"event_type"' || true)
		if [[ "${seen:-0}" == 0 ]]; then
			hint="no event of any kind appeared in eve.json meanwhile, which points to the capture (is Suricata running on $VERIFY_IFACES, is BPF_FILTER empty) and not to the TLS parsing"
		else
			hint="$seen other event(s) appeared in eve.json, so packets are captured but none was parsed as this TLS handshake: check the offloading of $VERIFY_IFACES (ethtool -k: gro, lro, checksumming) and the start log of Suricata"
		fi
	fi
	verify_set fail "curl passed, but there is no tls event with sni=$host within ${VERIFY_WAIT} s: $hint"
}

# verify_record <name> <status> <detail> <ms> - keeps the last result
# of every test in tests-last.json, one object per line so the file can
# be merged without jq. A run of one test leaves the other's result.
verify_record() {
	local name="$1" status="$2" detail="$3" ms="$4" file line
	local -a keep=()
	file=$(path_tests_last_json)
	mkdir -p "$(dirname "$file")"
	if [[ -f "$file" ]]; then
		while IFS= read -r line; do
			[[ "$line" == '{"name"'* ]] || continue
			line="${line%,}"
			[[ "$line" == '{"name":"'"$name"'"'* ]] && continue
			keep+=("$line")
		done <"$file"
	fi
	keep+=("$(printf '{"name":"%s","status":"%s","detail":"%s","duration_ms":%s,"timestamp":"%s"}' \
		"$name" "$status" "$(verify_json_escape "$detail")" "$ms" "$(date -u +%Y-%m-%dT%H:%M:%SZ)")")
	local i
	{
		echo '{"results":['
		for i in "${!keep[@]}"; do
			if ((i < ${#keep[@]} - 1)); then
				echo "${keep[$i]},"
			else
				echo "${keep[$i]}"
			fi
		done
		echo ']}'
	} | atomic_write "$file"
	chmod 0644 "$file"
	local history cutoff
	history=$(path_tests_history)
	cutoff=$(date -u -d '90 days ago' +%FT%TZ)
	{
		if [[ -f "$history" ]]; then tail -n 9999 "$history"; fi
		printf '%s\n' "${keep[-1]}"
	} |
		jq -Rc --arg since "$cutoff" 'fromjson? | objects | select(.timestamp >= $since)' | atomic_write "$history"
	chmod 0600 "$history"
}

# verify_run <json:0|1> <name...> - runs the tests in order, records
# each, prints the result and returns 1 when any test failed.
verify_run() {
	local json="$1" name t0 ms failed=0 first=1
	shift
	((json)) && printf '['
	for name in "$@"; do
		t0=$(($(date +%s%N) / 1000000))
		case "$name" in
		bittorrent | https | capture) "verify_test_$name" ;;
		*) verify_catalogue "$name" ;;
		esac
		ms=$(($(date +%s%N) / 1000000 - t0))
		verify_record "$name" "$VERIFY_STATUS" "$VERIFY_DETAIL" "$ms"
		if [[ "$VERIFY_STATUS" == "fail" ]]; then
			failed=1
			VERIFY_FAILED_NAMES+=("$name")
		fi
		if ((json)); then
			((first)) || printf ','
			first=0
			printf '{"name":"%s","status":"%s","detail":"%s","duration_ms":%s}' \
				"$name" "$VERIFY_STATUS" "$(verify_json_escape "$VERIFY_DETAIL")" "$ms"
		else
			printf '%s: %s (%s ms) - %s\n' "$name" "$VERIFY_STATUS" "$ms" "$VERIFY_DETAIL"
		fi
	done
	((json)) && printf ']\n'
	return "$failed"
}

verify_final_report() {
	((${#VERIFY_FAILED_NAMES[@]} > 0)) || return 0
	echo "WARNING: the check tests failed: ${VERIFY_FAILED_NAMES[*]} (the installation is not cancelled, repeat with: dpistack test all)"
}

step_verify_check() {
	[[ "${CONF[TEST_ON_INSTALL]:-yes}" == "yes" ]] || return 0
	local file
	file=$(path_tests_last_json)
	[[ -f "$file" ]] || return 1
	grep -q '"name":"bittorrent"' "$file" && grep -q '"name":"https"' "$file"
}

step_verify_apply() {
	if [[ "${DRY_RUN:-0}" == "1" ]]; then
		echo "+ dpistack test all"
		return 0
	fi
	VERIFY_HTTPS_URL="${CONF[TEST_HTTPS_URL]:-https://example.com}"
	VERIFY_BT_LIVE="${CONF[TEST_BT_LIVE]:-no}"
	VERIFY_IFACES="${CONF[IFACES]:-}"
	[[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == bridge ]] && VERIFY_IFACES="$CAPTURE_BRIDGE"
	[[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == tunnel ]] && VERIFY_IFACES="$CAPTURE_TUNNEL"
	# The live BitTorrent test replays a pcap with tcpreplay: when the owner asked
	# for it, the installer brings the tool instead of failing the test for it.
	if [[ "$VERIFY_BT_LIVE" == "yes" ]] && ! command -v tcpreplay >/dev/null 2>&1; then
		pkg_install tcpreplay || echo "verify: could not install tcpreplay, the live BitTorrent test will fail" >&2
	fi
	# A failed test never cancels the install: it lands in the final report.
	verify_run 0 "${VERIFY_TESTS[@]}" || true
	return 0
}

step_verify_plan() {
	if [[ "${CONF[TEST_ON_INSTALL]:-yes}" == "yes" ]]; then
		echo "verify: check tests (${VERIFY_TESTS[*]}) after install"
	else
		echo "verify: TEST_ON_INSTALL=no, the tests do not run"
	fi
}

# Validate the same document for saving and running. Resolve once and pin
# the approved address in curl. Never follow redirects or read a curlrc.
verify_probe() {
	local mode="$1" doc="$2" seconds="${3:-30}"
	timeout "$((seconds + 1))" python3 -I - "$mode" "$(path_suricata_eve_json)" "$seconds" 3<<<"$doc" <<'PY'
import ipaddress
import json
import os
import re
import subprocess
import sys
import time
from urllib.parse import urlsplit

mode, path, budget = sys.argv[1:]
def stop(reason):
    print(reason)
    sys.exit(1)

try:
    spec = json.load(os.fdopen(3))
    required = {'name','kind','address','event','field','value'}
    if not isinstance(spec,dict) or set(spec)-required-{'timeout'} or not all(
            isinstance(spec.get(k),str) and 0<len(spec[k])<=253 and spec[k].isprintable() for k in required):
        stop('Invalid check fields')
    delay = spec.setdefault('timeout',15)
    if type(delay) is not int or not 1<=delay<=30 or not spec['name'].strip() or len(spec['name'])>64:
        stop('Use a name of 1 to 64 characters and a timeout of 1 to 30 seconds')
    kind, address = spec['kind'], spec['address']
    event, field, target = spec['event'],spec['field'],spec['value']
    if kind=='http':
        url=urlsplit(address)
        host=url.hostname
        if not host or not address.startswith(('http://','https://')) or url.netloc.lower()!=host or url.query or url.fragment or not re.fullmatch(r"/[a-zA-Z0-9._~/-]*|",url.path):
            stop('Use an HTTP or HTTPS address without credentials, port, query or fragment')
        expected=('tls','sni') if url.scheme=='https' else ('http','hostname')
    elif kind=='dns':
        host=address
        expected=('dns','rrname')
    elif mode=='internal' and kind in ('icmp','known'):
        host=address
        expected=('alert','signature_id') if kind=='known' else ('icmp','dest_ip')
    else:
        stop('Unsupported check kind')
    if not re.fullmatch(r'(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}',host) or (event,field)!=expected:
        stop('Check the host and expected event field')
    if mode=='validate':
        print(json.dumps(spec))
        sys.exit()
except (ValueError,TypeError,RecursionError):
    stop('Invalid check document')

deadline=time.monotonic()+min(delay,int(budget))
def run(*cmd):
    try:
        p=subprocess.run(cmd,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,
                         timeout=max(.01,deadline-time.monotonic()),check=True)
        return p.stdout.decode('ascii','replace')
    except (OSError,subprocess.SubprocessError):
        stop('Request failed or timed out')

try:
    stream=open(path,'rb')
    stream.seek(0,2)
except OSError:
    stop('No readable eve.json')
if kind=='dns':
    run('getent','ahostsv4',host)
else:
    found=run('getent','ahostsv4',host).split()
    if not found:
        stop('No IPv4 address')
    ip=ipaddress.ip_address(found[0])
    if not ip.is_global and not any(ip in ipaddress.ip_network(net) for net in ('10.0.0.0/8','172.16.0.0/12','192.168.0.0/16')):
        stop('Unsafe destination')
    if ip.is_multicast or ip.is_reserved or str(ip)=='168.63.129.16':
        stop('Unsafe destination')
    if kind=='icmp':
        target=str(ip)
        run('ping','-n','-c','1','-W','3',target)
    else:
        if kind=='known':
            address='http://testmynids.org/uid/index.html'
        port=443 if address.startswith('https:') else 80
        run('curl','-q','-sS','--globoff','--noproxy','*','--proto','=http,https',
            '--resolve','%s:%s:%s'%(host,port,ip),'--max-time',str(delay),'-o','/dev/null','--',address)
while time.monotonic()<deadline:
    pos=stream.tell()
    line=stream.readline(1048576)
    if not line.endswith(b'\n'):
        if len(line)<1048576:
            stream.seek(pos)
            try:
                st=os.stat(path)
                if st.st_ino!=os.fstat(stream.fileno()).st_ino or st.st_size<pos:
                    stream.close()
                    stream=open(path,'rb')
            except OSError:
                pass
            time.sleep(.15)
        continue
    try:
        row=json.loads(line)
        if kind=='icmp':
            hit=row.get('proto')=='ICMP' and row.get('dest_ip')==target and row.get('icmp_type')==8
        else:
            body=row.get(event,{})
            values=[body.get(field)]
            if event=='dns':
                values.extend(q.get('rrname') for q in body.get('queries',[]) if isinstance(q,dict))
            hit=row.get('event_type')==event and any(str(v).lower().rstrip('.')==target.lower().rstrip('.') for v in values if v is not None)
        if hit:
            print('Observed %s event with matching %s'%(event,field))
            sys.exit()
    except (ValueError,TypeError,AttributeError,RecursionError):
        continue
stop('Request completed but no matching event appeared in eve.json')
PY
}

verify_live() {
	local name="$1" doc="" mode=internal wait="$VERIFY_WAIT" out
	case "$name" in
	dns) doc='{"name":"dns","kind":"dns","address":"example.org","event":"dns","field":"rrname","value":"example.org"}' ;;
	http) doc='{"name":"http","kind":"http","address":"http://example.org/","event":"http","field":"hostname","value":"example.org"}' ;;
	icmp)
		command -v ping >/dev/null || {
			verify_set skip "ping is not installed"
			return
		}
		doc='{"name":"icmp","kind":"icmp","address":"example.org","event":"icmp","field":"dest_ip","value":"resolved"}'
		;;
	known)
		[[ "$(conf_get TEST_KNOWN_ALERT no)" == yes ]] || {
			verify_set skip "External alert check is off"
			return
		}
		doc='{"name":"known","kind":"known","address":"testmynids.org","event":"alert","field":"signature_id","value":"2100498"}'
		;;
	*)
		mode=custom
		if [[ "$name" == once ]]; then doc="$VERIFY_ONCE"; else doc=$(jq -c 'del(.id)' "$(path_tests_dir)/$name.json") || {
			verify_set fail "Check not found"
			return
		}; fi
		wait=30
		;;
	esac
	if out=$(verify_probe "$mode" "$doc" "$wait"); then
		verify_set pass "$out"
	else
		verify_set fail "${out:-The probe timed out}"
	fi
}

# --list-keywords does not load plugins from the installed configuration.
# Require the engine to parse a rule without a "requires" skip condition.
verify_ndpi_keyword() (
	local dir
	dir=$(mktemp -d) || return 1
	trap 'rm -rf -- "$dir"' EXIT
	printf '%s\n' 'alert tcp any any -> any any (msg:"dpistack test nDPI"; ndpi-protocol:BitTorrent; sid:9000001; rev:1;)' >"$dir/check.rules" || return 1
	suricata -T -c "$(path_suricata_yaml)" -S "$dir/check.rules" -l "$dir" >/dev/null 2>&1
)

verify_catalogue() {
	local name="$1" file value age res sid
	case "$name" in
	dns | http | icmp | known | custom-* | once) verify_live "$name" ;;
	fresh)
		file=$(path_suricata_eve_json)
		if [[ ! -s "$file" ]]; then
			verify_set fail "No EVE events"
			return
		fi
		age=$(($(date +%s) - $(stat -c %Y "$file")))
		if ((age >= 0 && age <= 120)); then verify_set pass "EVE updated $age seconds ago"; else verify_set fail "EVE age: $age seconds"; fi
		;;
	packets)
		value=$(tail -c 8388608 "$(path_suricata_eve_json)" 2>/dev/null | jq -Rn '[inputs|fromjson?|select(.event_type=="stats")|.stats.capture.kernel_packets|numbers] | if length>=2 then .[-1]-.[-2] else empty end')
		if [[ -z "$value" ]] || ((value < 0)); then verify_set skip "Need two consecutive capture counters"; elif ((value)); then verify_set pass "$value packets since the previous statistics event"; else verify_set fail "No packets between the last two statistics events"; fi
		;;
	ndpi)
		if ! verify_plugin_loaded; then
			verify_set skip "nDPI plugin is not installed"
		elif verify_ndpi_keyword; then
			verify_set pass "Suricata reports ndpi-protocol"
		else verify_set fail "Suricata did not report the nDPI keyword"; fi
		;;
	geoip)
		file="$(geoip_dir)/current/country.mmdb"
		if [[ ! -s "$file" ]] || ! command -v mmdblookup >/dev/null; then
			verify_set skip "Need a country database and mmdblookup"
		elif value=$(mmdblookup --file "$file" --ip 1.1.1.1 country iso_code 2>/dev/null | grep -oE '"[A-Z]{2}"'); then
			verify_set pass "1.1.1.1: $value"
		else verify_set fail "Country lookup failed"; fi
		;;
	local | ips)
		local -a args=(--json)
		if [[ "$name" == local ]]; then
			sid=$(sed -nE '/^[[:space:]]*(alert|drop) /s/.*sid:[[:space:]]*([0-9]+);.*/\1/p' "$(path_suricata_local_rules)" 2>/dev/null | head -1)
			[[ -n "$sid" ]] || {
				verify_set skip "No enabled local rule"
				return
			}
			args+=(--sid "$sid")
		fi
		if ! res=$(ips_test "${args[@]}" 2>/dev/null); then
			verify_set fail "Offline replay failed"
		elif ! jq -e '.ran' <<<"$res" >/dev/null; then
			if jq -e 'has("loaded")' <<<"$res" >/dev/null; then verify_set fail "Suricata replay failed"; else verify_set skip "Offline replay unavailable"; fi
		elif [[ "$name" == ips ]]; then
			verify_set pass "$(jq -r '.would_drop' <<<"$res") rules would drop packets"
		elif jq -e --argjson sid "$sid" '.matched|any(.sid==$sid)' <<<"$res" >/dev/null; then
			verify_set pass "Matched local SID $sid"
		else verify_set fail "Local SID $sid did not match the sample"; fi
		;;
	disk)
		value=$(df -Pm "$(path_state_dir)" | awk 'NR==2 {print $4}')
		if [[ "$value" =~ ^[0-9]+$ ]] && ((value >= 1024)); then verify_set pass "$value MiB available"; else verify_set fail "Less than 1 GiB available or disk unreadable"; fi
		;;
	clock)
		if ! value=$(timedatectl show -p NTPSynchronized --value 2>/dev/null); then
			verify_set skip "Time service unavailable"
		elif [[ "$value" == yes ]]; then verify_set pass "Clock synchronized"; else verify_set fail "Clock is not synchronized"; fi
		;;
	cert)
		file="$(path_panel_tls_cert)"
		[[ -r "$file" ]] || {
			verify_set skip "No panel certificate"
			return
		}
		if openssl x509 -in "$file" -checkend 604800 -noout >/dev/null 2>&1; then verify_set pass "Panel certificate valid for more than seven days"; else verify_set fail "Certificate invalid or expiring within seven days"; fi
		;;
	backup)
		file=$(backup_scheduled_dir)
		value=$(find "$file" -maxdepth 1 -type f -name 'dpistack-backup-*.tar.gz*' -printf '%T@\n' 2>/dev/null | sort -rn | head -1)
		if [[ -z "$value" ]]; then verify_set skip "No scheduled backup found"; else verify_set pass "Last backup: $((($(date +%s) - ${value%.*}) / 3600)) hours ago"; fi
		;;
	delivery-*)
		if (cmd_alerts test "${name#delivery-}") >/dev/null 2>&1; then verify_set pass "Test message accepted"; else verify_set fail "Check delivery history in Alerts"; fi
		;;
	esac
}
