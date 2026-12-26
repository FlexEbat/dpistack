#!/usr/bin/env bash
# The dpistack.conf key table (section 4.3), plus the menu group (5.0)
# and reconfigure step/weight metadata (5.3) that lib/schema.sh is also
# the single source for. Every dpistack.conf key must appear here; no
# step reads or invents a key outside this table.
#
# Row format (pipe separated, 9 fields):
#   KEY|TYPE|DEFAULT|OPTIONS|LEVEL|GROUP|STEPS|WEIGHT|SECRET
#
#   TYPE    enum | int | free | size | duration
#   OPTIONS enum: comma list of allowed values
#           int:  MIN..MAX
#           free: unused, left empty
#   LEVEL   basic | advanced (5.0)
#   GROUP   capture|components|eve|rules|access|metrics|watch|tests (5.0)
#   STEPS   space separated step ids this key's change touches (5.3)
#   WEIGHT  light | heavy (5.3, "light"/"heavy")
#   SECRET  yes | no (yes = lives in secrets.conf, never in dpistack.conf)

# shellcheck disable=SC2034 # SCHEMA_DEFAULT/GROUP/STEPS/WEIGHT are read by lib/config.sh
declare -A SCHEMA_TYPE SCHEMA_DEFAULT SCHEMA_OPTIONS SCHEMA_LEVEL \
	SCHEMA_GROUP SCHEMA_STEPS SCHEMA_WEIGHT SCHEMA_SECRET
SCHEMA_KEYS=()

# Key/value combinations whose implementation does not exist yet
# (section 4.3: "docker", "ips", METRICS_BACKEND other than "none").
# Present as valid enum members so the schema does not reject them
# outright, but installer rejects them with "not supported yet".
# Shape of every free-text key. These values end up in YAML, nginx and
# systemd files, in curl and suricata-update arguments, all of them run
# or read by root, and `dpistack config-write` lets the panel change
# them. Anything outside the shape is rejected before it is written
# anywhere: no quotes, backslashes, `$`, backticks, `;`, braces, pipes
# (except in BPF) and no leading `-` that a command would read as an option.
declare -A SCHEMA_PATTERN
_url='[A-Za-z0-9._~:/?#@%+=,&!*()-]+'
_cidr='[0-9A-Fa-f:.]+/[0-9]{1,3}'
_word='[A-Za-z0-9_][A-Za-z0-9._-]*'
SCHEMA_PATTERN[SURICATA_VERSION]='^[A-Za-z0-9][A-Za-z0-9.~+:_-]*$'
SCHEMA_PATTERN[NDPI_VERSION]='^[A-Za-z0-9][A-Za-z0-9.~+:_-]*$'
SCHEMA_PATTERN[NTOPNG_VERSION]='^[A-Za-z0-9][A-Za-z0-9.~+:_-]*$'
SCHEMA_PATTERN[EVEBOX_VERSION]='^[A-Za-z0-9][A-Za-z0-9.~+:_-]*$'
SCHEMA_PATTERN[BIND_ADDR]='^(auto|[0-9]{1,3}(\.[0-9]{1,3}){3})$'
SCHEMA_PATTERN[IFACES]="^${_word}(,${_word})*\$"
SCHEMA_PATTERN[NTOPNG_IFACES]="^${_word}(,${_word})*\$"
SCHEMA_PATTERN[CAPTURE_TUNNEL_LOCAL]='^([0-9]{1,3}\.){3}[0-9]{1,3}$'
SCHEMA_PATTERN[CAPTURE_TUNNEL_REMOTE]="${SCHEMA_PATTERN[CAPTURE_TUNNEL_LOCAL]}"
SCHEMA_PATTERN[CAPTURE_TUNNEL_KEY]='^(0|[1-9][0-9]{0,9})$'
SCHEMA_PATTERN[CAPTURE_THREADS]='^(auto|[1-9][0-9]{0,2})$'
SCHEMA_PATTERN[FLOW_MEMCAP]='^[1-9][0-9]{0,5}(kb|mb|gb)$'
SCHEMA_PATTERN[STREAM_MEMCAP]='^[1-9][0-9]{0,5}(kb|mb|gb)$'
SCHEMA_PATTERN[STREAM_REASSEMBLY_MEMCAP]='^[1-9][0-9]{0,5}(kb|mb|gb)$'
SCHEMA_PATTERN[CAPTURE_CPUS]='^([0-9]{1,4}(-[0-9]{1,4})?(,[0-9]{1,4}(-[0-9]{1,4})?)*)?$'
SCHEMA_PATTERN[BPF_FILTER]='^[]A-Za-z0-9 .,:/()!&|<>=+*%_[-]*$'
SCHEMA_PATTERN[NET_SEGMENTS]='^([A-Za-z][A-Za-z0-9_-]{0,31}=[0-9a-fA-F:.]+/[0-9]{1,3})(,[A-Za-z][A-Za-z0-9_-]{0,31}=[0-9a-fA-F:.]+/[0-9]{1,3})*$'
SCHEMA_PATTERN[SNMP_CREDENTIALS]='^[A-Za-z0-9+/]+=*$'
SCHEMA_PATTERN[HOME_NET]="^(auto|[0-9A-Fa-f:.]+(/[0-9]{1,3})?(,[0-9A-Fa-f:.]+(/[0-9]{1,3})?)*)\$"
SCHEMA_PATTERN[IPS_NFQ_CHAINS]='^[A-Z]+(,[A-Z]+)*$'
SCHEMA_PATTERN[EVE_TYPES]='^[a-z0-9_]+(,[a-z0-9_]+)*$'
SCHEMA_PATTERN[EVE_REDIS]='^[A-Za-z0-9_/][A-Za-z0-9._:/@-]*$'
SCHEMA_PATTERN[RULES_SOURCES]="^[A-Za-z0-9_][A-Za-z0-9._/-]*( [A-Za-z0-9_][A-Za-z0-9._/-]*)*\$"
SCHEMA_PATTERN[RULES_URLS]="^https?://${_url}( https?://${_url})*\$"
SCHEMA_PATTERN[RULES_GROUPS]="^${_word}(,${_word})*\$"
SCHEMA_PATTERN[GEOIP_UPDATE_CALENDAR]='^[A-Za-z0-9*:/,. -]+$'
SCHEMA_PATTERN[RULES_UPDATE_CALENDAR]='^[A-Za-z0-9*:/,. -]+$'
SCHEMA_PATTERN[EVEBOX_ES_URL]="^https?://${_url}\$"
SCHEMA_PATTERN[TEST_SCHEDULE]='^(off|([01][0-9]|2[0-3]):[0-5][0-9])$'
SCHEMA_PATTERN[TEST_HTTPS_URL]="^https?://${_url}\$"
SCHEMA_PATTERN[LAN_CIDR]="^(auto|${_cidr})(,(auto|${_cidr}))*\$"
SCHEMA_PATTERN[CADDY_DOMAIN]='^([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?)?$'
SCHEMA_PATTERN[PANEL_CERT]='^/[A-Za-z0-9._/@+-]+$'
SCHEMA_PATTERN[PANEL_KEY]='^/[A-Za-z0-9._/@+-]+$'
SCHEMA_PATTERN[NGINX_CERT]='^/[A-Za-z0-9._/@+-]+$'
SCHEMA_PATTERN[NGINX_KEY]='^/[A-Za-z0-9._/@+-]+$'
SCHEMA_PATTERN[METRICS_RETENTION]='^[0-9]+[dhwmy]?$'
SCHEMA_PATTERN[ALERT_ROUTES]='^((sev[123]|crit|warn|device|check|backup|monitor|behaviour):(log|tg|mail|webhook|syslog)(,(sev[123]|crit|warn|device|check|backup|monitor|behaviour):(log|tg|mail|webhook|syslog))*)?$'
SCHEMA_PATTERN[ALERT_QUIET_HOURS]='^(([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9])?$'
SCHEMA_PATTERN[ALERT_CHANNELS]='^[a-z]+(,[a-z]+)*$'
SCHEMA_PATTERN[ALERT_TG_CHAT_ID]='^(-?[0-9]+|@[A-Za-z0-9_]+)$'
SCHEMA_PATTERN[ALERT_MAIL_TO]='^[A-Za-z0-9._%+@-]+(,[A-Za-z0-9._%+@-]+)*$'
SCHEMA_PATTERN[ALERT_MAIL_FROM]='^[A-Za-z0-9._%+@-]+$'
SCHEMA_PATTERN[ALERT_TG_TOKEN]='^[0-9A-Za-z:_-]+$'
SCHEMA_PATTERN[ALERT_SMTP_URL]="^smtps?://${_url}\$"
SCHEMA_PATTERN[ALERT_WEBHOOK_URL]="^https?://${_url}\$"
SCHEMA_PATTERN[GEOIP_CUSTOM_URLS]='^(country|city|asn)=https://[^ ,]+(,(country|city|asn)=https://[^ ,]+)*$'
SCHEMA_PATTERN[GEOIP_DIR]='^(auto|/[A-Za-z0-9._/-]+)$'
SCHEMA_PATTERN[GEOIP_MAXMIND_KEY]='^[0-9A-Za-z_-]{1,80}$'
SCHEMA_PATTERN[BACKUP_SCHEDULE]='^(off|[A-Za-z0-9*][A-Za-z0-9*:,./ -]*)$'
SCHEMA_PATTERN[BACKUP_DIR]='^/[A-Za-z0-9._/-]*$'
SCHEMA_PATTERN[BACKUP_AGE_RECIPIENT]='^age1[a-z0-9]{50,70}$'
SCHEMA_PATTERN[ALERT_SYSLOG_TARGET]='^[A-Za-z0-9._-]+(:[0-9]{1,5})?$|^\[[0-9A-Fa-f:.]+\](:[0-9]{1,5})?$'
SCHEMA_PATTERN[DETECT_NOTIFY_CHANNELS]='^([a-z]+(,[a-z]+)*)?$'
SCHEMA_PATTERN[METRICS_TOKEN]='^[A-Za-z0-9._~-]+$'
unset _url _cidr _word

declare -A SCHEMA_NOT_YET_SUPPORTED

_schema_add() {
	# _schema_add <row as documented above>
	local IFS='|'
	# shellcheck disable=SC2206
	local fields=($1)
	local key="${fields[0]}"
	SCHEMA_KEYS+=("$key")
	SCHEMA_TYPE["$key"]="${fields[1]}"
	SCHEMA_DEFAULT["$key"]="${fields[2]}"
	SCHEMA_OPTIONS["$key"]="${fields[3]}"
	SCHEMA_LEVEL["$key"]="${fields[4]}"
	SCHEMA_GROUP["$key"]="${fields[5]}"
	SCHEMA_STEPS["$key"]="${fields[6]}"
	SCHEMA_WEIGHT["$key"]="${fields[7]}"
	SCHEMA_SECRET["$key"]="${fields[8]}"
}

schema_init() {
	SCHEMA_KEYS=()
	_schema_add 'SURICATA_ENABLE|enum|yes|yes,no|basic|components|suricata ndpi rules verify|heavy|no'
	_schema_add 'RULES_ENABLE|enum|yes|yes,no|basic|components|rules|heavy|no'
	_schema_add 'EVEBOX_ENABLE|enum|yes|yes,no|basic|components|evebox access|heavy|no'
	_schema_add 'NTOPNG_ENABLE|enum|yes|yes,no|basic|components|redis ntopng access|heavy|no'
	_schema_add 'PANEL_ENABLE|enum|yes|yes,no|basic|components|panel access|heavy|no'
	_schema_add 'SURICATA_RUNTIME|enum|native|native,docker|basic|components|suricata|heavy|no'
	_schema_add 'EVEBOX_RUNTIME|enum|native|native,docker|basic|components|evebox|heavy|no'
	_schema_add 'NTOPNG_RUNTIME|enum|native|native,docker|basic|components|ntopng|heavy|no'
	_schema_add 'SURICATA_SOURCE|enum|source|distro,oisf,source|basic|components|suricata|heavy|no'
	_schema_add 'SURICATA_VERSION|free|||advanced|components|suricata|heavy|no'
	_schema_add 'NDPI_ENABLE|enum|yes|yes,no|basic|components|suricata|heavy|no'
	_schema_add 'NDPI_SOURCE|enum|source|pkg,source|advanced|components|suricata|heavy|no'
	_schema_add 'NDPI_VERSION|free|||advanced|components|suricata|heavy|no'
	_schema_add 'NTOPNG_VERSION|free|||advanced|components|ntopng|heavy|no'
	_schema_add 'EVEBOX_VERSION|free|||advanced|components|evebox|heavy|no'
	_schema_add 'PIN_VERSIONS|enum|no|yes,no|basic|components|suricata evebox ntopng|heavy|no'

	_schema_add 'SURICATA_MODE|enum|ids|ids,ips|advanced|capture|suricata|light|no'
	_schema_add 'IFACES|free|enp2s0||basic|capture|suricata ntopng|light|no'
	_schema_add 'CAPTURE_TOPOLOGY|enum|local|local,gateway,bridge,tunnel|basic|capture|suricata|light|no'
	_schema_add 'CAPTURE_TUNNEL_TYPE|enum|gretap|gre,gretap,erspan,vxlan|basic|capture|suricata|light|no'
	_schema_add 'CAPTURE_TUNNEL_LOCAL|free|||basic|capture|suricata|light|no'
	_schema_add 'CAPTURE_TUNNEL_REMOTE|free|||basic|capture|suricata|light|no'
	_schema_add 'CAPTURE_TUNNEL_KEY|free|||basic|capture|suricata|light|no'
	_schema_add 'BPF_FILTER|free|||advanced|capture|suricata|light|no'
	_schema_add 'CAPTURE_THREADS|free|auto||advanced|capture|suricata|light|no'
	_schema_add 'CAPTURE_TPACKET|enum|auto|auto,v2,v3|advanced|capture|suricata|light|no'
	_schema_add 'CAPTURE_RING_SIZE|int|0|0..1048576|advanced|capture|suricata|light|no'
	_schema_add 'CAPTURE_BLOCK_SIZE|int|0|0..67108864|advanced|capture|suricata|light|no'
	_schema_add 'CAPTURE_CPUS|free|||advanced|capture|suricata|light|no'
	_schema_add 'NIC_OFFLOADS_OFF|enum|no|yes,no|advanced|capture|suricata|light|no'
	_schema_add 'PCAP_MODE|enum|off|off,alerts,all|advanced|capture|suricata|light|no'
	_schema_add 'PCAP_RING_SIZE|size|64MiB||advanced|capture|suricata|light|no'
	_schema_add 'PCAP_RING_FILES|int|16|2..256|advanced|capture|suricata|light|no'
	_schema_add 'PCAP_MAX_MB|int|100|1..2048|advanced|capture|suricata|light|no'
	_schema_add 'FLOW_MEMCAP|free|128mb||advanced|capture|suricata|light|no'
	_schema_add 'STREAM_MEMCAP|free|64mb||advanced|capture|suricata|light|no'
	_schema_add 'STREAM_REASSEMBLY_MEMCAP|free|256mb||advanced|capture|suricata|light|no'
	_schema_add 'NET_SEGMENTS|free|||advanced|capture|panel|light|no'
	_schema_add 'SNMP_CREDENTIALS|free|||advanced|access|panel|light|yes'
	_schema_add 'HOME_NET|free|auto||advanced|capture|suricata|light|no'
	_schema_add 'IPS_METHOD|enum|nfq|nfq,afpacket|advanced|capture|suricata|light|no'
	_schema_add 'IPS_NFQ_CHAINS|free|INPUT,OUTPUT,FORWARD||advanced|capture|suricata|light|no'
	_schema_add 'NTOPNG_IFACES|free|||advanced|capture|ntopng access|light|no'

	_schema_add 'EVE_FILE|enum|yes|yes,no|advanced|eve|suricata watch panel|light|no'
	_schema_add 'EVE_TYPES|free|alert,flow,dns,tls,http,stats||basic|eve|suricata watch|light|no'
	_schema_add 'EVE_SYSLOG|enum|no|yes,no|advanced|eve|suricata|light|no'
	_schema_add 'EVE_REDIS|free|||advanced|eve|suricata|light|no'
	_schema_add 'EVE_REDIS_MAXLEN|int|100000|1000..100000000|advanced|eve|suricata|light|no'
	_schema_add 'EVE_ROTATE|enum|daily|daily,weekly,size|advanced|eve|suricata|light|no'
	_schema_add 'EVE_KEEP|int|14|0..3650|advanced|eve|suricata|light|no'
	_schema_add 'EVE_MAX_SIZE_MB|int|100|1..1000000|advanced|eve|suricata|light|no'
	_schema_add 'STATS_INTERVAL_SEC|int|30|5..300|advanced|eve|suricata watch|light|no'

	_schema_add 'RULES_SOURCES|free|et/open||advanced|rules|rules|light|no'
	_schema_add 'RULES_URLS|free|||advanced|rules|rules|light|no'
	_schema_add 'RULES_GROUPS|free|emerging-p2p,emerging-policy||advanced|rules|rules|light|no'
	_schema_add 'RULES_UPDATE|enum|on|on,off|advanced|rules|rules|light|no'
	_schema_add 'RULES_UPDATE_CALENDAR|free|weekly||advanced|rules|rules|light|no'
	_schema_add 'EXCEPTIONS_DEFAULT_DAYS|int|30|0..3650|advanced|rules|rules|light|no'

	_schema_add 'EVEBOX_DB|enum|sqlite|sqlite,elasticsearch|advanced|eve|evebox|heavy|no'
	_schema_add 'EVEBOX_ES_URL|free|||advanced|eve|evebox access|light|no'
	_schema_add 'EVEBOX_PORT|int|5636|1..65535|advanced|access|evebox access|light|no'
	_schema_add 'EVEBOX_RETENTION_DAYS|int|30|0..36500|advanced|eve|evebox access|light|no'

	_schema_add 'ACCESS_MODE|enum|localhost|localhost,lan,nginx,caddy|basic|access|access panel nodeexp grafana|light|no'
	_schema_add 'BIND_ADDR|free|auto||basic|access|access panel evebox ntopng metrics nodeexp grafana|light|no'
	_schema_add 'LAN_CIDR|free|auto||advanced|access|access panel|light|no'
	_schema_add 'PANEL_PORT|int|9800|1..65535|advanced|access|access panel|light|no'
	_schema_add 'PANEL_TLS|enum|selfsigned|selfsigned,existing|advanced|access|access panel|light|no'
	_schema_add 'PANEL_CERT|free|||advanced|access|access panel|light|no'
	_schema_add 'PANEL_KEY|free|||advanced|access|access panel|light|no'
	_schema_add 'PANEL_2FA_REQUIRED|enum|no|yes,privileged,no|advanced|access|access panel|light|no'
	_schema_add 'PANEL_2FA_GRACE_DAYS|int|0|0..90|advanced|access|access panel|light|no'
	_schema_add 'NTOPNG_PORT|int|3000|1..65535|advanced|access|ntopng access|light|no'
	_schema_add 'PANEL_SOURCE|enum|auto|auto,build,prebuilt|advanced|components|panel|heavy|no'
	_schema_add 'PANEL_RUNTIME|enum|native|native,docker|basic|components|panel|heavy|no'
	_schema_add 'CADDY_DOMAIN|free|||advanced|access|access panel|light|no'
	_schema_add 'NGINX_MANAGE|enum|snippet|yes,snippet|advanced|access|access panel|light|no'
	_schema_add 'NGINX_TLS|enum|selfsigned|selfsigned,existing|advanced|access|access panel|light|no'
	_schema_add 'NGINX_CERT|free|||advanced|access|access panel|light|no'
	_schema_add 'NGINX_KEY|free|||advanced|access|access panel|light|no'
	_schema_add 'FIREWALL_MANAGE|enum|no|no,auto|advanced|access|access panel|light|no'

	_schema_add 'METRICS_EXPORT|enum|yes|yes,no|advanced|metrics|metrics panel|light|no'
	_schema_add 'METRICS_BACKEND|enum|none|none,victoriametrics,prometheus|basic|metrics|metrics grafana|heavy|no'
	_schema_add 'METRICS_BACKEND_RUNTIME|enum|native|native,docker|advanced|metrics|metrics|heavy|no'
	_schema_add 'METRICS_BACKEND_PORT|int||1..65535|advanced|metrics|metrics panel grafana|light|no'
	_schema_add 'METRICS_RETENTION|free|30d||advanced|metrics|metrics panel|light|no'

	_schema_add 'NODE_EXPORTER_ENABLE|enum|no|yes,no|basic|metrics|nodeexp metrics|heavy|no'
	_schema_add 'NODE_EXPORTER_RUNTIME|enum|native|native,docker|advanced|metrics|nodeexp|heavy|no'
	_schema_add 'NODE_EXPORTER_PORT|int|9100|1..65535|advanced|metrics|nodeexp metrics|light|no'
	_schema_add 'GRAFANA_ENABLE|enum|no|yes,no|basic|metrics|grafana|heavy|no'
	_schema_add 'GRAFANA_RUNTIME|enum|native|native,docker|advanced|metrics|grafana|heavy|no'
	_schema_add 'GRAFANA_PORT|int|3030|1..65535|advanced|metrics|grafana|light|no'
	_schema_add 'WATCH_ENABLE|enum|yes|yes,no|advanced|watch|watch|light|no'
	_schema_add 'WATCH_INTERVAL_SEC|int|60|10..3600|advanced|watch|watch|light|no'
	_schema_add 'WATCH_EVE_STALE_SEC|int|300|10..86400|advanced|watch|watch|light|no'
	_schema_add 'WATCH_DROP_WARN_PCT|int|1|0..100|advanced|watch|watch|light|no'
	_schema_add 'WATCH_DROP_CRIT_PCT|int|5|0..100|advanced|watch|watch|light|no'
	_schema_add 'WATCH_DISK_WARN_PCT|int|15|0..100|advanced|watch|watch|light|no'
	_schema_add 'WATCH_DISK_CRIT_PCT|int|5|0..100|advanced|watch|watch|light|no'
	_schema_add 'WATCH_RULES_WARN_DAYS|int|10|0..3650|advanced|watch|watch|light|no'
	_schema_add 'WATCH_RULES_CRIT_DAYS|int|30|0..3650|advanced|watch|watch|light|no'
	_schema_add 'WATCH_REPEAT_MIN|int|60|0..1440|advanced|watch|watch|light|no'
	_schema_add 'WATCH_AUTORESTART|enum|no|yes,no|advanced|watch|watch|light|no'
	_schema_add 'ALERT_ROUTES|free|crit:log,warn:log,device:log,sev1:log||basic|watch|watch|light|no'
	_schema_add 'ALERT_QUIET_HOURS|free|||advanced|watch|watch|light|no'
	_schema_add 'ALERT_MESSAGE|enum|short|short,detailed|advanced|watch|watch|light|no'
	_schema_add 'EVE_ALERT_PAYLOAD|enum|no|yes,no|advanced|eve|suricata|light|no'
	_schema_add 'AI_ENABLE|enum|yes|yes,no|advanced|access|panel|light|no'
	_schema_add 'FLOW_STORE_DAYS|duration|30d||basic|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_DEVICE_DAYS|int|7|0..90|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_COUNTRY_DAYS|int|7|0..90|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_SCAN_HOSTS|int|100|0..100000|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_SCAN_MIN|int|1|1..60|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_DNS_LENGTH|int|60|1..253|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_DNS_COUNT|int|200|0..100000|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_DNS_MIN|int|10|1..60|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_UPLOAD_MB|int|1000|0..100000000|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_UPLOAD_MIN|int|60|1..60|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_BEACON_COUNT|int|10|0..10000|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_BEACON_JITTER_PCT|int|10|0..100|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_BEACON_MIN|int|60|1..60|advanced|eve|panel|light|no'
	_schema_add 'BEHAVIOUR_TLS_MIN|enum|1.2|off,1.1,1.2,1.3|advanced|eve|panel|light|no'
	_schema_add 'FLOW_STORE_MAX|size|10GB||basic|eve|panel|light|no'
	_schema_add 'ALERT_CHANNELS|free|panel,log||basic|watch|watch|light|no'
	_schema_add 'ALERT_TG_CHAT_ID|free|||advanced|watch|watch|light|no'
	_schema_add 'ALERT_MAIL_TO|free|||advanced|watch|watch|light|no'
	_schema_add 'ALERT_MAIL_FROM|free|||advanced|watch|watch|light|no'
	_schema_add 'ALERT_WEBHOOK_FORMAT|enum|json|json,slack,discord,ntfy|advanced|watch|watch|light|no'
	_schema_add 'ALERT_SYSLOG_TARGET|free|||advanced|watch|watch|light|no'
	_schema_add 'ALERT_SYSLOG_PROTO|enum|udp|udp,tcp|advanced|watch|watch|light|no'
	_schema_add 'DETECT_NOTIFY|enum|no|yes,no|advanced|watch|watch|light|no'
	_schema_add 'ALERT_INDEX|enum|yes|yes,no|advanced|watch|watch|light|no'
	_schema_add 'ALERT_INDEX_DAYS|int|30|1..365|advanced|watch|watch|light|no'
	_schema_add 'GEOIP|enum|on|on,off|advanced|components|geoip panel|light|no'
	_schema_add 'GEOIP_COUNTRY_SOURCE|enum|dbip|dbip,open,maxmind,custom,off|advanced|components|geoip|light|no'
	_schema_add 'GEOIP_CITY_SOURCE|enum|dbip|dbip,maxmind,custom,off|advanced|components|geoip|light|no'
	_schema_add 'GEOIP_ASN_SOURCE|enum|dbip|dbip,open,maxmind,custom,off|advanced|components|geoip|light|no'
	_schema_add 'GEOIP_CUSTOM_URLS|free|||advanced|components|geoip|light|no'
	_schema_add 'GEOIP_SHOW|enum|full|full,country,owner,off|advanced|components|panel|light|no'
	_schema_add 'GEOIP_DIR|free|auto||advanced|components|geoip panel|light|no'
	_schema_add 'GEOIP_UPDATE|enum|on|on,off|advanced|components|geoip|light|no'
	_schema_add 'GEOIP_UPDATE_CALENDAR|free|weekly||advanced|components|geoip|light|no'
	_schema_add 'HISTORY_ENABLE|enum|no|yes,no|advanced|watch|watch|light|no'
	_schema_add 'HISTORY_DAYS|int|90|1..3650|advanced|watch|watch|light|no'
	_schema_add 'DEVICE_NEW_NOTIFY|enum|no|yes,no|advanced|watch|watch|light|no'
	_schema_add 'DETECT_NOTIFY_SEVERITY|enum|high|high,medium,low|advanced|watch|watch|light|no'
	_schema_add 'DETECT_NOTIFY_CHANNELS|free|||advanced|watch|watch|light|no'
	_schema_add 'DETECT_NOTIFY_MAX_PER_HOUR|int|20|1..1000|advanced|watch|watch|light|no'
	_schema_add 'DETECT_NOTIFY_DEDUP_MIN|int|60|0..1440|advanced|watch|watch|light|no'
	_schema_add 'BACKUP_SCHEDULE|free|off||advanced|watch|watch|light|no'
	_schema_add 'BACKUP_KEEP|int|7|1..365|advanced|watch|watch|light|no'
	_schema_add 'BACKUP_DIR|free|/var/backups/dpistack||advanced|watch|watch|light|no'
	_schema_add 'BACKUP_AGE_RECIPIENT|free|||advanced|watch|watch|light|no'

	_schema_add 'TEST_SCHEDULE|free|off||advanced|tests|watch|light|no'
	_schema_add 'TEST_KNOWN_ALERT|enum|no|yes,no|advanced|tests|verify|light|no'
	_schema_add 'TEST_HTTPS_URL|free|https://example.com||advanced|tests|verify|light|no'
	_schema_add 'TEST_BT_LIVE|enum|no|yes,no|advanced|tests|suricata|light|no'
	_schema_add 'TEST_ON_INSTALL|enum|yes|yes,no|advanced|tests|verify|light|no'

	# Secrets: live in secrets.conf, never dpistack.conf, never printed.
	_schema_add 'ALERT_TG_TOKEN|free|||advanced|watch|watch|light|yes'
	_schema_add 'ALERT_SMTP_URL|free|||advanced|watch|watch|light|yes'
	_schema_add 'ALERT_WEBHOOK_URL|free|||advanced|watch|watch|light|yes'
	_schema_add 'GEOIP_MAXMIND_KEY|free|||advanced|components|geoip|light|yes'
	_schema_add 'METRICS_TOKEN|free|||advanced|metrics|metrics panel|heavy|yes'
}

schema_init

# --- settings v2: when a key applies, and what a change touches ---
#
# SCHEMA_DEPENDS[KEY] holds the conditions under which the key means anything,
# separated by spaces, all of which must hold. A condition is
#   OTHER=v1|v2   the value of OTHER is one of these
#   OTHER!=v1|v2  the value of OTHER is none of these
#   OTHER~item    OTHER is a comma list that holds item
# An empty entry means the key always applies. The rules are those of
# menu_key_skipped in lib/menu.sh (the guided setup skips a key that does not
# apply); a test checks that the two agree. The Settings screen reads them
# from `settings list --json` and shows or dims a key as its edits change.
declare -A SCHEMA_DEPENDS SCHEMA_STEP_LABEL

# _schema_depend <conditions> <glob...> - the first rule that names a key wins,
# so the specific keys go before the globs that also match them.
_schema_depend() {
	local cond="$1" glob key
	shift
	for glob in "$@"; do
		for key in "${SCHEMA_KEYS[@]}"; do
			# shellcheck disable=SC2053 # the glob is the point
			[[ "$key" == $glob ]] || continue
			[[ -n "${SCHEMA_DEPENDS[$key]+x}" ]] && continue
			SCHEMA_DEPENDS[$key]="$cond"
		done
	done
}

schema_depends_init() {
	SCHEMA_DEPENDS=()
	_schema_depend 'PANEL_ENABLE=yes EVE_FILE=yes' 'FLOW_STORE_*' 'BEHAVIOUR_*'
	_schema_depend 'SURICATA_ENABLE=yes EVE_ROTATE=size' EVE_MAX_SIZE_MB
	# the length of the Redis stream: only when EVE_REDIS is on (an empty value and the off words are in the list)
	_schema_depend 'SURICATA_ENABLE=yes EVE_REDIS!=|no|No|NO|off|Off|OFF|none|None|NONE|false|False|FALSE' EVE_REDIS_MAXLEN
	_schema_depend 'SURICATA_ENABLE=yes CAPTURE_TOPOLOGY=tunnel' 'CAPTURE_TUNNEL_*'
	_schema_depend 'SURICATA_ENABLE=yes SURICATA_MODE=ips' 'IPS_METHOD' 'IPS_NFQ_CHAINS'
	_schema_depend 'SURICATA_ENABLE=yes' NDPI_ENABLE RULES_ENABLE
	_schema_depend 'SURICATA_ENABLE=yes NDPI_ENABLE=yes' 'NDPI_*'
	_schema_depend 'SURICATA_ENABLE=yes RULES_ENABLE=yes' 'RULES_*'
	_schema_depend 'SURICATA_ENABLE=yes' SURICATA_RUNTIME SURICATA_SOURCE SURICATA_VERSION SURICATA_MODE IFACES \
		BPF_FILTER 'CAPTURE_*' NIC_OFFLOADS_OFF 'PCAP_*' FLOW_MEMCAP STREAM_MEMCAP STREAM_REASSEMBLY_MEMCAP HOME_NET EVE_SYSLOG EVE_REDIS EVE_ROTATE EVE_KEEP EVE_MAX_SIZE_MB STATS_INTERVAL_SEC 'TEST_*'
	_schema_depend '' EVEBOX_ENABLE NTOPNG_ENABLE PANEL_ENABLE NODE_EXPORTER_ENABLE GRAFANA_ENABLE WATCH_ENABLE METRICS_BACKEND
	_schema_depend 'EVEBOX_ENABLE=yes EVEBOX_DB=elasticsearch' EVEBOX_ES_URL
	_schema_depend 'EVEBOX_ENABLE=yes' 'EVEBOX_*'
	_schema_depend 'NTOPNG_ENABLE=yes' 'NTOPNG_*'
	_schema_depend 'PANEL_ENABLE=yes ACCESS_MODE!=nginx ACCESS_MODE!=caddy' PANEL_TLS
	_schema_depend 'PANEL_ENABLE=yes ACCESS_MODE!=nginx ACCESS_MODE!=caddy PANEL_TLS=existing' PANEL_CERT PANEL_KEY
	_schema_depend 'PANEL_ENABLE=yes' 'PANEL_*' AI_ENABLE METRICS_EXPORT NET_SEGMENTS SNMP_CREDENTIALS
	_schema_depend 'ACCESS_MODE=lan' LAN_CIDR
	_schema_depend 'ACCESS_MODE=nginx' NGINX_MANAGE NGINX_TLS
	_schema_depend 'ACCESS_MODE=caddy' CADDY_DOMAIN
	_schema_depend 'ACCESS_MODE=nginx NGINX_TLS=existing' NGINX_CERT NGINX_KEY
	_schema_depend 'METRICS_BACKEND!=none' METRICS_BACKEND_RUNTIME METRICS_BACKEND_PORT METRICS_RETENTION
	_schema_depend 'NODE_EXPORTER_ENABLE=yes' 'NODE_EXPORTER_*'
	_schema_depend 'GRAFANA_ENABLE=yes' 'GRAFANA_*'
	_schema_depend 'WATCH_ENABLE=yes ALERT_CHANNELS~tg' 'ALERT_TG_*'
	_schema_depend 'WATCH_ENABLE=yes ALERT_CHANNELS~mail' 'ALERT_MAIL_*' ALERT_SMTP_URL
	_schema_depend 'WATCH_ENABLE=yes ALERT_CHANNELS~webhook' 'ALERT_WEBHOOK_*'
	_schema_depend 'WATCH_ENABLE=yes ALERT_CHANNELS~syslog' 'ALERT_SYSLOG_*'
	_schema_depend 'WATCH_ENABLE=yes SURICATA_ENABLE=yes' DETECT_NOTIFY
	_schema_depend 'GEOIP=on' 'GEOIP_*_SOURCE' GEOIP_CUSTOM_URLS GEOIP_MAXMIND_KEY GEOIP_DIR GEOIP_UPDATE GEOIP_SHOW
	_schema_depend 'GEOIP=on GEOIP_UPDATE=on' GEOIP_UPDATE_CALENDAR
	_schema_depend 'WATCH_ENABLE=yes SURICATA_ENABLE=yes' ALERT_INDEX
	_schema_depend 'WATCH_ENABLE=yes SURICATA_ENABLE=yes ALERT_INDEX=yes' ALERT_INDEX_DAYS
	_schema_depend 'WATCH_ENABLE=yes SURICATA_ENABLE=yes' HISTORY_ENABLE
	_schema_depend 'WATCH_ENABLE=yes SURICATA_ENABLE=yes HISTORY_ENABLE=yes' HISTORY_DAYS DEVICE_NEW_NOTIFY
	_schema_depend 'WATCH_ENABLE=yes SURICATA_ENABLE=yes DETECT_NOTIFY=yes' 'DETECT_NOTIFY_*'
	_schema_depend 'WATCH_ENABLE=yes' 'WATCH_*' 'ALERT_*'
	_schema_depend '' BACKUP_SCHEDULE
	_schema_depend 'BACKUP_SCHEDULE!=off' BACKUP_KEEP BACKUP_DIR BACKUP_AGE_RECIPIENT
}

schema_depends_init

SCHEMA_STEP_LABEL=(
	[suricata]="Suricata"
	[ndpi]="the nDPI plugin"
	[rules]="the rules and their updater"
	[geoip]="the GeoIP databases and their updater"
	[verify]="the test checks"
	[evebox]="EveBox"
	[access]="nginx, the firewall and the listen addresses"
	[redis]="Redis"
	[ntopng]="ntopng"
	[panel]="this panel"
	[watch]="the watchdog"
	[metrics]="the metrics storage and export"
	[nodeexp]="node_exporter"
	[grafana]="Grafana"
)

# schema_depends_ok <key> <function> - 0 when the key applies. <function> is
# called with a key name and prints its current value (the saved one, or the
# one a draft holds).
schema_depends_ok() {
	local c k op vals val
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
		val=$("$2" "$k")
		case "$op" in
		'=') [[ "|$vals|" == *"|$val|"* ]] || return 1 ;;
		'!=') [[ "|$vals|" != *"|$val|"* ]] || return 1 ;;
		'~') [[ ",$val," == *",$vals,"* ]] || return 1 ;;
		esac
	done
	return 0
}

schema_known() { [[ -n "${SCHEMA_TYPE[$1]+x}" ]]; }

schema_is_basic() { [[ "${SCHEMA_LEVEL[$1]}" == "basic" ]]; }
schema_is_secret() { [[ "${SCHEMA_SECRET[$1]}" == "yes" ]]; }

schema_not_yet_supported() {
	# schema_not_yet_supported <key> <value>
	local combo="$1=$2"
	[[ -n "${SCHEMA_NOT_YET_SUPPORTED[$combo]+x}" ]]
}

# Canonical quantities are safe as a single panel argument. Check the
# multiplier before multiplication so oversized values cannot wrap.
store_quantity() {
	local type="$1" raw="$2" n suffix factor
	[[ "$raw" =~ ^[[:blank:]]*([1-9][0-9]{0,17})[[:blank:]]*([a-zA-Z]+)[[:blank:]]*$ ]] || return 1
	n="${BASH_REMATCH[1]}"
	case "$type:${BASH_REMATCH[2],,}" in
	duration:h | duration:hour | duration:hours)
		suffix=h
		factor=3600000000000
		;;
	duration:d | duration:day | duration:days)
		suffix=d
		factor=86400000000000
		;;
	duration:w | duration:week | duration:weeks)
		suffix=w
		factor=604800000000000
		;;
	size:mb)
		suffix=MB
		factor=1000000
		;;
	size:gb)
		suffix=GB
		factor=1000000000
		;;
	size:tb)
		suffix=TB
		factor=1000000000000
		;;
	size:mib)
		suffix=MiB
		factor=1048576
		;;
	size:gib)
		suffix=GiB
		factor=1073741824
		;;
	size:tib)
		suffix=TiB
		factor=1099511627776
		;;
	*) return 1 ;;
	esac
	((n <= 9223372036854775807 / factor)) || return 1
	if [[ "${3:-}" == bytes ]]; then
		echo "$((n * factor))"
	else
		printf '%s%s\n' "$n" "$suffix"
	fi
}

schema_validate_one() {
	# schema_validate_one <key> <value>
	# Prints an error to stdout and returns 1 if invalid, silent 0 if ok.
	local key="$1" value="$2"

	if ! schema_known "$key"; then
		echo "unknown key: $key"
		return 1
	fi

	if schema_not_yet_supported "$key" "$value"; then
		echo "$key=$value: not supported yet"
		return 1
	fi

	local type="${SCHEMA_TYPE[$key]}"

	if [[ -z "$value" && "$type" != "enum" && "$type" != "duration" && "$type" != "size" ]]; then
		return 0
	fi

	if [[ "$key" == BEHAVIOUR_BEACON_COUNT && "$value" =~ ^0*[12]$ ]]; then
		echo "BEHAVIOUR_BEACON_COUNT: use zero or at least three connections"
		return 1
	fi
	if [[ "$key" == PCAP_RING_SIZE ]]; then
		local bytes
		bytes=$(store_quantity size "$value" bytes) || bytes=0
		if ((bytes < 4194304 || bytes > 1073741824)); then
			echo "PCAP_RING_SIZE: use 4 MiB to 1 GiB per file"
			return 1
		fi
	fi
	case "$type" in
	duration | size)
		if ! store_quantity "$type" "$value" >/dev/null; then
			if [[ "$type" == duration ]]; then
				echo "$key: use whole hours, days or weeks, for example 12h, 30 days or 6 weeks"
			else
				echo "$key: use a whole size, for example 500 MB, 10 GB, 2 TB or 4 GiB"
			fi
			return 1
		fi
		;;
	enum)
		local opts="${SCHEMA_OPTIONS[$key]}"
		local ok=0
		local IFS=','
		for opt in $opts; do
			[[ "$value" == "$opt" ]] && ok=1
		done
		if [[ "$ok" -ne 1 ]]; then
			echo "$key=$value: invalid value, allowed: $opts"
			return 1
		fi
		;;
	int)
		# No leading zeros: bash reads "08" as a bad octal number, "010" as
		# eight, and a value kept as "08" breaks every later calculation.
		if ! [[ "$value" =~ ^(0|-?[1-9][0-9]*)$ ]]; then
			echo "$key=$value: an integer without leading zeros expected"
			return 1
		fi
		local range="${SCHEMA_OPTIONS[$key]}"
		if [[ -n "$range" ]]; then
			local min="${range%..*}" max="${range#*..}"
			if ((value < min || value > max)); then
				echo "$key=$value: out of range $range"
				return 1
			fi
		fi
		;;
	free)
		local pattern="${SCHEMA_PATTERN[$key]:-}"
		if [[ -n "$pattern" && ! "$value" =~ $pattern ]]; then
			# A secret is never echoed back, not even in an error.
			if schema_is_secret "$key"; then
				echo "$key: invalid value format"
			else
				echo "$key=$value: invalid characters or format"
			fi
			return 1
		fi
		;;
	*)
		echo "$key: unknown schema type $type"
		return 1
		;;
	esac
	return 0
}

# --- what a person may type ---
# schema_validate_one is what a saved file must pass (lenient on purpose: a
# file written by an older version must still load). The checks below are
# stricter and run where a value is typed or set: the menu, --set and
# `settings set`. They know what the value means, not only what it looks like.

# eve-log outputs of Suricata 8 (the names the configuration takes).
SCHEMA_EVE_TYPES=" alert anomaly arp dcerpc dhcp dns drop files flow frame ftp http http2 ike krb5 ldap metadata mqtt netflow nfs pgsql quic rdp rfb sip smb smtp snmp ssh stats tftp tls "
# the alert channels that dpistack-watch knows.
SCHEMA_ALERT_CHANNELS=" panel log tg mail webhook syslog "

# schema_ipv4_ok <a.b.c.d> - four octets, each 0..255.
schema_ipv4_ok() {
	local ip="$1" o
	[[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
	local IFS=.
	for o in $ip; do
		((10#$o <= 255)) || return 1
	done
}

# schema_cidr_ok <address[/prefix]> - IPv4 (octets 0..255, prefix 0..32) or
# IPv6 (hex groups, at most one "::", prefix 0..128).
schema_cidr_ok() {
	local a="$1" addr pfx="" colons dc
	addr="${a%%/*}"
	[[ "$a" == */* ]] && pfx="${a#*/}"
	if [[ "$addr" == *:* ]]; then
		[[ "$addr" =~ ^[0-9A-Fa-f:]+$ && "$addr" != *:::* ]] || return 1
		colons="${addr//[^:]/}"
		((${#colons} <= 7)) || return 1
		dc="${addr//::/@}"
		[[ "$dc" != *@*@* ]] || return 1
		[[ -z "$pfx" ]] || { [[ "$pfx" =~ ^[0-9]{1,3}$ ]] && ((10#$pfx <= 128)); }
	else
		schema_ipv4_ok "$addr" || return 1
		[[ -z "$pfx" ]] || { [[ "$pfx" =~ ^[0-9]{1,2}$ ]] && ((10#$pfx <= 32)); }
	fi
}

# schema_address_problem <key> <value> - prints the problem of an address or
# network key and returns 1; silent 0 when the value is fine or not one of them.
schema_address_problem() {
	local key="$1" value="$2" el
	[[ -n "$value" ]] || return 0
	case "$key" in
	HOME_NET | LAN_CIDR | NET_SEGMENTS)
		local IFS=,
		for el in $value; do
			[[ "$key" != NET_SEGMENTS ]] || el="${el#*=}"
			[[ "$el" == auto ]] && continue
			schema_cidr_ok "$el" || {
				echo "$key=$value: $el is not an address or a network (octets 0..255, prefix up to 32, IPv6 up to 128)"
				return 1
			}
		done
		;;
	CAPTURE_TUNNEL_LOCAL | CAPTURE_TUNNEL_REMOTE)
		if ! schema_ipv4_ok "$value" || [[ "$value" =~ (^|\.)0[0-9] || "$value" == 0.* || "$value" == 127.* ]] || ((${value%%.*} >= 224)); then
			echo "$key needs a unicast IPv4 address in dotted decimal"
			return 1
		fi
		;;
	BIND_ADDR)
		[[ "$value" == auto ]] || schema_ipv4_ok "$value" || {
			echo "$key=$value: not an IPv4 address (octets 0..255)"
			return 1
		}
		;;
	esac
	return 0
}

# schema_validate_entry <key> <value> - schema_validate_one plus the meaning
# of the value. Prints the reason and returns 1 when a person must not be
# allowed to set it.
schema_validate_entry() {
	local key="$1" value="$2" msg el
	if ! msg=$(schema_validate_one "$key" "$value"); then
		echo "$msg"
		return 1
	fi
	[[ -n "$value" ]] || return 0
	msg=$(schema_address_problem "$key" "$value") || {
		echo "$msg"
		return 1
	}
	local IFS=,
	case "$key" in
	EVE_REDIS)
		# no | yes | host[:port][/key]: the port is 1..65535 and the host an address or a name
		case "${value,,}" in
		no | off | none | false | yes | on | true) ;;
		*)
			local rhp="${value%%/*}" rport=6379
			[[ "$rhp" == *:* ]] && rport="${rhp#*:}"
			if [[ ! "$rport" =~ ^[0-9]{1,5}$ ]] || ((10#$rport < 1 || 10#$rport > 65535)) || [[ -z "${rhp%%:*}" || "${rhp%%:*}" =~ ^[0-9]+$ ]]; then
				echo "$key=$value: use no, yes (this host, 127.0.0.1:6379) or host[:port][/key], for example 127.0.0.1:6379/suricata"
				return 1
			fi
			;;
		esac
		;;
	EVE_TYPES)
		for el in $value; do
			[[ "$SCHEMA_EVE_TYPES" == *" $el "* ]] || {
				echo "$key=$value: $el is not a Suricata eve output, allowed:${SCHEMA_EVE_TYPES% }"
				return 1
			}
		done
		;;
	ALERT_CHANNELS)
		for el in $value; do
			[[ "$SCHEMA_ALERT_CHANNELS" == *" $el "* ]] || {
				echo "$key=$value: $el is not an alert channel, allowed:${SCHEMA_ALERT_CHANNELS% }"
				return 1
			}
		done
		;;
	CAPTURE_BLOCK_SIZE)
		if ((10#$value != 0 && (10#$value < 32768 || 10#$value % 4096 != 0))); then
			echo "$key=$value: 0 (Suricata's default) or a multiple of 4096 from 32768"
			return 1
		fi
		;;
	DETECT_NOTIFY_CHANNELS)
		for el in $value; do
			[[ "$el" != panel && "$SCHEMA_ALERT_CHANNELS" == *" $el "* ]] || {
				echo "$key=$value: $el is not a channel for detections, allowed:${SCHEMA_ALERT_CHANNELS% } (not panel)"
				return 1
			}
		done
		;;
	ALERT_SYSLOG_TARGET)
		local sport=""
		[[ "$value" =~ :([0-9]+)$ ]] && sport="${BASH_REMATCH[1]}"
		if [[ -n "$sport" ]] && ((10#$sport < 1 || 10#$sport > 65535)); then
			echo "$key=$value: the port must be 1 to 65535"
			return 1
		fi
		;;
	RULES_UPDATE_CALENDAR)
		if command -v systemd-analyze >/dev/null 2>&1 && ! systemd-analyze calendar "$value" >/dev/null 2>&1; then
			echo "$key=$value: systemd does not accept this as a time (try: daily, weekly, Mon *-*-* 03:00)"
			return 1
		fi
		;;
	esac
	return 0
}

# redis_output_off <value> - 0 when a value of EVE_REDIS means no Redis output:
# empty, no, off, none or false in any case. The renderer, the menu, the
# migrations and dependency below all use this one meaning (the list of spellings in
# `_schema_depend` for EVE_REDIS_MAXLEN is the same words).
redis_output_off() {
	case "${1,,}" in
	"" | no | off | none | false) return 0 ;;
	esac
	return 1
}

# schema_effective <key> - what an empty value of an optional key is on this
# host, in a few words, for the prompts of the menu, `settings list --json` and
# the Settings screen of the panel (v0.50.0: they showed <empty> or "(empty)").
# It is the value in effect, not a description of the empty string: the
# interfaces ntopng really watches, the version that is installed now, the rule
# sources that are used. Prints nothing for a key that has no such value.
schema_effective() {
	local key="$1" v="" ifaces="" sources=""
	# the layered config of an install run, else the saved file (the verbs)
	ifaces="${CONF[IFACES]:-}"
	sources="${CONF[RULES_SOURCES]:-}"
	if declare -F conf_get >/dev/null; then
		[[ -n "$ifaces" ]] || ifaces=$(conf_get IFACES "" 2>/dev/null || true)
		[[ -n "$sources" ]] || sources=$(conf_get RULES_SOURCES "" 2>/dev/null || true)
	fi
	case "$key" in
	BPF_FILTER) echo "none: all the traffic is analysed" ;;
	CAPTURE_CPUS) echo "none: the system decides where the threads run" ;;
	NTOPNG_IFACES) echo "same as IFACES (${ifaces:-auto})" ;;
	SURICATA_VERSION)
		declare -F suricata_installed_version >/dev/null && v=$(suricata_installed_version 2>/dev/null || true)
		echo "latest stable release${v:+ (installed: $v)}"
		;;
	NDPI_VERSION) echo "latest tested release (the one the plugin is built with)" ;;
	NTOPNG_VERSION | EVEBOX_VERSION)
		local pkg="${key%_VERSION}"
		declare -F pkg_installed_version >/dev/null && v=$(pkg_installed_version "${pkg,,}" 2>/dev/null || true)
		echo "latest available${v:+ (installed: $v)}"
		;;
	EVE_REDIS) echo "off: the events go to eve.json only" ;;
	EVE_REDIS_MAXLEN) echo "100000 events; the stream is trimmed to about this length" ;;
	EVE_MAX_SIZE_MB) echo "100 MB, used only when EVE_ROTATE=size" ;;
	RULES_URLS) echo "none: only the rule sources ${sources:-et/open} are used" ;;
	esac
}

# schema_empty_meaning <key> - what an empty value of an optional key does, for
# the prompts of the menu (R193: they showed <empty> and nothing else).
# Prints nothing for a key whose empty value needs no explanation.
# SCHEMA_SINCE_TABLE - the release that brought each key added after 0.51.
# `dpistack update-keys` offers a key again to an owner who has not reviewed
# the settings since before that release (state settings.reviewed), unless the
# saved value is one the owner chose (it differs from the default). Keys of
# earlier releases are not here: they are found by being missing or empty.
# One line per release: "version: KEY KEY ...". Add the keys of a release when
# it is cut.
SCHEMA_SINCE_TABLE="
0.140.0: AI_ENABLE
0.139.0: BEHAVIOUR_DEVICE_DAYS BEHAVIOUR_COUNTRY_DAYS BEHAVIOUR_SCAN_HOSTS BEHAVIOUR_SCAN_MIN BEHAVIOUR_DNS_LENGTH BEHAVIOUR_DNS_COUNT BEHAVIOUR_DNS_MIN BEHAVIOUR_UPLOAD_MB BEHAVIOUR_UPLOAD_MIN BEHAVIOUR_BEACON_COUNT BEHAVIOUR_BEACON_JITTER_PCT BEHAVIOUR_BEACON_MIN BEHAVIOUR_TLS_MIN
0.138.0: PCAP_MODE PCAP_RING_SIZE PCAP_RING_FILES
0.137.0: NET_SEGMENTS SNMP_CREDENTIALS
0.52.0: ALERT_WEBHOOK_FORMAT ALERT_SYSLOG_TARGET ALERT_SYSLOG_PROTO DETECT_NOTIFY DETECT_NOTIFY_SEVERITY DETECT_NOTIFY_CHANNELS DETECT_NOTIFY_MAX_PER_HOUR DETECT_NOTIFY_DEDUP_MIN
0.54.0: CAPTURE_THREADS CAPTURE_TPACKET CAPTURE_RING_SIZE CAPTURE_BLOCK_SIZE CAPTURE_CPUS NIC_OFFLOADS_OFF FLOW_MEMCAP STREAM_MEMCAP STREAM_REASSEMBLY_MEMCAP
0.55.0: PCAP_MAX_MB
0.56.0: HISTORY_ENABLE HISTORY_DAYS DEVICE_NEW_NOTIFY
0.57.0: ALERT_INDEX ALERT_INDEX_DAYS
0.59.0: BACKUP_SCHEDULE BACKUP_KEEP BACKUP_DIR BACKUP_AGE_RECIPIENT
0.60.0: PANEL_TLS PANEL_CERT PANEL_KEY
0.62.0: CADDY_DOMAIN
0.64.0: PANEL_2FA_REQUIRED
0.68.0: PANEL_2FA_GRACE_DAYS
0.113.0: CAPTURE_TOPOLOGY
0.132.0: TEST_SCHEDULE TEST_KNOWN_ALERT
0.130.0: ALERT_ROUTES ALERT_MESSAGE ALERT_QUIET_HOURS EVE_ALERT_PAYLOAD
0.115.0: CAPTURE_TUNNEL_TYPE CAPTURE_TUNNEL_LOCAL CAPTURE_TUNNEL_REMOTE CAPTURE_TUNNEL_KEY
"

# schema_since <key> - the release that brought the key, or nothing.
schema_since() {
	local line
	while IFS= read -r line; do
		[[ -n "$line" ]] || continue
		[[ " ${line#*:} " == *" $1 "* ]] && {
			echo "${line%%:*}"
			return 0
		}
	done <<<"$SCHEMA_SINCE_TABLE"
	return 0
}

# schema_version_lt <a> <b> - a is an older release than b.
schema_version_lt() {
	[[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]]
}

schema_empty_meaning() {
	case "$1" in
	BPF_FILTER) echo "no filter: Suricata analyzes all the traffic it sees" ;;
	CAPTURE_CPUS) echo "no pinning: the system decides which CPU runs each thread" ;;
	NTOPNG_IFACES) echo "ntopng watches the same interfaces as Suricata (IFACES)" ;;
	SURICATA_VERSION) echo "the newest tested release of the stable series" ;;
	NDPI_VERSION) echo "the nDPI release the Suricata plugin is built with" ;;
	NTOPNG_VERSION) echo "the latest version of the package or image" ;;
	EVEBOX_VERSION) echo "the latest version of the package or image" ;;
	EVE_REDIS) echo "no Redis output: events go to eve.json only (yes = Redis of this host, key suricata)" ;;
	EVE_MAX_SIZE_MB) echo "100 MB; it is used only when EVE_ROTATE=size" ;;
	RULES_URLS) echo "only the sources of RULES_SOURCES are used" ;;
	esac
}
