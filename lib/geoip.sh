#!/usr/bin/env bash
# GeoIP databases (task 87): `dpistack geoip status|update`.
#
# The country, city and autonomous-system databases are .mmdb files that stay
# on this host, so no address is ever sent anywhere to be looked up. Each of the
# three has a source of its own (GEOIP_COUNTRY_SOURCE, GEOIP_CITY_SOURCE,
# GEOIP_ASN_SOURCE):
#
#   dbip     DB-IP Lite, monthly files of db-ip.com, CC BY 4.0, no account  (country, city, asn)
#   open     IPtoASN through the ip-location-db releases, public domain, renewed daily  (country, asn)
#   maxmind  GeoLite2, MaxMind, a licence key in secrets.conf  (country, city, asn)
#   custom   an address of your own in GEOIP_CUSTOM_URLS  (any kind)
#   off      this kind is not kept
#
# The default needs nothing entered: DB-IP is keyless. All sources give files of
# the MaxMind DB format and of the GeoLite2 record layout.
#
# Layout of GEOIP_DIR:
#   db-<epoch>/country.mmdb city.mmdb asn.mmdb   one downloaded set (only the kinds that are on)
#   current -> db-<epoch>                        what a reader opens
#   geoip.json                                   sources, time, sizes, last error
#
# An update fills a new directory and checks it, then moves one symlink with a
# rename, so a reader sees the old set or the new set, never a mix, and a failed
# download leaves the old set where it was.

GEOIP_KINDS=(country city asn)
GEOIP_DBIP_ATTRIBUTION="IP Geolocation by DB-IP (https://db-ip.com)"
GEOIP_MAXMIND_ATTRIBUTION="This product includes GeoLite2 data created by MaxMind, available from https://www.maxmind.com"
GEOIP_OPEN_BASE="https://github.com/sapics/ip-location-db/releases/download/latest"

# The names that ntopng and Suricata look for (D366). ntopng reads
# GeoLite2-City.mmdb and GeoLite2-ASN.mmdb from /var/lib/GeoIP, Suricata is
# given GeoLite2-Country.mmdb by `geoip-database`. The files hold the GeoLite2
# record layout whatever the source is, so the names are only names.
GEOIP_SHARE_NAMES=(country:GeoLite2-Country city:GeoLite2-City asn:GeoLite2-ASN)

# geoip_conf <KEY> <default> - one key. During an install or a reconfigure the
# configuration is loaded and its value is the one in force; a verb run by hand
# or by the timer does not load it (the panel calls the verbs too), so the key is
# read from dpistack.conf, the secret one from secrets.conf, as backup_conf does.
geoip_conf() {
	local key="$1" def="$2" file line val=""
	# shellcheck disable=SC2153 # CONF and SECRETS come from lib/config.sh
	if declare -p CONF >/dev/null 2>&1; then
		if [[ "$key" == GEOIP_MAXMIND_KEY ]]; then
			val="${SECRETS[$key]:-}"
		else
			val="${CONF[$key]:-}"
		fi
	fi
	if [[ -z "$val" ]]; then
		case "$key" in
		GEOIP_MAXMIND_KEY) file="$(path_secrets)" ;;
		*) file="$(path_conf)" ;;
		esac
		if [[ -r "$file" ]]; then
			line=$(grep -E "^${key}=" "$file" | tail -n 1)
			val="${line#*=}"
		fi
	fi
	printf '%s\n' "${val:-$def}"
}

geoip_now() { "${DPISTACK_NOW_CMD:-date}" +%s; }

# geoip_dir - GEOIP_DIR, with `auto` resolved under the state directory.
geoip_dir() {
	local d
	d=$(geoip_conf GEOIP_DIR auto)
	if [[ "$d" == auto ]]; then
		echo "$(path_state_dir)/geoip"
	else
		echo "${DPISTACK_ROOT}${d}"
	fi
}

# geoip_source <kind> - the source this kind is configured for.
geoip_source() {
	local up="${1^^}"
	geoip_conf "GEOIP_${up}_SOURCE" dbip
}

# geoip_marker_ok <file> - a MaxMind DB ends with the metadata marker
# (\xab\xcd\xef"MaxMind.com"), so a file cut short, an HTML error page or a
# file of another kind does not have it in its last 128 KiB.
geoip_marker_ok() {
	local marker
	marker=$(printf '\xab\xcd\xefMaxMind.com')
	tail -c 131072 "$1" 2>/dev/null | LC_ALL=C grep -qaF -- "$marker"
}

# geoip_fetch <out> <url> - the URL goes to curl on its standard input, so a
# licence key inside it is not in the argument list that `ps` shows.
geoip_fetch() {
	local out="$1" url="$2"
	printf 'url = "%s"\n' "$url" |
		curl -fsSL --retry 3 --retry-delay 5 --connect-timeout 20 --max-time 900 -o "$out" -K - 2>/dev/null
}

# geoip_candidates <source> <kind> <epoch> - the URLs a source offers for one
# kind, newest first; nothing when it has no such database. DB-IP publishes a
# file for each month early in that month, so before it has appeared the month
# before is used.
geoip_candidates() {
	local source="$1" kind="$2" epoch="$3" ym prev ed pair
	case "$source" in
	dbip)
		ym=$(date -u -d "@$epoch" +%Y-%m)
		prev=$(date -u -d "$(date -u -d "@$epoch" +%Y-%m-01) -1 month" +%Y-%m)
		echo "https://download.db-ip.com/free/dbip-${kind}-lite-${ym}.mmdb.gz"
		echo "https://download.db-ip.com/free/dbip-${kind}-lite-${prev}.mmdb.gz"
		;;
	open)
		case "$kind" in
		country) echo "$GEOIP_OPEN_BASE/iptoasn-country.mmdb" ;;
		asn) echo "$GEOIP_OPEN_BASE/iptoasn-asn.mmdb" ;;
		esac
		;;
	maxmind)
		case "$kind" in
		country) ed=GeoLite2-Country ;;
		city) ed=GeoLite2-City ;;
		asn) ed=GeoLite2-ASN ;;
		esac
		echo "https://download.maxmind.com/app/geoip_download?edition_id=${ed}&license_key=$(geoip_conf GEOIP_MAXMIND_KEY "")&suffix=tar.gz"
		;;
	custom)
		local IFS=','
		for pair in $(geoip_conf GEOIP_CUSTOM_URLS ""); do
			[[ "${pair%%=*}" == "$kind" ]] && echo "${pair#*=}"
		done
		;;
	esac
}

# geoip_unpack <raw> <out> - the download is a plain .mmdb, a gzip of one, or a
# .tar.gz with an .mmdb in it; the file itself tells which. Returns 1 with the
# reason in GEOIP_ERR.
geoip_unpack() {
	local raw="$1" out="$2" kind="$3" magic member members
	magic=$(head -c 2 "$raw" 2>/dev/null | od -An -tx1 | tr -d ' \n')
	if [[ "$magic" == 1f8b ]]; then
		if ! gzip -t "$raw" 2>/dev/null; then
			GEOIP_ERR="the $kind download is not a complete gzip file"
			return 1
		fi
		# tar reads a short file that is not an archive as an empty one, so an
		# archive is a file that lists at least one member
		members=$(tar -tzf "$raw" 2>/dev/null)
		if [[ -n "$members" ]]; then
			member=$(grep -m1 '\.mmdb$' <<<"$members")
			if [[ -z "$member" ]] || ! tar -xzOf "$raw" "$member" >"$out" 2>/dev/null || [[ ! -s "$out" ]]; then
				GEOIP_ERR="the $kind archive holds no .mmdb file"
				return 1
			fi
		else
			gzip -dc "$raw" >"$out" 2>/dev/null || {
				GEOIP_ERR="the $kind download could not be unpacked"
				return 1
			}
		fi
	else
		cp "$raw" "$out" || {
			GEOIP_ERR="the $kind download could not be copied"
			return 1
		}
	fi
	return 0
}

# geoip_get_one <source> <kind> <epoch> <workdir> - downloads, unpacks and checks
# one database into <workdir>/<kind>.mmdb. Returns 1 with a message in GEOIP_ERR.
geoip_get_one() {
	local source="$1" kind="$2" epoch="$3" work="$4" url got=0 raw
	raw="$work/$kind.download"
	while IFS= read -r url; do
		[[ -n "$url" ]] || continue
		rm -f "$raw"
		if geoip_fetch "$raw" "$url"; then
			got=1
			break
		fi
	done < <(geoip_candidates "$source" "$kind" "$epoch")
	if ((!got)); then
		GEOIP_ERR="could not download the $kind database"
		return 1
	fi
	geoip_unpack "$raw" "$work/$kind.mmdb" "$kind" || return 1
	rm -f "$raw"
	if ! geoip_marker_ok "$work/$kind.mmdb"; then
		GEOIP_ERR="the $kind database is not a MaxMind DB file"
		return 1
	fi
	return 0
}

# geoip_write_status <dir> <epoch> <set> <error> <sources-json> - the status file
# is replaced in one rename. With a set name the sizes of its files and the
# sources they came from are recorded; after a failed attempt what the last good
# update recorded is kept and only the attempt and the error change.
geoip_write_status() {
	local dir="$1" epoch="$2" cur="$3" err="$4" sources="$5" tmp updated=0 set="" files='{}' src='{}'
	if [[ -r "$dir/geoip.json" ]]; then
		updated=$(jq -r '.updated_epoch // 0' "$dir/geoip.json" 2>/dev/null || echo 0)
		set=$(jq -r '.set // ""' "$dir/geoip.json" 2>/dev/null)
		files=$(jq -c '.files // {}' "$dir/geoip.json" 2>/dev/null || echo '{}')
		src=$(jq -c '.sources // {}' "$dir/geoip.json" 2>/dev/null || echo '{}')
	fi
	if [[ -n "$cur" ]]; then
		local k size
		files='{}'
		for k in "${GEOIP_KINDS[@]}"; do
			[[ -f "$dir/$cur/$k.mmdb" ]] || continue
			size=$(stat -c %s "$dir/$cur/$k.mmdb" 2>/dev/null || echo 0)
			files=$(jq -c --arg k "$k" --argjson s "$size" '. + {($k): $s}' <<<"$files")
		done
		updated="$epoch"
		set="$cur"
		src="$sources"
	fi
	tmp=$(mktemp "$dir/.geoip-json.XXXXXX") || return 1
	jq -n --argjson updated "${updated:-0}" --arg set "$set" --argjson files "$files" --argjson sources "$src" \
		--argjson attempt "$epoch" --arg err "$err" '
		{version: 2, updated_epoch: $updated, set: $set, files: $files, sources: $sources,
		 last_attempt_epoch: $attempt, last_error: $err}' >"$tmp" || {
		rm -f "$tmp"
		return 1
	}
	chmod 0644 "$tmp"
	mv -f "$tmp" "$dir/geoip.json"
}

# geoip_attributions <sources-json> - the notices the sources in use ask for.
geoip_attributions() {
	local s="$1"
	jq -e 'any(.[]; . == "dbip")' <<<"$s" >/dev/null 2>&1 && echo "$GEOIP_DBIP_ATTRIBUTION"
	jq -e 'any(.[]; . == "maxmind")' <<<"$s" >/dev/null 2>&1 && echo "$GEOIP_MAXMIND_ATTRIBUTION"
	return 0
}

# geoip_update - downloads the databases that are on, checks them, and switches
# to them in one rename.
geoip_update() {
	local dir epoch work kind source stamp lock_fd key sources='{}' wanted=0 uses_maxmind=0
	[[ "$(geoip_conf GEOIP on)" == on ]] || fail 5 "geoip: GEOIP=off, nothing to update"
	for kind in "${GEOIP_KINDS[@]}"; do
		source=$(geoip_source "$kind")
		[[ "$source" == off ]] && continue
		wanted=$((wanted + 1))
		[[ "$source" == maxmind ]] && uses_maxmind=1
		if [[ "$source" == custom && -z "$(geoip_candidates custom "$kind" 0)" ]]; then
			fail 5 "geoip: the $kind source is custom but GEOIP_CUSTOM_URLS has no $kind address"
		fi
		if [[ -z "$(geoip_candidates "$source" "$kind" 0)" ]]; then
			fail 5 "geoip: the source $source has no $kind database"
		fi
	done
	((wanted > 0)) || fail 5 "geoip: every source is off, nothing to update"
	key=$(geoip_conf GEOIP_MAXMIND_KEY "")
	if ((uses_maxmind)) && [[ -z "$key" ]]; then
		fail 5 "geoip: a source is maxmind and needs GEOIP_MAXMIND_KEY (dpistack settings secret GEOIP_MAXMIND_KEY); dbip needs no key"
	fi
	command -v curl >/dev/null 2>&1 || fail 1 "geoip: curl is needed"
	command -v jq >/dev/null 2>&1 || fail 1 "geoip: jq is needed"
	command -v flock >/dev/null 2>&1 || fail 1 "geoip: flock is needed"
	dir=$(geoip_dir)
	mkdir -p "$dir" || fail 1 "geoip: cannot create $dir"
	chmod 0755 "$dir"
	exec {lock_fd}>"$dir/.lock" || fail 1 "geoip: cannot open the lock"
	flock -n "$lock_fd" || fail 1 "geoip: another update is running"
	epoch=$(geoip_now)
	work=$(mktemp -d "$dir/.new.XXXXXX") || fail 1 "geoip: cannot make a work directory"
	GEOIP_ERR=""
	for kind in "${GEOIP_KINDS[@]}"; do
		source=$(geoip_source "$kind")
		[[ "$source" == off ]] && continue
		if ! geoip_get_one "$source" "$kind" "$epoch" "$work"; then
			rm -rf "$work"
			geoip_write_status "$dir" "$epoch" "" "$GEOIP_ERR" ""
			fail 1 "geoip: $GEOIP_ERR; the old databases are kept"
		fi
		sources=$(jq -c --arg k "$kind" --arg s "$source" '. + {($k): $s}' <<<"$sources")
	done
	stamp="db-$epoch"
	rm -rf "${dir:?}/$stamp"
	chmod 0755 "$work"
	chmod 0644 "$work"/*.mmdb
	mv "$work" "$dir/$stamp" || {
		rm -rf "$work"
		fail 1 "geoip: cannot move the new databases in place"
	}
	if ! { ln -sfn "$stamp" "$dir/.current.new" && mv -T -f "$dir/.current.new" "$dir/current"; }; then
		fail 1 "geoip: cannot switch to the new databases"
	fi
	geoip_publish "$dir/$stamp"
	local old
	for old in "$dir"/db-*; do
		[[ -d "$old" && "$(basename "$old")" != "$stamp" ]] && rm -rf "$old"
	done
	geoip_write_status "$dir" "$epoch" "$stamp" "" "$sources"
	log INFO "geoip: databases updated ($(jq -r 'to_entries | map(.key + "=" + .value) | join(" ")' <<<"$sources"))"
	echo "geoip: updated, files in $dir/current ($(jq -r 'to_entries | map(.key + ": " + .value) | join(", ")' <<<"$sources"))"
	geoip_attributions "$sources"
	return 0
}

geoip_published_list() { echo "$(geoip_dir)/published.list"; }

# geoip_is_ours <path> - 0 when this verb wrote that file earlier. A file that
# is not in the list (the ntopng-data package, geoipupdate, the owner) is never
# replaced or removed.
geoip_is_ours() {
	[[ -f "$(geoip_published_list)" ]] && grep -qxF -- "$1" "$(geoip_published_list)"
}

geoip_list_add() {
	geoip_is_ours "$1" || printf '%s\n' "$1" >>"$(geoip_published_list)"
}

geoip_list_drop() {
	local list tmp
	list=$(geoip_published_list)
	[[ -f "$list" ]] || return 0
	tmp=$(mktemp "$list.XXXXXX") || return 0
	grep -vxF -- "$1" "$list" >"$tmp" || true
	mv -f "$tmp" "$list"
}

# geoip_publish <set-dir> - puts the files of a set where ntopng and Suricata
# look (GEOIP_SHARE_NAMES, in path_geoip_share_dir). A hard link keeps one copy
# on disk and stays valid when the set is removed; across file systems it is a
# copy. Each file appears by a rename, so a reader never sees half of one. A
# file of the same name that is not ours is left alone and said so; a kind that
# is off loses the file this verb put there.
geoip_publish() {
	local set="$1" share entry kind name src dst tmp
	share=$(path_geoip_share_dir)
	mkdir -p "$share" 2>/dev/null || {
		log WARN "geoip: cannot create $share, the files are not published for ntopng and Suricata"
		return 0
	}
	chmod 0755 "$share" 2>/dev/null || true
	for entry in "${GEOIP_SHARE_NAMES[@]}"; do
		kind=${entry%%:*}
		name=${entry#*:}.mmdb
		src="$set/$kind.mmdb"
		dst="$share/$name"
		if [[ ! -s "$src" ]]; then
			if geoip_is_ours "$dst"; then
				rm -f "$dst"
				geoip_list_drop "$dst"
			fi
			continue
		fi
		if [[ (-e "$dst" || -L "$dst") ]] && ! geoip_is_ours "$dst"; then
			echo "geoip: $dst is not ours and is left as it is" >&2
			continue
		fi
		tmp="$share/.$name.new"
		rm -f "$tmp"
		if { ln -f "$src" "$tmp" 2>/dev/null || cp -f "$src" "$tmp"; } && chmod 0644 "$tmp" && mv -f "$tmp" "$dst"; then
			geoip_list_add "$dst"
		else
			rm -f "$tmp"
			log WARN "geoip: cannot publish $dst"
		fi
	done
	return 0
}

# geoip_publish_current - publishes the set that is in use, with no download.
geoip_publish_current() {
	local set
	set=$(readlink -f "$(geoip_dir)/current" 2>/dev/null) || return 0
	[[ -d "$set" ]] && geoip_publish "$set"
	return 0
}

# geoip_published_ok - 0 when every kind that is on is where ntopng looks,
# ours or somebody else's.
geoip_published_ok() {
	local entry kind
	for entry in "${GEOIP_SHARE_NAMES[@]}"; do
		kind=${entry%%:*}
		[[ "$(geoip_source "$kind")" == off ]] && continue
		[[ -s "$(path_geoip_share_dir)/${entry#*:}.mmdb" ]] || return 1
	done
	return 0
}

# geoip_suricata_has_support - 0 when the Suricata that is installed was built
# with GeoIP2 (`suricata --build-info`: "GeoIP2 support: yes"). Without the
# binary there is nothing to ask, and the answer is no.
geoip_suricata_has_support() {
	command -v suricata >/dev/null 2>&1 || return 1
	suricata --build-info 2>/dev/null | grep -Eqi '^[[:space:]]*GeoIP2?[[:space:]]+support:[[:space:]]*yes'
}

# geoip_status [--json] - what is on this host, where from, and how old it is.
geoip_status() {
	local json=0
	while (($#)); do
		case "$1" in
		--json) json=1 ;;
		*) fail 2 "geoip status: only --json" ;;
		esac
		shift
	done
	command -v jq >/dev/null 2>&1 || fail 1 "geoip: jq is needed"
	local dir enabled now updated=0 age=-1 err="" attempt=0 files='{}' have='{}' conf='{}' k present=false complete=true changed=false
	dir=$(geoip_dir)
	enabled=$(geoip_conf GEOIP on)
	now=$(geoip_now)
	if [[ -r "$dir/geoip.json" ]]; then
		updated=$(jq -r '.updated_epoch // 0' "$dir/geoip.json" 2>/dev/null || echo 0)
		err=$(jq -r '.last_error // ""' "$dir/geoip.json" 2>/dev/null)
		attempt=$(jq -r '.last_attempt_epoch // 0' "$dir/geoip.json" 2>/dev/null || echo 0)
		files=$(jq -c '.files // {}' "$dir/geoip.json" 2>/dev/null || echo '{}')
		have=$(jq -c '.sources // {}' "$dir/geoip.json" 2>/dev/null || echo '{}')
	fi
	for k in "${GEOIP_KINDS[@]}"; do
		conf=$(jq -c --arg k "$k" --arg s "$(geoip_source "$k")" '. + {($k): $s}' <<<"$conf")
		if [[ -s "$dir/current/$k.mmdb" ]]; then
			present=true
		elif [[ "$(geoip_source "$k")" != off ]]; then
			complete=false
		fi
		[[ "$(jq -r --arg k "$k" '.[$k] // "off"' <<<"$have")" != "$(geoip_source "$k")" ]] && changed=true
	done
	[[ "$present" == true && "$updated" -gt 0 ]] && age=$(((now - updated) / 86400))
	[[ "$present" == false ]] && changed=false
	local attr
	attr=$(geoip_attributions "$have")
	if ((json)); then
		jq -n --arg enabled "$enabled" --arg dir "$dir" --argjson present "$present" --argjson complete "$complete" \
			--argjson changed "$changed" --argjson updated "$updated" --argjson age "$age" --argjson files "$files" \
			--argjson have "$have" --argjson conf "$conf" --argjson attempt "$attempt" --arg err "$err" --arg attr "$attr" '
			{enabled: ($enabled == "on"), dir: $dir, present: $present, complete: $complete, sources_changed: $changed,
			 updated_epoch: $updated, age_days: $age, files: $files, sources: $have, configured: $conf,
			 last_attempt_epoch: $attempt, last_error: $err, attributions: ($attr | split("\n") | map(select(. != "")))}'
		return 0
	fi
	echo "geoip: $enabled, dir $dir"
	for k in "${GEOIP_KINDS[@]}"; do
		local have_k size
		have_k=$(jq -r --arg k "$k" '.[$k] // ""' <<<"$have")
		size=$(jq -r --arg k "$k" '.[$k] // 0' <<<"$files")
		if [[ "$(geoip_source "$k")" == off ]]; then
			echo "geoip: $k: off"
		elif [[ -s "$dir/current/$k.mmdb" ]]; then
			echo "geoip: $k: ${have_k:-unknown}, $((size / 1024)) KiB (configured: $(geoip_source "$k"))"
		else
			echo "geoip: $k: not downloaded (configured: $(geoip_source "$k"))"
		fi
	done
	if [[ "$present" == true ]]; then
		echo "geoip: $age days old"
		[[ "$changed" == true ]] && echo "geoip: the sources were changed after the last update; run dpistack geoip update"
	else
		echo "geoip: no databases yet; run dpistack geoip update"
	fi
	[[ -n "$err" ]] && echo "geoip: the last update failed: $err"
	[[ -n "$attr" ]] && echo "$attr"
	return 0
}

cmd_geoip() {
	local sub="${1:-}"
	[[ $# -ge 1 ]] && shift
	case "$sub" in
	status) geoip_status "$@" ;;
	update)
		[[ $# -eq 0 ]] || fail 2 "geoip update takes no arguments"
		geoip_update
		;;
	*) fail 2 "geoip: status [--json] | update" ;;
	esac
}
