// The pure part of the settings screen: grouping, labels, hints and the
// computation of what changed. No DOM here, so node --test can run it.

import { quantity } from "./flow-store.js";

export const GROUPS = [
  ["capture", "Traffic capture"],
  ["components", "Components and installation"],
  ["eve", "Events and storage"],
  ["rules", "Rules"],
  ["access", "Access and ports"],
  ["metrics", "Metrics"],
  ["watch", "Watch and alerts"],
  ["tests", "Test checks"],
];

// About and updates is not a group of keys: it shows the build and the state of the update.
export const ABOUT_ID = "about";
export const ABOUT_TITLE = "About and updates";

// What each key does, in a sentence. A key without a line shows its name only.
export const HINTS = {
  SURICATA_RUNTIME: "Where Suricata runs: on the host or in a Docker container.",
  SURICATA_ENABLE: "Install and run Suricata (the IDS/IPS engine).",
  RULES_ENABLE: "Install the rules and their automatic update (needs Suricata).",
  EVEBOX_ENABLE: "Install EveBox, the alert viewer.",
  NTOPNG_ENABLE: "Install ntopng, the traffic monitor, with its Redis.",
  PANEL_ENABLE: "Install this control panel.",
  EVEBOX_RUNTIME: "Where EveBox runs: on the host or in a Docker container.",
  NTOPNG_RUNTIME: "Where ntopng runs: on the host or in a Docker container.",
  SURICATA_SOURCE: "Where Suricata comes from: the distribution package, the OISF package or a build from source.",
  SURICATA_VERSION: "Pinned Suricata version. Empty: the latest stable.",
  NDPI_ENABLE: "Application detection with nDPI in Suricata.",
  NDPI_SOURCE: "nDPI from a package or built from source.",
  NDPI_VERSION: "Pinned nDPI version. Empty: the latest stable.",
  NTOPNG_VERSION: "Pinned ntopng version.",
  EVEBOX_VERSION: "Pinned EveBox version.",
  PIN_VERSIONS: "Pin the installed versions so a system update does not change them.",
  SURICATA_MODE: "ids only watches, ips can block. Switching is best done on the Components screen.",
  IFACES: "Interfaces Suricata captures from, comma separated.",
  CAPTURE_TOPOLOGY: "Local captures on IFACES. Gateway forwards IPv4 and IPv6 from one LAN interface to a separate default uplink. Confirm the gateway in Components within 120 seconds. Bridge joins two dedicated ports listed in IFACES. Start with native IDS. Bridge IPS requires nft and NFQUEUE. Tunnel receives a remote mirror in IDS mode.",
  CAPTURE_TUNNEL_TYPE: "Tunnel receives mirrored traffic on the sensor. Choose gre for IP packets, or gretap, erspan or vxlan for Ethernet frames.",
  CAPTURE_TUNNEL_LOCAL: "IPv4 address of the receiving sensor. Required for tunnel capture.",
  CAPTURE_TUNNEL_REMOTE: "IPv4 address of the device sending the mirror. Required for tunnel capture.",
  CAPTURE_TUNNEL_KEY: "Numeric tunnel identifier shared by both ends. Maximum 1023 for ERSPAN, 16777215 for VXLAN and 4294967295 for GRE or GRETAP.",
  BPF_FILTER: "BPF filter: which traffic to skip or to analyze. Examples: not port 22, host 10.0.0.5, net 192.168.0.0/16 and not port 53. Empty: all the traffic.",
  CAPTURE_THREADS: "Capture threads per interface: auto (one per receive queue) or a number. Raise it when the drop rate is high and CPUs are idle.",
  CAPTURE_TPACKET: "AF_PACKET ring version: auto (Suricata decides), v2 or v3. v3 is faster on busy links; IPS over AF_PACKET needs v2.",
  CAPTURE_RING_SIZE: "Frames in the capture ring of each thread. 0: Suricata default. Raise it (for example 8192) when packets are dropped in bursts.",
  CAPTURE_BLOCK_SIZE: "Block size of the v3 ring in bytes. 0: Suricata default; otherwise a multiple of 4096 from 32768.",
  CAPTURE_CPUS: "CPUs for the detection worker threads, for example 2-5,8. Empty: the system decides.",
  NIC_OFFLOADS_OFF: "Switch off GRO, LRO, GSO and TSO on the capture interfaces before each start of Suricata. They merge packets and hurt reassembly and detection. Needs the native runtime.",
  PCAP_MODE: "Capture packets in a private ring. Off by default. Alerts keeps packets from the alert onward. All includes earlier packets and may store sensitive data.",
  PCAP_RING_SIZE: "Limit per packet file, from 4 MiB to 1 GiB. Multiply by the file count to plan disk space.",
  PCAP_RING_FILES: "Keep 2 to 256 packet files. Older files rotate out as the ring fills.",
  PCAP_MAX_MB: "Largest capture file, in megabytes, that dpistack pcap analyze accepts.",
  FLOW_MEMCAP: "Memory for the flow table, for example 512mb or 1gb. Raise it when stats show flow memcap hits.",
  STREAM_MEMCAP: "Memory for TCP stream tracking, for example 256mb. Raise it when stats show stream memcap hits.",
  STREAM_REASSEMBLY_MEMCAP: "Memory for TCP stream reassembly, for example 512mb. Raise it when stats show reassembly memcap hits.",
  NET_SEGMENTS: "Enter named networks separated by commas, such as Office=10.0.0.0/24,Lab=10.1.0.0/16.",
  SNMP_CREDENTIALS: "Managed in Network under Devices. Credentials are write only.",
  HOME_NET: "Enter networks separated by commas, such as 10.1.0.0/16. The auto setting uses 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16.",
  IPS_METHOD: "How IPS gets packets: the NFQUEUE queue or AF_PACKET.",
  IPS_NFQ_CHAINS: "iptables chains that send packets to the queue.",
  NTOPNG_IFACES: "ntopng interfaces. Empty: the same as Suricata's.",
  EVE_FILE: "Write events to eve.json (needed by the panel and the watchdog).",
  EVE_TYPES: "Which event types to write to eve.json.",
  EVE_SYSLOG: "Duplicate events to syslog (facility local5).",
  EVE_REDIS_MAXLEN: "How many events the Redis stream keeps (EVE_REDIS). Redis trims it to about this length, so a stream that nobody reads cannot fill the memory. 100000 by default.",
  EVE_REDIS: "Send the events to Redis as well: yes (Redis of this host), or host[:port][/key], for example 127.0.0.1:6379/suricata. Empty or no: eve.json only. Needs a Suricata built with Redis support (a source build has it).",
  EVE_ROTATE: "How to rotate eve.json: daily, weekly or by size.",
  AI_ENABLE: "Allow AI clients over HTTPS with dedicated tokens. Enabled by default. Turn off to hide AI and disable its endpoints. No provider is contacted.",
  FLOW_STORE_DAYS: "How long to keep flows and events. Recommended 30 days. Use 12h, 7d or 6 weeks to adjust disk use. Older records disappear from search and tables.",
  BEHAVIOUR_DEVICE_DAYS: "Days of local device history to compare. Set to 0 to disable new device alerts.",
  BEHAVIOUR_COUNTRY_DAYS: "Days of destination country history per local host. Requires GeoIP. Set to 0 to disable.",
  BEHAVIOUR_SCAN_HOSTS: "Distinct destinations contacted by one host in the scan window. Set to 0 to disable.",
  BEHAVIOUR_SCAN_MIN: "Minutes to count distinct scan destinations.",
  BEHAVIOUR_DNS_LENGTH: "Minimum DNS query name length in bytes for the tunnelling hint.",
  BEHAVIOUR_DNS_COUNT: "Long DNS queries from one host in the DNS window. Set to 0 to disable.",
  BEHAVIOUR_DNS_MIN: "Minutes to count long DNS queries.",
  BEHAVIOUR_UPLOAD_MB: "Megabytes sent by a local host to one external address. Set to 0 to disable.",
  BEHAVIOUR_UPLOAD_MIN: "Minutes to total outbound bytes for a large upload.",
  BEHAVIOUR_BEACON_COUNT: "Regular connections to the same external service. At least three are needed. Set to 0 to disable.",
  BEHAVIOUR_BEACON_JITTER_PCT: "Maximum deviation of each connection interval from the mean in percent.",
  BEHAVIOUR_BEACON_MIN: "Minutes to look for regular connections.",
  BEHAVIOUR_TLS_MIN: "Report older negotiated TLS versions. Select off to disable.",
  FLOW_STORE_MAX: "Disk budget for event history. Recommended 10 GB. The oldest days are removed first. Examples include 500 MB, 10 GB, 2 TB and 4 GiB.",
  EVE_KEEP: "How many rotated files to keep.",
  EVE_MAX_SIZE_MB: "File size in MB that triggers rotation (the size mode). 100 by default.",
  STATS_INTERVAL_SEC: "How often Suricata writes statistics (seconds).",
  RULES_SOURCES: "Rule sources for the rules updater, space separated.",
  RULES_URLS: "Your own rule set addresses, space separated. Empty: only the rule sources above are used.",
  RULES_GROUPS: "Enabled rule groups, comma separated.",
  RULES_UPDATE: "Update the rules on a schedule.",
  RULES_UPDATE_CALENDAR: "When to update: daily, weekly or a systemd expression.",
  EXCEPTIONS_DEFAULT_DAYS: "Days a new exception lasts when none is given; 0 means it never expires.",
  EVEBOX_DB: "Where EveBox stores events.",
  EVEBOX_ES_URL: "Elasticsearch address for the elasticsearch mode.",
  EVEBOX_PORT: "EveBox port.",
  EVEBOX_RETENTION_DAYS: "How many days EveBox keeps events (0: no limit).",
  ACCESS_MODE: "Who can open the panels: localhost, the local network, or through a reverse proxy: nginx (you choose the certificate, NGINX_TLS) or caddy (its own service, which makes and renews the certificate by itself).",
  CADDY_DOMAIN: "With ACCESS_MODE=caddy: a domain name that points at this host, for a public certificate that Caddy gets and renews (ports 80 and 443 must reach the host). Empty: Caddy's own local CA signs the certificate and the browser trusts its root once (dpistack tls show).",
  BIND_ADDR: "Address the web services listen on: auto (127.0.0.1, or every address in lan mode) or one IPv4 address of this host, for example 192.168.1.156. An address that is not loopback opens the panels to LAN_CIDR.",
  LAN_CIDR: "The network allowed in lan mode, or auto; several networks may be given separated by commas (auto stands for the network of the default route), for example auto,172.18.0.0/16.",
  PANEL_PORT: "Port of this panel.",
  NTOPNG_PORT: "ntopng port.",
  PANEL_RUNTIME: "Where the panel runs: as a service on the host or as a Docker container (host commands go through nsenter).",
  PANEL_SOURCE: "How to get the panel program: build it, take a ready one or choose automatically.",
  NGINX_MANAGE: "How to manage nginx: replace the configuration or only drop in a fragment.",
  NGINX_TLS: "The certificate nginx serves, which is always TLS: selfsigned (made and renewed here) or existing (NGINX_CERT and NGINX_KEY, from Cloudflare, Certbot or another authority; dpistack tls import).",
  NGINX_CERT: "Path to the certificate for the existing mode.",
  NGINX_KEY: "Path to the key for the existing mode.",
  FIREWALL_MANAGE: "Open the needed ports in the firewall by itself.",
  METRICS_EXPORT: "Serve the panel metrics at /metrics with a token.",
  METRICS_BACKEND: "Metrics storage: none, VictoriaMetrics or Prometheus.",
  METRICS_BACKEND_RUNTIME: "Metrics storage on the host or in Docker.",
  METRICS_BACKEND_PORT: "Metrics storage port.",
  METRICS_RETENTION: "How long to keep metrics, for example 30d.",
  NODE_EXPORTER_ENABLE: "Install node_exporter (CPU, memory, disk and network of the host); the metrics storage scrapes it.",
  NODE_EXPORTER_RUNTIME: "Where node_exporter runs: on the host or in a Docker container.",
  NODE_EXPORTER_PORT: "node_exporter port.",
  GRAFANA_ENABLE: "Install Grafana for dashboards; the metrics storage becomes its default data source.",
  GRAFANA_RUNTIME: "Where Grafana runs: on the host or in a Docker container.",
  GRAFANA_PORT: "Grafana port. The first login is admin/admin and Grafana asks for a new password.",
  WATCH_ENABLE: "Background watch over the components.",
  WATCH_INTERVAL_SEC: "How often the watchdog checks the state (seconds).",
  WATCH_EVE_STALE_SEC: "After how many seconds of silence eve.json counts as stuck.",
  WATCH_DROP_WARN_PCT: "Percent of dropped packets for a warning.",
  WATCH_DROP_CRIT_PCT: "Percent of dropped packets for an alarm.",
  WATCH_DISK_WARN_PCT: "Free disk space (%) for a warning.",
  WATCH_DISK_CRIT_PCT: "Free disk space (%) for an alarm.",
  WATCH_RULES_WARN_DAYS: "Age of the rules (days) for a warning.",
  WATCH_RULES_CRIT_DAYS: "Age of the rules (days) for an alarm.",
  WATCH_REPEAT_MIN: "After how many minutes to repeat the same alert.",
  WATCH_AUTORESTART: "Restart a failed component automatically (at most three times an hour).",
  ALERT_ROUTES: "Notification routes as pairs of events and channels separated by commas. Example crit:log,warn:mail. The panel always receives alerts.",
  ALERT_QUIET_HOURS: "Quiet hours in local time, for example 22:00-07:00. Only critical and severity 1 messages pass. Leave empty to disable.",
  ALERT_MESSAGE: "Send a short message or include event details.",
  EVE_ALERT_PAYLOAD: "Write printable payloads to alert records. They can contain private data.",
  ALERT_CHANNELS: "Legacy channels used during migration. Manage current routes under Alerts, Notifications.",
  ALERT_TG_CHAT_ID: "Telegram chat for alerts.",
  ALERT_MAIL_TO: "Mail recipients, comma separated.",
  ALERT_MAIL_FROM: "Sender address.",
  ALERT_WEBHOOK_FORMAT: "Body of the webhook message: json (own shape), slack, discord or ntfy.",
  ALERT_SYSLOG_TARGET: "Syslog server for the syslog channel: host, host:port or [ipv6]:port (port 514 by default).",
  ALERT_SYSLOG_PROTO: "Transport to the syslog server: udp or tcp.",
  DETECT_NOTIFY: "Send Suricata detections (alerts) to the delivery channels, not only the health of the stack.",
  DETECT_NOTIFY_SEVERITY: "Legacy severity used during migration to ALERT_ROUTES.",
  DETECT_NOTIFY_CHANNELS: "Legacy detection channels used during migration to ALERT_ROUTES.",
  DETECT_NOTIFY_MAX_PER_HOUR: "Most detection messages in an hour. The rest are counted and one summary is sent.",
  DETECT_NOTIFY_DEDUP_MIN: "The same signature between the same two addresses is sent once in this many minutes (0: every alert).",
  GEOIP: "Show the country, city and network of an address, from a database kept on this host; no address is sent anywhere. The database is downloaded and renewed by the command dpistack geoip update.",
  GEOIP_COUNTRY_SOURCE: "Where the country database comes from: dbip is the free Lite database (licence CC BY 4.0), open is IPtoASN (public domain, renewed daily), maxmind is GeoLite2 and needs a licence key, custom is the address you give below, off shows no country.",
  GEOIP_CITY_SOURCE: "Where the city database comes from: dbip is the free Lite database (licence CC BY 4.0), maxmind is GeoLite2 and needs a licence key, custom is the address you give below, off shows no city.",
  GEOIP_ASN_SOURCE: "Where the network (autonomous system) database comes from: dbip is the free Lite database (licence CC BY 4.0), open is IPtoASN (public domain, renewed daily), maxmind is GeoLite2 and needs a licence key, custom is the address you give below, off shows no network.",
  GEOIP_CUSTOM_URLS: "A database of your own for every kind whose source is custom, as kind=https address pairs separated by commas, for example country=https://example.org/country.mmdb.gz. A plain .mmdb file, a .mmdb.gz file or a .tar.gz archive with one .mmdb file in it.",
  GEOIP_UPDATE: "Renew the databases by themselves on a timer, and fetch them at once when they are missing. Off leaves updating to the command dpistack geoip update.",
  GEOIP_UPDATE_CALENDAR: "When the timer renews the databases, in the systemd calendar form: weekly, daily or a date such as Mon 03:00. A random delay of up to an hour is added.",
  GEOIP_SHOW: "What the panel shows beside a remote address when a user has not chosen for themselves: full is country, city and the owner of the network, country, owner, or off for nothing. Each user can change it for themselves.",
  GEOIP_DIR: "Where the database files are kept; auto is /var/lib/dpistack/geoip.",
  GEOIP_MAXMIND_KEY: "The MaxMind licence key, only for the maxmind provider. It is kept in secrets.conf and never shown.",
  ALERT_INDEX: "Keep one entry per Suricata rule, so an old alert nobody has looked at stays in the Alert Center even when eve.json has moved on.",
  ALERT_INDEX_DAYS: "How many days an entry stays after the last alert of its rule.",
  HISTORY_ENABLE: "Keep a daily summary of traffic, applications, devices and alerts, for dpistack report and dpistack devices.",
  HISTORY_DAYS: "How many days of daily summaries to keep.",
  DEVICE_NEW_NOTIFY: "Send a message when an address of a private range shows up that was never seen before. Needs HISTORY_ENABLE=yes.",
  PANEL_TLS: "The certificate of the panel, which always serves HTTPS: selfsigned (made and renewed here, fingerprint in dpistack tls show) or existing (a certificate from Cloudflare, Certbot or another authority: PANEL_CERT and PANEL_KEY, or dpistack tls import). Behind nginx the certificate is NGINX_TLS.",
  PANEL_CERT: "Path of the PEM certificate the panel serves when PANEL_TLS=existing. The user dpistack must be able to read it; it is read again when the file changes.",
  PANEL_KEY: "Path of the PEM private key of PANEL_CERT.",
  PANEL_2FA_REQUIRED: "Require a second factor (an authenticator app code) for panel accounts: yes for every account, privileged only for the accounts that may change the system (any permission beyond viewing, acknowledging events, running tests and reading the audit log), no for none. An account it covers is asked to set one up right after its password and gets no session until it has; it cannot be turned off by the person, only reset by a manager or by root on the host. API tokens of such an account stop working while it has no second factor, and a new one lives at most 90 days.",
  PANEL_2FA_GRACE_DAYS: "A grace period for PANEL_2FA_REQUIRED, in days after an account is created: until then an account that has no second factor yet signs in with its password alone and is asked to set one up in Account; after it, it must. 0 is no grace period, so the requirement applies from the first sign in. An account without a creation date has no grace. It changes nothing while PANEL_2FA_REQUIRED is no.",
  BACKUP_SCHEDULE: "When to make a backup of the configuration: off, or a systemd calendar such as daily, weekly or Mon *-*-* 03:00:00.",
  BACKUP_KEEP: "How many scheduled backups to keep; older ones are deleted.",
  BACKUP_DIR: "Where scheduled backups go. It is outside the state directory, so uninstall leaves it.",
  BACKUP_AGE_RECIPIENT: "Public key of an age identity (age1...). When set, scheduled backups are encrypted to it and this host cannot read them back.",
  TEST_SCHEDULE: "Daily checks at HH:MM on the sensor clock, or off.",
  TEST_KNOWN_ALERT: "Allow the live alert check to contact http://testmynids.org/uid/index.html.",
  TEST_HTTPS_URL: "Address for the HTTPS check on the Tests screen.",
  TEST_BT_LIVE: "Also replay the BitTorrent file out of the capture interface and look for an alert in the live log. Adds one small test rule (sid 9000100) to Suricata.",
  TEST_ON_INSTALL: "Run the checks after installation.",
  ALERT_TG_TOKEN: "Telegram bot token. Stored apart from the main configuration.",
  ALERT_SMTP_URL: "SMTP address, for example smtps://user:pass@host:465. Stored apart.",
  ALERT_WEBHOOK_URL: "Address of the webhook (Slack, Discord, ntfy topic or your own). It is the credential, so it is stored apart.",
  METRICS_TOKEN: "Access token for /metrics. Stored apart.",
};

// groupSettings -> [{id, title, items}] in the order of GROUPS. Advanced keys
// are left out unless asked for; a group that ends up empty is left out too.
export function groupSettings(keys, showAdvanced) {
  const out = [];
  for (const [id, title] of GROUPS) {
    const items = keys.filter((k) => k.group === id && (showAdvanced || k.level === "basic"));
    if (items.length) out.push({ id, title, items });
  }
  return out;
}

// changedValues -> {KEY: value} of the non-secret keys whose edited value
// differs from the saved one.
export function changedValues(keys, edits) {
  const out = {};
  for (const k of keys) {
    if (k.secret) continue;
    if (!(k.key in edits)) continue;
    if (edits[k.key] !== k.value) out[k.key] = edits[k.key];
  }
  return out;
}

// localProblem -> a sentence for a value that cannot be right, or "". The
// server decides in the end; this only saves a round trip for the obvious.
export function localProblem(k, value) {
  if (k.type === "duration" && !quantity(k.type, value)) return "Use whole hours, days or weeks, for example 12h or 30 days.";
  if (k.key === "BEHAVIOUR_BEACON_COUNT" && /^0*[12]$/.test(value)) return "Use zero or at least three connections.";
  if (k.key === "PCAP_RING_SIZE") {
    const bytes = quantity("size", value);
    if (!bytes || bytes < 4194304n || bytes > 1073741824n) return "Use 4 MiB to 1 GiB per file.";
  }
  if (k.type === "size" && !quantity(k.type, value)) return "Use a whole size, for example 500 MB, 10 GB, 2 TB or 4 GiB.";
  if (k.type === "int") {
    if (value === "") return k.default === "" ? "" : "a number is required";
    if (!/^[0-9]+$/.test(value)) return "an integer is required";
    const n = Number(value);
    if (k.min !== null && n < k.min) return `not less than ${k.min}`;
    if (k.max !== null && n > k.max) return `not more than ${k.max}`;
  }
  if (k.type === "enum" && !k.options.includes(value)) return "value is not in the list";
  if (k.type === "free" && value.length > 1024) return "value is too long";
  if (/[\r\n]/.test(value)) return "no line breaks";
  return "";
}

export const ACCESS_KEYS = ["ACCESS_MODE"];

// needsAccessConfirm: widening who can reach the panels is confirmed by the
// person, never implied.
export function needsAccessConfirm(changed, keys) {
  const k = keys.find((x) => x.key === "ACCESS_MODE");
  return Boolean(k && "ACCESS_MODE" in changed && changed.ACCESS_MODE !== "localhost");
}

// ---- Settings v2: search, when a key applies, the staged change,
// profiles. Pure functions again: the screen only draws what they return.

const lower = (s) => String(s || "").toLowerCase();

// searchKeys finds keys by name, hint or group title. Advanced keys are left
// out unless asked for, and their number is reported so the screen can say so.
export function searchKeys(keys, query, showAdvanced) {
  const q = lower(query).trim();
  if (!q) return { items: [], hiddenAdvanced: 0 };
  const title = Object.fromEntries(GROUPS);
  const hit = (k) => lower(k.key).includes(q) || lower(HINTS[k.key]).includes(q) || lower(title[k.group]).includes(q);
  const all = keys.filter(hit);
  const items = all.filter((k) => showAdvanced || k.level === "basic");
  return { items, hiddenAdvanced: all.length - items.length };
}

// categories lists the groups for the left column: how many keys each shows,
// and how many of them have an unsaved edit.
export function categories(keys, showAdvanced, edits) {
  const changed = changedValues(keys, edits);
  return GROUPS.map(([id, title]) => {
    const items = keys.filter((k) => k.group === id && (showAdvanced || k.level === "basic"));
    // What the level keeps out of sight: a category with only advanced
    // settings is still listed, or it could not be found without the switch.
    const advanced = showAdvanced ? 0 : keys.filter((k) => k.group === id && k.level !== "basic").length;
    return { id, title, count: items.length, changed: items.filter((k) => k.key in changed).length, advanced };
  }).filter((c) => c.count > 0 || c.advanced > 0);
}

// applies tells whether a key means anything with the values as they are now.
// valueOf(key) gives the saved or the edited value. The rules come from the
// schema (`depends`), the same as those of the guided setup.
export function applies(k, valueOf) {
  for (const c of k.depends || []) {
    const v = valueOf(c.key);
    if (c.op === "=" && !c.values.includes(v)) return false;
    if (c.op === "!=" && c.values.includes(v)) return false;
    if (c.op === "~" && !String(v).split(",").includes(c.values[0])) return false;
  }
  return true;
}

// dependencyText says it in words: "Used when ACCESS_MODE is lan".
export function dependencyText(k) {
  const parts = (k.depends || []).map((c) => {
    if (c.op === "=") return `${c.key} is ${c.values.join(" or ")}`;
    if (c.op === "!=") return `${c.key} is not ${c.values.join(" or ")}`;
    return `${c.key} has ${c.values[0]}`;
  });
  return parts.length ? `Used when ${parts.join(" and ")}` : "";
}

// shown is a value for people: an empty one is the value in effect when the
// key has one ("none: all the traffic is analysed", "same as IFACES (eth0)"),
// and "not set" otherwise, never "(empty)".
// pendingKeys are the settings that an update brought or that were left
// empty (the "pending" field of the settings list): new first, then empty.
export function pendingKeys(keys) {
  const rank = { new: 0, invalid: 1, empty: 2, review: 3 };
  return (keys || []).filter((k) => k.pending in rank).sort((a, b) => rank[a.pending] - rank[b.pending] || a.key.localeCompare(b.key));
}

export function pendingLabel(kind) {
  return { new: "New", empty: "Empty", invalid: "Invalid", review: "Review" }[kind] || "";
}

// pendingHelp is the sentence for the tooltip of a mark.
export function pendingHelp(kind) {
  return (
    {
      new: "New in this version: it uses its default until you choose",
      empty: "Empty, and the program needs a value: it uses the default until you choose",
      invalid: "The saved value is not valid: choose a valid one",
      review: "A feature added since you last reviewed the settings, still at its default",
    }[kind] || ""
  );
}

export const shown = (v, effective = "") => (v === "" ? effective || "not set" : v);

// diffRows is the staged change: every edited non secret key as old to new,
// with its weight and what it touches.
export function diffRows(keys, edits) {
  const changed = changedValues(keys, edits);
  return keys
    .filter((k) => k.key in changed)
    .map((k) => ({ key: k.key, from: k.value, to: changed[k.key], weight: k.weight, touches: k.touches || [] }));
}

// The screens a group of settings shows its effect on, as links in the details
// column. One list per group: the schema has no list per key.
export const SHOWN_ON = {
  capture: ["traffic", "network"],
  components: ["components"],
  eve: ["events", "logs"],
  rules: ["rules", "exceptions"],
  access: ["security", "account"],
  metrics: ["metrics"],
  watch: ["alerts"],
  tests: ["tests"],
};
// The label of each screen is the one of its button in the menu.
export const VIEW_LABELS = {
  traffic: "Traffic",
  network: "Network",
  components: "Components",
  events: "Events",
  logs: "Logs",
  rules: "Rules",
  exceptions: "Exceptions",
  security: "Security",
  account: "Account",
  metrics: "Metrics",
  alerts: "Alerts",
  tests: "Tests",
};
export const shownOn = (k) => (k.key?.startsWith("FLOW_STORE_") ? ["events", "traffic"] : SHOWN_ON[k.group] || []).map((id) => [id, VIEW_LABELS[id]]);

// differs says whether a value is set to something other than the default: an
// empty value is "not set" and reads as the default.
export const differs = (k, value) => !k.secret && value !== "" && value !== k.default;

// What a change does, as chips on a key and on the staged change. A light
// change that touches nothing takes effect at once; one that touches Suricata
// or the panel says so; any other touched component restarts; a heavy one is a
// reinstall or a rebuild. The words are the ones of the design (18.107).
export const IMPACT = {
  instant: ["instant", "Takes effect without restarting anything."],
  components: ["restart components", "The components it touches restart. See Details for which."],
  suricata: ["restart suricata", "Suricata restarts and loads the rules again."],
  panel: ["restart panel", "This panel restarts for a moment and the page reloads."],
  rebuild: ["rebuild", "A heavy change: it starts a reinstall or a rebuild of a component."],
};

// impact lists the chip ids of one key or one row of the staged change
// (anything with `weight` and `touches`), in a fixed order.
export function impact(k) {
  const touches = k.touches || [];
  if (k.weight === "heavy") return ["rebuild", ...(touches.includes("this panel") ? ["panel"] : [])];
  if (!touches.length) return ["instant"];
  const ids = [];
  if (touches.includes("Suricata")) ids.push("suricata");
  if (touches.includes("this panel")) ids.push("panel");
  if (touches.some((t) => t !== "Suricata" && t !== "this panel")) ids.push("components");
  return ids;
}

// widest says whether a LAN_CIDR value (one range or several, comma separated)
// holds a range wider than a /16.
function wide(cidr) {
  return String(cidr || "")
    .split(",")
    .map((s) => s.trim())
    .some((s) => {
      const m = /^\d+\.\d+\.\d+\.\d+\/(\d+)$/.exec(s);
      return m && Number(m[1]) < 16;
    });
}

// risky is the small table of values that open the panel wider than a careful
// set up would, judged on the values as they would be after the staged change.
// A value left empty is read as its default.
export function risky(keys, edits) {
  const byName = new Map(keys.map((k) => [k.key, k]));
  const val = (name) => {
    const k = byName.get(name);
    if (!k) return "";
    const v = name in edits ? edits[name] : k.value;
    return v === "" ? k.default : v;
  };
  const out = [];
  const mode = val("ACCESS_MODE");
  if (mode && mode !== "localhost") {
    if (val("PANEL_2FA_REQUIRED") === "no") out.push({ key: "PANEL_2FA_REQUIRED", text: "The panel is reachable from the network and a second factor is not required." });
    if (wide(val("LAN_CIDR"))) out.push({ key: "LAN_CIDR", text: "LAN_CIDR allows a very wide range of addresses." });
  }
  return out;
}

// health is what the strip above Settings counts: the settings, those that
// differ from the default, those staged, the components the staged change
// touches, and the risky values.
export function health(keys, edits) {
  const rows = diffRows(keys, edits);
  return {
    total: keys.length,
    changed: keys.filter((k) => !k.secret && k.value !== "" && k.value !== k.default).length,
    staged: rows.length,
    touches: stageSummary(rows).touches,
    risky: risky(keys, edits),
  };
}

// stageSummary: the weight of the whole change and the components it touches.
export function stageSummary(rows) {
  const touches = [...new Set(rows.flatMap((r) => r.touches))].sort();
  return { weight: rows.some((r) => r.weight === "heavy") ? "heavy" : "light", touches, count: rows.length };
}

export function stageText(sum) {
  if (!sum.count) return "No changes are staged.";
  const what = sum.touches.length ? ` It touches ${sum.touches.join(", ")}.` : "";
  const how = sum.weight === "heavy" ? "A heavy change: it starts a reinstall or a rebuild." : "A light change: files are written again and the components restart.";
  return how + what;
}

// stageSig identifies the staged values, so a passed check belongs to exactly
// these and an edit afterwards takes the Apply button away again.
export function stageSig(values) {
  return JSON.stringify(Object.keys(values).sort().map((k) => [k, values[k]]));
}

// profileAll is every non secret key with the value it has on the screen now.
export function profileAll(keys, edits) {
  const out = {};
  for (const k of keys) if (!k.secret) out[k.key] = k.key in edits ? edits[k.key] : k.value;
  return out;
}

export const PROFILE_NAME_RE = /^[a-z0-9][a-z0-9_-]{0,31}$/;

// loadProfile turns a saved profile into edits: only the keys whose value
// differs from the saved config become changes; keys this version does not
// know, or that are secrets, are reported and left out.
export function loadProfile(keys, profileKeys) {
  const byKey = new Map(keys.map((k) => [k.key, k]));
  const edits = {};
  const skipped = [];
  for (const [key, value] of Object.entries(profileKeys || {})) {
    const k = byKey.get(key);
    if (!k || k.secret) {
      skipped.push(key);
      continue;
    }
    if (value !== k.value) edits[key] = value;
  }
  return { edits, skipped };
}
