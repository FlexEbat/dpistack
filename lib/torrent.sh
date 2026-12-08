#!/usr/bin/env bash
# Torrent lists and torrent detection rules (task 89).
#
# One generated file, dpistack-torrent.rules, listed in suricata.yaml while
# TORRENT_LISTS=on. It holds
#   - rules that find BitTorrent by what it does (the peer handshake, the UDP
#     tracker request, an HTTP announce, the nDPI verdict and, where Suricata
#     has its parser, the DHT requests), which need no list at all, and
#   - rules made from lists that are downloaded and renewed by a timer: the
#     DHT bootstrap hosts, the names of public trackers and their addresses.
# The lists live in /var/lib/dpistack/torrent/. A source that cannot be
# fetched keeps its last good copy there, so a day when GitHub is down does
# not empty the rules. The rule file is replaced only after `suricata -T`
# accepts it; any failure puts the old file back (the order of section 7).
# Sourced by install.sh; it defines functions only.

TL_SID_FIRST=9200000 # the range is 9200000 to 9299999
TL_MAX_HOSTS=400
TL_MAX_IPS=400
TL_FETCH_MAX_BYTES=1048576

# The DHT bootstrap hosts of the common clients. They are in the code because
# they are the few names every DHT client resolves when it starts; the lists
# below carry the rest.
TL_DHT_HOSTS=(
	router.bittorrent.com
	router.utorrent.com
	dht.transmissionbt.com
	dht.libtorrent.org
	dht.aelitis.com
	router.bitcomet.com
	dht.anacrolix.link
)

# The lists downloaded when TORRENT_LISTS_URLS is empty. Both are plain text,
# one tracker URL per line, and are renewed upstream every day.
TL_DEFAULT_URLS=(
	https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_all.txt
	https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_all_ip.txt
)

# _tl_conf <key> <default> - the layered config of an install run, else the
# saved file (the verbs and the timer).
_tl_conf() {
	if declare -p CONF >/dev/null 2>&1 && [[ -n "${CONF[$1]+x}" ]]; then
		echo "${CONF[$1]}"
	else
		conf_get "$1" "$2"
	fi
}

torrent_enabled() {
	[[ "$(_tl_conf TORRENT_LISTS on)" == "on" ]]
}

# torrent_urls - the addresses to download, one per line: the ones of
# TORRENT_LISTS_URLS, or the built-in ones when that is empty.
torrent_urls() {
	local u extra
	extra=$(_tl_conf TORRENT_LISTS_URLS "")
	if [[ -z "$extra" ]]; then
		printf '%s\n' "${TL_DEFAULT_URLS[@]}"
		return 0
	fi
	for u in $extra; do
		printf '%s\n' "$u"
	done
}

# torrent_cache_name <url> - a stable file name for the copy of one source.
torrent_cache_name() {
	printf '%s' "$1" | sha256sum | cut -c1-16
}

# ------------------------------------------------------------------ parse

# _tl_ipv4_public <a.b.c.d> - 0 for an address that can name a tracker on the
# internet: not private, loopback, link-local, multicast or reserved.
_tl_ipv4_public() {
	local a b c d
	IFS=. read -r a b c d <<<"$1"
	local o
	for o in "$a" "$b" "$c" "$d"; do
		[[ "$o" =~ ^[0-9]{1,3}$ ]] && ((10#$o <= 255)) || return 1
	done
	a=$((10#$a))
	b=$((10#$b))
	((a == 0 || a == 10 || a == 127 || a >= 224)) && return 1
	((a == 169 && b == 254)) && return 1
	((a == 172 && b >= 16 && b <= 31)) && return 1
	((a == 192 && b == 168)) && return 1
	((a == 100 && b >= 64 && b <= 127)) && return 1
	return 0
}

_tl_ipv6_public() {
	local v="${1,,}"
	[[ "$v" =~ ^[0-9a-f:]+$ && "$v" == *:*:* ]] || return 1
	case "$v" in
	::1 | :: | fe8* | fe9* | fea* | feb* | fc* | fd* | ff*) return 1 ;;
	esac
	return 0
}

_tl_hostname_ok() {
	local h="$1"
	((${#h} <= 253)) || return 1
	[[ "$h" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$ ]] || return 1
	# a name whose last label is all digits is a malformed address, not a host
	[[ "${h##*.}" =~ ^[0-9]+$ ]] && return 1
	return 0
}

# torrent_parse <list file>... - reads tracker or node lines on the files and
# prints "host NAME" and "ip ADDRESS PORT" lines (unsorted, duplicates kept).
# A line is a tracker URL (udp://host:port/announce), a bare host:port or a
# bare host; anything else, a comment or an unsafe name is skipped.
torrent_parse() {
	local line rest host port
	while IFS= read -r line || [[ -n "$line" ]]; do
		line="${line%%#*}"
		line="${line//[$'\r\t ']/}"
		[[ -n "$line" ]] || continue
		rest="${line#*://}"
		rest="${rest%%/*}"
		rest="${rest%%\?*}"
		port=""
		if [[ "$rest" == \[*\]* ]]; then
			host="${rest#\[}"
			host="${host%%\]*}"
			[[ "$rest" == *\]:* ]] && port="${rest##*\]:}"
		elif [[ "$rest" == *:* && "${rest//[^:]/}" == ":" ]]; then
			host="${rest%%:*}"
			port="${rest##*:}"
		else
			host="$rest"
		fi
		host="${host,,}"
		[[ -z "$port" || "$port" =~ ^[0-9]{1,5}$ ]] || continue
		[[ -z "$port" ]] || { ((10#$port >= 1 && 10#$port <= 65535)) || continue; }
		if [[ "$host" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
			_tl_ipv4_public "$host" && echo "ip $host ${port:+$((10#$port))}"
		elif [[ "$host" == *:* ]]; then
			_tl_ipv6_public "$host" && echo "ip $host ${port:+$((10#$port))}"
		elif _tl_hostname_ok "$host"; then
			echo "host $host"
		fi
	done
	return 0
}

# ----------------------------------------------------------------- render

# torrent_dht_keywords - 0 when the installed Suricata has the DHT parser
# (7.0 and later). Not asked of a Suricata in a container: its binary is
# not on the host, so the DHT rules are left out there and the other rules
# still find BitTorrent.
torrent_dht_keywords() {
	[[ "$(component_unit suricata 2>/dev/null)" == docker:* ]] && return 1
	command -v suricata >/dev/null 2>&1 || return 1
	suricata --list-keywords 2>/dev/null | grep -q 'bittorrent_dht\.request_type'
}

# torrent_render_rules <hosts file> <ips file> <dht keywords: 0|1> [nDPI plugin: 0|1]
# The files hold the output of `torrent_parse` plus the DHT hosts, sorted and
# without duplicates: "dht NAME", "host NAME" and "ip ADDRESS PORTS".
# Everything that goes into a rule is checked by torrent_parse; nothing
# else reaches this function.
torrent_render_rules() {
	local hosts="$1" ips="$2" dht="$3" ndpi="${4:-0}"
	local sid=$((TL_SID_FIRST + 1)) kind name addr ports n_hosts=0 n_ips=0
	local thr='threshold:type limit, track by_src, count 1, seconds 3600;'
	local cls='classtype:policy-violation;'

	cat <<'HEAD'
# dpistack: torrent detection. Do not edit: `dpistack torrent-lists update` writes this file.
# The first rules find BitTorrent by what it does; the rest come from the lists in
# /var/lib/dpistack/torrent/ (DHT bootstrap hosts, public trackers).
HEAD
	cat <<RULES
alert tcp any any -> any any (msg:"dpistack torrent: BitTorrent peer handshake"; flow:established; content:"|13|BitTorrent protocol"; depth:20; $thr $cls sid:$sid; rev:1;)
RULES
	((sid++))
	cat <<RULES
alert udp \$HOME_NET any -> any any (msg:"dpistack torrent: UDP tracker request"; content:"|00 00 04 17 27 10 19 80 00 00 00 00|"; depth:12; $thr $cls sid:$sid; rev:1;)
RULES
	((sid++))
	cat <<RULES
alert http \$HOME_NET any -> any any (msg:"dpistack torrent: HTTP tracker announce"; flow:established,to_server; http.uri; content:"info_hash="; content:"peer_id="; $thr $cls sid:$sid; rev:1;)
RULES
	((sid++))
	cat <<RULES
alert http \$HOME_NET any -> any any (msg:"dpistack torrent: HTTP tracker scrape"; flow:established,to_server; http.uri; content:"/scrape"; content:"info_hash="; $thr $cls sid:$sid; rev:1;)
RULES
	((sid++))
	if [[ "$ndpi" == 1 ]]; then
		local pr
		for pr in tcp udp; do
			cat <<RULES
alert $pr any any -> any any (msg:"dpistack torrent: nDPI classified a ${pr^^} flow as BitTorrent"; requires: keyword ndpi-protocol; ndpi-protocol:BitTorrent; $thr $cls sid:$sid; rev:1;)
RULES
			((sid++))
		done
	fi

	if [[ "$dht" == 1 ]]; then
		local t
		for t in ping find_node get_peers announce_peer; do
			cat <<RULES
alert bittorrent-dht \$HOME_NET any -> any any (msg:"dpistack torrent: DHT $t request"; requires: keyword bittorrent_dht.request_type; bittorrent_dht.request_type; content:"$t"; $thr $cls sid:$sid; rev:1;)
RULES
			((sid++))
		done
	fi

	sid=$((TL_SID_FIRST + 1000))
	while read -r kind name; do
		[[ -n "$name" ]] || continue
		((n_hosts < TL_MAX_HOSTS)) || break
		((n_hosts++))
		cat <<RULES
alert dns \$HOME_NET any -> any any (msg:"dpistack torrent: DNS lookup of $name"; dns.query; content:"$name"; nocase; endswith; $thr $cls sid:$sid; rev:1;)
RULES
		((sid++))
		[[ "$kind" == host ]] || continue
		cat <<RULES
alert tls \$HOME_NET any -> any any (msg:"dpistack torrent: TLS to tracker $name"; tls.sni; content:"$name"; nocase; endswith; $thr $cls sid:$sid; rev:1;)
alert http \$HOME_NET any -> any any (msg:"dpistack torrent: HTTP to tracker $name"; flow:established,to_server; http.host; content:"$name"; endswith; $thr $cls sid:$((sid + 1)); rev:1;)
RULES
		sid=$((sid + 2))
	done <"$hosts"

	sid=$((TL_SID_FIRST + 50000))
	while read -r addr ports; do
		[[ -n "$addr" ]] || continue
		((n_ips < TL_MAX_IPS)) || break
		((n_ips++))
		local dport="any"
		[[ -n "$ports" ]] && dport="[$ports]"
		cat <<RULES
alert ip \$HOME_NET any -> $addr $dport (msg:"dpistack torrent: traffic to the tracker $addr"; $thr $cls sid:$sid; rev:1;)
RULES
		((sid++))
	done <"$ips"
	return 0
}

# ---------------------------------------------------------------- update

# _tl_build_lists <dir> - from the cached copies of the sources and the
# built-in DHT hosts, writes <dir>/hosts.lst ("dht|host NAME") and
# <dir>/ips.lst ("ADDRESS PORT,PORT"). Both sorted, no duplicates.
_tl_build_lists() {
	local dir="$1" f parsed h
	parsed=$(mktemp)
	for f in "$dir"/src-*.txt; do
		[[ -f "$f" ]] && torrent_parse <"$f"
	done >"$parsed"
	{
		for h in "${TL_DHT_HOSTS[@]}"; do echo "dht $h"; done
		awk '$1 == "host" { print "host", $2 }' "$parsed"
	} | LC_ALL=C sort -u -k2,2 -k1,1 | awk '!seen[$2]++' >"$dir/hosts.lst"
	awk '$1 == "ip" { print $2, $3 }' "$parsed" | LC_ALL=C sort -u |
		awk '{ if ($1 != cur) { if (cur != "") print cur, ports; cur = $1; ports = "" }
			if ($2 != "" && index("," ports ",", "," $2 ",") == 0) ports = ports (ports == "" ? "" : ",") $2 }
			END { if (cur != "") print cur, ports }' >"$dir/ips.lst"
	rm -f "$parsed"
}

# torrent_fetch <url> <out> - one download; 0 only for a non-empty file.
torrent_fetch() {
	curl -fsSL --proto '=https,http' --proto-redir '=https,http' --max-time 30 \
		--max-filesize "$TL_FETCH_MAX_BYTES" -A "dpistack/${DPISTACK_VERSION:-0}" \
		-o "$2" -- "$1" 2>/dev/null && [[ -s "$2" ]]
}

# torrent_ndpi_loaded - 0 when the nDPI plugin is built and set up. The rules
# that use its keyword need a Suricata that understands `requires: keyword`
# (8.0); a Suricata without the plugin would refuse them.
torrent_ndpi_loaded() {
	[[ "$(_tl_conf NDPI_ENABLE yes)" == "yes" && -f "$(path_suricata_ndpi_plugin)" ]]
}

# torrent_check_rules <file> - 0 when Suricata accepts the rule file. A host
# with no Suricata (and no container) cannot be asked: that is a pass.
torrent_check_rules() {
	local tmp rc=0
	if [[ "$(component_unit suricata 2>/dev/null)" == docker:* ]]; then
		docker_suricata_test >/dev/null 2>&1 || rc=1
		return $rc
	fi
	command -v suricata >/dev/null 2>&1 || return 0
	tmp=$(mktemp -d)
	suricata -T -c "$(path_suricata_yaml)" -l "$tmp" >"$tmp/out" 2>&1 || {
		tail -n 20 "$tmp/out" >&2
		rc=1
	}
	rm -rf "$tmp"
	return $rc
}

# torrent_reload - a running Suricata reads the new file; a stopped one
# reads it when it starts, which is not a failure.
torrent_reload() {
	if [[ "$(component_unit suricata 2>/dev/null)" == docker:* ]]; then
		docker_service_running suricata || return 0
		docker_suricata_reload
	else
		[[ -S "$(path_suricata_socket)" ]] || return 0
		suricatasc -c ruleset-reload-nonblocking "$(path_suricata_socket)" >/dev/null
	fi
}

# torrent_write_status <ok|failed> <sources ok> <sources total> <detail>
torrent_write_status() {
	local dir hosts ips
	dir=$(path_torrent_dir)
	hosts=$(wc -l <"$dir/hosts.lst" 2>/dev/null || echo 0)
	ips=$(wc -l <"$dir/ips.lst" 2>/dev/null || echo 0)
	jq -n --arg result "$1" --argjson ok "$2" --argjson total "$3" --arg detail "$4" \
		--argjson hosts "${hosts// /}" --argjson ips "${ips// /}" \
		--arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
		'{result: $result, at: $at, sources_ok: $ok, sources_total: $total, hosts: $hosts, addresses: $ips, detail: $detail}' \
		>"$dir/status.json.tmp" && mv -f "$dir/status.json.tmp" "$dir/status.json"
}

# torrent_update - downloads the lists, renders the rules and, when they
# changed, checks and loads them. Prints what happened, one line.
# Returns 0 when the rules are current, 1 when nothing could be downloaded or
# Suricata refused the new file (the old file is back), 4 when it is off.
torrent_update() {
	torrent_enabled || {
		echo "torrent-lists: TORRENT_LISTS is off"
		return 4
	}
	local dir url cache ok=0 total=0 tmp
	dir=$(path_torrent_dir)
	mkdir -p "$dir" || return 1
	tmp=$(mktemp)
	while read -r url; do
		[[ -n "$url" ]] || continue
		((total++))
		cache="$dir/src-$(torrent_cache_name "$url").txt"
		if torrent_fetch "$url" "$tmp"; then
			# a page that holds no tracker at all is not a list
			if [[ -n "$(torrent_parse <"$tmp" | head -n 1)" ]]; then
				mv -f "$tmp" "$cache"
				tmp=$(mktemp)
				((ok++))
				continue
			fi
			echo "torrent-lists: $url holds no tracker names or addresses, its old copy is kept" >&2
		else
			echo "torrent-lists: $url could not be downloaded, its old copy is kept" >&2
		fi
	done < <(torrent_urls)
	rm -f "$tmp"

	# Sources that are no longer in the config leave their copy behind.
	local keep f
	keep=$(torrent_urls | while read -r url; do echo "src-$(torrent_cache_name "$url").txt"; done)
	for f in "$dir"/src-*.txt; do
		[[ -f "$f" ]] || continue
		grep -qxF "${f##*/}" <<<"$keep" || rm -f "$f"
	done

	if ((total > 0 && ok == 0)) && ! compgen -G "$dir/src-*.txt" >/dev/null; then
		torrent_write_status failed "$ok" "$total" "no list could be downloaded and there is no earlier copy"
		echo "torrent-lists: no list could be downloaded and there is no earlier copy; only the built-in rules apply" >&2
		return 1
	fi

	_tl_build_lists "$dir"
	local dht=0 ndpi=0 rules new snap
	torrent_dht_keywords && dht=1
	torrent_ndpi_loaded && ndpi=1
	rules=$(path_torrent_rules)
	new=$(mktemp)
	torrent_render_rules "$dir/hosts.lst" "$dir/ips.lst" "$dht" "$ndpi" >"$new"
	if [[ -f "$rules" ]] && cmp -s "$new" "$rules"; then
		rm -f "$new"
		: >"$dir/updated"
		torrent_write_status ok "$ok" "$total" "no changes"
		echo "torrent-lists: up to date ($(wc -l <"$dir/hosts.lst") hosts, $(wc -l <"$dir/ips.lst") addresses, $ok of $total lists downloaded)"
		return 0
	fi

	snap=$(mktemp)
	if [[ -f "$rules" ]]; then
		cp -p "$rules" "$snap"
	else
		rm -f "$snap"
		snap=""
	fi
	mkdir -p "$(dirname "$rules")"
	cat "$new" >"$rules"
	rm -f "$new"
	if ! torrent_check_rules "$rules" || ! torrent_reload; then
		if [[ -n "$snap" ]]; then
			cp -p "$snap" "$rules"
			rm -f "$snap"
		else
			torrent_render_rules /dev/null /dev/null 0 >"$rules"
		fi
		torrent_write_status failed "$ok" "$total" "Suricata did not accept the new rules, the old ones are kept"
		echo "torrent-lists: Suricata did not accept the new rules, the previous file is back" >&2
		return 1
	fi
	[[ -z "$snap" ]] || rm -f "$snap"
	: >"$dir/updated"
	torrent_write_status ok "$ok" "$total" "updated"
	echo "torrent-lists: updated ($(wc -l <"$dir/hosts.lst") hosts, $(wc -l <"$dir/ips.lst") addresses, $ok of $total lists downloaded)"
	return 0
}

# torrent_status [--json] - the state of the lists, from what the last
# update wrote.
torrent_status() {
	local dir
	dir=$(path_torrent_dir)
	local enabled=false age="" detail="" hosts=0 ips=0 result="" at="" dht=false
	torrent_enabled && enabled=true
	if [[ -f "$dir/status.json" ]]; then
		result=$(jq -r '.result // ""' "$dir/status.json")
		at=$(jq -r '.at // ""' "$dir/status.json")
		detail=$(jq -r '.detail // ""' "$dir/status.json")
		hosts=$(jq -r '.hosts // 0' "$dir/status.json")
		ips=$(jq -r '.addresses // 0' "$dir/status.json")
	fi
	[[ -f "$dir/updated" ]] && age=$(($(date +%s) - $(stat -c %Y "$dir/updated")))
	grep -qs 'bittorrent-dht' "$(path_torrent_rules)" && dht=true
	if [[ "${1:-}" == "--json" ]]; then
		jq -n --argjson enabled "$enabled" --arg result "$result" --arg at "$at" \
			--arg detail "$detail" --argjson hosts "$hosts" --argjson addresses "$ips" \
			--arg age "$age" --argjson dht "$dht" \
			'{enabled: $enabled, last_result: $result, last_run: $at, detail: $detail,
			  hosts: $hosts, addresses: $addresses, dht_rules: $dht,
			  age_seconds: (if $age == "" then null else ($age | tonumber) end)}'
		return 0
	fi
	if [[ "$enabled" == false ]]; then
		echo "torrent lists: off (TORRENT_LISTS=off)"
		return 0
	fi
	if [[ -z "$at" ]]; then
		echo "torrent lists: on, not downloaded yet (run: dpistack torrent-lists update)"
		return 0
	fi
	echo "torrent lists: on, last run $at ($result: $detail)"
	echo "  $hosts host names and $ips tracker addresses in the rules"
	if [[ "$dht" == true ]]; then
		echo "  DHT requests are detected by Suricata's own parser"
	else
		echo "  DHT requests are not matched by keyword here (needs Suricata 7 or later on the host); the DHT bootstrap lookups and the other rules still apply"
	fi
}

# ------------------------------------------------------------ the timer

torrent_write_timer_unit() {
	local calendar
	calendar=$(_tl_conf TORRENT_LISTS_CALENDAR daily)
	{
		echo "[Unit]"
		echo "Description=dpistack periodic torrent lists update"
		echo
		echo "[Timer]"
		echo "OnCalendar=${calendar}"
		echo "RandomizedDelaySec=1h"
		echo "Persistent=true"
		echo
		echo "[Install]"
		echo "WantedBy=timers.target"
	} | dry_run_write "$(path_torrent_timer_unit)"

	{
		echo "[Unit]"
		echo "Description=dpistack torrent lists update"
		echo
		echo "[Service]"
		echo "Type=oneshot"
		echo "ExecStart=$(path_ctl_bin) torrent-lists update"
	} | dry_run_write "$(path_torrent_service_unit)"
}

torrent_remove_timer_unit() {
	if [[ "${DRY_RUN:-0}" == "1" ]]; then
		return 0
	fi
	if [[ -f "$(path_torrent_timer_unit)" || -f "$(path_torrent_service_unit)" ]]; then
		run systemctl disable --now dpistack-torrent.timer
		rm -f "$(path_torrent_timer_unit)" "$(path_torrent_service_unit)"
		run systemctl daemon-reload
	fi
}
