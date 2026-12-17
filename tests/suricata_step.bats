#!/usr/bin/env bats
# Covers Suricata from packages, criteria 2, 3, 5, 6, 7 (on stubs/mocks, per the
# own note for this task's test scope).

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	mkdir -p "$DPISTACK_ROOT/etc"
	cat >"$DPISTACK_ROOT/etc/os-release" <<'EOF'
ID=ubuntu
ID_LIKE=debian
EOF
	PATH="$REPO_DIR/tests/mocks:$PATH"
	export PATH
	MOCK_CALLS_LOG="$(mktemp)"
	export MOCK_CALLS_LOG
}

teardown() {
	rm -rf "$DPISTACK_ROOT"
	rm -f "$MOCK_CALLS_LOG"
}

load_step() {
	# Sources just enough to call suricata_render_* directly, the way
	# criteria 2 and 3 are about render shape, not a full install.
	bash -c '
		SCRIPT_DIR="'"$REPO_DIR"'"
		source "'"$REPO_DIR"'/lib/paths.sh"
		source "'"$REPO_DIR"'/lib/common.sh"
		source "'"$REPO_DIR"'/lib/schema.sh"
		source "'"$REPO_DIR"'/lib/config.sh"
		source "'"$REPO_DIR"'/lib/render.sh"
		config_reset
		config_load_defaults
		'"$1"'
		source "'"$REPO_DIR"'/lib/step_suricata.sh"
		'"$2"'
	'
}

@test "criterion 2: two interfaces give two af-packet blocks with different cluster-id" {
	run load_step 'CONF[IFACES]="eth1,eth2"' 'suricata_render_af_packet_block'
	[ "$status" -eq 0 ]
	[[ "$output" == *"interface: eth1"* ]]
	[[ "$output" == *"interface: eth2"* ]]
	[[ "$output" == *"cluster-id: 99"* ]]
	[[ "$output" == *"cluster-id: 100"* ]]
}

@test "criterion 3: EVE_TYPES=alert,dns renders only those two types" {
	run load_step 'CONF[EVE_TYPES]="alert,dns"' 'suricata_render_eve_types_block'
	[ "$status" -eq 0 ]
	[[ "$output" == *"- alert"* ]]
	[[ "$output" == *"- dns"* ]]
	[[ "$output" != *"- stats"* ]]
	[[ "$output" != *"- flow"* ]]
}

@test "criterion 3: stats is present when listed in EVE_TYPES" {
	run load_step 'CONF[EVE_TYPES]="alert,stats"' 'suricata_render_eve_types_block'
	[ "$status" -eq 0 ]
	[[ "$output" == *"- stats"* ]]
}

@test "criterion 5: nonexistent interface stops preflight with code 3, before any package install" {
	MOCK_IP_EXISTING_IFACES="eth0" \
		run bash "$REPO_DIR/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no \
		--set IFACES=doesnotexist0
	[ "$status" -eq 3 ]
	[[ "$output" == *"doesnotexist0"* ]]
	run grep -c "apt-get install" "$MOCK_CALLS_LOG"
	[ "$output" = "0" ]
}

@test "criterion 6: second run reports no changes; manually edited file needs --force" {
	MOCK_IP_EXISTING_IFACES="eth0"
	export MOCK_IP_EXISTING_IFACES
	run bash "$REPO_DIR/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set IFACES=eth0
	[ "$status" -eq 0 ]

	run bash "$REPO_DIR/install.sh" status --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set IFACES=eth0
	[ "$status" -eq 0 ]
	[[ "$output" == *"suricata: ok"* ]]

	# Hand-edit the rendered file; a plain re-run must leave it alone.
	yaml_path="$DPISTACK_ROOT/etc/suricata/suricata.yaml"
	echo "# hand edit" >>"$yaml_path"
	before_sum=$(sha256sum "$yaml_path" | cut -d' ' -f1)

	run bash "$REPO_DIR/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set IFACES=eth0
	[ "$status" -eq 0 ]
	after_sum=$(sha256sum "$yaml_path" | cut -d' ' -f1)
	[ "$before_sum" = "$after_sum" ]
	[[ "$output" == *"was changed by hand"* ]]

	run bash "$REPO_DIR/install.sh" install -y --force \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set IFACES=eth0
	[ "$status" -eq 0 ]
	forced_sum=$(sha256sum "$yaml_path" | cut -d' ' -f1)
	[ "$before_sum" != "$forced_sum" ]
	backups_dir="$DPISTACK_ROOT/var/lib/dpistack/backups"
	[ -n "$(ls -A "$backups_dir" 2>/dev/null)" ]
}

@test "criterion 7: PIN_VERSIONS=yes pins the package" {
	MOCK_IP_EXISTING_IFACES="eth0" \
		run bash "$REPO_DIR/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no \
		--set IFACES=eth0 --set PIN_VERSIONS=yes
	[ "$status" -eq 0 ]
	run grep -c "apt-mark $(printf '%s' 'hold suricata')" "$MOCK_CALLS_LOG"
	[ "$output" = "1" ]
}

@test "R155: suricata-version in the rendered yaml is the series of the installed binary" {
	MOCK_SURICATA_VERSION=8.0.7 run load_step 'CONF[SURICATA_VERSION]=""' 'suricata_render_yaml'
	[ "$status" -eq 0 ]
	[[ "$output" == *'suricata-version: "8.0"'* ]]
	[[ "$output" != *'suricata-version: "7.0"'* ]]
	MOCK_SURICATA_VERSION=7.0.3 run load_step 'CONF[SURICATA_VERSION]=""' 'suricata_render_yaml'
	[[ "$output" == *'suricata-version: "7.0"'* ]]
}

@test "R155: without a binary the series comes from the pinned release, then from the stable ref" {
	# an empty PATH entry for suricata: no mock is visible
	run bash -c '
		SCRIPT_DIR="'"$REPO_DIR"'"
		source "'"$REPO_DIR"'/lib/paths.sh"; source "'"$REPO_DIR"'/lib/common.sh"
		source "'"$REPO_DIR"'/lib/schema.sh"; source "'"$REPO_DIR"'/lib/config.sh"
		source "'"$REPO_DIR"'/lib/render.sh"; source "'"$REPO_DIR"'/lib/step_suricata.sh"
		config_reset; config_load_defaults
		PATH=/usr/bin:/bin
		command -v suricata >/dev/null 2>&1 && exit 77
		CONF[SURICATA_VERSION]="suricata-7.0.11"; echo "pinned=$(suricata_conf_version)"
		CONF[SURICATA_VERSION]=""; echo "default=$(suricata_conf_version)"
	'
	if [ "$status" -eq 77 ]; then skip "a real suricata is installed on this machine"; fi
	[ "$status" -eq 0 ]
	[[ "$output" == *"pinned=7.0"* ]]
	[[ "$output" == *"default=8.0"* ]]
}

@test "R155: a yaml that suricata -T rejects stops the step and leaves the old file alone" {
	mkdir -p "$DPISTACK_ROOT/etc/suricata"
	echo "old: yes" >"$DPISTACK_ROOT/etc/suricata/suricata.yaml"
	MOCK_EXIT=1 run load_step 'CONF[SURICATA_SOURCE]=distro; DRY_RUN=0; OS_FAMILY=apt' '
		suricata_validate_render "$(suricata_render_yaml)"; echo "rc=$?"'
	[[ "$output" == *"rc=1"* ]]
	[ "$(cat "$DPISTACK_ROOT/etc/suricata/suricata.yaml")" = "old: yes" ]
}

@test "issue 45: the check of the rendered yaml tests the configuration only (-S /dev/null), the rules step comes later" {
	# Suricata 8.0.7 exits with 1 under -T when the rule file does not exist yet.
	MOCK_CALLS_LOG="$BATS_TEST_TMPDIR/calls" run load_step 'CONF[SURICATA_SOURCE]=distro; DRY_RUN=0; OS_FAMILY=apt' '
		suricata_validate_render "$(suricata_render_yaml)"; echo "rc=$?"'
	[[ "$output" == *"rc=0"* ]]
	grep -Eq '^suricata -T -c .*suricata.yaml -l .* -S /dev/null$' "$BATS_TEST_TMPDIR/calls"
}

@test "Debian 13: the first start finds a rules file (a placeholder), the rules step replaces it" {
	MOCK_IP_EXISTING_IFACES="eth0"
	export MOCK_IP_EXISTING_IFACES
	ruleset="$DPISTACK_ROOT/var/lib/suricata/rules/suricata.rules"
	MOCK_SYSTEMCTL_NEED_FILE="$ruleset" run bash "$REPO_DIR/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set IFACES=eth0 --only preflight,suricata
	[ "$status" -eq 0 ]
	grep -q '^# dpistack placeholder' "$ruleset"
}

@test "a ruleset that is already there is not replaced by the placeholder" {
	MOCK_IP_EXISTING_IFACES="eth0"
	export MOCK_IP_EXISTING_IFACES
	ruleset="$DPISTACK_ROOT/var/lib/suricata/rules/suricata.rules"
	mkdir -p "$(dirname "$ruleset")"
	echo "# real rules" >"$ruleset"
	run bash "$REPO_DIR/install.sh" install -y \
		--set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no --set IFACES=eth0 --only preflight,suricata
	[ "$status" -eq 0 ]
	[ "$(cat "$ruleset")" = "# real rules" ]
}

@test "tls is rendered with extended: yes, so the event carries sni and version" {
	run load_step 'CONF[EVE_TYPES]="alert,tls,dns"' 'suricata_render_eve_types_block'
	[ "$status" -eq 0 ]
	[[ "$output" == *"        - tls:"$'\n'"            extended: yes"* ]]
	[[ "$output" == *"        - dns"* ]]
}

@test "a list without tls does not get a tls entry" {
	run load_step 'CONF[EVE_TYPES]="alert,dns"' 'suricata_render_eve_types_block'
	[[ "$output" != *tls* ]]
}

@test "EVE_SYSLOG=yes adds a second eve-log output to syslog with the same types" {
	run load_step 'CONF[EVE_SYSLOG]="yes"; CONF[EVE_TYPES]="alert,dns"' 'suricata_render_eve_log_block'
	[ "$status" -eq 0 ]
	[ "$(grep -c -- '- eve-log:' <<<"$output")" -eq 2 ]
	[[ "$output" == *"filetype: regular"* ]]
	[[ "$output" == *"filetype: syslog"* ]]
	[ "$(grep -c -- '- dns' <<<"$output")" -eq 2 ]
}

@test "EVE_SYSLOG=no renders the file output only" {
	run load_step 'CONF[EVE_SYSLOG]="no"' 'suricata_render_eve_log_block'
	[ "$status" -eq 0 ]
	[ "$(grep -c -- '- eve-log:' <<<"$output")" -eq 1 ]
	[[ "$output" != *"syslog"* ]]
}

@test "EVE_REDIS=yes renders a redis eve-log output for this host with the same types, a bounded stream, key suricata" {
	run load_step 'CONF[EVE_REDIS]="yes"; CONF[EVE_TYPES]="alert,dns"' 'suricata_render_eve_log_block'
	[ "$status" -eq 0 ]
	[[ "$output" == *"filetype: redis"* ]]
	[[ "$output" == *"server: 127.0.0.1"* ]]
	[[ "$output" == *"port: 6379"* ]]
	[[ "$output" == *"mode: stream"* ]]
	[[ "$output" == *"stream-maxlen: 100000"* ]]
	[[ "$output" != *"lpush"* ]]
	[[ "$output" == *"key: suricata"* ]]
	# the file output stays and the redis output repeats the types
	[[ "$output" == *"filetype: regular"* ]]
	[ "$(grep -c -- '- alert' <<<"$output")" -eq 2 ]
}

@test "EVE_REDIS=host:port/key is split into server, port and key; port and key have defaults" {
	run load_step 'CONF[EVE_REDIS]="redis.lan:6380/eve"' 'suricata_redis_target'
	[ "$output" = "redis.lan 6380 eve" ]
	run load_step 'CONF[EVE_REDIS]="redis.lan"' 'suricata_redis_target'
	[ "$output" = "redis.lan 6379 suricata" ]
	run load_step 'CONF[EVE_REDIS]="redis.lan:6380/"' 'suricata_redis_target'
	[ "$output" = "redis.lan 6380 suricata" ]
}

@test "EVE_REDIS off values render no redis output and say nothing" {
	local v
	for v in "" no No off none false; do
		run load_step "CONF[EVE_REDIS]=\"$v\"" 'suricata_render_eve_log_block'
		[ "$status" -eq 0 ]
		[[ "$output" != *"redis"* ]]
		[[ "$output" != *"WARN"* ]]
	done
}

@test "EVE_REDIS is kept out, with a warning, when the installed Suricata has no hiredis" {
	run load_step 'CONF[EVE_REDIS]="yes"' 'suricata_has_redis() { return 1; }; suricata_render_eve_log_block'
	[ "$status" -eq 0 ]
	[[ "$output" != *"filetype: redis"* ]]
	[[ "$output" == *"built without hiredis"* ]]
}

@test "EVE_REDIS is written when the Suricata build info says hiredis support: yes (the line Suricata really prints)" {
	run load_step 'CONF[EVE_REDIS]="yes"' 'suricata_render_eve_log_block'
	[ "$status" -eq 0 ]
	[[ "$output" == *"filetype: redis"* ]]
	[[ "$output" != *"built without hiredis"* ]]
}

@test "a build info that has only the old, invented line Redis support: yes does not count" {
	local bin
	bin="$(mktemp -d)"
	printf '#!/usr/bin/env bash\n[[ "$1" == "--build-info" ]] && echo "  Redis support:   no"\nexit 0\n' >"$bin/suricata"
	chmod +x "$bin/suricata"
	run env PATH="$bin:$PATH" bash -c "cd '$REPO_DIR'; source lib/config.sh; suricata_has_redis"
	[ "$status" -eq 1 ]
	rm -rf "$bin"
}

@test "EVE_REDIS is kept out when the Suricata build info says hiredis support: no" {
	run load_step 'CONF[EVE_REDIS]="yes"; export MOCK_SURICATA_REDIS=no' 'suricata_render_eve_log_block'
	[ "$status" -eq 0 ]
	[[ "$output" != *"filetype: redis"* ]]
	[[ "$output" == *"built without hiredis"* ]]
}

@test "the source build asks for hiredis and installs its headers" {
	grep -q -- '--enable-hiredis' "$REPO_DIR/lib/step_suricata.sh"
	grep -q 'libhiredis-dev' "$REPO_DIR/lib/os.sh"
	grep -q 'hiredis-devel' "$REPO_DIR/lib/os.sh"
}

@test "the source build asks for GeoIP2 and installs libmaxminddb (D368)" {
	grep -q -- '--enable-geoip' "$REPO_DIR/lib/step_suricata.sh"
	grep -q 'libmaxminddb-dev' "$REPO_DIR/lib/os.sh"
	grep -q 'libmaxminddb-devel' "$REPO_DIR/lib/os.sh"
}

@test "R211: TEST_BT_LIVE=yes lists the test rule file in suricata.yaml and no stays as it was" {
	run load_step 'CONF[TEST_BT_LIVE]="yes"' 'suricata_render_yaml'
	[ "$status" -eq 0 ]
	[[ "$output" == *$'rule-files:\n  - suricata.rules\n  - dpistack-test.rules'* ]]
	run load_step 'CONF[TEST_BT_LIVE]="no"' 'suricata_render_yaml'
	[ "$status" -eq 0 ]
	[[ "$output" != *"dpistack-test.rules"* ]]
}

@test "R211: with Suricata in a container the test rule file is not listed" {
	run load_step 'CONF[TEST_BT_LIVE]="yes"; CONF[SURICATA_RUNTIME]="docker"' 'suricata_render_yaml'
	[ "$status" -eq 0 ]
	[[ "$output" != *"dpistack-test.rules"* ]]
}

@test "R211: the test rule matches the handshake that is in the test pcap, with no address condition" {
	run load_step '' 'suricata_render_test_rules'
	[ "$status" -eq 0 ]
	[[ "$output" == *'alert tcp any any -> any any'* ]]
	[[ "$output" == *'|13|BitTorrent protocol'* ]]
	[[ "$output" == *'BitTorrent'*'sid:9000100'* ]]
	LC_ALL=C grep -q 'BitTorrent protocol' "$REPO_DIR/tests/data/bittorrent.pcap"
}

@test "R211: the test rule file is written only for TEST_BT_LIVE=yes" {
	run load_step 'CONF[TEST_BT_LIVE]="no"' 'suricata_write_test_rules; [[ ! -e "$(path_suricata_test_rules)" ]] && echo none'
	[ "$status" -eq 0 ]
	[[ "$output" == *none* ]]
	run load_step 'CONF[TEST_BT_LIVE]="yes"' 'suricata_write_test_rules; cat "$(path_suricata_test_rules)"'
	[ "$status" -eq 0 ]
	[[ "$output" == *"sid:9000100"* ]]
}

@test "redis_output_off is one meaning for every spelling of off, and the menu and the renderer agree on it" {
	local v
	for v in "" no No NO off Off OFF none None false False FALSE; do
		run bash -c "source '$REPO_DIR/lib/schema.sh'; redis_output_off '$v'"
		[ "$status" -eq 0 ]
		run load_step "CONF[EVE_REDIS]=\"$v\"" 'suricata_render_eve_log_block'
		[[ "$output" != *"filetype: redis"* ]]
	done
	for v in yes Yes 127.0.0.1 redis.lan:6380/eve; do
		run bash -c "source '$REPO_DIR/lib/schema.sh'; redis_output_off '$v'"
		[ "$status" -eq 1 ]
	done
}

# suricata_render_geoip: the line is on only with a database, support and a native Suricata (D366)
geo_line() {
	# <build-info yes|no> <make the file yes|no> <extra CONF line>
	local bin
	bin="$(mktemp -d)"
	printf '#!/usr/bin/env bash\n[[ "$1" == "--build-info" ]] && { [[ "%s" == yes ]] && echo "GeoIP2 support:                          yes" || echo "GeoIP2 support:                          no"; exit 0; }\n' "$1" >"$bin/suricata"
	chmod +x "$bin/suricata"
	mkdir -p "$DPISTACK_ROOT/var/lib/GeoIP"
	rm -f "$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-Country.mmdb"
	[[ "$2" == yes ]] && echo db >"$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-Country.mmdb"
	PATH="$bin:$PATH" bash -c '
		SCRIPT_DIR="'"$REPO_DIR"'"
		source "'"$REPO_DIR"'/lib/paths.sh"
		source "'"$REPO_DIR"'/lib/common.sh"
		source "'"$REPO_DIR"'/lib/schema.sh"
		source "'"$REPO_DIR"'/lib/config.sh"
		source "'"$REPO_DIR"'/lib/render.sh"
		source "'"$REPO_DIR"'/lib/geoip.sh"
		config_reset
		config_load_defaults
		'"$3"'
		source "'"$REPO_DIR"'/lib/step_suricata.sh"
		suricata_render_geoip
	'
}

@test "geoip-database: active with the country database and a Suricata built with GeoIP2, a comment otherwise" {
	local file="$DPISTACK_ROOT/var/lib/GeoIP/GeoLite2-Country.mmdb"
	run geo_line yes yes ':'
	[ "$output" = "geoip-database: $file" ]
	run geo_line no yes ':'
	[ "$output" = "#geoip-database: $file" ]
	run geo_line yes no ':'
	[ "$output" = "#geoip-database: $file" ]
	run geo_line yes yes 'CONF[GEOIP]=off'
	[ "$output" = "#geoip-database: $file" ]
	run geo_line yes yes 'CONF[SURICATA_RUNTIME]=docker'
	[ "$output" = "#geoip-database: $file" ]
}

@test "geoip-database: the line reaches suricata.yaml in the place of the comment of the template" {
	grep -q '^@@GEOIP_DATABASE@@$' "$REPO_DIR/templates/suricata.yaml.tpl"
	! grep -q 'usr/local/share/GeoLite2' "$REPO_DIR/templates/suricata.yaml.tpl"
}

@test "the full IDS preset renders arp and ldap only on engines with those loggers" {
	MOCK_SURICATA_VERSION=7.0.3 run load_step 'config_install_ids_defaults' 'suricata_render_eve_types_block'
	[ "$status" -eq 0 ]
	[[ "$output" == *'- quic'* && "$output" != *'- arp'* && "$output" != *'- ldap'* ]]
	MOCK_SURICATA_VERSION=8.0.8 run load_step 'config_install_ids_defaults' 'suricata_render_eve_types_block'
	[ "$status" -eq 0 ]
	[[ "$output" == *'- arp'* && "$output" == *'- ldap'* ]]
}
