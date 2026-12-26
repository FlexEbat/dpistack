#!/usr/bin/env bash
# The privileged verbs of dpistack (section 4.5): status, start, stop, config
# editing, rules, interfaces, mode, tests, health, panel password. They are
# part of the one `dpistack` command (install.sh dispatches here); the panel
# and the watchdog reach them through `sudo -n dpistack <verb>`. Sourced by
# install.sh after the other libraries; it defines functions only.
#
# Exit codes: 0 ok, 1 error, 2 usage, 3 check failed, 4 component
# absent, 5 name outside the allowed list.

COMPONENTS=(suricata evebox ntopng redis victoriametrics prometheus node_exporter grafana panel watch rules)
LOGS_MAX=1000
LOGS_DEFAULT=100

MODE_TIMEOUT_DEFAULT=120
MODE_TIMEOUT_MIN=10
MODE_TIMEOUT_MAX=3600
MODE_ROLLBACK_UNIT="dpistack-mode-rollback"

RULES_SEARCH_MAX=50

# Every verb that ctl_dispatch knows, for "did you mean" and for completion.
CTL_ALL_VERBS=(pcap assets snmp status start stop restart reload logs config-read config-write config-revert config-history
	settings self-update update migrate reconfigure rules-update rules-sources rules-group rules-sid rules-search rules-stats
	rules-history rules-describe rules-find rules-facets rules-local exceptions alerts geoip tokens security capture iface mode
	mode-confirm ips fw panel-passwd test health diagnose runtime users backup tls version help rules config info)

ctl_usage() {
	cat <<'USAGE'
Usage: dpistack <command> [arguments]

  assets tag | snmp set|get|delete   internal Network operations on stdin
  status [--json]                    component state
  start|stop|restart <id>            control a component
  reload suricata                    reload the rules without stopping
  logs <id> [-n N] [--follow]        component log, N up to 1000 (--until-stdin-closed: for the panel)
  config-read <name>                 prints the current file
  config-write <name> [--apply|--check] new content from stdin; --check only validates
  settings list [--json] | check K=V... | set [--apply|--apply-heavy] [--confirm-access] K=V... | secret KEY | job
  settings profile list|show|save|delete|apply
                                     named sets of keys: save NAME [K=V...] (stdin when none), apply NAME [--apply|--apply-heavy] [--confirm-access]
  config-revert <name>               restores the latest backup
  reconfigure [--dry-run]            applies the current dpistack.conf
  rules-update                       update the rules, roll back on error
  rules-sources list [--enabled]|enable|disable|add-url|remove [arg]
  rules-group enable|disable|drop|alert <group>   drop: the group's rules drop (IPS), alert: back to the shipped action
  rules-sid enable|disable|drop|alert <sid>       drop: this rule drops (IPS), alert: back to the shipped action
  rules-search <query>              up to 50 rules by sid or msg
  rules-stats [--json]               rules in the merged set, in local.rules and per enabled source (total, enabled, disabled)
  rules-history [--json]             the last rule updates: time, result, totals
  rules-describe <sid>...            what up to 20 rules say, and whether they are enabled
  rules-find [--class C] [--source S] [--state enabled|disabled|any] [--text T]
                                     finds rules (disabled ones too) by category, source, state and text; 50 at most
  rules-facets                       the categories and sources the filters of rules-find offer
  rules-local check                  checks a local.rules given on stdin: not a rule, no sid, a sid used twice or by the rule set, suricata -T
  config-history <name> [<version>]  the saved versions of a config file, or the content of one
  tokens create --user U --name N [--scope read|viewer|analyst|operator|admin|ai:read|ai:propose] [--addresses LIST] [--days D] [--json]
                                     an API token for a script (shown once, only its hash is kept)
  tokens list [--user U] [--json] | revoke ID [--user U]
                                     the tokens (never the secret) and ending one
  security check [--json]            the security of the panel as a list: access, TLS, default ports, stale accounts, file permissions
  alerts deliveries --json | test CHANNEL | note KEY --note TEXT [--by NAME]
                                     recent delivery results, one test message or an independent note
  alerts list [--range 1h|6h|24h|7d] [--state S] [--source S] [--severity S] [--assignee NAME|none] [--json]
                                     the alerts of the watchdog and of Suricata with their states
  alerts history [--limit N] [--json]  what people did and the status changes of the watchdog, newest first
  alerts behaviour                     ingest flow findings from JSON on stdin
  alerts ack|resolve|reopen <key> [--note T] [--by NAME] | snooze <key> --for 1h|4h|24h|7d
                                     set the state of an alert (key: watch:<check> or sid:<number>)
  geoip status [--json] | update      the country, city and network databases of the addresses:
                                     what is on this host, or download and renew them (GEOIP)
  alerts assign <key> --to NAME [--note T] [--by NAME] | unassign <key>
                                     say who looks after an alert; the state does not change
  exceptions list [--json] | add suppress|limit <sid> [--track src|dst] [--ip ADDR] [--scope panel|engine] [--dest ADDR] [--replace ID] [--pause 24] [--count N --seconds S] [--days N|--never] [--note TEXT] | remove <id> | prune
                                     panel suppressions and engine limits, with optional expiry
  exceptions preview suppress <sid> [options] | suppressed [offset]
  capture remote-script              print a mirror script for the sender
  iface list|add|remove [name]        capture interfaces
  mode ids|ips [--confirm-timeout S] Suricata mode; ips rolls back by itself without mode-confirm (default 120 s)
  mode status [--json]               mode, method and countdown
  mode-confirm                       confirm IPS or gateway forwarding
  ips status [--json]                the IPS page: readiness, counters, drop rules, latest blocked events
  ips test [--sid N,...|--rule-stdin] [--pcap NAME] [--json]
                                     replays a shipped pcap offline and reports which rules would drop
  ips block|allow list [--json] | add <addr[/prefix]> [--days N|--never] [--note T] | remove <addr|sid> | prune
                                     blocked and allowed hosts (rules in local.rules)
  pcap status --json | export        packet ring metadata or a single flow from stdin
  pcap analyze <file> [--json]       replay a capture of yours with the live rules: alerts and application protocols
  report daily|weekly [--date YYYY-MM-DD] [--json]   traffic, applications, devices and alerts of a day or of 7 days
  devices [--json]                   the private addresses seen, first and last day
  fw apply|remove|restore            DPISTACK chain (restore: at boot)
  panel-passwd                       panel password from stdin
  test <check>|all [--json]       run checks (section 10)
  test list|history|add|once|remove <id>   add and once read JSON from stdin
  test capture [--json]      are other hosts seen, or only this machine
  health [--json]                    one watchdog run
  users list|add|passwd|role|disable|enable|remove  users of the panel (passwords on stdin)
  users totp-set|totp-reset|totp-used  the second factor of a user (what the panel stores; totp-reset when the device is lost)
  tls show [--json]|renew [--force]|import CERT KEY   the certificates of the panel and nginx: expiry, SHA-256, a new self-signed one, one from Certbot or Cloudflare
  backup create [--out FILE]|list [--json]|run|verify FILE|restore FILE [--dry-run]  configs in one tar.gz
                                      run: the scheduled archive (BACKUP_DIR, age, BACKUP_KEEP); an encrypted
                                      archive needs --identity KEY (the age key file) for verify and restore
  diagnose [<part>]                  the parts that do not run: state, exit status, last log lines
  runtime [--json]                   what can run in docker, the runtime of every part, the links between them
  info [--json]                      where to open the panel, EveBox and ntopng (the addresses for the current access mode)
  version                            bundle version

Config names: suricata.yaml evebox.yaml ntopng.conf dpistack.conf local.rules
                enable.conf disable.conf modify.conf drop.conf threshold.config

Components: suricata evebox ntopng redis victoriametrics prometheus node_exporter grafana panel watch rules

Under development: dpistack is still being developed. Settings, commands and screens can change between releases.
USAGE
}

fail() {
	# fail <code> <message>
	local code="$1"
	shift
	echo "dpistack: $*" >&2
	exit "$code"
}

in_list() {
	# in_list <item> <list...>
	local item="$1" x
	shift
	for x in "$@"; do
		[[ "$x" == "$item" ]] && return 0
	done
	return 1
}

# Unit load state is the only portable "is it installed" test that
# also covers units for source builds, which have no package.
unit_loaded() {
	local state
	state=$(systemctl show -p LoadState --value "$1" 2>/dev/null)
	[[ -n "$state" && "$state" != "not-found" ]]
}

# component_unit <id> - prints the unit that controls the component.
component_unit() {
	# docker runtime: no unit, the compose service is addressed as docker:<id>.
	if [[ "$1" =~ ^(suricata|evebox|ntopng|redis|victoriametrics|prometheus|node_exporter|grafana|panel)$ && "$(component_runtime "$1")" == "docker" ]]; then
		echo "docker:$1"
		return
	fi
	case "$1" in
	suricata) echo "suricata.service" ;;
	evebox) echo "evebox.service" ;;
	ntopng) echo "ntopng.service" ;;
	redis)
		# redis.service on rpm, redis-server.service on deb.
		if unit_loaded "redis-server.service"; then
			echo "redis-server.service"
		else
			echo "redis.service"
		fi
		;;
	victoriametrics) echo "dpistack-vm.service" ;;
	prometheus) echo "prometheus.service" ;;
	node_exporter) echo "dpistack-node-exporter.service" ;;
	grafana) echo "dpistack-grafana.service" ;;
	panel) echo "dpistack-panel.service" ;;
	watch) echo "dpistack-watch.timer" ;;
	rules) echo "dpistack-rules.timer" ;;
	esac
}

# component_listed <id> - backend components exist only when selected; a
# part that is switched off (*_ENABLE=no) is left out of status and health
# unless it is installed anyway (switching off does not remove it).
component_listed() {
	local key=""
	case "$1" in
	suricata) key=SURICATA_ENABLE ;;
	rules) key=RULES_ENABLE ;;
	evebox) key=EVEBOX_ENABLE ;;
	ntopng | redis) key=NTOPNG_ENABLE ;;
	panel) key=PANEL_ENABLE ;;
	esac
	if [[ -n "$key" && "$(conf_get "$key" yes)" == "no" ]]; then
		unit_loaded "$(component_unit "$1")"
		return
	fi
	case "$1" in
	victoriametrics | prometheus)
		[[ "$(conf_get METRICS_BACKEND none)" == "$1" ]]
		;;
	node_exporter) [[ "$(conf_get NODE_EXPORTER_ENABLE no)" == "yes" ]] ;;
	grafana) [[ "$(conf_get GRAFANA_ENABLE no)" == "yes" ]] ;;
	*) return 0 ;;
	esac
}

component_runtime() {
	case "$1" in
	suricata) conf_get SURICATA_RUNTIME native ;;
	evebox) conf_get EVEBOX_RUNTIME native ;;
	ntopng | redis) conf_get NTOPNG_RUNTIME native ;;
	victoriametrics | prometheus) conf_get METRICS_BACKEND_RUNTIME native ;;
	node_exporter) conf_get NODE_EXPORTER_RUNTIME native ;;
	grafana) conf_get GRAFANA_RUNTIME native ;;
	panel) conf_get PANEL_RUNTIME native ;;
	*) echo native ;;
	esac
}

component_version() {
	if [[ "$(component_unit "$1")" == docker:* ]]; then
		docker_compose_argv
		"${DOCKER_COMPOSE_ARGV[@]}" ps --format '{{.Image}}' "$1" 2>/dev/null | head -1
		return 0
	fi
	local pkg=""
	case "$1" in
	suricata) pkg="suricata" ;;
	evebox) pkg="evebox" ;;
	ntopng) pkg="ntopng" ;;
	redis)
		pkg="redis-server"
		command -v dpkg-query >/dev/null 2>&1 || pkg="redis"
		;;
	*) return 0 ;;
	esac
	local v
	if command -v dpkg-query >/dev/null 2>&1; then
		v=$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null)
	else
		v=$(rpm -q --qf '%{VERSION}-%{RELEASE}' "$pkg" 2>/dev/null) || v=""
	fi
	if [[ -z "$v" && "$1" == "suricata" ]] && command -v suricata >/dev/null 2>&1; then
		# Source builds have no package; the binary reports its version.
		v=$(suricata -V 2>/dev/null | sed -n 's/.*version \([0-9][^ ]*\).*/\1/p' | head -1)
	fi
	echo "$v"
}

component_state() {
	# component_state <unit> -> active|inactive|failed|absent
	local unit="$1"
	if [[ "$unit" == docker:* ]]; then
		docker_component_state "${unit#docker:}"
		return
	fi
	if ! unit_loaded "$unit"; then
		echo absent
		return
	fi
	local s
	s=$(systemctl is-active "$unit" 2>/dev/null)
	case "$s" in
	active | failed) echo "$s" ;;
	*) echo inactive ;;
	esac
}

json_escape() {
	local s="$1"
	s="${s//\\/\\\\}"
	s="${s//\"/\\\"}"
	s="${s//$'\t'/\\t}"
	s="${s//$'\r'/\\r}"
	# the other control characters have no place in a JSON string
	if [[ "$s" =~ [[:cntrl:]] ]]; then
		s=$(printf '%s' "$s" | tr -d '\000-\010\013\014\016-\037')
	fi
	if [[ -n "${2:-}" ]]; then
		printf -v "$2" '%s' "$s"
	else
		printf '%s' "$s"
	fi
}

# ctl_suricata_geoip - whether the `geoip` rule keyword of this Suricata has a
# database: off (GEOIP=off), container (a Suricata in Docker is not wired),
# absent (no Suricata), unsupported (built without GeoIP2), no-database,
# pending (the database is there and suricata.yaml has not been rendered with
# it yet: dpistack reconfigure) or active.
ctl_suricata_geoip() {
	[[ "$(geoip_conf GEOIP on)" == on ]] || {
		echo off
		return
	}
	[[ "$(component_runtime suricata)" == docker ]] && {
		echo container
		return
	}
	command -v suricata >/dev/null 2>&1 || {
		echo absent
		return
	}
	geoip_suricata_has_support || {
		echo unsupported
		return
	}
	[[ -s "$(path_geoip_share_dir)/GeoLite2-Country.mmdb" ]] || {
		echo no-database
		return
	}
	if grep -q '^geoip-database:' "$(path_suricata_yaml)" 2>/dev/null; then echo active; else echo pending; fi
}

ctl_cmd_status() {
	local json=0
	case "${1:-}" in
	"") ;;
	--json) json=1 ;;
	*) fail 2 "status: unknown argument" ;;
	esac
	[[ $# -le 1 ]] || fail 2 "status: extra arguments"

	((json)) || migrate_notice
	local plugin=absent geo
	[[ -e "$(path_suricata_ndpi_plugin)" ]] && plugin=loaded
	geo=$(ctl_suricata_geoip)

	local id unit runtime state enabled version first=1
	((json)) && printf '{"components":['
	for id in "${COMPONENTS[@]}"; do
		component_listed "$id" || continue
		unit=$(component_unit "$id")
		runtime=$(component_runtime "$id")
		state=$(component_state "$unit")
		if [[ "$state" == "absent" ]]; then
			enabled=false
		elif [[ "$unit" == docker:* ]]; then
			# restart: unless-stopped brings the container back at boot.
			enabled=true
		elif systemctl is-enabled --quiet "$unit" 2>/dev/null; then
			enabled=true
		else
			enabled=false
		fi
		version=$(component_version "$id")
		if ((json)); then
			((first)) || printf ','
			first=0
			printf '{"id":"%s","runtime":"%s","state":"%s","enabled":%s,"version":"%s"}' \
				"$id" "$runtime" "$state" "$enabled" "$(json_escape "$version")"
		else
			printf '%-16s %-7s %-9s enabled=%-5s %s\n' "$id" "$runtime" "$state" "$enabled" "$version"
		fi
	done
	if ((json)); then
		printf '],"ndpi_plugin":"%s","suricata_geoip":"%s"}\n' "$plugin" "$geo"
	else
		echo "ndpi_plugin      $plugin"
		echo "suricata_geoip   $geo"
	fi
}

# resolve_component <id> - validates the id (5) and presence (4), then
# prints the unit. Runtime other than native is not supported yet:
# the schema rejects docker until the Docker runtime is added.
resolve_component() {
	local id="$1"
	in_list "$id" "${COMPONENTS[@]}" || fail 5 "unknown component: $id"
	component_listed "$id" || fail 4 "component not installed: $id"
	local unit
	unit=$(component_unit "$id")
	[[ "$(component_state "$unit")" != "absent" ]] || fail 4 "component not installed: $id"
	echo "$unit"
}

cmd_control() {
	local verb="$1"
	shift
	[[ $# -eq 1 ]] || fail 2 "$verb: exactly one <id> is needed"
	local unit
	unit=$(resolve_component "$1") || exit $?
	if [[ "$unit" == docker:* ]]; then
		docker_compose_argv
		"${DOCKER_COMPOSE_ARGV[@]}" "$verb" "${unit#docker:}" || fail 1 "$verb $1: docker compose failed"
		return 0
	fi
	systemctl "$verb" "$unit" || fail 1 "$verb $1: systemctl failed"
}

# suricata_reload_now - reload the rules of the running Suricata, native
# or in its container.
suricata_reload_now() {
	if [[ "$(component_unit suricata)" == docker:* ]]; then
		docker_suricata_reload
	else
		suricatasc -c ruleset-reload-nonblocking "$(path_suricata_socket)"
	fi
}

cmd_reload() {
	[[ $# -eq 1 ]] || fail 2 "reload: the argument suricata is needed"
	[[ "$1" == "suricata" ]] || fail 5 "reload: only suricata is supported"
	resolve_component suricata >/dev/null || exit $?
	suricata_reload_now ||
		fail 1 "reload suricata: suricatasc failed"
}

cmd_logs() {
	[[ $# -ge 1 ]] || fail 2 "logs: <id> is needed"
	local id="$1"
	shift
	local n="$LOGS_DEFAULT" follow=0 until_eof=0
	while [[ $# -gt 0 ]]; do
		case "$1" in
		-n)
			[[ $# -ge 2 ]] || fail 2 "logs: -n needs a number"
			n="$2"
			shift 2
			;;
		--follow)
			follow=1
			shift
			;;
		--until-stdin-closed)
			# For the panel: it is not root, so it cannot signal sudo to
			# stop us. It holds our stdin open while it listens and closes
			# it to end the stream, which works even when no new line comes.
			follow=1
			until_eof=1
			shift
			;;
		*) fail 2 "logs: unknown argument: $1" ;;
		esac
	done
	[[ "$n" =~ ^[0-9]{1,6}$ ]] || fail 2 "logs: N must be a number"
	# 10#: a leading zero is not octal ("08" is eight, "01750" is 1750).
	n=$((10#$n))
	((n >= 1 && n <= LOGS_MAX)) || fail 2 "logs: N from 1 to $LOGS_MAX"

	local unit
	unit=$(resolve_component "$id") || exit $?
	# logs_argv <follow:0|1> - the command that prints the component's log.
	logs_argv() {
		if [[ "$unit" == docker:* ]]; then
			docker_compose_argv
			LOGS_ARGV=("${DOCKER_COMPOSE_ARGV[@]}" logs --no-color --tail "$n")
			(($1)) && LOGS_ARGV+=(--follow)
			LOGS_ARGV+=("${unit#docker:}")
		else
			LOGS_ARGV=(journalctl -u "$unit" -n "$n" --no-pager)
			(($1)) && LOGS_ARGV+=(--follow)
		fi
		return 0
	}
	local -a LOGS_ARGV
	if ((until_eof)); then
		logs_argv 1
		"${LOGS_ARGV[@]}" &
		local jpid=$!
		# <&0: a background command otherwise gets /dev/null as stdin and
		# would see end of input at once.
		cat <&0 >/dev/null &
		local cpid=$!
		wait -n
		kill "$jpid" "$cpid" 2>/dev/null
		wait 2>/dev/null
		return 0
	fi
	if ((follow)); then
		# No pipe trap: journalctl dies of SIGPIPE when the reader closes.
		logs_argv 1
		"${LOGS_ARGV[@]}"
	else
		logs_argv 0
		"${LOGS_ARGV[@]}"
	fi
}

# ---------------------------------------------------------------- config

# config_path <name> - prints the file behind a name from the 4.5 list.
config_path() {
	case "$1" in
	suricata.yaml) path_suricata_yaml ;;
	evebox.yaml) path_evebox_yaml ;;
	ntopng.conf) path_ntopng_conf ;;
	dpistack.conf) path_conf ;;
	local.rules) path_suricata_local_rules ;;
	enable.conf) path_suricata_enable_conf ;;
	disable.conf) path_suricata_disable_conf ;;
	modify.conf) path_suricata_modify_conf ;;
	drop.conf) path_suricata_drop_conf ;;
	threshold.config) path_suricata_threshold ;;
	*) return 1 ;;
	esac
}

# ctl_lock / ctl_unlock - the installer's own lock, so a config file is
# never replaced while `install.sh` renders from it. Waits up to 30 s;
# it must not be held while the installer is started (reconfigure).
ctl_lock() {
	local lock_file
	lock_file=$(path_lock_file)
	mkdir -p "$(dirname "$lock_file")"
	exec {CTL_LOCK_FD}>"$lock_file"
	if ! flock -w 30 "$CTL_LOCK_FD"; then
		fail 1 "the installer is busy (lock $lock_file), try again later"
	fi
}

ctl_unlock() {
	exec {CTL_LOCK_FD}>&-
}

# config_commit <name> <staged-file> - backup, then atomic replace.
# Deliberately leaves the render hash in state alone: a file changed
# here counts as edited by hand, so the installer will not overwrite
# it without --force (5.4).
config_commit() {
	local name="$1" staged="$2" path mode
	path=$(config_path "$name")
	ctl_lock
	mode=$(stat -c %a "$path" 2>/dev/null || echo 644)
	backup "$path"
	atomic_write "$path" <"$staged"
	chmod "$mode" "$path"
	ctl_unlock
}

# suricata_check_set <name> <staged-file> [<staged local.rules>]
# `suricata -T` on a temporary copy of the set: the live ruleset plus
# the candidate local.rules, with the candidate suricata.yaml when that
# is what changes. A restore changes both at once: it passes the
# candidate local.rules as the third argument. Nothing outside the temp
# dir is touched.
suricata_check_set() {
	local name="$1" staged="$2" extra_rules="${3:-}" tmp yaml rc docker=0 rulepath
	[[ "$(component_unit suricata)" == docker:* ]] && docker=1
	((docker)) || command -v suricata >/dev/null 2>&1 || {
		echo "suricata is not installed" >&2
		return 4
	}
	tmp=$(mktemp -d)
	mkdir -p "$tmp/rules"
	if [[ -f "$(path_suricata_ruleset)" ]]; then
		cp "$(path_suricata_ruleset)" "$tmp/rules/suricata.rules"
	else
		: >"$tmp/rules/suricata.rules"
	fi
	[[ "$name" == "local.rules" ]] && cat "$staged" >>"$tmp/rules/suricata.rules"
	[[ -n "$extra_rules" ]] && cat "$extra_rules" >>"$tmp/rules/suricata.rules"
	yaml="$(path_suricata_yaml)"
	[[ "$name" == "suricata.yaml" ]] && yaml="$staged"
	# In docker the check runs in the same image the service uses, with the
	# scratch directory mounted at /dpistack-check.
	rulepath="$tmp/rules"
	((docker)) && rulepath="/dpistack-check/rules"
	sed "s#^default-rule-path:.*#default-rule-path: $rulepath#" "$yaml" >"$tmp/suricata.yaml" 2>/dev/null
	# The threshold file is checked in its own place: the candidate when that
	# is what changes, the live one otherwise (the yaml names an absolute path).
	local thr="$tmp/threshold.config"
	if [[ "$name" == "threshold.config" ]]; then
		cp "$staged" "$thr"
	elif [[ -f "$(path_suricata_threshold)" ]]; then
		cp "$(path_suricata_threshold)" "$thr"
	else
		: >"$thr"
	fi
	((docker)) && thr="/dpistack-check/threshold.config"
	sed -i "s#^threshold-file:.*#threshold-file: $thr#" "$tmp/suricata.yaml"
	if ((docker)); then
		docker_compose_argv
		"${DOCKER_COMPOSE_ARGV[@]}" run --rm --no-deps -v "$tmp:/dpistack-check" suricata -T -c /dpistack-check/suricata.yaml -l /dpistack-check 2>&1
	else
		suricata -T -c "$tmp/suricata.yaml" -l "$tmp" 2>&1
	fi
	rc=$?
	rm -rf "$tmp"
	((rc == 0)) || return 3
	return 0
}

# config_validate_staged <name> <staged-file> - output on stdout,
# returns 0 ok, 3 check failed, 4 component absent.
config_validate_staged() {
	local name="$1" staged="$2"
	case "$name" in
	dpistack.conf)
		# Secrets live in secrets.conf; in dpistack.conf (0644) they would
		# be readable by everyone.
		local line key
		while IFS= read -r line || [[ -n "$line" ]]; do
			key="${line%%=*}"
			if [[ "$line" == *=* && "$line" != \#* ]] && schema_is_secret "$key" 2>/dev/null; then
				echo "$key: a secret is kept in secrets.conf and cannot be changed through config-write"
				return 3
			fi
		done <"$staged"
		# Schema and cross-field checks of 4.3.
		config_reset
		config_load_defaults
		config_load_kv_file "$staged"
		# Secrets live in their own file; the cross-field checks need them.
		[[ -r "$(path_secrets)" ]] && config_load_kv_file "$(path_secrets)"
		config_validate && return 0
		return 3
		;;
	evebox.yaml | ntopng.conf)
		# A8: neither component has a config-test mode we can rely on,
		# so the only check is that the file is not empty.
		[[ -s "$staged" ]] && return 0
		echo "$name: the file is empty"
		return 3
		;;
	*) suricata_check_set "$name" "$staged" ;;
	esac
}

cmd_config_read() {
	[[ $# -eq 1 ]] || fail 2 "config-read: a file name is needed"
	local path
	path=$(config_path "$1") || fail 5 "unknown file name: $1"
	[[ -f "$path" ]] || fail 4 "file missing: $1"
	cat "$path"
}

# apply_config <name> - reloads whatever reads the file.
apply_config() {
	case "$1" in
	dpistack.conf) ctl_cmd_reconfigure ;;
	suricata.yaml)
		cmd_control restart suricata
		;;
	evebox.yaml)
		cmd_control restart evebox
		;;
	ntopng.conf)
		cmd_control restart ntopng
		;;
	threshold.config) exc_reload ;;
	*) cmd_rules_update ;;
	esac
}

cmd_config_write() {
	[[ $# -ge 1 && $# -le 2 ]] || fail 2 "config-write: <name> [--apply|--check]"
	local name="$1" apply=0 check=0
	config_path "$name" >/dev/null || fail 5 "unknown file name: $name"
	if [[ $# -eq 2 ]]; then
		case "$2" in
		--apply) apply=1 ;;
		--check) check=1 ;;
		*) fail 2 "config-write: unknown argument: $2" ;;
		esac
	fi

	local staging staged out rc
	staging=$(path_staging_dir)
	mkdir -p "$staging"
	chmod 0700 "$staging"
	staged="$staging/$name"
	(umask 077 && cat >"$staged")

	out=$(config_validate_staged "$name" "$staged")
	rc=$?
	if ((rc != 0)); then
		rm -f "$staged"
		[[ -n "$out" ]] && echo "$out"
		((rc == 4)) && fail 4 "component missing"
		fail 3 "$name: check failed, file unchanged"
	fi

	if ((check)); then
		# The panel's "Check": the verdict and the checker's own words,
		# and nothing is replaced.
		rm -f "$staged"
		[[ -n "$out" ]] && echo "$out"
		echo "$name: check passed, file unchanged"
		return 0
	fi

	config_commit "$name" "$staged"
	rm -f "$staged"
	if ((apply)); then
		apply_config "$name" || return $?
	fi
	return 0
}

cmd_config_revert() {
	[[ $# -eq 1 ]] || fail 2 "config-revert: a file name is needed"
	local name="$1" path latest mode
	path=$(config_path "$name") || fail 5 "unknown file name: $name"
	latest=$(printf '%s\n' "$(path_backups_dir)/$(basename "$path")".* | sort -V | tail -1)
	[[ -e "$latest" ]] || latest=""
	[[ -n "$latest" ]] || fail 1 "no backup for $name"
	ctl_lock
	mode=$(stat -c %a "$path" 2>/dev/null || echo 644)
	atomic_write "$path" <"$latest"
	chmod "$mode" "$path"
	ctl_unlock
	echo "restored from $latest"
}

# ctl_cmd_reconfigure [--dry-run] - the installer does the diff, the step
# selection and the re-render; it never installs packages here, because
# --force is not passed and a heavy change stops with code 3.
ctl_cmd_reconfigure() {
	[[ $# -le 1 ]] || fail 2 "reconfigure: extra arguments"
	local -a args=(reconfigure -y)
	case "${1:-}" in
	"") ;;
	--dry-run) args+=(--dry-run) ;;
	*) fail 2 "reconfigure: unknown argument: $1" ;;
	esac
	INSTALLER="$SCRIPT_DIR/install.sh"
	[[ -r "$INSTALLER" ]] || fail 1 "install.sh not found"

	# -y asks for an explicit ACCESS_CONFIRM when the access mode is not
	# localhost. An unchanged mode is already confirmed; a changed one
	# must go through install.sh reconfigure.
	local applied_access applied_bind
	applied_access=$(state_read_value "applied.ACCESS_MODE")
	applied_bind=$(state_read_value "applied.BIND_ADDR")
	if [[ -n "$applied_access" && "$applied_access" == "$(conf_get ACCESS_MODE localhost)" &&
	"${applied_bind:-auto}" == "$(conf_get BIND_ADDR auto)" ]] ||
		[[ "${DPISTACK_ACCESS_CONFIRM:-0}" == "1" ]]; then
		args+=(--set ACCESS_CONFIRM=yes)
	fi

	# Only the fixed arguments built above enter the installer. Preserve
	# the restricted caller in this process for the outer audit record.
	env -u SUDO_USER -u DPISTACK_CALLER bash "$INSTALLER" "${args[@]}"
	local rc=$?
	if ((rc == 3)); then
		echo "dpistack: this change needs a reinstall or rebuild, run: dpistack reconfigure" >&2
	fi
	return "$rc"
}

# -------------------------------------------------------------- settings
# The dashboard's settings screen (section 9): every key of the schema
# (lib/schema.sh), its value, the checks of config_validate, and the
# application of a change. The panel never edits dpistack.conf as text for
# this; it sends KEY=VALUE pairs.

SETTINGS_UNIT="dpistack-apply"

settings_json_array() {
	local IFS=',' item escaped first=1
	printf '['
	for item in $1; do
		((first)) || printf ','
		first=0
		json_escape "$item" escaped
		printf '"%s"' "$escaped"
	done
	printf ']'
}

# settings_lines_json [max] - stdin lines as a JSON array of strings (the
# last <max> of them); no interpreter besides bash.
settings_lines_json() {
	local max="${1:-200}" line first=1
	local -a all=()
	while IFS= read -r line || [[ -n "$line" ]]; do
		[[ -n "$line" ]] && all+=("$line")
	done
	local n=${#all[@]} i start=0
	((n > max)) && start=$((n - max))
	printf '['
	for ((i = start; i < n; i++)); do
		((first)) || printf ','
		first=0
		printf '"%s"' "$(json_escape "${all[i]}")"
	done
	printf ']'
}

# settings_touches_json <key> - the labels of what a change of the key touches.
settings_touches_json() {
	local step escaped first=1
	printf '['
	for step in ${SCHEMA_STEPS[$1]}; do
		((first)) || printf ','
		first=0
		json_escape "${SCHEMA_STEP_LABEL[$step]:-$step}" escaped
		printf '"%s"' "$escaped"
	done
	printf ']'
}

# settings_depends_json <key> - [{"key":K,"op":"=","values":[...]}, ...].
settings_depends_json() {
	local c k op vals first=1
	printf '['
	for c in ${SCHEMA_DEPENDS[$1]:-}; do
		if [[ "$c" == *'!='* ]]; then
			k="${c%%!=*}"
			op='!='
			vals="${c#*!=}"
		elif [[ "$c" == *'='* ]]; then
			k="${c%%=*}"
			op='='
			vals="${c#*=}"
		else
			k="${c%%\~*}"
			op='~'
			vals="${c#*\~}"
		fi
		((first)) || printf ','
		first=0
		printf '{"key":"%s","op":"%s","values":%s}' "$k" "$op" "$(settings_json_array "${vals//|/,}")"
	done
	printf ']'
}

# settings_secret_set <key> - whether secrets.conf holds a value for it.
settings_secret_set() {
	[[ -r "$(path_secrets)" ]] && grep -q "^$1=." "$(path_secrets)"
}

settings_list() {
	local json=0 key first=1 type opts min max value secret set pattern effective pending_keys pending
	local default_json secret_json file line
	# Snapshot once. Keep the first assignment and conf_get's default semantics.
	local -A saved=()
	file=$(path_conf)
	if [[ -r "$file" ]]; then
		while IFS= read -r line || [[ -n "$line" ]]; do
			[[ "$line" =~ ^([A-Z][A-Z0-9_]*)= ]] || continue
			key="${BASH_REMATCH[1]}"
			[[ -v "saved[$key]" ]] && continue
			value="${line#*=}"
			value="${value%\"}"
			saved[$key]="${value#\"}"
		done <"$file"
	fi
	[[ "${1:-}" == "--json" ]] && json=1
	# settings an update brought or that are empty (lib/pending.sh): ,KEY:kind,
	pending_keys=",$(state_read_value pending.keys),"
	if ((json)); then printf '{"keys":['; fi
	for key in "${SCHEMA_KEYS[@]}"; do
		type="${SCHEMA_TYPE[$key]}"
		secret="${SCHEMA_SECRET[$key]}"
		value=""
		set=false
		if [[ "$secret" == "yes" ]]; then
			settings_secret_set "$key" && set=true
		else
			value="${saved[$key]:-${SCHEMA_DEFAULT[$key]}}"
		fi
		if ((json == 0)); then
			if [[ "$secret" == "yes" ]]; then
				printf '%s=%s\n' "$key" "$([[ $set == true ]] && echo '(set)' || echo '(not set)')"
			else
				printf '%s=%s\n' "$key" "$value"
			fi
			continue
		fi
		((first)) || printf ','
		first=0
		opts="[]"
		min="null"
		max="null"
		if [[ "$type" == "enum" ]]; then
			opts=$(settings_json_array "${SCHEMA_OPTIONS[$key]}")
		elif [[ "$type" == "int" ]]; then
			min="${SCHEMA_OPTIONS[$key]%%..*}"
			max="${SCHEMA_OPTIONS[$key]##*..}"
		fi
		pattern="${SCHEMA_PATTERN[$key]:-}"
		effective=""
		if [[ -z "$value" ]]; then
			effective=$(schema_effective "$key")
		fi
		pending=""
		[[ "$pending_keys" =~ ,$key:([a-z]+), ]] && pending="${BASH_REMATCH[1]}"
		json_escape "${SCHEMA_DEFAULT[$key]}" default_json
		json_escape "$value" value
		json_escape "$pattern" pattern
		json_escape "$effective" effective
		secret_json=false
		[[ "$secret" == yes ]] && secret_json=true
		printf '{"key":"%s","type":"%s","options":%s,"min":%s,"max":%s,"default":"%s","level":"%s","group":"%s","weight":"%s","secret":%s,"set":%s,"value":"%s","pattern":"%s","effective":"%s","steps":' \
			"$key" "$type" "$opts" "$min" "$max" "$default_json" \
			"${SCHEMA_LEVEL[$key]}" "${SCHEMA_GROUP[$key]}" "${SCHEMA_WEIGHT[$key]}" \
			"$secret_json" "$set" \
			"$value" "$pattern" \
			"$effective"
		settings_json_array "${SCHEMA_STEPS[$key]// /,}"
		printf ',"touches":'
		settings_touches_json "$key"
		printf ',"depends":'
		settings_depends_json "$key"
		printf ',"pending":"%s"}' "$pending"
	done
	if ((json)); then printf ']}\n'; fi
}

# settings_collect_pairs <args...> - SETTINGS_PAIRS: the KEY=VALUE pairs
# from the arguments, or one per line from stdin when there are none. The
# panel uses stdin: some values (a BPF filter, a rules URL) hold characters
# that the argument check of every verb refuses, and the schema patterns
# are the check that matters for them.
settings_collect_pairs() {
	SETTINGS_PAIRS=()
	local line
	if (($# > 0)); then
		SETTINGS_PAIRS=("$@")
		return 0
	fi
	while IFS= read -r line || [[ -n "$line" ]]; do
		[[ -n "$line" ]] && SETTINGS_PAIRS+=("$line")
	done
	return 0
}

# settings_stage <KEY=VALUE...> - dpistack.conf with the pairs applied, in
# the staging directory; prints its path. Secrets and unknown keys are
# refused here (code 3) so that no later step has to care.
settings_stage() {
	local staging staged pair key value
	staging=$(path_staging_dir)
	mkdir -p "$staging"
	chmod 0700 "$staging"
	staged="$staging/dpistack.conf"
	cp "$(path_conf)" "$staged"
	for pair in "$@"; do
		[[ "$pair" == *=* ]] || fail 2 "settings: KEY=VALUE expected, got: $pair"
		key="${pair%%=*}"
		value="${pair#*=}"
		schema_known "$key" || fail 5 "unknown key: $key"
		if schema_is_secret "$key"; then
			fail 3 "$key: a secret, changed with the settings secret command"
		fi
		if [[ "$key" == FLOW_STORE_DAYS || "$key" == FLOW_STORE_MAX || "$key" == PCAP_RING_SIZE ]]; then
			value=$(store_quantity "${SCHEMA_TYPE[$key]}" "$value" || printf '%s' "$value")
		fi
		awk -v k="$key" -v v="$value" 'BEGIN{done=0} index($0, k "=")==1 {print k "=" v; done=1; next} {print} END{if(!done) print k "=" v}' \
			"$staged" >"$staged.new" && mv "$staged.new" "$staged"
	done
	echo "$staged"
}

# settings_changed <KEY=VALUE...> - the keys whose value differs from the
# current one, one per line.
settings_changed() {
	local pair key
	for pair in "$@"; do
		key="${pair%%=*}"
		[[ "$(conf_get "$key" "${SCHEMA_DEFAULT[$key]}")" == "${pair#*=}" ]] || echo "$key"
	done
}

settings_weight() {
	local key
	for key in "$@"; do
		[[ "${SCHEMA_WEIGHT[$key]}" == "heavy" ]] && {
			echo heavy
			return
		}
	done
	echo light
}

# settings_load_staged <file> - CONF as it will be after the change. The
# validation runs in a command substitution and keeps nothing, so the port
# checks load the staged file themselves.
settings_load_staged() {
	config_reset
	config_load_defaults
	config_load_kv_file "$1"
	[[ -r "$(path_secrets)" ]] && config_load_kv_file "$(path_secrets)"
	return 0
}

# settings_port_warnings <changed keys...> - lines KEY|port|holder|suggestion
# for changed port keys whose port is already taken. Reads CONF as loaded
# from the staged file by config_validate_staged.
settings_port_warnings() {
	local line key
	while IFS= read -r line; do
		[[ -z "$line" ]] && continue
		key="${line%%|*}"
		in_list "$key" "$@" && echo "$line"
	done < <(preflight_port_conflicts)
}

# settings_entry_problems <KEY=VALUE>... - the meaning checks of a value that
# a person sets, one line per problem. The saved file is not held to
# them (R210), only the keys of this change.
settings_entry_problems() {
	local pair key value
	for pair in "$@"; do
		key="${pair%%=*}"
		value="${pair#*=}"
		schema_known "$key" || continue
		schema_validate_entry "$key" "$value" || true
	done | grep . || true
}

settings_check() {
	local staged out rc changed weight errors warnings first=1 key port who suggestion kind
	settings_collect_pairs "$@"
	[[ ${#SETTINGS_PAIRS[@]} -ge 1 ]] || fail 2 "settings check: at least one KEY=VALUE is needed"
	staged=$(settings_stage "${SETTINGS_PAIRS[@]}") || exit $?
	changed=$(settings_changed "${SETTINGS_PAIRS[@]}")
	# shellcheck disable=SC2086
	weight=$(settings_weight $changed)
	out=$(config_validate_staged dpistack.conf "$staged")
	rc=$?
	if ((rc == 0)); then
		out=$(settings_entry_problems "${SETTINGS_PAIRS[@]}")
		[[ -n "$out" ]] && rc=3
	fi
	errors="[]"
	if ((rc == 0)); then
		# The one conflict of two keys that the preflight would stop on only
		# at the end of a long apply: say it now, in the panel's own words.
		settings_load_staged "$staged"
		if [[ "${CONF[SURICATA_RUNTIME]:-native}" == "docker" && "${CONF[NDPI_ENABLE]:-no}" == "yes" ]]; then
			rc=3
			out="NDPI_ENABLE: the nDPI plugin is not in the Suricata docker image; set NDPI_ENABLE=no in the same change, or keep SURICATA_RUNTIME=native"
		fi
	fi
	if ((rc != 0)); then
		errors=$(printf '%s\n' "$out" | settings_lines_json 50)
	fi
	warnings='['
	if ((rc == 0)); then
		settings_load_staged "$staged"
		# shellcheck disable=SC2086
		while IFS='|' read -r key port who suggestion kind; do
			[[ -z "$key" ]] && continue
			((first)) || warnings+=','
			first=0
			warnings+=$(printf '{"key":"%s","port":%s,"holder":"%s","suggestion":%s,"kind":"%s"}' \
				"$key" "$port" "$(json_escape "$who")" "${suggestion:-null}" "$kind")
		done < <(settings_port_warnings $changed)
	fi
	warnings+=']'
	rm -f "$staged"
	printf '{"ok":%s,"weight":"%s","changed":%s,"errors":%s,"warnings":%s}\n' \
		"$([[ $rc -eq 0 ]] && echo true || echo false)" "$weight" \
		"$(settings_json_array "$(paste -sd, <<<"$changed")")" "$errors" "$warnings"
	return "$rc"
}

settings_set() {
	local mode=commit confirm=0 arg
	local -a pairs=()
	for arg in "$@"; do
		case "$arg" in
		--apply) mode=apply ;;
		--apply-heavy) mode=heavy ;;
		--confirm-access) confirm=1 ;;
		*) pairs+=("$arg") ;;
		esac
	done
	settings_collect_pairs "${pairs[@]}"
	pairs=("${SETTINGS_PAIRS[@]}")
	[[ ${#pairs[@]} -ge 1 ]] || fail 2 "settings set: at least one KEY=VALUE is needed"
	local staged out rc changed weight warn
	staged=$(settings_stage "${pairs[@]}") || exit $?
	changed=$(settings_changed "${pairs[@]}")
	if [[ -z "$changed" ]]; then
		rm -f "$staged"
		echo "no changes"
		return 0
	fi
	# shellcheck disable=SC2086
	weight=$(settings_weight $changed)
	out=$(config_validate_staged dpistack.conf "$staged")
	rc=$?
	if ((rc == 0)); then
		out=$(settings_entry_problems "${pairs[@]}")
		[[ -n "$out" ]] && rc=3
	fi
	if ((rc != 0)); then
		rm -f "$staged"
		[[ -n "$out" ]] && echo "$out"
		fail 3 "settings: check failed, dpistack.conf unchanged"
	fi
	# A busy port is a stop with a way out: the holder and a free port.
	settings_load_staged "$staged"
	# shellcheck disable=SC2086
	warn=$(settings_port_warnings $changed | head -n 1)
	if [[ -n "$warn" ]]; then
		local key port who suggestion
		IFS='|' read -r key port who suggestion _ <<<"$warn"
		rm -f "$staged"
		fail 3 "port $port ($key) is already busy: $who${suggestion:+; free: $suggestion}"
	fi
	if [[ "$weight" == "heavy" && "$mode" == "apply" ]]; then
		rm -f "$staged"
		fail 3 "heavy change ($(paste -sd, <<<"$changed")): --apply-heavy is needed"
	fi
	if ((confirm)); then
		DPISTACK_ACCESS_CONFIRM=1
		export DPISTACK_ACCESS_CONFIRM
	fi
	config_commit dpistack.conf "$staged"
	rm -f "$staged"
	case "$mode" in
	commit) echo "dpistack.conf written, not applied" ;;
	apply)
		if ! ctl_cmd_reconfigure; then
			cmd_config_revert dpistack.conf >/dev/null
			fail 1 "reconfigure failed, dpistack.conf restored"
		fi
		;;
	heavy) settings_start_job "$confirm" ;;
	esac
}

# settings_start_job <confirm-access> - the heavy reconfigure runs as a
# transient unit: packages and builds take minutes, longer than a request.
settings_start_job() {
	local -a args=(reconfigure -y --force)
	[[ "$1" == "1" ]] && args+=(--set ACCESS_CONFIRM=yes)
	case "$(systemctl is-active "$SETTINGS_UNIT.service" 2>/dev/null)" in
	active | activating) fail 3 "applying is already running" ;;
	esac
	systemctl reset-failed "$SETTINGS_UNIT.service" >/dev/null 2>&1 || true
	systemd-run --quiet --unit="$SETTINGS_UNIT" --description="dpistack: applying settings" \
		--collect "$SCRIPT_DIR/install.sh" "${args[@]}" >/dev/null ||
		fail 1 "could not start applying"
	echo "applying started: $SETTINGS_UNIT"
}

settings_job() {
	local state result lines
	state=$(systemctl is-active "$SETTINGS_UNIT.service" 2>/dev/null || true)
	[[ -n "$state" ]] || state=unknown
	result=$(systemctl show -p Result --value "$SETTINGS_UNIT.service" 2>/dev/null || true)
	lines=$(journalctl -u "$SETTINGS_UNIT.service" -n 200 --no-pager -o cat 2>/dev/null | settings_lines_json 200)
	printf '{"state":"%s","result":"%s","log":%s}\n' "$(json_escape "$state")" "$(json_escape "${result:-}")" "$lines"
}

# settings_secret <KEY> - the value comes on stdin and never in an argument.
settings_secret() {
	[[ $# -eq 1 ]] || fail 2 "settings secret: KEY is needed"
	local key="$1" value tmp
	[[ "$key" != SNMP_CREDENTIALS ]] || fail 5 "use Network Devices"
	if ! schema_known "$key" || ! schema_is_secret "$key"; then
		fail 5 "$key: not a schema secret"
	fi
	IFS= read -r value || true
	if [[ -n "$value" ]]; then
		schema_validate_one "$key" "$value" >/dev/null || fail 3 "$key: the value does not fit"
	fi
	ctl_lock
	tmp=$(mktemp)
	if [[ -r "$(path_secrets)" ]]; then
		grep -v "^$key=" "$(path_secrets)" >"$tmp" || true
	fi
	if [[ -n "$value" ]]; then
		printf '%s=%s\n' "$key" "$value" >>"$tmp"
	fi
	atomic_write "$(path_secrets)" 0600 <"$tmp"
	rm -f "$tmp"
	ctl_unlock
	if ! ctl_cmd_reconfigure; then
		fail 1 "reconfigure failed, the secret is written"
	fi
}

cmd_settings() {
	local sub="${1:-}"
	[[ $# -ge 1 ]] && shift
	case "$sub" in
	list) settings_list "$@" ;;
	check) settings_check "$@" ;;
	set) settings_set "$@" ;;
	secret) settings_secret "$@" ;;
	profile) settings_profile "$@" ;;
	job) settings_job ;;
	*) fail 2 "settings: list [--json] | check KEY=VALUE... | set [--apply|--apply-heavy] [--confirm-access] KEY=VALUE... | secret KEY | profile list|show|save|delete|apply | job" ;;
	esac
}

# ------------------------------------------------------------ self-update
#
# `dpistack self-update [--check] | run | job`: the update of dpistack itself.
# Only a release of the project's own repository is ever installed: the tag
# comes from its "latest release" document, has to be newer than the running
# version, the archive is the one GitHub builds for that tag over https and
# must carry that same version in lib/common.sh. `run` starts the update as
# the transient unit below (the panel restarts in the middle of it), `job`
# shows that unit, `apply` is what the unit runs.

SELFUPDATE_UNIT="dpistack-selfupdate"
SELFUPDATE_API="https://api.github.com/repos/FlexEbat/dpistack/releases/latest"
SELFUPDATE_ARCHIVE="https://github.com/FlexEbat/dpistack/archive/refs/tags"

# selfupdate_url <default> <override-variable> - the override exists for the
# tests only: it is honoured only when DPISTACK_ROOT is set (a sandbox).
selfupdate_url() {
	local default="$1" override="${2:-}"
	if [[ -n "${DPISTACK_ROOT:-}" && -n "$override" ]]; then
		echo "$override"
	else
		echo "$default"
	fi
}

# selfupdate_latest_tag - prints v1.2.3 of the latest release or fails.
selfupdate_latest_tag() {
	local url doc tag
	url=$(selfupdate_url "$SELFUPDATE_API" "${DPISTACK_UPDATE_API:-}")
	doc=$(curl -fsS --max-time 20 -H 'Accept: application/vnd.github+json' "$url") ||
		fail 1 "could not reach the release server"
	tag=$(printf '%s' "$doc" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
	[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 1 "the latest release has no usable version tag"
	echo "$tag"
}

# selfupdate_is_newer <tag> - 0 when the tag is a higher version than the running one.
selfupdate_is_newer() {
	local v="${1#v}"
	[[ "$v" != "$DPISTACK_VERSION" ]] &&
		[[ "$(printf '%s\n%s\n' "$v" "$DPISTACK_VERSION" | sort -V | tail -n1)" == "$v" ]]
}

selfupdate_check() {
	local tag newer=false json=0
	[[ "${1:-}" == "--json" ]] && json=1
	tag=$(selfupdate_latest_tag) || exit 1
	selfupdate_is_newer "$tag" && newer=true
	if ((json)); then
		printf '{"version":"%s","latest":"%s","update_available":%s}\n' "$DPISTACK_VERSION" "${tag#v}" "$newer"
	elif [[ "$newer" == true ]]; then
		echo "dpistack $DPISTACK_VERSION is running, ${tag#v} is available: sudo dpistack update"
	else
		echo "dpistack $DPISTACK_VERSION is the latest version"
	fi
}

# selfupdate_version_lt <a> <b> - 0 when version a is lower than version b.
selfupdate_version_lt() {
	[[ "$1" != "$2" ]] && [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" == "$1" ]]
}

# selfupdate_panel_override - prints the first drop-in of the panel unit that
# sets ExecStart (it replaces the command line the installer renders, so the
# panel keeps running with the old version and options). Nothing is printed
# when there is none. An empty "ExecStart=" line is only a reset.
selfupdate_panel_override() {
	local dir f
	dir="$(path_panel_service_unit).d"
	[[ -d "$dir" ]] || return 0
	for f in "$dir"/*.conf; do
		[[ -e "$f" ]] || continue
		if grep -Eq '^[[:space:]]*ExecStart=[^[:space:]]' "$f"; then
			echo "$f"
			return 0
		fi
	done
	return 0
}

# selfupdate_run [--panel-version X] - starts the update as its own unit. The
# panel passes the version it runs: when the installed dpistack is already the
# newest but the panel still runs an older one (an update that stopped before
# the panel was rebuilt or restarted), the same release is installed again to
# repair it, unless a drop-in of the panel unit pins the old command line, which
# no reinstall can fix and which is named instead.
selfupdate_run() {
	local tag panel_version="" repair=0
	while (($#)); do
		case "$1" in
		--panel-version)
			[[ "${2:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 2 "self-update run: --panel-version needs a version like 1.2.3"
			panel_version="$2"
			shift 2
			;;
		*) fail 2 "self-update run: unknown argument $1" ;;
		esac
	done
	tag=$(selfupdate_latest_tag) || exit 1
	if ! selfupdate_is_newer "$tag"; then
		if [[ -n "$panel_version" ]] && selfupdate_version_lt "$panel_version" "$DPISTACK_VERSION"; then
			local override
			override=$(selfupdate_panel_override)
			[[ -z "$override" ]] ||
				fail 1 "the panel runs $panel_version but dpistack $DPISTACK_VERSION is installed: $override sets ExecStart for the panel unit and replaces its command line. Move that file away, then run: systemctl daemon-reload && systemctl restart ${PANEL_SERVICE:-dpistack-panel.service}"
			repair=1
		else
			fail 3 "there is no newer release than $DPISTACK_VERSION"
		fi
	fi
	case "$(systemctl is-active "$SELFUPDATE_UNIT.service" 2>/dev/null)" in
	active | activating) fail 3 "an update is already running" ;;
	esac
	systemctl reset-failed "$SELFUPDATE_UNIT.service" >/dev/null 2>&1 || true
	local -a apply=("$SCRIPT_DIR/install.sh" self-update apply)
	((repair)) && apply+=(--repair)
	systemd-run --quiet --unit="$SELFUPDATE_UNIT" --description="dpistack: updating to ${tag#v}" \
		--collect "${apply[@]}" >/dev/null ||
		fail 1 "could not start the update"
	if ((repair)); then
		echo "repair started: the panel runs $panel_version, dpistack $DPISTACK_VERSION is installed again to rebuild and restart it: $SELFUPDATE_UNIT"
	else
		echo "update to ${tag#v} started: $SELFUPDATE_UNIT"
	fi
}

selfupdate_job() {
	local state result lines
	state=$(systemctl is-active "$SELFUPDATE_UNIT.service" 2>/dev/null || true)
	[[ -n "$state" ]] || state=unknown
	result=$(systemctl show -p Result --value "$SELFUPDATE_UNIT.service" 2>/dev/null || true)
	lines=$(journalctl -u "$SELFUPDATE_UNIT.service" -n 200 --no-pager -o cat 2>/dev/null | settings_lines_json 200)
	printf '{"state":"%s","result":"%s","log":%s}\n' "$(json_escape "$state")" "$(json_escape "${result:-}")" "$lines"
}

# selfupdate_apply - download, check, then run the NEW installer on the saved
# config: it renews the persistent command, the panel and its unit, and
# restarts what changed. The config is never rewritten with defaults.
selfupdate_fetch() {
	local tag="$1" tmp="$2" url src
	url=$(selfupdate_url "$SELFUPDATE_ARCHIVE/${tag}.tar.gz" "${DPISTACK_UPDATE_ARCHIVE:-}")
	echo "downloading $tag"
	curl -fsSL --max-time 300 -o "$tmp/src.tar.gz" "$url" || fail 1 "could not download $tag"
	# Nothing outside the target directory, whatever the archive says.
	if tar -tzf "$tmp/src.tar.gz" | grep -Eq '(^/|(^|/)\.\.(/|$))'; then
		fail 1 "the archive has an unsafe path, nothing was installed"
	fi
	src="$tmp/src"
	mkdir -p "$src"
	tar -xzf "$tmp/src.tar.gz" -C "$src" --strip-components=1 --no-same-owner ||
		fail 1 "could not unpack the archive"
	[[ -f "$src/install.sh" && -f "$src/lib/common.sh" ]] || fail 1 "the archive is not a dpistack release"
	grep -q "^DPISTACK_VERSION=\"${tag#v}\"" "$src/lib/common.sh" ||
		fail 1 "the archive does not carry the version ${tag#v}, nothing was installed"
}

# selfupdate_plan - what the newest release will do to this host, as text: it
# is downloaded and its own `migrate --plan` is read, because the running
# version cannot know what the next one migrates. Nothing is installed. The
# panel shows it in the Update dialog before the person confirms.
selfupdate_plan() {
	local tag tmp
	tag=$(selfupdate_latest_tag) || exit 1
	if ! selfupdate_is_newer "$tag"; then
		echo "there is no newer release"
		return 0
	fi
	tmp=$(mktemp -d) || fail 1 "no temporary directory"
	# shellcheck disable=SC2064
	trap "rm -rf '$tmp'" EXIT
	selfupdate_fetch "$tag" "$tmp" >/dev/null
	echo "dpistack ${tag#v} will do this on this host:"
	(cd "$tmp/src" && bash ./install.sh migrate --plan) || fail 1 "could not read the plan of ${tag#v}"
}

selfupdate_apply() {
	local tag tmp src repair=0
	[[ "${1:-}" == "--repair" ]] && repair=1
	tag=$(selfupdate_latest_tag) || exit 1
	if ! selfupdate_is_newer "$tag"; then
		if ((repair)); then
			echo "dpistack $DPISTACK_VERSION is installed but the panel runs an older version: installing $tag again"
		else
			echo "dpistack $DPISTACK_VERSION is the latest version, nothing to do"
			return 0
		fi
	fi
	tmp=$(mktemp -d) || fail 1 "no temporary directory"
	# shellcheck disable=SC2064
	trap "rm -rf '$tmp'" EXIT
	selfupdate_fetch "$tag" "$tmp"
	src="$tmp/src"
	echo "installing ${tag#v} on the saved config"
	local -a args=(install -y)
	# -y refuses a non-localhost access mode without ACCESS_CONFIRM=yes (exit 2
	# in the validation). An update changes no setting, so a mode that is the
	# one already applied stays confirmed; a mode edited by hand after the last
	# apply is not, and the validation still stops there.
	selfupdate_access_unchanged && args+=(--set ACCESS_CONFIRM=yes)
	(cd "$src" && bash ./install.sh "${args[@]}") || return $?
	# A repair reinstalls what is already installed, so the panel may see no
	# change and keep running: it is restarted here.
	if ((repair)) && [[ "$(systemctl is-active "${PANEL_SERVICE:-dpistack-panel.service}" 2>/dev/null)" == "active" ]]; then
		systemctl restart "${PANEL_SERVICE:-dpistack-panel.service}" || true
	fi
}

# selfupdate_access_unchanged - the access mode and the bind address in the
# saved config are the ones that were applied (and confirmed) last time.
selfupdate_access_unchanged() {
	local applied_access applied_bind
	applied_access=$(state_read_value "applied.ACCESS_MODE")
	applied_bind=$(state_read_value "applied.BIND_ADDR")
	[[ -n "$applied_access" && "$applied_access" == "$(conf_get ACCESS_MODE localhost)" &&
	"${applied_bind:-auto}" == "$(conf_get BIND_ADDR auto)" ]]
}

cmd_self_update() {
	local sub="${1:-}"
	[[ $# -ge 1 ]] && shift
	case "$sub" in
	"" | --check) selfupdate_check ;;
	--json | check) selfupdate_check --json ;;
	run) selfupdate_run "$@" ;;
	job) selfupdate_job ;;
	plan) selfupdate_plan ;;
	apply)
		restricted_caller && fail 2 "self-update apply: not for the panel, use run"
		selfupdate_apply "$@"
		;;
	*) fail 2 "self-update: [--check] | check | run | job | plan | apply" ;;
	esac
}

# ------------------------------------------------------------ update, migrate
#
# `dpistack update [--check] [--dry-run] [--yes]`: the update of dpistack from
# the command line, start to end. It looks for a newer release, shows what the
# new version will do to this host (the migrations and the builds it repeats:
# lib/migrate.sh), asks, then installs it on the saved config and waits for the
# end, printing what the install prints. The work runs as a transient unit
# (the same one the panel uses) so a lost ssh session does not stop it halfway.
# `dpistack migrate [--plan|--yes]` shows or does that work for the installed
# version. It happens by itself in `install` and `update`; the command is for a
# host whose files were replaced by other means.

update_usage() {
	cat <<'USAGE'
Usage: dpistack update [--check] [--dry-run] [--yes]

  (no option)  look for a newer release, show what it will do, ask, install it
  --check      only say whether a newer release exists
  --dry-run    download it and show its migration plan; nothing is installed
  --yes, -y    do not ask
USAGE
}

cmd_update() {
	local check=0 dry=0 yes=0 arg tag tmp
	local -a yes_arg=()
	restricted_caller && fail 2 "update: not for the panel, the Update button runs self-update run"
	for arg in "$@"; do
		case "$arg" in
		--check) check=1 ;;
		--dry-run) dry=1 ;;
		--yes | -y)
			yes=1
			yes_arg=(--yes)
			;;
		-h | --help)
			update_usage
			return 0
			;;
		*)
			update_usage >&2
			fail 2 "update: unknown option $arg"
			;;
		esac
	done
	tag=$(selfupdate_latest_tag) || exit 1
	if ! selfupdate_is_newer "$tag"; then
		echo "dpistack $DPISTACK_VERSION is the latest version"
		if migrate_needed; then
			echo "this host still has work from an earlier version:"
			if ((check || dry)); then
				migrate_plan
			else
				cmd_migrate ${yes_arg[@]+"${yes_arg[@]}"}
			fi
		fi
		return 0
	fi
	echo "dpistack $DPISTACK_VERSION is running, ${tag#v} is available"
	((check)) && return 0
	tmp=$(mktemp -d) || fail 1 "no temporary directory"
	# shellcheck disable=SC2064
	trap "rm -rf '$tmp'" EXIT
	selfupdate_fetch "$tag" "$tmp"
	echo "what ${tag#v} does to this host:"
	(cd "$tmp/src" && bash ./install.sh migrate --plan) || fail 1 "could not read the migration plan of ${tag#v}"
	((dry)) && return 0
	# DPISTACK_ROOT is the sandbox of the tests: nothing outside it is touched
	[[ $EUID -eq 0 || -n "${DPISTACK_ROOT:-}" ]] || fail 3 "update: run it as root: sudo dpistack update"
	if ((!yes)) && [[ -t 0 ]]; then
		local answer
		read -r -p "Install ${tag#v} now? [y/N] " answer
		[[ "${answer,,}" == y || "${answer,,}" == yes ]] || {
			echo "nothing was changed"
			return 0
		}
	elif ((!yes)); then
		fail 3 "update: no terminal to ask on, use --yes"
	fi
	# What this version adds or leaves empty in the saved settings is asked
	# here, by the new version's own installer, while there is a terminal; the
	# update itself runs without one. With --yes the defaults are listed.
	if ((yes)) || [[ ! -t 0 ]]; then
		(cd "$tmp/src" && bash ./install.sh update-keys --list) || true
	else
		(cd "$tmp/src" && DPISTACK_NO_APPLY=1 bash ./install.sh update-keys) || fail 1 "update: the questions about the new settings failed, nothing was changed"
	fi
	case "$(systemctl is-active "$SELFUPDATE_UNIT.service" 2>/dev/null)" in
	active | activating) fail 3 "an update is already running" ;;
	esac
	if [[ -z "${DPISTACK_ROOT:-}" ]] && command -v systemd-run >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
		systemctl reset-failed "$SELFUPDATE_UNIT.service" >/dev/null 2>&1 || true
		systemd-run --quiet --wait --pipe --collect --unit="$SELFUPDATE_UNIT" \
			--description="dpistack: updating to ${tag#v}" "$SCRIPT_DIR/install.sh" self-update apply
	else
		selfupdate_apply
	fi
}

# cmd_update_keys_verb [--list|--json|--yes] - the settings that are new in
# this version or empty (lib/pending.sh). The panel only reads (--json).
cmd_update_keys_verb() {
	local arg readonly=0 before after
	if restricted_caller; then
		[[ $# -eq 1 && "$1" == "--json" ]] || fail 2 "update-keys: the panel may only read: --json"
	fi
	for arg in "$@"; do
		[[ "$arg" == "--list" || "$arg" == "--json" ]] && readonly=1
	done
	if ((readonly)); then
		cmd_update_keys "$@"
		return 0
	fi
	[[ $EUID -eq 0 || -n "${DPISTACK_ROOT:-}" ]] || fail 3 "update-keys: run it as root: sudo dpistack update-keys"
	before=$(sha256sum "$(path_conf)" 2>/dev/null | cut -d' ' -f1)
	cmd_update_keys "$@"
	after=$(sha256sum "$(path_conf)" 2>/dev/null | cut -d' ' -f1)
	# The answers are applied like any change of dpistack.conf. The update asks
	# before it installs and applies everything itself (DPISTACK_NO_APPLY).
	if [[ "$before" != "$after" && -z "${DPISTACK_NO_APPLY:-}" ]]; then
		ctl_cmd_reconfigure
	fi
	return 0
}

# cmd_migrate [--plan] [--yes] - the work an upgrade left on this host. It is
# done by itself by `install` and `update`; this is the way to do it alone, for
# a host whose files were replaced by other means. It is the install on the
# saved config, so the migrations, the rebuilds and the rendering all run.
cmd_migrate() {
	local plan=0 yes=0 arg
	for arg in "$@"; do
		case "$arg" in
		--plan) plan=1 ;;
		--yes | -y) yes=1 ;;
		*) fail 2 "migrate: [--plan] [--yes]" ;;
		esac
	done
	# The plan only reads (the panel shows it before an update); doing the work
	# is not for the panel.
	((plan)) || ! restricted_caller || fail 2 "migrate: not for the panel, only --plan"
	if ((plan)) || ! migrate_needed; then
		migrate_plan
		return 0
	fi
	migrate_plan
	# DPISTACK_ROOT is the sandbox of the tests: nothing outside it is touched
	[[ $EUID -eq 0 || -n "${DPISTACK_ROOT:-}" ]] || fail 3 "migrate: run it as root: sudo dpistack migrate"
	if ((!yes)) && [[ -t 0 ]]; then
		local answer
		read -r -p "Do this now? [y/N] " answer
		[[ "${answer,,}" == y || "${answer,,}" == yes ]] || {
			echo "nothing was changed"
			return 0
		}
	elif ((!yes)); then
		fail 3 "migrate: no terminal to ask on, use --yes"
	fi
	local -a args=(install -y)
	selfupdate_access_unchanged && args+=(--set ACCESS_CONFIRM=yes)
	bash "$SCRIPT_DIR/install.sh" "${args[@]}"
}

# ----------------------------------------------------------------- iface

# iface_set_list <comma-list> - writes IFACES into dpistack.conf and
# applies it; a failed apply puts the previous file back.
# conf_apply_value <KEY> <value> - one key of dpistack.conf: checked as a
# whole, committed with a backup, applied by reconfigure; the old file comes
# back when reconfigure fails.
conf_apply_value() {
	local key="$1" value="$2" staging staged out rc
	staging=$(path_staging_dir)
	mkdir -p "$staging"
	chmod 0700 "$staging"
	staged="$staging/dpistack.conf"
	awk -v k="$key" -v v="$value" 'BEGIN{done=0} $0 ~ "^" k "=" {print k "=" v; done=1; next} {print} END{if(!done) print k "=" v}' \
		"$(path_conf)" >"$staged"

	out=$(config_validate_staged dpistack.conf "$staged")
	rc=$?
	if ((rc != 0)); then
		rm -f "$staged"
		[[ -n "$out" ]] && echo "$out"
		fail 3 "$key: check failed, file unchanged"
	fi
	config_commit dpistack.conf "$staged"
	rm -f "$staged"
	if ! ctl_cmd_reconfigure; then
		cmd_config_revert dpistack.conf >/dev/null
		fail 1 "reconfigure failed, dpistack.conf restored"
	fi
}

iface_set_list() { conf_apply_value IFACES "$1"; }

# --------------------------------------------------------------- IPS mode

mode_now() { "${DPISTACK_NOW_CMD:-date}" +%s; }

# mode_pending_deadline - epoch seconds of the rollback, empty when none.
mode_pending_deadline() {
	sed -n 's/^deadline=//p' "$(path_mode_pending)" 2>/dev/null | head -1
}

mode_cancel_timer() {
	systemctl stop "${MODE_ROLLBACK_UNIT}.timer" "${MODE_ROLLBACK_UNIT}.service" >/dev/null 2>&1 || true
	# A rollback service that failed stays loaded under the same name, and
	# the next systemd-run --unit=... would be refused ("already loaded").
	systemctl reset-failed "${MODE_ROLLBACK_UNIT}.timer" "${MODE_ROLLBACK_UNIT}.service" >/dev/null 2>&1 || true
}

# mode_check_ips_possible - everything IPS needs, or the refusal (code 3).
mode_check_ips_possible() {
	if [[ -f "$(path_bridge)" ]]; then
		if [[ "$(conf_get IPS_METHOD nfq)" != nfq ]] || ! command -v nft >/dev/null; then
			fail 3 "Bridge IPS requires IPS_METHOD=nfq and nft"
		fi
		suricata --build-info 2>/dev/null | grep -Ei 'NFQueue support:[[:space:]]+yes' >/dev/null ||
			fail 3 "Bridge IPS requires Suricata with NFQUEUE support"
	fi
	[[ "$(conf_get SURICATA_RUNTIME native)" == "native" ]] ||
		fail 3 "mode ips: only for SURICATA_RUNTIME=native"
	if [[ "$(conf_get IPS_METHOD nfq)" == "nfq" ]]; then
		[[ -n "$(ips_backend)" ]] || fail 3 "mode ips: neither iptables nor nft found (needed for the NFQUEUE queue)"
	fi
	command -v suricata >/dev/null 2>&1 || fail 4 "mode ips: suricata is not installed"
}

# mode_drop_rules_present - something can drop: a "drop" or "reject" rule in
# local.rules, or a line in drop.conf (suricata-update turns the rules it
# names into drop). Without either IPS only alerts, like IDS.
mode_drop_rules_present() {
	grep -Eqs '^[[:space:]]*(drop|reject)[[:space:]]' "$(path_suricata_local_rules)" && return 0
	grep -Eqs '^[[:space:]]*[^#[:space:]]' "$(path_suricata_drop_conf)"
}

mode_go_ids() {
	# The transient rollback service must not stop itself before cleanup.
	[[ "${1:-}" == rollback ]] || mode_cancel_timer
	local -x DPISTACK_BRIDGE_SWITCH=1
	rm -f "$(path_mode_pending)"
	# The rules go first: with no NFQUEUE jump, nothing waits for Suricata
	# while it restarts in ids mode.
	ips_fw_remove || fail 1 "could not remove the IPS queue"
	if [[ "$(conf_get SURICATA_MODE ids)" != "ids" ]]; then
		conf_apply_value SURICATA_MODE ids
	fi
}

cmd_mode_status() {
	local json=0
	[[ "${1:-}" == "--json" ]] && json=1
	local mode method deadline now remaining=0 pending=false
	mode=$(conf_get SURICATA_MODE ids)
	method=$(conf_get IPS_METHOD nfq)
	deadline=$(mode_pending_deadline)
	if [[ -n "$deadline" ]]; then
		now=$(mode_now)
		remaining=$((deadline - now))
		((remaining < 0)) && remaining=0
		pending=true
	fi
	if ((json)); then
		printf '{"mode":"%s","method":"%s","pending":%s,"remaining_sec":%d}\n' "$mode" "$method" "$pending" "$remaining"
	else
		echo "mode: $mode (method $method)"
		if gateway_pending; then
			echo "waiting for mode-confirm: ${remaining} s until gateway forwarding reverts"
		elif [[ "$pending" == "true" ]]; then
			echo "waiting for mode-confirm: ${remaining} s until the rollback to ids"
		fi
	fi
	return 0
}

cmd_mode() {
	[[ $# -ge 1 ]] || fail 2 "mode: ids|ips|status"
	local target="$1"
	shift
	case "$target" in
	status)
		cmd_mode_status "$@"
		return
		;;
	ids | ips) ;;
	*) fail 2 "mode: ids|ips|status" ;;
	esac

	local timeout="$MODE_TIMEOUT_DEFAULT"
	while (($# > 0)); do
		case "$1" in
		--confirm-timeout)
			[[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || fail 2 "mode: --confirm-timeout needs a number of seconds"
			timeout="$2"
			shift 2
			;;
		*) fail 2 "mode: unknown argument: $1" ;;
		esac
	done
	((timeout >= MODE_TIMEOUT_MIN && timeout <= MODE_TIMEOUT_MAX)) ||
		fail 2 "mode: --confirm-timeout from $MODE_TIMEOUT_MIN to $MODE_TIMEOUT_MAX seconds"

	if [[ -e "$(path_gateway)" ]] || gateway_pending; then
		fail 3 "Switch to local capture before changing protection mode"
	fi
	if [[ "$target" == "ids" ]]; then
		mode_go_ids
		echo "ids mode"
		return 0
	fi

	mode_check_ips_possible
	if [[ "$(conf_get SURICATA_MODE ids)" == "ips" && -z "$(mode_pending_deadline)" ]]; then
		echo "already in ips mode"
		return 0
	fi

	# Suricata restarts in ips first; only then do the rules start sending
	# it traffic. --queue-bypass is there for the time it is down.
	mode_cancel_timer
	local -x DPISTACK_BRIDGE_SWITCH=1
	conf_apply_value SURICATA_MODE ips
	if [[ "$(conf_get IPS_METHOD nfq)" == "nfq" ]]; then
		if ! ips_fw_apply "$(conf_get IPS_NFQ_CHAINS INPUT,OUTPUT,FORWARD)"; then
			ips_fw_remove
			conf_apply_value SURICATA_MODE ids
			fail 1 "mode ips: the firewall rules were not applied, the mode is back to ids"
		fi
	fi

	local deadline
	deadline=$(($(mode_now) + timeout))
	mkdir -p "$(path_state_dir)"
	printf 'deadline=%s\n' "$deadline" >"$(path_mode_pending)"
	if ! systemd-run --unit="$MODE_ROLLBACK_UNIT" --on-active="${timeout}s" --timer-property=AccuracySec=1s \
		"$(path_ctl_bin)" mode-rollback >/dev/null 2>&1; then
		# Without a timer there is nothing to bring the host back.
		mode_go_ids
		fail 1 "mode ips: could not start the rollback timer, the mode is back to ids"
	fi
	echo "ips mode enabled; confirm with the mode-confirm command within ${timeout} s, or it goes back to ids"
	mode_drop_rules_present ||
		echo "warning: there are no drop rules (neither in local.rules nor in drop.conf), IPS will only alert, like IDS"
}

cmd_mode_confirm() {
	[[ $# -eq 0 ]] || fail 2 "mode-confirm: no arguments"
	if gateway_pending; then
		gateway_locked gateway_confirm || fail 3 "gateway confirmation expired or unavailable"
		return 0
	fi
	local deadline
	deadline=$(mode_pending_deadline)
	[[ -n "$deadline" ]] || fail 3 "mode-confirm: nothing to confirm (there is no switch to ips or it has already rolled back)"
	if (($(mode_now) > deadline)); then
		fail 3 "mode-confirm: the confirmation time is over, the mode is going back to ids"
	fi
	mode_cancel_timer
	rm -f "$(path_mode_pending)"
	echo "ips mode confirmed"
}

# mode-rollback runs from the timer (and at boot): an unconfirmed switch
# goes back to ids, the DPISTACK rules go away.
cmd_mode_rollback() {
	if gateway_pending; then
		gateway_locked gateway_rollback || fail 1 "could not roll back gateway forwarding"
		return 0
	fi
	[[ -n "$(mode_pending_deadline)" ]] || return 0
	mode_go_ids rollback
	echo "ips mode not confirmed, back to ids"
}

cmd_fw() {
	[[ $# -eq 1 ]] || fail 2 "fw: apply|remove|restore"
	case "$1" in
	apply)
		ips_fw_apply "$(conf_get IPS_NFQ_CHAINS INPUT,OUTPUT,FORWARD)" || fail 1 "fw apply: the firewall refused"
		;;
	remove) ips_fw_remove ;;
	restore)
		if [[ -f "$(path_tunnel)" && "$(conf_get CAPTURE_TOPOLOGY local)" == tunnel ]]; then
			tunnel_create "$(conf_get CAPTURE_TUNNEL_TYPE gretap)" "$(conf_get CAPTURE_TUNNEL_LOCAL '')" \
				"$(conf_get CAPTURE_TUNNEL_REMOTE '')" "$(conf_get CAPTURE_TUNNEL_KEY '')" ||
				fail 1 "could not restore the capture tunnel"
			return 0
		fi
		if [[ -f "$(path_bridge)" && "$(conf_get CAPTURE_TOPOLOGY local)" == bridge ]]; then
			bridge_create "$(conf_get IFACES '')" || fail 1 "could not restore the capture bridge"
			# The boot unit runs before Suricata. A synchronous restart here
			# would wait for this very unit. IDS uses the same bridge YAML.
			if [[ -n "$(mode_pending_deadline)" ]]; then
				bridge_queue_remove || fail 1 "could not remove the bridge queue"
				sed 's/^SURICATA_MODE=ips$/SURICATA_MODE=ids/' "$(path_conf)" | atomic_write "$(path_conf)" ||
					fail 1 "could not save bridge IDS at boot"
				rm -f "$(path_suricata_mode_dropin)" || fail 1 "could not remove the IPS drop-in"
				systemctl daemon-reload || fail 1 "could not reload the Suricata unit"
				state_write_value applied.SURICATA_MODE ids
				rm -f "$(path_mode_pending)" || fail 1 "could not clear the pending mode"
				return 0
			fi
		fi
		# Boot: an unconfirmed switch did not survive the reboot, the rest
		# is put back as the config says.
		if [[ -n "$(mode_pending_deadline)" ]]; then
			cmd_mode_rollback
		elif [[ -f "$(path_gateway)" ]]; then
			gateway_locked gateway_restore || fail 1 "could not restore gateway forwarding"
		elif [[ "$(conf_get SURICATA_MODE ids)" == "ips" && "$(conf_get IPS_METHOD nfq)" == "nfq" ]]; then
			ips_fw_apply "$(conf_get IPS_NFQ_CHAINS INPUT,OUTPUT,FORWARD)" || fail 1 "fw restore: the firewall refused"
		elif ips_fw_present; then
			ips_fw_remove
		fi
		;;
	*) fail 2 "fw: apply|remove|restore" ;;
	esac
}

cmd_iface() {
	[[ $# -ge 1 ]] || fail 2 "iface: list|add|remove"
	local sub="$1"
	shift
	local -a current=()
	IFS=',' read -ra current <<<"$(conf_get IFACES enp2s0)"

	case "$sub" in
	list)
		[[ $# -eq 0 ]] || fail 2 "iface list: no arguments"
		case "$(conf_get CAPTURE_TOPOLOGY local)" in
		bridge) echo "$CAPTURE_BRIDGE" ;;
		tunnel) echo "$CAPTURE_TUNNEL" ;;
		*) printf '%s\n' "${current[@]}" ;;
		esac
		;;
	add)
		[[ $# -eq 1 ]] || fail 2 "iface add: an interface name is needed"
		if [[ ! "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,14}$ ]] || ! ip link show "$1" >/dev/null 2>&1; then
			fail 5 "the interface is not in the system: $1"
		fi
		if in_list "$1" "${current[@]}"; then
			echo "already in the list: $1"
			return 0
		fi
		current+=("$1")
		iface_set_list "$(
			IFS=,
			echo "${current[*]}"
		)"
		;;
	remove)
		[[ $# -eq 1 ]] || fail 2 "iface remove: an interface name is needed"
		in_list "$1" "${current[@]}" || fail 5 "the interface is not in IFACES: $1"
		((${#current[@]} > 1)) || fail 3 "cannot remove the last interface"
		local -a rest=() i
		for i in "${current[@]}"; do
			[[ "$i" == "$1" ]] || rest+=("$i")
		done
		iface_set_list "$(
			IFS=,
			echo "${rest[*]}"
		)"
		;;
	*) fail 2 "iface: unknown subcommand: $sub" ;;
	esac
}

# ----------------------------------------------------------------- rules

# rules_edit_line <name> add|remove <line> - one exact line in a
# suricata-update input file, through the same backup and atomic
# replace as config-write.
rules_edit_line() {
	local name="$1" op="$2" line="$3" path staging staged
	path=$(config_path "$name")
	staging=$(path_staging_dir)
	mkdir -p "$staging"
	chmod 0700 "$staging"
	staged="$staging/$name"
	if [[ -f "$path" ]]; then
		grep -vxF -- "$line" "$path" >"$staged" || true
	else
		: >"$staged"
	fi
	[[ "$op" == "add" ]] && printf '%s\n' "$line" >>"$staged"
	config_commit "$name" "$staged"
	rm -f "$staged"
}

cmd_rules_group() {
	[[ $# -eq 2 ]] || fail 2 "rules-group: enable|disable|drop|alert <group>"
	[[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || fail 5 "invalid group name"
	case "$1" in
	enable) rules_edit_line enable.conf add "group:$2.rules" ;;
	disable) rules_edit_line enable.conf remove "group:$2.rules" ;;
	drop) rules_edit_line drop.conf add "group:$2.rules" ;;
	alert) rules_edit_line drop.conf remove "group:$2.rules" ;;
	*) fail 2 "rules-group: enable|disable|drop|alert" ;;
	esac
}

cmd_rules_sid() {
	[[ $# -eq 2 ]] || fail 2 "rules-sid: enable|disable|drop|alert <sid>"
	[[ "$2" =~ ^[0-9]+$ ]] || fail 5 "sid must be a number"
	case "$1" in
	disable) rules_edit_line disable.conf add "$2" ;;
	enable) rules_edit_line disable.conf remove "$2" ;;
	drop) rules_edit_line drop.conf add "$2" ;;
	alert) rules_edit_line drop.conf remove "$2" ;;
	*) fail 2 "rules-sid: enable|disable|drop|alert" ;;
	esac
}

cmd_rules_sources() {
	[[ $# -ge 1 ]] || fail 2 "rules-sources: list|enable|disable|add-url|remove"
	local sub="$1" data_dir
	shift
	data_dir=$(path_rules_data_dir)
	command -v suricata-update >/dev/null 2>&1 || fail 4 "suricata-update is not installed"
	case "$sub" in
	list)
		if [[ $# -eq 1 && "$1" == "--enabled" ]]; then
			suricata-update list-enabled-sources -D "$data_dir"
			return
		fi
		[[ $# -eq 0 ]] || fail 2 "rules-sources list: no arguments or --enabled"
		suricata-update list-sources -D "$data_dir"
		;;
	enable | disable | remove)
		[[ $# -eq 1 ]] || fail 2 "rules-sources $sub: a source name is needed"
		# No leading "-": the name goes to suricata-update as an argument and
		# would be read as an option.
		[[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]] || fail 5 "invalid source name"
		suricata-update "$sub-source" -D "$data_dir" "$1"
		;;
	add-url)
		[[ $# -eq 1 ]] || fail 2 "rules-sources add-url: a URL is needed"
		[[ "$1" =~ ^https?://[A-Za-z0-9._:/@+,=-]+$ ]] || fail 5 "invalid URL"
		suricata-update add-source -D "$data_dir" \
			"dpistack-custom-$(printf '%s' "$1" | sha256sum | cut -c1-8)" "$1"
		;;
	*) fail 2 "rules-sources: unknown subcommand: $sub" ;;
	esac
}

cmd_rules_search() {
	[[ $# -eq 1 && -n "$1" ]] || fail 2 "rules-search: exactly one query is needed"
	local ruleset
	ruleset=$(path_suricata_ruleset)
	[[ -f "$ruleset" ]] || fail 4 "no rule set"
	# A number matches the sid exactly, anything else matches msg text.
	RULES_Q="$1" awk -v max="$RULES_SEARCH_MAX" '
		BEGIN { q = tolower(ENVIRON["RULES_Q"]); num = (q ~ /^[0-9]+$/) }
		/^[ \t]*#/ { next }
		{
			sid = ""; msg = ""
			if (match($0, /sid: *[0-9]+/)) { sid = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", sid) }
			if (match($0, /msg: *"[^"]*"/)) { msg = substr($0, RSTART, RLENGTH); sub(/^msg: *"/, "", msg); sub(/"$/, "", msg) }
			if (sid == "") next
			if (num ? (sid == q) : (index(tolower(msg), q) > 0)) {
				print sid "\t" msg
				if (++n >= max) exit
			}
		}' "$ruleset"
}

# cmd_rules_update - snapshot, suricata-update, suricata -T, reload;
# any failure puts the previous ruleset back. What the tools said goes to
# stdout (the last RULES_UPDATE_TAIL lines) on success and on failure, so
# the panel can show the reason: its caller keeps only the first line of
# stderr, which for suricata-update is a log header, not the cause.
RULES_UPDATE_TAIL=40

cmd_rules_update() {
	[[ $# -eq 0 ]] || fail 2 "rules-update: no arguments"
	command -v suricata-update >/dev/null 2>&1 || fail 4 "suricata-update is not installed"
	local ruleset snap log
	ruleset=$(path_suricata_ruleset)
	snap=$(mktemp)
	log=$(mktemp)
	if [[ -f "$ruleset" ]]; then
		cp -p "$ruleset" "$snap"
	else
		rm -f "$snap"
		snap=""
	fi

	local ok=1
	rules_update_argv
	"${RULES_UPDATE_ARGV[@]}" >"$log" 2>&1 || ok=0
	if ((ok)) && [[ "$(component_unit suricata)" == docker:* ]]; then
		if ! docker_suricata_test >>"$log" 2>&1; then
			echo "suricata -T did not accept the new rule set" >>"$log"
			ok=0
		fi
	elif ((ok)) && command -v suricata >/dev/null 2>&1; then
		local check_dir
		check_dir=$(mktemp -d)
		if ! suricata -T -c "$(path_suricata_yaml)" -l "$check_dir" >>"$log" 2>&1; then
			echo "suricata -T did not accept the new rule set" >>"$log"
			ok=0
		fi
		rm -rf "$check_dir"
	fi
	if ((ok)); then
		suricata_reload_now >>"$log" 2>&1 || {
			echo "reloading the rules failed" >>"$log"
			ok=0
		}
	fi
	tail -n "$RULES_UPDATE_TAIL" "$log"
	# The history keeps what suricata-update printed as numbers; a history
	# that cannot be written must not turn a good update into a failure.
	local result=failed
	((ok)) && result=ok
	rules_history_record "$result" "$log" 2>/dev/null || true
	rm -f "$log"

	if ((!ok)); then
		if [[ -n "$snap" ]]; then
			cp -p "$snap" "$ruleset"
			rm -f "$snap"
		fi
		fail 1 "rules-update failed, the previous rule set is restored"
	fi
	[[ -n "$snap" ]] && rm -f "$snap"
	return 0
}

# ------------------------------------------------------------------ test

cmd_test() {
	local which="${1:-}" json=0 dir file doc id item
	local -a names=() files=()
	dir=$(path_tests_dir)
	file=$(path_tests_history)
	case "$which" in
	history)
		[[ $# == 1 || ($# == 2 && "$2" == --json) ]] || fail 2 "test history [--json]"
		if [[ ! -s "$file" ]]; then
			echo '[]'
			return
		fi
		tail -n 10000 "$file" | jq -Rnc --arg since "$(date -u -d '90 days ago' +%FT%TZ)" '[inputs|fromjson?|objects|select(.timestamp >= $since)]|reverse'
		return
		;;
	list)
		[[ $# == 1 || ($# == 2 && "$2" == --json) ]] || fail 2 "test list [--json]"
		for item in "$dir"/custom-*.json; do [[ -f "$item" ]] && files+=("$item"); done
		jq -nc --arg schedule "$(conf_get TEST_SCHEDULE off)" --arg known "$(conf_get TEST_KNOWN_ALERT no)" --arg live "$(conf_get TEST_BT_LIVE no)" --arg url "$(conf_get TEST_HTTPS_URL https://example.com)" '{schedule:$schedule,known:($known=="yes"),live:($live=="yes"),url:$url,checks:[inputs]}' "${files[@]}" </dev/null
		return
		;;
	esac
	mkdir -p "$(path_state_dir)"
	exec {check_fd}>"$(path_state_dir)/tests.lock"
	flock -n "$check_fd" || fail 4 "tests are already running"
	case "$which" in
	add | once)
		[[ $# == 1 || ($# == 2 && "$2" == --json) ]] || fail 2 "test add|once reads JSON on stdin"
		doc=$(head -c 4097)
		((${#doc} <= 4096)) || fail 5 "check too large"
		doc=$(verify_probe validate "$doc") || fail 5 "invalid check: $doc"
		if [[ "$which" == add ]]; then
			if ! mkdir -p "$dir" || ! chmod 0700 "$dir"; then fail 1 "could not prepare tests.d"; fi
			for item in "$dir"/custom-*.json; do [[ -f "$item" ]] && files+=("$item"); done
			((${#files[@]} < 20)) || fail 5 "at most 20 saved checks"
			id="custom-$(od -An -N8 -tx1 /dev/urandom | tr -d ' ')"
			jq -c --arg id "$id" '.+{id:$id}' <<<"$doc" | atomic_write "$dir/$id.json" || fail 1 "could not save check"
			chmod 0600 "$dir/$id.json"
			cat "$dir/$id.json"
			return
		fi
		# shellcheck disable=SC2034
		VERIFY_ONCE="$doc"
		;;
	remove)
		[[ $# == 2 && "$2" =~ ^custom-[a-f0-9]{16}$ ]] || fail 5 "invalid check id"
		[[ -f "$dir/$2.json" ]] || fail 5 "no such check"
		rm "$dir/$2.json" || fail 1 "could not remove check"
		local last
		last=$(path_tests_last_json)
		if [[ -s "$last" ]]; then
			local kept
			kept=$(jq -r --arg id "$2" '[.results[]|select(.name!=$id)|tojson] | join(",\n")' "$last") || return 1
			printf '{"results":[\n%s\n]}\n' "$kept" | atomic_write "$last"
			chmod 0644 "$last"
		fi
		echo '{"ok":true}'
		return
		;;
	esac
	[[ $# -ge 1 && $# -le 2 ]] || fail 2 "test: check name [--json]"
	if [[ $# == 2 ]]; then
		[[ "$2" == --json ]] || fail 2 "test: unknown argument: $2"
		json=1
	fi
	case "$which" in
	bittorrent | https | capture | packets | fresh | local | known | dns | http | icmp | ndpi | geoip | ips | disk | clock | cert | backup | delivery-log | delivery-mail | delivery-tg | delivery-webhook | delivery-syslog | once) names=("$which") ;;
	all | scheduled)
		names=("${VERIFY_TESTS[@]}" packets fresh local known dns http icmp ndpi geoip ips disk clock cert backup)
		if [[ "$which" == scheduled ]]; then
			restricted_caller && fail 5 "only the timer may start scheduled checks"
			for item in "$dir"/custom-*.json; do
				[[ -f "$item" ]] || continue
				id=$(basename "$item" .json)
				[[ "$id" =~ ^custom-[a-f0-9]{16}$ ]] && names+=("$id")
			done
		fi
		;;
	*)
		[[ "$which" =~ ^custom-[a-f0-9]{16}$ && -f "$dir/$which.json" ]] || fail 5 "unknown test: $which"
		names=("$which")
		;;
	esac
	# shellcheck disable=SC2034 # read by lib/step_verify.sh
	VERIFY_HTTPS_URL=$(conf_get TEST_HTTPS_URL https://example.com)
	# shellcheck disable=SC2034 # read by lib/step_verify.sh
	VERIFY_BT_LIVE=$(conf_get TEST_BT_LIVE no)
	# shellcheck disable=SC2034 # read by lib/step_verify.sh
	VERIFY_IFACES=$(cmd_iface list | paste -sd, -)
	verify_run "$json" "${names[@]}" || {
		alerts_failure check
		exit 1
	}
}

# ---------------------------------------------------------------- health

# cmd_health - one watchdog run, then the same JSON it wrote.
cmd_health() {
	local json=0
	case "${1:-}" in
	"") ;;
	--json) json=1 ;;
	*) fail 2 "health: unknown argument" ;;
	esac
	[[ $# -le 1 ]] || fail 2 "health: extra arguments"
	local watch="$SCRIPT_DIR/bin/dpistack-watch"
	[[ -x "$watch" ]] || fail 4 "dpistack-watch is not installed"
	"$watch" || fail 1 "health: dpistack-watch failed"
	local file
	file=$(path_health_json)
	[[ -f "$file" ]] || fail 1 "health: $file was not created"
	if ((json)); then
		cat "$file"
	else
		jq -r '"overall: \(.overall)  (\(.ts))", (.checks[] | "\(.id)\t\(.status)\t\(.value)\t\(.detail)")' "$file" || fail 1 "health: jq is needed"
	fi
}

# ----------------------------------------------------------- panel-passwd

cmd_panel_passwd() {
	[[ $# -eq 0 ]] || fail 2 "panel-passwd: the password is read from stdin"
	local pw=""
	IFS= read -r pw || true
	[[ -n "$pw" ]] || fail 2 "panel-passwd: empty password"
	command -v argon2 >/dev/null 2>&1 || fail 1 "the argon2 package is not installed"
	panel_auth_write "$pw" || fail 1 "could not write the password hash"
	echo "panel password updated"
}

# --- runtime: what can run in Docker, and the links between parts (4.10) ---

# RUNTIME_MATRIX rows: id|docker (yes|no|follows:<id>)|why. The same table is
# in section 4.10 and docs/runtimes.md; tests/runtime_matrix.bats compares the
# ids with COMPONENTS and the docker keys with the schema.
RUNTIME_MATRIX=(
	"suricata|yes|image jasonish/suricata; no nDPI plugin in the image and no IPS (mode ips needs a native Suricata)"
	"ndpi|no|the plugin is built into a native Suricata, there is no image for it"
	"rules|follows:suricata|suricata-update runs on the host or inside the Suricata container, whichever Suricata runs in"
	"evebox|yes|image jasonish/evebox"
	"redis|follows:ntopng|the store behind ntopng, always in the same runtime as ntopng"
	"ntopng|yes|image ntop/ntopng"
	"victoriametrics|yes|image victoriametrics/victoria-metrics, only when it is the selected backend"
	"prometheus|yes|image prom/prometheus, only when it is the selected backend"
	"node_exporter|yes|image prom/node-exporter"
	"grafana|yes|image grafana/grafana-oss"
	"panel|yes|an image built on the host from the panel binary; it runs privileged with pid host and reaches dpistack through nsenter"
	"watch|no|a systemd timer that calls the dpistack of the host"
	"nginx|no|a package of the host, used only with ACCESS_MODE=nginx"
	"caddy|no|a package of the host, run by dpistack as its own service (dpistack-caddy), used only with ACCESS_MODE=caddy"
	"firewall|no|rules of the host kernel (iptables, nft, ufw, firewalld), they also guard the containers that use the host network"
	"installer|no|install.sh and the dpistack command are scripts of the host"
)

# runtime_tcp <host> <port> - something accepts a connection.
runtime_tcp() {
	# shellcheck disable=SC2016  # $1 and $2 belong to the inner shell
	timeout 2 bash -c ': </dev/tcp/$1/$2' _ "$1" "$2" 2>/dev/null
}

# runtime_state <id> - the state word of a component, absent when it is not
# listed.
runtime_state() {
	component_listed "$1" || {
		echo absent
		return
	}
	component_state "$(component_unit "$1")"
}

# runtime_link <from> <to> <what> <endpoint> <kind> - one link as JSON. ok is
# true or false when both ends run, null when one of them does not (nothing to
# check yet).
runtime_link() {
	local from="$1" to="$2" what="$3" endpoint="$4" kind="$5" ok=null
	local sf st
	sf=$(runtime_state "$from")
	st=$(runtime_state "$to")
	if [[ "$sf" == active && "$st" == active ]]; then
		case "$kind" in
		tcp)
			if runtime_tcp "${endpoint%:*}" "${endpoint##*:}"; then ok=true; else ok=false; fi
			;;
		file)
			if [[ -r "$endpoint" ]]; then ok=true; else ok=false; fi
			;;
		esac
	fi
	printf '{"from":"%s","to":"%s","what":"%s","endpoint":"%s","ok":%s}' \
		"$from" "$to" "$what" "$(json_escape "$endpoint")" "$ok"
}

runtime_links() {
	local first=1
	emit() {
		((first)) || printf ','
		first=0
		runtime_link "$@"
	}
	local host backend
	host=$(conf_get BIND_ADDR 127.0.0.1)
	[[ -z "$host" || "$host" == "0.0.0.0" ]] && host=127.0.0.1
	printf '['
	emit suricata evebox "eve.json" "$(path_suricata_eve_json)" file
	[[ "$(conf_get EVE_FILE yes)" == "yes" ]] && emit suricata panel "eve.json" "$(path_suricata_eve_json)" file
	emit redis ntopng "redis" "127.0.0.1:6379" tcp
	backend=$(conf_get METRICS_BACKEND none)
	if [[ "$backend" != none ]]; then
		local bport pport
		bport=$(conf_get METRICS_BACKEND_PORT "")
		[[ -n "$bport" ]] || { [[ "$backend" == victoriametrics ]] && bport=8428 || bport=9090; }
		pport=$(conf_get PANEL_PORT 9800)
		[[ "$(conf_get ACCESS_MODE localhost)" == nginx ]] && pport=$((pport + 10000))
		emit panel "$backend" "metrics scrape" "$host:$pport" tcp
		emit node_exporter "$backend" "metrics scrape" "$host:$(conf_get NODE_EXPORTER_PORT 9100)" tcp
		emit "$backend" grafana "data source" "$host:$bport" tcp
	fi
	printf ']'
}

cmd_runtime() {
	local json=0
	case "${1:-}" in
	"") ;;
	--json) json=1 ;;
	*) fail 2 "runtime: unknown argument" ;;
	esac
	[[ $# -le 1 ]] || fail 2 "runtime: extra arguments"

	local row id docker why current first=1 mixed natives=0 dockers=0
	local out=""
	for row in "${RUNTIME_MATRIX[@]}"; do
		IFS='|' read -r id docker why <<<"$row"
		current=native
		if in_list "$id" "${COMPONENTS[@]}" && [[ "$id" != watch && "$id" != rules ]]; then
			component_listed "$id" || continue
			current=$(component_runtime "$id")
		elif [[ "$id" == rules ]]; then
			current=$(component_runtime suricata)
		fi
		if [[ "$id" =~ ^(suricata|evebox|ntopng|redis|victoriametrics|prometheus|node_exporter|grafana|panel)$ ]]; then
			[[ "$current" == docker ]] && dockers=$((dockers + 1)) || natives=$((natives + 1))
		fi
		if ((json)); then
			((first)) || out+=","
			first=0
			out+=$(printf '{"id":"%s","docker":"%s","runtime":"%s","why":"%s"}' "$id" "$docker" "$current" "$(json_escape "$why")")
		else
			out+=$(printf '%-16s docker=%-16s now=%-7s %s' "$id" "$docker" "$current" "$why")$'\n'
		fi
	done
	((dockers > 0 && natives > 0)) && mixed=true || mixed=false
	if ((json)); then
		printf '{"components":[%s],"mixed":%s,"links":%s}\n' "$out" "$mixed" "$(runtime_links)"
	else
		printf '%s' "$out"
		echo "mixed: $mixed (containers use the host network, so every part reaches the others on the host addresses)"
		runtime_links | jq -r '.[] | "link \(.from) -> \(.to) (\(.what), \(.endpoint)): \(.ok // "not checked")"'
	fi
}

# --- users, roles and permissions (users and roles) ---

USERS_PERMS=(view events.ack tests.run components.control rules.edit settings.edit configs.edit ips.manage backup.manage update.manage audit.view users.manage assets.edit pcap.download ai.manage)
USERS_ROLES=(viewer analyst operator admin custom)

# users_presets - the permissions of every role as one JSON object. The panel
# keeps the same table in panel/internal/auth/users.go; tests/users.bats and
# the Go tests compare the two.
users_presets() {
	local all
	all=$(printf '%s\n' "${USERS_PERMS[@]}" | jq -R . | jq -sc .)
	jq -nc --argjson all "$all" '{
		viewer: ["view"],
		analyst: ["view","events.ack","tests.run","audit.view","assets.edit"],
		operator: ["view","events.ack","tests.run","audit.view","components.control","rules.edit","assets.edit","pcap.download","ai.manage"],
		admin: $all}'
}

# users_store - writes users.json from stdin: 0640, root:dpistack.
users_store() {
	atomic_write "$(path_users)" 0640 || return 1
	if getent group dpistack >/dev/null 2>&1; then
		chown root:dpistack "$(path_users)" || return 1
	fi
}

# users_ensure - an upgrade from the one-password panel: users.json is made
# from panel.auth, the only user is admin.
users_ensure() {
	[[ -f "$(path_users)" ]] && return 0
	local hash=""
	[[ -r "$(path_panel_auth)" ]] && hash=$(head -n 1 "$(path_panel_auth)")
	[[ -n "$hash" ]] || return 0
	jq -n --arg h "$hash" --arg t "$(date -u +%FT%TZ)" \
		'{users:[{name:"admin",role:"admin",hash:$h,created:$t,disabled:false}]}' | users_store
}

users_load() {
	users_ensure || return 1
	if [[ -f "$(path_users)" ]]; then cat "$(path_users)"; else echo '{"users":[]}'; fi
}

# users_set_admin_hash <phc> - panel-passwd and the installer: the admin of
# users.json gets the hash, and is made when it is not there.
users_set_admin_hash() {
	local hash="$1"
	(
		local cur
		users_lock
		cur=$(users_load) || return 1
		jq --arg h "$hash" --arg t "$(date -u +%FT%TZ)" '
			if any(.users[]; .name=="admin") then .users |= map(if .name=="admin" then .hash=$h else . end)
			else .users += [{name:"admin",role:"admin",hash:$h,created:$t,disabled:false}] end' <<<"$cur" | users_store
	)
}

users_check_name() {
	[[ "$1" =~ ^[a-z][a-z0-9_.-]{1,31}$ ]] || fail 2 "users: a name is 2 to 32 characters: a letter first, then letters, digits, . _ -"
}

users_check_role() {
	in_list "$1" "${USERS_ROLES[@]}" || fail 2 "users: the role is one of: ${USERS_ROLES[*]}"
}

# users_perms_json <comma list> - validated permissions as a JSON array.
users_perms_json() {
	local list="$1" p
	[[ -n "$list" ]] || fail 2 "users: --perms needs at least one permission"
	local -a items
	IFS=',' read -r -a items <<<"$list"
	for p in "${items[@]}"; do
		in_list "$p" "${USERS_PERMS[@]}" || fail 2 "users: unknown permission: $p (known: ${USERS_PERMS[*]})"
	done
	printf '%s\n' "${items[@]}" | jq -R . | jq -sc 'unique'
}

# users_commit <json> - refuses a result that leaves nobody able to manage
# users, then writes it.
users_commit() {
	local json="$1" left
	left=$(jq --argjson pre "$(users_presets)" '[.users[] | select(.disabled != true)
		| (if .role=="custom" then (.perms // []) else $pre[.role] end) | select(index("users.manage"))] | length' <<<"$json")
	((left >= 1)) || fail 3 "users: the last user who may manage users cannot be removed, disabled or demoted"
	users_store <<<"$json" || fail 1 "users: could not write users.json"
}

users_read_password() {
	local pw=""
	IFS= read -r pw || true
	[[ ${#pw} -ge 8 ]] || fail 2 "users: the password (stdin) must have at least 8 characters"
	[[ "$pw" != *$'\r'* ]] || fail 2 "users: bad password"
	printf '%s' "$pw"
}

users_hash_of() {
	command -v argon2 >/dev/null 2>&1 || fail 1 "the argon2 package is not installed"
	panel_hash "$1" || fail 1 "users: could not hash the password"
}

users_exists() {
	jq -e --arg n "$2" 'any(.users[]; .name==$n)' <<<"$1" >/dev/null
}

# users_lock - one writer of users.json at a time: every verb that changes it
# reads, edits and writes the whole file, so two at once (two sign-ins that
# use the same recovery code, a sign-in and an edit of an account) would lose
# one change, or accept a code twice. Its own lock file, not the installer's:
# an install that takes minutes must not stop a sign-in. It is held until the
# shell that took it ends, so it is taken inside a subshell (cmd_users).
users_lock() {
	local lock_file
	lock_file="$(dirname "$(path_lock_file)")/dpistack-users.lock"
	mkdir -p "$(dirname "$lock_file")"
	exec {USERS_LOCK_FD}>"$lock_file"
	flock -w 30 "$USERS_LOCK_FD" || fail 1 "users: another change of users.json is running, try again later"
}

cmd_users() {
	case "${1:-}" in
	list | "") _cmd_users "$@" ;;
	*) (
		users_lock
		_cmd_users "$@"
	) || exit $? ;;
	esac
}

_cmd_users() {
	local sub="${1:-}"
	[[ $# -gt 0 ]] && shift
	local cur
	case "$sub" in
	list)
		local json=0
		case "${1:-}" in
		"") ;;
		--json) json=1 ;;
		*) fail 2 "users list: unknown argument" ;;
		esac
		cur=$(users_load) || fail 1 "users: could not read users.json"
		if ((json)); then
			jq -c --argjson pre "$(users_presets)" '{users:[.users[] | {name,role,disabled:(.disabled==true),created,two_factor:(.totp != null),
				perms:(if .role=="custom" then (.perms // []) else $pre[.role] end)}]}' <<<"$cur"
		else
			jq -r --argjson pre "$(users_presets)" '.users[] | "\(.name)\t\(.role)\t\(if .disabled==true then "disabled" else "enabled" end)\t\((if .role=="custom" then (.perms // []) else $pre[.role] end) | join(","))"' <<<"$cur"
		fi
		;;
	add)
		local name="${1:-}" role="${2:-}" perms="[]"
		[[ $# -ge 2 ]] || fail 2 "users add <name> <role> [--perms a,b]: the password is read from stdin"
		shift 2
		users_check_name "$name"
		users_check_role "$role"
		if [[ "${1:-}" == "--perms" ]]; then
			[[ "$role" == custom ]] || fail 2 "users: --perms goes with the role custom"
			perms=$(users_perms_json "${2:-}") || exit $?
			shift 2
		elif [[ "$role" == custom ]]; then
			fail 2 "users: the role custom needs --perms"
		fi
		[[ $# -eq 0 ]] || fail 2 "users add: extra arguments"
		cur=$(users_load) || fail 1 "users: could not read users.json"
		users_exists "$cur" "$name" && fail 3 "users: $name exists"
		local pw hash
		pw=$(users_read_password) || exit $?
		hash=$(users_hash_of "$pw") || exit $?
		users_commit "$(jq --arg n "$name" --arg r "$role" --argjson p "$perms" --arg h "$hash" --arg t "$(date -u +%FT%TZ)" \
			'.users += [({name:$n,role:$r,hash:$h,created:$t,disabled:false} + (if $r=="custom" then {perms:$p} else {} end))]' <<<"$cur")"
		echo "user $name added"
		;;
	passwd)
		local name="${1:-}"
		[[ $# -eq 1 ]] || fail 2 "users passwd <name>: the password is read from stdin"
		users_check_name "$name"
		cur=$(users_load) || fail 1 "users: could not read users.json"
		users_exists "$cur" "$name" || fail 4 "users: no user $name"
		local pw hash
		pw=$(users_read_password) || exit $?
		hash=$(users_hash_of "$pw") || exit $?
		users_commit "$(jq --arg n "$name" --arg h "$hash" '.users |= map(if .name==$n then .hash=$h else . end)' <<<"$cur")"
		# panel.auth is the password of admin for the old paths that read it.
		[[ "$name" == admin ]] && { printf '%s\n' "$hash" | atomic_write "$(path_panel_auth)" 0640 || true; }
		echo "password of $name updated"
		;;
	role)
		local name="${1:-}" role="${2:-}" perms="[]"
		[[ $# -ge 2 ]] || fail 2 "users role <name> <role> [--perms a,b]"
		shift 2
		users_check_name "$name"
		users_check_role "$role"
		if [[ "${1:-}" == "--perms" ]]; then
			[[ "$role" == custom ]] || fail 2 "users: --perms goes with the role custom"
			perms=$(users_perms_json "${2:-}") || exit $?
			shift 2
		elif [[ "$role" == custom ]]; then
			fail 2 "users: the role custom needs --perms"
		fi
		[[ $# -eq 0 ]] || fail 2 "users role: extra arguments"
		cur=$(users_load) || fail 1 "users: could not read users.json"
		users_exists "$cur" "$name" || fail 4 "users: no user $name"
		users_commit "$(jq --arg n "$name" --arg r "$role" --argjson p "$perms" \
			'.users |= map(if .name==$n then (.role=$r | (if $r=="custom" then .perms=$p else del(.perms) end)) else . end)' <<<"$cur")"
		echo "role of $name is $role"
		;;
	disable | enable | remove)
		local name="${1:-}"
		[[ $# -eq 1 ]] || fail 2 "users $sub <name>"
		users_check_name "$name"
		cur=$(users_load) || fail 1 "users: could not read users.json"
		users_exists "$cur" "$name" || fail 4 "users: no user $name"
		case "$sub" in
		disable) users_commit "$(jq --arg n "$name" '.users |= map(if .name==$n then .disabled=true else . end)' <<<"$cur")" ;;
		enable) users_commit "$(jq --arg n "$name" '.users |= map(if .name==$n then .disabled=false else . end)' <<<"$cur")" ;;
		remove) users_commit "$(jq --arg n "$name" '.users |= map(select(.name != $n))' <<<"$cur")" ;;
		esac
		echo "user $name: $sub done"
		;;
	totp-set)
		# The second factor of an account (task 65). JSON on stdin, never in an
		# argument: {"secret":"BASE32","recovery":["<sha256 hex>", ...]}. The
		# panel makes both and shows the recovery codes once; this only stores.
		local name="${1:-}" payload
		[[ $# -eq 1 ]] || fail 2 "users totp-set <name>: {\"secret\":...,\"recovery\":[...]} on stdin"
		users_check_name "$name"
		payload=$(head -c 8192)
		jq -e '(.secret | type == "string" and test("^[A-Z2-7]{16,128}$"))
			and (.recovery | type == "array" and length >= 1 and length <= 20 and all(.[]; type == "string" and test("^[0-9a-f]{64}$")))' <<<"$payload" >/dev/null 2>&1 ||
			fail 2 "users totp-set: the secret is Base32 (16 to 128 characters) and recovery is 1 to 20 SHA-256 hashes"
		cur=$(users_load) || fail 1 "users: could not read users.json"
		users_exists "$cur" "$name" || fail 4 "users: no user $name"
		users_commit "$(jq --arg n "$name" --arg t "$(date -u +%FT%TZ)" --argjson p "$payload" \
			'.users |= map(if .name==$n then .totp={secret:$p.secret,enabled:$t,recovery:$p.recovery} else . end)' <<<"$cur")"
		echo "two-factor sign-in of $name is on"
		;;
	totp-reset)
		local name="${1:-}"
		[[ $# -eq 1 ]] || fail 2 "users totp-reset <name>"
		users_check_name "$name"
		cur=$(users_load) || fail 1 "users: could not read users.json"
		users_exists "$cur" "$name" || fail 4 "users: no user $name"
		users_commit "$(jq --arg n "$name" '.users |= map(if .name==$n then del(.totp) else . end)' <<<"$cur")"
		echo "two-factor sign-in of $name is off"
		;;
	totp-used)
		# A recovery code was used: its hash (stdin) is removed, so it is good once.
		local name="${1:-}" h=""
		[[ $# -eq 1 ]] || fail 2 "users totp-used <name>: the hash of the recovery code on stdin"
		users_check_name "$name"
		IFS= read -r h || true
		[[ "$h" =~ ^[0-9a-f]{64}$ ]] || fail 2 "users totp-used: the hash (stdin) is 64 hex characters"
		cur=$(users_load) || fail 1 "users: could not read users.json"
		jq -e --arg n "$name" --arg h "$h" 'any(.users[]; .name==$n and ((.totp.recovery // []) | index($h)))' <<<"$cur" >/dev/null || fail 4 "users: $name has no such recovery code"
		users_commit "$(jq --arg n "$name" --arg h "$h" '.users |= map(if .name==$n then .totp.recovery |= map(select(. != $h)) else . end)' <<<"$cur")"
		echo "a recovery code of $name is used up"
		;;
	*) fail 2 "users: list | add | passwd | role | disable | enable | remove | totp-set | totp-reset | totp-used" ;;
	esac
}

# diagnose_unit <id> - a part that should run and does not: its state, the exit
# status of systemd and the last lines of its log go into the install output, so
# the reason is not hidden behind "partly applied" (v0.29.1: the installer used
# to say only that, and then "installation finished", with Suricata dead).
diagnose_unit() {
	local id="$1" unit state
	component_listed "$id" || return 1
	unit=$(component_unit "$id")
	[[ "$unit" == docker:* ]] && return 1
	state=$(component_state "$unit")
	[[ "$state" == active || "$state" == absent ]] && return 1
	echo "  $id: $unit is $state"
	systemctl show "$unit" -p Result -p ExecMainStatus 2>/dev/null | sed 's/^/    /'
	journalctl -u "$unit" -n 25 --no-pager 2>&1 | sed 's/^/    /'
	[[ "$id" == evebox ]] && evebox_diagnose_env
	return 0
}

# evebox_diagnose_env - what a start of EveBox depends on. The journal says
# only "unable to open database file" (SQLite code 14), which is the answer to
# any failed open(): a data directory or files of another owner, a directory the
# service user cannot write, a full file system or no free inodes, a temp
# directory it cannot use, a file system without the locking SQLite's WAL
# needs. Each is looked at, and the last lines say what was found.
# Inodes count only where the file system reports a total: btrfs, XFS and ZFS
# have no fixed table and `df -i` shows 0 free for them (a real btrfs host was
# told it had no inodes left).
# evebox_kernel_denials - the last lines of the kernel log in which AppArmor or
# SELinux refused something to evebox (R195: a profile denied the temp
# file of SQLite, and only the kernel log said so). Empty when there are none or
# the log cannot be read.
evebox_kernel_denials() {
	{ journalctl -k --no-pager -n 5000 2>/dev/null || dmesg 2>/dev/null; } |
		grep -iE 'apparmor="DENIED"|avc: +denied' | grep -i 'evebox' | tail -n 5 | cut -c1-300 || true
}

evebox_diagnose_env() {
	local unit="evebox.service" dir user group f fstype free inodes inodes_total probe t tmpdir tfs tfree denied
	local -a findings=()
	dir=$(path_evebox_data_dir)
	user=$(systemctl show -p User --value "$unit" 2>/dev/null || true)
	group=$(systemctl show -p Group --value "$unit" 2>/dev/null || true)
	echo "    -- what a start of evebox depends on"
	echo "    unit runs as: ${user:-root (no User=)}${group:+, group $group}"
	if [[ ! -d "$dir" ]]; then
		echo "    data directory $dir: missing"
		echo "    found: the data directory does not exist; dpistack reconfigure creates it"
		return 0
	fi
	echo "    data directory $dir: $(stat -c '%U:%G mode %a' "$dir")"
	for f in "$dir"/*; do
		[[ -e "$f" ]] && echo "      ${f##*/}: $(stat -c '%U:%G mode %a, %s bytes' "$f")"
	done
	fstype=$(stat -f -c %T "$dir" 2>/dev/null || echo unknown)
	free=$(df -Pk "$dir" 2>/dev/null | awk 'NR==2 {print $4}')
	inodes=$(df -Pi "$dir" 2>/dev/null | awk 'NR==2 {print $4}')
	inodes_total=$(df -Pi "$dir" 2>/dev/null | awk 'NR==2 {print $2}')
	if [[ "$inodes_total" =~ ^[1-9][0-9]*$ ]]; then
		echo "    file system: $fstype, ${free:-?} KiB free, ${inodes:-?} inodes free"
	else
		echo "    file system: $fstype, ${free:-?} KiB free, no fixed number of inodes"
	fi
	case "$fstype" in
	nfs | nfs4 | cifs | smb* | 9p | vboxsf)
		findings+=("the data directory is on a $fstype file system; SQLite's WAL needs working locks and shared memory there, which network and shared-folder file systems often lack")
		;;
	esac
	[[ "$free" =~ ^[0-9]+$ ]] && ((free < 51200)) && findings+=("less than 50 MiB free on the file system of $dir")
	[[ "$inodes_total" =~ ^[1-9][0-9]*$ && "$inodes" =~ ^[0-9]+$ ]] && ((inodes < 100)) && findings+=("almost no free inodes on the file system of $dir")
	if [[ -n "$user" && "$user" != root ]]; then
		if ! id "$user" >/dev/null 2>&1; then
			findings+=("the unit runs as $user, but there is no such user")
		else
			[[ "$(stat -c %U "$dir")" == "$user" ]] ||
				findings+=("the directory belongs to $(stat -c %U "$dir"), the service runs as $user")
			for f in "$dir"/*; do
				[[ -e "$f" && "$(stat -c %U "$f")" != "$user" ]] && findings+=("${f##*/} belongs to $(stat -c %U "$f"), not to $user")
			done
			if probe=$(runuser -u "$user" -- mktemp "$dir/.dpistack-probe.XXXXXX" 2>/dev/null); then
				rm -f "$probe"
				echo "    $user can create files in the directory: yes"
			else
				echo "    $user can create files in the directory: NO"
				findings+=("$user cannot create files in $dir (SQLite cannot create its -wal and -shm files)")
			fi
			# SQLite spills a big transaction (a migration of a fresh database
			# is one) into a temp file in the first of $TMPDIR, /var/tmp, /usr/tmp
			# and /tmp that the user can use; with none it fails with code 14.
			tmpdir=""
			for t in "${TMPDIR:-}" /var/tmp /usr/tmp /tmp; do
				[[ -n "$t" && -d "$t" ]] || continue
				# shellcheck disable=SC2016  # $1 belongs to the inner shell
				if runuser -u "$user" -- sh -c '[ -r "$1" ] && [ -w "$1" ] && [ -x "$1" ]' _ "$t" 2>/dev/null; then
					tmpdir="$t"
					break
				fi
			done
			if [[ -z "$tmpdir" ]]; then
				echo "    temp directory for $user: none usable"
				findings+=("$user can use none of /var/tmp, /usr/tmp and /tmp; SQLite needs one for large transactions")
			else
				tfs=$(stat -f -c %T "$tmpdir" 2>/dev/null || echo unknown)
				tfree=$(df -Pk "$tmpdir" 2>/dev/null | awk 'NR==2 {print $4}')
				echo "    temp directory for $user: $tmpdir ($tfs, ${tfree:-?} KiB free)"
				[[ "$tfree" =~ ^[0-9]+$ ]] && ((tfree < 51200)) && findings+=("less than 50 MiB free in $tmpdir, the temp directory SQLite uses")
			fi
		fi
	fi
	denied=$(evebox_kernel_denials)
	if [[ -n "$denied" ]]; then
		echo "    kernel log: a security module refused something to evebox:"
		while IFS= read -r f; do echo "      $f"; done <<<"$denied"
		findings+=("AppArmor or SELinux denied evebox an operation (lines above); allow it in the profile, and when the denied name is a SQLite temp file (etilqs_) a drop-in of evebox.service with SQLITE_TMPDIR set to the data directory moves it")
	fi
	if ((${#findings[@]})); then
		for f in "${findings[@]}"; do echo "    found: $f"; done
	else
		echo "    found: owner, permissions, space, inodes, temp directory and the kernel log look fine for the service user; if the log still says code 14, send this output and the journal"
	fi
	return 0
}

# diagnose [<id>] - the parts that should run and do not, with the reason.
cmd_diagnose() {
	local id found=0
	local -a ids=("$@")
	((${#ids[@]})) || ids=(suricata evebox ntopng redis panel victoriametrics prometheus node_exporter grafana)
	for id in "${ids[@]}"; do
		in_list "$id" "${COMPONENTS[@]}" || fail 2 "diagnose: unknown part: $id"
		diagnose_unit "$id" && found=1
	done
	((found)) || echo "every selected part is running"
	return 0
}

# ---------------------------------------------------------------- backup
# Backup and restore: one tar.gz of the configs with a manifest
# (the program version, the sha256 and the mode of every file). Logs and
# secrets.conf are not in it.

BACKUP_FILES=(dpistack.conf suricata.yaml evebox.yaml ntopng.conf local.rules enable.conf disable.conf modify.conf drop.conf threshold.config users.json)

backup_live_path() {
	case "$1" in
	users.json) path_users ;;
	*) config_path "$1" ;;
	esac
}

# backup_conf <key> - a backup key from the saved dpistack.conf (the verbs
# do not load the whole configuration), or its default.
backup_conf() {
	local key="$1" line val=""
	if [[ -r "$(path_conf)" ]]; then
		line=$(grep -E "^${key}=" "$(path_conf)" | tail -n 1)
		val="${line#*=}"
	fi
	if [[ -z "$val" ]]; then
		case "$key" in
		BACKUP_SCHEDULE) val=off ;;
		BACKUP_KEEP) val=7 ;;
		BACKUP_DIR) val=/var/backups/dpistack ;;
		esac
	fi
	printf '%s\n' "$val"
}

# backup_scheduled_dir - where the scheduled backups go (BACKUP_DIR, under
# DPISTACK_ROOT like every other path, outside the state directory).
backup_scheduled_dir() {
	printf '%s\n' "${DPISTACK_ROOT}$(backup_conf BACKUP_DIR)"
}

# backup_plain <archive> <identity-or-empty> <tmpdir> - prints the path of a
# readable tar.gz: the archive itself, or for a .age archive a decrypted copy
# in <tmpdir>. Returns 3 with the reason when an encrypted archive cannot be
# opened.
backup_plain() {
	local arc="$1" identity="$2" tmp="$3"
	if [[ "$arc" != *.age ]]; then
		printf '%s\n' "$arc"
		return 0
	fi
	[[ -n "$identity" ]] || {
		echo "the archive is encrypted: name the age key file with --identity FILE"
		return 3
	}
	[[ -r "$identity" ]] || {
		echo "the age key file cannot be read: $identity"
		return 3
	}
	command -v age >/dev/null 2>&1 || {
		echo "age is not installed here, so the archive cannot be opened"
		return 3
	}
	age -d -i "$identity" -o "$tmp/plain.tar.gz" "$arc" 2>/dev/null || {
		echo "age could not open the archive with that key"
		return 3
	}
	printf '%s\n' "$tmp/plain.tar.gz"
}

# backup_resolve <archive> - prints the path of an existing archive. A bare
# name is a file of the archives directory. The panel may only name such a
# file: it must not make root read or write a path of its choosing.
backup_resolve() {
	local arg="$1" path="$1"
	if restricted_caller; then
		[[ "$arg" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*\.tar\.gz$ ]] ||
			fail 5 "backup: the panel names an archive by its file name only"
		path="$(path_backup_archives_dir)/$arg"
	elif [[ "$arg" != */* ]]; then
		path="$(path_backup_archives_dir)/$arg"
		[[ -f "$path" ]] || path="$(backup_scheduled_dir)/$arg"
	fi
	[[ -f "$path" ]] || fail 4 "backup: no such archive: $arg"
	printf '%s\n' "$path"
}

# backup_unpack <archive> <dest> - unpacks into <dest> and checks the
# manifest. Prints the reason and returns 3 when the archive is not a sound
# backup. Only manifest.json and files/<known name> are accepted, as plain
# files, so a hand-made archive cannot write anywhere else.
backup_unpack() {
	local arc="$1" dest="$2" entry kind name want got mode
	local listing types
	listing=$(tar -tzf "$arc" 2>/dev/null) || {
		echo "not a readable tar.gz archive"
		return 3
	}
	types=$(tar -tvzf "$arc" 2>/dev/null | cut -c1 | sort -u | tr -d '\n')
	[[ "$types" =~ ^[-d]+$ ]] || {
		echo "the archive holds an entry that is not a plain file"
		return 3
	}
	while IFS= read -r entry; do
		entry="${entry%/}"
		case "$entry" in
		manifest.json | files) ;;
		files/*)
			name="${entry#files/}"
			in_list "$name" "${BACKUP_FILES[@]}" || {
				echo "unexpected entry: $entry"
				return 3
			}
			;;
		*)
			echo "unexpected entry: $entry"
			return 3
			;;
		esac
	done <<<"$listing"
	tar -xzf "$arc" -C "$dest" --no-same-owner --no-same-permissions 2>/dev/null || {
		echo "the archive cannot be unpacked"
		return 3
	}
	[[ -f "$dest/manifest.json" ]] || {
		echo "manifest.json is missing"
		return 3
	}
	jq -e '.format == 1 and (.files | type == "array") and ([.files[].name] | length == (unique | length))' \
		"$dest/manifest.json" >/dev/null 2>&1 || {
		echo "manifest.json is not valid"
		return 3
	}
	while IFS=$'\t' read -r name want mode; do
		in_list "$name" "${BACKUP_FILES[@]}" || {
			echo "the manifest names a file that is not allowed: $name"
			return 3
		}
		[[ "$mode" =~ ^[0-7]{3,4}$ ]] || {
			echo "$name: the mode in the manifest is not valid"
			return 3
		}
		[[ -f "$dest/files/$name" ]] || {
			echo "$name: the file is missing from the archive"
			return 3
		}
		got=$(sha256sum "$dest/files/$name")
		got="${got%% *}"
		[[ "$got" == "$want" ]] || {
			echo "$name: the checksum does not match the manifest"
			return 3
		}
	done < <(jq -r '.files[] | [.name, .sha256, .mode] | @tsv' "$dest/manifest.json")
	for name in "$dest"/files/*; do
		[[ -e "$name" ]] || continue
		jq -e --arg n "${name##*/}" 'any(.files[]; .name == $n)' "$dest/manifest.json" >/dev/null ||
			{
				echo "${name##*/}: the file is not in the manifest"
				return 3
			}
	done
	return 0
}

backup_create() {
	local out="" tmp name src sum dir dest ts n=1
	while (($#)); do
		case "$1" in
		--out)
			[[ $# -ge 2 ]] || fail 2 "backup create: --out needs a file name"
			out="$2"
			shift 2
			;;
		*) fail 2 "backup create: unknown argument: $1" ;;
		esac
	done
	restricted_caller && [[ -n "$out" ]] && fail 5 "backup create: --out is not available to the panel"
	dir=$(path_backup_archives_dir)
	if [[ -n "$out" ]]; then
		dest="$out"
	else
		mkdir -p "$dir"
		chmod 0750 "$dir"
		getent group dpistack >/dev/null 2>&1 && chgrp dpistack "$dir"
		ts=$(date -u +%Y%m%dT%H%M%SZ)
		dest="$dir/dpistack-backup-$ts.tar.gz"
		while [[ -e "$dest" ]]; do
			dest="$dir/dpistack-backup-$ts.$n.tar.gz"
			n=$((n + 1))
		done
	fi
	[[ -e "$dest" ]] && fail 1 "backup create: $dest exists already"
	tmp=$(mktemp -d) || fail 1 "backup create: no temporary directory"
	mkdir -p "$tmp/files"
	: >"$tmp/list"
	for name in "${BACKUP_FILES[@]}"; do
		src=$(backup_live_path "$name")
		[[ -f "$src" ]] || continue
		cp "$src" "$tmp/files/$name"
		sum=$(sha256sum "$tmp/files/$name")
		printf '%s\t%s\t%s\t%s\n' "$name" "${sum%% *}" "$(stat -c %a "$src")" "$(stat -c %s "$src")" >>"$tmp/list"
	done
	if [[ ! -s "$tmp/list" ]]; then
		rm -rf "$tmp"
		fail 1 "backup create: there is nothing to back up"
	fi
	jq -Rn --arg program "$DPISTACK_VERSION" --arg created "$(date -u +%FT%TZ)" \
		'{format: 1, program: $program, created: $created,
		files: [inputs | split("\t") | {name: .[0], sha256: .[1], mode: .[2], size: (.[3] | tonumber)}]}' \
		<"$tmp/list" >"$tmp/manifest.json" || {
		rm -rf "$tmp"
		fail 1 "backup create: the manifest cannot be written"
	}
	mkdir -p "$(dirname "$dest")"
	if ! (umask 027 && tar --owner=0 --group=0 --numeric-owner -C "$tmp" -czf "$dest.part" manifest.json files) ||
		! mv "$dest.part" "$dest"; then
		rm -rf "$tmp" "$dest.part"
		fail 1 "backup create: the archive cannot be written"
	fi
	if [[ -z "$out" ]] && getent group dpistack >/dev/null 2>&1; then
		chgrp dpistack "$dest"
	fi
	n=$(wc -l <"$tmp/list")
	rm -rf "$tmp"
	echo "$dest"
	echo "backup created: ${n//[[:space:]]/} files"
}

backup_list() {
	local json=0 dir sdir f first=1 info
	case "${1:-}" in
	"") ;;
	--json) json=1 ;;
	*) fail 2 "backup list: unknown argument: $1" ;;
	esac
	dir=$(path_backup_archives_dir)
	sdir=$(backup_scheduled_dir)
	((json)) && printf '['
	while IFS= read -r f; do
		[[ -n "$f" ]] || continue
		if [[ "$f" == *.age ]]; then
			# An encrypted archive cannot be read here: only its name and size.
			info=$(jq -cn '{encrypted: true}')
		else
			info=$(tar -xzOf "$f" manifest.json 2>/dev/null | jq -c '{program, created, files: (.files | length)}' 2>/dev/null) || info=""
			[[ -n "$info" ]] || info='{}'
		fi
		info=$(jq -c --arg name "${f##*/}" --argjson size "$(stat -c %s "$f")" '. + {name: $name, size: $size}' <<<"$info")
		if ((json)); then
			((first)) || printf ','
			printf '%s' "$info"
		else
			jq -r '"\(.name)  \(.created // (if .encrypted then "encrypted" else "?" end))  v\(.program // "?")  \(.files // 0) files  \(.size) bytes"' <<<"$info"
		fi
		first=0
	done < <(
		ls -1t "$dir"/*.tar.gz 2>/dev/null
		restricted_caller || { [[ "$sdir" == "$dir" ]] || ls -1t "$sdir"/dpistack-backup-*.tar.gz "$sdir"/dpistack-backup-*.tar.gz.age 2>/dev/null; }
	)
	((json)) && printf ']\n'
	return 0
}

backup_verify() {
	local arg arc="" identity="" tmp out rc plain
	while (($#)); do
		arg="$1"
		shift
		case "$arg" in
		--identity)
			[[ $# -ge 1 ]] || fail 2 "backup verify: --identity needs a file"
			restricted_caller && fail 5 "backup verify: --identity is not available to the panel"
			identity="$1"
			shift
			;;
		-*) fail 2 "backup verify: unknown argument: $arg" ;;
		*)
			[[ -z "$arc" ]] || fail 2 "backup verify: one archive only"
			arc="$arg"
			;;
		esac
	done
	[[ -n "$arc" ]] || fail 2 "backup verify: an archive is needed"
	arc=$(backup_resolve "$arc") || exit $?
	tmp=$(mktemp -d)
	plain=$(backup_plain "$arc" "$identity" "$tmp")
	rc=$?
	if ((rc == 0)); then
		out=$(backup_unpack "$plain" "$tmp")
		rc=$?
	else
		out="$plain"
	fi
	if ((rc != 0)); then
		rm -rf "$tmp"
		echo "$out"
		fail 3 "backup verify: ${arc##*/} is not a sound backup"
	fi
	echo "ok: $(jq -r '"\(.files | length) files, program v\(.program), made \(.created)"' "$tmp/manifest.json")"
	rm -rf "$tmp"
}

# backup_check_restored <dir> - the checks of config-write for the files of
# the archive: the schema for dpistack.conf, `suricata -T` for the set that
# the restore would leave (suricata.yaml and local.rules together), a
# non-empty file for the two configs without a checker. 0 passed, 3 failed.
backup_check_restored() {
	local dir="$1" name out rc yaml="" rules=""
	[[ -f "$dir/files/dpistack.conf" ]] && {
		out=$(config_validate_staged dpistack.conf "$dir/files/dpistack.conf")
		rc=$?
		if ((rc != 0)); then
			echo "dpistack.conf: the check failed"
			[[ -n "$out" ]] && echo "$out"
			return 3
		fi
	}
	for name in evebox.yaml ntopng.conf; do
		[[ -f "$dir/files/$name" ]] || continue
		[[ -s "$dir/files/$name" ]] || {
			echo "$name: the file is empty"
			return 3
		}
	done
	[[ -f "$dir/files/suricata.yaml" ]] && yaml="$dir/files/suricata.yaml"
	[[ -f "$dir/files/local.rules" ]] && rules="$dir/files/local.rules"
	if [[ -n "$yaml" ]]; then
		out=$(suricata_check_set suricata.yaml "$yaml" "$rules")
	elif [[ -n "$rules" ]]; then
		out=$(suricata_check_set local.rules "$rules")
	else
		return 0
	fi
	rc=$?
	case "$rc" in
	0) ;;
	4) echo "suricata is not installed here: suricata.yaml and the rules were not checked" ;;
	*)
		echo "suricata -T failed on the restored configuration"
		[[ -n "$out" ]] && echo "$out"
		return 3
		;;
	esac
	return 0
}

backup_restore() {
	local dry=0 arg arc="" tmp out rc name live mode identity="" want_identity=0 plain
	for arg in "$@"; do
		case "$arg" in
		--dry-run) dry=1 ;;
		--identity)
			want_identity=1
			;;
		-*) fail 2 "backup restore: unknown argument: $arg" ;;
		*)
			if ((want_identity)); then
				restricted_caller && fail 5 "backup restore: --identity is not available to the panel"
				identity="$arg"
				want_identity=0
				continue
			fi
			[[ -z "$arc" ]] || fail 2 "backup restore: one archive only"
			arc="$arg"
			;;
		esac
	done
	((want_identity)) && fail 2 "backup restore: --identity needs a file"
	[[ -n "$arc" ]] || fail 2 "backup restore: an archive is needed"
	arc=$(backup_resolve "$arc") || exit $?
	tmp=$(mktemp -d)
	plain=$(backup_plain "$arc" "$identity" "$tmp")
	rc=$?
	if ((rc == 0)); then
		out=$(backup_unpack "$plain" "$tmp")
		rc=$?
	else
		out="$plain"
	fi
	if ((rc != 0)); then
		rm -rf "$tmp"
		echo "$out"
		fail 3 "backup restore: ${arc##*/} is not a sound backup, nothing changed"
	fi
	out=$(backup_check_restored "$tmp")
	rc=$?
	[[ -n "$out" ]] && echo "$out"
	if ((rc != 0)); then
		rm -rf "$tmp"
		fail 3 "backup restore: the restored configuration does not pass its checks, nothing changed"
	fi

	local -a names=()
	while IFS= read -r name; do names+=("$name"); done < <(jq -r '.files[].name' "$tmp/manifest.json")
	if ((dry)); then
		for name in "${names[@]}"; do
			live=$(backup_live_path "$name")
			if [[ ! -e "$live" ]]; then
				echo "new:     $name"
			elif cmp -s "$live" "$tmp/files/$name"; then
				echo "same:    $name"
			elif [[ "$name" == users.json ]]; then
				# The accounts hold password hashes; they are not shown.
				echo "changed: $name (not shown)"
			else
				echo "changed: $name"
				diff -u --label "now/$name" --label "backup/$name" "$live" "$tmp/files/$name" | tail -n +3
			fi
		done
		rm -rf "$tmp"
		echo "dry run: nothing was changed"
		return 0
	fi

	local rb done_names=() undo
	rb="$tmp/previous"
	mkdir -p "$rb"
	ctl_lock
	for name in "${names[@]}"; do
		live=$(backup_live_path "$name")
		[[ -f "$live" ]] && cp -p "$live" "$rb/$name"
	done
	for name in "${names[@]}"; do
		live=$(backup_live_path "$name")
		mode=$(stat -c %a "$live" 2>/dev/null || jq -r --arg n "$name" '.files[] | select(.name == $n) | .mode' "$tmp/manifest.json")
		backup "$live"
		done_names+=("$name")
		if atomic_write "$live" "$mode" <"$tmp/files/$name" &&
			{ [[ "$name" != users.json ]] || ! getent group dpistack >/dev/null 2>&1 || chown root:dpistack "$live"; }; then
			continue
		fi
		# A write failed: the files already replaced (and this one) go
		# back, the others were not touched.
		for undo in "${done_names[@]}"; do
			live=$(backup_live_path "$undo")
			if [[ -f "$rb/$undo" ]]; then atomic_write "$live" <"$rb/$undo"; else rm -f "$live"; fi
		done
		ctl_unlock
		rm -rf "$tmp"
		fail 1 "backup restore: a file could not be written, the previous files are back"
	done
	ctl_unlock
	rm -rf "$tmp"
	echo "restored ${#names[@]} files; the previous ones are in $(path_backups_dir)"
	echo "next: dpistack reconfigure, then check the parts with dpistack status"
}

# backup_run - what dpistack-backup.service starts. One archive into
# BACKUP_DIR; with BACKUP_AGE_RECIPIENT set it is encrypted to that public
# key and no plain copy is left (the host can write the archive and cannot
# read it back). Then the oldest are deleted down to BACKUP_KEEP. A name
# outside dpistack-backup-*.tar.gz[.age] is never deleted.
backup_run() {
	restricted_caller && fail 5 "backup run: not for the panel"
	local dir recipient keep tmp plain name dest f n=0
	dir=$(backup_scheduled_dir)
	recipient=$(backup_conf BACKUP_AGE_RECIPIENT)
	keep=$(backup_conf BACKUP_KEEP)
	[[ "$keep" =~ ^[0-9]+$ && "$keep" -ge 1 ]] || keep=7
	if [[ -n "$recipient" ]] && ! command -v age >/dev/null 2>&1; then
		fail 1 "backup run: BACKUP_AGE_RECIPIENT is set but age is not installed"
	fi
	tmp=$(mktemp -d) || fail 1 "backup run: no temporary directory"
	plain="$tmp/backup.tar.gz"
	backup_create --out "$plain" >/dev/null || {
		rm -rf "$tmp"
		fail 1 "backup run: the archive could not be made"
	}
	name="dpistack-backup-$(date -u +%Y%m%dT%H%M%SZ).tar.gz"
	[[ -n "$recipient" ]] && name="$name.age"
	if ! mkdir -p "$dir" || ! chmod 0700 "$dir"; then
		rm -rf "$tmp"
		fail 1 "backup run: $dir cannot be made"
	fi
	dest="$dir/$name"
	if [[ -n "$recipient" ]]; then
		(umask 077 && age -r "$recipient" -o "$dest.part" "$plain") || {
			rm -rf "$tmp" "$dest.part"
			fail 1 "backup run: age could not encrypt the archive"
		}
	else
		(umask 077 && cp "$plain" "$dest.part") || {
			rm -rf "$tmp" "$dest.part"
			fail 1 "backup run: the archive could not be written to $dir"
		}
	fi
	mv "$dest.part" "$dest" || {
		rm -rf "$tmp" "$dest.part"
		fail 1 "backup run: the archive could not be written to $dir"
	}
	rm -rf "$tmp"
	# Retention: newest first, everything past BACKUP_KEEP goes.
	while IFS= read -r f; do
		[[ -n "$f" ]] || continue
		n=$((n + 1))
		((n > keep)) && rm -f -- "$f"
	done < <(ls -1t "$dir"/dpistack-backup-*.tar.gz "$dir"/dpistack-backup-*.tar.gz.age 2>/dev/null)
	echo "$dest"
	echo "backup run: kept the newest $keep of $dir"
}

# tls_known - the certificates dpistack makes or points at, one per line:
# name|cert|key|kind. kind is selfsigned (renewed here) or existing (renewed
# by whoever issued it; the panel and nginx read the new file).
tls_known() {
	local mode name kind domain found
	mode=$(conf_get ACCESS_MODE localhost)
	if [[ "$mode" == "caddy" ]]; then
		# Caddy looks after its certificates: only shown, never renewed here.
		domain=$(conf_get CADDY_DOMAIN "")
		if [[ -n "$domain" ]]; then
			found=$(find "$(path_caddy_data_dir)/caddy/certificates" -name "${domain}.crt" 2>/dev/null | head -n 1)
			echo "caddy-${domain}|${found:-$(path_caddy_data_dir)/caddy/certificates/${domain}.crt}||caddy-public"
		else
			echo "caddy-local-ca|$(path_caddy_data_dir)/caddy/pki/authorities/local/root.crt||caddy-local-ca"
		fi
	elif [[ "$mode" != "nginx" ]]; then
		case "$(conf_get PANEL_TLS selfsigned)" in
		selfsigned) echo "panel|$(path_panel_tls_cert)|$(path_panel_tls_key)|selfsigned" ;;
		existing) echo "panel|$(conf_get PANEL_CERT "")|$(conf_get PANEL_KEY "")|existing" ;;
		esac
	else
		kind=$(conf_get NGINX_TLS selfsigned)
		for name in ntopng evebox panel; do
			[[ "$(conf_get "${name^^}_ENABLE" yes)" == "yes" ]] || continue
			echo "nginx-$name|$(access_tls_cert_path "$name")|$(access_tls_key_path "$name")|$kind"
			[[ "$kind" == "existing" ]] && break
		done
	fi
}

tls_show() {
	local json=0 row name cert key kind days fp end rows=()
	[[ "${1:-}" == "--json" ]] && json=1
	while IFS='|' read -r name cert key kind; do
		[[ -n "$name" ]] || continue
		if [[ -f "$cert" ]]; then
			days=$(tls_days_left "$cert") || days=""
			fp=$(tls_fingerprint "$cert") || fp=""
			end=$(openssl x509 -in "$cert" -noout -enddate 2>/dev/null | sed 's/^notAfter=//')
		else
			days="" fp="" end=""
		fi
		rows+=("$name|$kind|$cert|${end}|${days}|${fp}")
	done < <(tls_known)
	if ((json)); then
		printf '%s\n' "${rows[@]}" | jq -R 'select(length > 0) | split("|") | {name: .[0], kind: .[1], cert: .[2], expires: .[3], days_left: (.[4] | tonumber? // null), sha256: .[5]}' | jq -sc '.'
		return 0
	fi
	if ((${#rows[@]} == 0)); then
		echo "No certificate is configured for this host yet."
		return 0
	fi
	for row in "${rows[@]}"; do
		IFS='|' read -r name kind cert end days fp <<<"$row"
		echo "$name ($kind): $cert"
		if [[ -z "$fp" ]]; then
			echo "  not found or not readable"
			continue
		fi
		echo "  expires $end (${days} days)"
		echo "  SHA-256 $fp"
		if [[ "$kind" == "caddy-local-ca" ]]; then
			echo "  this is the root of the CA of Caddy: trust it once in the browser (the certificates it signs are renewed by Caddy by itself)"
		fi
	done
}

# tls_renew - makes a new self-signed pair for each certificate that is due,
# or for all of them with --force (a new address of the host is in the new
# certificate). Certificates that were issued elsewhere are left alone.
tls_renew() {
	local force=0 name cert key kind group renewed=0 nginx_done=0
	case "${1:-}" in
	"") ;;
	--force) force=1 ;;
	*) fail 2 "tls renew [--force]" ;;
	esac
	while IFS='|' read -r name cert key kind; do
		[[ -n "$name" && "$kind" == "selfsigned" ]] || continue
		if ((!force)) && ! tls_due "$cert"; then
			continue
		fi
		group=""
		[[ "$name" == "panel" ]] && group="dpistack"
		tls_make_selfsigned "$cert" "$key" "dpistack-${name#nginx-}" "$group" || fail 1 "tls: $name: the certificate could not be made"
		echo "renewed $name: $(tls_fingerprint "$cert")"
		renewed=$((renewed + 1))
		[[ "$name" == nginx-* ]] && nginx_done=1
	done < <(tls_known)
	if ((nginx_done)) && [[ "$(systemctl is-active nginx 2>/dev/null)" == "active" ]]; then
		run systemctl reload nginx
	fi
	((renewed > 0)) || echo "nothing to renew"
	return 0
}

# tls_import <cert> <key> - puts a certificate that was issued elsewhere
# (Cloudflare origin certificate, Certbot, a company CA) where the panel and
# nginx read it, after checking it: both files are PEM, the key belongs to
# the certificate, it has not ended. The copies are
# etc/dpistack/tls/imported.crt and .key (key 0640 for the group dpistack).
# When the configuration already points at them, nothing else is needed: the
# panel reads a changed file by itself and nginx is reloaded here. When it
# does not, the settings to apply are printed (one command). This is what a
# Certbot --deploy-hook runs after each renewal.
tls_import() {
	local cert="${1:-}" key="${2:-}" dir c k pub1 pub2 days mode
	[[ -n "$cert" && -n "$key" && $# -eq 2 ]] || fail 2 "tls import CERT KEY"
	[[ "$(conf_get ACCESS_MODE localhost)" != "caddy" ]] || fail 3 "tls import: ACCESS_MODE=caddy: Caddy looks after the certificate by itself (CADDY_DOMAIN for a public one)"
	[[ -r "$cert" ]] || fail 4 "tls import: $cert cannot be read"
	[[ -r "$key" ]] || fail 4 "tls import: $key cannot be read"
	openssl x509 -in "$cert" -noout >/dev/null 2>&1 || fail 3 "tls import: $cert is not a PEM certificate"
	pub1=$(openssl x509 -in "$cert" -noout -pubkey 2>/dev/null | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum | cut -d' ' -f1)
	pub2=$(openssl pkey -in "$key" -pubout -outform DER 2>/dev/null | sha256sum | cut -d' ' -f1)
	[[ -n "$pub1" && "$pub1" == "$pub2" ]] || fail 3 "tls import: $key is not the private key of $cert (or it is encrypted with a passphrase, which the panel cannot enter)"
	days=$(tls_days_left "$cert") || days=""
	if [[ -z "$days" ]] || ((days < 0)); then
		fail 3 "tls import: $cert has expired"
	fi
	dir=$(path_panel_tls_dir)
	c="$dir/imported.crt"
	k="$dir/imported.key"
	run mkdir -p "$dir" || fail 1 "tls import: $dir cannot be made"
	# key first, then the certificate: the panel keeps the old pair while
	# the two do not match
	(umask 077 && cp "$key" "$k.new") || fail 1 "tls import: the key could not be copied"
	run chgrp dpistack "$k.new" 2>/dev/null || true
	run chmod 0640 "$k.new" || fail 1 "tls import: chmod"
	if ! cp "$cert" "$c.new" || ! run chmod 0644 "$c.new"; then
		fail 1 "tls import: the certificate could not be copied"
	fi
	if ! run mv "$k.new" "$k" || ! run mv "$c.new" "$c"; then
		fail 1 "tls import: the files could not be put in place"
	fi
	echo "imported: $(tls_fingerprint "$c") (${days} days left)"
	mode=$(conf_get ACCESS_MODE localhost)
	if [[ "$mode" == "nginx" ]]; then
		if [[ "$(conf_get NGINX_TLS selfsigned)" == "existing" && "$(conf_get NGINX_CERT "")" == "$c" && "$(conf_get NGINX_KEY "")" == "$k" ]]; then
			[[ "$(systemctl is-active nginx 2>/dev/null)" == "active" ]] && run systemctl reload nginx
			return 0
		fi
		echo "to use it: dpistack settings set NGINX_TLS=existing NGINX_CERT=$c NGINX_KEY=$k"
	else
		if [[ "$(conf_get PANEL_TLS selfsigned)" == "existing" && "$(conf_get PANEL_CERT "")" == "$c" && "$(conf_get PANEL_KEY "")" == "$k" ]]; then
			echo "the panel reads the new files by itself"
			return 0
		fi
		echo "to use it: dpistack settings set PANEL_TLS=existing PANEL_CERT=$c PANEL_KEY=$k"
	fi
	return 0
}

cmd_tls() {
	restricted_caller && fail 5 "tls: not for the panel"
	local sub="${1:-show}"
	shift || true
	case "$sub" in
	show) tls_show "$@" ;;
	renew) tls_renew "$@" ;;
	import) tls_import "$@" ;;
	*) fail 2 "tls: show [--json] | renew [--force] | import CERT KEY" ;;
	esac
}

cmd_backup() {
	local sub="${1:-}"
	[[ $# -ge 1 ]] && shift
	case "$sub" in
	create) backup_create "$@" ;;
	list) backup_list "$@" ;;
	verify) backup_verify "$@" ;;
	restore) backup_restore "$@" ;;
	run) (backup_run "$@") || {
		local rc=$?
		alerts_failure backup
		return "$rc"
	} ;;
	*) fail 2 "backup: create [--out FILE] | list [--json] | run | verify FILE [--identity KEY] | restore FILE [--dry-run] [--identity KEY]" ;;
	esac
}

# --- audit log of verbs run by hand (the audit log) ---

# audit_wanted <verb> [<subverb>] - does this call change something? Reads
# (list, status, check) are not logged.
audit_wanted() {
	local sub="${2:-}"
	case "$1" in
	assets) [[ "$sub" == tag ]] ;;
	pcap) [[ "$sub" == export ]] ;;
	start | stop | restart | reload | config-write | config-revert | self-update | update | reconfigure | rules-update | rules-group | rules-sid | mode-confirm | mode-rollback | fw | panel-passwd) return 0 ;;
	test) [[ "$sub" != list && "$sub" != history ]] ;;
	settings) [[ "$sub" == set || "$sub" == secret || ("$sub" == profile && "${3:-}" =~ ^(save|delete|apply)$) ]] ;;
	rules-sources | iface | users) [[ -n "$sub" && "$sub" != list ]] ;;
	# prune is not listed: the watchdog runs it every tick and writes its own
	# line, only when it removed something (exc_prune).
	exceptions) [[ "$sub" == add || "$sub" == remove ]] ;;
	tokens) [[ "$sub" == create || "$sub" == revoke ]] ;;
	geoip) [[ "$sub" == update ]] ;;
	alerts) [[ "$sub" == note || "$sub" == test || "$sub" == ack || "$sub" == snooze || "$sub" == resolve || "$sub" == reopen ]] ;;
	backup) [[ "$sub" == create || "$sub" == restore ]] ;;
	mode) [[ "$sub" == ids || "$sub" == ips ]] ;;
	*) return 1 ;;
	esac
}

# audit_append <user> <action> <target> <result> <detail> - one JSON line. A
# failure to write never fails the verb.
audit_append() {
	local file dir ts ip=""
	file=$(path_audit_jsonl)
	dir=$(dirname "$file")
	mkdir -p "$dir" 2>/dev/null || return 0
	ts=$(date -u +%FT%TZ)
	[[ -n "${SSH_CLIENT:-}" ]] && ip="${SSH_CLIENT%% *}"
	if [[ ! -e "$file" ]]; then
		: >"$file" 2>/dev/null || return 0
		chmod 0660 "$file" 2>/dev/null || true
		if getent passwd dpistack >/dev/null 2>&1; then
			chown dpistack:dpistack "$dir" "$file" 2>/dev/null || true
		fi
	fi
	jq -nc --arg ts "$ts" --arg user "$1" --arg ip "$ip" --arg action "$2" --arg target "$3" --arg result "$4" --arg detail "$5" \
		'{ts:$ts,user:$user,ip:$ip,action:$action,target:$target,result:$result,detail:$detail} | with_entries(select(.value != ""))' \
		>>"$file" 2>/dev/null || true
	return 0
}

# audit_detail <args...> - the arguments of a verb with every value of KEY=VALUE
# hidden: a setting can be a secret.
audit_detail() {
	local a out=()
	for a in "$@"; do
		if [[ "$a" == *=* ]]; then out+=("${a%%=*}=..."); else out+=("$a"); fi
	done
	printf '%s' "${out[*]}"
}

# audit_run <verb> <args...> - runs the verb in a subshell and logs it with
# its exit code. The panel calls the verbs through sudo as the user dpistack
# and writes its own line, so that caller is not logged twice.
audit_run() {
	local rc=0 user="${SUDO_USER:-root}" result=ok
	if [[ "$user" == dpistack ]] || ! audit_wanted "$@"; then
		ctl_dispatch "$@"
		return $?
	fi
	(ctl_dispatch "$@") || rc=$?
	case "$rc" in
	0) result=ok ;;
	3) result=denied ;; # refused: the verb saw a conflict and changed nothing
	*) result=error ;;
	esac
	audit_append "$user" "cli $1" "${2:-}" "$result" "$(audit_detail "${@:2}") (exit $rc)"
	return "$rc"
}

# --- info: where to open the web screens ---

# ctl_info_host - the address the web services answer on for the current
# ACCESS_MODE: this machine in localhost mode, otherwise BIND_ADDR when it
# is an address, else the first address of the machine.
ctl_info_host() {
	local bind
	if [[ "$(conf_get ACCESS_MODE localhost)" == "localhost" ]]; then
		echo "127.0.0.1"
		return 0
	fi
	bind=$(conf_get BIND_ADDR auto)
	if [[ "$bind" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ && "$bind" != "0.0.0.0" ]]; then
		echo "$bind"
		return 0
	fi
	hostname -I 2>/dev/null | awk '{ if ($1 != "") print $1; else print "this-host" }' | head -1
}

# cmd_info [--json] - the address of every switched-on web screen.
cmd_info() {
	local json=0 mode host scheme=http name port enabled rows=() note=""
	case "${1:-}" in
	"") ;;
	--json) json=1 ;;
	*) fail 2 "info [--json]" ;;
	esac
	mode=$(conf_get ACCESS_MODE localhost)
	host=$(ctl_info_host)
	[[ "$mode" =~ ^(nginx|caddy)$ ]] && scheme=https
	[[ "$mode" == "localhost" ]] && note="this machine only; from another one use an SSH tunnel: ssh -L <port>:127.0.0.1:<port> <this-host>"
	for name in panel evebox ntopng; do
		case "$name" in
		panel) port=$(conf_get PANEL_PORT 9800) enabled=$(conf_get PANEL_ENABLE yes) ;;
		evebox) port=$(conf_get EVEBOX_PORT 5636) enabled=$(conf_get EVEBOX_ENABLE yes) ;;
		ntopng) port=$(conf_get NTOPNG_PORT 3000) enabled=$(conf_get NTOPNG_ENABLE yes) ;;
		esac
		[[ "$enabled" == "yes" ]] || continue
		if [[ "$name" == panel && ! "$mode" =~ ^(nginx|caddy)$ ]]; then
			rows+=("$name|https://${host}:${port}")
		else
			rows+=("$name|${scheme}://${host}:${port}")
		fi
	done
	if ((json)); then
		printf '%s\n' "${rows[@]}" | jq -R 'split("|") | {id: .[0], url: .[1]}' | jq -sc --arg mode "$mode" --arg note "$note" '{access: $mode, note: $note, screens: .}'
		return 0
	fi
	echo "access mode: $mode"
	local row
	for row in "${rows[@]}"; do
		printf '  %-8s %s\n' "${row%%|*}" "${row#*|}"
	done
	[[ -n "$note" ]] && echo "note: $note"
	echo "panel sign-in: one of the users from: dpistack users list"
	return 0
}

# --- help ---

# ctl_help_overview - the same verbs as ctl_usage, grouped by what a person
# wants to do. `dpistack help`; the flat reference is `dpistack help --all`.
ctl_help_overview() {
	local prog="${CTL_PROG:-dpistack}"
	cat <<HELP
dpistack v${DPISTACK_VERSION} - Suricata, nDPI, EveBox and ntopng on one host
Usage: ${prog} <command> [arguments]     (${prog} with no command opens the menu)

Look at it
  status [--json]                 state of every component
  health [--json]                 one watchdog run: what is wrong right now
  diagnose [<part>]               the parts that do not run: state, exit status, last log lines
  logs <id> [-n N] [--follow]     the log of a component
  test <check>|all|history|list   verify capture, detection, applications and platform
  test capture                    check that other hosts are seen, not only this one
  info [--json]                   where to open the panel, EveBox and ntopng
  runtime | version | security check | alerts list | rules stats

Control it
  start|stop|restart <id>         one component (ids: ${prog} help ids)
  reload suricata                 reload the rules without stopping
  mode ids|ips | mode status      Suricata mode; ips rolls back by itself unless you run: mode confirm
  capture remote-script          print a mirror script for the sender
  iface list|add|remove [name]    capture interfaces

Rules and alerts
  rules update                    update the rules, roll back on error
  rules sources|group|sid|search|stats|history|describe|find|facets|local ...
  exceptions list|add|remove|prune   panel suppressions and engine limits
  alerts list|history|ack|resolve|reopen|snooze ...

Settings and files (which one to use: ${prog} help settings)
  settings list|check|set|secret|profile ...   one key at a time, with a check
  reconfigure [--dry-run]         apply the current dpistack.conf
  config read|write|revert|history <name>      a config file as text

People and access
  users list|add|passwd|role|disable|enable|remove
  tokens create|list|revoke       API tokens for scripts
  panel-passwd                    the panel password, from stdin

Keep it safe
  backup create|list|verify|restore
  update [--check|--dry-run|--yes] look for a newer release, show its plan, install it
  update-keys [--list|--json|--yes]  settings that are new in this version or empty: asks for them (update asks too)
  migrate [--plan|--yes]          the work an upgrade left on this host (done by update and install by themselves)
  self-update ...                 the same update as separate steps (check, run, job)

More: ${prog} <command> --help for one command; ${prog} help --all for every option of every command.
Exit codes: 0 ok, 1 error, 2 misuse, 3 refused or not available in this mode, 4 no such component, 5 a name or value that is not allowed.
Under development: dpistack is still being developed. Settings, commands and screens can change between releases.
HELP
}

ctl_help_settings() {
	cat <<'HELP'
Three ways to change a setting, from the smallest to the largest:

  settings set K=V [--apply]     one or a few keys of dpistack.conf, validated first.
                                 Without --apply the file changes, the services do not.
  reconfigure                    apply the whole current dpistack.conf: re-render the
                                 configs and restart what changed (menu on a terminal).
  config write <name> --apply    replace a whole config file (suricata.yaml, local.rules...)
                                 from stdin; hand-edited files are kept by later installs.

Look before you change: settings list | settings check K=V | reconfigure --dry-run
Go back: config revert <name> restores the latest saved version; config history lists them.
HELP
}

ctl_help_ids() {
	echo "Components: suricata evebox ntopng redis victoriametrics prometheus node_exporter grafana panel watch rules"
	echo "Config names: suricata.yaml evebox.yaml ntopng.conf dpistack.conf local.rules enable.conf disable.conf modify.conf drop.conf threshold.config"
}

# ctl_verb_help <verb> - the lines of the reference that belong to a verb.
ctl_verb_help() {
	local v="$1" out
	[[ "$v" == "rules" || "$v" == "config" ]] && v="$v-[a-z]*"
	out=$(ctl_usage | awk -v v="$v" '
		BEGIN { on = 0 }
		/^  [a-z]/ { split($0, w, /[ |]+/); on = ($0 ~ "^  " v "([ |]|$)") || index($0, "|" v " ") > 0 || ($0 ~ "^  [a-z|-]*\\|" v "[ |]") }
		/^$/ { on = 0 }
		/^[A-Z]/ { on = 0 }
		on { print }')
	if [[ -z "$out" ]]; then
		return 1
	fi
	printf '%s\n' "$out"
	echo
	echo "Exit codes: 0 ok, 1 error, 2 misuse, 3 refused or not available in this mode, 4 no such component, 5 a name or value that is not allowed."
}

# ctl_normalize <args...> - the two-word spelling of a verb (rules update,
# config read, mode confirm) is the one-word verb; the old spelling stays.
# Sets CTL_ARGS.
ctl_normalize() {
	CTL_ARGS=("$@")
	local first="${1:-}" second="${2:-}"
	case "$first" in
	rules)
		case "$second" in
		update | sources | group | sid | search | stats | history | describe | find | facets | local)
			CTL_ARGS=("rules-$second" "${@:3}")
			;;
		esac
		;;
	config)
		case "$second" in
		read | write | revert | history)
			CTL_ARGS=("config-$second" "${@:3}")
			;;
		esac
		;;
	mode)
		[[ "$second" == "confirm" ]] && CTL_ARGS=("mode-confirm" "${@:3}")
		;;
	esac
	return 0
}

ctl_cmd_help() {
	case "${1:-}" in
	"") ctl_help_overview ;;
	--all) ctl_usage ;;
	settings) ctl_help_settings ;;
	ids) ctl_help_ids ;;
	*) ctl_verb_help "$1" || fail 2 "help: no such command: $1 (dpistack help lists them)" ;;
	esac
}

# ctl_suggest <word> - "did you mean": a verb that starts with the word, or a
# verb that the word is a prefix of.
ctl_suggest() {
	local word="$1" v hits=()
	[[ -n "$word" ]] || return 0
	for v in "${CTL_ALL_VERBS[@]}"; do
		if [[ "$v" == "$word"* || "$word" == "$v"* || "${v//-/}" == "${word//-/}" ]]; then
			hits+=("$v")
		fi
	done
	((${#hits[@]})) && echo "dpistack: unknown command '$word'. Did you mean: ${hits[*]}? (dpistack help)"
	return 0
}

ctl_dispatch() {
	local cmd="$1"
	shift
	case "$cmd" in
	assets) cmd_assets "$@" ;;
	snmp) cmd_snmp "$@" ;;
	status) ctl_cmd_status "$@" ;;
	start | stop | restart) cmd_control "$cmd" "$@" ;;
	reload) cmd_reload "$@" ;;
	logs) cmd_logs "$@" ;;
	config-read) cmd_config_read "$@" ;;
	config-write) cmd_config_write "$@" ;;
	config-revert) cmd_config_revert "$@" ;;
	settings) cmd_settings "$@" ;;
	self-update) cmd_self_update "$@" ;;
	update) cmd_update "$@" ;;
	update-keys) cmd_update_keys_verb "$@" ;;
	migrate) cmd_migrate "$@" ;;
	reconfigure) ctl_cmd_reconfigure "$@" ;;
	rules-update) cmd_rules_update "$@" ;;
	rules-sources) cmd_rules_sources "$@" ;;
	rules-group) cmd_rules_group "$@" ;;
	rules-sid) cmd_rules_sid "$@" ;;
	rules-search) cmd_rules_search "$@" ;;
	exceptions) cmd_exceptions "$@" ;;
	alerts) cmd_alerts "$@" ;;
	geoip) cmd_geoip "$@" ;;
	tokens) cmd_tokens "$@" ;;
	security) cmd_security "$@" ;;
	rules-stats) rules_stats "$@" ;;
	rules-history) rules_history "$@" ;;
	rules-describe) rules_describe "$@" ;;
	rules-find) rules_find "$@" ;;
	rules-facets) rules_facets "$@" ;;
	rules-local) cmd_rules_local "$@" ;;
	config-history) config_history "$@" ;;
	capture) cmd_capture "$@" ;;
	iface) cmd_iface "$@" ;;
	mode) cmd_mode "$@" ;;
	mode-confirm) cmd_mode_confirm "$@" ;;
	ips) cmd_ips "$@" ;;
	pcap) cmd_pcap "$@" ;;
	report) cmd_report "$@" ;;
	devices) cmd_devices "$@" ;;
	mode-rollback) cmd_mode_rollback "$@" ;;
	fw) cmd_fw "$@" ;;
	panel-passwd) cmd_panel_passwd "$@" ;;
	test) cmd_test "$@" ;;
	health) cmd_health "$@" ;;
	diagnose) cmd_diagnose "$@" ;;
	runtime) cmd_runtime "$@" ;;
	users) cmd_users "$@" ;;
	backup) cmd_backup "$@" ;;
	tls) cmd_tls "$@" ;;
	version) echo "$DPISTACK_VERSION" ;;
	help) ctl_cmd_help "$@" ;;
	info) cmd_info "$@" ;;
	*)
		ctl_suggest "$cmd" >&2
		ctl_usage >&2
		exit 2
		;;
	esac
}

ctl_main() {
	if [[ $# -eq 0 ]]; then
		ctl_usage
		exit 2
	fi

	# Every argument is checked before any command runs (4.5).
	local arg
	for arg in "$@"; do
		[[ "$arg" =~ ^[A-Za-z0-9._:=/@+,\ -]*$ ]] || fail 5 "invalid characters in the argument"
	done

	# <verb> --help / -h: the lines of the reference for that verb, nothing runs.
	if [[ $# -eq 1 && ("$1" == "--help" || "$1" == "-h") ]]; then
		ctl_help_overview
		exit 0
	fi
	ctl_normalize "$@"
	if [[ "${CTL_ARGS[0]}" != "help" && ${#CTL_ARGS[@]} -le 2 && ("${CTL_ARGS[-1]}" == "--help" || "${CTL_ARGS[-1]}" == "-h") ]]; then
		ctl_verb_help "${CTL_ARGS[0]}" && exit 0
	fi
	audit_run "${CTL_ARGS[@]}"
}

# Print a script only. The operator chooses a dedicated mirror source on
# the sending host. Refuse existing qdiscs instead of replacing their rules.
cmd_capture() {
	[[ $# == 1 && "$1" == remote-script ]] || fail 2 "capture: remote-script"
	[[ "$(conf_get CAPTURE_TOPOLOGY local)" == tunnel ]] || fail 3 "capture remote-script needs CAPTURE_TOPOLOGY=tunnel"
	local kind here peer key message
	kind=$(conf_get CAPTURE_TUNNEL_TYPE gretap)
	here=$(conf_get CAPTURE_TUNNEL_LOCAL "")
	peer=$(conf_get CAPTURE_TUNNEL_REMOTE "")
	key=$(conf_get CAPTURE_TUNNEL_KEY "")
	message=$(tunnel_validate "$kind" "$here" "$peer" "$key") || fail 3 "$message"
	tunnel_args "$kind" "$peer" "$here" "$key"
	cat <<'HEADER'
#!/bin/sh
# dpistack mirror sender. Run as root on the authorized source host.
# Usage: sh mirror.sh PORT [remove]
set -eu
HEADER
	printf "sensor='%s'\nsender='%s'\n" "$here" "$peer"
	cat <<'SOURCE'
port=${1:-}
dev=dpistack-tx0
case "$port" in
    ""|lo|"$dev"|-*|*[!a-zA-Z0-9_.-]*) echo "Supply a dedicated source port" >&2; exit 2 ;;
esac
[ "$#" -le 2 ] && [ "${2:-remove}" = remove ] || exit 2
marker="dpistack:tx:$port:$sensor:$sender"
if [ "${2:-}" = remove ]; then
    ip -d -o link show dev "$dev" | awk -v m="$marker" '$NF == m {found=1} END {exit !found}' || exit 1
    for direction in ingress egress; do
        tc filter del dev "$port" "$direction" pref 49150 protocol all handle 1 matchall
    done
    if [ -z "$(tc filter show dev "$port" ingress)" ] && [ -z "$(tc filter show dev "$port" egress)" ]; then
        tc qdisc del dev "$port" clsact
    fi
    ip link delete dev "$dev"
    exit 0
fi
ip link show dev "$port" >/dev/null
route=$(ip -4 route get "$sensor" from "$sender")
uplink=$(printf '%s\n' "$route" | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1); exit}')
if [ -z "$uplink" ] || [ "$uplink" = "$port" ] || [ "$uplink" = lo ]; then
    echo "Use a source port separate from the route to the sensor" >&2
    exit 1
fi
# Never replace a tunnel, a clsact qdisc or existing filters.
SOURCE
	# shellcheck disable=SC2016 # the sender expands dev
	printf 'ip link add name "$dev"'
	printf ' %s' "${TUNNEL_ARGS[@]}"
	printf '\n'
	cat <<'SOURCE'
created=0
cleanup() {
    if [ "$created" = 1 ]; then tc qdisc del dev "$port" clsact || true; fi
    ip link delete dev "$dev" || true
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
ip link set dev "$dev" alias "$marker"
# Only change the queue on the new tunnel. Some default fq queues
# discard mirrored ingress frames carrying receive timestamps.
tc qdisc replace dev "$dev" root pfifo limit 1000
ip link set dev "$dev" up
tc qdisc add dev "$port" clsact
created=1
for direction in ingress egress; do
    tc filter add dev "$port" "$direction" pref 49150 protocol all handle 1 matchall action mirred egress mirror dev "$dev"
done
trap - EXIT HUP INT TERM
SOURCE
}

# Network operations read JSON exclusively on stdin. The unprivileged panel
# reads assets.json but cannot replace the root-owned file.
cmd_assets() {
	[[ $# == 1 && "$1" == tag ]] || fail 2 "assets tag"
	local file input next
	input=$(jq -ces 'select(length==1) | .[0] | select((.address|test("^[0-9a-fA-F:.]{2,45}$")) and
		(.tags|type=="array" and length<=16 and all(.[];type=="string" and test("^[A-Za-z0-9_-]{1,32}$"))))') || fail 5 "invalid asset"
	ctl_lock
	file=$(path_assets_json)
	[[ -e "$file" ]] || echo '{}' | atomic_write "$file" 0644 || fail 1 "cannot create assets"
	next=$(jq -ce --argjson row "$input" 'if ($row.tags|length)==0 then del(.[$row.address]) else .[$row.address]=($row.tags|unique) end' "$file") || fail 1 "invalid assets"
	printf '%s\n' "$next" | atomic_write "$file" 0644 || fail 1 "cannot save assets"
	ctl_unlock
}

cmd_snmp() {
	restricted_caller || fail 5 "internal panel operation"
	[[ $# == 1 && "$1" =~ ^(get|set|delete)$ ]] || fail 2 "snmp get|set|delete"
	local file key doc encoded input next
	input=$(jq -ces 'select(length==1) | .[0] | select(.name|test("^[A-Za-z0-9_-]{1,32}$"))' 2>/dev/null) || fail 5 "invalid device"
	key=$(jq -r .name <<<"$input")
	ctl_lock
	file=$(path_secrets)
	encoded=""
	if [[ -e "$file" ]]; then
		encoded=$(sed -n 's/^SNMP_CREDENTIALS=//p' "$file") || fail 1 "cannot read credentials"
	fi
	doc='{}'
	if [[ -n "$encoded" ]]; then
		doc=$(printf '%s' "$encoded" | base64 -d) || fail 1 "invalid credentials"
	fi
	if [[ "$1" == get ]]; then
		jq -ce --arg name "$key" '.[$name] // empty' <<<"$doc" || fail 1 "missing credentials"
		ctl_unlock
		return
	fi
	next=$(printf '%s\n' "$doc" "$input" | jq -ces --arg op "$1" '.[1] as $r | .[0] |
		if $op=="delete" then del(.[$r.name]) else .[$r.name]=($r.credentials | select(type=="object")) end' 2>/dev/null) || fail 5 "invalid credentials"
	encoded=$(printf '%s' "$next" | base64 -w0) || fail 1 "cannot encode credentials"
	local other_secrets=""
	if [[ -e "$file" ]]; then
		other_secrets=$(sed '/^SNMP_CREDENTIALS=/d' "$file") || fail 1 "cannot read credentials"
	fi
	{
		[[ -z "$other_secrets" ]] || printf '%s\n' "$other_secrets"
		[[ "$next" == '{}' ]] || printf 'SNMP_CREDENTIALS=%s\n' "$encoded"
	} | atomic_write "$file" 0600 || fail 1 "cannot save credentials"
	ctl_unlock
}
