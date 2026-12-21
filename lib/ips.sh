#!/usr/bin/env bash
# IPS mode: the DPISTACK chain and its jumps. Shared by
# dpistack (mode, fw) and the installer (uninstall).
#
# The installer never flushes, deletes or reorders a chain that is not its
# own. What it does add to the standard chains is one rule each, the jump
# "-j DPISTACK" at position 1 (IPS_NFQ_CHAINS says which chains); the
# chain DPISTACK holds one NFQUEUE rule with --queue-bypass, so a stopped
# Suricata lets traffic through instead of cutting the network.

IPS_CHAIN="DPISTACK"
IPS_QUEUE_NUM=0
IPS_ALL_CHAINS=(INPUT OUTPUT FORWARD)

# ips_tools - the iptables front ends that exist (v4 and v6 if there).
ips_tools() {
	command -v iptables >/dev/null 2>&1 && echo iptables
	command -v ip6tables >/dev/null 2>&1 && echo ip6tables
	return 0
}

# ips_backend - which firewall front end carries the queue rules: iptables
# where it exists (also iptables-nft), nft on a system that has only nft
# (a minimal Rocky/Alma, say). Prints nothing when there is neither.
# nft keeps its own table "inet dpistack" (v4 and v6 in one), so the rules of
# the host stay untouched there too.
ips_backend() {
	if command -v iptables >/dev/null 2>&1; then
		echo iptables
	elif command -v nft >/dev/null 2>&1; then
		echo nft
	fi
	return 0
}

IPS_NFT_TABLE="dpistack"

# ips_nft_hook <chain> - the nft hook of an iptables chain name.
ips_nft_hook() {
	case "$1" in
	INPUT) echo input ;;
	OUTPUT) echo output ;;
	FORWARD) echo forward ;;
	esac
}

# ips_nft_ruleset <chains> - the table as one nft script. "add" and "delete"
# first make the rebuild atomic and repeatable whether or not it existed.
ips_nft_ruleset() {
	local chain hook
	echo "add table inet $IPS_NFT_TABLE"
	echo "delete table inet $IPS_NFT_TABLE"
	echo "table inet $IPS_NFT_TABLE {"
	for chain in $(ips_nfq_chains "$1"); do
		hook=$(ips_nft_hook "$chain")
		[[ -n "$hook" ]] || continue
		echo "	chain $hook {"
		echo "		type filter hook $hook priority -10; policy accept;"
		echo "		queue num $IPS_QUEUE_NUM bypass"
		echo "	}"
	done
	echo "}"
}

# ips_nfq_chains - the chains that get the jump, from IPS_NFQ_CHAINS.
ips_nfq_chains() {
	local list="${1:-INPUT,OUTPUT,FORWARD}" c
	local IFS=,
	for c in $list; do
		[[ -n "$c" ]] && echo "$c"
	done
	return 0
}

# ips_fw_apply <chains> - create and fill DPISTACK, put the jumps in.
# Repeatable: the chain is rebuilt, a jump is added only if missing.
ips_fw_apply() {
	if [[ -f "$(path_bridge)" ]]; then
		bridge_queue_apply
		return
	fi
	local chains="$1" tool chain
	if [[ "$(ips_backend)" == "nft" ]]; then
		ips_nft_ruleset "$chains" | nft -f - || return 1
		return 0
	fi
	# iptables carries the rules: a table left by an earlier nft run must go,
	# or every packet would be queued twice.
	ips_nft_remove
	for tool in $(ips_tools); do
		"$tool" -w -N "$IPS_CHAIN" 2>/dev/null || true
		"$tool" -w -F "$IPS_CHAIN" || return 1
		"$tool" -w -A "$IPS_CHAIN" -j NFQUEUE --queue-num "$IPS_QUEUE_NUM" --queue-bypass || return 1
		for chain in $(ips_nfq_chains "$chains"); do
			"$tool" -w -C "$chain" -j "$IPS_CHAIN" 2>/dev/null ||
				"$tool" -w -I "$chain" 1 -j "$IPS_CHAIN" || return 1
		done
	done
	return 0
}

# ips_fw_present - DPISTACK exists in iptables.
ips_fw_present() {
	if [[ -f "$(path_bridge)" ]]; then
		bridge_queue_present
		return
	fi
	local tool
	ips_nft_present && return 0
	for tool in $(ips_tools); do
		"$tool" -w -n -L "$IPS_CHAIN" >/dev/null 2>&1 && return 0
	done
	return 1
}

# ips_fw_remove - take out every jump to DPISTACK (whatever the current
# IPS_NFQ_CHAINS says) and then the chain itself. Nothing else is touched.
ips_fw_remove() {
	if [[ -f "$(path_bridge)" ]]; then
		bridge_queue_remove
		return
	fi
	local tool chain
	ips_nft_remove
	for tool in $(ips_tools); do
		for chain in "${IPS_ALL_CHAINS[@]}"; do
			while "$tool" -w -C "$chain" -j "$IPS_CHAIN" 2>/dev/null; do
				"$tool" -w -D "$chain" -j "$IPS_CHAIN" || break
			done
		done
		if "$tool" -w -n -L "$IPS_CHAIN" >/dev/null 2>&1; then
			"$tool" -w -F "$IPS_CHAIN"
			"$tool" -w -X "$IPS_CHAIN"
		fi
	done
	return 0
}

# ips_nft_present - the table "inet dpistack" exists.
ips_nft_present() {
	command -v nft >/dev/null 2>&1 && nft list table inet "$IPS_NFT_TABLE" >/dev/null 2>&1
}

# ips_nft_remove - delete our own table, and only that.
ips_nft_remove() {
	if ips_nft_present; then
		nft delete table inet "$IPS_NFT_TABLE" || return 1
	fi
	return 0
}

# --- the IPS page: `dpistack ips status|test` ---
# Both only read. The dashboard calls the same verbs and shows their JSON,
# so the CLI and the page cannot disagree. The pcap replay of `ips test`
# writes into a private temporary directory and never touches the capture.

IPS_BLOCKED_SHOW=20
IPS_TEST_MAX_SIDS=20
IPS_DROP_ACTIONS='drop|reject|rejectsrc|rejectdst|rejectboth'

# ips_count_drop_rules <file...> - "active disabled" drop-type rules.
ips_count_drop_rules() {
	awk -v actions="$IPS_DROP_ACTIONS" '
		BEGIN { on = "^[ \t]*(" actions ")[ \t]"; off = "^[ \t]*#[ \t]*(" actions ")[ \t]" }
		$0 ~ on { e++ }
		$0 ~ off { d++ }
		END { print e + 0, d + 0 }' "$@" 2>/dev/null || echo "0 0"
}

# ips_last_stats - the IPS counters of the newest stats event, or "null".
ips_last_stats() {
	local eve line
	eve=$(path_suricata_eve_json)
	[[ -r "$eve" ]] || {
		echo null
		return 0
	}
	line=$(tail -c 4194304 "$eve" 2>/dev/null | grep -F '"event_type":"stats"' | tail -n 2 | jq -cR 'fromjson? | select(.stats)' 2>/dev/null | tail -n 1)
	[[ -n "$line" ]] || {
		echo null
		return 0
	}
	printf '%s\n' "$line" | jq -c '(.stats.ips // null) as $i
		| if $i == null then null else {time: .timestamp, accepted: $i.accepted, blocked: $i.blocked, rejected: $i.rejected, replaced: $i.replaced} end' 2>/dev/null || echo null
}

# ips_last_blocked - the newest blocked alerts, newest first.
ips_last_blocked() {
	local eve
	eve=$(path_suricata_eve_json)
	[[ -r "$eve" ]] || {
		echo '[]'
		return 0
	}
	local blocked
	blocked=$(tail -c 8388608 "$eve" 2>/dev/null | grep -F '"blocked"' |
		jq -cR 'fromjson? | select(.event_type == "alert" and .alert.action == "blocked")
			| {time: .timestamp, src: .src_ip, dest: .dest_ip, proto: .proto, sid: .alert.signature_id, msg: .alert.signature}' 2>/dev/null |
		tail -n "$IPS_BLOCKED_SHOW" | jq -sc 'reverse' 2>/dev/null) || blocked='[]'
	printf '%s\n' "$blocked"
}

# ips_checks <mode> <method> <pending> <remaining> - the readiness list as a
# JSON array: {id,state,text}, state ok, warn, fail or na.
ips_checks() {
	local mode="$1" method="$2" pending="$3" remaining="$4"
	local -a rows=()
	add() { rows+=("$(jq -nc --arg id "$1" --arg state "$2" --arg text "$3" '{id:$id,state:$state,text:$text}')"); }
	if [[ "$mode" == ips ]]; then
		add mode ok "Suricata is set to IPS (method $method)"
	else
		add mode na "Suricata is in IDS mode: nothing is dropped"
	fi
	if systemctl is-active --quiet suricata 2>/dev/null; then
		add suricata ok "suricata.service is running"
	elif [[ "$mode" == ips ]]; then
		add suricata fail "suricata.service is not running"
	else
		add suricata na "suricata.service is not running"
	fi
	if [[ "$method" == nfq ]]; then
		local backend
		backend=$(ips_backend)
		[[ -f "$(path_bridge)" ]] && backend=nft
		if [[ "$mode" != ips ]]; then
			add firewall na "the queue rules are put in when the mode goes to IPS"
		elif [[ -z "$backend" ]]; then
			add firewall fail "neither iptables nor nft is installed"
		elif ips_fw_present; then
			add firewall ok "the queue rules are in place ($backend)"
		else
			add firewall fail "the queue rules are missing ($backend): run dpistack fw apply"
		fi
		local q
		q=$(path_proc_nfqueue)
		if [[ "$mode" != ips ]]; then
			add queue na "queue $IPS_QUEUE_NUM is bound only in IPS mode"
		elif [[ -r "$q" ]] && awk -v n="$IPS_QUEUE_NUM" '$1 == n { f = 1 } END { exit !f }' "$q"; then
			add queue ok "Suricata listens on queue $IPS_QUEUE_NUM"
		else
			add queue fail "nothing listens on queue $IPS_QUEUE_NUM: traffic passes unchecked (queue-bypass)"
		fi
	else
		add firewall na "af-packet copy mode has no firewall rules"
		add queue na "af-packet copy mode has no queue"
	fi
	if [[ "$pending" == true ]]; then
		add confirm warn "waiting for mode-confirm: ${remaining} s until the rollback to IDS"
	else
		add confirm ok "no switch is waiting for a confirmation"
	fi
	printf '%s\n' "${rows[@]}" | jq -sc .
}

# ips_status [--json] - one document for the page.
ips_status() {
	local json=0
	case "${1:-}" in
	"") ;;
	--json) json=1 ;;
	*) fail 2 "ips status: only --json is accepted" ;;
	esac
	command -v jq >/dev/null 2>&1 || fail 1 "ips status: jq is needed"
	local mode method deadline now remaining=0 pending=false chains
	mode=$(conf_get SURICATA_MODE ids)
	method=$(conf_get IPS_METHOD nfq)
	chains=$(conf_get IPS_NFQ_CHAINS INPUT,OUTPUT,FORWARD)
	deadline=$(mode_pending_deadline)
	if gateway_pending; then deadline=""; fi
	if [[ -n "$deadline" ]]; then
		now=$(mode_now)
		remaining=$((deadline - now))
		((remaining < 0)) && remaining=0
		pending=true
	fi
	local e d le ld
	read -r e d < <(ips_count_drop_rules "$(path_suricata_ruleset)")
	read -r le ld < <(ips_count_drop_rules "$(path_suricata_local_rules)")
	local doc
	doc=$(jq -nc --arg mode "$mode" --arg method "$method" --arg chains "$chains" --arg backend "$(ips_backend)" \
		--argjson pending "$pending" --argjson remaining "$remaining" \
		--argjson e "${e:-0}" --argjson d "${d:-0}" --argjson le "${le:-0}" --argjson ld "${ld:-0}" \
		--argjson stats "$(ips_last_stats)" --argjson blocked "$(ips_last_blocked)" \
		--argjson checks "$(ips_checks "$mode" "$method" "$pending" "$remaining")" \
		'{mode:$mode, method:$method, chains:($chains|split(",")), backend:$backend,
		  pending:$pending, remaining_sec:$remaining,
		  drop_rules:{enabled:$e, disabled:$d, local_enabled:$le, local_disabled:$ld},
		  counters:$stats, blocked:$blocked, checks:$checks,
		  ready:($mode == "ips" and ($checks | all(.state != "fail")))}')
	if ((json)); then
		printf '%s\n' "$doc"
		return 0
	fi
	printf '%s\n' "$doc" | jq -r '
		"mode: \(.mode) (method \(.method)), ready: \(.ready)",
		(.checks[] | "  [\(.state)] \(.id): \(.text)"),
		"drop rules: \(.drop_rules.enabled) active, \(.drop_rules.disabled) disabled; local: \(.drop_rules.local_enabled) active, \(.drop_rules.local_disabled) disabled",
		(if .counters then "counters: accepted \(.counters.accepted), blocked \(.counters.blocked), rejected \(.counters.rejected), replaced \(.counters.replaced)" else "counters: no IPS counters in eve.json yet" end),
		"latest blocked: \(.blocked | length)",
		(.blocked[] | "  \(.time) \(.src) -> \(.dest) \(.proto) sid \(.sid) \(.msg)")'
}

# ips_test_rules <out> <sids|""> - writes the rules to replay into <out> and
# prints "sid state" lines for the asked sids that cannot run (disabled,
# not_found, needs_ndpi). Without sids, every active drop-type rule goes in.
ips_test_rules() {
	local out="$1" sids="$2" f plugin=0
	[[ -e "$(path_suricata_ndpi_plugin)" ]] && plugin=1
	: >"$out"
	local -a files=()
	for f in "$(path_suricata_local_rules)" "$(path_suricata_ruleset)"; do
		[[ -f "$f" ]] && files+=("$f")
	done
	((${#files[@]})) || return 0
	awk -v actions="$IPS_DROP_ACTIONS" -v sids="$sids" -v out="$out" -v plugin="$plugin" '
		BEGIN {
			n = split(sids, a, ","); for (i = 1; i <= n; i++) if (a[i] != "") want[a[i]] = 1
			on = "^[ \t]*(" actions ")[ \t]"; any = "^[ \t]*(alert|pass|" actions ")[ \t]"
			off = "^[ \t]*#[ \t]*(alert|pass|" actions ")[ \t]"
		}
		function sidof(line,   s) {
			if (!match(line, /sid: *[0-9]+/)) return ""
			s = substr(line, RSTART, RLENGTH); sub(/sid: */, "", s); return s
		}
		{
			s = sidof($0); if (s == "") next
			if (sids == "") {
				if ($0 ~ on && !(s in seen)) {
					seen[s] = 1
					if ($0 ~ /ndpi-/ && !plugin) next
					print $0 >> out
				}
				next
			}
			if (!(s in want) || (s in seen)) next
			if ($0 ~ any) {
				seen[s] = 1
				if ($0 ~ /ndpi-/ && !plugin) { print s, "needs_ndpi"; next }
				print $0 >> out
			} else if ($0 ~ off) { seen[s] = 1; print s, "disabled" }
		}
		END { if (sids != "") for (k in want) if (!(k in seen)) print k, "not_found" }' "${files[@]}"
}

# ips_test [--sid N[,N...]] [--pcap NAME] [--json] - replays one of the
# shipped pcaps offline with the chosen rules (all active drop rules when no
# sid is given) and reports which would drop. --simulate-ips makes Suricata
# report a drop as "blocked" although it runs offline.
ips_test() {
	local sids="" pcap_name=bittorrent json=0 draft=0
	while (($#)); do
		case "$1" in
		--rule-stdin)
			draft=1
			shift
			;;
		--sid)
			[[ $# -ge 2 ]] || fail 2 "ips test: --sid needs a list"
			sids="$2"
			shift 2
			;;
		--pcap)
			[[ $# -ge 2 ]] || fail 2 "ips test: --pcap needs a name"
			pcap_name="$2"
			shift 2
			;;
		--json)
			json=1
			shift
			;;
		*) fail 2 "ips test: unknown argument: $1" ;;
		esac
	done
	command -v jq >/dev/null 2>&1 || fail 1 "ips test: jq is needed"
	if [[ -n "$sids" ]]; then
		[[ "$sids" =~ ^[0-9]+(,[0-9]+)*$ ]] || fail 5 "ips test: --sid takes numbers separated by commas"
		(($(tr ',' '\n' <<<"$sids" | wc -l) <= IPS_TEST_MAX_SIDS)) || fail 5 "ips test: at most $IPS_TEST_MAX_SIDS sids"
	fi
	[[ "$pcap_name" =~ ^[a-z0-9_-]{1,40}$ ]] || fail 5 "ips test: the pcap name is a short word, not a path"
	local pcap="$VERIFY_DATA_DIR/$pcap_name.pcap"
	[[ -r "$pcap" ]] || fail 5 "ips test: no such pcap: $pcap_name"

	local reason=""
	if [[ "$(conf_get SURICATA_RUNTIME native)" == docker ]]; then
		reason="Suricata runs in a container: the offline replay needs a Suricata on the host"
	elif ! command -v suricata >/dev/null 2>&1; then
		reason="suricata is not installed"
	fi
	if [[ -n "$reason" ]]; then
		ips_test_emit "$json" "$(jq -nc --arg r "$reason" --arg p "$pcap_name" '{ran:false, pcap:$p, reason:$r}')"
		return 0
	fi

	local tmp skipped loaded plugins="" rc=0 out
	tmp=$(mktemp -d)
	if ((draft)); then
		local check
		head -c 16385 >"$tmp/ips-test.rules"
		if [[ -n "$sids" ]] || (($(stat -c %s "$tmp/ips-test.rules") > 16384)) || ! awk 'NR > 1 || /\r/ {exit 1}' "$tmp/ips-test.rules"; then
			rm -rf "$tmp"
			fail 5 "ips test: expected one rule without --sid"
		fi
		check=$(rules_local_check <"$tmp/ips-test.rules")
		if ! jq -e '.ok and .rules == 1 and .suricata.run and .suricata.ok' <<<"$check" >/dev/null; then
			rm -rf "$tmp"
			fail 5 "ips test: check the draft rule before replay"
		fi
		skipped=""
	else
		skipped=$(ips_test_rules "$tmp/ips-test.rules" "$sids")
	fi
	loaded=$(grep -c . "$tmp/ips-test.rules" || true)
	if [[ -e "$(path_suricata_ndpi_plugin)" ]] && grep -q 'ndpi-' "$tmp/ips-test.rules"; then
		plugins=$'plugins:\n'"  - $(path_suricata_ndpi_plugin)"
	fi
	render_template "$VERIFY_TEMPLATE_DIR/suricata-test.yaml.tpl" \
		"RULE_DIR=$tmp" "RULE_FILES=  - $tmp/ips-test.rules" "PLUGINS=$plugins" >"$tmp/suricata-test.yaml" || {
		rm -rf "$tmp"
		fail 1 "ips test: could not prepare the offline configuration"
	}
	out=$(suricata -r "$pcap" -c "$tmp/suricata-test.yaml" -l "$tmp" -k none --simulate-ips 2>&1) || rc=$?
	local matched='[]'
	if [[ -f "$tmp/eve.json" ]]; then
		matched=$(jq -c 'select(.event_type == "alert") | {sid: .alert.signature_id, msg: .alert.signature, would_drop: (.alert.action == "blocked")}' "$tmp/eve.json" 2>/dev/null |
			jq -sc 'unique_by(.sid)') || matched='[]'
	fi
	rm -rf "$tmp"
	local asked='[]'
	if [[ -n "$sids" ]]; then
		asked=$(jq -nc --arg sids "$sids" --arg skipped "$skipped" --argjson m "$matched" '
			($skipped | split("\n") | map(select(. != "") | split(" ") | {key: .[0], value: .[1]}) | from_entries) as $s
			| [$sids | split(",")[] | . as $id
				| {sid: ($id | tonumber),
				   state: ($s[$id] // (($m | map(select((.sid | tostring) == $id)) | first) as $hit
					| if $hit == null then "no_match" elif $hit.would_drop then "would_drop" else "alert_only" end))}]')
	fi
	local doc
	doc=$(jq -nc --arg p "$pcap_name" --argjson loaded "$loaded" --argjson rc "$rc" --argjson m "$matched" --argjson asked "$asked" \
		--arg tail "$( ((rc != 0)) && printf '%s' "$out" | tail -n 1)" \
		'{ran:($rc == 0), pcap:$p, simulate_ips:true, loaded:$loaded, matched:$m,
		  would_drop:($m | map(select(.would_drop)) | length), requested:$asked}
		 + (if $rc != 0 then {reason:("suricata -r exited with code \($rc): " + $tail)} else {} end)')
	ips_test_emit "$json" "$doc"
	return 0
}

ips_test_emit() {
	if (($1)); then
		printf '%s\n' "$2"
		return 0
	fi
	printf '%s\n' "$2" | jq -r '
		if .ran then
			"replayed \(.pcap).pcap with \(.loaded) rules (simulated IPS): \(.would_drop) would drop, \(.matched | length) matched",
			(.matched[] | "  sid \(.sid) \(if .would_drop then "would drop" else "alert only" end): \(.msg)"),
			(.requested[]? | "  asked sid \(.sid): \(.state)")
		else "not run: \(.reason)" end'
}

# cmd_ips status|test - the verb behind the IPS page.
cmd_ips() {
	local sub="${1:-}"
	[[ $# -ge 1 ]] && shift
	case "$sub" in
	status) ips_status "$@" ;;
	test) ips_test "$@" ;;
	block) cmd_ips_list block "$@" ;;
	allow) cmd_ips_list allow "$@" ;;
	*) fail 2 "ips: status [--json] | test [--sid N,...] [--pcap NAME] [--json] | block|allow list|add|remove|prune" ;;
	esac
}

# Gateway capture uses the LAN in IFACES and a single, distinct uplink.
# Store the validated pair for early boot, before routes exist.
gateway_uplink() {
	local routes
	routes=$(ip -4 route show default && ip -6 route show default) || return 1
	awk '/^default / {for (i=1;i<NF;i++) if ($i=="dev") print $(i+1)}' <<<"$routes" | sort -u
}

gateway_pair_valid() {
	[[ "$1" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,14}$ && "$2" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,14}$ &&
		"$1" != lo && "$2" != lo && "$1" != "$2" ]]
}

gateway_check() {
	local lan="${CONF[IFACES]:-}" wan backend peer management
	if [[ "${CONF[SURICATA_ENABLE]:-yes}" != yes || "${CONF[SURICATA_RUNTIME]:-native}" != native || "${CONF[SURICATA_MODE]:-ids}" != ids ]]; then
		echo "CAPTURE_TOPOLOGY=gateway needs native Suricata in IDS mode"
		return 1
	fi
	wan=$(gateway_uplink) || return 1
	if ! gateway_pair_valid "$lan" "$wan" || ! net_iface_exists "$lan" || ! net_iface_exists "$wan"; then
		echo "CAPTURE_TOPOLOGY=gateway needs one existing LAN interface in IFACES, separate from the single default-route interface"
		return 1
	fi
	peer="${SSH_CONNECTION:-}"
	peer="${peer%% *}"
	if [[ -n "$peer" ]]; then
		if [[ ! "$peer" =~ ^[0-9a-fA-F:.]+$ ]] || ! management=$(ip route get "$peer" | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}') ||
			[[ -z "$management" || "$lan" == "$management" ]]; then
			echo "CAPTURE_TOPOLOGY=gateway needs a LAN interface separate from SSH management"
			return 1
		fi
	fi
	backend=$(ips_backend)
	if [[ -z "$backend" ]] || { [[ "$backend" == iptables ]] && ! command -v ip6tables >/dev/null; }; then
		echo "CAPTURE_TOPOLOGY=gateway needs iptables and ip6tables or nft"
		return 1
	fi
	if [[ -f "$(path_gateway)" ]]; then
		if [[ "$(cut -d' ' -f1-3 "$(path_gateway)")" != "$lan $wan $backend" ]]; then
			echo "Switch to local capture before changing gateway interfaces or firewall backend"
			return 1
		fi
	elif [[ -e "$(path_mode_pending)" ]]; then
		echo "Confirm or roll back the pending mode first"
		return 1
	fi
}

gateway_pending() {
	grep -qx 'gateway=yes' "$(path_mode_pending)" 2>/dev/null
}

# Do not open unrelated forwarding paths when routing was previously off.
# Keep existing firewall policy ahead of our jump and never add NAT.
gateway_rules() {
	local lan="$1" wan="$2" backend="$3" v4="$4" v6="$5" tool old
	gateway_pair_valid "$lan" "$wan" || return 1
	if [[ "$backend" == nft ]]; then
		{
			echo 'add table inet dpistack_gateway'
			echo 'delete table inet dpistack_gateway'
			echo 'table inet dpistack_gateway {'
			echo ' chain forward {'
			echo '  type filter hook forward priority 0; policy accept;'
			printf '  iifname "%s" oifname "%s" accept\n' "$lan" "$wan"
			printf '  iifname "%s" oifname "%s" ct state established,related accept\n' "$wan" "$lan"
			[[ "$v4" == 0 ]] && echo '  meta nfproto ipv4 drop'
			[[ "$v6" == 0 ]] && echo '  meta nfproto ipv6 drop'
			echo ' }'
			echo '}'
		} | nft -f -
		return
	fi
	for tool in iptables ip6tables; do
		old="$v4"
		[[ "$tool" == ip6tables ]] && old="$v6"
		"$tool" -w -N DPISTACK_GW || return 1
		"$tool" -w -A DPISTACK_GW -i "$lan" -o "$wan" -j ACCEPT || return 1
		"$tool" -w -A DPISTACK_GW -i "$wan" -o "$lan" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT || return 1
		if [[ "$old" == 0 ]]; then
			"$tool" -w -A DPISTACK_GW -j DROP || return 1
		fi
		"$tool" -w -A FORWARD -j DPISTACK_GW || return 1
	done
}

gateway_forward() {
	sysctl -q -w "net.ipv4.ip_forward=$1" &&
		sysctl -q -w "net.ipv6.conf.all.forwarding=$2"
}

gateway_remove() {
	local lan wan backend v4 v6 tool
	[[ -f "$(path_gateway)" ]] || return 0
	read -r lan wan backend v4 v6 <"$(path_gateway)" || return 1
	gateway_forward "$v4" "$v6" || return 1
	if [[ "$backend" == nft ]]; then
		if nft list table inet dpistack_gateway >/dev/null 2>&1; then
			nft delete table inet dpistack_gateway || return 1
		fi
	else
		for tool in iptables ip6tables; do
			command -v "$tool" >/dev/null || return 1
			if "$tool" -w -C FORWARD -j DPISTACK_GW 2>/dev/null; then
				"$tool" -w -D FORWARD -j DPISTACK_GW || return 1
			fi
			if "$tool" -w -n -L DPISTACK_GW >/dev/null 2>&1; then
				"$tool" -w -F DPISTACK_GW && "$tool" -w -X DPISTACK_GW || return 1
			fi
		done
	fi
	rm -f "$(path_gateway)"
}

gateway_reset() {
	gateway_remove || return 1
	# Only the topology changes. Suricata is already listening on IFACES.
	sed 's/^CAPTURE_TOPOLOGY=gateway$/CAPTURE_TOPOLOGY=local/' "$(path_conf)" | atomic_write "$(path_conf)" || return 1
	state_write_value applied.CAPTURE_TOPOLOGY local
	rm -f "$(path_mode_pending)"
}

gateway_start() {
	local lan="$1" wan="$2" backend="$3" v4 v6 tool
	v4=$(sysctl -n net.ipv4.ip_forward) || return 1
	v6=$(sysctl -n net.ipv6.conf.all.forwarding) || return 1
	[[ "$v4" =~ ^[01]$ && "$v6" =~ ^[01]$ ]] || return 1
	if [[ "$backend" == nft ]]; then
		if nft list table inet dpistack_gateway >/dev/null 2>&1; then return 1; fi
	else
		for tool in iptables ip6tables; do
			if "$tool" -w -n -L DPISTACK_GW >/dev/null 2>&1; then return 1; fi
		done
	fi
	printf '%s %s %s %s %s\n' "$lan" "$wan" "$backend" "$v4" "$v6" | atomic_write "$(path_gateway)" 0600 || return 1
	gateway_rules "$lan" "$wan" "$backend" "$v4" "$v6" && gateway_forward 1 1
}

gateway_apply() {
	local lan="${CONF[IFACES]:-}" wan backend deadline
	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" != gateway ]]; then
		gateway_remove || return 1
		if gateway_pending; then
			rm -f "$(path_mode_pending)"
			mode_cancel_timer
		fi
		return 0
	fi
	[[ ! -e "$(path_gateway)" ]] || return 0
	# The timer calls the installed command, which may predate this checkout.
	if [[ ! -x "$(path_ctl_bin)" || ! -f "$(path_fw_unit)" ]] ||
		! cmp -s "$SCRIPT_DIR/lib/ips.sh" "$(path_installer_copy_dir)/lib/ips.sh" ||
		! cmp -s "$SCRIPT_DIR/lib/ctl.sh" "$(path_installer_copy_dir)/lib/ctl.sh"; then
		echo "Install the current dpistack command and boot unit before enabling gateway forwarding" >&2
		return 1
	fi
	gateway_check || return 1
	wan=$(gateway_uplink) || return 1
	backend=$(ips_backend)
	deadline=$(($(mode_now) + MODE_TIMEOUT_DEFAULT))
	printf 'deadline=%s\ngateway=yes\n' "$deadline" | atomic_write "$(path_mode_pending)" 0600 || return 1
	if ! systemd-run --unit="$MODE_ROLLBACK_UNIT" --on-active="${MODE_TIMEOUT_DEFAULT}s" --timer-property=AccuracySec=1s \
		"$(path_ctl_bin)" mode-rollback >/dev/null 2>&1; then
		gateway_reset
		return 1
	fi
	if ! gateway_start "$lan" "$wan" "$backend" || (($(mode_now) >= deadline)); then
		gateway_reset && mode_cancel_timer
		return 1
	fi
	echo "Gateway forwarding enabled. Check connectivity and run dpistack mode-confirm within $MODE_TIMEOUT_DEFAULT seconds or forwarding will revert."
}

# Serialize timer expiry, confirmation and setup. Never cancel the timer
# from its own service, and never let a late confirmation undo a rollback.
gateway_locked() (
	local fd
	mkdir -p "$(path_state_dir)" || return 1
	exec {fd}>"$(path_gateway).lock" || return 1
	flock -x "$fd" || return 1
	"$@"
)

gateway_confirm() {
	local deadline
	deadline=$(mode_pending_deadline)
	gateway_pending && [[ -f "$(path_gateway)" && "$deadline" =~ ^[0-9]+$ ]] && (($(mode_now) < deadline)) || return 1
	rm -f "$(path_mode_pending)" || return 1
	mode_cancel_timer
	echo "Gateway forwarding confirmed"
}

gateway_rollback() {
	gateway_pending || return 0
	gateway_reset || return 1
	echo "Gateway forwarding reverted to local capture"
}

gateway_restore() {
	local lan wan backend v4 v6
	[[ -e "$(path_gateway)" ]] || return 0
	read -r lan wan backend v4 v6 <"$(path_gateway)" || return 1
	if [[ "$(conf_get CAPTURE_TOPOLOGY local)" != gateway || "$(conf_get IFACES '')" != "$lan" ]]; then
		gateway_remove
		return
	fi
	if [[ "$backend" == iptables ]] && iptables -w -C FORWARD -j DPISTACK_GW 2>/dev/null && ip6tables -w -C FORWARD -j DPISTACK_GW 2>/dev/null; then
		gateway_forward 1 1
		return
	fi
	if ! gateway_rules "$lan" "$wan" "$backend" "$v4" "$v6" || ! gateway_forward 1 1; then
		gateway_reset
		return 1
	fi
}

# A transparent bridge has no management address. IFACES stays the two
# physical ports so the saved configuration can recreate it after a reboot.
CAPTURE_BRIDGE=dpistack-br0

bridge_owned() {
	jq -e --arg br "$CAPTURE_BRIDGE" --arg pair "$2" '
		any(.[]; .ifname == $br and .linkinfo.info_kind == "bridge"
			and .ifalias == ("dpistack:" + $pair))' <<<"$1" >/dev/null
}

bridge_check_ports() {
	local pair="$1" links="$2" left right port routes peer management existing=0
	IFS=, read -r left right <<<"$pair"
	if ! gateway_pair_valid "$left" "$right" || [[ "$pair" != "$left,$right" || "$left" == "$CAPTURE_BRIDGE" || "$right" == "$CAPTURE_BRIDGE" ]]; then
		echo "Bridge capture needs two distinct Ethernet ports in IFACES"
		return 1
	fi
	if [[ -f "$(path_bridge)" && "$(cut -d' ' -f1 "$(path_bridge)")" != "$pair" ]]; then
		echo "Return to local capture before changing bridge ports"
		return 1
	fi
	if jq -e --arg br "$CAPTURE_BRIDGE" 'any(.[]; .ifname == $br)' <<<"$links" >/dev/null; then
		if [[ ! -f "$(path_bridge)" ]] || ! bridge_owned "$links" "$pair"; then
			echo "$CAPTURE_BRIDGE is already in use"
			return 1
		fi
		existing=1
	fi
	routes=$(gateway_uplink) || return 1
	peer="${SSH_CONNECTION:-}"
	peer="${peer%% *}"
	management=""
	if [[ -n "$peer" ]]; then
		[[ "$peer" =~ ^[0-9a-fA-F:.]+$ ]] || return 1
		management=$(ip route get "$peer" | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}') || return 1
		[[ -n "$management" ]] || return 1
	fi
	for port in "$left" "$right"; do
		if [[ "$port" == "$management" || "$management" == "$CAPTURE_BRIDGE" ]] || grep -Fxq -e "$port" -e "$CAPTURE_BRIDGE" <<<"$routes"; then
			echo "$port carries management or default-route traffic and cannot join the bridge"
			return 1
		fi
		if ! jq -e --arg p "$port" --arg br "$CAPTURE_BRIDGE" --argjson active "$existing" '
			any(.[]; .ifname == $p and .link_type == "ether" and .linkinfo.info_kind != "bridge"
				and (if $active == 1 then .master == $br else .master == null end)
				and all(.addr_info[]?; .family == "inet6" and .scope == "link"))' <<<"$links" >/dev/null; then
			echo "$port must be an existing dedicated Ethernet port without an address or another master"
			return 1
		fi
	done
}

bridge_check() {
	local links
	if [[ "${CONF[SURICATA_ENABLE]:-yes}" != yes || "${CONF[SURICATA_RUNTIME]:-native}" != native || -f "$(path_gateway)" ]]; then
		echo "Bridge capture requires native Suricata and gateway forwarding switched off"
		return 1
	fi
	if [[ "${CONF[SURICATA_MODE]:-ids}" == ips ]]; then
		if [[ "${CONF[IPS_METHOD]:-nfq}" != nfq ]] || ! command -v nft >/dev/null; then
			echo "Bridge IPS requires IPS_METHOD=nfq and nft"
			return 1
		fi
		if [[ ! -f "$(path_bridge)" || ("${DPISTACK_BRIDGE_SWITCH:-0}" != 1 && "$(state_read_value applied.SURICATA_MODE)" != ips) ]]; then
			echo "Set up the bridge in IDS first, then use mode ips with confirmation"
			return 1
		fi
	elif [[ "$(state_read_value applied.SURICATA_MODE)" == ips && "${DPISTACK_BRIDGE_SWITCH:-0}" != 1 ]]; then
		echo "Use mode ids before changing the capture topology"
		return 1
	fi
	links=$(ip -j -d addr show) || return 1
	bridge_check_ports "${CONF[IFACES]:-}" "$links"
}

bridge_remove() {
	local pair down links port
	[[ -f "$(path_bridge)" ]] || return 0
	read -r pair down <"$(path_bridge)" || return 1
	links=$(ip -j -d addr show) || return 1
	if bridge_owned "$links" "$pair"; then
		# Do not detach a third port that another administrator added.
		jq -e --arg br "$CAPTURE_BRIDGE" --arg pair "$pair" '
			all(.[] | select(.master == $br); .ifname as $p | ($pair | split(",") | index($p)) != null)' <<<"$links" >/dev/null || return 1
		local -a restore_ports
		IFS=, read -ra restore_ports <<<"$down"
		for port in "${restore_ports[@]}"; do
			if jq -e --arg p "$port" --arg br "$CAPTURE_BRIDGE" 'any(.[]; .ifname == $p and .master == $br)' <<<"$links" >/dev/null; then
				ip link set dev "$port" down || return 1
			fi
		done
		ip link delete dev "$CAPTURE_BRIDGE" type bridge || return 1
	fi
	rm -f "$(path_bridge)"
}

bridge_create() {
	local pair="$1" links down port
	local -a ports
	links=$(ip -j -d addr show) || return 1
	bridge_check_ports "$pair" "$links" || return 1
	bridge_owned "$links" "$pair" && return 0
	IFS=, read -ra ports <<<"$pair"
	down=$(jq -r --arg pair "$pair" '[.[] | .ifname as $p | select(($pair | split(",") | index($p)) != null and (.flags | index("UP")) == null) | $p] | join(",")' <<<"$links") || return 1
	ip link add name "$CAPTURE_BRIDGE" type bridge || return 1
	if ! ip link set dev "$CAPTURE_BRIDGE" alias "dpistack:$pair" ||
		! printf '%s %s\n' "$pair" "$down" | atomic_write "$(path_bridge)" 0600; then
		ip link delete dev "$CAPTURE_BRIDGE" type bridge
		return 1
	fi
	for port in "${ports[@]}"; do
		if ! ip link set dev "$port" master "$CAPTURE_BRIDGE" || ! ip link set dev "$port" up; then
			bridge_remove
			return 1
		fi
	done
	if ! ip link set dev "$CAPTURE_BRIDGE" up; then
		bridge_remove
		return 1
	fi
}

# The bridge family sees forwarded frames independently of br_netfilter.
# Only IP frames on our bridge go to Suricata. ARP remains on the bridge.
bridge_queue_present() {
	nft list chain bridge dpistack dpistack_forward 2>/dev/null |
		grep -F 'comment "dpistack bridge capture"' >/dev/null
}

bridge_queue_apply() {
	bridge_queue_present && return 0
	nft -f - <<RULES
create table bridge dpistack
add chain bridge dpistack dpistack_forward { type filter hook forward priority -10; policy accept; }
add rule bridge dpistack dpistack_forward meta ibrname "$CAPTURE_BRIDGE" ether type { ip, ip6 } queue num $IPS_QUEUE_NUM bypass comment "dpistack bridge capture"
RULES
}

bridge_queue_remove() {
	if bridge_queue_present; then
		nft delete table bridge dpistack || return 1
	fi
	return 0
}

# Task 88: the receiver and the printed sender use the same encapsulation,
# with the two addresses reversed. Never evaluate text from dpistack.conf.
CAPTURE_TUNNEL=dpistack-tun0

tunnel_validate() {
	local kind="$1" here="$2" peer="$3" key="$4" min=0 max
	case "$kind" in
	gre | gretap) max=4294967295 ;;
	erspan)
		min=1
		max=1023
		;;
	vxlan) max=16777215 ;;
	*)
		echo "Unknown CAPTURE_TUNNEL_TYPE"
		return 1
		;;
	esac
	if [[ -z "$here" || -z "$peer" || "$here" == "$peer" ]]; then
		echo "Tunnel capture needs distinct CAPTURE_TUNNEL_LOCAL and CAPTURE_TUNNEL_REMOTE addresses"
		return 1
	fi
	schema_address_problem CAPTURE_TUNNEL_LOCAL "$here" || return 1
	schema_address_problem CAPTURE_TUNNEL_REMOTE "$peer" || return 1
	if [[ ! "$key" =~ ^(0|[1-9][0-9]{0,9})$ ]] || ((key < min || key > max)); then
		echo "CAPTURE_TUNNEL_KEY for $kind must be a decimal number from $min to $max"
		return 1
	fi
}

tunnel_args() {
	local kind="$1" here="$2" peer="$3" key="$4"
	TUNNEL_ARGS=(type "$kind" local "$here" remote "$peer")
	case "$kind" in
	gre | gretap) TUNNEL_ARGS+=(key "$key") ;;
	erspan) TUNNEL_ARGS+=(key "$key" seq erspan_ver 1 erspan "$key") ;;
	vxlan) TUNNEL_ARGS+=(id "$key" dstport 4789 nolearning) ;;
	esac
}

tunnel_marker() {
	echo "dpistack:rx:$1:$2:$3:$4"
}

tunnel_owned() {
	[[ -s "$(path_tunnel)" ]] || return 1
	ip -j -d link show dev "$CAPTURE_TUNNEL" 2>/dev/null |
		jq -e --arg marker "$(<"$(path_tunnel)")" '.[0].ifalias == $marker' >/dev/null
}

tunnel_check() {
	local kind="${CONF[CAPTURE_TUNNEL_TYPE]:-gretap}" here="${CONF[CAPTURE_TUNNEL_LOCAL]:-}" peer="${CONF[CAPTURE_TUNNEL_REMOTE]:-}" key="${CONF[CAPTURE_TUNNEL_KEY]:-}"
	if [[ "${CONF[SURICATA_ENABLE]:-yes}" != yes || "${CONF[SURICATA_RUNTIME]:-native}" != native || "${CONF[SURICATA_MODE]:-ids}" != ids ||
		-f "$(path_gateway)" || "$(state_read_value applied.SURICATA_MODE)" == ips ]]; then
		echo "Tunnel capture needs native Suricata in IDS mode with gateway forwarding off"
		return 1
	fi
	tunnel_validate "$kind" "$here" "$peer" "$key" || return 1
	if ! ip -4 -o addr show scope global | awk -v addr="$here" -v peer="$peer" '
		{split($4, a, "/"); if (a[1]==addr) found=1; if (a[1]==peer) local_peer=1}
		END {exit !(found && !local_peer)}'; then
		echo "CAPTURE_TUNNEL_LOCAL must belong to this sensor and CAPTURE_TUNNEL_REMOTE to another host"
		return 1
	fi
	if [[ -f "$(path_tunnel)" && "$(<"$(path_tunnel)")" != "$(tunnel_marker "$kind" "$here" "$peer" "$key")" ]]; then
		echo "Return to local capture before changing tunnel endpoints, type or identifier"
		return 1
	fi
	if net_iface_exists "$CAPTURE_TUNNEL" && ! tunnel_owned; then
		echo "$CAPTURE_TUNNEL is already in use"
		return 1
	fi
	return 0
}

tunnel_create() {
	local marker
	tunnel_validate "$@" || return 1
	marker=$(tunnel_marker "$@")
	if [[ -f "$(path_tunnel)" && "$(<"$(path_tunnel)")" != "$marker" ]]; then return 1; fi
	if net_iface_exists "$CAPTURE_TUNNEL"; then
		tunnel_owned && ip link set dev "$CAPTURE_TUNNEL" up
		return
	fi
	tunnel_args "$@"
	ip link add name "$CAPTURE_TUNNEL" "${TUNNEL_ARGS[@]}" || return 1
	if ! ip link set dev "$CAPTURE_TUNNEL" alias "$marker" ||
		! ip link set dev "$CAPTURE_TUNNEL" up ||
		! printf '%s\n' "$marker" | atomic_write "$(path_tunnel)" 0600; then
		ip link delete dev "$CAPTURE_TUNNEL"
		return 1
	fi
}

tunnel_remove() {
	[[ -f "$(path_tunnel)" ]] || return 0
	if net_iface_exists "$CAPTURE_TUNNEL"; then
		tunnel_owned || return 1
		ip link delete dev "$CAPTURE_TUNNEL" || return 1
	fi
	rm -f "$(path_tunnel)"
}
