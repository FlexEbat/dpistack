#!/usr/bin/env bash
# GeoIP databases (task 87): `dpistack geoip status|update`.
#
# The country, city and autonomous-system databases are .mmdb files that stay
# on this host, so no address is ever sent anywhere to be looked up. They come
# from DB-IP Lite (GEOIP_PROVIDER=dbip, no account) or MaxMind GeoLite2
# (GEOIP_PROVIDER=maxmind, a licence key in secrets.conf); both are the same
# MaxMind DB format.
#
# Layout of GEOIP_DIR:
#   db-<epoch>/country.mmdb city.mmdb asn.mmdb   one downloaded set
#   current -> db-<epoch>                        what a reader opens
#   geoip.json                                   provider, time, sizes, last error
#
# An update fills a new directory and checks it, then moves one symlink with a
# rename, so a reader sees the old set or the new set, never a mix, and a failed
# download leaves the old set where it was.

GEOIP_KINDS=(country city asn)
GEOIP_ATTRIBUTION="IP Geolocation by DB-IP"
GEOIP_ATTRIBUTION_URL="https://db-ip.com"

# geoip_conf <KEY> <default> - one key as the file has it. The verbs do not load
# the whole configuration (the panel calls them too), they read the key they
# need, the secret one from secrets.conf, as backup_conf does.
geoip_conf() {
	local key="$1" def="$2" file line val=""
	case "$key" in
	GEOIP_MAXMIND_KEY) file="$(path_secrets)" ;;
	*) file="$(path_conf)" ;;
	esac
	if [[ -r "$file" ]]; then
		line=$(grep -E "^${key}=" "$file" | tail -n 1)
		val="${line#*=}"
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

# geoip_write_status <dir> <provider> <epoch> <current-dir-name> <error> - the
# status file is replaced in one rename. With a name, the files of that set are
# listed with their sizes; the error is empty after a good update.
geoip_write_status() {
	local dir="$1" provider="$2" epoch="$3" cur="$4" err="$5" tmp prev_provider="" prev_epoch=0 prev_cur="" files='{}'
	if [[ -r "$dir/geoip.json" ]]; then
		prev_provider=$(jq -r '.provider // ""' "$dir/geoip.json" 2>/dev/null)
		prev_epoch=$(jq -r '.updated_epoch // 0' "$dir/geoip.json" 2>/dev/null)
		prev_cur=$(jq -r '.set // ""' "$dir/geoip.json" 2>/dev/null)
	fi
	if [[ -n "$cur" ]]; then
		local k size
		for k in "${GEOIP_KINDS[@]}"; do
			size=$(stat -c %s "$dir/$cur/$k.mmdb" 2>/dev/null || echo 0)
			files=$(jq -c --arg k "$k" --argjson s "$size" '. + {($k): $s}' <<<"$files")
		done
		prev_provider="$provider"
		prev_epoch="$epoch"
		prev_cur="$cur"
	else
		# a failed attempt keeps what the last good update recorded
		files=$(jq -c '.files // {}' "$dir/geoip.json" 2>/dev/null || echo '{}')
	fi
	tmp=$(mktemp "$dir/.geoip-json.XXXXXX") || return 1
	jq -n --arg provider "$prev_provider" --argjson updated "${prev_epoch:-0}" --arg set "$prev_cur" \
		--argjson files "$files" --argjson attempt "$epoch" --arg err "$err" '
		{version: 1, provider: $provider, updated_epoch: $updated, set: $set, files: $files,
		 last_attempt_epoch: $attempt, last_error: $err}' >"$tmp" || {
		rm -f "$tmp"
		return 1
	}
	chmod 0644 "$tmp"
	mv -f "$tmp" "$dir/geoip.json"
}

# geoip_urls <kind> <epoch> - the candidate URLs of one database, newest first.
# DB-IP publishes a file for each month early in that month, so before it has
# appeared the month before is used.
geoip_urls() {
	local kind="$1" epoch="$2" ym prev
	case "$(geoip_conf GEOIP_PROVIDER dbip)" in
	dbip)
		ym=$(date -u -d "@$epoch" +%Y-%m)
		prev=$(date -u -d "$(date -u -d "@$epoch" +%Y-%m-01) -1 month" +%Y-%m)
		echo "https://download.db-ip.com/free/dbip-${kind}-lite-${ym}.mmdb.gz"
		echo "https://download.db-ip.com/free/dbip-${kind}-lite-${prev}.mmdb.gz"
		;;
	maxmind)
		local ed
		case "$kind" in
		country) ed=GeoLite2-Country ;;
		city) ed=GeoLite2-City ;;
		asn) ed=GeoLite2-ASN ;;
		esac
		echo "https://download.maxmind.com/app/geoip_download?edition_id=${ed}&license_key=$(geoip_conf GEOIP_MAXMIND_KEY "")&suffix=tar.gz"
		;;
	esac
}

# geoip_get_one <kind> <epoch> <workdir> - downloads, unpacks and checks one
# database into <workdir>/<kind>.mmdb. Returns 1 with a message in GEOIP_ERR.
geoip_get_one() {
	local kind="$1" epoch="$2" work="$3" url got=0 raw
	raw="$work/$kind.download"
	while IFS= read -r url; do
		rm -f "$raw"
		if geoip_fetch "$raw" "$url"; then
			got=1
			break
		fi
	done < <(geoip_urls "$kind" "$epoch")
	if ((!got)); then
		GEOIP_ERR="could not download the $kind database"
		return 1
	fi
	case "$(geoip_conf GEOIP_PROVIDER dbip)" in
	dbip)
		if ! gzip -t "$raw" 2>/dev/null; then
			GEOIP_ERR="the $kind download is not a complete gzip file"
			return 1
		fi
		gzip -dc "$raw" >"$work/$kind.mmdb" || {
			GEOIP_ERR="the $kind download could not be unpacked"
			return 1
		}
		;;
	maxmind)
		local ed
		case "$kind" in
		country) ed=GeoLite2-Country ;;
		city) ed=GeoLite2-City ;;
		asn) ed=GeoLite2-ASN ;;
		esac
		if ! tar -xzOf "$raw" --wildcards "*/${ed}.mmdb" >"$work/$kind.mmdb" 2>/dev/null || [[ ! -s "$work/$kind.mmdb" ]]; then
			GEOIP_ERR="the $kind download is not a GeoLite2 archive"
			return 1
		fi
		;;
	esac
	rm -f "$raw"
	if ! geoip_marker_ok "$work/$kind.mmdb"; then
		GEOIP_ERR="the $kind database is not a MaxMind DB file"
		return 1
	fi
	return 0
}

# geoip_update - downloads the three databases, checks them, and switches to
# them in one rename.
geoip_update() {
	local provider dir epoch work kind stamp lock_fd key
	provider=$(geoip_conf GEOIP_PROVIDER dbip)
	[[ "$(geoip_conf GEOIP on)" == on ]] || fail 5 "geoip: GEOIP=off, nothing to update"
	key=$(geoip_conf GEOIP_MAXMIND_KEY "")
	if [[ "$provider" == maxmind && -z "$key" ]]; then
		fail 5 "geoip: GEOIP_PROVIDER=maxmind needs GEOIP_MAXMIND_KEY (dpistack settings secret GEOIP_MAXMIND_KEY)"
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
		if ! geoip_get_one "$kind" "$epoch" "$work"; then
			rm -rf "$work"
			geoip_write_status "$dir" "$provider" "$epoch" "" "$GEOIP_ERR"
			fail 1 "geoip: $GEOIP_ERR; the old databases are kept"
		fi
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
	local old
	for old in "$dir"/db-*; do
		[[ -d "$old" && "$(basename "$old")" != "$stamp" ]] && rm -rf "$old"
	done
	geoip_write_status "$dir" "$provider" "$epoch" "$stamp" ""
	log INFO "geoip: databases updated from $provider"
	echo "geoip: updated from $provider, files in $dir/current"
	[[ "$provider" == dbip ]] && echo "$GEOIP_ATTRIBUTION ($GEOIP_ATTRIBUTION_URL)"
	return 0
}

# geoip_status [--json] - what is on this host and how old it is.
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
	local dir enabled provider now present=false updated=0 age=-1 err="" attempt=0 files='{}' have_provider="" stale=false
	dir=$(geoip_dir)
	enabled=$(geoip_conf GEOIP on)
	provider=$(geoip_conf GEOIP_PROVIDER dbip)
	now=$(geoip_now)
	if [[ -r "$dir/geoip.json" ]]; then
		updated=$(jq -r '.updated_epoch // 0' "$dir/geoip.json" 2>/dev/null || echo 0)
		err=$(jq -r '.last_error // ""' "$dir/geoip.json" 2>/dev/null)
		attempt=$(jq -r '.last_attempt_epoch // 0' "$dir/geoip.json" 2>/dev/null || echo 0)
		files=$(jq -c '.files // {}' "$dir/geoip.json" 2>/dev/null || echo '{}')
		have_provider=$(jq -r '.provider // ""' "$dir/geoip.json" 2>/dev/null)
	fi
	local k ok=1
	for k in "${GEOIP_KINDS[@]}"; do
		[[ -s "$dir/current/$k.mmdb" ]] || ok=0
	done
	((ok)) && present=true
	if [[ "$present" == true && "$updated" -gt 0 ]]; then
		age=$(((now - updated) / 86400))
	fi
	[[ "$present" == true && -n "$have_provider" && "$have_provider" != "$provider" ]] && stale=true
	if ((json)); then
		jq -n --arg enabled "$enabled" --arg provider "$provider" --arg have "$have_provider" --arg dir "$dir" \
			--argjson present "$present" --argjson stale "$stale" --argjson updated "$updated" --argjson age "$age" \
			--argjson files "$files" --argjson attempt "$attempt" --arg err "$err" \
			--arg attribution "$GEOIP_ATTRIBUTION" --arg url "$GEOIP_ATTRIBUTION_URL" '
			{enabled: ($enabled == "on"), provider: $provider, files_provider: $have, dir: $dir, present: $present,
			 provider_changed: $stale, updated_epoch: $updated, age_days: $age, files: $files,
			 last_attempt_epoch: $attempt, last_error: $err, attribution: $attribution, attribution_url: $url}'
		return 0
	fi
	echo "geoip: $enabled, provider $provider, dir $dir"
	if [[ "$present" == true ]]; then
		echo "geoip: databases present, $age days old, from ${have_provider:-unknown}"
		[[ "$stale" == true ]] && echo "geoip: the files are from $have_provider but GEOIP_PROVIDER is $provider; run dpistack geoip update"
	else
		echo "geoip: no databases yet; run dpistack geoip update"
	fi
	[[ -n "$err" ]] && echo "geoip: the last update failed: $err"
	[[ "$provider" == dbip ]] && echo "$GEOIP_ATTRIBUTION ($GEOIP_ATTRIBUTION_URL)"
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
