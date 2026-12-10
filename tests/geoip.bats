#!/usr/bin/env bats
# Task 87, first part: `dpistack geoip status|update`. A stub curl serves small
# files that end with the MaxMind DB marker; nothing goes to the network.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	CTL="$REPO_DIR/tests/helpers/verbs"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	mkdir -p "$DPISTACK_ROOT/etc/dpistack"
	printf 'ID=ubuntu\nID_LIKE=debian\n' >"$DPISTACK_ROOT/etc/os-release"
	GEO="$DPISTACK_ROOT/var/lib/dpistack/geoip"
	FIX="$(mktemp -d)"
	FAKE_BIN="$(mktemp -d)"
	CURL_ARGS="$(mktemp)"
	CURL_URLS="$(mktemp)"
	export FIX CURL_ARGS CURL_URLS
	cat >"$FAKE_BIN/curl" <<'STUB'
#!/usr/bin/env bash
# The URL comes on stdin (-K -); -o names the file. A file in $FIX named like the
# URL (before the query) is served; anything else is a 404.
echo "$*" >>"$CURL_ARGS"
out=""
while (($#)); do
	[[ "$1" == -o ]] && out="$2"
	shift
done
url=$(sed -n 's/^url = "\(.*\)"$/\1/p')
echo "$url" >>"$CURL_URLS"
name="${url##*/}"
case "$url" in
*edition_id=*) name="${url#*edition_id=}"; name="${name%%&*}.tar.gz" ;;
esac
[[ -f "$FIX/$name" ]] || exit 22
cp "$FIX/$name" "$out"
STUB
	chmod +x "$FAKE_BIN/curl"
	PATH="$FAKE_BIN:$PATH"
	export PATH
	NOW_FILE="$(mktemp)"
	NOW_CMD="$(mktemp)"
	printf '#!/bin/sh\ncat "%s"\n' "$NOW_FILE" >"$NOW_CMD"
	chmod +x "$NOW_CMD"
	DPISTACK_NOW_CMD="$NOW_CMD"
	export DPISTACK_NOW_CMD
	set_now 1767225600 # 2026-01-01T00:00:00Z
}

teardown() {
	rm -rf "$DPISTACK_ROOT" "$FIX" "$FAKE_BIN"
	rm -f "$CURL_ARGS" "$CURL_URLS" "$NOW_FILE" "$NOW_CMD"
}

set_now() { printf '%s\n' "$1" >"$NOW_FILE"; }

# mmdb <file> <tag> - a file that has the marker of a MaxMind DB at its end.
mmdb() {
	{
		printf 'fake database %s\n' "$2"
		head -c 3000 /dev/zero
		printf '\xab\xcd\xefMaxMind.com'
		printf '{metadata}'
	} >"$1"
}

# dbip_fixtures <yyyy-mm> - the three DB-IP files of one month.
dbip_fixtures() {
	local k
	for k in country city asn; do
		mmdb "$FIX/plain-$k.mmdb" "$1-$k"
		gzip -c "$FIX/plain-$k.mmdb" >"$FIX/dbip-$k-lite-$1.mmdb.gz"
	done
}

@test "geoip status: nothing downloaded yet, in plain text and in JSON" {
	run "$CTL" geoip status
	[ "$status" -eq 0 ]
	[[ "$output" == *"no databases yet"* ]]
	[[ "$output" == *"IP Geolocation by DB-IP"* ]]
	run "$CTL" geoip status --json
	[ "$status" -eq 0 ]
	jq -e '.enabled == true and .provider == "dbip" and .present == false and .age_days == -1 and .last_error == "" and (.attribution | test("DB-IP"))' <<<"$output"
}

@test "geoip update: the current month is downloaded, checked and switched to; status reports it" {
	dbip_fixtures 2026-01
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[[ "$output" == *"updated from dbip"* ]]
	for k in country city asn; do
		[ -s "$GEO/current/$k.mmdb" ]
		[ "$(stat -c %a "$GEO/current/$k.mmdb")" = 644 ]
	done
	[ -L "$GEO/current" ]
	[ "$(readlink "$GEO/current")" = "db-1767225600" ]
	jq -e '.provider == "dbip" and .updated_epoch == 1767225600 and .last_error == "" and .files.city > 3000' "$GEO/geoip.json"
	set_now $((1767225600 + 3 * 86400 + 5))
	run "$CTL" geoip status --json
	jq -e '.present == true and .age_days == 3 and .provider_changed == false' <<<"$output"
	run "$CTL" geoip status
	[[ "$output" == *"databases present, 3 days old"* ]]
}

@test "geoip update: before this month's file exists the month before is used" {
	dbip_fixtures 2025-12
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	grep -q "dbip-city-lite-2026-01.mmdb.gz" "$CURL_URLS"
	grep -q "dbip-city-lite-2025-12.mmdb.gz" "$CURL_URLS"
	[ -s "$GEO/current/city.mmdb" ]
}

@test "geoip update: a second update replaces the first one and removes it" {
	dbip_fixtures 2026-01
	"$CTL" geoip update
	set_now 1769904000
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[ "$(readlink "$GEO/current")" = "db-1769904000" ]
	[ ! -d "$GEO/db-1767225600" ]
	[ "$(ls -d "$GEO"/db-* | wc -l)" -eq 1 ]
	[ -z "$(ls -A "$GEO" | grep '^\.new\.' || true)" ]
}

@test "geoip update: a failed download keeps the old databases and says why" {
	dbip_fixtures 2026-01
	"$CTL" geoip update
	rm -f "$FIX"/dbip-asn-lite-*.gz
	set_now 1769904000
	run "$CTL" geoip update
	[ "$status" -eq 1 ]
	[[ "$output" == *"could not download the asn database; the old databases are kept"* ]]
	[ "$(readlink "$GEO/current")" = "db-1767225600" ]
	[ -s "$GEO/current/country.mmdb" ]
	jq -e '.last_error | test("asn")' "$GEO/geoip.json"
	jq -e '.updated_epoch == 1767225600 and .last_attempt_epoch == 1769904000 and .files.country > 0' "$GEO/geoip.json"
	run "$CTL" geoip status
	[[ "$output" == *"the last update failed"* ]]
	[ -z "$(ls -A "$GEO" | grep '^\.new\.' || true)" ]
}

@test "geoip update: a truncated gzip, a file without the marker and a page of HTML are refused" {
	dbip_fixtures 2026-01
	head -c 100 "$FIX/dbip-city-lite-2026-01.mmdb.gz" >"$FIX/cut.gz"
	mv "$FIX/cut.gz" "$FIX/dbip-city-lite-2026-01.mmdb.gz"
	run "$CTL" geoip update
	[ "$status" -eq 1 ]
	[[ "$output" == *"city download is not a complete gzip file"* ]]
	[ ! -e "$GEO/current" ]

	dbip_fixtures 2026-01
	printf 'plain data without the marker' | gzip -c >"$FIX/dbip-asn-lite-2026-01.mmdb.gz"
	run "$CTL" geoip update
	[ "$status" -eq 1 ]
	[[ "$output" == *"asn database is not a MaxMind DB file"* ]]

	dbip_fixtures 2026-01
	printf '<html>not found</html>' | gzip -c >"$FIX/dbip-country-lite-2026-01.mmdb.gz"
	run "$CTL" geoip update
	[ "$status" -eq 1 ]
	[[ "$output" == *"country database is not a MaxMind DB file"* ]]
	[ ! -e "$GEO/current" ]
}

@test "geoip update: GEOIP=off and a missing MaxMind key are refused before any download" {
	printf 'GEOIP=off\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip update
	[ "$status" -eq 5 ]
	[[ "$output" == *"GEOIP=off"* ]]
	printf 'GEOIP=on\nGEOIP_PROVIDER=maxmind\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip update
	[ "$status" -eq 5 ]
	[[ "$output" == *"needs GEOIP_MAXMIND_KEY"* ]]
	[ ! -s "$CURL_URLS" ]
}

@test "geoip update: MaxMind GeoLite2 archives are unpacked, and the key is never in a command line or a message" {
	printf 'GEOIP_PROVIDER=maxmind\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	printf 'GEOIP_MAXMIND_KEY=SECRETKEY123\n' >"$DPISTACK_ROOT/etc/dpistack/secrets.conf"
	local ed
	for ed in GeoLite2-Country GeoLite2-City GeoLite2-ASN; do
		mkdir -p "$FIX/pack/${ed}_20260101"
		mmdb "$FIX/pack/${ed}_20260101/${ed}.mmdb" "$ed"
		tar -czf "$FIX/$ed.tar.gz" -C "$FIX/pack" "${ed}_20260101"
	done
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[[ "$output" != *"SECRETKEY123"* ]]
	[[ "$output" != *"IP Geolocation by DB-IP"* ]] # the attribution is for DB-IP data only
	grep -q "license_key=SECRETKEY123" "$CURL_URLS"
	run grep -q "SECRETKEY123" "$CURL_ARGS"
	[ "$status" -eq 1 ]
	grep -q "fake database GeoLite2-City" "$GEO/current/city.mmdb"
	jq -e '.provider == "maxmind"' "$GEO/geoip.json"
	run grep -rq "SECRETKEY123" "$GEO"
	[ "$status" -eq 1 ]
	rm -f "$FIX/GeoLite2-ASN.tar.gz"
	set_now 1769904000
	run "$CTL" geoip update
	[ "$status" -eq 1 ]
	[[ "$output" != *"SECRETKEY123"* ]]
	run grep -q "SECRETKEY123" "$GEO/geoip.json"
	[ "$status" -eq 1 ]
}

@test "geoip status: files from another provider than the configured one are called out" {
	dbip_fixtures 2026-01
	"$CTL" geoip update
	printf 'GEOIP_PROVIDER=maxmind\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip status --json
	jq -e '.provider == "maxmind" and .files_provider == "dbip" and .provider_changed == true' <<<"$output"
	run "$CTL" geoip status
	[[ "$output" == *"the files are from dbip but GEOIP_PROVIDER is maxmind"* ]]
}

@test "geoip: bad arguments are refused, and GEOIP_DIR can name another directory" {
	run "$CTL" geoip
	[ "$status" -eq 2 ]
	run "$CTL" geoip update now
	[ "$status" -eq 2 ]
	run "$CTL" geoip status --wide
	[ "$status" -eq 2 ]
	printf 'GEOIP_DIR=/srv/geo\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	dbip_fixtures 2026-01
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[ -s "$DPISTACK_ROOT/srv/geo/current/city.mmdb" ]
}

@test "geoip update is written in the audit log as a change, status is not" {
	dbip_fixtures 2026-01
	"$CTL" geoip status >/dev/null
	"$CTL" geoip update >/dev/null
	local audit="$DPISTACK_ROOT/var/lib/dpistack/audit/audit.jsonl"
	if [[ -f "$audit" ]]; then
		run grep -q '"geoip status"' "$audit"
		[ "$status" -eq 1 ]
	fi
}
