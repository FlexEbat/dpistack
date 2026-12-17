#!/usr/bin/env bats
# IPS mode, criteria 1-5 and 7 against stateful iptables mocks.
# Criterion 6 (the panel) is in panel/internal/api/mode_test.go. Not covered:
# a real NFQUEUE, a real reboot and a real rollback timer.

setup() {
	REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
	CTL="$REPO_DIR/tests/helpers/verbs"
	DPISTACK_ROOT="$(mktemp -d)"
	export DPISTACK_ROOT
	mkdir -p "$DPISTACK_ROOT/etc"
	printf 'ID=ubuntu\nID_LIKE=debian\nVERSION_ID="24.04"\n' >"$DPISTACK_ROOT/etc/os-release"
	PATH="$REPO_DIR/tests/mocks:$PATH"
	export PATH
	MOCK_IP_EXISTING_IFACES="enp2s0,eth1"
	MOCK_IP_DEFAULT_IFACE="enp2s0"
	export MOCK_IP_EXISTING_IFACES MOCK_IP_DEFAULT_IFACE
	MOCK_CALLS_LOG="$(mktemp)"
	MOCK_IPT_STATE="$(mktemp -u)"
	export MOCK_CALLS_LOG MOCK_IPT_STATE

	# a clock the tests move by hand: the rollback deadline is epoch seconds
	CLOCK_FILE="$(mktemp)"
	echo 1000000 >"$CLOCK_FILE"
	CLOCK_BIN="$(mktemp -d)"
	printf '#!/bin/sh\ncat %s\n' "$CLOCK_FILE" >"$CLOCK_BIN/clock"
	chmod +x "$CLOCK_BIN/clock"
	DPISTACK_NOW_CMD="$CLOCK_BIN/clock"
	export DPISTACK_NOW_CMD

	CONF_FILE="$DPISTACK_ROOT/etc/dpistack/dpistack.conf"
	YAML="$DPISTACK_ROOT/etc/suricata/suricata.yaml"
	DROPIN="$DPISTACK_ROOT/etc/systemd/system/suricata.service.d/dpistack-mode.conf"
	FWUNIT="$DPISTACK_ROOT/etc/systemd/system/dpistack-fw.service"
	PENDING="$DPISTACK_ROOT/var/lib/dpistack/mode.pending"
	STATE4="$MOCK_IPT_STATE.iptables"
	STATE6="$MOCK_IPT_STATE.ip6tables"
}

teardown() {
	rm -rf "$DPISTACK_ROOT" "$CLOCK_BIN"
	rm -f "$MOCK_CALLS_LOG" "$CLOCK_FILE" "$STATE4" "$STATE6" "$STATE4.new"
}

install_base() {
	bash "$REPO_DIR/install.sh" install -y --set SURICATA_SOURCE=oisf --set NDPI_ENABLE=no "$@"
}

# A host that is already installed, in ids mode, with someone else's rules.
installed() {
	install_base "$@" >/dev/null 2>&1
	iptables -A INPUT -p tcp --dport 22 -j ACCEPT
	iptables -N MYCHAIN
	iptables -A MYCHAIN -s 10.0.0.0/8 -j DROP
	iptables -A FORWARD -j MYCHAIN
	ip6tables -A INPUT -p tcp --dport 22 -j ACCEPT
	: >"$MOCK_CALLS_LOG"
}

advance() { echo $(($(cat "$CLOCK_FILE") + $1)) >"$CLOCK_FILE"; }

@test "criterion 7: SURICATA_MODE=ips is accepted, and its preconditions are checked" {
	run install_base --dry-run --set SURICATA_MODE=ips
	[ "$status" -eq 0 ]
	[[ "$output" != *"not supported yet"* ]]
	run install_base --dry-run --set SURICATA_MODE=ips --set SURICATA_RUNTIME=docker --set NDPI_ENABLE=no
	[ "$status" -eq 2 ]
	[[ "$output" == *"only with SURICATA_RUNTIME=native"* ]]
	run install_base --dry-run --set SURICATA_MODE=ips --set IPS_METHOD=afpacket
	[ "$status" -eq 2 ]
	[[ "$output" == *"even number of interfaces"* ]]
	run install_base --dry-run --set IPS_NFQ_CHAINS=INPUT,FOO
	[ "$status" -eq 2 ]
	[[ "$output" == *"IPS_NFQ_CHAINS"* ]]
}

@test "criteria 1 and 3: mode ips switches Suricata to NFQUEUE and sends traffic to it with --queue-bypass" {
	installed
	run "$CTL" mode ips
	[ "$status" -eq 0 ]
	grep -q '^SURICATA_MODE=ips$' "$CONF_FILE"
	# Suricata is started with -q instead of --af-packet, through a drop-in
	grep -q '^ExecStart=.*suricata -c .*suricata.yaml .* -q 0$' "$DROPIN"
	grep -q '^systemctl restart suricata.service' "$MOCK_CALLS_LOG"
	# the DPISTACK chain and one jump per chain of IPS_NFQ_CHAINS, v4 and v6
	for state in "$STATE4" "$STATE6"; do
		grep -qx -- '-N DPISTACK' "$state"
		grep -qx -- '-A DPISTACK -j NFQUEUE --queue-num 0 --queue-bypass' "$state"
		for chain in INPUT OUTPUT FORWARD; do
			grep -qx -- "-A $chain -j DPISTACK" "$state"
		done
		# every NFQUEUE rule has the bypass flag
		[ "$(grep -c -- 'NFQUEUE' "$state")" -eq "$(grep -c -- 'NFQUEUE.*--queue-bypass' "$state")" ]
	done
	# the rollback timer runs
	grep -q -- '^systemd-run --unit=dpistack-mode-rollback --on-active=120s .* mode-rollback$' "$MOCK_CALLS_LOG"
	[ -f "$PENDING" ]
	run "$CTL" mode status --json
	[[ "$output" == '{"mode":"ips","method":"nfq","pending":true,"remaining_sec":120}' ]]
}

@test "criterion 1: IPS_NFQ_CHAINS limits the chains that jump to DPISTACK" {
	installed --set IPS_NFQ_CHAINS=FORWARD
	run "$CTL" mode ips
	[ "$status" -eq 0 ]
	grep -qx -- '-A FORWARD -j DPISTACK' "$STATE4"
	if grep -qx -- '-A INPUT -j DPISTACK' "$STATE4"; then false; fi
	! grep -qx -- '-A OUTPUT -j DPISTACK' "$STATE4"
}

@test "criterion 1: a custom --confirm-timeout reaches the timer, out-of-range values are refused" {
	installed
	run "$CTL" mode ips --confirm-timeout 300
	[ "$status" -eq 0 ]
	grep -q -- '--on-active=300s' "$MOCK_CALLS_LOG"
	for bad in 5 99999 abc; do
		run "$CTL" mode ips --confirm-timeout "$bad"
		[ "$status" -eq 2 ]
	done
}

@test "criterion 2: without mode-confirm the rollback returns ids and removes the DPISTACK rules" {
	installed
	"$CTL" mode ips >/dev/null
	: >"$MOCK_CALLS_LOG"
	advance 121
	run "$CTL" mode-rollback
	[ "$status" -eq 0 ]
	grep -q '^SURICATA_MODE=ids$' "$CONF_FILE"
	[ ! -e "$DROPIN" ]
	[ ! -e "$PENDING" ]
	if grep -q 'DPISTACK' "$STATE4" "$STATE6"; then false; fi
	grep -q '^systemctl restart suricata.service' "$MOCK_CALLS_LOG"
	# nothing left to confirm
	run "$CTL" mode-confirm
	[ "$status" -eq 3 ]
}

@test "criterion 2: mode-confirm in time keeps ips, stops the timer and the later rollback does nothing" {
	installed
	"$CTL" mode ips >/dev/null
	advance 60
	run "$CTL" mode-confirm
	[ "$status" -eq 0 ]
	grep -q '^systemctl stop dpistack-mode-rollback.timer' "$MOCK_CALLS_LOG"
	[ ! -e "$PENDING" ]
	advance 600
	run "$CTL" mode-rollback
	[ "$status" -eq 0 ]
	grep -q '^SURICATA_MODE=ips$' "$CONF_FILE"
	grep -qx -- '-A INPUT -j DPISTACK' "$STATE4"
	run "$CTL" mode status --json
	[[ "$output" == '{"mode":"ips","method":"nfq","pending":false,"remaining_sec":0}' ]]
}

@test "criterion 2: a confirmation after the deadline is refused" {
	installed
	"$CTL" mode ips >/dev/null
	advance 121
	run "$CTL" mode-confirm
	[ "$status" -eq 3 ]
	[[ "$output" == *"confirmation time is over"* ]]
}

@test "criterion 2: when the rollback timer cannot be started the switch is undone at once" {
	installed
	MOCK_SYSTEMD_RUN_EXIT=1 run "$CTL" mode ips
	[ "$status" -eq 1 ]
	[[ "$output" == *"rollback timer"* ]]
	grep -q '^SURICATA_MODE=ids$' "$CONF_FILE"
	if grep -q 'DPISTACK' "$STATE4"; then false; fi
	[ ! -e "$PENDING" ]
}

@test "criterion 5: foreign chains and rules are not changed, in ips and after the way back" {
	installed
	before=$(iptables-save)
	before6=$(ip6tables-save)
	"$CTL" mode ips >/dev/null
	# while IPS is on, the only difference is DPISTACK and the jumps to it
	[ "$(iptables-save | grep -v DPISTACK)" = "$before" ]
	[ "$(ip6tables-save | grep -v DPISTACK)" = "$before6" ]
	"$CTL" mode-confirm >/dev/null
	"$CTL" mode ids >/dev/null
	[ "$(iptables-save)" = "$before" ]
	[ "$(ip6tables-save)" = "$before6" ]
	# nothing of the other tools' chains was flushed or deleted on the way
	if grep -E '^iptables (-w )?-[FXD] (INPUT|OUTPUT|FORWARD|MYCHAIN)( |$)' "$MOCK_CALLS_LOG" | grep -v 'DPISTACK'; then false; fi
	! grep -qE '^(iptables|ip6tables) (-w )?-F (INPUT|OUTPUT|FORWARD|MYCHAIN)$' "$MOCK_CALLS_LOG"
}

@test "criterion 4: dpistack-fw.service is installed and enabled, and restore puts the rules back" {
	install_base >/dev/null 2>&1
	# enabled, not started: the mode command owns the rules until the next boot
	grep -q '^systemctl enable dpistack-fw.service' "$MOCK_CALLS_LOG"
	if grep -q '^systemctl enable --now dpistack-fw.service' "$MOCK_CALLS_LOG"; then false; fi
	installed
	[ -f "$FWUNIT" ]
	grep -q 'ExecStart=.*dpistack fw restore' "$FWUNIT"
	"$CTL" mode ips >/dev/null
	"$CTL" mode-confirm >/dev/null
	# a reboot empties iptables
	: >"$STATE4"
	: >"$STATE6"
	run "$CTL" fw restore
	[ "$status" -eq 0 ]
	grep -qx -- '-A DPISTACK -j NFQUEUE --queue-num 0 --queue-bypass' "$STATE4"
	grep -qx -- '-A INPUT -j DPISTACK' "$STATE4"
	# the current mode is what comes back: ids leaves nothing
	"$CTL" mode ids >/dev/null
	iptables -N DPISTACK
	iptables -A INPUT -j DPISTACK
	run "$CTL" fw restore
	! grep -q 'DPISTACK' "$STATE4"
}

@test "criterion 4: a reboot before the confirmation is a rollback" {
	installed
	"$CTL" mode ips >/dev/null
	: >"$STATE4"
	run "$CTL" fw restore
	[ "$status" -eq 0 ]
	grep -q '^SURICATA_MODE=ids$' "$CONF_FILE"
	[ ! -e "$PENDING" ]
	! grep -q 'DPISTACK' "$STATE4"
}

@test "IPS over af-packet: interfaces are paired in copy-mode, no iptables and no drop-in" {
	installed --set IFACES=enp2s0,eth1 --set IPS_METHOD=afpacket
	run "$CTL" mode ips
	[ "$status" -eq 0 ]
	grep -q '^    copy-mode: ips$' "$YAML"
	grep -A5 '^  - interface: enp2s0' "$YAML" | grep -q '^    copy-iface: eth1$'
	grep -A5 '^  - interface: eth1' "$YAML" | grep -q '^    copy-iface: enp2s0$'
	[ ! -e "$DROPIN" ]
	if grep -q '^iptables ' "$MOCK_CALLS_LOG"; then false; fi
	"$CTL" mode ids >/dev/null
	! grep -q '^    copy-mode: ips$' "$YAML"
}

@test "mode ips is refused without what it needs, and nothing is changed" {
	installed
	PATH="$(echo "$PATH" | tr ':' '\n' | grep -v 'tests/mocks' | paste -sd:)" run "$CTL" mode ips
	[ "$status" -ne 0 ]
	grep -q '^SURICATA_MODE=ids$' "$CONF_FILE"
	run "$CTL" mode bogus
	[ "$status" -eq 2 ]
}

@test "a repeat install in ips mode changes nothing, uninstall removes the chain, the unit and the drop-in" {
	installed --set SURICATA_MODE=ips
	: >"$MOCK_CALLS_LOG"
	run install_base --set SURICATA_MODE=ips
	[ "$status" -eq 0 ]
	if grep -q '^systemctl restart suricata.service' "$MOCK_CALLS_LOG"; then false; fi
	before=$(iptables-save | grep -v DPISTACK)
	"$CTL" fw apply
	grep -qx -- '-N DPISTACK' "$STATE4"
	run bash "$REPO_DIR/install.sh" uninstall
	[ "$status" -eq 0 ]
	if grep -q 'DPISTACK' "$STATE4" "$STATE6"; then false; fi
	[ ! -e "$FWUNIT" ]
	[ ! -e "$DROPIN" ]
	[ "$(iptables-save)" = "$before" ]
}

@test "NFQ drop-in: no --user when the log directory is not owned by suricata, --user when it is" {
	installed
	run "$CTL" mode ips
	[ "$status" -eq 0 ]
	[ "$(grep -c -- '--user' "$DROPIN")" -eq 0 ]
	DPISTACK_TEST_LOG_OWNER=suricata run "$CTL" reconfigure
	run "$CTL" mode ids
	DPISTACK_TEST_LOG_OWNER=suricata run "$CTL" mode ips
	[ "$status" -eq 0 ]
	grep -q -- ' -q 0 --user suricata --group suricata$' "$DROPIN"
}

@test "mode ips warns when nothing can drop, and stays quiet when a drop rule or drop.conf line exists" {
	installed
	run "$CTL" mode ips
	[ "$status" -eq 0 ]
	[[ "$output" == *"no drop rules"* ]]
	run "$CTL" mode ids
	mkdir -p "$DPISTACK_ROOT/etc/suricata/rules"
	echo 'drop tcp any any -> any 8080 (msg:"x"; sid:1000001; rev:1;)' >"$DPISTACK_ROOT/etc/suricata/rules/local.rules"
	run "$CTL" mode ips
	[ "$status" -eq 0 ]
	[[ "$output" != *"no drop rules"* ]]
	run "$CTL" mode ids
	: >"$DPISTACK_ROOT/etc/suricata/rules/local.rules"
	echo 'group:emerging-p2p.rules' >"$DPISTACK_ROOT/etc/suricata/drop.conf"
	run "$CTL" mode ips
	[[ "$output" != *"no drop rules"* ]]
}

@test "a failed rollback service is reset before the next timer is started, so the unit name is free" {
	installed
	run "$CTL" mode ips
	[ "$status" -eq 0 ]
	grep -q '^systemctl reset-failed dpistack-mode-rollback.timer dpistack-mode-rollback.service' "$MOCK_CALLS_LOG"
	reset=$(grep -n 'systemctl reset-failed dpistack-mode-rollback' "$MOCK_CALLS_LOG" | head -1 | cut -d: -f1)
	run_line=$(grep -n '^systemd-run --unit=dpistack-mode-rollback' "$MOCK_CALLS_LOG" | head -1 | cut -d: -f1)
	[ "$reset" -lt "$run_line" ]
}

# A host with nft and no iptables (a minimal Rocky or Alma): the mocks
# without iptables and ip6tables, and no real one in the path either.
nft_only_path() {
	NFT_ONLY_BIN="$(mktemp -d)"
	local m
	for m in "$REPO_DIR"/tests/mocks/*; do
		case "$(basename "$m")" in iptables | ip6tables | iptables-save | ip6tables-save) ;; *) ln -s "$m" "$NFT_ONLY_BIN/" ;; esac
	done
	echo "$NFT_ONLY_BIN:/usr/bin:/bin"
}

@test "IPS without iptables: mode ips puts the queue into its own nft table, mode ids takes it out" {
	installed
	NFTPATH="$(nft_only_path)"
	NFTSTATE="$MOCK_IPT_STATE.nft"
	PATH="$NFTPATH" run "$CTL" mode ips
	[ "$status" -eq 0 ]
	# one table of its own, one base chain per hook, each queueing with bypass
	grep -qx 'table inet dpistack {' "$NFTSTATE"
	for hook in input output forward; do
		grep -q "chain $hook {" "$NFTSTATE"
		grep -q "type filter hook $hook priority -10; policy accept;" "$NFTSTATE"
	done
	[ "$(grep -c 'queue num 0 bypass' "$NFTSTATE")" -eq 3 ]
	# nothing went to iptables and the host's own rules are as they were
	if grep -q '^iptables' "$MOCK_CALLS_LOG"; then false; fi
	grep -qx -- '-A INPUT -p tcp --dport 22 -j ACCEPT' "$STATE4"
	PATH="$NFTPATH" run "$CTL" mode ids
	[ "$status" -eq 0 ]
	[ ! -e "$NFTSTATE" ]
	rm -rf "$NFT_ONLY_BIN" "$NFTSTATE"
}

@test "IPS without iptables: IPS_NFQ_CHAINS limits the hooks, fw remove and uninstall delete the table" {
	installed --set IPS_NFQ_CHAINS=FORWARD
	NFTPATH="$(nft_only_path)"
	NFTSTATE="$MOCK_IPT_STATE.nft"
	PATH="$NFTPATH" run "$CTL" mode ips
	[ "$status" -eq 0 ]
	grep -q 'chain forward {' "$NFTSTATE"
	if grep -q 'chain input {' "$NFTSTATE"; then false; fi
	PATH="$NFTPATH" "$CTL" fw remove
	[ ! -e "$NFTSTATE" ]
	PATH="$NFTPATH" "$CTL" fw apply
	[ -s "$NFTSTATE" ]
	PATH="$NFTPATH" run bash "$REPO_DIR/install.sh" uninstall
	[ "$status" -eq 0 ]
	[ ! -e "$NFTSTATE" ]
	rm -rf "$NFT_ONLY_BIN" "$NFTSTATE"
}

@test "IPS: when iptables is there a leftover nft table is removed, packets are never queued twice" {
	installed
	NFTSTATE="$MOCK_IPT_STATE.nft"
	printf 'table inet dpistack {\n}\n' >"$NFTSTATE"
	run "$CTL" mode ips
	[ "$status" -eq 0 ]
	[ ! -e "$NFTSTATE" ]
	grep -qx -- '-A INPUT -j DPISTACK' "$STATE4"
}

@test "IPS: the refusal names both tools, and without either nothing is changed" {
	installed
	EMPTY_BIN="$(mktemp -d)"
	for m in "$REPO_DIR"/tests/mocks/*; do
		case "$(basename "$m")" in iptables | ip6tables | iptables-save | ip6tables-save | nft) ;; *) ln -s "$m" "$EMPTY_BIN/" ;; esac
	done
	PATH="$EMPTY_BIN:/usr/bin:/bin" run "$CTL" mode ips
	[ "$status" -eq 3 ]
	[[ "$output" == *"neither iptables nor nft"* ]]
	grep -q '^SURICATA_MODE=ids$' "$CONF_FILE"
	rm -rf "$EMPTY_BIN"
}

gateway_fixture() {
	unset SSH_CONNECTION
	cat >"$CLOCK_BIN/sysctl" <<'STUB'
#!/usr/bin/env bash
echo "sysctl $*" >>"$MOCK_CALLS_LOG"
case "$*" in
"-n net.ipv4.ip_forward") echo 0 ;;
"-n net.ipv6.conf.all.forwarding") echo 1 ;;
"-q -w net.ipv6.conf.all.forwarding=1")
	if [[ -e "$DPISTACK_ROOT/fail-once" ]]; then
		rm "$DPISTACK_ROOT/fail-once"
		exit 1
	fi
	;;
esac
STUB
	chmod +x "$CLOCK_BIN/sysctl"
	export PATH="$CLOCK_BIN:$PATH"
	installed --set IFACES=eth1
}

@test "gateway: timer precedes dual-stack forwarding, rollback keeps unrelated rules and restores both values" {
	gateway_fixture
	"$CTL" settings set --apply CAPTURE_TOPOLOGY=gateway
	grep -q 'gateway=yes' "$PENDING"
	[ "$(grep -E 'systemd-run .*mode-rollback|sysctl -q -w|iptables -w -N DPISTACK_GW' "$MOCK_CALLS_LOG" | head -1 | cut -d' ' -f1)" = systemd-run ]
	for f in "$STATE4" "$STATE6"; do
		grep -q 'DPISTACK_GW -i eth1 -o enp2s0 -j ACCEPT' "$f"
		grep -q 'DPISTACK_GW -i enp2s0 -o eth1 .*ESTABLISHED,RELATED -j ACCEPT' "$f"
	done
	grep -q 'DPISTACK_GW -j DROP' "$STATE4"
	run "$CTL" mode ips
	[ "$status" -eq 3 ]
	"$CTL" mode-rollback
	grep -q '^CAPTURE_TOPOLOGY=local$' "$CONF_FILE"
	grep -q 'sysctl -q -w net.ipv4.ip_forward=0' "$MOCK_CALLS_LOG"
	grep -q 'sysctl -q -w net.ipv6.conf.all.forwarding=1' "$MOCK_CALLS_LOG"
	grep -q 'FORWARD -j MYCHAIN' "$STATE4"
	[ ! -e "$PENDING" ]
	! grep -q DPISTACK_GW "$STATE4" "$STATE6"
}

@test "gateway: confirmed mode survives boot and switching to local removes forwarding" {
	gateway_fixture
	"$CTL" settings set --apply CAPTURE_TOPOLOGY=gateway
	"$CTL" mode-confirm
	[ ! -e "$PENDING" ]
	: >"$STATE4"
	: >"$STATE6"
	"$CTL" fw restore
	"$CTL" fw restore
	[ "$(grep -c 'FORWARD -j DPISTACK_GW' "$STATE4")" -eq 1 ]
	"$CTL" settings set --apply CAPTURE_TOPOLOGY=local
	! grep -q DPISTACK_GW "$STATE4" "$STATE6"
}

@test "gateway: missing LAN, management interface and missing timer are refused" {
	gateway_fixture
	for lan in absent enp2s0 lo eth1,enp2s0; do
		run "$CTL" settings check CAPTURE_TOPOLOGY=gateway IFACES="$lan"
		[ "$status" -eq 3 ]
	done
	SSH_CONNECTION="192.0.2.1 22 192.0.2.2 22" MOCK_IP_MGMT_IFACE=eth1 run "$CTL" settings check CAPTURE_TOPOLOGY=gateway
	[ "$status" -eq 3 ]
	[[ "$output" == *"SSH management"* ]]
	MOCK_SYSTEMD_RUN_EXIT=1 run "$CTL" settings set --apply CAPTURE_TOPOLOGY=gateway
	[ "$status" -ne 0 ]
	[ ! -e "$PENDING" ]
	! grep -qE 'sysctl -q -w|iptables -w -N DPISTACK_GW' "$MOCK_CALLS_LOG"
}

@test "gateway: nft restricts return traffic and protects unrelated interfaces" {
	export MOCK_NFT_STATE="$DPISTACK_ROOT/gateway.nft"
	source "$REPO_DIR/lib/ips.sh"
	gateway_rules eth1 enp2s0 nft 0 0
	grep -q 'iifname "eth1" oifname "enp2s0" accept' "$MOCK_NFT_STATE"
	grep -q 'ct state established,related accept' "$MOCK_NFT_STATE"
	grep -q 'meta nfproto ipv6 drop' "$MOCK_NFT_STATE"
}

@test "gateway: partial forwarding failure immediately restores the baseline" {
	gateway_fixture
	touch "$DPISTACK_ROOT/fail-once"
	run "$CTL" settings set --apply CAPTURE_TOPOLOGY=gateway
	[ "$status" -ne 0 ]
	grep -q 'sysctl -q -w net.ipv4.ip_forward=0' "$MOCK_CALLS_LOG"
	[ ! -e "$PENDING" ]
	grep -q '^CAPTURE_TOPOLOGY=local$' "$CONF_FILE"
	! grep -q DPISTACK_GW "$STATE4" "$STATE6"
}

bridge_fixture() {
	unset SSH_CONNECTION
	export MOCK_IP_EXISTING_IFACES=enp2s0,left,right
	export MOCK_BRIDGE_LINKS="$DPISTACK_ROOT/links"
	export MOCK_NFT_STATE="$DPISTACK_ROOT/queue"
	echo '[{"ifname":"left","link_type":"ether","flags":["UP"]},{"ifname":"right","link_type":"ether","flags":[]}]' >"$MOCK_BRIDGE_LINKS"
}

@test "bridge: dedicated ports, capture on the bridge, NFQUEUE rollback and local cleanup" {
	bridge_fixture
	installed --set IFACES=left,right
	"$CTL" settings set --apply CAPTURE_TOPOLOGY=bridge
	grep -q 'interface: dpistack-br0' "$YAML"
	grep -q 'ip link set dev right master dpistack-br0' "$MOCK_CALLS_LOG"
	grep -q 'After=sys-subsystem-net-devices-left.device' "$FWUNIT"
	[ "$("$CTL" iface list)" = dpistack-br0 ]
	"$CTL" fw restore
	[ "$(grep -c 'ip link add name dpistack-br0' "$MOCK_CALLS_LOG")" -eq 1 ]
	MOCK_SURICATA_NFQ=no run "$CTL" mode ips
	[ "$status" -eq 3 ]
	"$CTL" mode ips
	grep -q 'meta ibrname "dpistack-br0" ether type { ip, ip6 } queue num 0 bypass' "$MOCK_NFT_STATE.bridge"
	[ -f "$PENDING" ]
	"$CTL" mode-rollback
	[ ! -e "$MOCK_NFT_STATE.bridge" ]
	[ "$("$CTL" iface list)" = dpistack-br0 ]
	"$CTL" settings set --apply CAPTURE_TOPOLOGY=local
	grep -q 'ip link set dev right down' "$MOCK_CALLS_LOG"
	grep -q 'ip link delete dev dpistack-br0 type bridge' "$MOCK_CALLS_LOG"
	grep -q 'interface: left' "$YAML"
	! grep -q 'ip link set dev left down' "$MOCK_CALLS_LOG"
}

@test "bridge: reject missing, duplicate, management, numbered and occupied ports before mutation" {
	bridge_fixture
	installed
	for pair in left left,left left,absent enp2s0,right left,right,lo; do
		run "$CTL" settings check CAPTURE_TOPOLOGY=bridge IFACES="$pair"
		[ "$status" -eq 3 ]
	done
	SSH_CONNECTION="192.0.2.1 22 192.0.2.2 22" MOCK_IP_MGMT_IFACE=right run "$CTL" settings check CAPTURE_TOPOLOGY=bridge IFACES=left,right
	[ "$status" -eq 3 ]
	for change in '.[0].master="bond0"' '.[0].addr_info=[{family:"inet"}]' '.+[{ifname:"dpistack-br0"}]'; do
		cp "$MOCK_BRIDGE_LINKS" "$MOCK_BRIDGE_LINKS.base"
		jq "$change" "$MOCK_BRIDGE_LINKS.base" >"$MOCK_BRIDGE_LINKS"
		run "$CTL" settings check CAPTURE_TOPOLOGY=bridge IFACES=left,right
		[ "$status" -eq 3 ]
		mv "$MOCK_BRIDGE_LINKS.base" "$MOCK_BRIDGE_LINKS"
	done
	! grep -q 'ip link add' "$MOCK_CALLS_LOG"
}

@test "bridge: a failed second attachment removes only the newly created bridge" {
	bridge_fixture
	installed --set IFACES=left,right
	MOCK_BRIDGE_FAIL="link set dev right master dpistack-br0" run "$CTL" settings set --apply CAPTURE_TOPOLOGY=bridge
	[ "$status" -ne 0 ]
	grep -q 'ip link delete dev dpistack-br0 type bridge' "$MOCK_CALLS_LOG"
	grep -q '^CAPTURE_TOPOLOGY=local$' "$CONF_FILE"
	grep -q 'interface: left' "$YAML"
	jq -e 'length == 2 and all(.[]; .master == null)' "$MOCK_BRIDGE_LINKS"
}

@test "bridge: boot rebuilds the two ports and rolls an unconfirmed IPS switch back without restarting Suricata" {
	bridge_fixture
	installed --set IFACES=left,right --set CAPTURE_TOPOLOGY=bridge
	"$CTL" mode ips
	[ -f "$DROPIN" ]
	bridge_fixture
	: >"$MOCK_CALLS_LOG"
	"$CTL" fw restore
	grep -q '^SURICATA_MODE=ids$' "$CONF_FILE"
	grep -q 'ip link add name dpistack-br0 type bridge' "$MOCK_CALLS_LOG"
	[ ! -e "$PENDING" ]
	[ ! -e "$DROPIN" ]
	[ ! -e "$MOCK_NFT_STATE.bridge" ]
	! grep -q 'systemctl restart suricata' "$MOCK_CALLS_LOG"
}

@test "bridge: kernel veth ports join, repeat and detach in a private namespace" {
	unshare --net true 2>/dev/null || skip "network namespaces are unavailable"
	run unshare --net bash -eu -s -- "$REPO_DIR" <<'NET'
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
unset SSH_CONNECTION
cd "$1"
source lib/paths.sh
source lib/common.sh
source lib/ips.sh
ip link add left type veth peer name client || exit 77
ip link add right type veth peer name server
ip link set client up
ip link set server up
ip link add checkbr type bridge || exit 77
bridge_create left,right
bridge_create left,right
ip -j link show master dpistack-br0 | jq -e 'map(.ifname) | sort == ["left","right"]'
bridge_remove
ip link show checkbr
ip -j link show left | jq -e '.[0].master == null and (.[0].flags | index("UP")) == null'
NET
	[ "$status" -ne 77 ] || skip "kernel veth or bridge support is unavailable"
	[ "$status" -eq 0 ]
}

tunnel_fixture() {
	export MOCK_TUNNEL_STATE="$DPISTACK_ROOT/tunnel"
	export MOCK_IP_ADDRS="enp2s0=192.0.2.1/24"
	cat >"$CLOCK_BIN/tc" <<'STUB'
#!/bin/sh
echo "tc $*" >>"$MOCK_CALLS_LOG"
if [ "$*" = "${MOCK_TC_FAIL:-}" ]; then exit 1; fi
STUB
	chmod +x "$CLOCK_BIN/tc"
	export PATH="$CLOCK_BIN:$PATH"
}

@test "tunnel: all four device types, reversed sender endpoints, two mirror directions and no automatic execution" {
	tunnel_fixture
	mkdir -p "$(dirname "$CONF_FILE")"
	cd "$REPO_DIR"
	tunnel_call() {
		bash -c 'source lib/paths.sh; source lib/common.sh; source lib/schema.sh; source lib/os.sh; source lib/ips.sh; "$@"' _ "$@"
	}
	for kind in gre gretap erspan vxlan; do
		case "$kind" in
		gre | gretap) tail_args="key 42" ;;
		erspan) tail_args="key 42 seq erspan_ver 1 erspan 42" ;;
		vxlan) tail_args="id 42 dstport 4789 nolearning" ;;
		esac
		: >"$MOCK_CALLS_LOG"
		printf '%s\n' CAPTURE_TOPOLOGY=tunnel CAPTURE_TUNNEL_TYPE="$kind" CAPTURE_TUNNEL_LOCAL=192.0.2.1 CAPTURE_TUNNEL_REMOTE=192.0.2.2 CAPTURE_TUNNEL_KEY=42 >"$CONF_FILE"
		tunnel_call tunnel_create "$kind" 192.0.2.1 192.0.2.2 42
		grep -Fxq "ip link add name dpistack-tun0 type $kind local 192.0.2.1 remote 192.0.2.2 $tail_args" "$MOCK_CALLS_LOG"
		"$CTL" capture remote-script >"$DPISTACK_ROOT/send"
		run grep '^tc ' "$MOCK_CALLS_LOG"
		[ "$status" -eq 1 ]
		sh "$DPISTACK_ROOT/send" eth1
		grep -Fxq "ip link add name dpistack-tx0 type $kind local 192.0.2.2 remote 192.0.2.1 $tail_args" "$MOCK_CALLS_LOG"
		for direction in ingress egress; do
			grep -Fq "tc filter add dev eth1 $direction pref 49150 protocol all handle 1 matchall action mirred egress mirror dev dpistack-tx0" "$MOCK_CALLS_LOG"
		done
		tunnel_call tunnel_remove
	done
	run sh "$DPISTACK_ROOT/send" enp2s0
	[ "$status" -ne 0 ]
	run sh "$DPISTACK_ROOT/send" missing
	[ "$status" -ne 0 ]
	MOCK_TC_FAIL="qdisc add dev eth1 clsact" run sh "$DPISTACK_ROOT/send" eth1
	[ "$status" -ne 0 ]
	grep -q 'ip link delete dev dpistack-tx0' "$MOCK_CALLS_LOG"
	! grep -q 'tc qdisc del' "$MOCK_CALLS_LOG"
}

@test "tunnel: validation refuses missing or unsafe keys and invalid endpoints, with no network changes" {
	tunnel_fixture
	mkdir -p "$(dirname "$CONF_FILE")"
	for spec in 'gre:' 'gre:4294967296' 'erspan:0' 'erspan:1024' 'vxlan:16777216' 'gretap:1;exit' 'unknown:42'; do
		printf '%s\n' CAPTURE_TOPOLOGY=tunnel CAPTURE_TUNNEL_TYPE="${spec%:*}" CAPTURE_TUNNEL_LOCAL=192.0.2.1 CAPTURE_TUNNEL_REMOTE=192.0.2.2 CAPTURE_TUNNEL_KEY="${spec#*:}" >"$CONF_FILE"
		run "$CTL" capture remote-script
		[ "$status" -eq 3 ]
	done
	for peer in 192.0.2.1 127.0.0.1 225.0.0.1 192.0.2.999 192.0.02.2; do
		printf '%s\n' CAPTURE_TOPOLOGY=tunnel CAPTURE_TUNNEL_LOCAL=192.0.2.1 CAPTURE_TUNNEL_REMOTE="$peer" CAPTURE_TUNNEL_KEY=42 >"$CONF_FILE"
		run "$CTL" capture remote-script
		[ "$status" -eq 3 ]
	done
	! grep -Eq '^ip link add|^tc ' "$MOCK_CALLS_LOG"
}

@test "tunnel: apply from settings, boot recovery, no takeover and return to local" {
	tunnel_fixture
	installed
	local args=(CAPTURE_TOPOLOGY=tunnel CAPTURE_TUNNEL_LOCAL=192.0.2.1 CAPTURE_TUNNEL_REMOTE=192.0.2.2 CAPTURE_TUNNEL_KEY=42)
	echo foreign >"$MOCK_TUNNEL_STATE"
	run "$CTL" settings check "${args[@]}"
	[ "$status" -eq 3 ]
	[ "$(cat "$MOCK_TUNNEL_STATE")" = foreign ]
	rm "$MOCK_TUNNEL_STATE"
	MOCK_TUNNEL_UP_EXIT=1 run "$CTL" settings set --apply "${args[@]}"
	[ "$status" -ne 0 ]
	[ ! -e "$MOCK_TUNNEL_STATE" ]
	"$CTL" settings set --apply "${args[@]}"
	grep -q 'interface: dpistack-tun0' "$YAML"
	[ "$("$CTL" iface list)" = dpistack-tun0 ]
	rm "$MOCK_TUNNEL_STATE"
	"$CTL" fw restore
	"$CTL" fw restore
	grep -q '^dpistack:rx:gretap' "$MOCK_TUNNEL_STATE"
	"$CTL" settings set --apply CAPTURE_TOPOLOGY=local
	[ ! -e "$MOCK_TUNNEL_STATE" ]
	grep -q 'interface: enp2s0' "$YAML"
}
