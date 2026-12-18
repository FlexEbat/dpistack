// What the Overview says at a glance: four state cards, the
// warnings, alerts by severity and the latest alerts. Pure functions over the
// answers of /api/status, /api/system, /api/mode and /api/eve, so node --test
// can check them. A piece whose source did not answer is left out, never
// shown as zero.
import { summarize } from "./events.js";

const DAY_MS = 24 * 3600 * 1000;

// alertsOf takes the events of /api/eve?type=alert and returns the alerts
// with their severity as a number (1 high, 2 medium, 3 low, 0 unknown).
export function alertsOf(res) {
  if (!res || res.available === false || !Array.isArray(res.events)) return null;
  return res.events.filter(e=>!e.suppressed_by).map((e) => {
    const sev = Number(e.event && e.event.alert && e.event.alert.severity);
    const ev = e.event || {};
    const a = ev.alert || {};
    return {
      id: e.id,
      time: e.time || "",
      severity: sev >= 1 && sev <= 3 ? sev : 0,
      text: summarize("alert", ev),
      signature: a.signature || "",
      category: a.category || "",
      sid: a.signature_id || 0,
      src: ev.src_ip || "",
      dst: ev.dest_ip || "",
      dport: ev.dest_port || 0,
      proto: ev.proto || "",
      app: (ev.ndpi && ev.ndpi.app_protocol) || (ev.app_proto && ev.app_proto !== "failed" ? ev.app_proto : ""),
      action: a.action || "",
    };
  });
}

// since keeps the alerts newer than ms before now; an alert without a time
// cannot be placed and is left out.
export function since(alerts, ms, now) {
  return alerts.filter((a) => {
    const t = Date.parse(a.time);
    return !Number.isNaN(t) && now - t <= ms;
  });
}

export function severityCounts(alerts) {
  const c = { high: 0, medium: 0, low: 0, unknown: 0 };
  for (const a of alerts) {
    if (a.severity === 1) c.high++;
    else if (a.severity === 2) c.medium++;
    else if (a.severity === 3) c.low++;
    else c.unknown++;
  }
  return c;
}

// installed: a component the host has; "absent" is not installed.
function installed(status) {
  return (status.components || []).filter((c) => c.state !== "absent");
}

// captureLoss adds the drops of the interfaces that capture. null when
// the host did not say which interface captures.
export function captureLoss(system) {
  const ifaces = (system && system.interfaces) || [];
  const capturing = ifaces.filter((i) => i.capture === true);
  if (!ifaces.some((i) => i.capture !== undefined)) return null;
  return { interfaces: capturing.length, dropped: capturing.reduce((n, i) => n + (i.rx_dropped || 0) + (i.tx_dropped || 0), 0) };
}

export function stateCards({ status, system, mode, alerts, now }) {
  const cards = [];
  if (mode && (mode.mode === "ids" || mode.mode === "ips")) {
    const ips = mode.mode === "ips";
    cards.push({ label: "Protection", value: ips ? "IPS" : "IDS", note: ips ? (mode.pending ? "waiting for confirmation" : "blocking") : "watching only", level: ips && mode.pending ? "warn" : "na" });
  }
  if (status && Array.isArray(status.components)) {
    const have = installed(status);
    const running = have.filter((c) => c.state === "active").length;
    const failed = have.some((c) => c.state === "failed");
    const stopped = have.some((c) => c.state === "inactive" && c.enabled);
    cards.push({ label: "Components", value: `${running} of ${have.length}`, note: "running", level: failed ? "crit" : stopped ? "warn" : "ok" });
  }
  if (alerts) {
    const day = since(alerts, DAY_MS, now);
    const c = severityCounts(day);
    cards.push({ label: "Alerts, 24 h", value: String(day.length), note: c.high ? `${c.high} high severity` : "none of high severity", level: c.high ? "warn" : "na" });
  }
  const loss = captureLoss(system);
  if (loss) {
    cards.push(
      loss.interfaces
        ? { label: "Packets lost", value: String(loss.dropped), note: loss.interfaces > 1 ? `on ${loss.interfaces} capture interfaces` : `on ${loss.interfaces} capture interface`, level: loss.dropped ? "warn" : "ok" }
        : { label: "Capture", value: "none", note: "no interface is captured", level: "warn" },
    );
  }
  return cards;
}

// Every kind of warning the Overview can show, with how it reads and where it
// is dealt with. A warning is made only through item(), and item() refuses a
// kind that is not here, so a new kind cannot appear without its tone and its
// link (null is a decision: the way out is not on any screen). A test reads
// this file for the kinds it uses and fails for one that has no entry.
export const WARNING_KINDS = {
  "component.failed": { tone: "crit", link: { href: "#components", label: "Why?" } },
  "component.stopped": { tone: "warn", link: { href: "#components", label: "Why?" } },
  "capture.none": { tone: "warn", link: { href: "#components", label: "Set up capture" } },
  "capture.dropped": { tone: "warn", link: { href: "#network", label: "Interfaces" } },
  "disk.full": { tone: "warn", link: { href: "#settings", label: "Log settings" } },
  // the checks of the watchdog the screen repeats (the component and disk
  // checks are left out: the screen says those from its own data). A pending
  // migration is run from the command line, and no screen does it.
  "watch.rules.age": { tone: "warn", link: { href: "#rules", label: "Update rules" } },
  "watch.geoip.age": { tone: "warn", link: { href: "#components", label: "Check the databases" } },
  "watch.suricata.eve_fresh": { tone: "warn", link: { href: "#logs", label: "Logs" } },
  "watch.suricata.capture": {
    tone: "warn",
    summary: "The sensor saw no traffic between other hosts in the last 15 minutes.",
    link: { href: "#network", label: "Capture visibility" },
  },
  "watch.redis.eve_stream": { tone: "warn", link: { href: "#components", label: "Why?" } },
  "watch.migrate.pending": { tone: "warn", link: null },
  "watch.watch.status": { tone: "warn", link: { href: "#components", label: "Components" } },
};

function item(kind, text, tone) {
  const k = WARNING_KINDS[kind];
  if (!k) throw new Error(`warning kind ${kind} has no entry in WARNING_KINDS`);
  return { kind, text, tone: tone || k.tone, link: k.link };
}

// watchWarnings turns a warn or crit check of the watchdog into a warning from
// its own detail line; a crit check reads red.
function watchWarnings(health) {
  const out = [];
  for (const c of (health && health.checks) || []) {
    if (!c.detail || (c.status !== "warn" && c.status !== "crit")) continue;
    const kind = "watch." + c.id;
    if (!(kind in WARNING_KINDS)) continue; // a check the screen does not repeat
    // Keep the longer explanation and setup instructions on the linked screen.
    const text = WARNING_KINDS[kind].summary || `${c.detail.charAt(0).toUpperCase()}${c.detail.slice(1)}.`;
    out.push(item(kind, text, c.status === "crit" ? "crit" : "warn"));
  }
  return out;
}

// warnings: sentences for what needs a look. Each one is a fact the screen
// has; the order is the order of importance.
export function warningItems({ status, system, health }) {
  const out = [];
  for (const c of installed(status || {})) {
    if (c.state === "failed") out.push(item("component.failed", `${c.id} has failed.`));
    else if (c.state === "inactive" && c.enabled) out.push(item("component.stopped", `${c.id} is stopped but set to start on boot.`));
  }
  const loss = captureLoss(system);
  const suricata = ((status && status.components) || []).find((c) => c.id === "suricata");
  if (loss && !loss.interfaces && suricata && suricata.state === "active") out.push(item("capture.none", "Suricata is running but no interface is set to be captured."));
  if (loss && loss.dropped > 0) out.push(item("capture.dropped", `${loss.dropped} packets were dropped on the capture interfaces since boot.`));
  for (const d of (system && system.disks) || []) {
    if (d.total_bytes > 0 && (d.total_bytes - d.free_bytes) / d.total_bytes >= 0.9) out.push(item("disk.full", `The disk ${d.path} is more than 90 % full.`));
  }
  out.push(...watchWarnings(health));
  return out;
}

// warnings: the sentences of warningItems.
export const warnings = (args) => warningItems(args).map((w) => w.text);
