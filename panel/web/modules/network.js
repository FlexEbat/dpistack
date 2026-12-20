// The Network screen: the topology of the capture chain and the
// table of the interfaces. It only reads: adding or removing a capture
// interface stays on Components, where it is confirmed and applied. Every
// source is extra; one that fails is left out and only a 401 signs the user out.

import { topology, others, historyByName, rateText, watchdogCheck } from "./network-model.js";
import { dateLocale } from "./i18n.js";
import { sparkline } from "./charts.js";
import { ifaceRows } from "./system.js";

const POLL_MS = 10000;

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function badge(level, text) {
  return el("span", "badge " + (level || "na"), text || level || "na");
}

function renderTopology(stages, area) {
  if (!stages.length) {
    area.replaceChildren(el("p", "muted empty", "Nothing to draw yet: the host did not report its parts."));
    return;
  }
  const flow = el("ol", "flow");
  stages.forEach((s, i) => {
    const li = el("li", "stage card");
    li.dataset.stage = s.id;
    li.append(el("strong", "", s.title));
    if (s.level !== "na") li.append(badge(s.level));
    for (const line of s.lines || []) li.append(el("span", "muted", line));
    for (const item of s.items || []) li.append(el("span", "", item.name + " (" + item.state + ")"));
    flow.append(li);
    if (i < stages.length - 1) {
      const arrow = el("li", "arrow", "→");
      arrow.setAttribute("aria-hidden", "true");
      flow.append(arrow);
    }
  });
  area.replaceChildren(flow);
}

export function renderVisibility(status, area) {
  const check = watchdogCheck(status, "suricata.capture");
  area.hidden = !check;
  if (!check) return area.replaceChildren();
  const card = el("div", "card");
  card.append(badge(check.level), el("p", "", check.detail));
  const time = new Date(status.health.ts);
  if (status.health.ts && Number.isFinite(time.getTime())) {
    card.append(el("small", "muted", `Last checked: ${time.toLocaleString(dateLocale())}`));
  }
  area.replaceChildren(el("h2", "", "Capture visibility"), card);
}

function renderOthers(parts, area) {
  area.hidden = !parts.length;
  if (!parts.length) return;
  const list = el("div", "others-list");
  for (const p of parts) {
    const item = el("span", "other");
    item.append(el("span", "", p.id), badge(p.level, p.state));
    list.append(item);
  }
  const card = el("div", "card");
  card.append(list);
  area.replaceChildren(el("h2", "", "Other parts"), el("p", "muted", "Not part of the event chain above; their own state."), card);
}

// bytesCell is a size with a thin bar under it, scaled to the largest row.
function bytesCell(text, value, max) {
  const td = el("td");
  const box = el("span", "cellbar");
  const track = el("i", "cellbar-track");
  const fill = el("i", "cellbar-fill");
  fill.style.width = (max > 0 ? (value / max) * 100 : 0).toFixed(1) + "%";
  track.append(fill);
  box.append(el("span", "", text), track);
  td.append(box);
  return td;
}

// historyCell: the shape of the last hour and the rate now. An interface with
// fewer than two points has no shape yet (the history starts when the panel
// does), and says so instead of drawing an empty box.
function historyCell(h) {
  const td = el("td", "spark-cell");
  if (!h || h.points < 2) {
    td.append(el("span", "muted", "collecting"));
    return td;
  }
  const label = `Received ${rateText(h.rxNow)}, sent ${rateText(h.txNow)} now`;
  td.append(sparkline({ rx: h.rx, tx: h.tx, label }), el("span", "muted spark-now", `↓ ${rateText(h.rxNow)} ↑ ${rateText(h.txNow)}`));
  return td;
}

function renderIfaces(system, area, history) {
  const rows = system ? ifaceRows(system) : [];
  if (!rows.length) {
    area.replaceChildren(el("p", "muted empty", "No interfaces reported."));
    return;
  }
  const t = el("table");
  const head = el("tr");
  for (const h of ["Interface", "State", "Speed", "Received", "Sent", "Dropped", "Errors", "Recent rate", ""]) head.append(el("th", "", h));
  t.append(head);
  const maxRx = Math.max(0, ...rows.map((r) => r.rxBytes));
  const maxTx = Math.max(0, ...rows.map((r) => r.txBytes));
  for (const r of rows) {
    const tr = el("tr");
    const state = el("td");
    state.append(el("i", "dot tone-" + (r.state === "up" ? "ok" : r.state === "down" ? "na" : "warn")), " ", r.state);
    const count = (n) => el("td", n > 0 ? "state-text tone-crit" : "", String(n));
    tr.append(el("td", "", r.name + (r.virtual ? " (virtual)" : "")), state, el("td", "", r.speed || "not reported"), bytesCell(r.rx, r.rxBytes, maxRx), bytesCell(r.tx, r.txBytes, maxTx), count(r.lost), count(r.errors), historyCell(history[r.name]), el("td", "", r.capture));
    t.append(tr);
  }
  area.replaceChildren(t);
}

export function render({ status, system, mode, history = {} }, areas) {
  renderTopology(topology({ status, system, mode }), areas.topology);
  renderVisibility(status, areas.visibility);
  renderOthers(others(status), areas.others);
  renderIfaces(system, areas.ifaces, history);
}

export function start(api, areas, onError) {
  let running = true;
  let timer = null;
  let busy = false;

  const peer = new URLSearchParams(globalThis.location?.hash.split("?")[1]).get("ip");
  if (areas.peer) {
    areas.peer.hidden = !peer;
    areas.peer.replaceChildren();
    if (peer) {
      const events = el("a", "link", "Search this host");
      events.href = `#events?q=ip:${encodeURIComponent(peer)}`;
      areas.peer.append(el("h3", "mono", peer), events);
      api("/api/history/devices").then(list => {
        if (!running || !Array.isArray(list)) return;
        const device = list.find(d => d.ip === peer);
        if (!device) return;
        for (const [label, date] of [["First seen", device.first], ["Last seen", device.last]]) {
          const line = el("div", "toolbar");
          line.append(el("span", "muted", label), date);
          areas.peer.append(line);
        }
      }).catch(e => { if (running && e.status === 401) onError(e); });
    }
  }

  async function once() {
    if (busy) return;
    busy = true;
    const [status, system, mode, history] = await Promise.allSettled([api("/api/status"), api("/api/system"), api("/api/mode"), api("/api/system/interfaces/history")]);
    busy = false;
    if (!running) return;
    for (const r of [status, system, mode, history]) {
      if (r.status === "rejected" && r.reason && r.reason.status === 401) return onError(r.reason);
    }
    const ok = (r) => (r.status === "fulfilled" ? r.value : null);
    areas.error.textContent = status.status === "rejected" && system.status === "rejected" ? "The panel could not read the host state." : "";
    render({ status: ok(status), system: ok(system), mode: ok(mode), history: historyByName(ok(history)) }, areas);
  }

  once();
  timer = setInterval(once, POLL_MS);
  return () => {
    running = false;
    if (timer !== null) clearInterval(timer);
  };
}
