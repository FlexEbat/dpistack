#!/usr/bin/env bash
# `dpistack pcap analyze FILE`: replays a capture the owner brings through
# Suricata offline with the live rules, the live exceptions and the real
# HOME_NET, and says which alerts and which application protocols it
# produced (task 60). Nothing is written to the live logs: the run has a
# private directory that is deleted afterwards. Sourced by install.sh; it
# defines functions only.

PCAP_TIMEOUT_SEC=600
PCAP_TEMPLATE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../templates" &>/dev/null && pwd)"

# pcap_magic_ok <file> - classic pcap (both byte orders, micro and nano
# seconds) or pcapng. Anything else is not a capture, whatever its name.
pcap_magic_ok() {
	local magic
	magic=$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
	case "$magic" in
	d4c3b2a1 | a1b2c3d4 | 4d3cb2a1 | a1b23c4d | 0a0d0d0a) return 0 ;;
	esac
	return 1
}

# pcap_emit <json:0|1> <doc>
pcap_emit() {
	if (($1)); then
		jq -c . <<<"$2"
		return 0
	fi
	jq -r '
		if .ran | not then "not analyzed: " + .reason
		else
			"analyzed \(.file) (\(.bytes) bytes): \(.flows) flows, \(.packets) packets, \(.alerts | length) different alerts",
			(if (.alerts | length) > 0 then "alerts:" else empty end),
			(.alerts[] | "  sid \(.sid)  x\(.count)  severity \(.severity)  \(.msg)  (\(.src) -> \(.dest))" + (if .would_drop then "  [would drop]" else "" end)),
			(if (.protocols | length) > 0 then "application protocols:" else "no application protocol was recognized" end),
			(.protocols[] | "  \(.app_proto)  \(.flows) flows, \(.bytes) bytes")
		end' <<<"$2"
}

# pcap_analyze <file> [--json]
pcap_analyze() {
	local file="" json=0
	while (($#)); do
		case "$1" in
		--json)
			json=1
			shift
			;;
		-*) fail 2 "pcap analyze: unknown option: $1" ;;
		*)
			[[ -z "$file" ]] || fail 2 "pcap analyze: one file at a time"
			file="$1"
			shift
			;;
		esac
	done
	[[ -n "$file" ]] || fail 2 "pcap analyze: a capture file is needed"
	[[ -f "$file" && -r "$file" ]] || fail 5 "pcap analyze: no such file: $file"
	local bytes max_mb
	bytes=$(stat -c %s "$file")
	max_mb=$(conf_get PCAP_MAX_MB 100)
	((bytes > 0)) || fail 5 "pcap analyze: the file is empty"
	((bytes <= max_mb * 1048576)) || fail 5 "pcap analyze: the file is $((bytes / 1048576)) MiB, the limit is $max_mb MiB (PCAP_MAX_MB)"
	pcap_magic_ok "$file" || fail 5 "pcap analyze: not a pcap or pcapng file"

	local reason=""
	if [[ "$(conf_get SURICATA_RUNTIME native)" == docker ]]; then
		reason="Suricata runs in a container: the offline analysis needs a Suricata on the host"
	elif ! command -v suricata >/dev/null 2>&1; then
		reason="suricata is not installed"
	elif [[ ! -f "$(path_suricata_ruleset)" ]]; then
		reason="there is no rule set yet: run dpistack rules-update"
	fi
	local name
	name=$(basename "$file")
	if [[ -n "$reason" ]]; then
		pcap_emit "$json" "$(jq -nc --arg r "$reason" --arg f "$name" '{ran:false, file:$f, reason:$r}')"
		return 0
	fi

	local tmp rc=0 out plugins="" threshold="" home
	tmp=$(mktemp -d)
	chmod 0700 "$tmp"
	[[ -e "$(path_suricata_ndpi_plugin)" ]] && plugins=$'plugins:\n'"  - $(path_suricata_ndpi_plugin)"
	[[ -f "$(path_suricata_threshold)" ]] && threshold="threshold-file: $(path_suricata_threshold)"
	home=$(conf_get HOME_NET auto)
	[[ -z "$home" || "$home" == auto ]] && home='[192.168.0.0/16,10.0.0.0/8,172.16.0.0/12]'
	render_template "$PCAP_TEMPLATE_DIR/suricata-analyze.yaml.tpl" \
		"HOME_NET=$home" "RULE_DIR=$(dirname "$(path_suricata_ruleset)")" "RULE_FILE=$(path_suricata_ruleset)" \
		"THRESHOLD=$threshold" "PLUGINS=$plugins" >"$tmp/analyze.yaml" || {
		rm -rf "$tmp"
		fail 1 "pcap analyze: could not prepare the offline configuration"
	}
	out=$(timeout "$PCAP_TIMEOUT_SEC" suricata -r "$file" -c "$tmp/analyze.yaml" -l "$tmp" -k none 2>&1) || rc=$?

	local alerts='[]' protocols='[]' totals='{"flows":0,"packets":0}'
	if [[ -f "$tmp/eve.json" ]]; then
		alerts=$(jq -c 'select(.event_type == "alert") | {sid: .alert.signature_id, msg: .alert.signature, severity: (.alert.severity // 3), would_drop: (.alert.action == "blocked"), src: ((.src_ip // "?") + ":" + ((.src_port // 0) | tostring)), dest: ((.dest_ip // "?") + ":" + ((.dest_port // 0) | tostring))}' "$tmp/eve.json" 2>/dev/null |
			jq -sc 'group_by(.sid) | map(.[0] + {count: length}) | sort_by(-.count, .sid)') || alerts='[]'
		protocols=$(jq -c 'select(.event_type == "flow") | {app_proto: (.app_proto // "unknown"), bytes: (((.flow.bytes_toserver // 0) + (.flow.bytes_toclient // 0)))}' "$tmp/eve.json" 2>/dev/null |
			jq -sc 'group_by(.app_proto) | map({app_proto: .[0].app_proto, flows: length, bytes: (map(.bytes) | add)}) | sort_by(-.flows, .app_proto)') || protocols='[]'
		totals=$(jq -c 'select(.event_type == "flow") | {p: ((.flow.pkts_toserver // 0) + (.flow.pkts_toclient // 0))}' "$tmp/eve.json" 2>/dev/null |
			jq -sc '{flows: length, packets: (map(.p) | add // 0)}') || totals='{"flows":0,"packets":0}'
	fi
	rm -rf "$tmp"
	local doc
	doc=$(jq -nc --arg f "$name" --argjson bytes "$bytes" --argjson rc "$rc" --argjson a "$alerts" --argjson p "$protocols" --argjson t "$totals" \
		--arg tail "$( ((rc != 0)) && printf '%s' "$out" | tail -n 1)" \
		'{ran: ($rc == 0), file: $f, bytes: $bytes, flows: $t.flows, packets: $t.packets, alerts: $a, protocols: $p}
		 + (if $rc != 0 then {reason: ("suricata -r exited with code \($rc): " + $tail)} else {} end)')
	pcap_emit "$json" "$doc"
	return 0
}

# cmd_pcap analyze <file> [--json]
cmd_pcap() {
	local sub="${1:-}"
	[[ $# -eq 0 ]] || shift
	case "$sub" in
	status)
		[[ $# == 1 && "$1" == --json ]] || fail 2 "pcap status --json"
		pcap_ring status
		;;
	export)
		[[ $# == 0 ]] || fail 2 "pcap export takes JSON on stdin"
		pcap_ring export
		;;
	analyze) pcap_analyze "$@" ;;
	*) fail 2 "pcap: status --json | export | analyze <file> [--json]" ;;
	esac
}

# No caller-controlled paths or filter syntax. tcpdump reads an already open
# file. Its classic pcap output is clipped to the inclusive EVE timestamps.
pcap_ring() {
	local mode size count
	mode=$(conf_get PCAP_MODE off)
	size=$(conf_get PCAP_RING_SIZE 64MiB)
	count=$(conf_get PCAP_RING_FILES 16)
	pcap_ring_valid "$mode" "$size" "$count" || fail 3 "invalid packet ring settings"
	[[ "$(conf_get SURICATA_ENABLE yes)" == yes ]] || mode=off
	timeout -k 2 20 python3 -I - "$1" "$(path_pcap_ring)" "$mode" "$(store_quantity size "$size" bytes)" "$((10#$count))" 3<&0 <<'PY'
import errno, ipaddress, json, os, re, stat, struct, subprocess, sys, tempfile

action, directory, mode, size, count = sys.argv[1:]
capacity = int(size) * int(count)
limit = 64 * 1024 * 1024
magic = {b'\xd4\xc3\xb2\xa1': ('<', 1000), b'\xa1\xb2\xc3\xd4': ('>', 1000),
         b'\x4d\x3c\xb2\xa1': ('<', 1), b'\xa1\xb2\x3c\x4d': ('>', 1)}

def request():
    with os.fdopen(3, 'rb') as src:
        body = src.read(2049)
    if len(body) > 2048:
        raise ValueError()
    v = json.loads(body)
    if not isinstance(v, dict) or set(v) != {'src','dst','sport','dport','proto','start','end'}:
        raise ValueError()
    proto = v['proto']
    if proto not in ('TCP','UDP') or any(type(v[k]) is not int or not 1 <= v[k] <= 65535 for k in ('sport','dport')):
        raise ValueError()
    if any(type(v[k]) is not int for k in ('start','end')) or not 0 < v['start'] <= v['end'] < 2**63:
        raise ValueError()
    if any(not isinstance(v[k],str) or '%' in v[k] for k in ('src','dst')):
        raise ValueError()
    a, b = ipaddress.ip_address(v['src']), ipaddress.ip_address(v['dst'])
    if a.version != b.version:
        raise ValueError()
    def direction(src, sport, dst, dport):
        return f'(src host {src} and src port {sport} and dst host {dst} and dst port {dport})'
    forward = direction(a, v['sport'], b, v['dport'])
    reverse = direction(b, v['dport'], a, v['sport'])
    return v['start'], v['end'], f'{proto.lower()} and ({forward} or {reverse})'

def ring():
    if mode == 'off':
        return
    try:
        fd = os.open(directory, os.O_DIRECTORY | os.O_NOFOLLOW)
    except FileNotFoundError:
        return
    try:
        files = []
        for name in os.listdir(fd):
            m = re.fullmatch(r'flow\.pcap\.([0-9]{1,10})\.([0-9]{1,6})',name)
            if not m:
                continue
            try:
                entry = os.stat(name, dir_fd=fd, follow_symlinks=False)
            except FileNotFoundError:
                continue
            if stat.S_ISREG(entry.st_mode) and entry.st_nlink == 1:
                files.append((int(m[1]),int(m[2]),name))
        files = sorted(files)[-int(count):]
        for _, _, name in files:
            try:
                f = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
            except OSError as err:
                if err.errno in (errno.ENOENT, errno.ELOOP):
                    continue  # rotated away or a symbolic link
                raise
            with os.fdopen(f, 'rb', buffering=0) as src:
                st = os.fstat(f)
                if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1 or st.st_size < 40:
                    continue
                hdr = src.read(40)
                if hdr[:4] not in magic:
                    continue
                endian, scale = magic[hdr[:4]]
                sec, frac = struct.unpack_from(endian+'II',hdr,24)
                src.seek(0)
                yield src, sec*10**9 + frac*scale, st.st_size, name == files[-1][2]
    finally:
        os.close(fd)

def export(start, end, expr):
    data = bytearray()
    for src, _, _, newest in ring():
        with tempfile.TemporaryFile() as errors, subprocess.Popen(['tcpdump','-nn','-r','-','-w','-',expr], stdin=src,
                              stdout=subprocess.PIPE, stderr=errors, env=dict(os.environ, LC_ALL='C')) as p:
            try:
                head = p.stdout.read(24)
                if len(head) != 24 or head[:4] not in magic:
                    raise OSError()
                endian, scale = magic[head[:4]]
                while True:
                    rec = p.stdout.read(16)
                    if not rec:
                        break
                    sec, frac, length, original = struct.unpack(endian+'IIII',rec)
                    if length > 262144 or length > original:
                        raise OSError()
                    packet = p.stdout.read(length)
                    if len(packet) != length:
                        raise OSError()
                    if not start <= sec*10**9 + frac*scale <= end:
                        continue
                    if not data:
                        data.extend(head)
                    elif data[:24] != head:
                        raise OSError()
                    if len(data)+16+length > limit:
                        sys.exit(6)
                    data.extend(rec)
                    data.extend(packet)
                rc = p.wait()
                if rc:
                    # Suricata flushes in blocks, sometimes mid-record. Only
                    # accept libpcap's short final read on the newest file.
                    errors.seek(0)
                    last = errors.read(4096).splitlines()[-1:]
                    if rc != 1 or not newest or not last or not re.fullmatch(
                            rb'tcpdump: pcap_loop: truncated dump file; tried to read \d+ (?:captured bytes|header bytes), only got \d+', last[0]):
                        raise OSError()
            finally:
                if p.poll() is None:
                    p.kill()
    if not data:
        sys.exit(4)
    sys.stdout.buffer.write(data)

try:
    if action == 'status':
        oldest, used, files = None, 0, 0
        for _, ts, length, _ in ring():
            oldest = ts if oldest is None else min(ts,oldest)
            used += length
            files += 1
        print(json.dumps(dict(mode=mode,capacity=capacity,files=files,used=used,
                              oldest=oldest//10**9 if oldest else None)))
    else:
        if mode == 'off':
            sys.exit(4)
        export(*request())
except (ValueError,TypeError,KeyError,RecursionError):
    sys.exit(5)
except (OSError,struct.error):
    sys.exit(1)
PY
}

pcap_ring_valid() {
	schema_validate_one PCAP_MODE "$1" >/dev/null &&
		schema_validate_one PCAP_RING_SIZE "$2" >/dev/null &&
		schema_validate_one PCAP_RING_FILES "$3" >/dev/null
}
