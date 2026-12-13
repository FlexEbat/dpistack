#!/usr/bin/env bats
# The geoip step (task 87, second part): the databases are fetched by
# themselves when they are missing, and a timer renews them. A stub curl serves
# small files that end with the MaxMind DB marker; nothing goes to the network.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	mkdir -p "$DPISTACK_ROOT/etc"
	printf 'ID=ubuntu\nID_LIKE=debian\n' >"$DPISTACK_ROOT/etc/os-release"
	FIX="$(mktemp -d)"
	FAKE_BIN="$(mktemp -d)"
	CURL_URLS="$(mktemp)"
	export FIX CURL_URLS
	cat >"$FAKE_BIN/curl" <<'STUB'
#!/usr/bin/env bash
# Serves $FIX/<file name of the URL>; anything else is a 404. Calls for hosts
# other than the databases' go to the ordinary mock.
out=""
args=("$@")
while (($#)); do
	[[ "$1" == -o ]] && out="$2"
	shift
done
if [[ " ${args[*]} " == *" -K - "* ]]; then
	url=$(sed -n 's/^url = "\(.*\)"$/\1/p')
	echo "$url" >>"$CURL_URLS"
	name="${url##*/}"
	[[ -f "$FIX/$name" ]] || exit 22
	cp "$FIX/$name" "$out"
	exit 0
fi
exec "$MOCKS/curl" "${args[@]}"
STUB
	chmod +x "$FAKE_BIN/curl"
	MOCKS="$REPO_DIR/tests/mocks"
	export MOCKS
	PATH="$FAKE_BIN:$REPO_DIR/tests/mocks:$PATH"
	export PATH
	MOCK_IP_EXISTING_IFACES="enp2s0"
	export MOCK_IP_EXISTING_IFACES
	MOCK_CALLS_LOG="$(mktemp)"
	export MOCK_CALLS_LOG
	GEO="$DPISTACK_ROOT/var/lib/dpistack/geoip"
	TIMER="$DPISTACK_ROOT/etc/systemd/system/dpistack-geoip.timer"
	SERVICE="$DPISTACK_ROOT/etc/systemd/system/dpistack-geoip.service"
	# DB-IP files for the month the installer runs in and the one before it
	local k ym prev
	ym=$(date -u +%Y-%m)
	prev=$(date -u -d "$(date -u +%Y-%m-01) -1 month" +%Y-%m)
	for k in country city asn; do
		{
			printf 'fake database %s\n' "$k"
			head -c 3000 /dev/zero
			printf '\xab\xcd\xefMaxMind.com{metadata}'
		} | gzip -c >"$FIX/dbip-$k-lite-$ym.mmdb.gz"
		cp "$FIX/dbip-$k-lite-$ym.mmdb.gz" "$FIX/dbip-$k-lite-$prev.mmdb.gz"
	done
}

teardown() {
	rm -rf "$DPISTACK_ROOT" "$FIX" "$FAKE_BIN"
	rm -f "$CURL_URLS" "$MOCK_CALLS_LOG"
}

install_base() {
	bash "$REPO_DIR/install.sh" install -y --set SURICATA_SOURCE=oisf \
		--set NDPI_ENABLE=no --set TEST_ON_INSTALL=no "$@"
}

@test "install downloads the databases by itself and starts the timer, with nothing entered" {
	run install_base
	[ "$status" -eq 0 ]
	for k in country city asn; do [ -s "$GEO/current/$k.mmdb" ]; done
	jq -e '.sources == {"country":"dbip","city":"dbip","asn":"dbip"} and .last_error == ""' "$GEO/geoip.json"
	grep -qx "OnCalendar=weekly" "$TIMER"
	grep -qx "Persistent=true" "$TIMER"
	grep -qx "RandomizedDelaySec=3600" "$TIMER"
	grep -q "^ExecStart=$DPISTACK_ROOT/usr/local/sbin/dpistack geoip update$" "$SERVICE"
	grep -q "^ConditionPathExists=$DPISTACK_ROOT/usr/local/lib/dpistack/installer/lib/paths.sh$" "$SERVICE"
	grep -q "enable --now dpistack-geoip.timer" "$MOCK_CALLS_LOG"
}

@test "a second install changes nothing and downloads nothing" {
	install_base
	: >"$CURL_URLS"
	run install_base
	[ "$status" -eq 0 ]
	[ ! -s "$CURL_URLS" ]
	[ "$(ls -d "$GEO"/db-* | wc -l)" -eq 1 ]
}

@test "a changed source or calendar is applied by reconfigure: the other database is fetched and the timer rewritten" {
	install_base
	mkdir -p "$FIX"
	{
		printf 'fake database open-asn\n'
		head -c 3000 /dev/zero
		printf '\xab\xcd\xefMaxMind.com{metadata}'
	} >"$FIX/iptoasn-asn.mmdb"
	run bash "$REPO_DIR/install.sh" reconfigure -y --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no \
		--set GEOIP_ASN_SOURCE=open --set GEOIP_UPDATE_CALENDAR=daily
	[ "$status" -eq 0 ]
	jq -e '.sources.asn == "open" and .sources.country == "dbip"' "$GEO/geoip.json"
	grep -q "fake database open-asn" "$GEO/current/asn.mmdb"
	grep -qx "OnCalendar=daily" "$TIMER"
}

@test "GEOIP_UPDATE=off writes no timer but the databases are still fetched once" {
	run install_base --set GEOIP_UPDATE=off
	[ "$status" -eq 0 ]
	[ ! -e "$TIMER" ]
	[ ! -e "$SERVICE" ]
	[ -s "$GEO/current/city.mmdb" ]
}

@test "GEOIP=off fetches nothing, writes no timer and removes one that was there" {
	install_base
	[ -f "$TIMER" ]
	: >"$CURL_URLS"
	run bash "$REPO_DIR/install.sh" reconfigure -y --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set GEOIP=off
	[ "$status" -eq 0 ]
	[ ! -e "$TIMER" ]
	[ ! -e "$SERVICE" ]
	[ ! -s "$CURL_URLS" ]
	[ -s "$GEO/current/city.mmdb" ] # what was downloaded is left for the user to delete
}

@test "a host that is offline still installs, with a warning, and the timer is there to try again" {
	rm -f "$FIX"/dbip-*
	run install_base
	[ "$status" -eq 0 ]
	[[ "$output" == *"GeoIP databases could not be downloaded now"* ]]
	[ ! -e "$GEO/current" ]
	[ -f "$TIMER" ]
	jq -e '.last_error | test("could not download")' "$GEO/geoip.json"
}

@test "a dry run shows the command and writes nothing" {
	run bash "$REPO_DIR/install.sh" install -y --dry-run --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no
	[ "$status" -eq 0 ]
	[ ! -e "$GEO" ]
	[ ! -s "$CURL_URLS" ]
	[ ! -e "$TIMER" ]
}

@test "the plan names the sources, the directory and the timer" {
	run bash "$REPO_DIR/install.sh" install -y --dry-run --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set GEOIP_ASN_SOURCE=open
	[ "$status" -eq 0 ]
	[[ "$output" == *"geoip: databases country=dbip city=dbip asn=open"* ]]
	[[ "$output" == *"geoip: timer dpistack-geoip.timer, OnCalendar=weekly"* ]]
}

@test "step apply: databases that were downloaded before the files were published are published without a download" {
	install_base
	[ -s "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-City.mmdb" ]
	rm -rf "$DPISTACK_ROOT/var/lib/GeoIP" "$GEO/published.list"
	: >"$CURL_URLS"
	run install_base
	[ "$status" -eq 0 ]
	[ -s "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-Country.mmdb" ]
	[ -s "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-City.mmdb" ]
	[ -s "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-ASN.mmdb" ]
	[ ! -s "$CURL_URLS" ]
}
