#!/usr/bin/env bash
# "panel" step: the system user `dpistack`, the sudoers rule that lets it
# run only dpistack (section 4.2, 4.5), the panel binary (PANEL_SOURCE:
# built from panel/ with Go, or a ready dpistack-panel next to install.sh)
# and the systemd unit (section 9).

PANEL_USER="dpistack"
PANEL_SERVICE="dpistack-panel.service"
PANEL_SRC_HASH_KEY="panel.src_hash"

# panel_prebuilt_path - the ready binary next to install.sh: the one for
# this CPU (dpistack-panel-linux-amd64 or -arm64, as the release archive
# ships them), else a plain dpistack-panel. When neither exists it names
# the file a release archive would have, for messages.
panel_prebuilt_path() {
	local arch f
	case "$(uname -m)" in
	x86_64) arch=amd64 ;;
	aarch64 | arm64) arch=arm64 ;;
	*) arch=$(uname -m) ;;
	esac
	for f in "$ORIGIN_DIR/dpistack-panel-linux-$arch" "$ORIGIN_DIR/dpistack-panel"; do
		if [[ -f "$f" ]]; then
			echo "$f"
			return 0
		fi
	done
	echo "$ORIGIN_DIR/dpistack-panel-linux-$arch"
}

# panel_source_mode - build or prebuilt. auto (the default) takes the ready
# binary when one lies next to install.sh, as in a release archive, and
# builds from panel/ otherwise, as in a git checkout.
panel_source_mode() {
	case "${CONF[PANEL_SOURCE]:-auto}" in
	auto)
		if [[ -f "$(panel_prebuilt_path)" ]]; then
			echo prebuilt
		else
			echo build
		fi
		;;
	*) echo "${CONF[PANEL_SOURCE]}" ;;
	esac
}

# panel_src_hash - one hash over everything the binary is built from, so
# a changed source or web file rebuilds it and an unchanged one does not.
panel_src_hash() {
	[[ -d "$ORIGIN_DIR/panel" ]] || return 1
	(cd "$ORIGIN_DIR/panel" &&
		find . -type f \( -name '*.go' -o -name go.mod -o -name go.sum -o -path './web/*' \) -print0 |
		sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)
}

# panel_token_wanted - 0 when GET /metrics is on and there is a token to guard
# it. The token reaches the panel through a file: a flag would show in ps
# and in the unit.
panel_token_wanted() {
	[[ "${CONF[METRICS_EXPORT]:-yes}" == "yes" && -n "${SECRETS[METRICS_TOKEN]:-}" ]]
}

# panel_token_matches - the token file holds the current token when /metrics
# is on, and does not exist when it is off.
panel_token_matches() {
	local file
	file=$(path_metrics_token)
	if panel_token_wanted; then
		[[ -f "$file" && "$(<"$file")" == "${SECRETS[METRICS_TOKEN]}" ]]
	else
		[[ ! -e "$file" ]]
	fi
}

# The panel serves HTTPS itself (tasks 64 and 66): always, except behind
# nginx, which holds the certificate then (NGINX_TLS).
panel_tls_wanted() {
	! access_proxied
}

panel_tls_cert() {
	if [[ "${CONF[PANEL_TLS]:-selfsigned}" == "existing" ]]; then
		echo "${CONF[PANEL_CERT]}"
	else
		path_panel_tls_cert
	fi
}

panel_tls_key() {
	if [[ "${CONF[PANEL_TLS]:-selfsigned}" == "existing" ]]; then
		echo "${CONF[PANEL_KEY]}"
	else
		path_panel_tls_key
	fi
}

# panel_tls_check - 0 when the certificate the panel is told to serve is
# there. A certificate that is about to expire is the watchdog's to renew.
panel_tls_check() {
	panel_tls_wanted || return 0
	[[ -f "$(panel_tls_cert)" && -f "$(panel_tls_key)" ]] || return 1
	if [[ "${CONF[PANEL_TLS]}" == "selfsigned" ]]; then
		openssl x509 -in "$(panel_tls_cert)" -noout -checkend 0 >/dev/null 2>&1 || return 1
	fi
}

# panel_tls_apply - makes the self-signed pair, or checks that the panel user
# can read the pair that was named. The panel stops at start on a pair it
# cannot read, so this says why before the unit is started.
panel_tls_apply() {
	panel_tls_wanted || return 0
	local cert key
	cert=$(panel_tls_cert)
	key=$(panel_tls_key)
	if [[ "${CONF[PANEL_TLS]}" == "selfsigned" ]]; then
		if [[ ! -f "$cert" || ! -f "$key" ]] || tls_due "$cert"; then
			tls_make_selfsigned "$cert" "$key" "dpistack-panel" "$PANEL_USER" || return 1
		fi
		return 0
	fi
	if [[ "${DRY_RUN:-0}" != "1" ]]; then
		local f
		for f in "$cert" "$key"; do
			if [[ ! -s "$f" ]]; then
				echo "panel: PANEL_TLS=existing: $f does not exist or is empty" >&2
				return 1
			fi
			if id "$PANEL_USER" >/dev/null 2>&1 && command -v runuser >/dev/null 2>&1 && ! runuser -u "$PANEL_USER" -- test -r "$f" 2>/dev/null; then
				echo "panel: PANEL_TLS=existing: the user $PANEL_USER cannot read $f (give the group $PANEL_USER read access to it and to its directory)" >&2
				return 1
			fi
		done
	fi
}

# panel_args - the flags of the panel (section 9). The panel does not read
# dpistack.conf, so LAN_CIDR=auto is resolved here.
panel_args() {
	local mode port
	mode=$(access_policy)
	port=$(access_backend_port "${CONF[PANEL_PORT]:-9800}")
	local host args cidr=""
	host=$(access_effective_bind_host)
	if [[ "$mode" != "localhost" ]]; then
		cidr=$(access_effective_lan_cidr) || cidr=""
		if [[ "$mode" == "lan" && -z "$cidr" ]]; then
			# The same closed fallback as the access step: nobody but the
			# host itself gets in until LAN_CIDR is set by hand.
			echo "panel: LAN_CIDR cannot be determined, the panel is open for 127.0.0.1 only (set LAN_CIDR)" >&2
			cidr="127.0.0.1/32"
		fi
	fi
	args="-addr ${host}:${port} -access ${mode}"
	[[ -n "$cidr" ]] && args+=" -lan-cidr ${cidr}"
	args+=" -auth-file $(path_panel_auth) -users-file $(path_users) -health-file $(path_health_json) -ctl $(path_ctl_bin) -metrics-file $(path_metrics_json) -audit-file $(path_audit_jsonl) -backups-dir $(path_backup_archives_dir)"
	args+=" -version ${DPISTACK_VERSION}"
	[[ "${CONF[AI_ENABLE]:-yes}" == no ]] && args+=" -disable-ai"
	if panel_tls_wanted; then
		args+=" -tls-cert $(panel_tls_cert) -tls-key $(panel_tls_key)"
	fi
	case "${CONF[PANEL_2FA_REQUIRED]:-no}" in
	yes) args+=" -require-2fa=yes" ;;
	privileged) args+=" -require-2fa=privileged" ;;
	esac
	# The days count only while the policy is on, so with it off the unit stays as it was.
	if [[ "${CONF[PANEL_2FA_REQUIRED]:-no}" != "no" && "${CONF[PANEL_2FA_GRACE_DAYS]:-0}" -gt 0 ]]; then
		args+=" -2fa-grace-days ${CONF[PANEL_2FA_GRACE_DAYS]}"
	fi
	# Without the flag the panel shows that viewing events is off.
	[[ "${CONF[EVE_FILE]:-yes}" == "yes" ]] && args+=" -eve-file $(path_suricata_eve_json)"
	# The traffic history counts flows from eve.json (the panel does that only
	# when there is an event file), but the interface history is saved in the
	# same directory and needs no eve.json, so the option is always there.
	args+=" -traffic-file $(path_traffic_json)"
	args+=" -flow-store-dir $(path_flow_store_dir) -flow-store-days ${CONF[FLOW_STORE_DAYS]:-30d} -flow-store-max ${CONF[FLOW_STORE_MAX]:-10GB}"
	args+=" -prefs-file $(path_prefs_json)"
	# where an address is and who owns it: the databases are files on this host
	if [[ "${CONF[GEOIP]:-on}" == "on" ]]; then
		args+=" -geoip-dir $(geoip_dir) -geoip-show ${CONF[GEOIP_SHOW]:-full}"
	fi
	# The Tests and Alerts screens read these two files whatever /metrics does.
	args+=" -tests-file $(path_tests_last_json) -events-file $(path_events_jsonl)"
	# Without a token file /metrics does not exist (404).
	if panel_token_wanted; then
		local disks
		disks=$(dirname "$(path_suricata_eve_json)")
		[[ "${CONF[EVEBOX_DB]:-sqlite}" == "sqlite" ]] && disks+=",$(path_evebox_data_dir)"
		args+=" -metrics-token-file $(path_metrics_token) -rules-file $(path_suricata_ruleset) -disk-paths ${disks}"
	fi
	echo "$args"
}

panel_render_service() {
	local args
	args=$(panel_args) || return 1
	render_template "$SCRIPT_DIR/templates/dpistack-panel.service.tpl" \
		"USER=$PANEL_USER" \
		"PANEL_BIN=$(path_panel_bin)" \
		"ARGS=$args"
}

panel_unit_matches() {
	local path expected
	path=$(path_panel_service_unit)
	[[ -f "$path" ]] || return 1
	expected=$(panel_render_service) || return 1
	[[ "$(printf '%s\n' "$expected" | state_hash_content)" == "$(state_hash_content <"$path")" ]]
}

# panel_bin_current - the installed binary is the one this run would install.
panel_bin_current() {
	local bin src
	bin=$(path_panel_bin)
	[[ -x "$bin" ]] || return 1
	if [[ "$(panel_source_mode)" == "prebuilt" ]]; then
		# Run from the installed copy (dpistack reconfigure) there is no
		# ready binary next to the script any more: what is installed stays.
		[[ -f "$(panel_prebuilt_path)" ]] || return 0
		cmp -s "$(panel_prebuilt_path)" "$bin"
		return
	fi
	# Without the sources (an installer copy) there is nothing to rebuild from.
	src=$(panel_src_hash) || return 0
	[[ "$(state_read_value "$PANEL_SRC_HASH_KEY")" == "$src" ]]
}

# panel_go_required - the Go version panel/go.mod asks for (empty without sources).
panel_go_required() {
	awk '/^go /{print $2; exit}' "$ORIGIN_DIR/panel/go.mod" 2>/dev/null
}

# panel_host_go_ok - 0 when the host has a Go that is not older than go.mod asks.
panel_host_go_ok() {
	command -v go >/dev/null 2>&1 || return 1
	local need have
	need=$(panel_go_required)
	have=$(go version 2>/dev/null | sed -n 's/^go version go\([0-9][0-9.]*\).*/\1/p')
	[[ -n "$have" ]] || return 1
	[[ -z "$need" ]] && return 0
	[[ "$(printf '%s\n%s\n' "$need" "$have" | sort -V | head -1)" == "$need" ]]
}

# panel_go_image - the Go image that builds the panel in a container when the
# host has no suitable Go (golang:1.26 for go 1.26.0). DPISTACK_GO_IMAGE
# overrides it.
panel_go_image() {
	local need
	need=$(panel_go_required)
	echo "${DPISTACK_GO_IMAGE:-golang:${need%.*}}"
}

# panel_ldflags - the linker flags of the panel build: "-s -w" and, when the
# sources say which commit they are, the commit and its date for the Build
# info window. The commit comes from the git checkout, or from BUILD_INFO
# (git substitutes it in `git archive` tarballs, the release workflow writes
# it); an unsubstituted or missing file stamps nothing.
panel_ldflags() {
	local commit="" when="" f="$ORIGIN_DIR/BUILD_INFO"
	if [[ -d "$ORIGIN_DIR/.git" ]] && command -v git >/dev/null 2>&1; then
		commit=$(git -C "$ORIGIN_DIR" rev-parse HEAD 2>/dev/null || true)
		when=$(git -C "$ORIGIN_DIR" show -s --format=%cI HEAD 2>/dev/null || true)
	elif [[ -f "$f" ]]; then
		commit=$(sed -n 's/^commit=//p' "$f" | head -n1)
		when=$(sed -n 's/^date=//p' "$f" | head -n1)
	fi
	[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || commit=""
	[[ "$when" =~ ^[0-9T:+Z.-]{10,32}$ ]] || when=""
	local flags="-s -w"
	[[ -n "$commit" ]] && flags+=" -X main.buildCommit=$commit"
	[[ -n "$commit" && -n "$when" ]] && flags+=" -X main.buildTime=$when"
	printf '%s' "$flags"
}

# panel_can_build_in_container - Docker is there and its daemon answers, so
# Go on the host is not needed.
panel_can_build_in_container() {
	command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1
}

# panel_build_in_container <out-file> - the same go build, inside the Go
# image: the sources are mounted read-only, the caches and the result live in
# one scratch directory (the installer runs as root, so is the container).
panel_build_in_container() {
	local out="$1" dir
	dir=$(mktemp -d) || return 1
	if ! run docker run --rm -v "$ORIGIN_DIR/panel:/src:ro" -v "$dir:/out" -w /src \
		-e CGO_ENABLED=0 -e GOCACHE=/out/gocache -e GOMODCACHE=/out/gomod -e GOFLAGS=-buildvcs=false \
		"$(panel_go_image)" go build -trimpath -ldflags "-s -w" -o /out/dpistack-panel ./cmd/panel; then
		rm -rf "$dir"
		return 1
	fi
	if [[ "${DRY_RUN:-0}" != "1" ]]; then
		install -m 0755 "$dir/dpistack-panel" "$out" || {
			rm -rf "$dir"
			return 1
		}
	fi
	rm -rf "$dir"
	return 0
}

panel_bin_install() {
	local bin tmp
	bin=$(path_panel_bin)
	if [[ "$(panel_source_mode)" == "prebuilt" ]]; then
		run install -D -m 0755 "$(panel_prebuilt_path)" "$bin" || return 1
		return 0
	fi
	tmp=$(mktemp) || return 1
	if panel_host_go_ok; then
		if ! (cd "$ORIGIN_DIR/panel" &&
			run env CGO_ENABLED=0 go build -trimpath -ldflags "$(panel_ldflags)" -o "$tmp" ./cmd/panel); then
			rm -f "$tmp"
			log "ERROR" "panel: the build failed (see the Go output above; a ready binary: PANEL_SOURCE=prebuilt)"
			return 1
		fi
	elif panel_can_build_in_container; then
		# The host Go is missing or too old: build in the Go image.
		log "INFO" "panel: no suitable Go on the host, building in the container $(panel_go_image)"
		if ! panel_build_in_container "$tmp"; then
			rm -f "$tmp"
			log "ERROR" "panel: the build in the container $(panel_go_image) failed (see the output above; a ready binary: PANEL_SOURCE=prebuilt)"
			return 1
		fi
	else
		rm -f "$tmp"
		log "ERROR" "panel: no Go $(panel_go_required) on the host and no Docker to build in (install either, or use a ready binary: PANEL_SOURCE=prebuilt)"
		return 1
	fi
	run install -D -m 0755 "$tmp" "$bin" || {
		rm -f "$tmp"
		return 1
	}
	rm -f "$tmp"
	[[ "${DRY_RUN:-0}" == "1" ]] || state_write_value "$PANEL_SRC_HASH_KEY" "$(panel_src_hash)"
	return 0
}

panel_render_sudoers() {
	render_template "$SCRIPT_DIR/templates/sudoers.tpl" \
		"PANEL_USER=$PANEL_USER" \
		"CTL_BIN=$(path_ctl_bin)"
}

step_panel_check() {
	getent passwd "$PANEL_USER" >/dev/null 2>&1 || return 1
	panel_tls_check || return 1

	local path
	path=$(path_sudoers)
	[[ -f "$path" ]] || return 1
	local expected actual
	expected=$(panel_render_sudoers | state_hash_content)
	actual=$(state_hash_content <"$path")
	[[ "$expected" == "$actual" ]] || return 1
	[[ "$(stat -c %a "$path")" == "440" ]] || return 1

	[[ -f "$(path_metrics_json)" ]] || return 1
	panel_token_matches || return 1
	panel_bin_current || return 1
	if docker_wanted panel; then
		docker_service_check panel || return 1
		# the native unit must be gone, or it would hold the port
		[[ "$(systemctl is-active "$PANEL_SERVICE" 2>/dev/null)" != "active" ]] || return 1
	else
		panel_unit_matches || return 1
		# a container left from PANEL_RUNTIME=docker would hold the port
		if [[ -f "$(path_compose_yaml)" ]] && docker_service_running panel 2>/dev/null; then
			return 1
		fi
	fi
	return 0
}

# panel_warn_unit_overrides - a drop-in of dpistack-panel.service that sets
# ExecStart replaces the command line the installer renders, so nothing new in
# it reaches the panel: a field report (R212) had an old hand-written
# line with -version 0.32.1, which kept the corner and the update notice at
# 0.32.1 after a clean reinstall of 0.39.1 and left out -backups-dir. Said once
# per apply, with the file named; the file is never touched. An empty
# "ExecStart=" line (a reset) is not a replacement by itself.
panel_warn_unit_overrides() {
	local dir f
	dir="$(path_panel_service_unit).d"
	[[ -d "$dir" ]] || return 0
	for f in "$dir"/*.conf; do
		[[ -e "$f" ]] || continue
		if grep -Eq '^[[:space:]]*ExecStart=[^[:space:]]' "$f"; then
			log "WARN" "panel: $f sets ExecStart and replaces the command line of the installer; the version, the options and the paths it renders do not reach the panel. Move the file away and use BIND_ADDR and LAN_CIDR in dpistack.conf instead"
		fi
	done
	return 0
}

step_panel_apply() {
	if ! getent passwd "$PANEL_USER" >/dev/null 2>&1; then
		run useradd --system --no-create-home --shell /usr/sbin/nologin "$PANEL_USER" || return 1
	fi
	# eve.json belongs to the suricata group (4.2: the user reads it).
	if getent group suricata >/dev/null 2>&1; then
		run usermod -a -G suricata "$PANEL_USER" || return 1
	fi

	# panel.auth is written before this step, when the group is missing.
	if [[ -f "$(path_panel_auth)" ]]; then
		run chown root:dpistack "$(path_panel_auth)" || return 1
	fi
	# An upgrade from the one-password panel: users.json is made from panel.auth.
	if [[ "${DRY_RUN:-0}" != "1" ]] && declare -F users_ensure >/dev/null; then
		users_ensure || return 1
	fi
	if [[ -f "$(path_users)" ]]; then
		run chown root:dpistack "$(path_users)" || return 1
	fi

	# The panel keeps its graph history in metrics.json and may write nothing
	# else in the state directory (health.json, state and the backups stay
	# root's), so only this one file is its own. An existing history is kept.
	local mfile
	mfile=$(path_metrics_json)
	if [[ ! -e "$mfile" ]]; then
		run install -D -m 0640 /dev/null "$mfile" || return 1
	fi
	run chown "$PANEL_USER:$PANEL_USER" "$mfile" || return 1

	# Before the unit, which names these files.
	panel_tls_apply || return 1

	# The audit log (the audit log) has a directory of its own, because the panel
	# rotates it (it renames files) and the state directory stays root's.
	# Root appends to the same file when it runs a verb by hand.
	local adir
	adir=$(path_audit_dir)
	run mkdir -p "$adir" || return 1
	run chown "$PANEL_USER:$PANEL_USER" "$adir" || return 1
	run chmod 0770 "$adir" || return 1

	# The traffic history (traffic.json, 7 days by application and device) and the
	# interface history (interfaces.json, one hour) have a directory of their
	# own for the same reason as the audit log: the panel saves them through a
	# temporary file and a rename, and that needs a directory it owns.
	local store
	store=$(path_flow_store_dir)
	run mkdir -p "$store" || return 1
	run chown "$PANEL_USER:$PANEL_USER" "$store" || return 1
	run chmod 0700 "$store" || return 1

	local tdir
	tdir=$(path_traffic_dir)
	run mkdir -p "$tdir" || return 1
	run chown "$PANEL_USER:$PANEL_USER" "$tdir" || return 1
	run chmod 0750 "$tdir" || return 1

	# The preferences of the users (theme, language: prefs.json) have a
	# directory of their own for the same reason. They are cosmetic and are
	# not part of a backup.
	local pdir
	pdir=$(path_prefs_dir)
	run mkdir -p "$pdir" || return 1
	run chown "$PANEL_USER:$PANEL_USER" "$pdir" || return 1
	run chmod 0750 "$pdir" || return 1

	# The bearer token of /metrics: readable by the panel, nobody else. In a
	# dry run only the fact is printed, never the value.
	local tfile
	tfile=$(path_metrics_token)
	if panel_token_wanted; then
		if [[ "${DRY_RUN:-0}" == "1" ]]; then
			echo "+ write $tfile (0640 root:$PANEL_USER)"
		else
			printf '%s\n' "${SECRETS[METRICS_TOKEN]}" | atomic_write "$tfile" 0640 || return 1
			run chown "root:$PANEL_USER" "$tfile" || return 1
		fi
	else
		run rm -f "$tfile" || return 1
	fi

	# A broken sudoers file locks sudo out, so visudo checks a temp copy
	# before anything lands in /etc/sudoers.d.
	local content tmp
	content=$(panel_render_sudoers) || return 1
	if [[ "${DRY_RUN:-0}" != "1" ]]; then
		tmp=$(mktemp)
		printf '%s\n' "$content" >"$tmp"
		if ! visudo -cf "$tmp" >&2; then
			rm -f "$tmp"
			log "ERROR" "panel: visudo rejected the sudoers rule"
			return 1
		fi
		rm -f "$tmp"
	fi
	write_rendered_file "$(path_sudoers)" "$content" 0440
	run chmod 0440 "$(path_sudoers)" || return 1

	# A changed binary or unit needs a restart; a first install only a start.
	local restart=0
	panel_bin_current || {
		panel_bin_install || return 1
		restart=1
	}
	# PANEL_RUNTIME=docker: the panel is a compose service. The native unit
	# goes first (it would hold the port), the image is built from the binary
	# that was just installed, and compose recreates the container when the
	# image or the flags changed.
	if docker_wanted panel; then
		runtime_release_native "$PANEL_SERVICE" || return 1
		run rm -f "$(path_panel_service_unit)" || return 1
		run systemctl daemon-reload || return 1
		docker_service_apply panel || return 1
		return 0
	fi
	runtime_release_docker panel || return 1
	panel_unit_matches || restart=1
	local unit
	unit=$(panel_render_service) || return 1
	write_rendered_file "$(path_panel_service_unit)" "$unit"
	panel_warn_unit_overrides
	run systemctl daemon-reload || return 1
	run systemctl enable --now "$PANEL_SERVICE" || return 1
	if [[ "$restart" == "1" ]]; then
		run systemctl restart "$PANEL_SERVICE" || return 1
	fi
	return 0
}

step_panel_plan() {
	if docker_wanted panel; then
		echo "panel: user $PANEL_USER, sudoers $(path_sudoers) (dpistack only), binary $(path_panel_bin) (PANEL_SOURCE=$(panel_source_mode)), $(docker_service_plan panel)"
		return 0
	fi
	echo "panel: user $PANEL_USER, sudoers $(path_sudoers) (dpistack only), binary $(path_panel_bin) (PANEL_SOURCE=$(panel_source_mode)), unit $PANEL_SERVICE"
	panel_tls_wanted && echo "panel: HTTPS by the panel itself (PANEL_TLS=${CONF[PANEL_TLS]}), certificate $(panel_tls_cert)"
	return 0
}

# panel_report_metrics - the token of /metrics and a scrape_config entry
# ready to paste, printed once when the token has just been made. Never in a
# dry run: the token does not exist then.
panel_report_metrics() {
	[[ "${METRICS_TOKEN_JUST_GENERATED:-0}" == "1" && "${DRY_RUN:-0}" != "1" ]] || return 0
	panel_token_wanted || return 0
	local mode="${CONF[ACCESS_MODE]:-localhost}" port="${CONF[PANEL_PORT]:-9800}" scheme="http" host
	host=$(access_effective_bind_host)
	if [[ "$mode" == "lan" && "$host" == "0.0.0.0" ]] || [[ "$mode" =~ ^(nginx|caddy)$ ]]; then
		host="<server-address>"
	fi
	scheme="https"
	echo "METRICS_TOKEN created for GET /metrics (save it: it is shown nowhere else): ${SECRETS[METRICS_TOKEN]}"
	echo "Line for scrape_configs (Prometheus and VictoriaMetrics):"
	cat <<EOF
  - job_name: dpistack
    metrics_path: /metrics
    scheme: ${scheme}
    authorization:
      type: Bearer
      credentials: ${SECRETS[METRICS_TOKEN]}
    static_configs:
      - targets: ['${host}:${port}']
EOF
}
