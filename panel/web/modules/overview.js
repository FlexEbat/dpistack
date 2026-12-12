// The Overview screen: overall health, the state cards, host gauges, traffic
// charts, alerts, components and watchdog checks.
import { dateLocale, numberLocale } from "./i18n.js";
import { tickets } from "./poll.js";
import { statCards, ifaceRows } from "./system.js";
import { SERIES, seriesCard } from "./metrics.js";
import { ringGauge, stackedChart } from "./charts.js";
import { connections } from "./traffic-model.js";
import { timeline, bucketOf, ranking, talkers, remotes, fromHistory } from "./overview-traffic.js";
import { remoteEnd } from "./geo-model.js";
import { humanBytes } from "./system.js";
import { alertsOf, since, severityCounts, stateCards, warningItems } from "./overview-model.js";

const ALERT_LIMIT = 200;
const FLOW_LIMIT = 500;

// The period of the traffic chart: a range of the stored history, or "flows"
// for the newest flows the panel keeps in memory.
const PERIODS = [["1h", "1 hour"], ["6h", "6 hours"], ["24h", "24 hours"], ["7d", "7 days"], ["flows", "Newest flows"]];
let period = "24h";

// What the stored chart is grouped by: "app" (the applications of all traffic,
// or of one device when deviceFilter is an address) or "device" (the local
// addresses). Newest flows has no stored devices, so it ignores both.
let groupBy = "app";
let deviceFilter = "";
let refresh = () => {};

const historyUrl = () =>
  "/api/traffic/history?range=" + period + (groupBy === "device" ? "&by=device" : deviceFilter ? "&device=" + encodeURIComponent(deviceFilter) : "");
const SYSTEM_KEY = "dpistack.overview.system"; // the same key as prefs.js, which keeps it with the user
const DAY_MS = 24 * 3600 * 1000;

const POLL_MS = 10000;

const OVERALL = { ok: "All good", warn: "There are warnings", crit: "There are faults", na: "No data" };
const STATE = { active: "running", inactive: "stopped", failed: "failed", absent: "not installed" };

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function badge(status) {
  return el("span", "badge " + (status || "na"), status || "na");
}

function fmtTime(ts) {
  const d = new Date(ts);
  return Number.isNaN(d.getTime()) ? ts || "" : d.toLocaleString();
}

// A row of a list: a coloured dot, a main line, a small line, a badge.
function row(tone, title, note, trailing) {
  const li = el("li", "row " + tone);
  li.append(el("i", "dot tone-" + tone));
  const body = el("span", "row-body");
  body.append(el("strong", "", title));
  if (note) body.append(el("span", "muted", note));
  li.append(body);
  if (trailing) li.append(trailing);
  return li;
}

const COMPONENT_TONE = { active: "ok", inactive: "warn", failed: "crit", absent: "na" };

// ago says how long before now a moment was, in the largest unit that fits.
export function ago(ts, now = Date.now()) {
  const t = Date.parse(ts);
  if (Number.isNaN(t)) return "";
  const s = Math.max(0, Math.round((now - t) / 1000));
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return `${Math.floor(s / 86400)} d ago`;
}

// render fills the status line, the components and the checks from one
// /api/status answer.
export function render(status, areas) {
  const health = status.health;
  const overall = health ? health.overall : "na";
  areas.overall.className = "status-line " + overall;
  areas.overall.replaceChildren(
    el("i", "dot tone-" + overall),
    el("strong", "", OVERALL[overall] || overall),
    el("span", "muted", health ? `Checked ${fmtTime(health.ts)}` : "The watchdog has not written a report yet"),
  );

  const grid = el("ul", "inventory");
  for (const c of status.components) {
    const tone = COMPONENT_TONE[c.state] || "na";
    const meta = [c.runtime, c.version, c.state !== "absent" && c.enabled ? "starts on boot" : ""].filter(Boolean).join(" · ");
    grid.append(row(tone, c.id, meta, el("span", "state-text tone-" + tone, STATE[c.state] || c.state)));
  }
  const comps = [grid];
  if (status.ndpi_plugin) comps.push(el("p", "muted", `nDPI plugin: ${status.ndpi_plugin}`));
  areas.components.replaceChildren(...comps);

  const checks = health ? health.checks : [];
  const list = el("ul", "inventory checks-list");
  for (const c of checks) list.append(row(c.status || "na", c.id, c.since ? `${c.detail || c.value || ""} · since ${fmtTime(c.since)}` : c.detail || c.value || "", el("span", "state-text tone-" + (c.status || "na"), c.status || "na")));
  areas.checks.replaceChildren(checks.length ? list : el("p", "muted empty", "No checks yet."));
}

// renderSystem fills the host gauges and the interface chips. A host that
// gave nothing leaves the section empty and hidden.
export function renderSystem(info, areas) {
  const cards = statCards(info);
  const gauges = [];
  const facts = [];
  for (const c of cards) {
    const percent = /^\d+ %$/.test(c.value) ? parseInt(c.value, 10) : null;
    const gauge = percent !== null && (c.label === "CPU" || c.label === "Memory" || c.label.startsWith("Disk "));
    if (gauge) {
      const box = el("div", "gauge card");
      const disk = c.label.startsWith("Disk ");
      box.append(ringGauge({ value: percent, label: disk ? "Disk" : c.label, text: c.value, tone: c.level === "na" ? "ok" : c.level }));
      const note = [disk ? c.label.slice(5) : "", c.note].filter(Boolean).join(" · ");
      if (note) box.append(el("span", "muted", note));
      gauges.push(box);
    } else {
      const box = el("div", "card stat");
      box.append(el("span", "muted", c.label), el("strong", "stat-value", c.value));
      if (c.note) box.append(el("span", "muted", c.note));
      facts.push(box);
    }
  }
  areas.host.replaceChildren(...gauges, ...facts);
  const rows = ifaceRows(info);
  const chips = el("ul", "iface-chips");
  for (const r of rows) {
    const up = r.state === "up";
    const li = el("li", "iface" + (r.capture ? " capturing" : ""));
    li.append(el("i", "dot tone-" + (up ? "ok" : "na")), el("strong", "", r.name));
    li.append(el("span", "muted", [r.state, r.speed].filter(Boolean).join(" · ")));
    li.append(el("span", "iface-flow", "↓ " + r.rx + "  ↑ " + r.tx));
    if (r.lost || r.errors) li.append(el("span", "badge warn", `${r.lost} dropped, ${r.errors} errors`));
    if (r.capture) li.append(el("span", "badge ok", r.capture));
    chips.append(li);
  }
  areas.ifaces.replaceChildren(rows.length ? chips : el("p", "muted empty", "No interfaces."));
  areas.hostBox.hidden = !cards.length && !rows.length;
}

const SEVERITY_NAME = { 1: "High", 2: "Medium", 3: "Low", 0: "Unknown" };

// A thin list row with a bar for its share: an application or a device.
function shareRow(name, text, share, tone) {
  const li = el("li", "share");
  const top = el("span", "share-top");
  top.append(el("strong", "", name), el("span", "mono muted", text));
  const track = el("span", "share-track");
  const fill = el("i", "share-fill " + tone);
  fill.style.width = (Math.max(0, Math.min(1, share)) * 100).toFixed(1) + "%";
  track.append(fill);
  li.append(top, track);
  return li;
}

// fillGeo writes where an address is and who owns it on the lines that wait for
// it. The lines are drawn first, with the addresses alone; the answer of the
// server is added when it comes, and a screen that has been drawn again in the
// meantime is not touched (its lines are not in the page any more).
async function fillGeo(geo, lines) {
  if (!geo || geo.mode === "off" || !lines.length) return;
  await geo.ensure(lines.map(([ip]) => ip));
  for (const [ip, line] of lines) {
    const p = geo.parts(ip);
    line.textContent = p ? (p.private ? "private network" : [p.place, p.owner].filter(Boolean).join(" · ")) : "";
    line.hidden = !line.textContent;
  }
}

// creditOf draws the notices that the sources of the databases ask for.
function creditOf(geo) {
  const p = el("p", "muted geo-credit");
  for (const a of (geo && geo.attributions) || []) {
    if (!/^https:\/\//.test(a.url || "")) continue;
    const link = el("a", "link", a.text);
    link.href = a.url;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    p.append(link, " ");
  }
  return p;
}

// renderRemote draws the busiest addresses outside this network with their
// origin and owner. Without flow events, or when the lookup is switched off on
// the server and there is nothing to add, the block hides.
export function renderRemote(conns, areas) {
  if (!areas.remoteBox) return;
  const geo = areas.geo;
  const rows = remotes(conns);
  areas.remoteBox.hidden = !rows.length;
  if (!rows.length) return;
  if (areas.geoMode && geo) {
    areas.geoMode.value = geo.mode;
    areas.geoMode.hidden = geo.enabled === false;
  }
  const list = el("ul", "shares");
  const lines = [];
  rows.forEach((d, i) => {
    const row = shareRow(d.ip, `${humanBytes(d.bytes)} · ${d.flows} flows`, d.share, i === 0 ? "lead" : "");
    const line = el("span", "muted geo-line");
    line.hidden = true;
    row.insertBefore(line, row.querySelector(".share-track"));
    lines.push([d.ip, line]);
    list.append(row);
  });
  areas.remote.replaceChildren(list);
  fillGeo(geo, lines).then(() => areas.remoteCredit && areas.remoteCredit.replaceChildren(creditOf(geo)));
}

const SERIES_TONES = ["c1", "c2", "c3", "c4", "c5", "c6"];

// renderFlows draws the traffic of the newest flows by application, the
// ranking of the applications and the busiest devices. Alerts are dots on the
// time axis. Without flow events the three parts hide.
export function renderFlows(flowRes, alerts, areas, history = null) {
  const conns = connections(flowRes);
  // the stored history when it has traffic in the chosen period, else the newest flows
  const stored = period === "flows" ? null : fromHistory(history);
  const line = stored || timeline(conns);
  const have = !!line && line.values.some((v) => v.some((x) => x > 0));
  if (areas.flowRange) drawPeriods(areas.flowRange, !!stored);
  if (areas.flowGroup) drawGroup(areas.flowGroup, !!stored);
  const mode = stored ? (stored.by === "device" ? "device" : stored.device ? "one" : "app") : "app";
  if (areas.flowTitle) areas.flowTitle.textContent = mode === "device" ? "Traffic by device" : mode === "one" ? `Traffic of ${stored.device} by application` : "Traffic by application";
  if (areas.appsTitle) areas.appsTitle.textContent = mode === "device" ? "Top devices" : mode === "one" ? "Top applications of the device" : "Top applications";
  areas.flowBox.hidden = !have;
  areas.appsBox.hidden = !have;
  areas.talkersBox.hidden = !have;
  if (!have) {
    if (areas.remoteBox) areas.remoteBox.hidden = true;
    return;
  }

  const tones = line.names.map((n, i) => (n === "Other" || n === "Other devices" ? "c6" : SERIES_TONES[i % 5]));
  const fmt = (d) => new Date(d).toLocaleTimeString(dateLocale(), { hour: "2-digit", minute: "2-digit" });
  const markers = (alerts || []).map((a) => ({ index: bucketOf(line, Date.parse(a.time)), severity: a.severity })).filter((m) => m.index >= 0);
  if (stored) {
    const since = new Date(stored.since).toLocaleString(dateLocale(), { dateStyle: "short", timeStyle: "short" });
    const flows = stored.flows.toLocaleString(numberLocale());
    const step = Math.round(stored.width / 60000);
    areas.flowNote.textContent =
      mode === "app"
        ? `Counted since ${since}, ${flows} flows, steps of ${step} min`
        : `Counted since ${since}, ${flows} flow ends (a flow between two devices counts for both), steps of ${step} min`;
  } else {
    const range = `${line.flows} flows, ${fmt(line.from)} to ${fmt(line.to)}`;
    areas.flowNote.textContent = line.flows >= FLOW_LIMIT ? `Newest ${range} (the most the panel keeps)` : `Newest ${range}`;
  }
  areas.flowLegend.replaceChildren(
    ...line.names.map((n, i) => {
      const li = el("li");
      li.append(el("i", "dot tone-" + tones[i]), el("span", "", n));
      return li;
    }),
  );
  areas.flowChart.replaceChildren(
    stackedChart({
      series: line.names.map((n, i) => ({ name: n, tone: tones[i], values: line.values[i] })),
      labels: line.starts.map(fmt),
      markers,
      format: (v) => humanBytes(v),
    }),
  );

  const apps = stored ? stored.totals : ranking(conns);
  const appList = el("ul", "shares");
  apps.forEach((a, i) => {
    const row = shareRow(a.app, humanBytes(a.bytes) + " · " + Math.round(a.share * 100) + " %", a.share, i === 0 ? "lead" : "");
    // in the list of devices a name opens the applications of that device
    if (mode === "device" && a.app !== "Other devices") {
      const name = row.querySelector("strong");
      const b = el("button", "link-button", a.app);
      b.type = "button";
      b.dataset.device = a.app;
      b.title = `Applications of ${a.app}`;
      name.replaceChildren(b);
    }
    appList.append(row);
  });
  areas.apps.replaceChildren(appList);

  const who = talkers(conns);
  const whoList = el("ul", "shares");
  who.forEach((d, i) => whoList.append(shareRow(d.ip, `${humanBytes(d.bytes)} · ${d.flows} flows`, d.share, i === 0 ? "lead" : "")));
  areas.talkers.replaceChildren(who.length ? whoList : el("p", "muted empty", "No private addresses in the newest flows."));
  renderRemote(conns, areas);
}

// drawPeriods keeps the period buttons in step with the choice; a stored
// period with no traffic yet shows the newest flows, and says so in the note.
function drawPeriods(box, usingHistory) {
  if (!box.children.length) {
    for (const [value, text] of PERIODS) {
      const b = el("button", "", text);
      b.type = "button";
      b.dataset.period = value;
      box.append(b);
    }
  }
  for (const b of box.children) b.setAttribute("aria-pressed", b.dataset.period === period ? "true" : "false");
  box.dataset.source = usingHistory ? "history" : "flows";
}

// drawGroup keeps the group buttons in step with the choice: applications or
// devices, and "All devices" to leave the applications of one device. It hides
// with Newest flows, which has no stored devices.
function drawGroup(box, usingHistory) {
  // with nothing stored for the choice made the buttons stay, to get back from it
  box.hidden = period === "flows" || (!usingHistory && !deviceFilter && groupBy === "app");
  if (box.hidden) return;
  const want = [["app", "Applications"], ["device", "Devices"]];
  if (deviceFilter) want.push(["clear", "All devices"]);
  box.replaceChildren(
    ...want.map(([value, text]) => {
      const b = el("button", "", text);
      b.type = "button";
      b.dataset.group = value;
      if (value !== "clear") b.setAttribute("aria-pressed", value === groupBy && !(value === "app" && deviceFilter) ? "true" : "false");
      return b;
    }),
  );
}

// renderTraffic draws the packet rate and the drop rate of the last hour,
// the same cards as the Metrics screen. Without metrics the block hides.
export function renderTraffic(res, areas) {
  const defs = SERIES.filter((d) => d.name === "pps" || d.name === "drops");
  const ok = res && res.series && defs.every((d) => res.series[d.name]);
  areas.trafficBox.hidden = !ok;
  if (ok) areas.traffic.replaceChildren(...defs.map((d) => seriesCard(d, res.series[d.name], res)));
}

// renderGlance fills the number cards, the "needs attention" list, the
// severity split and the latest alerts. A source that did not answer is null
// and its part is left out; the whole block hides when nothing is left.
export function renderGlance({ status, system, mode, eve }, areas, now = Date.now()) {
  const alerts = alertsOf(eve);
  const cards = stateCards({ status, system, mode, alerts, now });
  areas.cards.replaceChildren(
    ...cards.map((c) => {
      const card = el("div", "card kpi");
      const label = el("span", "kpi-label muted");
      if (c.level !== "na") label.append(el("i", "dot tone-" + c.level));
      label.append(c.label);
      card.append(label, el("strong", "kpi-value", c.value));
      if (c.note) card.append(el("span", "muted", c.note));
      return card;
    }),
  );
  const warn = status ? warningItems({ status, system, health: status.health }) : [];
  const head = el("div", "section-head");
  head.append(el("h2", "", "Needs attention"), el("span", "muted", warn.length === 1 ? "1 item" : `${warn.length} items`));
  const list = el("ul", "inventory");
  for (const { text: w, tone, link: to } of warn) {
    const link = to ? el("a", "link", to.label) : null;
    if (link) link.href = to.href;
    list.append(row(tone, w, "", link));
  }
  areas.warnings.replaceChildren(head, list);
  areas.warnings.hidden = !warn.length;

  const day = alerts ? since(alerts, DAY_MS, now) : [];
  if (alerts) {
    const c = severityCounts(day);
    const parts = [
      [1, c.high],
      [2, c.medium],
      [3, c.low],
      [0, c.unknown],
    ];
    const total = parts.reduce((n, p) => n + p[1], 0);
    const bar = el("div", "sev-split");
    for (const [sev, n] of parts) {
      if (!n) continue;
      const seg = el("i", "sev-seg sev-" + sev);
      seg.style.flexGrow = String(n);
      bar.append(seg);
    }
    const legend = el("ul", "legend-row");
    for (const [sev, n] of parts) {
      const li = el("li");
      li.append(el("i", "dot sev-" + sev), el("span", "", SEVERITY_NAME[sev] + " " + n));
      legend.append(li);
    }
    const last24 = alerts.length >= ALERT_LIMIT ? `Last 24 hours, of the latest ${ALERT_LIMIT}` : "Last 24 hours";
    areas.severity.replaceChildren(el("p", "muted", last24), total ? bar : el("span"), legend);
    const latest = alerts.slice(0, 6);
    const items = el("ul", "alert-list");
    const geoLines = [];
    for (const a of latest) {
      const li = el("li", "alert sev-" + a.severity);
      const main = el("span", "alert-main");
      const path = [a.src && a.dst ? a.src + " → " + a.dst + (a.dport ? ":" + a.dport : "") : "", a.proto, a.app].filter(Boolean).join(" · ");
      main.append(el("strong", "", a.signature || a.text), el("span", "muted mono", path));
      // where the other end is and who owns it, added when the lookup answers
      const far = remoteEnd(a.src, a.dst);
      if (far) {
        const line = el("span", "muted geo-line");
        line.hidden = true;
        main.append(line);
        geoLines.push([far, line]);
      }
      const side = el("span", "alert-side");
      if (a.category) side.append(el("span", "tag", a.category));
      side.append(el("span", "muted mono", (SEVERITY_NAME[a.severity] || "").toLowerCase() + (a.time ? " · " + ago(a.time, now) : "")));
      li.append(main, side);
      items.append(li);
    }
    areas.recent.replaceChildren(latest.length ? items : el("p", "muted empty", "No alerts yet."));
    fillGeo(areas.geo, geoLines);
  }
  areas.alertsBox.hidden = !alerts;
  areas.glanceBox.hidden = !cards.length;
}

// bindSystemToggle shows or hides the system metrics behind one button and
// remembers the choice; a browser that refuses storage still works.
export function bindSystemToggle(button, box, storage) {
  if (!button || !box) return;
  const read = () => {
    try {
      return storage.getItem(SYSTEM_KEY) === "1";
    } catch {
      return false;
    }
  };
  const set = (open) => {
    box.hidden = !open;
    button.setAttribute("aria-expanded", open ? "true" : "false");
    // The page tells the server (prefs.js); a page without events has nothing to tell.
    if (typeof CustomEvent === "function" && globalThis.dispatchEvent) {
      globalThis.dispatchEvent(new CustomEvent("dpistack:pref", { detail: { key: "system_box", value: open ? "1" : "0" } }));
    }
    try {
      storage.setItem(SYSTEM_KEY, open ? "1" : "0");
    } catch {
      /* the choice is not kept */
    }
  };
  const open = read();
  box.hidden = !open;
  button.setAttribute("aria-expanded", open ? "true" : "false");
  button.addEventListener("click", () => set(box.hidden));
}

// start polls while the tab is visible and the screen is shown, and stops
// otherwise, so a closed or hidden panel costs no work. It returns stop().
export function start(api, areas, onError) {
  let timer = null;
  let running = true;
  const seq = tickets();
  try {
    bindSystemToggle(areas.systemToggle, areas.systemBox, globalThis.localStorage);
  } catch {
    /* no storage */
  }

  refresh = () => {
    if (timer !== null) clearTimeout(timer);
    tick();
  };
  // what is shown beside a remote address is a setting of the user
  if (areas.geoMode && areas.geo) {
    areas.geoMode.onchange = () => {
      areas.geo.setMode(areas.geoMode.value);
      refresh();
    };
  }
  // the group buttons, and a device in the list of devices
  if (areas.flowGroup) {
    areas.flowGroup.onclick = (e) => {
      const b = e.target.closest && e.target.closest("button[data-group]");
      if (!b) return;
      const g = b.dataset.group;
      if (g === "clear") {
        deviceFilter = "";
        groupBy = "device";
      } else if (g !== groupBy || deviceFilter) {
        groupBy = g;
        deviceFilter = "";
      } else return;
      refresh();
    };
  }
  if (areas.apps) {
    areas.apps.onclick = (e) => {
      const b = e.target.closest && e.target.closest("button[data-device]");
      if (!b) return;
      deviceFilter = b.dataset.device;
      groupBy = "app";
      refresh();
    };
  }
  // a click on a period asks for the chart again at once, not at the next poll
  if (areas.flowRange) {
    areas.flowRange.onclick = (e) => {
      const b = e.target.closest && e.target.closest("button[data-period]");
      if (!b || b.dataset.period === period) return;
      period = b.dataset.period;
      if (timer !== null) clearTimeout(timer);
      tick();
    };
  }

  async function tick() {
    timer = null;
    const ticket = seq.next();
    if (!running || document.hidden) return;
    try {
      const status = await api("/api/status");
      if (!running || !seq.current(ticket)) return;
      render(status, areas);
      areas.error.textContent = "";
      // The other parts are extra: when one fails the rest of the screen
      // stays, and only a 401 signs the user out.
      const extra = await Promise.allSettled([api("/api/system"), api("/api/mode"), api("/api/eve?type=alert&limit=" + ALERT_LIMIT), api("/api/metrics?range=1h"), api("/api/eve?type=flow&limit=" + FLOW_LIMIT), period === "flows" ? Promise.resolve(null) : api(historyUrl())]);
      if (!running || !seq.current(ticket)) return;
      const unauth = extra.find((r) => r.status === "rejected" && r.reason && r.reason.status === 401);
      if (unauth) return onError(unauth.reason);
      const [system, mode, eve, traffic, flows, history] = extra.map((r) => (r.status === "fulfilled" ? r.value : null));
      if (system) renderSystem(system, areas);
      else areas.hostBox.hidden = true;
      renderGlance({ status, system, mode, eve }, areas);
      renderTraffic(traffic, areas);
      renderFlows(flows, alertsOf(eve), areas, history);
    } catch (err) {
      if (!running || !seq.current(ticket)) return;
      if (err.status === 401) return onError(err);
      areas.error.textContent = err.message;
    }
    if (running && seq.current(ticket)) timer = setTimeout(tick, POLL_MS);
  }

  function onVisible() {
    if (!document.hidden && running && timer === null) tick();
  }

  document.addEventListener("visibilitychange", onVisible);
  tick();
  return () => {
    running = false;
    clearTimeout(timer);
    document.removeEventListener("visibilitychange", onVisible);
  };
}
