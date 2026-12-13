#!/usr/bin/env bash
# "geoip" step (task 87): the country, city and autonomous-system databases are
# downloaded by themselves when they are missing, and a systemd timer renews
# them, so the user enters nothing. The work of fetching, checking and switching
# is `dpistack geoip update` (lib/geoip.sh); this step decides when to run it and
# writes the timer. A host without a network is only a warning: the rest of the
# install does not wait for a database.

GEOIP_TIMER="dpistack-geoip.timer"

geoip_enabled() {
	[[ "${CONF[GEOIP]:-on}" == "on" ]]
}

geoip_timer_wanted() {
	geoip_enabled && [[ "${CONF[GEOIP_UPDATE]:-on}" == "on" ]]
}

geoip_render_service() {
	render_template "$SCRIPT_DIR/templates/dpistack-geoip.service.tpl" \
		"LIB_DIR=$(path_installer_copy_dir)/lib" \
		"CTL_BIN=$(path_ctl_bin)"
}

geoip_render_timer() {
	render_template "$SCRIPT_DIR/templates/dpistack-geoip.timer.tpl" \
		"CALENDAR=${CONF[GEOIP_UPDATE_CALENDAR]:-weekly}"
}

geoip_file_matches() {
	# geoip_file_matches <path> <expected-content>
	[[ -f "$1" ]] || return 1
	[[ "$(printf '%s\n' "$2" | state_hash_content)" == "$(state_hash_content <"$1")" ]]
}

# geoip_databases_ok - 0 when every database that is on is in place and comes
# from the source configured for it.
geoip_databases_ok() {
	local dir kind source have
	dir=$(geoip_dir)
	for kind in "${GEOIP_KINDS[@]}"; do
		source=$(geoip_source "$kind")
		[[ "$source" == off ]] && continue
		[[ -s "$dir/current/$kind.mmdb" ]] || return 1
		have=$(jq -r --arg k "$kind" '.sources[$k] // ""' "$dir/geoip.json" 2>/dev/null)
		[[ "$have" == "$source" ]] || return 1
	done
	return 0
}

geoip_remove_units() {
	if [[ "${DRY_RUN:-0}" != "1" && (-f "$(path_geoip_timer_unit)" || -f "$(path_geoip_service_unit)") ]]; then
		run systemctl disable --now "$GEOIP_TIMER"
		rm -f "$(path_geoip_timer_unit)" "$(path_geoip_service_unit)"
		run systemctl daemon-reload
	fi
	return 0
}

step_geoip_check() {
	if ! geoip_enabled; then
		[[ ! -f "$(path_geoip_timer_unit)" && ! -f "$(path_geoip_service_unit)" ]]
		return
	fi
	if geoip_timer_wanted; then
		geoip_file_matches "$(path_geoip_service_unit)" "$(geoip_render_service)" || return 1
		geoip_file_matches "$(path_geoip_timer_unit)" "$(geoip_render_timer)" || return 1
	else
		[[ ! -f "$(path_geoip_timer_unit)" && ! -f "$(path_geoip_service_unit)" ]] || return 1
	fi
	command -v jq >/dev/null 2>&1 || return 1
	geoip_databases_ok && geoip_published_ok
}

step_geoip_apply() {
	if ! geoip_enabled; then
		geoip_remove_units
		return 0
	fi
	command -v jq >/dev/null 2>&1 || pkg_install jq || return 1
	command -v curl >/dev/null 2>&1 || pkg_install curl || return 1

	if geoip_timer_wanted; then
		write_rendered_file "$(path_geoip_service_unit)" "$(geoip_render_service)"
		write_rendered_file "$(path_geoip_timer_unit)" "$(geoip_render_timer)"
		run systemctl daemon-reload || return 1
		run systemctl enable --now "$GEOIP_TIMER" || return 1
		# A changed calendar needs the timer restarted to take effect.
		run systemctl restart "$GEOIP_TIMER" || return 1
	else
		geoip_remove_units
	fi

	if [[ "${DRY_RUN:-0}" == "1" ]]; then
		printf '+ %s\n' "$(path_ctl_bin) geoip update"
	elif geoip_databases_ok && ! geoip_published_ok; then
		# Downloaded before the files were published for ntopng and Suricata.
		geoip_publish_current
	elif ! geoip_databases_ok; then
		# In a subshell: the verb leaves through `fail`. A host that is offline
		# or a server that is down is a warning, the timer tries again.
		if ! (geoip_update); then
			echo "warning: the GeoIP databases could not be downloaded now; the timer tries again, or run dpistack geoip update" >&2
		fi
	fi
	return 0
}

step_geoip_plan() {
	if ! geoip_enabled; then
		echo "geoip: GEOIP=off, no databases and no timer"
		return 0
	fi
	local kind line=""
	for kind in "${GEOIP_KINDS[@]}"; do
		line+="$kind=$(geoip_source "$kind") "
	done
	echo "geoip: databases ${line% } in $(geoip_dir), downloaded when missing"
	if geoip_timer_wanted; then
		echo "geoip: timer $GEOIP_TIMER, OnCalendar=${CONF[GEOIP_UPDATE_CALENDAR]:-weekly}"
	else
		echo "geoip: GEOIP_UPDATE=off, the timer is not created/is removed"
	fi
}
