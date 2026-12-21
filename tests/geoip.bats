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
	[[ "$output" == *"country: not downloaded (configured: dbip)"* ]]
	run "$CTL" geoip status --json
	[ "$status" -eq 0 ]
	jq -e '.enabled == true and .present == false and .complete == false and .age_days == -1 and .last_error == "" and .configured.city == "dbip"' <<<"$output"
}

@test "geoip update: with nothing entered the current month is downloaded, checked and switched to" {
	dbip_fixtures 2026-01
	# The timer calls the installed entry point without the panel helper.
	run bash "$REPO_DIR/install.sh" geoip update
	[ "$status" -eq 0 ]
	[[ "$output" == *"country: dbip, city: dbip, asn: dbip"* ]]
	[[ "$output" == *"IP Geolocation by DB-IP"* ]]
	for k in country city asn; do
		[ -s "$GEO/current/$k.mmdb" ]
		[ "$(stat -c %a "$GEO/current/$k.mmdb")" = 644 ]
	done
	[ -L "$GEO/current" ]
	[ "$(readlink "$GEO/current")" = "db-1767225600" ]
	jq -e '.updated_epoch == 1767225600 and .last_error == "" and .files.city > 3000 and .sources.asn == "dbip"' "$GEO/geoip.json"
	set_now $((1767225600 + 3 * 86400 + 5))
	run "$CTL" geoip status --json
	jq -e '.present == true and .complete == true and .age_days == 3 and .sources_changed == false and (.attributions | length) == 1' <<<"$output"
	run "$CTL" geoip status
	[[ "$output" == *"country: dbip, "* ]]
	[[ "$output" == *"3 days old"* ]]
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
	jq -e '.updated_epoch == 1767225600 and .last_attempt_epoch == 1769904000 and .files.country > 0 and .sources.country == "dbip"' "$GEO/geoip.json"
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

@test "geoip update: the open set (IPtoASN, public domain) is plain .mmdb files and needs no key" {
	printf 'GEOIP_COUNTRY_SOURCE=open\nGEOIP_ASN_SOURCE=open\nGEOIP_CITY_SOURCE=off\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	mmdb "$FIX/iptoasn-country.mmdb" open-country
	mmdb "$FIX/iptoasn-asn.mmdb" open-asn
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[[ "$output" == *"country: open, asn: open"* ]]
	[[ "$output" != *"DB-IP"* ]] # public domain, nothing to credit
	grep -q "fake database open-asn" "$GEO/current/asn.mmdb"
	[ ! -e "$GEO/current/city.mmdb" ]
	run "$CTL" geoip status --json
	jq -e '.present == true and .complete == true and (.attributions | length) == 0 and .configured.city == "off" and (.files | has("city") | not)' <<<"$output"
	run "$CTL" geoip status
	[[ "$output" == *"city: off"* ]]
}

@test "geoip update: sources can be mixed, one per kind" {
	printf 'GEOIP_COUNTRY_SOURCE=open\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	mmdb "$FIX/iptoasn-country.mmdb" open-country
	dbip_fixtures 2026-01
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	jq -e '.sources == {"country":"open","city":"dbip","asn":"dbip"}' "$GEO/geoip.json"
	grep -q "fake database open-country" "$GEO/current/country.mmdb"
	grep -q "fake database 2026-01-city" "$GEO/current/city.mmdb"
	[[ "$output" == *"IP Geolocation by DB-IP"* ]]
}

@test "geoip update: a database of your own, as .mmdb, .mmdb.gz or .tar.gz, can be connected" {
	{
		printf 'GEOIP_COUNTRY_SOURCE=custom\nGEOIP_CITY_SOURCE=custom\nGEOIP_ASN_SOURCE=custom\n'
		printf 'GEOIP_CUSTOM_URLS=country=https://example.org/geo/mine-country.mmdb,city=https://example.org/mine-city.mmdb.gz,asn=https://example.org/pack/mine-asn.tar.gz\n'
	} >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	mmdb "$FIX/mine-country.mmdb" my-country
	mmdb "$FIX/plain-city.mmdb" my-city
	gzip -c "$FIX/plain-city.mmdb" >"$FIX/mine-city.mmdb.gz"
	mkdir -p "$FIX/pack/some-dir"
	mmdb "$FIX/pack/some-dir/whatever.mmdb" my-asn
	echo "readme" >"$FIX/pack/some-dir/README.txt"
	tar -czf "$FIX/mine-asn.tar.gz" -C "$FIX/pack" some-dir
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[[ "$output" == *"country: custom, city: custom, asn: custom"* ]]
	[[ "$output" != *"DB-IP"* ]]
	grep -q "fake database my-country" "$GEO/current/country.mmdb"
	grep -q "fake database my-city" "$GEO/current/city.mmdb"
	grep -q "fake database my-asn" "$GEO/current/asn.mmdb"
}

@test "geoip update: a custom source without an address, and a source that has no such database, are refused before any download" {
	printf 'GEOIP_CITY_SOURCE=custom\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip update
	[ "$status" -eq 5 ]
	[[ "$output" == *"city source is custom but GEOIP_CUSTOM_URLS has no city address"* ]]
	printf 'GEOIP_CITY_SOURCE=open\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip update
	[ "$status" -eq 5 ]
	[[ "$output" == *"source open has no city database"* ]]
	printf 'GEOIP_COUNTRY_SOURCE=off\nGEOIP_CITY_SOURCE=off\nGEOIP_ASN_SOURCE=off\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip update
	[ "$status" -eq 5 ]
	[[ "$output" == *"every source is off"* ]]
	[ ! -s "$CURL_URLS" ]
}

@test "geoip update: GEOIP=off and a missing MaxMind key are refused before any download" {
	printf 'GEOIP=off\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip update
	[ "$status" -eq 5 ]
	[[ "$output" == *"GEOIP=off"* ]]
	printf 'GEOIP=on\nGEOIP_CITY_SOURCE=maxmind\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip update
	[ "$status" -eq 5 ]
	[[ "$output" == *"needs GEOIP_MAXMIND_KEY"* ]]
	[[ "$output" == *"dbip needs no key"* ]]
	[ ! -s "$CURL_URLS" ]
}

@test "geoip update: MaxMind GeoLite2 archives are unpacked, and the key is never in a command line or a message" {
	printf 'GEOIP_COUNTRY_SOURCE=maxmind\nGEOIP_CITY_SOURCE=maxmind\nGEOIP_ASN_SOURCE=maxmind\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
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
	[[ "$output" == *"GeoLite2 data created by MaxMind"* ]]
	[[ "$output" != *"DB-IP"* ]]
	grep -q "license_key=SECRETKEY123" "$CURL_URLS"
	run grep -q "SECRETKEY123" "$CURL_ARGS"
	[ "$status" -eq 1 ]
	grep -q "fake database GeoLite2-City" "$GEO/current/city.mmdb"
	jq -e '.sources.city == "maxmind"' "$GEO/geoip.json"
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

@test "geoip status: sources changed after the last update are called out" {
	dbip_fixtures 2026-01
	"$CTL" geoip update
	printf 'GEOIP_COUNTRY_SOURCE=open\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	run "$CTL" geoip status --json
	jq -e '.configured.country == "open" and .sources.country == "dbip" and .sources_changed == true' <<<"$output"
	run "$CTL" geoip status
	[[ "$output" == *"the sources were changed after the last update"* ]]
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

# --- the files for ntopng and Suricata (D366) ---

SHARE_NAMES="GeoLite2-Country GeoLite2-City GeoLite2-ASN"

@test "geoip update: the files are published as GeoLite2-*.mmdb where ntopng and Suricata look, one copy on disk" {
	dbip_fixtures 2026-01
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	local share="$DPISTACK_ROOT/var/lib/GeoIP" n
	for n in $SHARE_NAMES; do
		[ -s "$share/$n.mmdb" ]
		[ "$(stat -c %a "$share/$n.mmdb")" = 644 ]
	done
	# a hard link: the same file as the set that is in use
	[ "$(stat -c %i "$share/GeoLite2-City.mmdb")" = "$(stat -c %i "$GEO/current/city.mmdb")" ]
	[ "$(wc -l <"$GEO/published.list")" -eq 3 ]
	# the next update replaces them and the old set can go
	set_now $((1767225600 + 86400))
	dbip_fixtures 2026-01
	printf 'newer' >>"$FIX/plain-city.mmdb"
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[ ! -e "$GEO/db-1767225600" ]
	[ "$(stat -c %i "$share/GeoLite2-City.mmdb")" = "$(stat -c %i "$GEO/current/city.mmdb")" ]
	[ -s "$share/GeoLite2-ASN.mmdb" ]
}

@test "geoip update: a file of that name that is not ours is left as it is, and the others are published" {
	dbip_fixtures 2026-01
	mkdir -p "$DPISTACK_ROOT/var/lib/GeoIP"
	printf 'from a package' >"$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-City.mmdb"
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[[ "$output" == *"GeoLite2-City.mmdb is not ours and is left as it is"* ]]
	[ "$(cat "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-City.mmdb")" = "from a package" ]
	[ -s "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-Country.mmdb" ]
	run "$CTL" geoip update
	[ "$(cat "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-City.mmdb")" = "from a package" ]
	! grep -q City "$GEO/published.list"
}

@test "geoip update: a kind that is switched off loses the file this verb published, and only that one" {
	dbip_fixtures 2026-01
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	printf 'GEOIP_CITY_SOURCE=off\n' >"$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	set_now $((1767225600 + 86400))
	run "$CTL" geoip update
	[ "$status" -eq 0 ]
	[ ! -e "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-City.mmdb" ]
	[ -s "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-Country.mmdb" ]
	[ -s "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-ASN.mmdb" ]
	! grep -q City "$GEO/published.list"
}

@test "geoip update: a failed download publishes nothing new" {
	dbip_fixtures 2026-01
	"$CTL" geoip update
	local before
	before=$(stat -c %i "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-Country.mmdb")
	rm -f "$FIX"/dbip-asn-lite-*
	set_now $((1767225600 + 86400))
	run "$CTL" geoip update
	[ "$status" -ne 0 ]
	[ "$(stat -c %i "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-Country.mmdb")" = "$before" ]
}
