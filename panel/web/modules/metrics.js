// Five groups share a 30-second grid and the global range.
import { dateLocale, numberLocale } from "./i18n.js";
import { tickets } from "./poll.js";
import { areaChart, sparkline } from "./charts.js";
import { current as rangeNow, pickFor, subscribe as followRange } from "./range.js";

const POLL_MS = 30000; // the server samples every 30 s, so asking more often shows nothing new

// What the screen shows per series, in order. Conversions keep the numbers
// readable: bytes become megabytes, the free share becomes percent.
export const SERIES = [
  { name: "pps", tone: "a", title: "Packets per second", format: (v) => `${Math.round(v).toLocaleString(numberLocale())} pkt/s` },
  { name: "drops", tone: "c", title: "Packet drops per second", format: (v) => `${v.toLocaleString(numberLocale(), { maximumFractionDigits: 2 })} pkt/s` },
  { name: "cpu", tone: "b", title: "Panel CPU", format: (v) => `${v.toLocaleString(numberLocale(), { maximumFractionDigits: 1 })} %` },
  { name: "rss", tone: "d", title: "Panel memory", format: bytes },
  { name: "eve_size", tone: "a", title: "eve.json size", format: bytes },
  { name: "disk", tone: "b", title: "Free space on the log disk", scale: 100, format: (v) => `${v.toLocaleString(numberLocale(), { maximumFractionDigits: 1 })} %` },
];

const catalogue = [
  ["host", "Host", [
    [["cpu"], "CPU", "Busy time across all cores. Check running processes if it stays high."],
    [["load1", "load5", "load15"], "System load", "Runnable and waiting tasks over 1, 5 and 15 minutes. Compare with the core count and check disk activity."],
    [["memory", "used", "total", "cache", "free"], "Memory", "Usage excludes available RAM. Cache can be reclaimed. Check processes and flow limits if usage climbs."],
    [["swap", "swap_used", "swap_total"], "Swap", "Swap space in use. Check memory pressure before adding more workers."],
    [["mount", "space", "inodes"], "Filesystems", "Space and inodes used per mount. Rotate logs or remove old files before either runs out."],
    [["core"], "CPU per core", "Busy time per logical CPU. Check thread affinity when only a few cores are saturated."],
    [["read", "write", "busy"], "Disk I/O", "Read and write rates and time with I/O in progress. Check log volume if the disk stays busy."],
    [["in", "out", "packets", "errors", "lost"], "Interfaces", "Received and sent bits, combined packets, errors and drops per second. Inspect link and NIC queues for loss."],
    [["uptime", "processes"], "Uptime and processes", "Time since boot and visible process count. Check system logs for unexpected restarts."],
    [["temperature"], "Temperature", "Thermal zones reported by Linux. Check cooling if temperature stays high."],
  ]],
  ["suricata", "Suricata", [
    [["pps"], "Packets per second", "Packets seen by Suricata. Check capture interfaces and stats output if traffic disappears."],
    [["kernel", "drops"], "Kernel drops", "The kernel dropped packets before Suricata saw them. Fewer threads than traffic, or a slow disk. See Components, then Settings, Capture."],
    [["flows"], "Active flows", "Current flows tracked by Suricata. Check flow timeouts if the count keeps rising."],
    [["engine_memory"], "Flow and TCP memory", "Reported flow, TCP and reassembly allocations. Check memory caps if gaps increase."],
    [["rules", "failed", "reload"], "Rules loaded", "Rules loaded and failed across engines and the latest reload time. Inspect the Rules log for failures."],
    [["decoder"], "Decoder events", "Invalid packets per minute. Inspect capture encapsulation and malformed traffic."],
    [["gaps"], "TCP reassembly gaps", "Missing segments per minute. Check packet loss and TCP memory limits."],
    [["detect"], "Detect engine time", "Detection time when Suricata reports it in microseconds. Profile expensive rules if it rises."],
  ]],
  ["pipeline", "Pipeline", [
    [["eve_size", "growth"], "eve.json size", "File size and hourly growth at the current rate. Check log rotation and retention."],
    [["disk"], "Free space on the log disk", "Space available for eve.json. Rotate logs before the disk fills."],
    [["freshness"], "EVE freshness", "Seconds since the file changed. Check Suricata output and traffic when stale."],
    [["events"], "Events by type", "Events read per second by type. Check EVE_TYPES if a stream is missing."],
    [["redis"], "Redis stream", "Latest stream length from the watchdog. Check trimming against EVE_REDIS_MAXLEN."],
  ]],
  ["traffic", "Traffic", [
    [["app"], "Application traffic", "Bits per second in completed flows by application. Check nDPI if most traffic is unclassified."],
    [["queries", "nx"], "DNS queries", "Queries per second and share of replies with NXDOMAIN. Inspect failed names and resolver settings."],
    [["country"], "Top countries", "Top remote countries by flow traffic in this period. Check local GeoIP databases if empty."],
  ]],
  ["alerts", "Alerts and panel", [
    [["severity"], "Alerts by severity", "Suricata alerts per minute by severity. Review high priority signatures in Alerts."],
    [["cpu_panel", "rss"], "Panel CPU and memory", "CPU as a percentage of one core and resident memory. Check active queries if usage rises."],
    [["p50", "p95"], "API latency", "Median and 95th percentile of completed requests. Check slow commands and host load."],
    [["sessions"], "Open sessions", "Unexpired panel sessions. Review unexpected sign-ins under Security."],
  ]],
];

const fields = {
  load1: "1 min", load5: "5 min", load15: "15 min", used: "Used", total: "Total", cache: "Cache", free: "Free",
  swap_used: "Used", swap_total: "Total", space: "Free", inodes: "Inodes", read: "Read", write: "Write", busy: "Busy",
  in: "Incoming", out: "Outgoing", packets: "Packets", errors: "Errors", lost: "Drops", drops: "Drops", uptime: "Uptime", processes: "Processes",
  failed: "Failed", reload: "Last reload", growth: "Growth", nx: "NXDOMAIN", cpu_panel: "CPU", rss: "Memory", p50: "p50", p95: "p95",
};

const limits = {
  cpu: [80, 95], core: [80, 95], memory: [80, 95], swap: [50, 90], mount: [80, 95], inodes: [80, 95],
  busy: [80, 95], temperature: [75, 90], errors: [0.001, 1], lost: [0.001, 1], kernel: [0.1, 1], failed: [1, 10],
  decoder: [1, 60], gaps: [1, 60], freshness: [60, 300], nx: [20, 50], p95: [500, 2000], cpu_panel: [80, 100],
};

export function verdict(rows) {
  let level = -1;
  for (const [key, value] of rows) {
    if (!Number.isFinite(value)) continue;
    const [warn, crit] = limits[key] || [Infinity, Infinity];
    const rank = key === "disk" ? (value <= 0.05 ? 3 : value <= 0.2 ? 2 : 1)
      : value >= crit ? 3 : value >= warn ? 2 : limits[key] ? 1 : 0;
    level = Math.max(level, rank);
  }
  return [["na", "No data"], ["", "Observed"], ["ok", "Normal"], ["warn", "Warning"], ["crit", "Critical"]][level + 1];
}

function display(key, v, unit) {
  if (!Number.isFinite(v)) return "—";
  if (key === "uptime") return `${Math.floor(v / 86400)} d ${Math.floor(v / 3600) % 24} h ${Math.floor(v / 60) % 60} min`;
  if (unit === "unix") return new Date(v * 1000).toLocaleString(dateLocale());
  if (unit === "bytes") return bytes(v);
  if (unit === "B/s") return `${bytes(v)}/s`;
  if (unit === "B/h") return `${bytes(v)}/h`;
  if (unit === "ratio") return display(key, v * 100, "%");
  const number = v.toLocaleString(numberLocale(), { maximumFractionDigits: 2, notation: v >= 10000 && unit ? "compact" : "standard" });
  return unit ? `${number} ${unit === "percent" ? "%" : unit}` : number;
}

export function labelsFor(data, key) {
  const keys = Object.keys(data).filter((k) => k.startsWith(`${key}:`));
  if (["country", "app"].includes(key)) {
    const total = (k) => data[k].values.reduce((sum, v) => sum + (v ?? 0), 0);
    keys.sort((a, b) => total(b) - total(a));
    keys.splice(10);
  } else keys.sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
  return keys.length ? keys.map((k) => k.slice(key.length)) : [""];
}

function tile(data, [names, title, explanation], res, selected) {
  const first = names[0];
  const box = el("article", "card mx-tile");
  const head = el("div", "mx-row");
  const heading = el("h3", "", title);
  const help = el("button", "help-tip", "?");
  help.type = "button";
  help.dataset.explanation = explanation;
  help.setAttribute("aria-label", "Help");
  help.setAttribute("aria-expanded", "false");
  heading.append(help);
  head.append(heading);
  box.append(head);
  const rows = [];
  const labels = labelsFor(data, first);
  if (labels.length > 1) box.classList.add("mx-wide");
  const body = el("div", "mx-body");
  const detail = el("div", "mx-detail");
  function expand(name, button, series, key) {
    const format = (v) => display(key, v, series.unit);
    const values = series.values;
    detail.replaceChildren(areaChart({ series: [{ name: fields[key] || title, tone: "a", values, format }], labels: labelsOf(values.length, res), format }));
    const known = values.filter(Number.isFinite);
    const stats = el("p", "chart-stats muted");
    stats.append(el("span", "", `low ${format(Math.min(...known))}`), el("span", "", `average ${format(known.reduce((n, v) => n + v, 0) / known.length)}`), el("span", "", `high ${format(Math.max(...known))}`));
    detail.append(stats);
    button.setAttribute("aria-expanded", "true");
    selected.set(first, name);
  }
  for (const suffix of labels) {
    const cell = el("div", "mx-cell");
    if (suffix) {
      const label = el("strong", "", suffix.slice(1));
      label.setAttribute("data-no-i18n", "");
      cell.append(label);
    }
    for (const key of names) {
      const name = `${key}${suffix}`;
      const series = data[name];
      const values = series?.values || [];
      const value = values.at(-1);
      rows.push([key, value]);
      const row = el("div", "mx-row");
      if (fields[key]) row.append(el("span", "muted", fields[key]));
      const text = display(key, value, series?.unit);
      if (values.some(Number.isFinite) && series.unit !== "unix") {
        const button = el("button", "mx-value", text);
        button.type = "button";
        button.setAttribute("aria-expanded", "false");
        button.title = "Show or hide the detailed chart";
        button.onclick = () => {
          const close = selected.get(first) === name;
          selected.delete(first);
          detail.replaceChildren();
          for (const b of body.querySelectorAll(".mx-value")) b.setAttribute("aria-expanded", "false");
          if (!close) expand(name, button, series, key);
        };
        row.append(button);
        if (selected.get(first) === name) expand(name, button, series, key);
      } else row.append(el("strong", "", text));
      cell.append(row);
      if (key === first && values.some(Number.isFinite)) {
        const trend = sparkline({ rx: values, tx: [], label: title });
        trend.setAttribute("preserveAspectRatio", "none");
        cell.append(trend);
      }
    }
    body.append(cell);
  }
  const [tone, status] = verdict(rows);
  head.append(el("span", `badge ${tone}`, status));
  box.append(body, detail);
  if (data[first]?.reason) box.append(el("p", "muted", data[first].reason));
  return box;
}

export function layout(res, prefs, selected = new Map()) {
  const original = res.series;
  const legacy = {
    suricata: { pps: original.pps, drops: original.drops },
    pipeline: { eve_size: original.eve_size, disk: original.disk },
    alerts: { cpu_panel: original.cpu, rss: original.rss },
  };
  return catalogue.map(([id, title, tiles]) => {
    const data = { ...legacy[id], ...res.groups?.[id] };
    const host = id === "host";
    const group = el(host ? "section" : "details", host ? "mx-host" : "fold");
    group.append(el(host ? "h2" : "summary", "", title));
    if (!host) {
      const key = `metrics_${id}`;
      group.open = prefs?.metrics[key] !== "0";
      let open = group.open;
      group.ontoggle = () => {
        if (open === group.open || !group.isConnected) return;
        open = group.open;
        prefs?.save(key, open ? "1" : "0");
      };
    }
    const grid = el("div", "mx-grid");
    for (const spec of tiles) {
      if (spec[0][0] === "temperature" && !Object.keys(data).some((k) => k.startsWith("temperature:"))) continue;
      grid.append(tile(data, spec, res, selected));
    }
    group.append(grid);
    return group;
  });
}

// parseHours reads the own period: a whole number of hours from 1 to 24, or
// null. 12 and "12" and "12h" are the same period; 0, 25, 1.5 and "" are not.
export function parseHours(text) {
  const m = /^\s*(\d{1,2})\s*h?\s*$/i.exec(String(text ?? ""));
  if (!m) return null;
  const n = Number(m[1]);
  return n >= 1 && n <= 24 ? n : null;
}

function bytes(v) {
  const units = ["B", "KB", "MB", "GB", "TB"];
  let i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return `${v.toLocaleString(numberLocale(), { maximumFractionDigits: v < 10 && i > 0 ? 1 : 0 })} ${units[i]}`;
}

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// clock labels one point of a series: the grid starts at meta.start and
// every value covers meta.step seconds.
export function labelsOf(count, meta) {
  if (!meta || !meta.start || !meta.step) return [];
  const t0 = typeof meta.start === "number" ? meta.start * 1000 : Date.parse(meta.start);
  if (Number.isNaN(t0)) return [];
  return Array.from({ length: count }, (_, i) => {
    const d = new Date(t0 + i * meta.step * 1000);
    return d.toLocaleTimeString(dateLocale(), { hour12: false });
  });
}

// seriesCard is one chart card; the Overview draws some of them. meta is
// the {start, step} of the answer, so the chart can name the time.
export function seriesCard(def, series, meta) {
  const c = el("div", "chart-card card");
  const head = el("div", "chart-head");
  head.append(el("h3", "", def.title));
  c.append(head);
  if (!series || !series.available) {
    // Unavailable is said in words: a zero line would claim the opposite.
    c.append(el("p", "muted empty", `No data: ${(series && series.reason) || "series unavailable"}.`));
    return c;
  }
  const scale = def.scale || 1;
  const values = series.values.map((v) => (v === null ? null : v * scale));
  const known = values.filter((v) => v !== null && v !== undefined);
  const last = [...values].reverse().find((v) => v !== null && v !== undefined);
  head.append(el("strong", "chart-last", last === undefined ? "no values" : def.format(last)));
  if (!known.length) {
    c.append(el("p", "muted empty", "No values in this period."));
    return c;
  }
  c.append(areaChart({ series: [{ name: def.title, tone: def.tone || "a", values, format: def.format }], labels: labelsOf(values.length, meta), format: def.format }));
  const stats = el("p", "chart-stats muted");
  stats.append(el("span", "", `low ${def.format(Math.min(...known))}`), el("span", "", `average ${def.format(known.reduce((n, v) => n + v, 0) / known.length)}`), el("span", "", `high ${def.format(Math.max(...known))}`));
  c.append(stats);
  return c;
}

export function start(api, els, onError) {
  const selected = new Map();
  let timer = null;
  const seq = tickets();
  let running = true;
  let range = pickFor("metrics", rangeNow()) || "1h";

  const input = els.customHours || null;
  const apply = els.customApply || null;
  const hint = els.rangeHint || null;
  const hintText = hint ? hint.textContent : "";

  function mark() {
    for (const b of els.ranges.querySelectorAll("button[data-range]")) {
      b.setAttribute("aria-pressed", b.dataset.range === range ? "true" : "false");
    }
    // An own period that equals a preset lights that preset and clears the box.
    if (input && els.ranges.querySelector(`button[data-range="${range}"]`)) input.value = "";
    if (apply) apply.setAttribute("aria-pressed", input && input.value !== "" ? "true" : "false");
  }

  function pick(next) {
    range = next;
    if (hint) hint.textContent = hintText;
    mark();
    clearTimeout(timer);
    load();
  }

  function applyCustom() {
    const n = parseHours(input.value);
    if (n === null) {
      if (hint) hint.textContent = "Type a whole number of hours from 1 to 24.";
      input.setAttribute("aria-invalid", "true");
      return;
    }
    input.removeAttribute("aria-invalid");
    pick(`${n}h`);
    // pick() cleared the box when the number is a preset; keep it otherwise.
    if (!els.ranges.querySelector(`button[data-range="${range}"]`)) input.value = String(n);
    mark();
  }

  async function load() {
    timer = null;
    const ticket = seq.next();
    if (!running || document.hidden) return;
    try {
      const res = await api(`/api/metrics?range=${range}`);
      if (!running || !seq.current(ticket)) return;
      els.charts.replaceChildren(...layout(res, els.prefs, selected));
      els.error.textContent = "";
    } catch (err) {
      if (!running || !seq.current(ticket)) return;
      if (err.status === 401) return onError(err);
      els.error.textContent = err.message;
    }
    if (running && seq.current(ticket)) timer = setTimeout(load, POLL_MS);
  }

  function onVisible() {
    if (!document.hidden && running && timer === null) load();
  }

  for (const b of els.ranges.querySelectorAll("button[data-range]")) {
    b.onclick = () => pick(b.dataset.range);
  }
  if (input && apply) {
    apply.onclick = applyCustom;
    input.onkeydown = (e) => {
      if (e.key === "Enter") applyCustom();
    };
  }
  document.addEventListener("visibilitychange", onVisible);
  const stopRange = followRange(() => {
    const p = pickFor("metrics", rangeNow());
    if (p && p !== range) pick(p);
  });
  mark();
  load();
  return () => {
    running = false;
    stopRange();
    clearTimeout(timer);
    document.removeEventListener("visibilitychange", onVisible);
  };
}
