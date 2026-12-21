#!/usr/bin/env bash
# Layers dpistack.conf together (schema defaults -> dpistack.conf ->
# secrets.conf/env -> --config -> --set -> interactive answers),
# validates the result against lib/schema.sh, and can diff two
# configs for `reconfigure` (section 5.1, 5.3, 4.3).

declare -A CONF SECRETS CONFIG_EXPLICIT
ACCESS_CONFIRM=""

config_reset() {
	CONF=()
	CONFIG_EXPLICIT=()
	SECRETS=()
	ACCESS_CONFIRM=""
}

config_set_kv() {
	# config_set_kv <key> <value>
	# Routes to CONF or SECRETS depending on the schema.
	local key="$1" value="$2"
	if [[ "$key" == FLOW_STORE_DAYS || "$key" == FLOW_STORE_MAX || "$key" == PCAP_RING_SIZE ]]; then
		value=$(store_quantity "${SCHEMA_TYPE[$key]}" "$value" || printf '%s' "$value")
	fi
	if schema_known "$key" && schema_is_secret "$key"; then
		SECRETS["$key"]="$value"
	else
		CONF["$key"]="$value"
		CONFIG_EXPLICIT["$key"]=1
	fi
}

config_load_defaults() {
	local key
	for key in "${SCHEMA_KEYS[@]}"; do
		config_set_kv "$key" "${SCHEMA_DEFAULT[$key]}"
	done
	CONFIG_EXPLICIT=()
}

# Installation preset only. Reconfiguration and upgrades retain saved settings.
# Reconcile again after the menu in case the operator chose IPS.
config_install_ids_defaults() {
	local -A preset=(
		[EVE_TYPES]='alert,flow,dns,tls,http,stats,anomaly,arp,dcerpc,dhcp,files,ftp,http2,ike,krb5,ldap,metadata,mqtt,netflow,nfs,pgsql,quic,rdp,rfb,sip,smb,smtp,snmp,ssh,tftp'
		[RULES_GROUPS]='emerging-p2p,emerging-policy,app-layer-events,bittorrent-events,decoder-events,dhcp-events,dnp3-events,dns-events,enip-events,files,ftp-events,http-events,http2-events,ipsec-events,kerberos-events,ldap-events,mdns-events,modbus-events,mqtt-events,nfs-events,ntp-events,pgsql-events,pop3-events,quic-events,rfb-events,sip-events,smb-events,smtp-events,snmp-events,ssh-events,stream-events,tls-events,websocket-events'
		[CAPTURE_RING_SIZE]=8192 [FLOW_MEMCAP]=256mb [STREAM_MEMCAP]=128mb [STREAM_REASSEMBLY_MEMCAP]=512mb
	)
	local key
	for key in "${!preset[@]}"; do
		[[ -z "${CONFIG_EXPLICIT[$key]:-}" ]] || continue
		if [[ "${CONF[SURICATA_MODE]:-ids}" == ids ]]; then
			CONF[$key]="${preset[$key]}"
		else
			CONF[$key]="${SCHEMA_DEFAULT[$key]}"
		fi
	done
}

# config_load_kv_file <path>
# Reads KEY=value lines (section 4.3: one per line, no quotes, no
# substitution), skipping blanks and comments, and applies each
# through config_set_kv so secrets land in the right array.
config_load_kv_file() {
	local file="$1"
	[[ -f "$file" ]] || return 0
	local line key value
	while IFS= read -r line || [[ -n "$line" ]]; do
		[[ -z "$line" || "$line" == \#* ]] && continue
		[[ "$line" == *=* ]] || continue
		key="${line%%=*}"
		value="${line#*=}"
		# PANEL_MODE (limited/unlimited) is gone since v0.23.0 and PANEL_EDITION
		# (full/lite) since v0.47.0: an old file still loads, the keys are
		# dropped.
		[[ "$key" == "PANEL_MODE" || "$key" == "PANEL_EDITION" ]] && continue
		config_set_kv "$key" "$value"
	done <"$file"
}

config_apply_env_secrets() {
	local key
	for key in "${SCHEMA_KEYS[@]}"; do
		schema_is_secret "$key" || continue
		local env_value="${!key:-}"
		[[ -n "$env_value" ]] && SECRETS["$key"]="$env_value"
	done
}

# config_apply_set <KEY=VALUE>
config_apply_set() {
	local kv="$1"
	if [[ "$kv" != *=* ]]; then
		echo "bad --set, KEY=VALUE expected: $kv"
		return 1
	fi
	local key="${kv%%=*}" value="${kv#*=}"
	if [[ "$key" == "ACCESS_CONFIRM" ]]; then
		# Documented in 4.3's cross-checks, not in the key table: it
		# confirms ACCESS_MODE != localhost non-interactively and is
		# never written to dpistack.conf.
		ACCESS_CONFIRM="$value"
		return 0
	fi
	config_set_kv "$key" "$value"
}

# Convert an old configuration once. An explicitly empty matrix is panel-only.
config_alert_routes() {
	[[ -z "${CONFIG_EXPLICIT[ALERT_ROUTES]:-}" ]] || return 0
	local c event rank routes="" threshold=1
	local -a channels=()
	IFS=, read -ra channels <<<"${CONF[ALERT_CHANNELS]}"
	for c in "${channels[@]}"; do
		[[ "$c" != panel ]] || continue
		for event in crit warn; do routes+=",$event:$c"; done
	done
	case "${CONF[DETECT_NOTIFY_SEVERITY]}" in
	medium) threshold=2 ;;
	low) threshold=3 ;;
	esac
	IFS=, read -ra channels <<<"${CONF[DETECT_NOTIFY_CHANNELS]:-${CONF[ALERT_CHANNELS]}}"
	for c in "${channels[@]}"; do
		[[ "$c" != panel ]] || continue
		routes+=",device:$c"
		for ((rank = 1; rank <= threshold; rank++)); do routes+=",sev$rank:$c"; done
	done
	config_set_kv ALERT_ROUTES "${routes#,}"
}

# config_validate
# Prints every problem found (schema + cross-field, section 4.3) and
# returns the number of errors.
config_validate() {
	local errors=0
	local key msg

	for key in "${!CONF[@]}"; do
		if ! msg=$(schema_validate_one "$key" "${CONF[$key]}"); then
			echo "$msg"
			errors=$((errors + 1))
		fi
	done

	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == gateway ]] && ! gateway_check; then
		errors=$((errors + 1))
	fi

	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == bridge ]]; then
		if ! bridge_check; then
			errors=$((errors + 1))
		fi
	elif [[ -f "$(path_bridge)" ]] && [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" != local || "$(state_read_value applied.SURICATA_MODE)" == ips || "${CONF[SURICATA_MODE]:-ids}" == ips ]]; then
		echo "Use mode ids and return to local capture before switching from the bridge"
		errors=$((errors + 1))
	fi

	if [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" == tunnel ]]; then
		if ! tunnel_check; then
			errors=$((errors + 1))
		fi
	elif [[ "${CONF[CAPTURE_TOPOLOGY]:-local}" != local && -f "$(path_tunnel)" ]]; then
		echo "Return to local capture before switching from the tunnel"
		errors=$((errors + 1))
	fi

	# An address that cannot exist breaks Suricata or the firewall rule at run time.
	for key in HOME_NET LAN_CIDR BIND_ADDR CAPTURE_TUNNEL_LOCAL CAPTURE_TUNNEL_REMOTE; do
		if ! msg=$(schema_address_problem "$key" "${CONF[$key]:-}"); then
			echo "$msg"
			errors=$((errors + 1))
		fi
	done

	# nginx takes the public port, the service moves to <public>+10000.
	if [[ "${CONF[ACCESS_MODE]:-localhost}" =~ ^(nginx|caddy)$ ]]; then
		local port_key
		for port_key in NTOPNG_PORT EVEBOX_PORT PANEL_PORT; do
			if [[ "${CONF[$port_key]:-0}" =~ ^[0-9]+$ ]] && ((${CONF[$port_key]:-0} > 55535)); then
				echo "ACCESS_MODE=${CONF[ACCESS_MODE]} needs $port_key not above 55535 (the service listens on the port plus 10000)"
				errors=$((errors + 1))
			fi
		done
	fi

	if [[ "${CONF[EVEBOX_DB]:-}" == "elasticsearch" && -z "${CONF[EVEBOX_ES_URL]:-}" ]]; then
		echo "EVEBOX_DB=elasticsearch needs EVEBOX_ES_URL"
		errors=$((errors + 1))
	fi

	if [[ "${CONF[METRICS_BACKEND]:-}" != "none" && "${CONF[METRICS_EXPORT]:-}" == "no" ]]; then
		echo "METRICS_BACKEND=${CONF[METRICS_BACKEND]} needs METRICS_EXPORT=yes (the backend has nothing to scrape)"
		errors=$((errors + 1))
	fi

	if [[ "${CONF[SURICATA_MODE]:-ids}" == "ips" ]]; then
		if [[ "${CONF[SURICATA_RUNTIME]:-native}" == "docker" ]]; then
			echo "SURICATA_MODE=ips works only with SURICATA_RUNTIME=native (NFQUEUE and copy-mode are not supported in a container)"
			errors=$((errors + 1))
		fi
		if [[ "${CONF[IPS_METHOD]:-nfq}" == "afpacket" ]]; then
			local -a ips_ifaces=()
			IFS=',' read -ra ips_ifaces <<<"${CONF[IFACES]:-}"
			if ((${#ips_ifaces[@]} < 2 || ${#ips_ifaces[@]} % 2 != 0)); then
				echo "IPS_METHOD=afpacket pairs interfaces: IFACES needs an even number of interfaces (at least two)"
				errors=$((errors + 1))
			fi
		fi
	fi
	local ips_chain
	local -a ips_chains=()
	IFS=',' read -ra ips_chains <<<"${CONF[IPS_NFQ_CHAINS]:-INPUT,OUTPUT,FORWARD}"
	for ips_chain in "${ips_chains[@]}"; do
		if [[ ! "$ips_chain" =~ ^(INPUT|OUTPUT|FORWARD)$ ]]; then
			echo "IPS_NFQ_CHAINS: INPUT, OUTPUT, FORWARD are allowed, got $ips_chain"
			errors=$((errors + 1))
		fi
	done

	# VictoriaMetrics reads a bare number as months and the suffix m as
	# months, Prometheus reads m as minutes: only the suffixes both read the
	# same way (h, d, w, y) are allowed once a backend is installed.
	if [[ "${CONF[METRICS_BACKEND]:-none}" != "none" && ! "${CONF[METRICS_RETENTION]:-30d}" =~ ^[0-9]+[hdwy]$ ]]; then
		echo "METRICS_RETENTION=${CONF[METRICS_RETENTION]:-} with a metrics backend: a number with the suffix h, d, w or y is needed (for example 30d); backends read a bare number or m differently"
		errors=$((errors + 1))
	fi

	local bind_value="${CONF[BIND_ADDR]:-auto}" bind_open=0
	if [[ "$bind_value" != "auto" ]]; then
		local octet bad=0
		IFS=. read -ra _octets <<<"$bind_value"
		for octet in "${_octets[@]}"; do
			((10#$octet <= 255)) || bad=1
		done
		if ((bad)) || [[ "$bind_value" == "0.0.0.0" ]]; then
			echo "BIND_ADDR=$bind_value is not an address of a host; use auto or an IPv4 address of this machine"
			errors=$((errors + 1))
		elif [[ "$bind_value" != 127.* ]]; then
			bind_open=1
		fi
	fi
	if access_proxied; then
		bind_open=0
	fi
	if { [[ "${CONF[ACCESS_MODE]:-}" != "localhost" ]] || ((bind_open)); } && [[ "${ACCESS_CONFIRM:-}" != "yes" && "${NON_INTERACTIVE:-0}" == "1" ]]; then
		echo "ACCESS_MODE=${CONF[ACCESS_MODE]} with BIND_ADDR=${bind_value} in non-interactive mode needs --set ACCESS_CONFIRM=yes"
		errors=$((errors + 1))
	fi

	if [[ "${CONF[NDPI_ENABLE]:-no}" == "yes" && "${CONF[SURICATA_SOURCE]:-}" != "source" &&
		! -f "$(path_suricata_ndpi_plugin)" && "${NON_INTERACTIVE:-0}" == "1" ]]; then
		echo "NDPI_ENABLE=yes with SURICATA_SOURCE=${CONF[SURICATA_SOURCE]:-} does not give ndpi.so; use SURICATA_SOURCE=source or build the plugin beforehand"
		errors=$((errors + 1))
	fi

	if [[ "${CONF[METRICS_BACKEND]:-none}" != "none" && "${CONF[PANEL_ENABLE]:-yes}" == "no" ]]; then
		echo "METRICS_BACKEND=${CONF[METRICS_BACKEND]} scrapes the panel: set PANEL_ENABLE=yes or METRICS_BACKEND=none"
		errors=$((errors + 1))
	fi
	if [[ "${CONF[SURICATA_ENABLE]:-yes}" == "no" ]]; then
		local dep
		for dep in NDPI_ENABLE RULES_ENABLE; do
			if [[ "${CONF[$dep]:-no}" == "yes" ]]; then
				echo "SURICATA_ENABLE=no with ${dep}=yes: ${dep%_ENABLE} works only together with Suricata; set ${dep}=no"
				errors=$((errors + 1))
			fi
		done
	fi

	# A certificate is mandatory (task 66): the panel serves HTTPS itself, or
	# nginx does. PANEL_TLS is not used behind nginx.
	if [[ "${CONF[PANEL_TLS]:-selfsigned}" == "existing" && (-z "${CONF[PANEL_CERT]:-}" || -z "${CONF[PANEL_KEY]:-}") ]]; then
		echo "PANEL_TLS=existing needs PANEL_CERT and PANEL_KEY"
		errors=$((errors + 1))
	fi

	if [[ "${CONF[NGINX_TLS]:-selfsigned}" == "existing" && (-z "${CONF[NGINX_CERT]:-}" || -z "${CONF[NGINX_KEY]:-}") ]]; then
		echo "NGINX_TLS=existing needs NGINX_CERT and NGINX_KEY"
		errors=$((errors + 1))
	fi

	if [[ "${CONF[EVE_FILE]:-yes}" == "no" && "${CONF[EVEBOX_DB]:-sqlite}" == "sqlite" ]]; then
		echo "EVE_FILE=no with EVEBOX_DB=sqlite: EveBox cannot read events (eve.json is not written). Enable EVE_FILE=yes or choose EVEBOX_DB=elasticsearch"
		errors=$((errors + 1))
	fi

	local channel active="${CONF[ALERT_CHANNELS]:-}"
	if [[ -n "${CONFIG_EXPLICIT[ALERT_ROUTES]:-}" ]]; then
		active=panel
		for channel in log tg mail webhook syslog; do
			[[ ",${CONF[ALERT_ROUTES]}," == *":$channel,"* ]] && active+=",$channel"
		done
	fi
	local -a channels=()
	IFS=',' read -ra channels <<<"$active"
	for channel in "${channels[@]}"; do
		case "$channel" in
		panel | log | tg | mail | webhook | syslog) ;;
		*)
			echo "ALERT_CHANNELS: unknown channel '$channel' (panel, log, tg, mail, webhook, syslog are allowed)"
			errors=$((errors + 1))
			;;
		esac
	done
	if [[ ",$active," == *",tg,"* ]]; then
		if [[ -z "${SECRETS[ALERT_TG_TOKEN]:-}" || -z "${CONF[ALERT_TG_CHAT_ID]:-}" ]]; then
			echo "ALERT_CHANNELS contains tg: needs ALERT_TG_TOKEN and ALERT_TG_CHAT_ID"
			errors=$((errors + 1))
		fi
	fi
	if [[ ",$active," == *",mail,"* ]]; then
		if [[ -z "${SECRETS[ALERT_SMTP_URL]:-}" || -z "${CONF[ALERT_MAIL_TO]:-}" || -z "${CONF[ALERT_MAIL_FROM]:-}" ]]; then
			echo "ALERT_CHANNELS contains mail: needs ALERT_SMTP_URL, ALERT_MAIL_TO and ALERT_MAIL_FROM"
			errors=$((errors + 1))
		fi
	fi
	if [[ ",$active," == *",webhook,"* && -z "${SECRETS[ALERT_WEBHOOK_URL]:-}" ]]; then
		echo "ALERT_CHANNELS contains webhook: needs ALERT_WEBHOOK_URL"
		errors=$((errors + 1))
	fi
	if [[ ",$active," == *",syslog,"* && -z "${CONF[ALERT_SYSLOG_TARGET]:-}" ]]; then
		echo "ALERT_CHANNELS contains syslog: needs ALERT_SYSLOG_TARGET"
		errors=$((errors + 1))
	fi
	if [[ "${CONF[CAPTURE_TPACKET]:-auto}" == "v3" && "${CONF[SURICATA_MODE]:-ids}" == "ips" && "${CONF[IPS_METHOD]:-nfq}" == "afpacket" ]]; then
		echo "CAPTURE_TPACKET=v3 does not work with IPS over af-packet (copy mode): use auto or v2"
		errors=$((errors + 1))
	fi
	if [[ "${CONF[NIC_OFFLOADS_OFF]:-no}" == "yes" && "${CONF[SURICATA_RUNTIME]:-native}" == "docker" ]]; then
		echo "NIC_OFFLOADS_OFF=yes needs SURICATA_RUNTIME=native: the switch is a drop-in of suricata.service, which a container does not have"
		errors=$((errors + 1))
	fi
	if [[ -n "${CONF[CAPTURE_CPUS]:-}" ]]; then
		local cpart cpus_ok=yes
		local -a cparts=()
		IFS=',' read -ra cparts <<<"${CONF[CAPTURE_CPUS]}"
		for cpart in "${cparts[@]}"; do
			if [[ "$cpart" == *-* ]] && ((10#${cpart%-*} > 10#${cpart#*-})); then
				echo "CAPTURE_CPUS: the range $cpart runs backwards"
				cpus_ok=no
			fi
		done
		[[ "$cpus_ok" == yes ]] || errors=$((errors + 1))
	fi
	if [[ "${CONF[DEVICE_NEW_NOTIFY]:-no}" == "yes" && "${CONF[HISTORY_ENABLE]:-no}" != "yes" ]]; then
		echo "DEVICE_NEW_NOTIFY=yes needs HISTORY_ENABLE=yes: new devices are found in the history"
		errors=$((errors + 1))
	fi
	# Detection alerts go to the channels of DETECT_NOTIFY_CHANNELS, or to those
	# of ALERT_CHANNELS when it is empty; the panel is not a delivery channel for
	# them (the Alert Center lists them already), so a list with only that is empty.
	if [[ -z "${CONFIG_EXPLICIT[ALERT_ROUTES]:-}" && "${CONF[DETECT_NOTIFY]:-no}" == "yes" ]]; then
		local dlist="${CONF[DETECT_NOTIFY_CHANNELS]:-${CONF[ALERT_CHANNELS]:-}}" dch dany=no
		local -a dchannels=()
		IFS=',' read -ra dchannels <<<"$dlist"
		for dch in "${dchannels[@]}"; do
			[[ "$dch" == "panel" || -z "$dch" ]] && continue
			dany=yes
			if [[ -n "${CONF[DETECT_NOTIFY_CHANNELS]:-}" && ",${CONF[ALERT_CHANNELS]:-}," != *",$dch,"* ]]; then
				echo "DETECT_NOTIFY_CHANNELS: $dch is not in ALERT_CHANNELS, so it has no address set up"
				errors=$((errors + 1))
			fi
		done
		if [[ "$dany" == "no" ]]; then
			echo "DETECT_NOTIFY=yes needs a delivery channel besides panel: add tg, mail, webhook, syslog or log to ALERT_CHANNELS (or set DETECT_NOTIFY_CHANNELS)"
			errors=$((errors + 1))
		fi
	fi

	# A scheduled backup needs a calendar expression systemd accepts: a timer
	# with one it refuses would fail to start long after the install.
	if [[ "${CONF[BACKUP_SCHEDULE]:-off}" != "off" ]] && command -v systemd-analyze >/dev/null 2>&1; then
		if ! systemd-analyze calendar "${CONF[BACKUP_SCHEDULE]}" >/dev/null 2>&1; then
			echo "BACKUP_SCHEDULE: systemd does not accept \"${CONF[BACKUP_SCHEDULE]}\" as a calendar expression (try daily, weekly or Mon *-*-* 03:00:00)"
			errors=$((errors + 1))
		fi
	fi
	if [[ "${CONF[BACKUP_SCHEDULE]:-off}" == "off" && -n "${CONF[BACKUP_AGE_RECIPIENT]:-}" ]]; then
		echo "BACKUP_AGE_RECIPIENT is set but BACKUP_SCHEDULE=off: nothing makes encrypted backups; set a schedule or clear the key"
		errors=$((errors + 1))
	fi

	return "$errors"
}

METRICS_TOKEN_JUST_GENERATED=0

config_generate_metrics_token_if_needed() {
	METRICS_TOKEN_JUST_GENERATED=0
	if [[ "${CONF[METRICS_EXPORT]:-}" == "yes" && -z "${SECRETS[METRICS_TOKEN]:-}" ]]; then
		SECRETS[METRICS_TOKEN]=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')
		# shellcheck disable=SC2034 # read by install.sh right after this call
		METRICS_TOKEN_JUST_GENERATED=1
	fi
}

# config_write_conf <path>
# Deterministic, sorted output so two runs with the same values give
# byte-identical files (section 5.1 criterion: repeat -y = same conf).
config_write_conf() {
	local path="$1"
	local key
	{
		for key in $(printf '%s\n' "${!CONF[@]}" | sort); do
			printf '%s=%s\n' "$key" "${CONF[$key]}"
		done
	} | atomic_write "$path"
	chmod 0644 "$path"
}

# The applied config lives in state as applied.<KEY>=<value>, so a
# later `dpistack reconfigure` can diff dpistack.conf (already
# edited by config-write) against what the system was last built from.
config_snapshot_applied() {
	local f tmp key lock_fd
	f=$(path_state_file)
	# Same lock as state_write_value: the watchdog rewrites this file too,
	# and an unlocked read-modify-write here could drop its update.
	mkdir -p "$(dirname "$f")"
	exec {lock_fd}>"${f}.lock"
	flock -x "$lock_fd"
	tmp=$(mktemp)
	if [[ -f "$f" ]]; then
		grep -v '^applied\.' "$f" >"$tmp" || true
	fi
	for key in $(printf '%s\n' "${!CONF[@]}" | sort); do
		printf 'applied.%s=%s\n' "$key" "${CONF[$key]}" >>"$tmp"
	done
	atomic_write "$f" 0600 <"$tmp"
	rm -f "$tmp"
	exec {lock_fd}>&-
}

config_write_secrets() {
	local path="$1"
	local key
	{
		for key in $(printf '%s\n' "${!SECRETS[@]}" | sort); do
			[[ -n "${SECRETS[$key]}" ]] || continue
			printf '%s=%s\n' "$key" "${SECRETS[$key]}"
		done
	} | atomic_write "$path" 0600
}

# config_print_summary
# Secrets never show their value, only whether one is set (section 5.0).
config_print_summary() {
	local key
	for key in $(printf '%s\n' "${!CONF[@]}" | sort); do
		printf '  %s=%s\n' "$key" "${CONF[$key]}"
	done
	for key in $(printf '%s\n' "${!SECRETS[@]}" | sort); do
		if [[ -n "${SECRETS[$key]}" ]]; then
			printf '  %s=set\n' "$key"
		else
			printf '  %s=not set\n' "$key"
		fi
	done
}

# config_diff_and_steps <old-conf-file>
# Compares CONF (already layered/validated) against a previously
# applied dpistack.conf, prints "KEY: old -> new", and returns the
# affected steps and worst weight on stdout after a marker line
# (section 5.3).
# shellcheck disable=SC2034 # read by install.sh's cmd_reconfigure after calling config_diff_and_steps
CONFIG_CHANGE_WEIGHT="none"
# shellcheck disable=SC2034 # read by install.sh's cmd_reconfigure after calling config_diff_and_steps
CONFIG_CHANGED_KEYS=()
# shellcheck disable=SC2034 # read by install.sh's cmd_reconfigure after calling config_diff_and_steps
CONFIG_AFFECTED_STEPS=()

config_diff_and_steps() {
	local old_file="$1"
	# Old side = the applied snapshot when there is one, else the file.
	local snapshot_file=""
	if grep -q '^applied\.' "$(path_state_file)" 2>/dev/null; then
		snapshot_file=$(mktemp)
		grep '^applied\.' "$(path_state_file)" | sed 's/^applied\.//' >"$snapshot_file"
		old_file="$snapshot_file"
	fi
	CONFIG_CHANGE_WEIGHT="none"
	CONFIG_CHANGED_KEYS=()
	CONFIG_AFFECTED_STEPS=()
	declare -A OLD
	local line key value
	while IFS= read -r line || [[ -n "$line" ]]; do
		[[ -z "$line" || "$line" == \#* ]] && continue
		[[ "$line" == *=* ]] || continue
		key="${line%%=*}"
		value="${line#*=}"
		OLD["$key"]="$value"
	done <"$old_file"
	[[ -n "$snapshot_file" ]] && rm -f "$snapshot_file"

	local -a changed=()
	for key in "${!CONF[@]}"; do
		if [[ "${OLD[$key]-__unset__}" != "${CONF[$key]}" ]]; then
			changed+=("$key")
		fi
	done

	if [[ "${#changed[@]}" -eq 0 ]]; then
		echo "no changes"
		return 0
	fi
	# shellcheck disable=SC2034 # read by install.sh's cmd_reconfigure
	CONFIG_CHANGED_KEYS=("${changed[@]}")

	echo "Changed keys:"
	local k
	for k in "${changed[@]}"; do
		printf '  %s: %s -> %s\n' "$k" "${OLD[$k]-(not set)}" "${CONF[$k]}"
	done

	declare -A steps_seen
	local overall_weight="light"
	for k in "${changed[@]}"; do
		schema_known "$k" || continue
		local step
		for step in ${SCHEMA_STEPS[$k]}; do
			steps_seen["$step"]=1
		done
		[[ "${SCHEMA_WEIGHT[$k]}" == "heavy" ]] && overall_weight="heavy"
	done
	# shellcheck disable=SC2034 # read by install.sh's cmd_reconfigure
	CONFIG_CHANGE_WEIGHT="$overall_weight"
	# shellcheck disable=SC2034 # read by install.sh's cmd_reconfigure
	# In the order of the pipeline (suricata before rules, access before
	# panel...), not in the arbitrary order of an associative array; a step
	# that is not in STEPS_ORDER goes last, sorted.
	CONFIG_AFFECTED_STEPS=()
	for step in "${STEPS_ORDER[@]:-}"; do
		[[ -n "${steps_seen[$step]:-}" ]] && CONFIG_AFFECTED_STEPS+=("$step")
	done
	for step in $(printf '%s\n' "${!steps_seen[@]}" | sort); do
		[[ " ${CONFIG_AFFECTED_STEPS[*]} " == *" $step "* ]] || CONFIG_AFFECTED_STEPS+=("$step")
	done

	echo "Affected steps:"
	printf '  %s\n' "${CONFIG_AFFECTED_STEPS[@]}"

	echo "Change type: $overall_weight"
	return 0
}

# suricata_redis_target - the Redis output of EVE_REDIS as "host port key" on
# one line, or exit 1 when the output is off. The value is "no" (or empty, off,
# none, false): off; "yes": the Redis of this host, 127.0.0.1:6379, key
# "suricata"; or "host[:port][/key]" (port 6379 and key "suricata" when left
# out). Events are added to a Redis stream (XADD) that Redis trims to about
# EVE_REDIS_MAXLEN entries, so a stream nobody reads stays bounded and cannot
# fill the memory of the Redis that ntopng uses (v0.50.0 pushed to a list with
# LPUSH, which grows without a limit).
suricata_redis_target() {
	local v="${CONF[EVE_REDIS]:-}" hp key="suricata" host port=6379
	case "${v,,}" in
	"" | no | off | none | false) return 1 ;;
	yes | on | true) v="127.0.0.1:6379/suricata" ;;
	esac
	hp="${v%%/*}"
	[[ "$v" == */* && -n "${v#*/}" ]] && key="${v#*/}"
	host="$hp"
	if [[ "$hp" == *:* ]]; then
		host="${hp%%:*}"
		port="${hp#*:}"
	fi
	[[ -n "$host" ]] || return 1
	echo "$host $port $key"
}

# suricata_has_redis - 0 when the Suricata that is installed can write to
# Redis (it was built with hiredis); 0 as well when there is no binary yet: the
# source build of this installer adds --enable-hiredis, and suricata -T checks
# the rendered file before anything is replaced.
#
# `suricata --build-info` prints "hiredis support: yes", the line of the
# configure summary of Suricata. Up to v0.51.7 this looked for "Redis support:",
# a line Suricata does not print, so a Suricata built with hiredis was taken for
# one without and the Redis output never reached suricata.yaml (D176). The
# libraries the binary is linked against say the same, and are a second source.
suricata_has_redis() {
	command -v suricata >/dev/null 2>&1 || return 0
	suricata --build-info 2>/dev/null | grep -Eqi '^[[:space:]]*(hiredis|redis) support:[[:space:]]*yes' && return 0
	ldd "$(command -v suricata)" 2>/dev/null | grep -qi 'libhiredis'
}
