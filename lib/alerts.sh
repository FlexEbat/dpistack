#!/usr/bin/env bash
# The Alert Center: the alerts of the watchdog and of
# Suricata, with a state a person sets: new, acknowledged, snoozed until,
# resolved. Nothing is stored about the alerts themselves: they are read each
# time, a watchdog alert from health.json (a check that is warn or crit) and a
# Suricata alert from the tail of eve.json (one per rule, with a count). What
# is stored, in /var/lib/dpistack/alerts-state.json, is what people decided:
#
#   {"version":1,"alerts":{"watch:disk.free":{"state":"acknowledged","at":"...",
#    "by":"admin","note":"...","until":null,"title":"...",...}},
#    "assign":{"sid:2024897":{"to":"an","by":"admin","at":"..."}},"history":[...]}
#
# An assignment is kept apart from the decision: who looks after an alert is
# not what was decided about it, and it can be set before anything is decided.
#
# The file has one writer, `dpistack alerts` as root (the panel calls the
# verb), under a lock and replaced atomically. Sourced by install.sh; it
# defines functions only.

ALERTS_KEY_RE='^(behaviour:(device|country|scan|dns|upload|beacon|tls):[a-f0-9:.]{2,45}|watch:[a-z0-9_.-]{1,64}|monitor:(ping|tcp|dns|https?|snmp):[A-Za-z0-9_-]{1,32}|sid:[0-9]{1,10})$'
ALERTS_NOTE_RE='^[A-Za-z0-9 ._:/@+,=-]{0,80}$'
ALERTS_BY_RE='^[A-Za-z0-9][A-Za-z0-9._@-]{0,31}$'
ALERTS_EVE_TAIL=8388608
ALERTS_KEEP_DAYS=30
ALERTS_HISTORY_MAX=500
ALERTS_HISTORY_SHOW=100

alerts_now() { "${DPISTACK_NOW_CMD:-date}" +%s; }

# alerts_iso <epoch> - UTC, in the form of health.json and events.jsonl.
alerts_iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

# alerts_eve_lines - the alert events of the tail of eve.json, one JSON object
# a line. A line cut by the tail, or one that is not JSON, is skipped.
alerts_eve_lines() {
	local eve
	eve=$(path_suricata_eve_json)
	[[ -r "$eve" ]] || return 0
	tail -c "$ALERTS_EVE_TAIL" "$eve" 2>/dev/null | exc_visible | grep -E '"event_type"[[:space:]]*:[[:space:]]*"alert"' |
		jq -cR 'fromjson? | select(.event_type == "alert")' 2>/dev/null || true
}

# alerts_conditions - what is wrong now, as a JSON array. `activity` is the
# time of the last change, to tell a resolved alert that came back.
alerts_conditions() {
	local health watch='[]' suri='[]'
	health=$(path_health_json)
	if [[ -r "$health" ]]; then
		watch=$(jq -c '. as $h | [.checks[]? | select(.status == "warn" or .status == "crit")
			| {key: ("watch:" + .id), source: "watchdog", severity: .status, title: .id,
			   detail: ((.value | tostring) + (if (.detail // "") != "" then ": " + .detail else "" end)),
			   first_seen: (.since // $h.ts), last_seen: $h.ts, count: null, activity: (.since // $h.ts)}]' "$health" 2>/dev/null) || watch='[]'
	fi
	suri=$(alerts_eve_lines | jq -sc 'group_by(.alert.signature_id)
		| map({key: ("sid:" + (.[0].alert.signature_id | tostring)), source: "suricata",
		       severity: (if (.[0].alert.severity // 3) <= 1 then "crit" elif .[0].alert.severity == 2 then "warn" else "info" end),
		       title: .[0].alert.signature, detail: (.[0].alert.category // ""),
		       first_seen: (map(.timestamp) | min), last_seen: (map(.timestamp) | max),
		       count: length, activity: (map(.timestamp) | max)})' 2>/dev/null) || suri='[]'
	# The index the watchdog keeps reaches further back than the tail does:
	# one entry per rule, so an old alert nobody has looked at stays in the
	# list. Where both know a rule the count is the larger, the span the wider.
	local idx
	idx=$(path_alerts_index)
	if [[ -r "$idx" ]]; then
		local merged
		merged=$(jq -nc --slurpfile recent <(printf '%s' "$suri") --slurpfile index "$idx" '
			([($index[0] // {}) | to_entries[] | .value | {key: ("sid:" + (.sid | tostring)), source: "suricata",
				severity: (if (.severity // 3) <= 1 then "crit" elif .severity == 2 then "warn" else "info" end),
				title: .msg, detail: (.category // ""), first_seen: .first_seen, last_seen: .last_seen, count: .count, count_7d, hours_covered, activity: .last_seen}]) as $i
			| ($recent[0] + $i) | group_by(.key) | map(sort_by(.last_seen) | .[-1] + {count_7d: (map(.count_7d)|max), hours_covered: (map(.hours_covered)|max), first_seen: (map(.first_seen) | min), count: (map(.count) | max), activity: (map(.activity) | max)})' 2>/dev/null) && suri="$merged"
	fi
	local active
	active=$(path_monitor_alerts)
	if [[ -s "$active" ]]; then
		watch=$(jq -c --argjson a "$watch" '$a + [.[]]' "$active")
	fi
	local findings='[]'
	if [[ -s "$(path_state_dir)/behaviour.json" ]]; then
		findings=$(exc_panel inbox "${1:-168}") || return 1
	fi
	jq -nc --argjson a "$watch" --slurpfile b <(printf '%s' "$suri") --slurpfile c <(printf '%s' "$findings") '$a + $b[0] + $c[0]'
}

alerts_state_read() {
	local f
	f=$(path_alerts_state)
	if [[ -r "$f" ]] && jq -e 'type == "object" and (.alerts | type == "object")' "$f" >/dev/null 2>&1; then
		cat "$f"
	else
		echo '{"version":1,"alerts":{},"history":[]}'
	fi
}

# alerts_merge <conditions> <state> <now> - every alert with its effective
# state, the ones that cleared after a decision included (state resolved).
alerts_merge() {
	jq -nc --slurpfile conditions <(printf '%s' "$1") --slurpfile state <(printf '%s' "$2") --argjson now "$3" '
		def rank: {new: 0, acknowledged: 1, snoozed: 2, resolved: 3}[.];
		def sev: {crit: 0, warn: 1, info: 2}[.];
		$conditions[0] as $conds | $state[0] as $st | ($st.alerts // {}) as $dec
		| ($conds | map(. as $c | ($dec[$c.key] // null) as $d
			| del(.activity) + {
				state: (if $d == null then "new"
					elif $d.state == "acknowledged" then "acknowledged"
					elif $d.state == "snoozed" then (if $d.until > $now then "snoozed" else "new" end)
					elif $d.state == "resolved" then (if ($c.activity[0:19]) > ($d.at[0:19]) then "new" else "resolved" end)
					else "new" end),
				by: ($d.by // null), note: ($d.note // ""), decided_at: ($d.at // null),
				until: (if $d != null and $d.state == "snoozed" and $d.until > $now then $d.until else null end),
				cleared: false}))
		+ ($dec | to_entries | map(select(.key as $k | ($conds | map(.key) | index($k)) == null)
			| .value + {key: .key, state: "resolved", decided_at: .value.at, until: null, cleared: true}
			| {key, source, severity, title, detail, first_seen, last_seen, count, state, by, note, decided_at, until, cleared}))
		| sort_by(.last_seen) | reverse | sort_by([(.state | rank), (.severity | sev)])
		| map(. + {assignee: (($st.assign // {})[.key].to // null), assigned_by: (($st.assign // {})[.key].by // null), assigned_at: (($st.assign // {})[.key].at // null)})'
}

alerts_counts() {
	jq -c '{new: (map(select(.state == "new")) | length),
		acknowledged: (map(select(.state == "acknowledged")) | length),
		snoozed: (map(select(.state == "snoozed")) | length),
		resolved: (map(select(.state == "resolved")) | length),
		new_crit: (map(select(.state == "new" and .severity == "crit")) | length)}' <<<"$1"
}

# alerts_list [--state S] [--source S] [--severity S] [--assignee NAME|none] [--json]
alerts_list() {
	local period="" json=0 fs="" fsrc="" fsev="" fasg=""
	while (($#)); do
		case "$1" in
		--json)
			json=1
			shift
			;;
		--range)
			case "${2:-}" in
			1h | 6h | 24h | 7d) period="$2" ;;
			*) fail 5 "alerts list: invalid range" ;;
			esac
			shift 2
			;;
		--state | --source | --severity | --assignee)
			[[ $# -ge 2 ]] || fail 2 "alerts list: $1 needs a value"
			case "$1" in
			--state)
				[[ "$2" =~ ^(new|acknowledged|snoozed|resolved)$ ]] || fail 5 "alerts list: state is new, acknowledged, snoozed or resolved"
				fs="$2"
				;;
			--source)
				[[ "$2" =~ ^(watchdog|suricata|monitor|behaviour)$ ]] || fail 5 "alerts list: source is watchdog, monitor, behaviour or suricata"
				fsrc="$2"
				;;
			--severity)
				[[ "$2" =~ ^(crit|warn|info)$ ]] || fail 5 "alerts list: severity is crit, warn or info"
				fsev="$2"
				;;
			--assignee)
				[[ "$2" == none || "$2" =~ $ALERTS_BY_RE ]] || fail 5 "alerts list: assignee is a user name, or none"
				fasg="$2"
				;;
			esac
			shift 2
			;;
		*) fail 2 "alerts list: unknown argument: $1" ;;
		esac
	done
	command -v jq >/dev/null 2>&1 || fail 1 "alerts: jq is needed"
	local now all counts shown
	now=$(alerts_now)
	local hours="${period%h}"
	[[ "$period" == 7d ]] && hours=168
	all=$(alerts_merge "$(alerts_conditions "${hours:-168}")" "$(alerts_state_read)" "$now")
	if [[ -n "$period" ]]; then
		all=$(alerts_enrich "$hours" "$now" <<<"$all") || fail 1 "could not read alert context"
	fi
	counts=$(alerts_counts "$all")
	shown=$(jq -c --arg s "$fs" --arg src "$fsrc" --arg sev "$fsev" --arg asg "$fasg" \
		'map(select(($s == "" or .state == $s) and ($src == "" or .source == $src) and ($sev == "" or .severity == $sev)
			and ($asg == "" or ($asg == "none" and .assignee == null) or .assignee == $asg)))' <<<"$all")
	local doc
	local coverage=null
	if [[ -n "$period" ]]; then coverage=$(alerts_coverage); fi
	doc=$(jq -c --arg ts "$(alerts_iso "$now")" --argjson c "$counts" --argjson coverage "$coverage" '
		{ts:$ts, alerts:., counts:$c} + (if $coverage then {coverage:$coverage} else {} end)' <<<"$shown")
	if ((json)); then
		printf '%s\n' "$doc"
		return 0
	fi
	jq -r '"alerts: \(.counts.new) new (\(.counts.new_crit) critical), \(.counts.acknowledged) acknowledged, \(.counts.snoozed) snoozed, \(.counts.resolved) resolved",
		(.alerts[] | "  [\(.state)] \(.severity) \(.key): \(.title)" + (if .count then " (x\(.count))" else "" end)
			+ (if .until then " until \(.until)" else "" end) + (if .by then " by \(.by)" else "" end) + (if .assignee then " -> \(.assignee)" else "" end))' <<<"$doc"
}

# alerts_history [--limit N] [--json] - what people did, and the status
# changes of the watchdog, the newest first.
alerts_history() {
	local json=0 limit="$ALERTS_HISTORY_SHOW"
	while (($#)); do
		case "$1" in
		--json)
			json=1
			shift
			;;
		--limit)
			[[ $# -ge 2 && "$2" =~ ^[0-9]{1,4}$ ]] || fail 5 "alerts history: --limit is a number"
			limit="$2"
			((limit >= 1 && limit <= ALERTS_HISTORY_MAX)) || fail 5 "alerts history: --limit is 1 to $ALERTS_HISTORY_MAX"
			shift 2
			;;
		*) fail 2 "alerts history: unknown argument: $1" ;;
		esac
	done
	command -v jq >/dev/null 2>&1 || fail 1 "alerts: jq is needed"
	local events='[]' ev
	ev=$(path_events_jsonl)
	if [[ -r "$ev" ]]; then
		events=$(tail -n 2000 "$ev" | jq -cR 'fromjson? | select(.ts and .check)
			| {ts, kind: "event", key: ("watch:" + .check), action: "status", by: null, note: "", detail: ((.from // "") + " to " + (.to // "") + (if (.detail // "") != "" then ": " + .detail else "" end))}' 2>/dev/null | jq -sc .) || events='[]'
	fi
	local doc
	doc=$(jq -nc --argjson st "$(alerts_state_read)" --argjson ev "$events" --argjson n "$limit" \
		'{history: ((($st.history // []) | map(. + {kind: "action", detail: (.title // "")})) + $ev | sort_by(.ts) | reverse | .[0:$n])}')
	if ((json)); then
		printf '%s\n' "$doc"
		return 0
	fi
	jq -r '.history[] | "\(.ts) \(.kind) \(.key) \(.action)" + (if .by then " by \(.by)" else "" end) + (if .detail != "" then " (\(.detail))" else "" end)' <<<"$doc"
}

# alerts_act ack|snooze|resolve|reopen|assign|unassign <key> [--for 1h|4h|24h|7d] [--to NAME] [--note T] [--by NAME]
alerts_act() {
	local action="$1" key="${2:-}" dur="" note="" to="" by="${SUDO_USER:-root}"
	shift
	[[ $# -ge 1 ]] && shift
	[[ -n "$key" ]] || fail 2 "alerts $action: an alert key is needed (watch:<check> or sid:<number>)"
	while (($#)); do
		case "$1" in
		--for | --note | --by | --to)
			[[ $# -ge 2 ]] || fail 2 "alerts $action: $1 needs a value"
			case "$1" in
			--to) to="$2" ;;
			--for) dur="$2" ;;
			--note) note="$2" ;;
			--by) by="$2" ;;
			esac
			shift 2
			;;
		*) fail 2 "alerts $action: unknown argument: $1" ;;
		esac
	done
	[[ "$key" =~ $ALERTS_KEY_RE ]] || fail 5 "alerts $action: the key is watch:<check>, monitor:<kind>:<name>, behaviour:<check>:<host> or sid:<number>"
	[[ "$note" =~ $ALERTS_NOTE_RE ]] || fail 5 "alerts $action: the note is 80 characters of letters, digits and . _ : / @ + , = -"
	[[ "$by" =~ $ALERTS_BY_RE ]] || fail 5 "alerts $action: --by is a user name"
	if [[ "$action" == assign ]]; then
		[[ -n "$to" ]] || fail 2 "alerts assign: --to NAME is needed"
		[[ "$to" =~ $ALERTS_BY_RE ]] || fail 5 "alerts assign: --to is a user name"
	elif [[ -n "$to" ]]; then
		fail 5 "alerts $action: --to is only for assign"
	fi
	[[ "$action" != note || -n "${note// /}" ]] || fail 5 "alerts note: missing text"
	local secs=0
	if [[ "$action" == snooze ]]; then
		case "$dur" in
		1h) secs=3600 ;;
		4h) secs=14400 ;;
		24h) secs=86400 ;;
		7d) secs=604800 ;;
		*) fail 5 "alerts snooze: --for is 1h, 4h, 24h or 7d" ;;
		esac
	elif [[ -n "$dur" ]]; then
		fail 5 "alerts $action: --for is only for snooze"
	fi
	command -v jq >/dev/null 2>&1 || fail 1 "alerts: jq is needed"
	command -v flock >/dev/null 2>&1 || fail 1 "alerts: flock is needed"

	local dir lock now at conds st snap
	dir=$(path_state_dir)
	mkdir -p "$dir" || fail 1 "alerts: cannot create $dir"
	lock="$dir/alerts-state.lock"
	exec {lock_fd}>"$lock" || fail 1 "alerts: cannot open the lock"
	flock -x "$lock_fd"
	now=$(alerts_now)
	at=$(alerts_iso "$now")
	conds=$(alerts_conditions)
	st=$(alerts_state_read)
	# What the alert looks like now, or as the decision remembers it.
	snap=$(jq -nc --arg k "$key" --slurpfile conditions <(printf '%s' "$conds") --slurpfile state <(printf '%s' "$st") '
		$conditions[0] as $c | $state[0] as $st |
		(($c | map(select(.key == $k)) | first) // null) as $live
		| if $live != null then $live | {source, severity, title, detail, first_seen, last_seen, count}
		  elif ($st.alerts[$k] // null) != null then $st.alerts[$k] | {source, severity, title, detail, first_seen, last_seen, count}
		  else null end')
	if [[ "$snap" == null ]]; then
		exec {lock_fd}>&-
		fail 5 "alerts $action: no such alert: $key"
	fi
	local cutoff new tmp
	cutoff=$(alerts_iso $((now - ALERTS_KEEP_DAYS * 86400)))
	new=$(jq -nc --arg k "$key" --arg action "$action" --arg at "$at" --arg by "$by" --arg note "$note" --arg to "$to" \
		--argjson secs "$secs" --argjson now "$now" --argjson snap "$snap" --slurpfile state <(printf '%s' "$st") --slurpfile conditions <(printf '%s' "$conds") \
		--arg cutoff "$cutoff" --argjson max "$ALERTS_HISTORY_MAX" '
		def decision: {ack: "acknowledged", snooze: "snoozed", resolve: "resolved"}[$action];
		$conditions[0] as $conds | $state[0]
		| .assign = (.assign // {})
		| if $action == "note" then .
		  elif $action == "reopen" then del(.alerts[$k])
		  elif $action == "assign" then .assign[$k] = {to: $to, by: $by, at: $at, note: $note}
		  elif $action == "unassign" then del(.assign[$k])
		  else .alerts[$k] = ($snap + {state: decision, at: $at, by: $by, note: $note,
				until: (if $action == "snooze" then $now + $secs else null end)}) end
		| .history = ((.history // []) + [{ts: $at, key: $k, action: $action, by: $by, note: $note, title: $snap.title}
			+ (if $action == "assign" then {to: $to} else {} end)])[-$max:]
		| .alerts |= with_entries(select(.value.at[0:19] >= $cutoff[0:19]
			or (.value.state != "resolved" and (.key as $x | $conds | map(.key) | index($x)) != null)))
		| .assign |= with_entries(select(.value.at[0:19] >= $cutoff[0:19] or (.key as $x | $conds | map(.key) | index($x)) != null))
		| .version = 1')
	tmp=$(mktemp "$dir/alerts-state.XXXXXX") || fail 1 "alerts: cannot write in $dir"
	printf '%s\n' "$new" >"$tmp"
	chmod 0644 "$tmp"
	mv -f "$tmp" "$(path_alerts_state)"
	exec {lock_fd}>&-
	case "$action" in
	note) log INFO "note added to alert $key by $by" ;;
	ack) log INFO "alert $key acknowledged by $by" ;;
	snooze) log INFO "alert $key snoozed for $dur by $by" ;;
	resolve) log INFO "alert $key resolved by $by" ;;
	reopen) log INFO "alert $key reopened by $by" ;;
	assign) log INFO "alert $key assigned to $to by $by" ;;
	unassign) log INFO "alert $key unassigned by $by" ;;
	esac
}

# cmd_alerts list|history|ack|snooze|resolve|reopen|assign|unassign
cmd_alerts() {
	local sub="${1:-}"
	[[ $# -ge 1 ]] && shift
	case "$sub" in
	behaviour)
		[[ $# == 0 ]] || fail 2 "alerts behaviour takes JSON on stdin"
		local deliveries watch
		deliveries=$(exc_panel behaviour) || return "$?"
		watch=$(path_watch_bin)
		if [[ -n "$deliveries" && -x "$watch" ]]; then
			"$watch" --behaviour <<<"$deliveries" >/dev/null 2>&1 || true
		fi
		;;
	monitor) monitor_transition "$@" ;;
	list) alerts_list "$@" ;;
	history) alerts_history "$@" ;;
	note)
		alerts_act note "$@"
		;;
	deliveries)
		[[ $# == 1 && "$1" == --json ]] || fail 2 "alerts deliveries --json"
		tail -n 50 "$(path_state_dir)/deliveries.jsonl" 2>/dev/null | jq -s '{deliveries:reverse}' || true
		;;
	test)
		[[ $# == 1 && "$1" =~ ^(log|tg|mail|webhook|syslog)$ ]] || fail 5 "alerts test: invalid channel"
		"$(path_watch_bin)" --test-channel "$1" || fail 1 "channel test failed. See delivery log"
		;;
	ack | snooze | resolve | reopen | assign | unassign) alerts_act "$sub" "$@" ;;
	*) fail 2 "alerts: list [--state S] [--source S] [--severity S] [--assignee NAME|none] [--json] | history [--limit N] [--json] | ack|resolve|reopen|unassign <key> [--note T] | snooze <key> --for 1h|4h|24h|7d [--note T] | assign <key> --to NAME [--note T]" ;;
	esac
}

alerts_failure() {
	local watch
	watch=$(path_watch_bin)
	[[ -x "$watch" && ",$(conf_get ALERT_ROUTES '')" == *",$1:"* ]] || return 0
	"$watch" --failure "$1" >/dev/null 2>&1 || true
}

# One count per enabled SID and technique, including local rules.
alerts_coverage() {
	local file
	for file in "$(path_suricata_ruleset)" "$(path_suricata_local_rules)"; do
		if [[ -r "$file" ]]; then
			cat "$file"
			echo
		fi
	done | awk '/^[ \t]*(alert|pass|drop|reject[a-z]*) / && /mitre_technique_id/ {
		# Ignore keywords that occur only in a quoted message or content.
		gsub(/"([^"\\]|\\.)*"/,"")
		if (!match($0,/[;(][ \t]*sid:[ ]*[0-9]+;/)) next
		sid=substr($0,RSTART,RLENGTH); gsub(/[^0-9]/,"",sid)
		if (!match($0,/[;(][ \t]*metadata:[^;]+;/)) next
		s=substr($0,RSTART,RLENGTH)
		while (match(s,/mitre_technique_id[ ]+[Tt][0-9]+([.][0-9]+)?/)) {
			id=substr(s,RSTART,RLENGTH); s=substr(s,RSTART+RLENGTH)
			sub(/^.* /,"",id); id=toupper(id)
			if ((length(id)==5 || length(id)==9) && !seen[id,sid]++) count[id]++
		}
	} END {for (id in count) print id,count[id]}' | jq -Rn 'reduce inputs as $s ({}; ($s|split(" ")) as $p | .[$p[0]]=($p[1]|tonumber))'
}

# Join after filtering. Payloads travel only over pipes, never via argv, the
# index, decision history or the delivery log. Context is bounded by the EVE tail.
alerts_enrich() {
	local hours="$1" stamp="$2" index eve
	index=$(path_alerts_index)
	eve=$(path_suricata_eve_json)
	[[ -r "$index" ]] || index=/dev/null
	jq -c --argjson hours "$hours" --argjson now "$stamp" --arg payload "$(conf_get EVE_ALERT_PAYLOAD no)" \
		--slurpfile idx <(jq -c . "$index" 2>/dev/null) --slurpfile state <(alerts_state_read) \
		--slurpfile events <(tail -c "$ALERTS_EVE_TAIL" "$eve" 2>/dev/null | exc_visible | jq -Rc '
			fromjson? | select(.timestamp|type=="string") |
			{timestamp,src_ip,dest_ip,flow_id:(.flow_id|if . then tostring else null end)} +
			(if .event_type=="alert" then {sid:(.alert.signature_id|tostring),src_port,dest_port,proto,app_proto,
				techniques:([.alert.metadata.mitre_technique_id[]? | strings | ascii_upcase | select(test("^T[0-9]{4}([.][0-9]{3})?$"))]|unique),
				payload_printable:(.payload_printable // "" | strings | .[:256])} else {} end)') '
		def epoch: try (capture("^(?<t>[0-9T:-]{19})(?:[.][0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})$")
			| (.z|gsub(":";"")) as $z | (.t+"Z"|fromdateiso8601) -
			(if $z=="Z" then 0 else ((($z[1:3]|tonumber)*60+($z[3:5]|tonumber))*60*(if $z[0:1]=="-" then -1 else 1 end)) end)) catch empty;
		def clip: until(utf8bytelength<=256; .[:-1]);
		($now/3600|floor) as $h |
		($events | map(. + {time:([.timestamp | epoch][0] // 0)})) as $ev |
		($ev | map(select(.sid and .time>=$now-$hours*3600 and .time<=$now)) | group_by(.sid) | map({key:.[0].sid,value:.})|from_entries) as $groups |
		($now - $hours*3600) as $cutoff |
		map(select(((.source=="watchdog" or .source=="monitor") and .cleared!=true)
			or (([.last_seen|strings|epoch][0] // 0) >= $cutoff)
			or (([.decided_at|strings|epoch][0] // 0) >= $cutoff))) |
		map(.key as $key | .notes=[$state[0].history[]? | select(.key==$key and (.note//"")!="") | {ts,by,note}] |
			if .source!="suricata" then . else
			($key[4:]) as $sid | ($idx[0][$sid] // {}) as $i |
			($groups[$sid] // []) as $recent |
			($recent|max_by(.time)) as $e |
			.range_count=([($i.hourly // {} | to_entries | map(select((.key|tonumber)>$h-$hours and (.key|tonumber)<=$h)|.value)|add // 0),($recent|length)]|max) |
			.techniques=($e.techniques // $i.techniques // []) |
			.context=(if $e then ($e|{src_ip,dest_ip,src_port,dest_port,proto,app_proto,flow_id}) +
				(if $payload=="yes" and $e.payload_printable!="" then {payload_printable:($e.payload_printable|clip)} else {} end)
				else ($i.context // {}) end) |
			.context += {same_flow:(if .context.flow_id then .context.flow_id as $f | [$ev[]|select(.flow_id==$f)]|length else null end),
				host_hour:(if $e.src_ip then [$ev[]|select(.time>$e.time-3600 and .time<=$e.time and (.src_ip==$e.src_ip or .dest_ip==$e.src_ip))]|length else null end),
				hosts:([$recent[].src_ip|strings]|unique|length)}
			end)'
}

monitor_transition() {
	[[ $# == 0 ]] || fail 2 "alerts monitor"
	local input key file next now old watch
	input=$(jq -ces 'select(length==1) | .[0] | select((.failing|type=="boolean") and
		(.kind|test("^(ping|tcp|dns|https?|snmp)$")) and (.name|test("^[A-Za-z0-9_-]{1,32}$")))') || fail 5 "invalid monitor"
	key=$(jq -r '"monitor:"+.kind+":"+.name' <<<"$input")
	ctl_lock
	file=$(path_monitor_alerts)
	[[ -e "$file" ]] || echo '{}' | atomic_write "$file" 0600 || fail 1 "cannot create monitor state"
	now=$(alerts_iso "$(alerts_now)")
	old=$(jq -r --arg k "$key" 'has($k)' "$file") || fail 1 "cannot read monitor state"
	next=$(jq -ce --arg k "$key" --arg ts "$now" --argjson r "$input" '
		if $r.failing then .[$k]={key:$k,source:"monitor",severity:"warn",title:($r.name+" ("+$r.kind+")"),
			detail:"Failure threshold reached",first_seen:(.[$k].first_seen // $ts),last_seen:$ts,count:null,activity:$ts}
		else del(.[$k]) end' "$file") || fail 1 "invalid monitor state"
	printf '%s\n' "$next" | atomic_write "$file" 0600 || fail 1 "cannot update monitor state"
	ctl_unlock
	watch=$(path_watch_bin)
	if [[ "$old" == false && -x "$watch" ]] && jq -e .failing <<<"$input" >/dev/null; then
		"$watch" --monitor "${key#monitor:}" >/dev/null 2>&1 || true
	fi
}
