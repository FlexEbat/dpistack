// Stage changes in Settings. Its normal validation, diff and confirmation
// still run before anything reaches the sensor.
const types = "alert,flow,dns,tls,http,stats,anomaly,arp,dcerpc,dhcp,files,ftp,http2,ike,krb5,ldap,metadata,mqtt,netflow,nfs,pgsql,quic,rdp,rfb,sip,smb,smtp,snmp,ssh,tftp";
const groups = "emerging-p2p,emerging-policy,app-layer-events,bittorrent-events,decoder-events,dhcp-events,dnp3-events,dns-events,enip-events,files,ftp-events,http-events,http2-events,ipsec-events,kerberos-events,ldap-events,mdns-events,modbus-events,mqtt-events,nfs-events,ntp-events,pgsql-events,pop3-events,quic-events,rfb-events,sip-events,smb-events,smtp-events,snmp-events,ssh-events,stream-events,tls-events,websocket-events";

export function preset(name, keys) {
  const values = Object.fromEntries(keys.filter((k) => !k.secret).map((k) => [k.key, k.value]));
  if (values.SURICATA_MODE !== "ids") return {};
  if (name === "offloads") return values.SURICATA_RUNTIME === "native" ? { NIC_OFFLOADS_OFF: "yes" } : {};
  if (name === "light") return { EVE_TYPES: "alert,flow,dns,tls,http,stats" };
  if (name !== "full") return {};
  const merge = (a, b) => [...new Set([a, b].join(",").split(",").filter(Boolean))].join(",");
  const changes = { EVE_FILE: "yes", EVE_TYPES: merge(values.EVE_TYPES, types),
    RULES_ENABLE: "yes", RULES_GROUPS: merge(values.RULES_GROUPS, groups) };
  const sources = (values.RULES_SOURCES || "").split(/\s+/).filter(Boolean);
  if (!sources.includes("et/open")) changes.RULES_SOURCES = [...sources, "et/open"].join(" ");
  if (Number(values.CAPTURE_RING_SIZE) < 8192) changes.CAPTURE_RING_SIZE = "8192";
  for (const [key, mb] of [["FLOW_MEMCAP", 256], ["STREAM_MEMCAP", 128], ["STREAM_REASSEMBLY_MEMCAP", 512]]) {
    const match = /^(\d+)(kb|mb|gb)$/.exec(values[key]);
    if (match && Number(match[1]) * { kb: 1 / 1024, mb: 1, gb: 1024 }[match[2]] < mb) changes[key] = mb + "mb";
  }
  return changes;
}
