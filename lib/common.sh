#!/usr/bin/env bash
# Shared primitives every step and lib file uses instead of calling
# system commands or writing files directly (section 3, 5.6).

# Single source of the program version; the menu header, usage and
# dpistack version all print it.
# shellcheck disable=SC2034 # read by menu.sh, install.sh and dpistack
DPISTACK_VERSION="0.115.1"

: "${DRY_RUN:=0}"

log() {
	# log <level> <message>
	local level="$1"
	shift
	local msg="$*"
	local ts
	ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
	local line="${ts} [${level}] ${msg}"
	echo "$line" >&2
	local log_dir
	log_dir=$(path_log_dir)
	mkdir -p "$log_dir" 2>/dev/null || true
	echo "$line" >>"$(path_install_log)" 2>/dev/null || true
}

die() {
	# die <exit-code> <message>
	local code="$1"
	shift
	log "ERROR" "$*"
	exit "$code"
}

run() {
	# run <command...>
	# Dry-run prints "+ command" and does not execute (5.6). Real mode
	# executes and logs both the command and whether it failed.
	if [[ "$DRY_RUN" == "1" ]]; then
		printf '+ %s\n' "$*"
		return 0
	fi
	log "RUN" "$*"
	# The status is read straight after the command: inside `if ! cmd`
	# $? is the negated result, so a failing command used to look like 0.
	"$@"
	local rc=$?
	if ((rc != 0)); then
		log "ERROR" "command failed (rc=$rc): $*"
		return "$rc"
	fi
}

# heartbeat_start <label> / heartbeat_stop - one line about every minute
# (DPISTACK_HEARTBEAT_SEC) while a long step runs, a source build of Suricata
# or nDPI that is silent for a quarter of an hour, so that an update that is
# waited for at a terminal or read in the panel does not look hung. The ticker
# ends with the script that started it. Dry runs start none.
HEARTBEAT_PID=""
heartbeat_start() {
	[[ "$DRY_RUN" == "1" ]] && return 0
	local label="$1" every="${DPISTACK_HEARTBEAT_SEC:-60}" parent=$$ began=$SECONDS
	(
		local e nap=""
		# Killing this subshell alone would leave its sleep running with
		# stdout still open, and whatever reads the installer's output
		# (a pipe, $(...), the panel's update job) would wait for it.
		trap '[[ -z "$nap" ]] || kill "$nap" 2>/dev/null; exit 0' TERM
		while kill -0 "$parent" 2>/dev/null; do
			sleep "$every" &
			nap=$!
			wait "$nap" 2>/dev/null || break
			nap=""
			kill -0 "$parent" 2>/dev/null || break
			e=$((SECONDS - began))
			if ((e >= 120)); then
				echo "$label: still running ($((e / 60)) min)"
			else
				echo "$label: still running (${e} s)"
			fi
		done
	) &
	HEARTBEAT_PID=$!
}

heartbeat_stop() {
	if [[ -n "$HEARTBEAT_PID" ]]; then
		kill "$HEARTBEAT_PID" 2>/dev/null || true
		wait "$HEARTBEAT_PID" 2>/dev/null || true
	fi
	HEARTBEAT_PID=""
	return 0
}

# git_clone_retry <url> <dir> - git clone that survives a dropped connection.
# A clone of nDPI died on a real Debian 13 install (v0.29.1) with "HTTP/2
# stream was not closed cleanly" and stopped the whole install. HTTP/1.1 is
# used for the clone and a failed attempt is repeated (3 tries, growing pause;
# DPISTACK_RETRY_DELAY seconds per try, default 5) after the half-made
# directory is removed.
git_clone_retry() {
	local url=$1 dir=$2 try rc=0 tries=3
	for ((try = 1; try <= tries; try++)); do
		run git -c http.version=HTTP/1.1 clone "$url" "$dir" && return 0
		rc=$?
		((try < tries)) || break
		log "WARN" "git clone of $url failed (try $try of $tries), repeating"
		[[ -n "$dir" ]] && rm -rf -- "$dir"
		sleep $((try * ${DPISTACK_RETRY_DELAY:-5}))
	done
	return "$rc"
}

lock_acquire() {
	# Takes an flock on the dpistack lock file. A second concurrent
	# instance must exit 1 immediately (5.1, tested by tests/lock.bats).
	# The OS releases the flock on process exit, so there is no
	# matching lock_release: nothing else would ever call it.
	#
	# DPISTACK_LOCK_HELD is a plain (not exported) variable: a subshell of
	# the process that holds the lock inherits it, another process never
	# does. The control menu runs `cmd_reconfigure` in a subshell of the
	# install process; without this the second flock (a new open file
	# description) refused the process that already owned the lock.
	[[ "${DPISTACK_LOCK_HELD:-0}" == "1" ]] && return 0
	local lock_file
	lock_file=$(path_lock_file)
	# {fd} picks a free descriptor; no eval, so odd characters in the
	# path cannot become code.
	mkdir -p "$(dirname "$lock_file")" 2>/dev/null || true
	local fd
	exec {fd}>>"$lock_file"
	if ! flock -n "$fd"; then
		local holder
		holder=$(head -n1 "$lock_file" 2>/dev/null)
		if [[ "$holder" =~ ^[0-9]+$ ]] && kill -0 "$holder" 2>/dev/null; then
			# State T is a process stopped with Ctrl+Z: it holds the lock and
			# does nothing, "wait for it to finish" would never end (seen in a
			# real install log, a build stopped at 242 of 243).
			local pstate
			pstate=$(awk '{print $3}' "/proc/$holder/stat" 2>/dev/null || true)
			if [[ "$pstate" == T ]]; then
				die 1 "another dpistack instance (pid $holder) is suspended, probably with Ctrl+Z; type fg in its terminal to continue it, or stop it with: kill $holder"
			fi
			die 1 "another dpistack instance is running (pid $holder, lock: $lock_file); close it or wait for it to finish"
		fi
		die 1 "another dpistack instance is running (lock: $lock_file); close it or wait for it to finish"
	fi
	DPISTACK_LOCK_HELD=1
	# The pid is only a hint for the message above; the flock decides.
	echo "$$" >"$lock_file" 2>/dev/null || true
}

# SELinux (the RHEL family and SELinux). "Active" means Enforcing or Permissive: labels are
# worth setting in Permissive too, otherwise switching to Enforcing later
# starts denying what worked. Disabled or no getenforce: nothing to do.
selinux_active() {
	local mode
	command -v getenforce >/dev/null 2>&1 || return 1
	mode=$(getenforce 2>/dev/null) || return 1
	[[ "$mode" == "Enforcing" || "$mode" == "Permissive" ]]
}

# selinux_restore <path...> - give existing paths the label the policy
# says they should have (a file moved in from another directory keeps
# the source's label, and the confined daemon that must read it is then
# denied). Missing paths are skipped; a failure is only a warning, the
# install itself does not depend on it.
selinux_restore() {
	selinux_active || return 0
	command -v restorecon >/dev/null 2>&1 || return 0
	local p
	local -a existing=()
	for p in "$@"; do
		[[ -e "$p" ]] && existing+=("$p")
	done
	((${#existing[@]} > 0)) || return 0
	run restorecon -RF "${existing[@]}" ||
		echo "selinux: restorecon failed for: ${existing[*]}" >&2
	return 0
}

atomic_write() {
	# atomic_write <target-path> [mode] < content-on-stdin
	# mktemp makes the temp file 0600, and the rename would hand that mode
	# to the target: a rendered evebox.yaml became unreadable for the
	# evebox user. An explicit mode wins (secrets pass it so they are
	# never wider than intended, even for a moment); otherwise an existing
	# target keeps its mode and owner and a new file gets 0644.
	local target="$1" mode="${2:-}"
	local dir
	dir=$(dirname "$target")
	mkdir -p "$dir"
	local tmp
	tmp=$(mktemp "${dir}/.tmp.XXXXXX")
	local ok=0
	if [[ -n "$mode" ]]; then
		chmod "$mode" "$tmp" || ok=1
	elif [[ -e "$target" ]]; then
		chmod --reference="$target" "$tmp" || ok=1
		chown --reference="$target" "$tmp" 2>/dev/null || true
	else
		chmod 0644 "$tmp" || ok=1
	fi
	# A failed write (disk full) must not replace the target with a
	# truncated file.
	if ((ok != 0)) || ! cat >"$tmp" || ! mv -f "$tmp" "$target"; then
		rm -f "$tmp"
		return 1
	fi
	if selinux_active && command -v restorecon >/dev/null 2>&1; then
		restorecon -F "$target" 2>/dev/null || true
	fi
}

# dry_run_write <path> [mode] - atomic_write that also honours --dry-run,
# printing "+ render <path>" instead of writing (5.6).
dry_run_write() {
	local path="$1" mode="${2:-}"
	if [[ "${DRY_RUN:-0}" == "1" ]]; then
		printf '+ render %s\n' "$path"
		cat >/dev/null
		return 0
	fi
	atomic_write "$path" "$mode"
}

# write_rendered_file <path> <content> [mode]
# Any step that renders a config file uses this, not atomic_write
# directly, so the 5.4 manual-edit guard is applied uniformly: a file
# that was hand-edited since our last render is left alone with a
# notice unless --force is given (which backs it up first).
write_rendered_file() {
	local path="$1" content="$2" mode="${3:-}"
	local new_hash
	new_hash=$(printf '%s\n' "$content" | state_hash_content)

	if [[ -f "$path" ]]; then
		local on_disk_hash last_hash
		on_disk_hash=$(state_hash_content <"$path")
		last_hash=$(state_file_hash "$path")
		if [[ -n "$last_hash" && "$on_disk_hash" != "$last_hash" && "${FORCE:-0}" != "1" ]]; then
			echo "  $path was changed by hand, leaving it as it is (--force is needed)" >&2
			return 0
		fi
		if [[ "$on_disk_hash" == "$new_hash" ]]; then
			return 0
		fi
		[[ "${FORCE:-0}" == "1" ]] && backup "$path"
	fi

	printf '%s\n' "$content" | dry_run_write "$path" "$mode"
	# A dry run wrote nothing: recording the hash would make the next real
	# run take the old file for a hand-edited one and leave it alone.
	[[ "${DRY_RUN:-0}" == "1" ]] || state_set_file_hash "$path" "$new_hash"
}

backup() {
	# backup <path-to-existing-file>
	# Copies the file into backups/<basename>.<timestamp> before it gets
	# overwritten. No-op if the file does not exist yet.
	local src="$1"
	[[ -f "$src" ]] || return 0
	local backups_dir
	backups_dir=$(path_backups_dir)
	mkdir -p "$backups_dir"
	local ts
	ts=$(date -u +"%Y%m%dT%H%M%SZ")
	local dest n=1
	dest="${backups_dir}/$(basename "$src").${ts}"
	# Two backups in one second must not collide: config-revert takes
	# the newest by `sort -V`, so a counter suffix keeps the order.
	while [[ -e "$dest" ]]; do
		dest="${backups_dir}/$(basename "$src").${ts}.${n}"
		n=$((n + 1))
	done
	cp -p "$src" "$dest"
}

# panel_hash <plaintext> - prints an argon2id hash (PHC string, the format
# golang.org/x/crypto/argon2 users parse); the password comes from the
# argument of a function, never from a command line of a program.
panel_hash() {
	local plaintext="$1"
	command -v argon2 >/dev/null 2>&1 || return 2
	local salt hash
	salt=$(head -c 16 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')
	hash=$(printf '%s' "$plaintext" | argon2 "$salt" -id -t 3 -m 14 -p 4 -l 32 -e) || return 1
	# shellcheck disable=SC2016 # literal PHC prefix, not an expansion
	[[ "$hash" == '$argon2id$'* ]] || return 1
	printf '%s\n' "$hash"
}

# panel_auth_write <plaintext> - writes the hash into panel.auth and into the
# user admin of users.json (4.5), so both stay the same.
panel_auth_write() {
	local plaintext="$1" hash
	hash=$(panel_hash "$plaintext") || return $?
	printf '%s\n' "$hash" | atomic_write "$(path_panel_auth)" 0640 || return 1
	if getent group dpistack >/dev/null 2>&1; then
		chown root:dpistack "$(path_panel_auth)" || return 1
	fi
	if declare -F users_set_admin_hash >/dev/null; then
		users_set_admin_hash "$hash" || return 1
	fi
	return 0
}

# conf_get <KEY> <default> - reads one key straight from dpistack.conf.
# The helper stays independent of the installer's schema loader.
conf_get() {
	local key="$1" default="$2" value=""
	local file
	file=$(path_conf)
	[[ -r "$file" ]] && value=$(grep -m1 "^${key}=" "$file" | cut -d= -f2-)
	value="${value%\"}"
	value="${value#\"}"
	echo "${value:-$default}"
}

# git_ref_commit <repo-dir> <ref> - the commit a tag, branch or sha names
# in that checkout; empty when the ref is unknown there.
git_ref_commit() {
	git -C "$1" rev-parse --verify -q "${2}^{commit}" 2>/dev/null
}

# Components that can be left out (v0.25.0). A step of a component that is
# switched off reports "no changes" and does nothing; what is already
# installed stays (removing is `uninstall`). The *_ENABLE keys are in
# lib/schema.sh, the cross rules in lib/config.sh.
step_component_enabled() {
	local yes=yes
	case "$1" in
	ndpi | suricata | verify) [[ "${CONF[SURICATA_ENABLE]:-$yes}" == "$yes" ]] ;;
	rules) [[ "${CONF[SURICATA_ENABLE]:-$yes}" == "$yes" && "${CONF[RULES_ENABLE]:-$yes}" == "$yes" ]] ;;
	redis | ntopng) [[ "${CONF[NTOPNG_ENABLE]:-$yes}" == "$yes" ]] ;;
	evebox) [[ "${CONF[EVEBOX_ENABLE]:-$yes}" == "$yes" ]] ;;
	panel) [[ "${CONF[PANEL_ENABLE]:-$yes}" == "$yes" ]] ;;
	*) return 0 ;;
	esac
}

# ---- self-signed certificates (task 64) ----------------------------------
# One way of making them for the panel and for nginx: an EC P-256 key, 825
# days, the names the host answers to in subjectAltName (a browser ignores a
# certificate that has only a CN). The files are replaced key first, then
# the certificate; a reader that loads them in between sees a mismatch and
# keeps the old pair (the panel does, see panel/internal/tlsutil).
TLS_DAYS=825
TLS_RENEW_BEFORE_DAYS=30

tls_san() {
	local san="DNS:localhost,IP:127.0.0.1,IP:::1" h ip
	h=$(hostname 2>/dev/null) || h=""
	[[ "$h" =~ ^[A-Za-z0-9.-]+$ ]] && san+=",DNS:$h"
	for ip in $(hostname -I 2>/dev/null); do
		[[ "$ip" =~ ^[0-9a-fA-F.:]+$ ]] && san+=",IP:$ip"
	done
	echo "$san"
}

# tls_make_selfsigned <cert> <key> <cn> [group] - the key is 0640 for the
# group (the panel user) or 0600 for root alone.
tls_make_selfsigned() {
	local cert="$1" key="$2" cn="$3" group="${4:-}" dir
	dir=$(dirname "$cert")
	run mkdir -p "$dir" || return 1
	run openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
		-days "$TLS_DAYS" -keyout "$key.new" -out "$cert.new" -subj "/CN=${cn}" \
		-addext "subjectAltName=$(tls_san)" || return 1
	if [[ -n "$group" ]]; then
		run chgrp "$group" "$key.new" || return 1
		run chmod 0640 "$key.new" || return 1
	else
		run chmod 0600 "$key.new" || return 1
	fi
	run chmod 0644 "$cert.new" || return 1
	run mv "$key.new" "$key" || return 1
	run mv "$cert.new" "$cert" || return 1
}

# tls_days_left <cert> - whole days until the certificate expires (negative
# when it already has); empty when the file cannot be read.
tls_days_left() {
	local end now
	end=$(openssl x509 -in "$1" -noout -enddate 2>/dev/null) || return 1
	end=$(date -u -d "${end#notAfter=}" +%s 2>/dev/null) || return 1
	now=$(date -u +%s)
	echo $(((end - now) / 86400))
}

# tls_fingerprint <cert> - SHA-256 as AA:BB:..., as browsers show it.
tls_fingerprint() {
	local out
	out=$(openssl x509 -in "$1" -noout -fingerprint -sha256 2>/dev/null) || return 1
	echo "${out#*=}"
}

# tls_due <cert> - 0 when the certificate is missing, unreadable or has
# fewer than TLS_RENEW_BEFORE_DAYS days left.
tls_due() {
	local days
	[[ -f "$1" ]] || return 0
	days=$(tls_days_left "$1") || return 0
	((days < TLS_RENEW_BEFORE_DAYS))
}

# access_proxied - 0 when a reverse proxy (nginx or Caddy) stands in front of
# the web interfaces: they listen on 127.0.0.1 at the public port plus 10000
# and the proxy takes the public port.
access_proxied() {
	[[ "${CONF[ACCESS_MODE]:-localhost}" =~ ^(nginx|caddy)$ ]]
}
