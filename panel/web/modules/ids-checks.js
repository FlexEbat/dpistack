import { dropInterval } from "./ids-drops.js";
import { dateLocale, numberLocale } from "./i18n.js";

function el(tag, text) {
  const node = document.createElement(tag);
  node.textContent = text;
  return node;
}

function facts(title, rows, hint) {
  const box = document.createElement("section");
  box.className = "card ids-fact";
  const list = document.createElement("dl");
  for (const [label, value] of rows) {
    const text = typeof value === "number" ? value.toLocaleString(numberLocale()) : value;
    list.append(el("dt", label), el("dd", text ?? "No data"));
  }
  box.append(el("h3", title), list);
  if (hint) box.append(el("small", hint));
  return box;
}

export function decoderReadings(res) {
  const row = res?.events?.[0];
  const s = row?.event?.stats;
  if (!res?.available || res.file_present === false || !s || !Number.isFinite(Date.parse(row.time))) return {};
  const count = (v) => Number.isSafeInteger(v) && v >= 0 ? v : null;
  const d = s.decoder;
  return { time: row.time, invalid: count(d?.invalid), gaps: count(s.tcp?.reassembly_gap),
    sessions: count(s.tcp?.ssn_memcap_drop), segments: count(s.tcp?.segment_memcap_drop), flows: count(s.flow?.memcap),
    vlan: count(d?.vlan), gre: count(d?.gre), erspan: count(d?.erspan), vxlan: count(d?.vxlan), geneve: count(d?.geneve) };
}

export function dnsHints(res, now) {
  if (!res?.available || res.file_present === false || !Array.isArray(res.events)) return {};
  let dot = 0, doq = 0, doh = 0, count = 0;
  for (const row of res.events) {
    const t = Date.parse(row?.time);
    const e = row?.event;
    if (row?.type !== "flow" || !e?.flow || !(t <= now && t >= now - 86400000)) continue;
    if (!Number.isInteger(e.dest_port) || e.dest_port < 1 || e.dest_port > 65535) continue;
    count++;
    if (e.dest_port === 853 && e.proto === "TCP") dot++;
    if (e.dest_port === 853 && e.proto === "UDP") doq++;
    if (["doh2", "doh"].includes(e.app_proto)) doh++;
  }
  return count ? { dot, doq, doh } : {};
}

export function renderChecks(area, counters, flows, now, ports) {
  const s = decoderReadings(counters);
  const dns = dnsHints(flows, now);
  const time = s.time && new Date(s.time).toLocaleString(dateLocale());
  area.replaceChildren(
    facts("Decoder counters", [["VLAN", s.vlan], ["GRE", s.gre], ["ERSPAN", s.erspan], ["VXLAN", s.vxlan], ["Geneve", s.geneve]], time),
    facts("Inspection problems", [["Invalid packets", s.invalid], ["TCP reassembly gaps", s.gaps],
      ["Flow memory limit", s.flows], ["TCP session drops", s.sessions], ["TCP segment drops", s.segments]], time),
    facts("Encrypted DNS indicators", [["TCP 853", dns.dot], ["UDP 853", dns.doq], ["DNS over HTTPS", dns.doh]],
      "Port 853 suggests DNS over TLS or QUIC. Only explicit protocol labels count for DNS over HTTPS. Port 443 alone cannot identify it."));
  const flag = (v) => v === true ? "On" : v === false ? "Off" : null;
  for (const p of ports) {
    if (!p.capture) continue;
    const rows = [["Promiscuous mode", flag(p.promiscuous)]];
    for (const key of ["gro", "lro", "gso", "tso"]) rows.push([key.toUpperCase(), flag(p.offloads?.[key])]);
    area.append(facts(p.name, rows, "Live adapter flags. Missing readings can mean ethtool is unavailable."));
  }
}

// A score is meaningful only for a complete interval with traffic.
// Each counter that did not increase passes one of the six checks.
export function visibilityScore(res) {
  const [last, before] = Array.isArray(res?.events) ? res.events : [];
  const delta = dropInterval(res);
  if (!delta) return null;
  const a = decoderReadings({ available: true, events: [before] });
  const b = decoderReadings({ available: true, events: [last] });
  let passed = Number(delta.drops === 0);
  for (const k of ["invalid", "gaps", "flows", "sessions", "segments"]) {
    if (a[k] == null || b[k] == null || b[k] < a[k]) return null;
    if (a[k] === b[k]) passed++;
  }
  return Math.round(100 * passed / 6);
}

export function rateGap(rows, pps) {
  if (!rows.length || !Number.isFinite(pps) || pps < 0 || !rows.every((r) => Number.isFinite(r.pps) && r.pps >= 0)) return null;
  const incoming = rows.reduce((sum, r) => sum + r.pps, 0);
  return incoming > 0 && pps <= incoming ? (incoming - pps) / incoming : null;
}

function eventCount(res, type, now) {
  if (!res?.available || res.file_present === false || !Array.isArray(res.events)) return null;
  return res.events.filter((row) => {
    const t = Date.parse(row?.time);
    return row?.type === type && t >= now - 86400000 && t <= now;
  }).length;
}

export function renderSummary(area, counters, rows, pps, dns, quic, now) {
  const score = visibilityScore(counters);
  const gap = rateGap(rows, pps);
  area.replaceChildren(
    facts("Visibility score", [["Latest interval", score === null ? null : score + " / 100"]],
      "One point per check without new kernel drops, invalid packets, TCP gaps or hits on the three memory limits. The score scales six checks to 100. It cannot measure traffic missing from the mirror."),
    facts("Capture rate comparison", [["Gap in packet rates", gap === null ? null : gap.toLocaleString(numberLocale(), { style: "percent", maximumFractionDigits: 1 })]],
      "Compares incoming interface rates with the latest sensor rate. A capture filter can explain part of the gap. Timing, packet offloads and different observation points also affect it."),
    facts("Protocol events", [["DNS", eventCount(dns, "dns", now)], ["QUIC", eventCount(quic, "quic", now)]],
      "Up to 500 retained events per protocol in 24 hours. An empty log cannot rule out encrypted DNS."));
}
