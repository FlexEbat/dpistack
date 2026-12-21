#!/usr/bin/env bash
# Exceptions: what Suricata should not alert on, or should
# alert on less often. The entries live in Suricata's own file,
# threshold.config, in Suricata's own syntax, so nothing is rendered and
# nothing can differ between the CLI and the dashboard: both call the verb
# `dpistack exceptions`, which is the only writer. dpistack keeps its data
# (when, by whom, until when, why) in one comment line before each entry:
#
#   # dpistack: added=2026-11-08 expires=2026-12-08 by=admin note=printer scans
#   suppress gen_id 1, sig_id 2001219, track by_src, ip 10.0.0.5
#
# Kinds: `suppress` (a rule is silent, for one address or, with no address,
# for everyone) and `limit` (at most COUNT alerts per SECONDS for each
# address). `expires=never` is allowed: an entry then stays until removed.
# A line that is not one of these (written by hand or in the config editor)
# is kept as it is and is listed as kind "other"; no verb removes it.
# Sourced by install.sh; it defines functions only.

EXC_SID_RE='^[0-9]{1,10}$'
EXC_NOTE_RE='^[A-Za-z0-9 ._:/@+,=-]{0,80}$'
EXC_BY_RE='^[A-Za-z0-9][A-Za-z0-9._@-]{0,31}$'
EXC_DATE_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
EXC_DAYS_MAX=3650
EXC_COUNT_MAX=1000000
EXC_SECONDS_MAX=86400

# The fields of the entry last read by exc_parse_line / exc_parse_meta.
E_ID="" E_KIND="" E_SID="" E_TRACK="" E_IP="" E_COUNT="" E_SECONDS=""
E_ADDED="" E_EXPIRES="" E_BY="" E_NOTE=""

exc_today() { date -u +%Y-%m-%d; }

# exc_in_range <value> <min> <max> - a plain number within the bounds.
exc_in_range() {
	[[ "$1" =~ ^[0-9]{1,9}$ ]] || return 1
	((10#$1 >= $2 && 10#$1 <= $3))
}

# exc_header - what a new threshold.config starts with (the installer writes
# it too, so Suricata always finds the file it is told to read).
exc_header() {
	cat <<'HEADER'
# Exceptions of Suricata (threshold.config), managed with: dpistack exceptions
# Entries are written by dpistack; a line you add by hand is kept as it is.
HEADER
}

# exc_valid_ip <addr[/prefix]> - address syntax only; `suricata -T` has the
# last word before anything is written.
exc_valid_ip() {
	local addr="$1" prefix="" o
	[[ "$addr" == */* ]] && {
		prefix="${addr#*/}"
		addr="${addr%%/*}"
		[[ "$prefix" =~ ^[0-9]{1,3}$ ]] || return 1
	}
	if [[ "$addr" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
		local IFS=.
		for o in $addr; do ((10#$o <= 255)) || return 1; done
		[[ -z "$prefix" ]] || ((10#$prefix <= 32)) || return 1
		return 0
	fi
	if [[ "$addr" == *:* && "$addr" =~ ^[0-9A-Fa-f:.]+$ && "$addr" != *:::* && "$addr" != *::*::* ]]; then
		[[ -z "$prefix" ]] || ((10#$prefix <= 128)) || return 1
		return 0
	fi
	return 1
}

# exc_parse_line <line> - sets E_KIND E_SID E_TRACK E_IP E_COUNT E_SECONDS
# and E_ID; returns 1 when the line is not an entry dpistack understands.
exc_parse_line() {
	local line="$1"
	E_KIND="" E_SID="" E_TRACK="any" E_IP="any" E_COUNT="" E_SECONDS="" E_ID=""
	if [[ "$line" =~ ^suppress\ gen_id\ 1,\ sig_id\ ([0-9]+)$ ]]; then
		E_KIND=suppress E_SID="${BASH_REMATCH[1]}"
	elif [[ "$line" =~ ^suppress\ gen_id\ 1,\ sig_id\ ([0-9]+),\ track\ by_(src|dst),\ ip\ ([0-9A-Fa-f.:/]+)$ ]]; then
		E_KIND=suppress E_SID="${BASH_REMATCH[1]}" E_TRACK="${BASH_REMATCH[2]}" E_IP="${BASH_REMATCH[3]}"
	elif [[ "$line" =~ ^threshold\ gen_id\ 1,\ sig_id\ ([0-9]+),\ type\ limit,\ track\ by_(src|dst),\ count\ ([0-9]+),\ seconds\ ([0-9]+)$ ]]; then
		E_KIND=limit E_SID="${BASH_REMATCH[1]}" E_TRACK="${BASH_REMATCH[2]}" E_COUNT="${BASH_REMATCH[3]}" E_SECONDS="${BASH_REMATCH[4]}"
	else
		return 1
	fi
	E_ID="${E_KIND}:${E_SID}:${E_TRACK}:${E_IP}"
}

# exc_parse_meta <comment line> - sets E_ADDED E_EXPIRES E_BY E_NOTE. A
# missing or damaged comment means "no data", and an entry with no expiry
# data never expires: it is not dpistack's to drop.
exc_parse_meta() {
	local meta="$1" rest
	E_ADDED="" E_EXPIRES="never" E_BY="" E_NOTE=""
	[[ "$meta" == "# dpistack: "* ]] || return 0
	rest="${meta#\# dpistack: }"
	[[ "$rest" =~ added=([0-9-]+) ]] && E_ADDED="${BASH_REMATCH[1]}"
	[[ "$rest" =~ expires=([0-9a-z-]+) ]] && E_EXPIRES="${BASH_REMATCH[1]}"
	[[ "$rest" =~ by=([A-Za-z0-9._@-]+) ]] && E_BY="${BASH_REMATCH[1]}"
	[[ "$rest" == *" note="* ]] && E_NOTE="${rest#* note=}"
	[[ "$E_EXPIRES" == never || "$E_EXPIRES" =~ $EXC_DATE_RE ]] || E_EXPIRES="never"
	return 0
}

# exc_expired - is the entry last parsed past its last day?
exc_expired() {
	[[ "$E_EXPIRES" != never && "$E_EXPIRES" < "$(exc_today)" ]]
}

# exc_days_left - whole days left, or "never"; 0 on the last day.
exc_days_left() {
	local end now
	[[ "$E_EXPIRES" == never ]] && {
		echo never
		return
	}
	end=$(date -u -d "$E_EXPIRES" +%s 2>/dev/null) || {
		echo never
		return
	}
	now=$(date -u -d "$(exc_today)" +%s)
	echo $(((end - now) / 86400))
}

# exc_default_days - EXCEPTIONS_DEFAULT_DAYS from dpistack.conf, read in a
# subshell so that the settings the calling verb loaded stay as they are.
exc_default_days() {
	(
		config_reset
		config_load_defaults
		[[ -r "$(path_conf)" ]] && config_load_kv_file "$(path_conf)"
		echo "${CONF[EXCEPTIONS_DEFAULT_DAYS]:-30}"
	)
}

# exc_stream <mode> [<id>] - the file on stdin, the new file on stdout.
# Modes: copy, remove <id>, prune. EXC_DROPPED counts the entries left out.
# Read it from a file and write it to a file (no pipe), or the counter is
# lost with the subshell.
exc_stream() {
	local mode="$1" id="${2:-}" line meta="" drop
	EXC_DROPPED=0
	while IFS= read -r line || [[ -n "$line" ]]; do
		if [[ "$line" == "# dpistack: "* ]]; then
			[[ -n "$meta" ]] && printf '%s\n' "$meta"
			meta="$line"
			continue
		fi
		if exc_parse_line "$line"; then
			exc_parse_meta "$meta"
			drop=0
			case "$mode" in
			remove) [[ "$E_ID" == "$id" ]] && drop=1 ;;
			prune) exc_expired && drop=1 ;;
			esac
			if ((drop)); then
				EXC_DROPPED=$((EXC_DROPPED + 1))
			else
				[[ -n "$meta" ]] && printf '%s\n' "$meta"
				printf '%s\n' "$line"
			fi
			meta=""
			continue
		fi
		[[ -n "$meta" ]] && printf '%s\n' "$meta"
		meta=""
		printf '%s\n' "$line"
	done
	[[ -n "$meta" ]] && printf '%s\n' "$meta"
	return 0
}

# exc_each <callback> - calls the callback once per line of the file, with
# E_* set; kind "other" for a line that is no entry (comments and blank
# lines are skipped).
exc_each() {
	local cb="$1" path line meta="" n=0
	path=$(path_suricata_threshold)
	[[ -f "$path" ]] || return 0
	while IFS= read -r line || [[ -n "$line" ]]; do
		if [[ "$line" == "# dpistack: "* ]]; then
			meta="$line"
			continue
		fi
		if [[ -z "$line" || "$line" == \#* ]]; then
			continue
		fi
		n=$((n + 1))
		if exc_parse_line "$line"; then
			exc_parse_meta "$meta"
		else
			E_KIND=other E_SID="" E_TRACK="" E_IP="" E_COUNT="" E_SECONDS="" E_ID="other:$n"
			E_ADDED="" E_EXPIRES="never" E_BY="" E_NOTE="$line"
		fi
		meta=""
		"$cb"
	done <"$path"
}

exc_print_text() {
	local left
	left=$(exc_days_left)
	if [[ "$E_KIND" == other ]]; then
		printf '%s\t(not managed)\t%s\n' "$E_ID" "$E_NOTE"
		return
	fi
	printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$E_ID" "$E_KIND" "$E_SID" "$E_EXPIRES" "$left" "${E_BY:--}" "${E_NOTE:--}"
}

exc_print_json() {
	local first_flag="${EXC_FIRST:-1}" left expired=false
	left=$(exc_days_left)
	exc_expired && expired=true
	((first_flag)) || printf ','
	EXC_FIRST=0
	printf '{"scope":"engine","id":"%s","kind":"%s","sid":%s,"track":"%s","ip":"%s","count":%s,"seconds":%s,"added":"%s","expires":"%s","days_left":%s,"expired":%s,"by":"%s","note":"%s"}' \
		"$E_ID" "$E_KIND" "${E_SID:-0}" "$E_TRACK" "$E_IP" "${E_COUNT:-0}" "${E_SECONDS:-0}" "$E_ADDED" "$E_EXPIRES" \
		"$([[ "$left" == never ]] && echo null || echo "$left")" "$expired" "$(json_escape "$E_BY")" "$(json_escape "$E_NOTE")"
}

exc_list() {
	local json=0 panel='[]'
	if [[ -s "$(path_state_dir)/exceptions.json" ]]; then panel=$(exc_panel list) || return 1; fi
	case "${1:-}" in
	"") ;;
	--json) json=1 ;;
	*) fail 2 "exceptions list: only --json is accepted" ;;
	esac
	if ((json)); then
		printf '{"default_days":%s,"today":"%s","entries":[' "$(exc_default_days)" "$(exc_today)"
		EXC_FIRST=1
		exc_each exc_print_json
		if [[ "$panel" != '[]' ]]; then
			((EXC_FIRST)) || printf ','
			jq -r 'map(tojson)|join(",")' <<<"$panel"
		fi
		printf ']}\n'
	else
		exc_each exc_print_text
		jq -r '.[]|[.id,.sid,.track,.ip,.dest,.expires,.note]|@tsv' <<<"$panel"
	fi
}

# exc_commit <staged> - checks the file with `suricata -T`, replaces the live
# one (with a backup) and reloads Suricata when it runs. A file that does
# not check is never written.
exc_commit() {
	local staged="$1" out rc
	out=$(suricata_check_set threshold.config "$staged" 2>&1)
	rc=$?
	if ((rc != 0)); then
		rm -f "$staged"
		[[ -n "$out" ]] && echo "$out" >&2
		((rc == 4)) && fail 4 "exceptions: Suricata is not installed, nothing was written"
		fail 3 "exceptions: threshold.config does not pass suricata -T, file unchanged"
	fi
	[[ -f "$(path_suricata_threshold)" ]] || exc_header >"$(path_suricata_threshold)"
	config_commit threshold.config "$staged"
	rm -f "$staged"
	exc_reload
}

# exc_reload - makes a running Suricata read the file. Native: only when its
# command socket exists (it does not when Suricata is stopped); in a
# container the reload is tried and a failure is reported.
exc_reload() {
	if [[ "$(component_unit suricata 2>/dev/null)" != docker:* ]] && [[ ! -S "$(path_suricata_socket)" ]]; then
		return 0
	fi
	suricata_reload_now >/dev/null 2>&1 ||
		fail 1 "exceptions: saved, but Suricata did not reload; run: dpistack reload suricata"
}

exc_stage() {
	local staging
	staging=$(path_staging_dir)
	mkdir -p "$staging"
	chmod 0700 "$staging"
	echo "$staging/threshold.config"
}

# exc_add <suppress|limit> <sid> [options] - see the usage text.
exc_add() {
	local behaviour="" scope="" dest="" old="" pause=""
	local kind="${1:-}" sid="${2:-}" track="" ip="" count="" seconds="" days="" never=0 note="" by=""
	[[ "$kind" == suppress || "$kind" == limit ]] || fail 2 "exceptions add: suppress|limit <sid> [options]"
	[[ "$sid" =~ $EXC_SID_RE ]] || fail 5 "exceptions add: the sid must be a number"
	shift 2
	while (($#)); do
		case "$1" in
		--behaviour | --scope | --dest | --replace | --pause | --track | --ip | --count | --seconds | --days | --note | --by)
			(($# >= 2)) || fail 2 "exceptions add: $1 needs a value"
			case "$1" in
			--behaviour) behaviour="$2" ;;
			--scope) scope="$2" ;;
			--dest) dest="$2" ;;
			--replace) old="$2" ;;
			--pause) pause="$2" ;;
			--track) track="$2" ;;
			--ip) ip="$2" ;;
			--count) count="$2" ;;
			--seconds) seconds="$2" ;;
			--days) days="$2" ;;
			--note) note="$2" ;;
			--by) by="$2" ;;
			esac
			shift 2
			;;
		--never)
			never=1
			shift
			;;
		*) fail 2 "exceptions add: unknown option: $1" ;;
		esac
	done

	[[ -z "$track" || "$track" == src || "$track" == dst ]] || fail 5 "exceptions add: --track is src or dst"
	[[ -z "$note" || "$note" =~ $EXC_NOTE_RE ]] || fail 5 "exceptions add: the note is up to 80 characters of letters, digits and . : / @ + , = - and spaces"
	[[ -z "$by" ]] && by="${SUDO_USER:-${USER:-root}}"
	[[ "$by" =~ $EXC_BY_RE ]] || by=unknown
	if [[ -n "$days" ]]; then
		((never == 0)) || fail 2 "exceptions add: --days and --never exclude each other"
		exc_in_range "$days" 1 "$EXC_DAYS_MAX" || fail 5 "exceptions add: --days is 1 to $EXC_DAYS_MAX"
	fi

	[[ -n "$scope" ]] || { if [[ "$kind" == suppress ]]; then scope=panel; else scope=engine; fi; }
	[[ "$scope" == panel || "$scope" == engine ]] || fail 5 "invalid scope"
	[[ "$scope" == panel || -z "$dest$old$pause$behaviour" ]] || fail 5 "panel options require panel scope"
	[[ "$scope" == engine || "$kind" == suppress ]] || fail 5 "rate limits require engine scope"
	local line
	case "$kind" in
	suppress)
		[[ -z "$count" && -z "$seconds" ]] || fail 2 "exceptions add suppress: --count and --seconds belong to limit"
		if [[ -n "$ip" ]]; then
			[[ -n "$track" ]] || fail 2 "exceptions add suppress: --ip needs --track src|dst"
			exc_valid_ip "$ip" || fail 5 "exceptions add: not an IP address or network: $ip"
			line="suppress gen_id 1, sig_id $((10#$sid)), track by_$track, ip $ip"
		else
			[[ -z "$track" ]] || fail 2 "exceptions add suppress: --track needs --ip"
			line="suppress gen_id 1, sig_id $((10#$sid))"
			[[ "$scope" == panel ]] || echo "warning: no --ip, so rule $((10#$sid)) is silent for every address" >&2
		fi
		;;
	limit)
		[[ -z "$ip" ]] || fail 2 "exceptions add limit: it counts per address, --ip does not apply"
		[[ -n "$track" ]] || fail 2 "exceptions add limit: --track src|dst is needed"
		exc_in_range "$count" 1 "$EXC_COUNT_MAX" || fail 5 "exceptions add limit: --count is 1 to $EXC_COUNT_MAX"
		exc_in_range "$seconds" 1 "$EXC_SECONDS_MAX" || fail 5 "exceptions add limit: --seconds is 1 to $EXC_SECONDS_MAX"
		line="threshold gen_id 1, sig_id $((10#$sid)), type limit, track by_$track, count $((10#$count)), seconds $((10#$seconds))"
		;;
	esac

	local expires
	if ((never)); then
		expires=never
	else
		[[ -n "$days" ]] || days=$(exc_default_days)
		if [[ "$days" == 0 ]]; then
			expires=never
		else
			expires=$(date -u -d "+$((10#$days)) days" +%Y-%m-%d)
		fi
	fi

	if [[ "$scope" == panel ]]; then
		exc_panel "${EXC_OP:-add}" "$sid" "$track" "$ip" "$dest" "$expires" "$by" "$note" "$old" "$pause" "$behaviour"
		return
	fi
	[[ -z "${EXC_OP:-}" ]] || fail 2 "preview requires panel scope"
	exc_parse_line "$line" || fail 1 "exceptions add: internal error, the line does not parse"
	local new_id="$E_ID" path staged
	path=$(path_suricata_threshold)
	exc_id_exists "$new_id" && fail 1 "exceptions add: $new_id already exists; remove it first"

	ctl_lock
	staged=$(exc_stage)
	if [[ -f "$path" ]]; then
		exc_stream copy <"$path" >"$staged"
	else
		: >"$staged"
	fi
	[[ ! -s "$staged" || "$(tail -c1 "$staged")" == "" ]] || printf '\n' >>"$staged"
	printf '# dpistack: added=%s expires=%s by=%s%s\n%s\n' \
		"$(exc_today)" "$expires" "$by" "${note:+ note=$note}" "$line" >>"$staged"
	ctl_unlock
	exc_commit "$staged"
	echo "$new_id"
}

exc_id_exists() {
	EXC_FOUND_ID="$1"
	EXC_FOUND=0
	exc_each exc_match_id
	((EXC_FOUND))
}

exc_match_id() {
	[[ "$E_ID" == "$EXC_FOUND_ID" ]] && EXC_FOUND=1
	return 0
}

exc_remove() {
	local id="${1:-}" path staged
	if [[ $# -eq 1 && "$id" =~ ^panel:[0-9a-f]{16}$ ]]; then
		exc_panel remove "$id"
		return
	fi
	[[ $# -eq 1 && "$id" =~ ^(suppress|limit):[0-9]+:(any|src|dst):(any|[0-9A-Fa-f.:/]+)$ ]] ||
		fail 5 "exceptions remove: an id like suppress:2001219:src:10.0.0.5 is needed (see: exceptions list)"
	path=$(path_suricata_threshold)
	exc_id_exists "$id" || fail 4 "exceptions remove: no such entry: $id"
	ctl_lock
	staged=$(exc_stage)
	exc_stream remove "$id" <"$path" >"$staged"
	ctl_unlock
	exc_commit "$staged"
	echo "removed $id"
}

# exc_prune - drops the entries past their last day. The watchdog runs it;
# it is safe to run by hand and does nothing when nothing is due.
exc_prune() {
	local path staged dropped
	path=$(path_suricata_threshold)
	[[ -f "$path" ]] || return 0
	ctl_lock
	staged=$(exc_stage)
	exc_stream prune <"$path" >"$staged"
	dropped=$EXC_DROPPED
	ctl_unlock
	if ((dropped == 0)); then
		rm -f "$staged"
		echo "nothing expired"
		return 0
	fi
	exc_commit "$staged"
	audit_append "${SUDO_USER:-root}" "cli exceptions" prune ok "removed $dropped expired (exit 0)"
	echo "removed $dropped expired"
}

cmd_exceptions() {
	[[ $# -ge 1 ]] || fail 2 "exceptions: list|add|remove|prune"
	local sub="$1"
	shift
	case "$sub" in
	list) exc_list "$@" ;;
	mark) if [[ -s "$(path_state_dir)/exceptions.json" ]]; then exc_panel mark; else echo "[]"; fi ;;
	preview) EXC_OP=preview exc_add "$@" ;;
	suppressed)
		[[ "${1:-0}" =~ ^[0-9]{1,9}$ ]] || fail 5 "invalid offset"
		exc_panel suppressed "${1:-0}"
		;;
	add) exc_add "$@" ;;
	remove) exc_remove "$@" ;;
	prune)
		[[ $# -eq 0 ]] || fail 2 "exceptions prune: no arguments"
		exc_prune
		;;
	*) fail 2 "exceptions: unknown subcommand: $sub" ;;
	esac
}

# One matcher for preview, watchdog consumers and the inbox. Preserve old
# intervals so editing a rule cannot reintroduce a previously hidden alert.
exc_panel() {
	local routes=legacy
	if [[ "$1" == behaviour ]]; then
		routes=$(conf_get ALERT_ROUTES "")
	elif [[ "$1" == record ]]; then
		if [[ -n "${CONFIG_EXPLICIT[ALERT_ROUTES]:-}" ]]; then
			routes="${CONF[ALERT_ROUTES]}"
		elif [[ -z "$(detect_channels)" ]]; then
			routes=""
		fi
	fi
	python3 -I - "$routes" "$(path_state_dir)" "$(path_suricata_eve_json)" "${CONF[DETECT_NOTIFY]:-no}" "${CONF[DETECT_NOTIFY_SEVERITY]:-high}" "$@" 3<&0 <<'PY'
import datetime as dt
import fcntl
import ipaddress
import json
import os
import sys
import tempfile
import time
from pathlib import Path

routes, root, eve, notify, severity, op = sys.argv[1:7]
args = sys.argv[7:]
os.umask(0o077)
root = Path(root)
rules = root / 'exceptions.json'
log = root / 'suppressed.jsonl'
stats = root / 'suppressed-counts.json'
now = time.time()
day = 86400
today = dt.datetime.fromtimestamp(now, dt.timezone.utc).date()

def save(path, data):
    with tempfile.NamedTemporaryFile(dir=root, delete=False, mode='w') as f:
        if path == log:
            for row in data:
                print(json.dumps(row), file=f)
        else:
            json.dump(data, f)
    os.replace(f.name, path)

def check(ok, message):
    if not ok:
        print(message, file=sys.stderr)
        sys.exit(5)

def timestamp(event):
    try:
        return dt.datetime.strptime(
            event['timestamp'][:19] + event['timestamp'][19:].replace('Z','+0000').replace(':',''),
            '%Y-%m-%dT%H:%M:%S' + ('.%f' if '.' in event['timestamp'] else '') + '%z').timestamp()
    except (ValueError, KeyError, TypeError, AttributeError):
        return 0

def matches(rule, event):
    try:
        return all(ipaddress.ip_address(event[k]) in ipaddress.ip_network(v, strict=False)
                   for k,v in rule['networks'].items())
    except (ValueError, KeyError, TypeError):
        return False

def events(stream):
    for line in stream:
        try:
            event = json.loads(line)
            if isinstance(event,dict) and event.get('event_type') == 'alert' and isinstance(event.get('alert'),dict):
                yield line, event
                continue
        except (ValueError, RecursionError):
            pass
        if op == 'filter':
            sys.stdout.buffer.write(line)

checks = dict(device='New device',country='New country',scan='Scan',dns='DNS tunnelling hint',
              upload='Large upload',beacon='Beaconing',tls='Old TLS version')
archive = root / 'behaviour.json'
if op in ('add','remove','record','behaviour'):
    root.mkdir(parents=True,exist_ok=True)
    lock = (root / 'exceptions.lock').open('a')
    fcntl.flock(lock, fcntl.LOCK_EX)
entries = json.loads(rules.read_text()) if rules.exists() else []
current = [r for r in entries if 'end' not in r]
if op in ('inbox','behaviour'):
    history=[e for e in json.loads(archive.read_text()) if e['time']>=now-7*day] if archive.exists() else []
    def key(e):
        return 'behaviour:'+e['check']+':'+e['src_ip']
    if op=='inbox':
        grouped={}
        for e in sorted(history,key=lambda x:x['time']):
            if e.get('hidden'):
                continue
            k=key(e)
            iso=dt.datetime.fromtimestamp(e['time'],dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
            a=grouped.setdefault(k,dict(key=k,source='behaviour',title=checks[e['check']],severity='warn',
                    first_seen=iso,count=0,range_count=0,count_24h=0))
            a.update(detail=e['detail'],activity=iso,last_seen=iso,context=dict(src_ip=e['src_ip'],dest_ip=e['dest_ip']))
            a['count']+=1
            a['range_count']+=int(e['time']>=now-int(args[0])*3600)
            a['count_24h']+=int(e['time']>=now-day)
        print(json.dumps(list(grouped.values())))
        sys.exit()
    try:
        batch=json.loads(os.fdopen(3,'rb').read(65537))
        check(isinstance(batch,list) and 0<len(batch)<=128,'invalid behaviour batch')
        known={e['id'] for e in history}
        new=[]
        for item in batch:
            kind=item['check']
            host=str(ipaddress.ip_address(item['host']))
            peer=str(ipaddress.ip_address(item['peer'])) if item.get('peer') else ''
            check('%' not in host+peer and kind in checks,'invalid behaviour host or check')
            ns=item['time']
            check(type(ns)==int and now-7*day<=ns/1e9<=now+300,'invalid behaviour time')
            value=item['value']
            check(isinstance(value,str) and len(value)<=24 and all(c in '0123456789.ABCDEFGHIJKLMNOPQRSTUVWXYZ' for c in value),'invalid behaviour value')
            uid=(kind,host,peer,str(ns),value)
            eid='/'.join(uid)
            if eid in known:
                continue
            known.add(eid)
            detail=dict(device='first seen',country='first flow to '+value,scan=value+' distinct hosts',
                    dns=value+' long queries',upload=value+' MB sent',beacon='every '+value+' s',tls='TLS '+value)[kind]
            e=dict(id=eid,time=ns/1e9,check=kind,src_ip=host,dest_ip=peer,detail=host+' → '+peer+' · '+detail)
            new.append(e)
    except (ValueError,TypeError,KeyError,AttributeError,RecursionError):
        check(False,'invalid behaviour input')
if op == 'list':
    for r in current:
        left = None if r['expires']=='never' else (dt.datetime.strptime(r['expires'],'%Y-%m-%d').date()-today).days
        r.update(days_left=left,expired=left is not None and left<0)
    print(json.dumps(current))
elif op in ('add','preview','remove'):
    if op == 'remove':
        old, = args
    else:
        sid, track, ip, dest, expires, by, note, old, pause, behaviour = args
        check((behaviour in checks and sid=='0') or (not behaviour and 0<int(sid)<=2147483647),'invalid sid')
        check(bool(track)==bool(ip) and (not dest or track=='src'),'--ip needs --track src|dst and a pair starts with src')
        nets = {}
        if ip:
            nets['src_ip' if track=='src' else 'dest_ip'] = ip
        if dest:
            nets['dest_ip'] = dest
        for address in nets.values():
            try:
                ipaddress.ip_network(address,strict=False)
            except ValueError:
                check(False,'invalid address or network')
        rule = dict(scope='panel',kind='suppress',sid=int(sid),track=track or 'any',ip=ip or 'any',
                    dest=dest,networks=nets,added=str(today),expires=expires,by=by,note=note,start=now,paused_until=0)
        if behaviour:
            rule['behaviour']=behaviour
        if op=='preview' and behaviour:
            candidates = [e for e in json.loads(archive.read_text()) if e['check']==behaviour and e['time']>=now-day] if archive.exists() else []
            print(json.dumps(dict(total=len(candidates),hidden=sum(matches(rule,e) for e in candidates))))
            sys.exit()
        if op=='preview':
            total = hidden = 0
            if os.path.isfile(eve):
                with open(eve,'rb') as f:
                    f.seek(max(0,os.fstat(f.fileno()).st_size-8388608))
                    for _,event in events(f):
                        if event['alert'].get('signature_id')==int(sid) and now-day<=timestamp(event)<=now:
                            total += 1
                            hidden += matches(rule,event)
            print(json.dumps(dict(total=total,hidden=hidden)))
            sys.exit()
        check(not any(r['sid']==int(sid) and r.get('behaviour','')==behaviour and r['networks']==nets and r['id']!=old for r in current),'exception already exists')
        rule['id'] = old or 'panel:'+os.urandom(8).hex()
        if pause:
            check(old and pause=='24','pause requires an existing entry and 24 hours')
    if old:
        prev = next((r for r in current if r['id']==old),None)
        check(prev,'unknown panel exception')
        if op=='add' and pause:
            rule = dict(prev,start=now,paused_until=int(now)+day)
        prev['end'] = now
    if op=='add':
        entries.append(rule)
    save(rules,entries)
    if op=='add':
        print(rule['id'])
else:
    counts = json.loads(stats.read_text()) if stats.exists() and op in ("record","suppressed","behaviour") else {}
    rows = []
    if op in ('record','suppressed','behaviour') and log.exists():
        with log.open() as f:
            for line in f:
                row=json.loads(line)
                if row['time']>=now-7*day:
                    rows.append(row)
    if op=='suppressed':
        for c in counts.values():
            c.update(day=0,week=0)
        for row in rows:
            c=counts.setdefault(row['suppressed_by'],dict(day=0,week=0))
            c['day']+=int(row['time']>=now-day)
            c['week']+=1
        offset=int(args[0])
        print(json.dumps(dict(counts=counts,rows=rows[::-1][offset:offset+25],size=len(rows))))
        sys.exit()
    by_sid={}
    for r in entries:
        by_sid.setdefault(r.get('behaviour') or r['sid'],[]).append(r)
    marks = []
    stream=((None,e) for e in new) if op=='behaviour' else events(os.fdopen(3,'rb'))
    for line,event in stream:
        if op=='mark':
            marks.append('')
        if op=='behaviour':
            sid=event['check']
            t=event['time']
        else:
            sid=event['alert'].get('signature_id')
            if not isinstance(sid,int) or sid<=0:
                if op=='filter':
                    sys.stdout.buffer.write(line)
                continue
            t=timestamp(event)
        for r in by_sid.get(sid,[]):
            if not (max(r['start'],r['paused_until'])<=t<r.get('end',float('inf'))):
                continue
            if r['expires']!='never' and str(dt.datetime.fromtimestamp(t, dt.timezone.utc).date())>r['expires']:
                continue
            if not matches(r,event):
                continue
            if op=='mark':
                marks[-1]=r['id']
            if op in ('record','behaviour'):
                key=r['id']
                c=counts.setdefault(key,dict(total=0,would_notify=0,last=0))
                c['total']+=1
                c['last']=max(t,c['last'])
                rank=event.get('alert',{}).get('severity',3)
                eligible = isinstance(rank,int) and rank<={'high':1,'medium':2,'low':3}.get(severity,1)
                if routes!='legacy':
                    eligible = ',sev%s:' % rank in ','+routes
                if op=='behaviour':
                    event['hidden']=True
                    event['timestamp']=dt.datetime.fromtimestamp(t,dt.timezone.utc).isoformat()
                    event['alert']=dict(signature=checks[sid])
                    c['would_notify']+=int(',behaviour:' in ','+routes)
                else:
                    c['would_notify']+=int(notify=='yes' and eligible)
                if t>=now-7*day:
                    rows.append(dict(time=t,suppressed_by=key,note=r['note'],event=event))
            break
        else:
            if op=='filter':
                sys.stdout.buffer.write(line)
    if op=='mark':
        print(json.dumps(marks))
    if op=='behaviour':
        save(archive,(history+new)[-50000:])
        if ',behaviour:' in ','+routes:
            for identity in sorted({key(e)[10:] for e in new if not e.get('hidden')}):
                print(identity)
    if op=='record' or (op=='behaviour' and any(e.get('hidden') for e in new)):
        save(log,rows)
        save(stats,counts)
PY
}

exc_visible() {
	if [[ -s "$(path_state_dir)/exceptions.json" ]]; then
		exc_panel filter
	else
		cat
	fi
}
