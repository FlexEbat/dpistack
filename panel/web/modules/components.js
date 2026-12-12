// The Components screen: state of every component and its control buttons.
import { tickets } from "./poll.js";
import { databaseCard } from "./geo-model.js";
import { creditOf } from "./geo.js";

const POLL_MS = 10000;
const STATE = { active: "running", inactive: "stopped", failed: "failed", absent: "not installed" };
const VERB = { start: "Start", stop: "Stop", restart: "Restart" };
const VERB_ASK = { start: "Start", stop: "Stop", restart: "Restart" };

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// act asks for confirmation, runs the action and returns the message to
// show, or null when the person said no. The panel's own stop and restart
// need a second, separate confirmation that the server demands (409 with
// confirm_required).
async function act(api, id, action) {
  if (!confirm(`${VERB_ASK[action]} component "${id}"?`)) return null;
  const path = `/api/components/${encodeURIComponent(id)}/${action}`;
  try {
    const res = await api(path, { method: "POST" });
    return res.output || "Done";
  } catch (err) {
    if (err.status !== 409) throw err;
    if (!confirm("This affects the panel itself and the connection will drop. Continue?")) return null;
    const res = await api(path + "?confirm=yes", { method: "POST" });
    return res.output || "Done";
  }
}

async function reload(api) {
  if (!confirm("Reload Suricata rules without stopping it?")) return null;
  const res = await api("/api/suricata/reload", { method: "POST" });
  return res.output || "Rules reloaded";
}

async function updateGeo(api) {
  if (!confirm("Download the GeoIP databases now?")) return null;
  const res = await api("/api/geoip/update", { method: "POST" });
  return res.output || "GeoIP databases updated";
}

// What each component is for, in a few words, so a name like "watch" says
// something to a person who did not read the manual.
export const ABOUT = {
  suricata: "Traffic inspection engine",
  evebox: "Alert and event browser",
  ntopng: "Traffic analytics",
  redis: "Store for ntopng and the event queue",
  victoriametrics: "Metrics storage",
  prometheus: "Metrics storage",
  node_exporter: "Host metrics",
  grafana: "Metric dashboards",
  panel: "This control panel",
  watch: "Service watcher",
  rules: "Rule updates",
};

// toneOf maps the state of a unit to the colour of its dot and its left edge.
export function toneOf(state) {
  if (state === "active") return "ok";
  if (state === "failed") return "crit";
  if (state === "inactive") return "warn";
  return "na";
}

// needsReason tells whether a card offers "Why?": a part that is meant to run
// and does not. A part that is not installed, or was switched off, is not a fault.
export function needsReason(c) {
  return Boolean(c.enabled) && (c.state === "failed" || c.state === "inactive");
}

// reasonText is what the card shows for the answer of /api/diagnose/{id}.
export function reasonText(res) {
  const text = String(res?.text ?? "").trim();
  return text || "Nothing was reported for this part.";
}

// why asks for the reason of one part, or hides it when it is shown already.
// The answers are kept in areas.reasons, because the cards are drawn again at
// every refresh.
async function why(api, areas, id) {
  if (areas.reasons.has(id)) {
    areas.reasons.delete(id);
    return null;
  }
  areas.reasons.set(id, reasonText(await api(`/api/diagnose/${encodeURIComponent(id)}`)));
  return null;
}

export function render(status, areas, run) {
  const grid = el("div", "comp-grid");
  for (const c of status.components) {
    const card = el("article", `comp tone-${toneOf(c.state)}`);
    card.dataset.component = c.id;
    const top = el("div", "comp-top");
    top.append(el("i", "dot"), el("h3", "", c.id), el("span", "comp-state", STATE[c.state] || c.state));
    card.append(top);
    if (ABOUT[c.id]) card.append(el("p", "comp-about", ABOUT[c.id]));
    card.append(el("p", "comp-version", c.version ? `Version ${c.version}` : "No version reported"));
    const actions = el("div", "actions");
    const verbs = c.state === "absent" ? [] : c.state === "active" ? ["restart", "stop"] : ["start"];
    for (const verb of verbs) {
      const b = el("button", "", VERB[verb]);
      b.type = "button";
      b.addEventListener("click", () => run(() => act(areas.api, c.id, verb)));
      actions.append(b);
    }
    if (c.id === "suricata" && c.state === "active") {
      const b = el("button", "", "Reload rules");
      b.type = "button";
      b.addEventListener("click", () => run(() => reload(areas.api)));
      actions.append(b);
    }
    if (needsReason(c)) {
      const b = el("button", "", areas.reasons.has(c.id) ? "Hide the reason" : "Why?");
      b.type = "button";
      b.addEventListener("click", () => run(() => why(areas.api, areas, c.id)));
      actions.append(b);
    } else {
      areas.reasons.delete(c.id); // it runs again, or is gone: the old reason is stale
    }
    card.append(actions);
    if (areas.reasons.has(c.id)) card.append(el("pre", "comp-reason result", areas.reasons.get(c.id)));
    grid.append(card);
  }
  areas.list.replaceChildren(grid);
}

// renderDatabases draws the card of the GeoIP databases under the components:
// the source and state of each database, how old the set is and the notices
// its sources ask for. The databases renew themselves by a timer, so the card
// reports and does not ask for anything. Without the lookup it hides.
export function renderDatabases(info, areas, update = null, nowSec = Date.now() / 1000) {
  if (!areas.databases) return;
  const v = databaseCard(info, nowSec);
  areas.databases.hidden = !v;
  if (!v) return areas.databases.replaceChildren();
  const card = el("article", `comp tone-${v.tone}`);
  card.dataset.component = "geoip";
  const top = el("div", "comp-top");
  top.append(el("i", "dot"), el("h3", "", "GeoIP databases"), el("span", "comp-state", v.state));
  card.append(top, el("p", "comp-about", "Where an address is and who owns it, read from files on this host"));
  const list = el("ul", "comp-db");
  for (const r of v.rows) {
    const li = el("li");
    li.append(el("span", "", r.label), ": ", el("span", "", r.open ? r.source || "in use" : "none"));
    list.append(li);
  }
  card.append(list);
  const age = v.days === null ? "never" : v.days === 0 ? "today" : v.days === 1 ? "yesterday" : `${v.days} days ago`;
  const when = el("p", "comp-version");
  when.append(el("span", "", "Updated"), ": ", el("span", "", age));
  card.append(when);
  if (v.error) card.append(el("pre", "comp-reason result", v.error));
  card.append(el("p", "muted", "A timer renews the databases."));
  if (update) {
    const go = el("button", "", "Update now");
    go.type = "button";
    go.addEventListener("click", async () => {
      go.disabled = true;
      try {
        await update();
      } finally {
        go.disabled = false;
      }
    });
    card.append(go);
  }
  const credit = creditOf({ attributions: info.attributions });
  if (credit.childNodes.length) card.append(credit);
  areas.databases.replaceChildren(card);
}

// start polls while the tab is visible, refreshes at once after an action,
// and returns stop().
export function start(api, areas, onError) {
  let timer = null;
  let running = true;
  const seq = tickets();
  areas = { ...areas, api, reasons: new Map() };

  async function refresh() {
    clearTimeout(timer);
    timer = null;
    const ticket = seq.next();
    if (!running || document.hidden) return;
    try {
      const status = await api("/api/status");
      if (!running || !seq.current(ticket)) return;
      render(status, areas, run);
      // the databases are a card of their own; a failure to read them leaves the components as they are
      api("/api/geoip")
        .then((info) => running && seq.current(ticket) && renderDatabases(info, areas, () => run(() => updateGeo(api))))
        .catch(() => {});
    } catch (err) {
      if (!running || !seq.current(ticket)) return;
      if (err.status === 401) return onError(err);
      areas.error.textContent = err.message;
    }
    if (running && seq.current(ticket)) timer = setTimeout(refresh, POLL_MS);
  }

  async function run(action) {
    areas.error.textContent = "";
    areas.message.textContent = "";
    try {
      const text = await action();
      if (text) areas.message.textContent = text;
    } catch (err) {
      if (err.status === 401) return onError(err);
      areas.error.textContent = err.message;
    }
    refresh();
  }

  function onVisible() {
    if (!document.hidden && running && timer === null) refresh();
  }

  document.addEventListener("visibilitychange", onVisible);
  refresh();
  return () => {
    running = false;
    clearTimeout(timer);
    document.removeEventListener("visibilitychange", onVisible);
  };
}
