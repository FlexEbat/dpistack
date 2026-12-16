// The model of the Network screen: a simple topology of what the
// panel knows, made in the browser from answers that exist (/api/status,
// /api/system, /api/mode). Pure functions, no DOM, so node --test can load it.
//
// The chain is the one fact the stack guarantees: the capture interfaces feed
// Suricata, Suricata writes eve.json, EveBox reads it. Other parts (ntopng,
// the metrics backend, Redis) are listed with their state and with no arrow:
// ntopng captures on its own and the panel does not know which interfaces, so
// drawing a line to it would be a guess.

const CHAIN = ["suricata", "evebox"];

// levelOf maps the state of a component to the level of a badge. A stopped
// component that starts on boot is a warning; one that does not is just off.
export function levelOf(component) {
  if (!component) return "na";
  if (component.state === "active") return "ok";
  if (component.state === "failed") return "crit";
  if (component.state === "inactive") return component.enabled ? "warn" : "na";
  return "na";
}

const STATE_TEXT = { active: "running", inactive: "stopped", failed: "failed", absent: "not installed" };

function part(component) {
  return { id: component.id, state: STATE_TEXT[component.state] || component.state, level: levelOf(component) };
}

function find(status, id) {
  return ((status && status.components) || []).find((c) => c.id === id);
}

// A missing watchdog result is different from a check that reported "na".
export function watchdogCheck(status, id) {
  const checks = (status && status.health && status.health.checks) || [];
  const c = checks.find((x) => x.id === id);
  if (!c) return null;
  const level = c.status === "ok" || c.status === "warn" || c.status === "crit" ? c.status : "na";
  return { level, detail: c.detail || "" };
}

// topology returns the stages of the chain in order. A stage whose source did
// not answer is left out, never shown as healthy. Each stage: id, title, level,
// lines (short facts) and, for the capture stage, items (the interfaces).
export function topology({ status, system, mode }) {
  const stages = [];
  const host = system && typeof system.hostname === "string" ? system.hostname.trim() : "";
  if (host) stages.push({ id: "host", title: "Host", level: "na", lines: [host] });

  const ifaces = (system && system.interfaces) || [];
  if (ifaces.some((i) => i.capture !== undefined)) {
    const capturing = ifaces.filter((i) => i.capture === true);
    stages.push({
      id: "capture",
      title: "Capture",
      level: capturing.length ? (capturing.every((i) => i.state === "up" || i.state === "unknown") ? "ok" : "warn") : "warn",
      lines: capturing.length ? [] : ["no interface is captured"],
      items: capturing.map((i) => ({ name: i.name, state: i.state || "unknown" })),
    });
  }

  const suricata = find(status, "suricata");
  if (suricata && suricata.state !== "absent") {
    const lines = [STATE_TEXT[suricata.state] || suricata.state];
    if (mode && (mode.mode === "ids" || mode.mode === "ips")) lines.push(mode.mode === "ips" ? "IPS, can drop traffic" : "IDS, watching only");
    stages.push({ id: "suricata", title: "Suricata", level: levelOf(suricata), lines });
    const fresh = watchdogCheck(status, "suricata.eve_fresh");
    if (fresh) stages.push({ id: "eve", title: "eve.json", level: fresh.level, lines: fresh.detail ? [fresh.detail] : [] });
  }

  const evebox = find(status, "evebox");
  if (evebox && evebox.state !== "absent") stages.push({ id: "evebox", title: "EveBox", level: levelOf(evebox), lines: [STATE_TEXT[evebox.state] || evebox.state] });
  return stages;
}

// others are the installed parts that are not in the chain, with their state.
export function others(status) {
  return ((status && status.components) || []).filter((c) => !CHAIN.includes(c.id) && c.state !== "absent").map(part);
}

// historyByName turns the answer of /api/system/interfaces/history into one
// entry per interface: its received and sent rates (null where an interval
// has no rate), the newest known value of each, and how many points there
// are. An answer that is not a history gives an empty map.
export function historyByName(res) {
  const out = {};
  for (const i of (res && Array.isArray(res.interfaces) ? res.interfaces : [])) {
    if (!i || typeof i.name !== "string") continue;
    const rx = Array.isArray(i.rx) ? i.rx : [];
    const tx = Array.isArray(i.tx) ? i.tx : [];
    const last = (a) => {
      for (let k = a.length - 1; k >= 0; k--) if (typeof a[k] === "number") return a[k];
      return null;
    };
    out[i.name] = { rx, tx, rxNow: last(rx), txNow: last(tx), points: Math.max(rx.length, tx.length) };
  }
  return out;
}

// rateText is a rate in bytes per second as a short text: "1.2 MB/s".
export function rateText(v) {
  if (typeof v !== "number" || !Number.isFinite(v) || v < 0) return "no data";
  if (v < 1) return "0 B/s";
  const units = ["B/s", "KB/s", "MB/s", "GB/s"];
  let n = v;
  let u = 0;
  while (n >= 1000 && u < units.length - 1) {
    n /= 1000;
    u++;
  }
  return (n >= 100 || u === 0 ? Math.round(n) : n.toFixed(1)) + " " + units[u];
}
