#!/usr/bin/env bash
# Suricata IDS: package install from distro/oisf, suricata.yaml and
# logrotate rendering, systemd unit (Suricata from packages). Source builds
# and nDPI are schema.sh "not supported yet" until building from source is added.

SURICATA_PACKAGE="suricata"
SURICATA_UNIT="suricata.service"
SURICATA_RULES_PLACEHOLDER="# dpistack placeholder: the rules step replaces this file (suricata-update)"

suricata_home_net_value() {
	local v="${CONF[HOME_NET]:-}"
	if [[ -z "$v" || "$v" == "auto" ]]; then
		echo '[192.168.0.0/16,10.0.0.0/8,172.16.0.0/12]'
	else
		echo "$v"
	fi
}

suricata_render_af_packet_block() {
	local ifaces="${CONF[IFACES]:-}"
	[[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == bridge ]] && ifaces="$CAPTURE_BRIDGE"
	[[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == tunnel ]] && ifaces="$CAPTURE_TUNNEL"
	local bpf="${CONF[BPF_FILTER]:-}"
	local iface cluster_id=99 idx=0
	local -a all=()
	IFS=',' read -ra all <<<"$ifaces"
	# IPS over af-packet: interfaces are bridged in pairs (0<->1, 2<->3)
	# and every packet is forwarded to the peer unless a rule drops it.
	local ips_pairs=0
	[[ "${CONF[SURICATA_MODE]:-ids}" == "ips" && "${CONF[IPS_METHOD]:-nfq}" == "afpacket" ]] && ips_pairs=1
	local threads="${CONF[CAPTURE_THREADS]:-auto}" tpacket="${CONF[CAPTURE_TPACKET]:-auto}"
	local ring="${CONF[CAPTURE_RING_SIZE]:-0}" block="${CONF[CAPTURE_BLOCK_SIZE]:-0}"
	# copy-mode ips cannot use tpacket-v3 (Suricata switches it off with a warning)
	((ips_pairs)) && tpacket=v2
	local IFS=','
	for iface in $ifaces; do
		[[ -z "$iface" ]] && continue
		echo "  - interface: ${iface}"
		echo "    cluster-id: ${cluster_id}"
		echo "    cluster-type: cluster_flow"
		echo "    defrag: yes"
		if ((ips_pairs)); then
			echo "    copy-mode: ips"
			echo "    copy-iface: ${all[$((idx ^ 1))]}"
		fi
		idx=$((idx + 1))
		[[ -n "$bpf" ]] && echo "    bpf-filter: \"${bpf}\""
		[[ "$threads" != "auto" ]] && echo "    threads: ${threads}"
		case "$tpacket" in
		v2) echo "    tpacket-v3: no" ;;
		v3) echo "    tpacket-v3: yes" ;;
		esac
		((ring > 0)) && echo "    ring-size: ${ring}"
		((block > 0)) && [[ "$tpacket" != "v2" ]] && echo "    block-size: ${block}"
		cluster_id=$((cluster_id + 1))
	done
	echo "  - interface: default"
}

suricata_render_eve_types_block() {
	local types="${CONF[EVE_TYPES]:-alert,flow}"
	local t series
	series=$(suricata_conf_version)
	local IFS=','
	echo "      types:"
	for t in $types; do
		[[ -z "$t" ]] && continue
		# Series 7 rejects these modules. Keep the saved list so they
		# become active when the installation moves to Suricata 8.
		if [[ "$series" == 7.* && ("$t" == arp || "$t" == ldap) ]]; then
			continue
		fi
		if [[ "$t" == alert && "${CONF[EVE_ALERT_PAYLOAD]:-no}" == yes ]]; then
			echo "        - alert:"
			echo "            payload-printable: yes"
			continue
		fi
		if [[ "$t" == tls ]]; then
			# A bare "- tls" makes Suricata 8.0.8 log only the certificate: no sni,
			# no version, no ja3 (seen on a real host, replaying one capture: empty
			# with it, "sni":"example.com" with extended: yes). The HTTPS self-test
			# and every dashboard that reads the server name need those fields.
			echo "        - tls:"
			echo "            extended: yes"
			continue
		fi
		echo "        - ${t}"
	done
}

suricata_render_plugins_block() {
	if [[ "${CONF[NDPI_ENABLE]:-no}" == "yes" ]]; then
		echo "  - $(path_suricata_ndpi_plugin)"
	fi
}

# suricata_redis_target is in lib/config.sh: the watchdog reads it too.

# suricata_has_redis is in lib/config.sh: the watchdog reads it too.

# suricata_render_redis_output - a second eve-log output with the same types:
# the events go to Redis as well, the file stays (EveBox and the panel read
# it). A Suricata without hiredis gets a warning and no block: it would stop
# at the first start on "filetype: redis".
suricata_render_redis_output() {
	local target host port key
	target=$(suricata_redis_target) || return 0
	read -r host port key <<<"$target"
	if ! suricata_has_redis; then
		log "WARN" "EVE_REDIS=${CONF[EVE_REDIS]} is not used: this Suricata was built without hiredis (use SURICATA_SOURCE=source, or a package built with Redis support)"
		return 0
	fi
	echo "  - eve-log:"
	echo "      enabled: yes"
	echo "      filetype: redis"
	echo "      redis:"
	echo "        server: $host"
	echo "        port: $port"
	echo "        async: no"
	echo "        mode: stream"
	echo "        stream-maxlen: ${CONF[EVE_REDIS_MAXLEN]:-100000}"
	echo "        stream-trim-exact: no"
	echo "        key: $key"
	suricata_render_eve_types_block
}

suricata_render_eve_log_block() {
	echo "  - eve-log:"
	echo "      enabled: yes"
	echo "      filetype: regular"
	echo "      filename: eve.json"
	echo "      filemode: 0640"
	echo "      pcap-file: false"
	echo "      community-id: false"
	echo "      community-id-seed: 0"
	echo "      xff:"
	echo "        enabled: no"
	echo "        mode: extra-data"
	echo "        deployment: reverse"
	echo "        header: X-Forwarded-For"
	suricata_render_eve_types_block
	# EVE_SYSLOG=yes: the same events go to syslog as well (a second eve-log
	# output; the file stays, EveBox and the panel read it).
	if [[ "${CONF[EVE_SYSLOG]:-no}" == "yes" ]]; then
		echo "  - eve-log:"
		echo "      enabled: yes"
		echo "      filetype: syslog"
		echo "      identity: \"suricata\""
		echo "      facility: local5"
		echo "      level: Info"
		suricata_render_eve_types_block
	fi
	suricata_render_redis_output
}

# suricata_series <X.Y.Z[-suffix]> -> "X.Y"
suricata_series() {
	local v="${1#suricata-}"
	[[ "$v" =~ ^([0-9]+)\.([0-9]+) ]] || return 1
	echo "${BASH_REMATCH[1]}.${BASH_REMATCH[2]}"
}

# suricata_conf_version - the value of "suricata-version" in suricata.yaml:
# the X.Y series of the Suricata that will read the file. The installed
# binary wins (it is the one that parses the file, whatever the source
# was); before the first install it is the series of the release the
# source build will produce. The yaml is then checked with `suricata -T`.
suricata_conf_version() {
	local out series
	if command -v suricata >/dev/null 2>&1; then
		out=$(suricata -V 2>/dev/null | sed -n 's/^This is Suricata version \([^ ]*\).*/\1/p')
		if series=$(suricata_series "$out"); then
			echo "$series"
			return 0
		fi
	fi
	if [[ -n "${CONF[SURICATA_VERSION]:-}" ]] && series=$(suricata_series "${CONF[SURICATA_VERSION]}"); then
		echo "$series"
		return 0
	fi
	suricata_series "$SURICATA_STABLE_REF"
}

# suricata_cpu_affinity - yes when CAPTURE_CPUS pins the worker threads.
suricata_cpu_affinity() {
	[[ -n "${CONF[CAPTURE_CPUS]:-}" ]] && echo yes || echo no
}

# suricata_worker_cpu_set - the inside of the worker-cpu-set list: each part
# of CAPTURE_CPUS (a number or a range) quoted, "all" without the key.
suricata_worker_cpu_set() {
	local list="${CONF[CAPTURE_CPUS]:-}" part out=""
	local -a parts=()
	[[ -n "$list" ]] || {
		echo '"all"'
		return 0
	}
	IFS=',' read -ra parts <<<"$list"
	for part in "${parts[@]}"; do
		out+="${out:+, }\"${part}\""
	done
	echo "$out"
}

# suricata_render_geoip - the line `geoip-database`. It is on only when the
# country database has been published, the lookup is on, Suricata runs on the
# host and was built with GeoIP2; otherwise the line stays a comment, as
# Suricata ships it (D366).
suricata_render_geoip() {
	local file
	file="$(path_geoip_share_dir)/GeoLite2-Country.mmdb"
	if [[ "$(geoip_conf GEOIP on)" == on && "${CONF[SURICATA_RUNTIME]:-native}" != docker && -s "$file" ]] && geoip_suricata_has_support; then
		echo "geoip-database: $file"
	else
		echo "#geoip-database: $file"
	fi
}

# suricata_render_yaml -> full suricata.yaml on stdout
suricata_render_yaml() {
	local enabled=no conditional=all
	if [[ "${CONF[PCAP_MODE]:-off}" != off ]]; then
		enabled=yes
		conditional="${CONF[PCAP_MODE]}"
	fi
	render_template "$SCRIPT_DIR/templates/suricata.yaml.tpl" \
		"SURICATA_CONF_VERSION=$(suricata_conf_version)" \
		"HOME_NET=$(suricata_home_net_value)" \
		"STATS_INTERVAL=${CONF[STATS_INTERVAL_SEC]:-30}" \
		"RING_ENABLED=$enabled" "RING_CONDITIONAL=$conditional" \
		"RING_SIZE=$(store_quantity size "${CONF[PCAP_RING_SIZE]:-64MiB}" bytes)" "RING_FILES=${CONF[PCAP_RING_FILES]:-16}" \
		"EVE_LOG_BLOCK=$(suricata_render_eve_log_block)" \
		"RULE_FILES_EXTRA=$(suricata_render_rule_files_extra)" \
		"AF_PACKET_BLOCK=$(suricata_render_af_packet_block)" \
		"FLOW_MEMCAP=${CONF[FLOW_MEMCAP]:-128mb}" \
		"STREAM_MEMCAP=${CONF[STREAM_MEMCAP]:-64mb}" \
		"STREAM_REASSEMBLY_MEMCAP=${CONF[STREAM_REASSEMBLY_MEMCAP]:-256mb}" \
		"CPU_AFFINITY=$(suricata_cpu_affinity)" \
		"WORKER_CPU_SET=$(suricata_worker_cpu_set)" \
		"PLUGINS_BLOCK=$(suricata_render_plugins_block)" \
		"COMMAND_SOCKET=$(suricata_command_socket)" \
		"GEOIP_DATABASE=$(suricata_render_geoip)"
}

# suricata_command_socket - where Suricata creates its command socket, the
# one `dpistack reload` and logrotate talk to. In a container it lies in
# the mounted run directory, where docker_suricata_reload looks for it.
# The live BitTorrent check (TEST_BT_LIVE=yes) brings its own rule. The
# replayed pcap has private addresses on both ends, so the Emerging Threats
# rules, written for a $HOME_NET to $EXTERNAL_NET direction, never match it on
# a live Suricata (R211); the offline check passes only because it
# adds a rule of its own to a temporary config. The rule is in a file of its
# own, listed in suricata.yaml only while the key is "yes".
suricata_test_rules_wanted() {
	# Not in a container: the check is skipped there and the file would not be mounted.
	[[ "${CONF[TEST_BT_LIVE]:-no}" == "yes" && "${CONF[SURICATA_RUNTIME]:-native}" != "docker" ]]
}

suricata_render_test_rules() {
	cat <<'RULES'
# dpistack: the live BitTorrent check (TEST_BT_LIVE=yes). Do not edit: the installer writes this file.
alert tcp any any -> any any (msg:"dpistack test: BitTorrent handshake (live check)"; content:"|13|BitTorrent protocol"; sid:9000100; rev:1;)
RULES
}

suricata_render_rule_files_extra() {
	suricata_test_rules_wanted && echo "  - dpistack-test.rules"
	return 0
}

# suricata_write_test_rules - writes the file before suricata -T looks at the
# yaml that lists it; nothing when the key is not "yes".
suricata_write_test_rules() {
	suricata_test_rules_wanted || return 0
	if [[ "${DRY_RUN:-0}" == "1" ]]; then
		printf '+ write %s\n' "$(path_suricata_test_rules)"
		return 0
	fi
	mkdir -p "$(dirname "$(path_suricata_test_rules)")" || return 1
	write_rendered_file "$(path_suricata_test_rules)" "$(suricata_render_test_rules)"
}

suricata_command_socket() {
	if docker_wanted suricata; then
		echo "/var/run/suricata/suricata-command.socket"
	else
		path_suricata_socket
	fi
}

# suricata_reopen_command - the command that makes Suricata open eve.json
# again after logrotate renamed it. Without it Suricata keeps writing to the
# renamed file and the new eve.json stays empty.
suricata_reopen_command() {
	if docker_wanted suricata; then
		docker_compose_argv
		echo "${DOCKER_COMPOSE_ARGV[*]} exec -T suricata suricatasc -c reopen-log-files /var/run/suricata/suricata-command.socket"
	else
		echo "$(command -v suricatasc || echo /usr/bin/suricatasc) -c reopen-log-files $(path_suricata_socket)"
	fi
}

suricata_rotate_directive() {
	case "${CONF[EVE_ROTATE]:-daily}" in
	weekly) echo "weekly" ;;
	size) echo "size ${CONF[EVE_MAX_SIZE_MB]:-100}M" ;;
	*) echo "daily" ;;
	esac
}

# suricata_render_logrotate -> full logrotate stanza on stdout
suricata_render_logrotate() {
	render_template "$SCRIPT_DIR/templates/logrotate.tpl" \
		"EVE_JSON_PATH=$(path_suricata_eve_json)" \
		"ROTATE_DIRECTIVE=$(suricata_rotate_directive)" \
		"EVE_KEEP=${CONF[EVE_KEEP]:-14}" \
		"REOPEN_CMD=$(suricata_reopen_command)"
}

suricata_installed_version() {
	pkg_installed_version "$SURICATA_PACKAGE"
}

# suricata_validate_render <rendered-yaml-content>
# Runs the real `suricata -T` against a temp copy, never against the
# live suricata.yaml (section 5.3 step 5: a failed check must leave
# the old file and the old dpistack.conf alone). Prints suricata's own
# output and returns its exit code.
suricata_validate_render() {
	local content="$1"
	command -v suricata >/dev/null 2>&1 || return 0
	# A private directory for the yaml and for suricata's own log files:
	# never a fixed path in the world-writable /tmp.
	local tmp_dir tmp
	tmp_dir=$(mktemp -d)
	tmp="$tmp_dir/suricata.yaml"
	# On first enable the real ring directory is created only after validation.
	local ring_line='      dir: /var/log/suricata/pcap'
	printf '%s\n' "${content/"$ring_line"/"      dir: $tmp_dir"}" >"$tmp"
	local out rc
	# -S /dev/null: only the configuration is tested, not the ruleset. Without
	# it Suricata 8.0.7 exits with 1 when the rule file is not there yet, and
	# on a fresh install the rules step comes after this one.
	out=$(suricata -T -c "$tmp" -l "$tmp_dir" -S /dev/null 2>&1)
	rc=$?
	rm -rf "$tmp_dir"
	[[ "$rc" -ne 0 ]] && echo "$out" >&2
	return "$rc"
}

SURICATA_REPO_URL="https://github.com/OISF/suricata.git"
# Empty SURICATA_VERSION means the newest tested release of the stable 8.0
# series, never master (9.0.0-dev is a development build). Built for real
# together with nDPI 4.14 and its plugin; raise it after testing a newer
# 8.0.x (and keep SURICATA_COPR in os.sh on the same series).
SURICATA_STABLE_REF="suricata-8.0.8"

suricata_target_ref() {
	echo "${CONF[SURICATA_VERSION]:-$SURICATA_STABLE_REF}"
}
# SURICATA_BUILT_REF_STATE_KEY is in lib/state.sh: the migrations and the watchdog read it too.

suricata_source_binary_present() {
	command -v suricata >/dev/null 2>&1 && [[ "$(command -v suricata)" == "${DPISTACK_ROOT}/usr/local/bin/suricata" ]]
}

# suricata_resolve_source - when the chosen package source cannot supply
# Suricata (no such package, or the OISF PPA on a non-Ubuntu system), the
# run switches to a source build instead of failing in the middle of the
# install. Returns 0 when it changed SURICATA_SOURCE.
suricata_resolve_source() {
	local source="${CONF[SURICATA_SOURCE]:-}" reason
	if command -v suricata >/dev/null 2>&1 && [[ -n "$(suricata_installed_version)" ]]; then
		return 1
	fi
	# The other way round: a build needs Rust 1.75. Where the repositories
	# cannot supply it (Debian 12 has 1.63) a package is the only Suricata
	# that installs: the distribution one on the Debian family, the OISF
	# COPR one on the RHEL family. The nDPI plugin exists only in a source
	# build, so it goes off. A pinned SURICATA_VERSION is the
	# administrator's choice and is left alone.
	if [[ "$source" == "source" && -z "${CONF[SURICATA_VERSION]:-}" ]] && ! suricata_source_binary_present &&
		! pkg_rust_obtainable; then
		local fallback=distro
		[[ "$OS_FAMILY" == "dnf" ]] && fallback=oisf
		if [[ "$fallback" == "oisf" ]] || pkg_available "$SURICATA_PACKAGE"; then
			echo "suricata: the build needs Rust 1.${SURICATA_RUST_MIN_MINOR}, which the repositories lack; took the Suricata package ($fallback), nDPI is off (the nDPI plugin exists only in a build from source)" >&2
			CONF[SURICATA_SOURCE]=$fallback
			CONF[NDPI_ENABLE]=no
			return 0
		fi
	fi
	[[ "$source" == "distro" || "$source" == "oisf" ]] || return 1
	if [[ "$source" == "oisf" && "$OS_FAMILY" == "apt" && "$OS_ID" != "ubuntu" ]]; then
		reason="the OISF PPA exists for Ubuntu only"
	elif [[ "$source" == "distro" ]] && ! pkg_available "$SURICATA_PACKAGE"; then
		reason="package $SURICATA_PACKAGE is not in the repositories"
	else
		return 1
	fi
	echo "suricata: $reason, SURICATA_SOURCE=$source is replaced by source (build from source)" >&2
	CONF[SURICATA_SOURCE]=source
}

# suricata_source_build_current - the Suricata in /usr/local is the build of
# the wanted ref made with the current recipe. The state holds the commit that
# was built; the target tag or branch is compared as the commit it names, not as
# text. A build of an older recipe is built again (lib/migrate.sh).
suricata_source_build_current() {
	suricata_source_binary_present || return 1
	local wanted have
	have=$(state_read_value "$SURICATA_BUILT_REF_STATE_KEY")
	wanted=$(git_ref_commit "$(path_suricata_src_dir)" "$(suricata_target_ref)")
	[[ -n "$wanted" && "$wanted" == "$have" ]] || return 1
	[[ "$(build_recipe_have suricata)" == "$SURICATA_BUILD_RECIPE" ]]
}

suricata_build_from_source() {
	# The step is applied for any change of the configuration (a new field in
	# suricata.yaml, a mode switch), not only for a new release: a build that
	# is already the wanted one is left alone, or every such change would fetch,
	# configure and compile Suricata again (many minutes on a small host, and
	# not possible offline).
	suricata_source_build_current && return 0
	local src_dir ref
	src_dir=$(path_suricata_src_dir)
	pkg_build_deps suricata || return 1
	pkg_select_rust || return 1
	ref=$(suricata_target_ref)

	if [[ ! -d "$src_dir/.git" ]]; then
		git_clone_retry "$SURICATA_REPO_URL" "$src_dir" || return 1
		run git -C "$src_dir" submodule update --init --recursive || return 1
	else
		run git -C "$src_dir" fetch --tags origin || return 1
	fi

	run git -C "$src_dir" checkout "$ref" || return 1
	local resolved_ref built_before
	resolved_ref=$(git -C "$src_dir" rev-parse HEAD 2>/dev/null)
	# Another release over an old build: the stale objects and the Rust
	# cache of the previous tree must go, or make mixes two versions.
	built_before=$(state_read_value "$SURICATA_BUILT_REF_STATE_KEY")
	# A new build recipe (other configure flags) is the same case: objects made
	# with the old flags must not be linked into the new build.
	if [[ -n "$built_before" && ("$built_before" != "$resolved_ref" || "$(build_recipe_have suricata)" != "$SURICATA_BUILD_RECIPE") ]]; then
		run git -C "$src_dir" clean -fdxq || return 1
	fi
	run git -C "$src_dir" submodule update --init --recursive || return 1

	# --libdir puts the nDPI plugin where suricata.yaml and the rest of the
	# installer look for it (path_suricata_ndpi_plugin): with only --prefix
	# it lands in /usr/local/lib/suricata and Suricata fails on "Bad plugin
	# path".
	local configure_args=(--prefix=/usr/local --sysconfdir="${DPISTACK_ROOT}/etc"
		--localstatedir="${DPISTACK_ROOT}/var" --libdir="${DPISTACK_ROOT}/usr/lib"
		--disable-gccmarch-native --enable-hiredis --enable-geoip)
	if [[ "${CONF[NDPI_ENABLE]:-no}" == "yes" ]]; then
		configure_args+=(--enable-ndpi --with-ndpi="$(path_ndpi_src_dir)")
	fi

	# install-conf writes the stock suricata.yaml over the rendered one; on a
	# rebuild (a new release) the write_rendered_file guard would then take
	# the stock file for a hand edit and keep it. So it runs only on the
	# first build, when there is no suricata.yaml yet.
	local install_conf=1
	[[ -f "$(path_suricata_yaml)" ]] && install_conf=0
	heartbeat_start "suricata build"
	(
		cd "$src_dir" || exit 1
		run ./autogen.sh &&
			run ./configure "${configure_args[@]}" &&
			run make -j"$(nproc)" &&
			run make install &&
			{ ((install_conf == 0)) || run make install-conf; }
	)
	local rc=$?
	heartbeat_stop
	if [[ "$rc" -ne 0 ]]; then
		echo "suricata: the build from source failed (autogen/configure/make)" >&2
		return 1
	fi

	[[ "${DRY_RUN:-0}" != "1" ]] && run ldconfig
	[[ -n "$resolved_ref" ]] && state_write_value "$SURICATA_BUILT_REF_STATE_KEY" "$resolved_ref"
	[[ "${DRY_RUN:-0}" != "1" ]] && state_write_value "build.suricata.recipe" "$SURICATA_BUILD_RECIPE"
	return 0
}

suricata_render_service_unit() {
	render_template "$SCRIPT_DIR/templates/suricata.service.tpl" \
		"RUNDIR=${DPISTACK_ROOT}/run/" \
		"SYSCONFDIR=${DPISTACK_ROOT}/etc/suricata/"
}

# suricata_mode_dropin_wanted - IPS over NFQUEUE needs Suricata started with
# -q instead of --af-packet. A drop-in overrides only ExecStart (and the
# service type, since the package units fork with -D), whichever unit the
# package, the RPM or the source build brought.
suricata_mode_dropin_wanted() {
	[[ "${CONF[SURICATA_MODE]:-ids}" == "ips" && "${CONF[IPS_METHOD]:-nfq}" == "nfq" ]]
}

# suricata_nfq_user_args - "--user suricata --group suricata" when Suricata
# can run unprivileged: the user exists and owns the log directory (the RPM
# layout; the RPM unit already starts with --user). It binds the queue as
# root and drops the rights afterwards (checked with a real NFQUEUE: the
# process runs as that user, the queue stays). Without that user, or with a
# log directory it cannot write, the old behaviour stays: root.
suricata_nfq_user_args() {
	local log_owner
	getent passwd suricata >/dev/null 2>&1 || return 0
	# DPISTACK_TEST_LOG_OWNER: the tests cannot chown a directory.
	log_owner="${DPISTACK_TEST_LOG_OWNER:-$(stat -c %U "$(dirname "$(path_suricata_eve_json)")" 2>/dev/null)}" || return 0
	[[ "$log_owner" == "suricata" ]] || return 0
	echo "--user suricata --group suricata"
}

suricata_render_mode_dropin() {
	local user_args
	user_args=$(suricata_nfq_user_args)
	cat <<DROPIN
# Managed by dpistack: SURICATA_MODE=ips with IPS_METHOD=nfq.
[Service]
Type=simple
PIDFile=
ExecStart=
ExecStart=$(command -v suricata || echo /usr/bin/suricata) -c $(path_suricata_yaml) --pidfile ${DPISTACK_ROOT}/run/suricata.pid -q ${IPS_QUEUE_NUM}${user_args:+ $user_args}
DROPIN
}

suricata_render_fw_unit() {
	[[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == tunnel ]] && printf '[Unit]\nBefore=suricata.service\n'
	# At early boot the bridge must wait for both device names to exist.
	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == bridge ]]; then
		local port device
		echo "[Unit]"
		echo "Before=suricata.service"
		local -a ports
		IFS=, read -ra ports <<<"${CONF[IFACES]}"
		for port in "${ports[@]}"; do
			device=$(systemd-escape --path --suffix=device "/sys/subsystem/net/devices/$port") || return 1
			echo "Wants=$device"
			echo "After=$device"
		done
	fi
	render_template "$SCRIPT_DIR/templates/dpistack-fw.service.tpl" "CTL=$(path_ctl_bin)"
}

# suricata_nic_dropin_wanted - NIC_OFFLOADS_OFF=yes: GRO, LRO, GSO and TSO
# merge packets into frames larger than the wire's, which Suricata cannot
# reassemble or match as it saw them. The drop-in switches them off on every
# capture interface before each start of Suricata. The "-" in front of the
# command makes a NIC that lacks a feature (or the whole command) harmless.
suricata_nic_dropin_wanted() {
	[[ "${CONF[NIC_OFFLOADS_OFF]:-no}" == "yes" ]]
}

suricata_render_nic_dropin() {
	local ethtool iface
	ethtool=$(command -v ethtool || echo /usr/sbin/ethtool)
	echo "# Managed by dpistack: NIC_OFFLOADS_OFF=yes."
	echo "[Service]"
	local IFS=','
	for iface in ${CONF[IFACES]:-}; do
		[[ -z "$iface" ]] && continue
		echo "ExecStartPre=-${ethtool} -K ${iface} gro off lro off gso off tso off"
	done
}

# suricata_mode_files_current - drop-ins and fw unit are as they should be.
suricata_mode_files_current() {
	local dropin nicdrop
	nicdrop=$(path_suricata_nic_dropin)
	if suricata_nic_dropin_wanted; then
		[[ -f "$nicdrop" ]] || return 1
		[[ "$(suricata_render_nic_dropin | state_hash_content)" == "$(state_hash_content <"$nicdrop")" ]] || return 1
	else
		[[ ! -e "$nicdrop" ]] || return 1
	fi
	dropin=$(path_suricata_mode_dropin)
	if suricata_mode_dropin_wanted; then
		[[ -f "$dropin" ]] || return 1
		[[ "$(suricata_render_mode_dropin | state_hash_content)" == "$(state_hash_content <"$dropin")" ]] || return 1
	else
		[[ ! -e "$dropin" ]] || return 1
	fi
	[[ -f "$(path_fw_unit)" ]] || return 1
	[[ "$(suricata_render_fw_unit | state_hash_content)" == "$(state_hash_content <"$(path_fw_unit)")" ]]
}

# suricata_mode_files_apply - write or remove the drop-ins, install the fw unit.
suricata_mode_files_apply() {
	local dropin nicdrop
	nicdrop=$(path_suricata_nic_dropin)
	if suricata_nic_dropin_wanted; then
		command -v ethtool >/dev/null 2>&1 || pkg_install ethtool || return 1
		write_rendered_file "$nicdrop" "$(suricata_render_nic_dropin)" || return 1
	elif [[ -e "$nicdrop" ]]; then
		run rm -f "$nicdrop" || return 1
	fi
	dropin=$(path_suricata_mode_dropin)
	if suricata_mode_dropin_wanted; then
		write_rendered_file "$dropin" "$(suricata_render_mode_dropin)" || return 1
	elif [[ -e "$dropin" ]]; then
		run rm -f "$dropin" || return 1
	fi
	write_rendered_file "$(path_fw_unit)" "$(suricata_render_fw_unit)" || return 1
	run systemctl daemon-reload || return 1
	# Enabled, not started: at boot it restores the rules; right now the
	# mode command owns them.
	run systemctl enable dpistack-fw.service
}

step_suricata_check() {
	if [[ "${CONF[PCAP_MODE]:-off}" != off ]]; then
		[[ -d "$(path_pcap_ring)" && ! -L "$(path_pcap_ring)" && "$(stat -c %a "$(path_pcap_ring)")" == 700 ]] || return 1
		command -v tcpdump >/dev/null 2>&1 || return 1
	fi
	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == tunnel ]]; then
		tunnel_owned || return 1
	fi
	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == bridge ]]; then
		[[ -f "$(path_bridge)" ]] && bridge_owned "$(ip -j -d addr show)" "${CONF[IFACES]}" || return 1
	fi
	if docker_wanted suricata; then
		[[ -f "$(path_suricata_yaml)" ]] || return 1
		[[ -f "$(path_suricata_threshold)" ]] || return 1
		[[ "$(suricata_render_yaml | state_hash_content)" == "$(state_hash_content <"$(path_suricata_yaml)")" ]] || return 1
		[[ -f "$(path_suricata_logrotate)" ]] || return 1
		[[ "$(suricata_render_logrotate | state_hash_content)" == "$(state_hash_content <"$(path_suricata_logrotate)")" ]] || return 1
		docker_service_check suricata
		return
	fi
	local source="${CONF[SURICATA_SOURCE]:-}"
	[[ "$source" =~ ^(distro|oisf|source)$ ]] || return 1

	if [[ "$source" == "source" ]]; then
		suricata_source_build_current || return 1
	else
		command -v suricata >/dev/null 2>&1 || return 1
		[[ -n "$(suricata_installed_version)" ]] || return 1
	fi

	local yaml_path logrotate_path
	yaml_path=$(path_suricata_yaml)
	logrotate_path=$(path_suricata_logrotate)

	[[ -f "$yaml_path" ]] || return 1
	[[ -f "$(path_suricata_threshold)" ]] || return 1
	local expected_yaml_hash actual_yaml_hash
	expected_yaml_hash=$(suricata_render_yaml | state_hash_content)
	actual_yaml_hash=$(state_hash_content <"$yaml_path")
	[[ "$expected_yaml_hash" == "$actual_yaml_hash" ]] || return 1

	if suricata_test_rules_wanted; then
		[[ -f "$(path_suricata_test_rules)" ]] || return 1
		[[ "$(suricata_render_test_rules | state_hash_content)" == "$(state_hash_content <"$(path_suricata_test_rules)")" ]] || return 1
	fi

	[[ -f "$logrotate_path" ]] || return 1
	local expected_lr_hash actual_lr_hash
	expected_lr_hash=$(suricata_render_logrotate | state_hash_content)
	actual_lr_hash=$(state_hash_content <"$logrotate_path")
	[[ "$expected_lr_hash" == "$actual_lr_hash" ]] || return 1

	suricata_mode_files_current || return 1

	if [[ "$source" == "source" ]]; then
		local service_path
		service_path=$(path_suricata_service_unit)
		[[ -f "$service_path" ]] || return 1
		local expected_svc_hash actual_svc_hash
		expected_svc_hash=$(suricata_render_service_unit | state_hash_content)
		actual_svc_hash=$(state_hash_content <"$service_path")
		[[ "$expected_svc_hash" == "$actual_svc_hash" ]] || return 1
	elif [[ "$OS_FAMILY" == "dnf" ]]; then
		[[ -f "$(path_suricata_sysconfig)" ]] || return 1
		[[ "$(suricata_render_sysconfig | state_hash_content)" == "$(state_hash_content <"$(path_suricata_sysconfig)")" ]] || return 1
	fi

	systemctl is-active --quiet "$SURICATA_UNIT" || return 1

	return 0
}

suricata_render_sysconfig() {
	cat <<'SYSCONFIG'
# Managed by dpistack. Options of the Suricata unit; the capture interfaces
# are in the af-packet section of /etc/suricata/suricata.yaml.
OPTIONS="--af-packet --user suricata "
SYSCONFIG
}

# suricata_log_access - who may read eve.json: the group "suricata", which
# the panel and EveBox users join (section 4.2). The Debian and Ubuntu
# packages make no such group and run Suricata as root, so the group is
# created here and the root-owned log directory handed to it (setgid, so
# files Suricata creates later, also after logrotate, keep the group). Where
# the log directory already belongs to a user (the RPM layout) only the
# mode of the file is set.
suricata_log_access() {
	local eve dir owner
	eve=$(path_suricata_eve_json)
	dir=$(dirname "$eve")
	if ! getent group suricata >/dev/null 2>&1; then
		run groupadd --system suricata || return 1
	fi
	run mkdir -p "$dir" || return 1
	# DPISTACK_TEST_LOG_OWNER: the tests cannot chown a directory.
	owner="${DPISTACK_TEST_LOG_OWNER:-$(stat -c %U "$dir" 2>/dev/null)}"
	if [[ "$owner" == "root" ]]; then
		run chgrp suricata "$dir" || return 1
		run chmod 2750 "$dir" || return 1
		if [[ -f "$eve" ]]; then
			run chgrp suricata "$eve" || return 1
		fi
	fi
	if [[ -f "$eve" ]]; then
		run chmod 0640 "$eve" || return 1
	fi
	return 0
}

# suricata_ensure_ruleset - the first start needs a rules file: the
# Debian package ships none and suricata.yaml lists it, so Suricata
# exited at once and systemd gave up ("Start request repeated too
# quickly"). The `rules` step comes after this one and needs the
# installed Suricata, so a placeholder stands in until suricata-update
# replaces it (step_rules_check treats the placeholder as "no rules yet").
suricata_ensure_ruleset() {
	local rules
	rules=$(path_suricata_ruleset)
	[[ -e "$rules" ]] && return 0
	run mkdir -p "$(dirname "$rules")" || return 1
	if [[ "${DRY_RUN:-0}" == "1" ]]; then
		printf '+ create the placeholder %s\n' "$rules"
		return 0
	fi
	printf '%s\n' "$SURICATA_RULES_PLACEHOLDER" >"$rules" || return 1
	chmod 0644 "$rules"
}

# suricata_ensure_threshold - suricata.yaml names threshold.config, so the
# file must exist; one that exists (entries, hand edits) is never touched.
suricata_ensure_threshold() {
	local f
	f=$(path_suricata_threshold)
	[[ -e "$f" ]] && return 0
	if [[ "${DRY_RUN:-0}" == "1" ]]; then
		printf '+ create %s\n' "$f"
		return 0
	fi
	run mkdir -p "$(dirname "$f")" || return 1
	exc_header >"$f" || return 1
	chmod 0644 "$f"
}

step_suricata_apply() {
	local new_bridge=0 new_tunnel=0
	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == tunnel && ! -f "$(path_tunnel)" ]]; then
		new_tunnel=1
	fi
	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == bridge && ! -f "$(path_bridge)" ]]; then
		new_bridge=1
	fi
	if ! suricata_apply_config; then
		if ((new_tunnel)); then tunnel_remove || return 1; fi
		if ((new_bridge)); then bridge_remove || return 1; fi
		return 1
	fi
}

suricata_prepare_ring() {
	[[ "${CONF[PCAP_MODE]:-off}" != off ]] || return 0
	local ring parent
	ring=$(path_pcap_ring)
	parent=$(dirname "$ring")
	[[ ! -L "$ring" && ! -L "$parent" ]] || return 1
	run mkdir -p "$parent" || return 1
	run install -d -m 0700 "$ring" || return 1
	run chown --reference="$parent" "$ring" || return 1
	run chmod 00700 "$ring" || return 1
}

suricata_apply_config() {
	if [[ "${CONF[PCAP_MODE]:-off}" != off ]] && ! command -v tcpdump >/dev/null 2>&1; then
		pkg_install tcpdump || return 1
	fi
	if [[ "${CONF[SURICATA_MODE]:-ids}" == ids ]] && ! command -v ethtool >/dev/null 2>&1; then
		pkg_install ethtool || echo "warning: ethtool is unavailable, the panel cannot show live packet offloads" >&2
	fi
	if docker_wanted suricata; then
		runtime_release_native "$SURICATA_UNIT" || return 1
		suricata_log_access || return 1
		suricata_prepare_ring || return 1
		suricata_ensure_threshold || return 1
		write_rendered_file "$(path_suricata_yaml)" "$(suricata_render_yaml)" || return 1
		write_rendered_file "$(path_suricata_logrotate)" "$(suricata_render_logrotate)" || return 1
		docker_service_apply suricata
		return
	fi
	runtime_release_docker suricata || return 1
	case "${CONF[SURICATA_SOURCE]}" in
	oisf)
		pkg_repo_add oisf || return 1
		if ! command -v suricata >/dev/null 2>&1 || [[ -z "$(suricata_installed_version)" ]]; then
			pkg_install "$SURICATA_PACKAGE" || return 1
		fi
		;;
	distro)
		if ! command -v suricata >/dev/null 2>&1 || [[ -z "$(suricata_installed_version)" ]]; then
			pkg_install "$SURICATA_PACKAGE" || return 1
		fi
		;;
	source)
		suricata_build_from_source || return 1
		;;
	esac

	suricata_prepare_ring || return 1
	local yaml_path logrotate_path
	yaml_path=$(path_suricata_yaml)
	logrotate_path=$(path_suricata_logrotate)
	# A config that was already there means Suricata may be running with the
	# old one (a mode switch, new interfaces): it is restarted below.
	local was_configured=0
	[[ -f "$yaml_path" ]] && was_configured=1

	# The rendered file is checked by the Suricata that will read it before
	# it replaces anything: a template written for another release series
	# (7.0 against an 8.0 binary, say) stops the step here, with Suricata's
	# own words, and not at the first start of the service.
	suricata_ensure_threshold || return 1
	suricata_write_test_rules || return 1
	local rendered_yaml
	rendered_yaml=$(suricata_render_yaml) || return 1
	if [[ "${DRY_RUN:-0}" != "1" ]]; then
		suricata_validate_render "$rendered_yaml" || {
			echo "suricata: suricata -T rejected the rendered suricata.yaml (series $(suricata_conf_version)); the file on disk is unchanged" >&2
			return 1
		}
	fi
	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == bridge && "${DRY_RUN:-0}" != 1 ]]; then
		bridge_create "${CONF[IFACES]}" || return 1
	elif [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == tunnel && "${DRY_RUN:-0}" != 1 ]]; then
		tunnel_create "${CONF[CAPTURE_TUNNEL_TYPE]}" "${CONF[CAPTURE_TUNNEL_LOCAL]}" \
			"${CONF[CAPTURE_TUNNEL_REMOTE]}" "${CONF[CAPTURE_TUNNEL_KEY]}" || return 1
	fi
	write_rendered_file "$yaml_path" "$rendered_yaml" || return 1
	write_rendered_file "$logrotate_path" "$(suricata_render_logrotate)"

	if [[ "${CONF[SURICATA_SOURCE]}" == "source" ]]; then
		write_rendered_file "$(path_suricata_service_unit)" "$(suricata_render_service_unit)"
		run systemctl daemon-reload || return 1
	elif [[ "$OS_FAMILY" == "dnf" ]]; then
		# The RPM unit starts "suricata -c suricata.yaml $OPTIONS" with
		# OPTIONS from here, "-i eth0 --user suricata" by default. The
		# interfaces come from the af-packet section of suricata.yaml, as
		# on the Debian family.
		write_rendered_file "$(path_suricata_sysconfig)" "$(suricata_render_sysconfig)"
	fi

	suricata_mode_files_apply || return 1
	suricata_log_access || return 1

	suricata_ensure_ruleset || return 1
	run systemctl enable --now "$SURICATA_UNIT" || return 1
	# A changed unit, drop-in or yaml (IDS <-> IPS) is read only after a restart.
	if ((was_configured)); then
		run systemctl restart "$SURICATA_UNIT" || return 1
	fi
	suricata_log_access || return 1

	if [[ "${CONF[PIN_VERSIONS]:-no}" == "yes" && "${CONF[SURICATA_SOURCE]}" != "source" ]]; then
		pkg_pin "$SURICATA_PACKAGE" || return 1
	fi

	return 0
}

step_suricata_plan() {
	if docker_wanted suricata; then
		docker_service_plan suricata
		echo "suricata: render $(path_suricata_yaml) for interfaces ${CONF[IFACES]:-}"
		echo "suricata: render $(path_suricata_logrotate)"
		return 0
	fi
	if [[ "${CONF[SURICATA_SOURCE]:-}" == "source" ]]; then
		echo "suricata: build from source ($SURICATA_REPO_URL, ref=$(suricata_target_ref), nDPI=${CONF[NDPI_ENABLE]:-no})"
	else
		echo "suricata: installing/upgrading the package ($OS_FAMILY, source ${CONF[SURICATA_SOURCE]:-distro})"
	fi
	echo "suricata: render $(path_suricata_yaml) for interfaces ${CONF[IFACES]:-}"
	echo "suricata: render $(path_suricata_logrotate)"
	if suricata_mode_dropin_wanted; then
		echo "suricata: ips mode through NFQUEUE (drop-in $(path_suricata_mode_dropin), queue ${IPS_QUEUE_NUM})"
	elif [[ "${CONF[SURICATA_MODE]:-ids}" == "ips" ]]; then
		echo "suricata: ips mode through af-packet copy-mode (interfaces in pairs)"
	fi
	echo "suricata: unit $(path_fw_unit) restores the DPISTACK chain at boot"
	echo "suricata: systemctl enable --now $SURICATA_UNIT"
}
