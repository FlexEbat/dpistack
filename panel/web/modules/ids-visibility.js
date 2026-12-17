// Saved configuration is distinct from observed traffic. Missing settings
// and counters must not imply that filtering or bypass is off.
import { dropInterval, hourLoss } from "./ids-drops.js";
import { homePairs } from "./ids-pairs.js";
import { dateLocale, numberLocale } from "./i18n.js";

export function capturePolicy(settings) {
  const keys = Array.isArray(settings?.keys) ? settings.keys : [];
  function read(name) {
    const row = keys.find((k) => k?.key === name);
    return row && !row.secret && typeof row.value === "string" ? row.value : null;
  }
  const file = read("EVE_FILE");
  return {
    filter: read("BPF_FILTER"),
    types: file === "yes" ? read("EVE_TYPES")?.split(",").filter(Boolean) : null,
    fileOff: file === "no",
    offloads: read("NIC_OFFLOADS_OFF"),
  };
}

export function bypassReading(res) {
  if (!res?.available || res.file_present === false) return null;
  const row = res.events?.[0];
  const count = row?.event?.stats?.flow?.bypassed;
  if (!Number.isSafeInteger(count) || count < 0 || !Number.isFinite(Date.parse(row.time))) return null;
  return { count, time: row.time };
}

function el(tag, text) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  return node;
}

function section(title, text, detail) {
  const box = el("section");
  box.className = "card ids-fact";
  box.append(el("h3", title), el("p", text));
  if (detail) {
    const note = el("p", detail);
    note.className = "muted";
    box.append(note);
  }
  return box;
}

export function renderPolicy(area, settings) {
  const policy = capturePolicy(settings);
  const filter = section("Capture filter", policy.filter === null ? "No data" :
    policy.filter ? "Only packets matching this filter reach Suricata." : "No capture filter is configured.");
  if (policy.filter) filter.append(el("code", policy.filter));
  const types = policy.fileOff ? "Event file logging is off." : policy.types?.length ? policy.types.join(", ") : "No data";
  const offloads = policy.offloads === "yes" ? "The installer is set to disable packet offloads on capture interfaces." :
    policy.offloads === "no" ? "The installer leaves packet offloads unchanged." : "No data";
  area.replaceChildren(filter, section("Event types in the log file", types),
    section("Packet offloads", offloads, "The network adapter can combine packets before inspection. This setting does not report the live adapter state."));
}

export function renderBypass(area, res) {
  const sample = bypassReading(res);
  const flow = section("Flow bypass", "When Suricata bypasses a flow, later packets can skip inspection.");
  if (sample) {
    flow.append(el("strong", "Bypassed flows"), el("span", sample.count.toLocaleString(numberLocale())),
      el("small", new Date(sample.time).toLocaleString(dateLocale())));
  } else flow.append(el("small", "No bypass count was reported."));
  area.replaceChildren(flow, section("Queue bypass", "In IPS with NFQUEUE, traffic passes unchecked if no process is listening on the queue. This does not apply to IDS."));
}

// Policy and flows can arrive in either order. Retain only the addresses
// and counts required to recompute the pair count after a settings refresh.
export function pairPanel(area) {
  let home;
  let sample;
  let endpoints = [];
  function paint() {
    if (sample) renderFlows(area, sample, homePairs(home, endpoints));
  }
  return {
    settings(res) {
      const row = Array.isArray(res?.keys) ? res.keys.find((key) => key?.key === "HOME_NET" && !key.secret) : null;
      home = typeof row?.value === "string" ? row.value : null;
      paint();
    },
    flows(res, now) {
      endpoints = [];
      sample = flowSample(res, now, endpoints);
      paint();
    },
    clear() {
      home = sample = null;
      endpoints = [];
      area.replaceChildren();
    },
  };
}

const DAY = 86400000;
export function sampleURL(type, now) {
  return `/api/eve?type=${type}&limit=500&since=${encodeURIComponent(new Date(now - DAY).toISOString())}`;
}

function sampleError(res) {
  if (res?.available === false) return "The event view is off.";
  if (res?.file_present === false) return "eve.json does not exist yet: Suricata has not created it.";
  return Array.isArray(res?.events) ? null : "No data";
}

function recent(row, type, now) {
  const time = Date.parse(row?.time);
  return row?.type === type && time >= now - DAY && time <= now;
}

// A TLS event can have an empty tls object. It still belongs in the
// denominator. Do not retain server names or correlate events with flows.
export function tlsSample(res, now) {
  const error = sampleError(res);
  if (error) return { error };
  let total = 0, named = 0;
  for (const row of res.events) {
    if (!recent(row, "tls", now)) continue;
    const tls = row.event?.tls;
    if (!tls || typeof tls !== "object" || Array.isArray(tls)) continue;
    total++;
    if (typeof tls.sni === "string" && tls.sni.trim()) named++;
  }
  return { total, named };
}

export function renderTLS(area, sample) {
  const value = sample.error || (sample.total ? fraction(sample.named, sample.total) : "No TLS events in this sample.");
  area.replaceChildren(section("TLS events with a server name", value,
    "Up to 500 TLS events from the last 24 hours. The server name (SNI) may be absent from the log even when TLS traffic is present."),
    section("What remains visible",
      "Timing, sizes and sometimes a server name or a JA3 client fingerprint can be logged. The panel cannot read encrypted content or confirm DNS over HTTPS from a server name alone."));
}

// Only records with both counters and some traffic have a known direction.
export function flowSample(res, now, endpoints = []) {
  const error = sampleError(res);
  if (error) return { error };
  const sample = { total: 0, known: 0, oneWay: 0, tls: 0, quic: 0, bytes: 0, encryptedBytes: 0, measured: 0 };
  for (const row of res.events) {
    const flow = row?.event?.flow;
    if (!flow || !recent(row, "flow", now)) continue;
    sample.total++;
    endpoints.push([row.event.src_ip, row.event.dest_ip]);
    const app = String(row.event.app_proto || "").toLowerCase();
    if (app === "tls") sample.tls++;
    if (app === "quic") sample.quic++;
    const counts = [flow.bytes_toserver, flow.bytes_toclient];
    if (counts.every((n) => Number.isSafeInteger(n) && n >= 0)) {
      const size = counts[0] + counts[1];
      sample.measured++;
      sample.bytes += size;
      if (app === "tls" || app === "quic") sample.encryptedBytes += size;
    }
    const up = flow.pkts_toserver;
    const down = flow.pkts_toclient;
    if (![up, down].every((v) => Number.isSafeInteger(v) && v >= 0) || up + down === 0) continue;
    sample.known++;
    if (up === 0 || down === 0) sample.oneWay++;
  }
  if (!Number.isSafeInteger(sample.bytes)) sample.bytes = sample.encryptedBytes = null;
  return sample;
}

export function fraction(count, total) {
  if (!total) return "No data";
  const percent = (count / total).toLocaleString(numberLocale(), { style: "percent", maximumFractionDigits: 1 });
  return count.toLocaleString(numberLocale()) + " / " + total.toLocaleString(numberLocale()) + " · " + percent;
}

export function renderFlows(area, sample, pairs = null) {
  if (!sample.total) {
    area.replaceChildren(el("p", sample.error || "No flow records in this sample."));
    return;
  }
  const direction = section("Flows seen in one direction", fraction(sample.oneWay, sample.known),
    "Only records with usable packet counts are included. A missing reply can be normal. If you expect replies, check both mirror directions and the return route.");
  const encrypted = section("Flows identified as TLS or QUIC", fraction(sample.tls + sample.quic, sample.total),
    "The sensor can observe timing and sizes but cannot decrypt the payload. Other encrypted protocols may also be present.");
  encrypted.append(el("small", "TLS " + sample.tls + " · QUIC " + sample.quic));
  const volume = section("Bytes in TLS or QUIC flows", fraction(sample.encryptedBytes, sample.bytes),
    "Both directions count. Only flows with both byte counters contribute to this share.");
  volume.append(el("small", "Flows with both byte counters"), el("span", sample.measured + " / " + sample.total));
  const local = section("Host pairs inside HOME_NET", pairs === null ? "No data" : pairs.toLocaleString(numberLocale()),
    "Each pair of addresses inside the saved home networks counts once, including replies. If expected pairs are missing, check the mirror or capture mode.");
  area.replaceChildren(direction, encrypted, volume, local);
}

export function renderLoss(area, counters, metrics) {
  const interval = dropInterval(counters);
  const hour = hourLoss(metrics);
  const pct = (share) => share.toLocaleString(numberLocale(), { style: "percent", maximumSignificantDigits: 3 });
  const latest = section("Kernel drops in the latest interval", interval ? pct(interval.drops / interval.packets) : "No data");
  if (interval) {
    const time = (ms) => new Date(ms).toLocaleString(dateLocale());
    latest.append(el("span", interval.drops.toLocaleString(numberLocale()) + " / " + interval.packets.toLocaleString(numberLocale())),
      el("small", time(interval.start) + " – " + time(interval.end)));
  }
  const estimate = section("Estimated kernel drops over the last hour", hour ? pct(hour.share) : "No data",
    "The estimate uses only intervals with both packet and drop rates.");
  if (hour) estimate.append(el("small", "Intervals with both rates"), el("span", hour.matched + " / " + hour.total));
  area.replaceChildren(latest, estimate, section("If capture drops persist",
    "Start with CAPTURE_THREADS set to auto. Try CAPTURE_RING_SIZE of 8192 if memory allows. Full IDS uses memory limits of 256 MB for flows, 128 MB for streams and 512 MB for reassembly."));
}
