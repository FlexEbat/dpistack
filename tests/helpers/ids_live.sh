#!/usr/bin/env bash
set -e
SCRIPT_DIR=$1
for m in paths common schema config render geoip runtime_docker step_suricata; do source "$SCRIPT_DIR/lib/$m.sh"; done
config_reset
config_load_defaults
if [[ "$2" == defaults ]]; then
	config_apply_set EVE_TYPES=alert
	config_apply_set FLOW_MEMCAP=128mb
	config_install_ids_defaults
	[ "${CONF[FLOW_MEMCAP]}" = 128mb ]
	[ "${CONF[EVE_TYPES]}" = alert ]
	[ "${CONF[CAPTURE_RING_SIZE]}" = 8192 ]
	[ "${CONF[NIC_OFFLOADS_OFF]}" = no ]
	[ -z "${CONF[BPF_FILTER]}" ]
	[[ ",${CONF[RULES_GROUPS]}," == *,decoder-events,* ]]
	config_apply_set SURICATA_MODE=ips
	config_install_ids_defaults
	[ "${CONF[CAPTURE_RING_SIZE]}" = 0 ]
	[ "${CONF[STREAM_MEMCAP]}" = 64mb ]
	[ "${CONF[EVE_TYPES]}" = alert ]
	exit 0
fi
config_install_ids_defaults
config_validate
CONF[IFACES]=eth0
CONF[NDPI_ENABLE]=no
suricata_render_yaml >main.yaml
render_template "$SCRIPT_DIR/templates/suricata-analyze.yaml.tpl" "RULE_DIR=$PWD" RULE_FILE=sample.rules 'HOME_NET=10.0.0.0/8' THRESHOLD= PLUGINS= >analyze.yaml
render_template "$SCRIPT_DIR/templates/suricata-test.yaml.tpl" "RULE_DIR=$PWD" 'RULE_FILES=  - sample.rules' PLUGINS= >test.yaml
echo 'drop udp any any -> any 9900 (msg:"offline sample"; sid:9900001; rev:1;)' >sample.rules
touch threshold.config classification.config reference.config
args=(-l "$PWD" -S "$PWD/sample.rules" --set threshold-file="$PWD/threshold.config" --set classification-file="$PWD/classification.config" --set reference-config-file="$PWD/reference.config" --set unix-command.enabled=no)
for file in main.yaml test.yaml analyze.yaml; do
	suricata -T -c "$PWD/$file" "${args[@]}"
done
python3 "$SCRIPT_DIR/tests/helpers/ids_capture.py"
suricata -c "$PWD/main.yaml" "${args[@]}" -r sample.pcap --runmode single -k none
jq -se '[.[] | select(.event_type=="alert" and .alert.signature_id==9900001 and .alert.action=="allowed") | .src_ip] | unique == ["10.0.0.1","10.0.0.2"]' eve.json
