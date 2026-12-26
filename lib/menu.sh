#!/usr/bin/env bash
# Plain-Bash text menu for `install`/`reconfigure` (section 5.0, 5.1,
# 5.3). No dialog/whiptail/ncurses/cursor codes: every screen is just
# printed again, so it works over SSH, in tmux, and stays in scrollback.

MENU_GROUPS=(capture components eve rules access metrics watch tests)
declare -A MENU_GROUP_TITLE=(
	[capture]="Capture and mode"
	[components]="Components and sources"
	[eve]="EVE and storage"
	[rules]="Rules"
	[access]="Access"
	[metrics]="Metrics"
	[watch]="Watch and alerts"
	[tests]="Tests"
)

MENU_SHOW_ADVANCED=0
MENU_FAST=0 # --fast: the quick install questions first, no guided setup
MENU_DIRTY=0
declare -A MENU_OLD_CONF # snapshot for reconfigure's "~" marker and diff
MENU_PANEL_PASSWORD=""   # plaintext, held only in memory until hashed
MENU_PANEL_PASSWORD_SET=0
MENU_BANNER_SHOWN=0 # the 'under development' note is printed once per run

menu_color_on() {
	[[ -z "${NO_COLOR:-}" && "${CLI_NO_COLOR:-0}" != "1" && -t 1 ]]
}
menu_c() {
	# menu_c <code> <text>
	if menu_color_on; then
		printf '\033[%sm%s\033[0m' "$1" "$2"
	else
		printf '%s' "$2"
	fi
}
menu_bold() { menu_c 1 "$1"; }
menu_red() { menu_c 31 "$1"; }

MENU_INPUT_OPENED=0
menu_open_input() {
	[[ "$MENU_INPUT_OPENED" == "1" ]] && return 0
	exec 8<"${DPISTACK_INPUT:-${DPISTACK_TTY_DEV:-/dev/tty}}"
	MENU_INPUT_OPENED=1
	trap 'menu_on_interrupt' INT
}
menu_close_input() {
	[[ "$MENU_INPUT_OPENED" == "1" ]] && exec 8<&-
	MENU_INPUT_OPENED=0
}

# menu_on_interrupt - Ctrl+C: change nothing, leave no temp files.
menu_on_interrupt() {
	echo >&2
	echo "interrupted, nothing changed" >&2
	menu_close_input
	exit 130
}

MENU_EOF=0

# menu_read <varname> [prompt] - reads one line from fd 8 straight into
# $varname (no command substitution: that runs in a subshell, so an
# EOF flag set inside it would never reach the caller). Sets MENU_EOF
# on a failed read; $varname is cleared to "" in that case.
menu_read() {
	local __menu_read_var="$1" prompt="${2:-}"
	[[ -n "$prompt" ]] && printf '%s' "$prompt" >&2
	# shellcheck disable=SC2229 # intentional indirection: read into the variable named by $__menu_read_var
	if IFS= read -r "$__menu_read_var" <&8; then
		MENU_EOF=0
	else
		MENU_EOF=1
		printf -v "$__menu_read_var" '%s' ""
	fi
}

# menu_die_on_eof - call right after menu_read in every screen loop:
# a closed/exhausted input source must stop the menu instead of
# spinning forever on "" being treated as an unknown choice.
menu_die_on_eof() {
	if [[ "$MENU_EOF" == "1" ]]; then
		echo "end of input, leaving without applying" >&2
		menu_close_input
		exit 2
	fi
}

# menu_confirm <question> [y|n] - a yes/no question before an action (v0.25.0:
# every action of the menu asks first). `0` and `q` cancel like `n`; Enter
# takes the default (second argument, `y` unless said). Returns 0 on yes.
# DPISTACK_MENU_ASSUME_YES=1 answers yes without asking (a test hook: the
# older menu tests drive the screens with fixed input lines).
menu_confirm() {
	local question="$1" default="${2:-y}" answer hint
	[[ "${DPISTACK_MENU_ASSUME_YES:-0}" == "1" ]] && return 0
	if [[ "$default" == "y" ]]; then hint="[Y/n, 0 = cancel]"; else hint="[y/N, 0 = cancel]"; fi
	while true; do
		menu_read answer "$question $hint "
		menu_die_on_eof
		case "${answer,,}" in
		"")
			[[ "$default" == "y" ]]
			return
			;;
		y | yes) return 0 ;;
		n | no | 0 | q | cancel) return 1 ;;
		*) echo "  answer y, n or 0" >&2 ;;
		esac
	done
}

# menu_read_secret <varname> [prompt] - like menu_read, but suppresses
# echo on a real tty (a file source like DPISTACK_INPUT has nothing to
# suppress).
menu_read_secret() {
	local __menu_read_var="$1" prompt="${2:-}"
	[[ -n "$prompt" ]] && printf '%s' "$prompt" >&2
	local is_tty=0
	[[ -t 8 ]] && is_tty=1
	[[ "$is_tty" == "1" ]] && stty -echo 2>/dev/null
	# shellcheck disable=SC2229 # intentional indirection: read into the variable named by $__menu_read_var
	if IFS= read -r "$__menu_read_var" <&8; then
		MENU_EOF=0
	else
		MENU_EOF=1
		printf -v "$__menu_read_var" '%s' ""
	fi
	[[ "$is_tty" == "1" ]] && {
		stty echo 2>/dev/null
		echo >&2
	}
}

# shellcheck disable=SC2034 # read by install.sh after panel_password_apply
PANEL_PASSWORD_JUST_GENERATED=0
# shellcheck disable=SC2034 # read by install.sh after panel_password_apply
PANEL_PASSWORD_GENERATED_VALUE=""

# panel_password_apply - called from cmd_install/cmd_reconfigure after
# validation. The hash is argon2id (4.5 panel-passwd, 9), so the
# plaintext never reaches dpistack.conf, secrets.conf or the logs.
panel_password_apply() {
	local plaintext=""
	# --dry-run must not write panel.auth, install argon2 or print a
	# password: a generated one would be shown but never stored, so the
	# real run would then create a different one (R81).
	[[ "${DRY_RUN:-0}" == "1" ]] && return 0
	if [[ "$MENU_PANEL_PASSWORD_SET" == "1" ]]; then
		plaintext="$MENU_PANEL_PASSWORD"
	elif [[ "${NON_INTERACTIVE:-0}" == "1" && ! -f "$(path_panel_auth)" ]]; then
		if [[ -n "${DPISTACK_PANEL_PASSWORD:-}" ]]; then
			plaintext="$DPISTACK_PANEL_PASSWORD"
		else
			plaintext=$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)
			# shellcheck disable=SC2034 # read by install.sh after panel_password_apply
			PANEL_PASSWORD_JUST_GENERATED=1
			# shellcheck disable=SC2034 # read by install.sh after panel_password_apply
			PANEL_PASSWORD_GENERATED_VALUE="$plaintext"
		fi
	else
		return 0
	fi

	# jq writes the user file and argon2 makes the hash: both come first.
	command -v jq >/dev/null 2>&1 || pkg_install jq || die 1 "could not install jq"
	command -v argon2 >/dev/null 2>&1 || pkg_install argon2 || die 1 "could not install argon2"
	panel_auth_write "$plaintext" || die 1 "could not write the panel password hash (argon2)"
	MENU_PANEL_PASSWORD=""
}

# menu_validate_entry <key> <value> - what the menu lets a person type: the
# schema entry check, and for an interface key the interface must exist on
# this machine (the preflight would stop on it much later).
menu_validate_entry() {
	local key="$1" value="$2" msg el
	if ! msg=$(schema_validate_entry "$key" "$value"); then
		echo "$msg"
		return 1
	fi
	case "$key" in
	IFACES | NTOPNG_IFACES)
		local IFS=,
		for el in $value; do
			[[ -n "$el" ]] || continue
			net_iface_exists "$el" || {
				echo "$key=$value: there is no interface $el on this machine$(menu_iface_list)"
				return 1
			}
		done
		;;
	esac
	return 0
}

# menu_iface_list - " (there are: a, b)" from sysfs, so it works before iproute2.
menu_iface_list() {
	local dir name names=""
	for dir in "$(path_sys_class_net)"/*; do
		[[ -e "$dir" ]] || continue
		name="${dir##*/}"
		[[ "$name" == lo ]] && continue
		names+="${names:+, }$name"
	done
	[[ -n "$names" ]] && echo " (there are: $names)"
	return 0
}

# menu_ports_check [KEY] - a port that something already listens on is found
# now, while the answers are given, and the next free one is offered at once;
# the preflight stays the last check. Silent when nothing is busy.
menu_ports_check() {
	[[ "${DRY_RUN:-0}" == "1" ]] && return 0
	command -v ss >/dev/null 2>&1 || return 0
	preflight_resolve_ports_interactive "${1:-}" || true
}

menu_draft_save() {
	local key
	{
		for key in $(printf '%s\n' "${!CONF[@]}" | sort); do
			printf '%s=%s\n' "$key" "${CONF[$key]}"
		done
	} | atomic_write "$(path_conf_draft)" 0600
}

menu_draft_delete() { rm -f "$(path_conf_draft)"; }

menu_mark_for_key() {
	local key="$1" mark="" current
	if schema_is_secret "$key"; then
		current="${SECRETS[$key]:-}"
	else
		current="${CONF[$key]:-}"
	fi
	if schema_validate_one "$key" "$current" >/dev/null; then :; else mark="!"; fi
	if [[ -n "${MENU_OLD_CONF[$key]+x}" ]]; then
		[[ "$current" != "${MENU_OLD_CONF[$key]}" ]] && mark="~${mark}"
	elif [[ -n "${SCHEMA_DEFAULT[$key]+x}" && "$current" != "${SCHEMA_DEFAULT[$key]}" ]]; then
		mark="*${mark}"
	fi
	printf '%s' "$mark"
}

# menu_reconcile_conflicts - keys that cannot be on together are settled at
# the moment they are set, not only at the preflight: the Suricata image of
# the docker runtime has no nDPI plugin, so choosing that runtime switches
# the plugin off and says so (decision D6).
menu_reconcile_conflicts() {
	if [[ "${CONF[SURICATA_RUNTIME]:-native}" == "docker" && "${CONF[NDPI_ENABLE]:-no}" == "yes" ]]; then
		config_set_kv NDPI_ENABLE no
		echo "  note: the nDPI plugin is not in the Suricata docker image, so \"with the nDPI plugin\" is switched off (use the native runtime to have it)" >&2
	fi
}

menu_problems() { config_validate; }

menu_problems_count() {
	local out
	out=$(config_validate)
	[[ -z "$out" ]] && {
		echo 0
		return
	}
	printf '%s\n' "$out" | wc -l
}

# menu_install_problems - what stops "Install" on the install screen: the
# schema and cross checks, plus the panel password that the install needs.
menu_install_problems() {
	config_validate
	[[ "$MENU_PANEL_PASSWORD_SET" == "1" ]] ||
		echo "the panel password is not set (item $((${#MENU_GROUPS[@]} + 2)))"
	return 0
}

# menu_unclear <input> - the answer to an input no screen item matches.
menu_unclear() {
	echo "  unclear choice: $1 (type a number or a letter from the list, ? for help)" >&2
}

# menu_legend <marks> - explains the markers that are on the screen now.
menu_legend() {
	local marks="$1" out=""
	[[ "$marks" == *"*"* ]] && out+="  * differs from the default"
	[[ "$marks" == *"~"* ]] && out+="  ~ differs from the applied value"
	[[ "$marks" == *"!"* ]] && out+="  ! invalid, fix it"
	[[ -n "$out" ]] && echo "$out" >&2
	return 0
}

menu_group_summary() {
	# One short line per group for the main screen's right column.
	case "$1" in
	capture) echo "${CONF[SURICATA_MODE]^^}, ${CONF[IFACES]:-?}" ;;
	components) echo "Suricata: ${CONF[SURICATA_SOURCE]}, with the nDPI plugin: $([[ ${CONF[NDPI_ENABLE]} == yes ]] && echo yes || echo no)" ;;
	eve)
		local n
		n=$(tr ',' '\n' <<<"${CONF[EVE_TYPES]}" | grep -c .)
		echo "$n types, rotation ${CONF[EVE_ROTATE]}"
		;;
	rules) echo "${CONF[RULES_SOURCES]}, ${CONF[RULES_UPDATE_CALENDAR]}" ;;
	access) echo "${CONF[ACCESS_MODE]}" ;;
	metrics) echo "export: $([[ ${CONF[METRICS_EXPORT]} == yes ]] && echo yes || echo no), backend: ${CONF[METRICS_BACKEND]}" ;;
	watch) echo "${CONF[ALERT_CHANNELS]}" ;;
	tests) echo "after install: $([[ ${CONF[TEST_ON_INSTALL]} == yes ]] && echo yes || echo no)" ;;
	esac
}

# menu_say_empty <key> - one line under a prompt whose value is empty: what
# empty does (R193).
menu_say_empty() {
	local meaning
	meaning=$(schema_empty_meaning "$1")
	[[ -n "$meaning" ]] && echo "  empty means: $meaning" >&2
	return 0
}

# menu_edit_key <key> - the single-key editing loop (5.0): Enter keeps
# the value, '-' resets to default, '?' repeats the hint, anything else
# is validated immediately; an invalid value is rejected with the
# allowed list and the old value stays.
menu_edit_key() {
	local key="$1"
	while true; do
		local current="${CONF[$key]:-}"
		local opts="${SCHEMA_OPTIONS[$key]}"
		echo "$key (now: ${current:-$(schema_effective "$key" || true)}, default: ${SCHEMA_DEFAULT[$key]:-none})" >&2
		[[ -n "${KEY_HINT[$key]:-}" ]] && echo "  ${KEY_HINT[$key]}" >&2
		[[ -z "$current" ]] && menu_say_empty "$key"
		[[ -n "$opts" ]] && echo "  options: $opts" >&2
		local answer
		if schema_is_secret "$key"; then
			menu_read_secret answer "New value (Enter or cancel = leave, - resets, ? help): "
		else
			menu_read answer "New value (Enter or cancel = leave, - resets, ? help): "
		fi
		menu_die_on_eof
		case "$answer" in
		"" | cancel) return 0 ;;
		"?")
			[[ -n "${KEY_HINT[$key]:-}" ]] && echo "  ${KEY_HINT[$key]}" >&2
			echo "  ${key}: group ${SCHEMA_GROUP[$key]}, type ${SCHEMA_TYPE[$key]}, $(schema_is_basic "$key" && echo basic || echo advanced) level" >&2
			continue
			;;
		"-")
			config_set_kv "$key" "${SCHEMA_DEFAULT[$key]}"
			menu_draft_save
			return 0
			;;
		*)
			local err
			if err=$(menu_validate_entry "$key" "$answer"); then
				config_set_kv "$key" "$answer"
				menu_reconcile_conflicts
				menu_draft_save
				MENU_DIRTY=1
				return 0
			else
				echo "  $err" >&2
				continue
			fi
			;;
		esac
	done
}

# menu_hint_line <key> - the one-line hint of a key for the list of a section:
# cut to the width of the terminal, with "not used now" first for a key that
# the other settings switch off (the same table the guided setup uses).
menu_hint_line() {
	local key="$1" text width cols
	text="${KEY_HINT[$key]:-}"
	[[ -n "$text" ]] || return 0
	if menu_key_skipped "$key"; then
		text="(not used with the current settings) $text"
	fi
	cols="${COLUMNS:-$(tput cols 2>/dev/null || echo 80)}"
	[[ "$cols" =~ ^[0-9]+$ ]] || cols=80
	((cols < 60)) && cols=60
	((cols > 120)) && cols=120
	width=$((cols - 9))
	((${#text} > width)) && text="${text:0:$((width - 3))}..."
	printf '       %s\n' "$(menu_c 2 "$text")" >&2
}

# menu_advanced_count <group> - how many advanced keys the section has.
menu_advanced_count() {
	local group="$1" key n=0
	for key in "${SCHEMA_KEYS[@]}"; do
		[[ "${SCHEMA_GROUP[$key]}" == "$group" ]] || continue
		[[ "$key" == "METRICS_TOKEN" || "$key" == SNMP_CREDENTIALS ]] && continue
		schema_is_basic "$key" || n=$((n + 1))
	done
	echo "$n"
}

menu_section_keys() {
	local group="$1" key
	for key in "${SCHEMA_KEYS[@]}"; do
		[[ "${SCHEMA_GROUP[$key]}" == "$group" ]] || continue
		[[ "$key" == "METRICS_TOKEN" || "$key" == SNMP_CREDENTIALS ]] && continue # generated, not editable (5.0)
		if [[ "$MENU_SHOW_ADVANCED" != "1" ]] && ! schema_is_basic "$key"; then
			continue
		fi
		echo "$key"
	done
}

menu_section_screen() {
	local group="$1"
	while true; do
		echo >&2
		menu_bold "${MENU_GROUP_TITLE[$group]}" >&2
		echo >&2
		local -a keys=()
		mapfile -t keys < <(menu_section_keys "$group")
		local i=1 key seen_marks=""
		for key in "${keys[@]}"; do
			local mark
			mark=$(menu_mark_for_key "$key")
			seen_marks+="$mark"
			local shown
			if schema_is_secret "$key"; then
				shown=$([[ -n "${SECRETS[$key]:-}" ]] && echo set || echo "not set")
			else
				shown="${CONF[$key]:-}"
			fi
			printf '  %2d) %-28s = %s %s\n' "$i" "$key" "$shown" "$mark" >&2
			menu_hint_line "$key"
			i=$((i + 1))
		done
		menu_legend "$seen_marks"
		[[ "$group" == "components" ]] && echo "  Tip: m on the main screen switches whole parts on or off in one place." >&2
		local adv_label
		adv_label="show advanced ($(menu_advanced_count "$group") more)"
		[[ "$MENU_SHOW_ADVANCED" == "1" ]] && adv_label="hide advanced"
		echo "  a) $adv_label   0) back (Enter too)   ?) help   q) quit" >&2
		local problems
		problems=$(menu_problems_count)
		if [[ "$problems" -gt 0 ]]; then
			menu_red "Problems: $problems" >&2
			echo >&2
		else
			echo "Problems: $problems" >&2
		fi
		local choice
		menu_read choice "> "
		menu_die_on_eof
		case "$choice" in
		"" | 0) return 0 ;;
		q) menu_quit_confirm && exit 0 ;;
		a)
			MENU_SHOW_ADVANCED=$((1 - MENU_SHOW_ADVANCED))
			continue
			;;
		'?')
			echo "  Number - edit a key (Enter keeps the value, - resets it to the default); Enter or 0 - back; a - show or hide the advanced keys." >&2
			continue
			;;
		*)
			# 10#: "08" is eight, not a bad octal number, and "010" is ten.
			if [[ "$choice" =~ ^[0-9]+$ ]] && ((10#$choice >= 1 && 10#$choice <= ${#keys[@]})); then
				menu_edit_key "${keys[$((10#$choice - 1))]}"
				case "${keys[$((10#$choice - 1))]}" in
				NTOPNG_PORT | EVEBOX_PORT | PANEL_PORT | METRICS_BACKEND_PORT) menu_ports_check "${keys[$((10#$choice - 1))]}" ;;
				ACCESS_MODE) menu_ports_check ;;
				esac
			else
				menu_unclear "$choice"
			fi
			;;
		esac
	done
}

menu_quit_confirm() {
	[[ "$MENU_DIRTY" != "1" ]] && return 0
	local answer
	menu_read answer "There are unapplied edits. Leave without applying? [y/N] "
	[[ "$answer" =~ ^[yY] ]]
}

menu_panel_password_screen() {
	while true; do
		local p1 p2
		menu_read_secret p1 "Panel password (!cancel = leave without setting): "
		menu_die_on_eof
		[[ "$p1" == "!cancel" ]] && return 0
		if [[ -z "$p1" ]]; then
			echo "  an empty password is not accepted" >&2
			continue
		fi
		menu_read_secret p2 "Repeat the password: "
		if [[ "$p1" != "$p2" ]]; then
			echo "  the passwords do not match" >&2
			continue
		fi
		MENU_PANEL_PASSWORD="$p1"
		MENU_PANEL_PASSWORD_SET=1
		MENU_DIRTY=1
		return 0
	done
}

# menu_pick_bind - which address the web services listen on: this machine
# only (127.0.0.1 / all addresses in lan mode) or one of its own addresses.
menu_pick_bind() {
	local -a ifaces=() addrs=()
	local line n=0 answer
	while read -r line; do
		[[ -n "$line" ]] || continue
		ifaces+=("${line%% *}")
		addrs+=("${line#* }")
	done < <(access_local_addresses)
	((${#addrs[@]})) || return 0
	echo "  Listen address (BIND_ADDR):" >&2
	echo "    0) auto: 127.0.0.1 (this machine only), or every address in lan mode" >&2
	for n in "${!addrs[@]}"; do
		printf '    %d) %s on %s\n' "$((n + 1))" "${addrs[$n]}" "${ifaces[$n]}" >&2
	done
	menu_read answer "Listen address [number or address, Enter=${CONF[BIND_ADDR]}]: "
	[[ -n "$answer" ]] || return 0
	if [[ "$answer" =~ ^[0-9]+$ ]] && ((answer <= ${#addrs[@]})); then
		if ((answer == 0)); then answer="auto"; else answer="${addrs[$((answer - 1))]}"; fi
	fi
	local err
	if err=$(schema_validate_one BIND_ADDR "$answer"); then
		config_set_kv BIND_ADDR "$answer"
		MENU_DIRTY=1
	else
		echo "  $err" >&2
	fi
}

# menu_ask_yes_no <KEY> <question> - a yes/no question that sets KEY.
menu_ask_yes_no() {
	local key="$1" question="$2" answer
	menu_read answer "$question [y/n, Enter=${CONF[$key]/yes/y}]: "
	case "$answer" in
	y | Y | yes) config_set_kv "$key" yes && MENU_DIRTY=1 ;;
	n | N | no) config_set_kv "$key" no && MENU_DIRTY=1 ;;
	esac
}

# menu_pick_monitoring - the optional metrics stack: a storage (Prometheus or
# VictoriaMetrics), Grafana and node_exporter, each chosen on its own.
menu_pick_monitoring() {
	echo "  Metrics stack (each part is optional and chosen separately):" >&2
	local backend err
	menu_read backend "Metrics storage [none/victoriametrics/prometheus, Enter=${CONF[METRICS_BACKEND]}]: "
	if [[ -n "$backend" ]]; then
		if err=$(schema_validate_one METRICS_BACKEND "$backend"); then
			config_set_kv METRICS_BACKEND "$backend"
			MENU_DIRTY=1
		else
			echo "  $err" >&2
		fi
	fi
	menu_ask_yes_no GRAFANA_ENABLE "Install Grafana (dashboards)"
	menu_ask_yes_no NODE_EXPORTER_ENABLE "Install node_exporter (host metrics)"
}

# menu_quick_install - 5.1 "Quick install": interfaces (ip -o link,
# no lo, default-route one marked), Suricata source, access mode, panel
# password; everything else keeps its default.
menu_quick_install() {
	echo >&2
	menu_bold "Quick install" >&2
	echo >&2
	local default_iface
	default_iface=$(ip -4 route show default 2>/dev/null | awk '/default/{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' | head -1)

	local -a ifaces=()
	while IFS= read -r line; do
		local name="${line#*: }"
		name="${name%%:*}"
		[[ -z "$name" || "$name" == "lo" ]] && continue
		ifaces+=("$name")
	done < <(ip -o link show 2>/dev/null)

	local i=1 name
	for name in "${ifaces[@]}"; do
		local tag=""
		[[ "$name" == "$default_iface" ]] && tag=" (default route)"
		echo "  $i) $name$tag" >&2
		i=$((i + 1))
	done
	local sel
	menu_read sel "Interfaces (numbers, comma separated): "
	local -a chosen=()
	local n
	IFS=',' read -ra sel_nums <<<"$sel"
	for n in "${sel_nums[@]}"; do
		n="${n// /}"
		[[ "$n" =~ ^[0-9]+$ ]] && ((10#$n >= 1 && 10#$n <= ${#ifaces[@]})) && chosen+=("${ifaces[$((10#$n - 1))]}")
	done
	if [[ "${#chosen[@]}" -gt 0 ]]; then
		local joined
		joined=$(
			IFS=,
			echo "${chosen[*]}"
		)
		config_set_kv IFACES "$joined"
		MENU_DIRTY=1
	fi

	local src
	menu_read src "Suricata source [source/oisf/distro, Enter=${CONF[SURICATA_SOURCE]}]: "
	if [[ -n "$src" ]]; then
		local err
		if err=$(schema_validate_one SURICATA_SOURCE "$src"); then
			config_set_kv SURICATA_SOURCE "$src"
			MENU_DIRTY=1
		else
			echo "  $err" >&2
		fi
	fi

	local mode
	menu_read mode "Access mode [localhost/lan/nginx, Enter=${CONF[ACCESS_MODE]}]: "
	if [[ -n "$mode" ]]; then
		local err2
		if err2=$(schema_validate_one ACCESS_MODE "$mode"); then
			config_set_kv ACCESS_MODE "$mode"
			MENU_DIRTY=1
		else
			echo "  $err2" >&2
		fi
	fi

	if ! access_proxied; then
		menu_pick_bind
	fi

	menu_pick_monitoring

	menu_panel_password_screen
	menu_draft_save
}

menu_check_system_screen() {
	local reasons
	reasons=$(step_preflight_reasons)
	echo >&2
	if [[ -z "$reasons" ]]; then
		echo "preflight: no remarks" >&2
	else
		echo "preflight:" >&2
		echo "  ${reasons//$'\n'/$'\n  '}" >&2
	fi
	local _enter
	menu_read _enter "Enter to continue"
}

menu_plan_screen() {
	echo >&2
	run_plan >&2
	local _enter
	menu_read _enter "Enter to continue"
}

menu_save_to_file_screen() {
	local path
	menu_read path "File path (Enter = cancel): "
	[[ -z "$path" ]] && return 0
	# Only an existing file is at risk: ask before overwriting it.
	if [[ -e "$path" ]]; then
		menu_confirm "$path exists. Overwrite it?" n || return 0
	fi
	config_write_conf "$path"
	echo "  saved to $path" >&2
}

menu_load_from_file_screen() {
	local path
	menu_read path "File path (Enter = cancel): "
	[[ -z "$path" ]] && return 0
	[[ -f "$path" ]] || {
		echo "  file not found" >&2
		return 0
	}
	config_load_kv_file "$path"
	local errs
	errs=$(config_validate)
	if [[ -n "$errs" ]]; then
		echo "  the loaded file has errors:" >&2
		echo "  $errs" >&2
	fi
	MENU_DIRTY=1
	menu_draft_save
}

# ------------------------------------------------------------------
# Choosing components (v0.25.0): every part is switched on or off on its
# own. A switched-off part is skipped by the installer; what is already
# installed stays (removing is `uninstall`).
# ------------------------------------------------------------------
MENU_COMPONENTS=(
	"SURICATA_ENABLE|Suricata (IDS/IPS engine)"
	"NDPI_ENABLE|   with the nDPI plugin"
	"RULES_ENABLE|Rules and their update"
	"EVEBOX_ENABLE|EveBox (alert viewer)"
	"NTOPNG_ENABLE|ntopng with Redis (traffic monitor)"
	"PANEL_ENABLE|Control panel"
	"WATCH_ENABLE|Watchdog"
	"GRAFANA_ENABLE|Grafana (dashboards)"
	"NODE_EXPORTER_ENABLE|node_exporter (host metrics)"
)

menu_toggle_component() {
	local key="$1" label="$2" cur new extra=""
	label="${label#"${label%%[![:space:]]*}"}"
	cur="${CONF[$key]:-yes}"
	if [[ "$cur" == "yes" ]]; then new=no; else new=yes; fi
	if [[ "$new" == "yes" && ("$key" == "NDPI_ENABLE" || "$key" == "RULES_ENABLE") &&
		"${CONF[SURICATA_ENABLE]:-yes}" == "no" ]]; then
		echo "  $label works only together with Suricata (Suricata with the nDPI plugin): switch Suricata on first" >&2
		return 0
	fi
	if [[ "$key" == "NDPI_ENABLE" && "$new" == "yes" && "${CONF[SURICATA_RUNTIME]:-native}" == "docker" ]]; then
		echo "  the nDPI plugin is not in the Suricata docker image: set SURICATA_RUNTIME=native first" >&2
		return 0
	fi
	if [[ "$key" == "SURICATA_ENABLE" && "$new" == "no" ]]; then
		extra=" (nDPI and the rules go off with it)"
	fi
	[[ -n "$extra" ]] && echo "  note:$extra" >&2
	config_set_kv "$key" "$new"
	if [[ "$key" == "SURICATA_ENABLE" && "$new" == "no" ]]; then
		config_set_kv NDPI_ENABLE no
		config_set_kv RULES_ENABLE no
	fi
	[[ "$new" == "no" ]] && echo "  note: anything already installed stays; use uninstall to remove it" >&2
	MENU_DIRTY=1
	menu_draft_save
}

menu_components_screen() {
	while true; do
		echo >&2
		menu_bold "Choose components" >&2
		echo >&2
		local i=1 row key label
		for row in "${MENU_COMPONENTS[@]}"; do
			key="${row%%|*}"
			label="${row#*|}"
			printf '  %2d) [%s] %s\n' "$i" "$([[ ${CONF[$key]:-yes} == yes ]] && echo x || echo ' ')" "$label" >&2
			i=$((i + 1))
		done
		printf '  %2d) %-34s %s\n' "$i" "Metrics storage" "${CONF[METRICS_BACKEND]:-none}" >&2
		echo >&2
		echo "  Number - switch on/off (asks first)   s) all settings of the components" >&2
		echo "  0) back (Enter too)   ?) help   q) quit" >&2
		local choice
		menu_read choice "> "
		menu_die_on_eof
		case "$choice" in
		"" | 0) return 0 ;;
		q) menu_quit_confirm && {
			menu_close_input
			exit 0
		} ;;
		s) menu_section_screen components ;;
		'?') echo "  Each part is chosen on its own; unchecked parts are skipped by the installer." >&2 ;;
		*)
			if [[ "$choice" =~ ^[0-9]+$ ]] && ((10#$choice >= 1 && 10#$choice <= ${#MENU_COMPONENTS[@]})); then
				row="${MENU_COMPONENTS[$((10#$choice - 1))]}"
				menu_toggle_component "${row%%|*}" "${row#*|}"
			elif [[ "$choice" =~ ^[0-9]+$ ]] && ((10#$choice == ${#MENU_COMPONENTS[@]} + 1)); then
				menu_edit_key METRICS_BACKEND
			else
				menu_unclear "$choice"
			fi
			;;
		esac
	done
}

# ------------------------------------------------------------------
# Guided setup (v0.25.0): asks every setting that applies to the chosen
# components, group by group. Enter keeps the value, - resets to the
# default, s skips the rest of the group, x leaves the guided setup.
# ------------------------------------------------------------------

# menu_key_skipped <KEY> - 0 when the key does not apply to the config as it is.
menu_key_skipped() {
	local k="$1" y=yes n=no
	local suri="${CONF[SURICATA_ENABLE]:-yes}"
	case "$k" in
	METRICS_TOKEN | SNMP_CREDENTIALS) return 0 ;;
	FLOW_STORE_* | BEHAVIOUR_*) [[ "${CONF[PANEL_ENABLE]:-yes}" == "$n" || "${CONF[EVE_FILE]:-yes}" == "$n" ]] && return 0 ;;
	EVE_MAX_SIZE_MB) [[ "${CONF[EVE_ROTATE]:-daily}" != "size" || "$suri" == "$n" ]] && return 0 ;;
	# the length of the Redis stream means something only when there is a Redis output
	EVE_REDIS_MAXLEN)
		[[ "$suri" == "$n" ]] && return 0
		redis_output_off "${CONF[EVE_REDIS]:-}" && return 0
		;;
	CAPTURE_TUNNEL_*)
		[[ "$suri" == "$n" || "${CONF[CAPTURE_TOPOLOGY]:-local}" != tunnel ]] && return 0
		;;
	SURICATA_RUNTIME | SURICATA_SOURCE | SURICATA_VERSION | SURICATA_MODE | IFACES | BPF_FILTER | CAPTURE_* | NIC_OFFLOADS_OFF | PCAP_* | FLOW_MEMCAP | STREAM_MEMCAP | STREAM_REASSEMBLY_MEMCAP | HOME_NET | \
		EVE_SYSLOG | EVE_REDIS | EVE_ROTATE | EVE_KEEP | STATS_INTERVAL_SEC | TEST_*)
		[[ "$suri" == "$n" ]] && return 0
		;;
	IPS_METHOD | IPS_NFQ_CHAINS)
		[[ "$suri" == "$n" || "${CONF[SURICATA_MODE]:-ids}" != "ips" ]] && return 0
		;;
	NDPI_ENABLE) [[ "$suri" == "$n" ]] && return 0 ;;
	NDPI_SOURCE | NDPI_VERSION) [[ "$suri" == "$n" || "${CONF[NDPI_ENABLE]:-yes}" == "$n" ]] && return 0 ;;
	RULES_ENABLE) [[ "$suri" == "$n" ]] && return 0 ;;
	RULES_*) [[ "$suri" == "$n" || "${CONF[RULES_ENABLE]:-yes}" == "$n" ]] && return 0 ;;
	EVEBOX_ENABLE) ;;
	EVEBOX_ES_URL) [[ "${CONF[EVEBOX_ENABLE]:-yes}" == "$n" || "${CONF[EVEBOX_DB]:-sqlite}" != "elasticsearch" ]] && return 0 ;;
	EVEBOX_*) [[ "${CONF[EVEBOX_ENABLE]:-yes}" == "$n" ]] && return 0 ;;
	NTOPNG_ENABLE) ;;
	NTOPNG_*) [[ "${CONF[NTOPNG_ENABLE]:-yes}" == "$n" ]] && return 0 ;;
	PANEL_ENABLE) ;;
	PANEL_TLS) [[ "${CONF[PANEL_ENABLE]:-yes}" != "yes" ]] || access_proxied && return 0 ;;
	PANEL_CERT | PANEL_KEY) [[ "${CONF[PANEL_ENABLE]:-yes}" != "yes" || "${CONF[ACCESS_MODE]:-localhost}" =~ ^(nginx|caddy)$ || "${CONF[PANEL_TLS]:-none}" != "existing" ]] && return 0 ;;
	PANEL_* | AI_ENABLE | METRICS_EXPORT | NET_SEGMENTS) [[ "${CONF[PANEL_ENABLE]:-yes}" == "$n" ]] && return 0 ;;
	LAN_CIDR) [[ "${CONF[ACCESS_MODE]:-localhost}" != "lan" ]] && return 0 ;;
	CADDY_DOMAIN) [[ "${CONF[ACCESS_MODE]:-localhost}" != "caddy" ]] && return 0 ;;
	NGINX_MANAGE | NGINX_TLS) [[ "${CONF[ACCESS_MODE]:-localhost}" != "nginx" ]] && return 0 ;;
	NGINX_CERT | NGINX_KEY) [[ "${CONF[ACCESS_MODE]:-localhost}" != "nginx" || "${CONF[NGINX_TLS]:-none}" != "existing" ]] && return 0 ;;
	METRICS_BACKEND_RUNTIME | METRICS_BACKEND_PORT | METRICS_RETENTION) [[ "${CONF[METRICS_BACKEND]:-none}" == "none" ]] && return 0 ;;
	NODE_EXPORTER_ENABLE | GRAFANA_ENABLE | WATCH_ENABLE | METRICS_BACKEND) ;;
	NODE_EXPORTER_*) [[ "${CONF[NODE_EXPORTER_ENABLE]:-no}" == "$n" ]] && return 0 ;;
	GRAFANA_*) [[ "${CONF[GRAFANA_ENABLE]:-no}" == "$n" ]] && return 0 ;;
	ALERT_TG_*) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || ",${CONF[ALERT_CHANNELS]:-}," != *",tg,"* ]] && return 0 ;;
	ALERT_MAIL_* | ALERT_SMTP_URL) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || ",${CONF[ALERT_CHANNELS]:-}," != *",mail,"* ]] && return 0 ;;
	ALERT_WEBHOOK_*) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || ",${CONF[ALERT_CHANNELS]:-}," != *",webhook,"* ]] && return 0 ;;
	ALERT_SYSLOG_*) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || ",${CONF[ALERT_CHANNELS]:-}," != *",syslog,"* ]] && return 0 ;;
	GEOIP_COUNTRY_SOURCE | GEOIP_CITY_SOURCE | GEOIP_ASN_SOURCE | GEOIP_CUSTOM_URLS | GEOIP_MAXMIND_KEY | GEOIP_DIR | GEOIP_UPDATE | GEOIP_SHOW) [[ "${CONF[GEOIP]:-on}" == off ]] && return 0 ;;
	GEOIP_UPDATE_CALENDAR) [[ "${CONF[GEOIP]:-on}" == off || "${CONF[GEOIP_UPDATE]:-on}" == off ]] && return 0 ;;
	ALERT_INDEX) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || "$suri" == "$n" ]] && return 0 ;;
	ALERT_INDEX_DAYS) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || "$suri" == "$n" || "${CONF[ALERT_INDEX]:-yes}" != "$y" ]] && return 0 ;;
	HISTORY_ENABLE) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || "$suri" == "$n" ]] && return 0 ;;
	HISTORY_DAYS | DEVICE_NEW_NOTIFY) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || "$suri" == "$n" || "${CONF[HISTORY_ENABLE]:-no}" != "$y" ]] && return 0 ;;
	DETECT_NOTIFY) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || "$suri" == "$n" ]] && return 0 ;;
	DETECT_NOTIFY_*) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" || "$suri" == "$n" || "${CONF[DETECT_NOTIFY]:-no}" != "$y" ]] && return 0 ;;
	BACKUP_KEEP | BACKUP_DIR | BACKUP_AGE_RECIPIENT) [[ "${CONF[BACKUP_SCHEDULE]:-off}" == "off" ]] && return 0 ;;
	WATCH_* | ALERT_*) [[ "${CONF[WATCH_ENABLE]:-yes}" == "$n" ]] && return 0 ;;
	esac
	: "$y"
	return 1
}

# menu_key_is_component <KEY> - 0 for a switch of the component screen; the
# guided setup has asked these there already.
menu_key_is_component() {
	local row
	for row in "${MENU_COMPONENTS[@]}"; do
		[[ "${row%%|*}" == "$1" ]] && return 0
	done
	return 1
}

# menu_wizard_ask <KEY> -> 0 go on, 10 skip the group, 11 leave the wizard.
menu_wizard_ask() {
	local key="$1" answer err
	while true; do
		local shown="${CONF[$key]:-}"
		schema_is_secret "$key" && shown=$([[ -n "${SECRETS[$key]:-}" ]] && echo set || echo "not set")
		echo >&2
		echo "$key (now: ${shown:-$(schema_effective "$key" || true)}, default: ${SCHEMA_DEFAULT[$key]:-none})" >&2
		[[ -n "${KEY_HINT[$key]:-}" ]] && echo "  ${KEY_HINT[$key]}" >&2
		[[ -z "$shown" ]] && menu_say_empty "$key"
		[[ -n "${SCHEMA_OPTIONS[$key]}" ]] && echo "  options: ${SCHEMA_OPTIONS[$key]}" >&2
		if schema_is_secret "$key"; then
			menu_read_secret answer "  value (Enter keeps, - default, s skip group, x leave setup, ? help): "
		else
			menu_read answer "  value (Enter keeps, - default, s skip group, x leave setup, ? help): "
		fi
		menu_die_on_eof
		case "$answer" in
		"") return 0 ;;
		s) return 10 ;;
		x) return 11 ;;
		'?')
			echo "  group ${SCHEMA_GROUP[$key]}, type ${SCHEMA_TYPE[$key]}, level ${SCHEMA_LEVEL[$key]}" >&2
			;;
		-)
			config_set_kv "$key" "${SCHEMA_DEFAULT[$key]}"
			MENU_DIRTY=1
			menu_draft_save
			return 0
			;;
		*)
			if err=$(menu_validate_entry "$key" "$answer"); then
				config_set_kv "$key" "$answer"
				menu_reconcile_conflicts
				MENU_DIRTY=1
				menu_draft_save
				return 0
			fi
			echo "  $err" >&2
			;;
		esac
	done
}

menu_wizard() {
	echo >&2
	menu_bold "Guided setup" >&2
	echo >&2
	echo "  Every setting is asked, group by group. Settings of parts you switched off are skipped." >&2
	menu_components_screen
	local g key rc
	for g in "${MENU_GROUPS[@]}"; do
		echo >&2
		menu_bold "== ${MENU_GROUP_TITLE[$g]} ==" >&2
		echo >&2
		for key in "${SCHEMA_KEYS[@]}"; do
			[[ "${SCHEMA_GROUP[$key]}" == "$g" ]] || continue
			menu_key_is_component "$key" && continue
			menu_key_skipped "$key" && continue
			menu_wizard_ask "$key"
			rc=$?
			case "$key" in
			NTOPNG_PORT | EVEBOX_PORT | PANEL_PORT | METRICS_BACKEND_PORT) menu_ports_check "$key" ;;
			ACCESS_MODE) menu_ports_check ;;
			esac
			((rc == 10)) && break
			# x: the answers so far are kept, so there is nothing to confirm
			((rc == 11)) && return 0
		done
	done
	if [[ "$MENU_PANEL_PASSWORD_SET" != "1" ]] && menu_confirm "Set the panel password now?"; then
		menu_panel_password_screen
	fi
	menu_draft_save
}

# menu_main_screen -> 0 (user chose "Install") or exits the process.
menu_main_help() {
	cat >&2 <<'EOF_HELP'
  1          Quick install: five short questions (interfaces, Suricata source, access, metrics, panel password).
  2-9        One section of settings: a number edits a key, Enter keeps the value, - resets it to the default.
  10         The panel password, typed twice without echo. Install needs it.
  m          Choose which components to install.
  w          Guided setup: every setting, one by one (s skips a group, x leaves).
  c, p       Check the system / show the plan. Neither changes anything.
  s, l       Save the settings to a file / load them from a file.
  e          Show all the problems that keep Install off.
  i          Install (a summary and a confirmation come first).   q  Quit.
EOF_HELP
}

menu_main_screen() {
	while true; do
		echo >&2
		echo "$(menu_bold "dpistack v${DPISTACK_VERSION}") | $OS_ID ${OS_VERSION_ID:-}, $(uname -m) | systemd: $(command -v systemctl >/dev/null && echo yes || echo no)" >&2
		echo "Install. Config: $(path_conf) (not created)" >&2
		if [[ "$MENU_BANNER_SHOWN" != "1" ]]; then
			echo "Under development: dpistack is still being developed. Settings, commands and screens can change between releases." >&2
			MENU_BANNER_SHOWN=1
		fi
		echo >&2
		printf '  %2d) %-30s %s\n' 1 "Quick install" "5 short questions, then review" >&2
		local i=2 g
		for g in "${MENU_GROUPS[@]}"; do
			printf '  %2d) %-30s %s\n' "$i" "${MENU_GROUP_TITLE[$g]}" "$(menu_group_summary "$g")" >&2
			i=$((i + 1))
		done
		printf '  %2d) %-30s %s\n' "$i" "Panel password" "$([[ $MENU_PANEL_PASSWORD_SET == 1 ]] && echo "set" || echo "not set")" >&2
		echo >&2
		echo "  m) Choose components   w) Guided setup (asks every setting)" >&2
		echo "  c) Check the system   p) Plan   s) Save to file   l) Load from file" >&2
		echo "  i) Install             q) Quit" >&2
		local problems cfg_problems
		cfg_problems=$(menu_problems_count)
		problems=$(menu_install_problems | grep -c .)
		echo >&2
		if [[ "$problems" -gt 0 ]]; then
			menu_red "Problems ($problems): $(menu_install_problems | head -1)$([[ "$problems" -gt 1 ]] && echo "   (e = show all)")" >&2
			echo >&2
			if [[ "$cfg_problems" -gt 0 ]]; then
				echo "Next: fix the problems above; Install stays off until then." >&2
			else
				echo "Next: set the panel password (item $((${#MENU_GROUPS[@]} + 2))), then press i to install." >&2
			fi
		else
			echo "Problems (0)" >&2
			echo "Next: press i to install. A summary and a confirmation come first." >&2
		fi
		local choice
		menu_read choice "> "
		menu_die_on_eof
		case "$choice" in
		1) menu_quick_install ;;
		m) menu_components_screen ;;
		w) menu_wizard ;;
		e) menu_install_problems | sed 's/^/  - /' >&2 ;;
		'?') menu_main_help ;;
		c) menu_check_system_screen ;;
		p) menu_plan_screen ;;
		s) menu_save_to_file_screen ;;
		l) menu_load_from_file_screen ;;
		q) menu_quit_confirm && {
			menu_close_input
			exit 0
		} ;;
		i)
			if [[ "$cfg_problems" != "0" ]]; then
				echo "  cannot install while there are problems (e shows them)" >&2
				continue
			fi
			if [[ "$MENU_PANEL_PASSWORD_SET" != "1" ]]; then
				echo "  installation is unavailable without a panel password: set it with item $((${#MENU_GROUPS[@]} + 2))" >&2
				continue
			fi
			# A busy port is a warning with a choice here. Keeping it means
			# the preflight would stop on it, so the menu does not start.
			if ! preflight_resolve_ports_interactive; then
				echo "  the install was not started: a port is still busy. Pick another port in the settings or stop the program that holds it" >&2
				continue
			fi
			return 0
			;;
		*)
			# Only a number goes into the arithmetic: "zz" there is a bash
			# error that ends the whole menu.
			local idx=0
			[[ "$choice" =~ ^[0-9]+$ ]] && idx=$((10#$choice - 1))
			if [[ "$choice" =~ ^[0-9]+$ && "$idx" -ge 1 && "$idx" -le "${#MENU_GROUPS[@]}" ]]; then
				menu_section_screen "${MENU_GROUPS[$((idx - 1))]}"
			elif [[ "$choice" == "$((${#MENU_GROUPS[@]} + 2))" ]]; then
				menu_panel_password_screen
			else
				menu_unclear "$choice"
			fi
			;;
		esac
	done
}

menu_found_install_screen() {
	local finished=1 apply_label="Apply the current config again"
	state_install_finished || finished=0
	((finished)) || apply_label="Install with the saved config"
	while true; do
		echo >&2
		if ((finished)); then
			menu_bold "dpistack v${DPISTACK_VERSION} | Installation found" >&2
		else
			menu_bold "dpistack v${DPISTACK_VERSION} | Saved config found, the install did not finish" >&2
		fi
		echo >&2
		echo "  1) Configure   2) ${apply_label}   3) Control menu   4) Uninstall   5) Quit" >&2
		local choice
		menu_read choice "> "
		menu_die_on_eof
		case "$choice" in
		1) return 10 ;; # caller switches to the reconfigure menu
		2) return 11 ;; # idempotent re-apply, no questions
		3) return 12 ;; # caller opens the management menu
		4) return 13 ;; # caller asks and removes
		5 | q)
			menu_close_input
			exit 0
			;;
		*) menu_unclear "$choice" ;;
		esac
	done
}

# menu_saved_access_confirm - "apply the saved config" runs without
# questions, but a config that opens the panels to the network needs the
# owner's explicit yes (the validation asks for ACCESS_CONFIRM=yes). The
# menu asks once, unless the same access was already applied and confirmed.
menu_saved_access_confirm() {
	local mode bind need=0
	mode="${CONF[ACCESS_MODE]:-localhost}"
	bind="${CONF[BIND_ADDR]:-auto}"
	[[ "$mode" != "localhost" ]] && need=1
	[[ ! "$mode" =~ ^(nginx|caddy)$ && "$bind" != "auto" && "$bind" != 127.* ]] && need=1
	((need)) || return 0
	if [[ "$(state_read_value "applied.ACCESS_MODE")" == "$mode" &&
	"$(state_read_value "applied.BIND_ADDR")" == "$bind" ]]; then
		# shellcheck disable=SC2034 # read by lib/config.sh
		ACCESS_CONFIRM=yes
		return 0
	fi
	menu_confirm "The panels will be reachable from more than this machine (ACCESS_MODE=$mode). Continue?" n || return 1
	# shellcheck disable=SC2034 # read by lib/config.sh
	ACCESS_CONFIRM=yes
}

# menu_run_install - entry point for `install.sh install` without -y.
# Returns 0 once the user chose "Install"; the caller continues
# into the normal validate/summary/preflight/apply pipeline (5.1 item
# 1 onward), the same code -y runs directly.
menu_run_install() {
	menu_open_input

	if [[ -f "$(path_conf)" ]]; then
		menu_found_install_screen
		local rc=$?
		if [[ "$rc" == "11" ]]; then
			if ! menu_saved_access_confirm; then
				echo "  not confirmed, nothing was changed" >&2
				menu_close_input
				exit 0
			fi
			NON_INTERACTIVE=1 # "apply current config again" asks nothing else
			menu_close_input
			return 0
		fi
		if [[ "$rc" == "12" ]]; then
			menu_run_manage
			exit 0
		fi
		if [[ "$rc" == "13" ]]; then
			menu_manage_uninstall || true
			menu_close_input
			exit 0
		fi
		# rc=10 (configure) falls through to the reconfigure menu below.
	elif [[ -f "$(path_conf_draft)" ]]; then
		local answer
		menu_read answer "Continue the draft? [Y/n] "
		if [[ "$answer" =~ ^[nN] ]]; then
			menu_draft_delete
			config_reset
			config_load_defaults
			config_apply_env_secrets
		else
			config_load_kv_file "$(path_conf_draft)"
		fi
	fi

	if [[ -f "$(path_conf)" ]]; then
		for key in "${!CONF[@]}"; do MENU_OLD_CONF[$key]="${CONF[$key]}"; done
		menu_reconfigure_screen
	else
		if [[ "${MENU_FAST:-0}" == "1" ]]; then
			menu_quick_install
		elif [[ "${DPISTACK_MENU_ASSUME_YES:-0}" != "1" ]] && menu_confirm "Run the guided setup first (asks every setting, you can leave at any time)?"; then
			menu_wizard
		fi
		# A port that something listens on is found here, before the first
		# screen, and not at the install: the next free one is offered at once.
		menu_ports_check
		menu_main_screen
	fi

	menu_draft_delete
	menu_close_input
	return 0
}

# shellcheck disable=SC2034 # read by install.sh's cmd_reconfigure
MENU_ALREADY_CONFIRMED=0

# menu_reconfigure_confirm_and_validate - runs entirely inside the
# menu's own input loop (fd 8), so it never needs cmd_reconfigure to
# reread DPISTACK_INPUT afterwards. Returns 1 (stay in the menu) on
# "no changes", a declined heavy confirmation, or a failed suricata -T;
# only a real go-ahead returns 0.
menu_reconfigure_confirm_and_validate() {
	config_diff_and_steps "$(path_conf)" >/dev/null
	if [[ "$CONFIG_CHANGE_WEIGHT" == "none" ]]; then
		echo "  no changes" >&2
		return 1
	fi

	if [[ "$CONFIG_CHANGE_WEIGHT" == "heavy" ]]; then
		echo "  Heavy changes will affect the steps: ${CONFIG_AFFECTED_STEPS[*]}" >&2
		local answer
		menu_read answer "  Continue? [y/N] "
		menu_die_on_eof
		if [[ ! "$answer" =~ ^[yY] ]]; then
			echo "  cancelled" >&2
			return 1
		fi
	fi

	local step
	for step in "${CONFIG_AFFECTED_STEPS[@]}"; do
		if [[ "$step" == "suricata" ]]; then
			if ! suricata_validate_render "$(suricata_render_yaml)"; then
				echo "  suricata -T failed on the new suricata.yaml, the edits stay in the menu (see the output above)" >&2
				return 1
			fi
		fi
	done

	# shellcheck disable=SC2034 # read by install.sh's cmd_reconfigure
	MENU_ALREADY_CONFIRMED=1
	return 0
}

menu_diff_screen() {
	echo >&2
	config_diff_and_steps "$(path_conf)" >&2
	local _enter
	menu_read _enter "Enter to continue"
}

# menu_reconfigure_screen - 5.3's section screen. `0) Back` only makes
# sense when opened from the control menu (not built until the persistent command and the control menu is added),
# so a direct `dpistack reconfigure` behaves like `q` there, per spec.
menu_reconfigure_screen() {
	while true; do
		echo >&2
		menu_bold "dpistack v${DPISTACK_VERSION}" >&2
		echo " | Configuring an existing installation" >&2
		echo "Config: $(path_conf)" >&2
		echo >&2
		local i=1 g
		for g in "${MENU_GROUPS[@]}"; do
			printf '  %2d) %-30s %s\n' "$i" "${MENU_GROUP_TITLE[$g]}" "$(menu_group_summary "$g")" >&2
			i=$((i + 1))
		done
		printf '  %2d) %-30s %s\n' "$i" "Panel password" "change" >&2
		echo >&2
		echo "  m) Choose components   w) Guided setup (asks every setting)" >&2
		echo "  d) Changes (diff)   a) Apply   r) Discard edits" >&2
		echo "  s) Save to file   l) Load from file   q) Quit$([[ "$MENU_BACK_ENABLED" == "1" ]] && echo "   b) Back")" >&2
		local changed=0 key
		for key in "${!CONF[@]}"; do
			[[ "${CONF[$key]}" != "${MENU_OLD_CONF[$key]:-}" ]] && changed=$((changed + 1))
		done
		local rc_problems
		rc_problems=$(menu_problems_count)
		if [[ "$rc_problems" -gt 0 ]]; then
			echo "Edits: $changed key(s). $(menu_red "Problems: $rc_problems")" >&2
		else
			echo "Edits: $changed key(s). Problems: $rc_problems$([[ "$changed" -gt 0 ]] && echo ". Next: a applies, d shows the diff" || echo ". Pick a section to change, or q to leave")" >&2
		fi
		local choice
		menu_read choice "> "
		menu_die_on_eof
		case "$choice" in
		m) menu_components_screen ;;
		w) menu_wizard ;;
		d) menu_diff_screen ;;
		a)
			preflight_resolve_ports_interactive || true
			if menu_reconfigure_confirm_and_validate; then
				return 0 # caller writes config.sh and applies the affected steps
			fi
			;;
		r)
			local answer
			menu_read answer "Discard all unapplied edits? [y/N] "
			if [[ "$answer" =~ ^[yY] ]]; then
				# shellcheck disable=SC2004 # CONF is associative (config.sh); $key is required, not arithmetic noise
				for key in "${!MENU_OLD_CONF[@]}"; do CONF[$key]="${MENU_OLD_CONF[$key]}"; done
				MENU_DIRTY=0
				menu_draft_delete
			fi
			;;
		s) menu_save_to_file_screen ;;
		l) menu_load_from_file_screen ;;
		b | 0)
			if [[ "$MENU_BACK_ENABLED" == "1" ]]; then
				return 20
			fi
			menu_unclear "$choice"
			;;
		q) menu_quit_confirm && {
			menu_close_input
			exit 0
		} ;;
		*)
			local idx=0
			[[ "$choice" =~ ^[0-9]+$ ]] && idx=$((10#$choice))
			if [[ "$choice" =~ ^[0-9]+$ && "$idx" -ge 1 && "$idx" -le "${#MENU_GROUPS[@]}" ]]; then
				menu_section_screen "${MENU_GROUPS[$((idx - 1))]}"
			elif [[ "$choice" == "$((${#MENU_GROUPS[@]} + 1))" ]]; then
				menu_panel_password_screen
			else
				menu_unclear "$choice"
			fi
			;;
		esac
	done
}

# menu_run_reconfigure - entry point for `install.sh reconfigure`
# without -y. Returns 0 once the user chose "Apply".
menu_run_reconfigure() {
	menu_open_input
	for key in "${!CONF[@]}"; do MENU_OLD_CONF[$key]="${CONF[$key]}"; done
	menu_reconfigure_screen
	local rc=$?
	menu_draft_delete
	menu_close_input
	return "$rc"
}

# ------------------------------------------------------------------
# Management menu (section 5.2): `dpistack` with an installed config.
# Each action runs in a subshell, so its lock and `exit` calls end with
# the action and the menu carries on.
# ------------------------------------------------------------------

# shellcheck disable=SC2034 # read by menu_reconfigure_screen
MENU_BACK_ENABLED=0
MANAGE_COMPONENTS=(suricata evebox ntopng redis panel victoriametrics prometheus node_exporter grafana)

# manage_ctl - the installed dpistack, or the install.sh next to this file
# when run from a clone (the verbs are the same).
manage_ctl() {
	# DPISTACK_BIN names another program that answers the verbs (tests).
	if [[ -n "${DPISTACK_BIN:-}" && -x "$DPISTACK_BIN" ]]; then
		echo "$DPISTACK_BIN"
		return 0
	fi
	if [[ -x "$(path_ctl_bin)" ]]; then
		path_ctl_bin
	elif [[ -x "$SCRIPT_DIR/install.sh" ]]; then
		echo "$SCRIPT_DIR/install.sh"
	else
		return 1
	fi
}

# menu_manage_ctl <args...> - runs a dpistack verb; an absent or failing
# helper prints the reason and leaves the menu running.
menu_manage_ctl() {
	local ctl rc
	if ! ctl=$(manage_ctl); then
		echo "  dpistack not found, check the installation (the selfinstall step)" >&2
		return 1
	fi
	"$ctl" "$@"
	rc=$?
	((rc == 0)) || echo "  dpistack returned code $rc" >&2
	return "$rc"
}

menu_manage_summary() {
	local ctl out active total health="no data"
	if ctl=$(manage_ctl) && out=$("$ctl" status --json 2>/dev/null) && command -v jq >/dev/null 2>&1; then
		total=$(jq '[.components[] | select(.state != "absent")] | length' <<<"$out" 2>/dev/null)
		active=$(jq '[.components[] | select(.state == "active")] | length' <<<"$out" 2>/dev/null)
		printf 'components: %s of %s active' "${active:-?}" "${total:-?}"
	else
		printf 'components: no data'
	fi
	if [[ -f "$(path_health_json)" ]] && command -v jq >/dev/null 2>&1; then
		health=$(jq -r '.overall // "no data"' "$(path_health_json)" 2>/dev/null)
	fi
	printf '  |  health: %s' "$health"
	local mode=""
	[[ -f "$(path_conf)" ]] && mode=$(sed -n 's/^SURICATA_MODE=//p' "$(path_conf)" | head -1)
	printf '  |  mode: %s' "${mode:-ids}"
}

menu_manage_logs() {
	local i=1 id choice
	for id in "${MANAGE_COMPONENTS[@]}"; do
		printf '  %d) %s\n' "$i" "$id" >&2
		i=$((i + 1))
	done
	menu_read choice "Component (number, Enter - back): "
	menu_die_on_eof
	[[ "$choice" =~ ^[0-9]+$ ]] || return 0
	((10#$choice >= 1 && 10#$choice <= ${#MANAGE_COMPONENTS[@]})) || {
		echo "  no such number" >&2
		return 0
	}
	id="${MANAGE_COMPONENTS[$((10#$choice - 1))]}"
	menu_manage_ctl logs "$id" -n 200
	menu_read choice "f - follow the log (Ctrl+C - exit), Enter - back: "
	if [[ "$choice" == "f" ]]; then
		# A no-op handler, not "ignore": the child keeps the default
		# Ctrl+C and stops, the menu itself stays.
		trap 'true' INT
		menu_manage_ctl logs "$id" -n 200 --follow
		trap 'menu_on_interrupt' INT
	fi
}

menu_manage_tests() {
	local ctl out rc
	ctl=$(manage_ctl) || {
		echo "  dpistack not found, check the installation (the selfinstall step)" >&2
		return 1
	}
	out=$("$ctl" test all --json 2>&1)
	rc=$?
	if command -v jq >/dev/null 2>&1 && jq -e . >/dev/null 2>&1 <<<"$out"; then
		jq -r '.[] | "  \(.name): \(.status) (\(.duration_ms) ms) - \(.detail)"' <<<"$out"
	else
		printf '%s\n' "$out" >&2
	fi
	((rc == 0)) || echo "  some tests failed (code $rc)" >&2
}

menu_manage_password() {
	local p1 p2 ctl
	menu_read_secret p1 "New panel password: "
	menu_die_on_eof
	[[ -n "$p1" ]] || {
		echo "  an empty password is not accepted" >&2
		return 0
	}
	menu_read_secret p2 "Repeat the password: "
	if [[ "$p1" != "$p2" ]]; then
		echo "  the passwords do not match, nothing changed" >&2
		return 0
	fi
	ctl=$(manage_ctl) || {
		echo "  dpistack not found, check the installation (the selfinstall step)" >&2
		return 1
	}
	printf '%s\n' "$p1" | "$ctl" panel-passwd
}

# menu_manage_uninstall - returns 0 only when the stack was removed.
menu_manage_uninstall() {
	local word mode
	menu_read word "Type the word \"remove\" to confirm (Enter = cancel): "
	menu_die_on_eof
	if [[ "$word" != "remove" ]]; then
		echo "  cancelled" >&2
		return 1
	fi
	echo "  1) normal removal   2) removal with data (--purge)" >&2
	menu_read mode "> "
	case "$mode" in
	1) (cmd_uninstall) ;;
	2) (PURGE=1 cmd_uninstall) ;;
	*)
		echo "  cancelled" >&2
		return 1
		;;
	esac
}

# --- the submenus of the control menu: the commands that were only
# on the command line, grouped by task. Each one only calls the same verb a
# person would type, so nothing here has a rule of its own.

# menu_sub_read <var> <prompt> - a line for a submenu; Enter or 0 is "back".
menu_sub_read() {
	local __v="$1"
	menu_read "$__v" "$2"
	menu_die_on_eof
}

# menu_manage_component_states - "<id> <state>" for every installed component.
menu_manage_component_states() {
	local ctl out
	ctl=$(manage_ctl) || return 0
	out=$("$ctl" status --json 2>/dev/null) || return 0
	command -v jq >/dev/null 2>&1 || return 0
	jq -r '.components[] | select(.state != "absent") | "\(.id) \(.state)"' <<<"$out" 2>/dev/null
}

menu_manage_services() {
	local choice action id state
	while true; do
		local -a ids=()
		echo >&2
		menu_bold "Start, stop, restart" >&2
		echo >&2
		local i=1
		while read -r id state; do
			[[ -n "$id" ]] || continue
			ids+=("$id")
			printf '  %2d) %-16s %s\n' "$i" "$id" "$state" >&2
			i=$((i + 1))
		done < <(menu_manage_component_states)
		if ((${#ids[@]} == 0)); then
			echo "  no installed components were found (dpistack status shows why)" >&2
			return 0
		fi
		menu_sub_read choice "Component (number, Enter or 0 = back): "
		[[ "$choice" =~ ^[0-9]+$ ]] || return 0
		((10#$choice == 0)) && return 0
		if ((10#$choice > ${#ids[@]})); then
			menu_unclear "$choice"
			continue
		fi
		id="${ids[$((10#$choice - 1))]}"
		echo "  1) restart   2) stop   3) start$([[ "$id" == suricata ]] && echo "   4) reload the rules without stopping")" >&2
		menu_sub_read action "$id: (Enter or 0 = back): "
		case "$action" in
		1) menu_confirm "Restart $id?" && menu_manage_ctl restart "$id" ;;
		2)
			if menu_confirm "Stop $id?$([[ "$id" == panel ]] && echo " The panel will stop answering")" n; then
				menu_manage_ctl stop "$id"
			fi
			;;
		3) menu_manage_ctl start "$id" ;;
		4) [[ "$id" == suricata ]] && menu_manage_ctl reload suricata ;;
		"" | 0) ;;
		*) menu_unclear "$action" ;;
		esac
	done
}

menu_manage_rules() {
	local choice q sid act
	while true; do
		echo >&2
		menu_bold "Rules and alerts" >&2
		echo >&2
		echo "  1) Update the rules now (rolls back on error)   2) Statistics   3) Update history" >&2
		echo "  4) Search rules by text or number               5) Turn one rule on or off" >&2
		echo "  6) Alerts   7) Exceptions (what Suricata stays silent about)   0) back (Enter too)" >&2
		menu_sub_read choice "> "
		case "$choice" in
		"" | 0) return 0 ;;
		1) menu_confirm "Update the rules now?" && menu_manage_ctl rules-update ;;
		2) menu_manage_ctl rules-stats ;;
		3) menu_manage_ctl rules-history ;;
		4)
			menu_sub_read q "Text or rule number (Enter = back): "
			[[ -n "$q" ]] && menu_manage_ctl rules-search "$q"
			;;
		5)
			menu_sub_read sid "Rule number, the sid (Enter = back): "
			[[ -n "$sid" ]] || continue
			if [[ ! "$sid" =~ ^[0-9]{1,10}$ ]]; then
				echo "  a rule number is digits only" >&2
				continue
			fi
			menu_sub_read act "enable or disable (Enter = back): "
			[[ "$act" == enable || "$act" == disable ]] || continue
			menu_manage_ctl rules-sid "$act" "$sid" &&
				echo "  takes effect at the next rules update (item 1)" >&2
			;;
		6) menu_manage_ctl alerts list ;;
		7) menu_manage_ctl exceptions list ;;
		*) menu_unclear "$choice" ;;
		esac
	done
}

menu_manage_mode() {
	local choice name answer
	while true; do
		echo >&2
		menu_bold "Mode and interfaces" >&2
		echo >&2
		menu_manage_ctl mode status
		menu_manage_ctl iface list
		echo "  1) Switch to IDS (watch only)   2) Switch to IPS (can block)" >&2
		echo "  3) Add a capture interface      4) Remove a capture interface   0) back (Enter too)" >&2
		menu_sub_read choice "> "
		case "$choice" in
		"" | 0) return 0 ;;
		1) menu_confirm "Switch Suricata to IDS?" && menu_manage_ctl mode ids ;;
		2)
			menu_confirm "Switch Suricata to IPS? It can block traffic, and rolls back by itself unless you confirm" n || continue
			menu_manage_ctl mode ips --confirm-timeout 120 || continue
			menu_sub_read answer "Still connected? Type yes within 120 s to keep IPS (otherwise it rolls back): "
			if [[ "${answer,,}" == "yes" ]]; then
				menu_manage_ctl mode-confirm
			else
				echo "  not confirmed: the switch rolls back by itself" >&2
			fi
			;;
		3)
			menu_sub_read name "Interface name (Enter = back): "
			[[ -n "$name" ]] && menu_confirm "Add $name? Suricata restarts" && menu_manage_ctl iface add "$name"
			;;
		4)
			menu_sub_read name "Interface name (Enter = back): "
			[[ -n "$name" ]] && menu_confirm "Remove $name? Suricata restarts" && menu_manage_ctl iface remove "$name"
			;;
		*) menu_unclear "$choice" ;;
		esac
	done
}

menu_manage_backup() {
	local choice file
	while true; do
		echo >&2
		menu_bold "Backup" >&2
		echo >&2
		echo "  1) Create a backup   2) List the backups   3) Check a backup file   4) Restore from a backup file   0) back (Enter too)" >&2
		menu_sub_read choice "> "
		case "$choice" in
		"" | 0) return 0 ;;
		1) menu_manage_ctl backup create ;;
		2) menu_manage_ctl backup list ;;
		3)
			menu_sub_read file "Backup file (Enter = back): "
			[[ -n "$file" ]] && menu_manage_ctl backup verify "$file"
			;;
		4)
			menu_sub_read file "Backup file (Enter = back): "
			[[ -n "$file" ]] || continue
			echo "  what a restore would do:" >&2
			menu_manage_ctl backup restore "$file" --dry-run || continue
			menu_confirm "Restore it now?" n && menu_manage_ctl backup restore "$file"
			;;
		*) menu_unclear "$choice" ;;
		esac
	done
}

menu_manage_users() {
	local choice name role p1 p2 id ctl
	while true; do
		echo >&2
		menu_bold "Users and tokens" >&2
		echo >&2
		echo "  1) List the users   2) Add a user   3) Change a password   4) Disable or enable a user   5) Remove a user" >&2
		echo "  6) List the API tokens   7) End an API token   0) back (Enter too)" >&2
		menu_sub_read choice "> "
		case "$choice" in
		"" | 0) return 0 ;;
		1) menu_manage_ctl users list ;;
		2)
			menu_sub_read name "User name (Enter = back): "
			[[ -n "$name" ]] || continue
			menu_sub_read role "Role: viewer, analyst, operator or admin (Enter = back): "
			[[ "$role" =~ ^(viewer|analyst|operator|admin)$ ]] || {
				[[ -z "$role" ]] || echo "  the role is one of viewer, analyst, operator, admin" >&2
				continue
			}
			menu_read_secret p1 "Password for $name: "
			menu_read_secret p2 "Repeat the password: "
			if [[ "$p1" != "$p2" ]]; then
				echo "  the passwords do not match, nothing changed" >&2
				continue
			fi
			ctl=$(manage_ctl) || continue
			printf '%s\n' "$p1" | "$ctl" users add "$name" "$role"
			;;
		3)
			menu_sub_read name "User name (Enter = back): "
			[[ -n "$name" ]] || continue
			menu_read_secret p1 "New password for $name: "
			menu_read_secret p2 "Repeat the password: "
			if [[ "$p1" != "$p2" ]]; then
				echo "  the passwords do not match, nothing changed" >&2
				continue
			fi
			ctl=$(manage_ctl) || continue
			printf '%s\n' "$p1" | "$ctl" users passwd "$name"
			;;
		4)
			menu_sub_read name "User name (Enter = back): "
			[[ -n "$name" ]] || continue
			menu_sub_read role "disable or enable (Enter = back): "
			[[ "$role" == disable || "$role" == enable ]] && menu_manage_ctl users "$role" "$name"
			;;
		5)
			menu_sub_read name "User name (Enter = back): "
			[[ -n "$name" ]] && menu_confirm "Remove the user $name?" n && menu_manage_ctl users remove "$name"
			;;
		6) menu_manage_ctl tokens list ;;
		7)
			menu_sub_read id "Token id (Enter = back): "
			[[ -n "$id" ]] && menu_confirm "End the token $id? A script that uses it stops working" n && menu_manage_ctl tokens revoke "$id"
			;;
		*) menu_unclear "$choice" ;;
		esac
	done
}

menu_manage_checks() {
	local choice
	while true; do
		echo >&2
		menu_bold "Checks and addresses" >&2
		echo >&2
		echo "  1) Where to open the screens   2) Health now   3) What is not running, and why" >&2
		echo "  4) Security check of the panel   5) Report for support (a file, no secrets)   0) back (Enter too)" >&2
		menu_sub_read choice "> "
		case "$choice" in
		"" | 0) return 0 ;;
		1) menu_manage_ctl info ;;
		2) menu_manage_ctl health ;;
		3) menu_manage_ctl diagnose ;;
		4) menu_manage_ctl security check ;;
		5) menu_manage_ctl diag ;;
		*) menu_unclear "$choice" ;;
		esac
	done
}

menu_run_manage() {
	menu_open_input
	local choice rc answer
	while true; do
		echo >&2
		echo "$(menu_bold "dpistack v${DPISTACK_VERSION}")  |  Managing the installed stand" >&2
		echo "Config: $(path_conf)  |  $(menu_manage_summary)" >&2
		echo >&2
		echo "  1) Configure                     config sections, diff, apply" >&2
		echo "  2) Component status" >&2
		echo "  3) Logs" >&2
		echo "  4) Run tests" >&2
		echo "  5) Upgrade packages" >&2
		echo "  6) Uninstall" >&2
		echo "  7) Panel password" >&2
		echo >&2
		echo "  s) Start, stop, restart    m) Mode and interfaces   r) Rules and alerts" >&2
		echo "  k) Backup                  u) Users and tokens      c) Checks and addresses" >&2
		echo "  q) Quit" >&2
		menu_read choice "> "
		menu_die_on_eof
		case "$choice" in
		1)
			(
				MENU_BACK_ENABLED=1
				cmd_reconfigure
			)
			rc=$?
			((rc == 0)) || echo "  configuration finished with code $rc" >&2
			;;
		2) menu_manage_ctl status ;;
		3) menu_manage_logs ;;
		4) menu_manage_tests ;;
		5)
			menu_read answer "Upgrade packages? [y/N] "
			if [[ "$answer" =~ ^[yY] ]]; then
				(cmd_upgrade) || echo "  upgrade failed" >&2
			fi
			;;
		6)
			if menu_manage_uninstall; then
				menu_close_input
				return 0
			fi
			;;
		7) menu_manage_password ;;
		s) menu_manage_services ;;
		m) menu_manage_mode ;;
		r) menu_manage_rules ;;
		k) menu_manage_backup ;;
		u) menu_manage_users ;;
		c) menu_manage_checks ;;
		q | Q)
			menu_close_input
			return 0
			;;
		*) menu_unclear "$choice" ;;
		esac
	done
}
