import { dateLocale } from "./i18n.js";
import { chip, pivotsOf } from "./pivot.js";
import { fillGeo } from "./geo.js";
import { stateWord, severityWord, severityLevel, stateDetail, seenText } from "./alertcenter-model.js";
import * as range from "./range.js";
import { notifications } from "./notifications.js";

export function techniqueCounts(rows) {
  const counts = new Map();
  for (const row of rows) {
    if (row.source !== "suricata") continue;
    for (const id of new Set(row.techniques?.length ? row.techniques : ["untagged"])) {
      counts.set(id, (counts.get(id) || 0) + (row.range_count ?? 0));
    }
  }
  return counts;
}

const byId = id => document.getElementById("ac-" + id);
function el(tag, text, cls) {
  const n = document.createElement(tag);
  if (text != null) n.textContent = text;
  if (cls) n.className = cls;
  return n;
}
import { setDraft, fromEvent } from "./exceptions-model.js";

function button(label, fn) {
  const b = el("button", label, "small");
  b.onclick = fn;
  return b;
}

export function workspace(api, areas, me, options, fail, refresh, act, actions) {
  const { perms, showView, runSearch, geo } = options;
  const period = byId("period"), detail = byId("detail"), grid = byId("grid"), routing = byId("routing");
  let list = [], coverage = {}, catalog, selected, technique, ips = false, rules = false, active = true;
  let tab = "inbox", last = "";
  period.value = range.current() || "24h";
  period.onchange = refresh;
  const unsubscribe = range.subscribe(value => { period.value = value || "24h"; refresh(); });
  const tabs = ["inbox", "matrix", "behaviour", "notifications"];
  const findings = byId("findings");
  let generation = 0;
  async function behaviour() {
    const current = ++generation;
    const toolbar = el("div", null, "toolbar");
    toolbar.append(el("h3", "Behaviour checks"), button("Refresh", behaviour));
    if (perms.includes("settings.edit")) toolbar.append(button("Thresholds", () => options.stage({}, "BEHAVIOUR_")));
    findings.replaceChildren(toolbar, el("p", "These checks look for traffic patterns in stored flows. A finding is a lead to investigate.", "muted"));
    try {
      const result = await api("/api/behaviour");
      if (!active || current !== generation || tab !== "behaviour") return;
      if (!result.available) findings.append(el("p", "Checks are waiting for the flow store and settings.", "muted"));
      const names = {device:"New device",country:"New country",scan:"Scan",dns:"DNS tunnelling hint",upload:"Large upload",beacon:"Beaconing",tls:"Old TLS version"};
      const table = el("table");
      const head = el("tr");
      for (const h of ["Check name", "Latest finding", "24 hours", "State"]) head.append(el("th", h));
      table.append(head);
      for (const check of result.checks) {
        const tr = el("tr");
        const latest = el("td");
        if (check.key) {
          latest.append(button(check.detail, () => {
            technique = null;
            selected = check.key;
            areas.state.value = areas.assignee.value = areas.severity.value = "";
            areas.source.value = "behaviour";
            period.value = "7d";
            open("inbox");
            selected = check.key;
            refresh();
          }), el("div", new Date(check.latest).toLocaleString(dateLocale()), "muted"));
        } else latest.textContent = "—";
        const state = !result.available ? "Unavailable" : !check.enabled ? "Off" : check.name === "country" && !result.geo ? "Needs GeoIP" : "On";
        const count = el("td");
        count.append(el("span", "24 hours", "finding-period"), String(check.count));
        tr.append(el("th", names[check.name]), latest, count, el("td", state));
        table.append(tr);
      }
      const wrap = el("div", null, "table-wrap");
      wrap.append(table);
      findings.append(wrap);
    } catch (error) {
      if (active && current === generation) fail(error);
    }
  }
  function open(name) {
    tab = name;
    for (const t of tabs) byId(t).setAttribute("aria-pressed", String(t === name));
    byId("incoming").hidden = name !== "inbox";
    grid.hidden = name !== "matrix";
    period.hidden = name === "notifications" || name === "behaviour";
    findings.hidden = name !== "behaviour";
    if (!findings.hidden) behaviour();
    routing.hidden = name !== "notifications";
    if (!routing.hidden && !routing.childElementCount) notifications(api, routing, options, fail);
    render();
  }
  for (const t of tabs) byId(t).onclick = () => open(t);
  byId("group").onchange = render;
  byId("clear").onclick = () => { technique = null; render(); };
  routing.replaceChildren();
  detail.replaceChildren();
  open("inbox");
  if (options.showView) api("/vendor/attack.json").then(data => { if (active) { catalog = data; render(); } }).catch(fail);
  if (perms.includes("ips.manage")) api("/api/ips").then(data => { if (active) { ips = data.mode === "ips"; render(); } }).catch(fail);

  function show(a) {
    detail.replaceChildren();
    if (!a) return;
    const c = a.context || {}, sid = a.key.split(":")[1];
    const toolbar = actions(a);
    detail.append(el("h3", a.title), el("p", stateWord(a.state)), el("p", stateDetail({ ...a, by: null, note: null })), toolbar,
      el("h4", "Why it fired"), el("p", a.detail || a.key), el("p", seenText({ ...a, count: a.range_count ?? a.count }), "muted"));
    if (a.by) detail.append(el("span", "User"), " ", el("strong", a.by), el("br"));
    if (a.note) detail.append(el("p", a.note));
    if (a.assignee) detail.append(el("span", "Assigned to"), " ", el("strong", a.assignee), el("br"));
    if (a.first_seen) detail.append(el("span", "First seen"), " ", document.createTextNode(a.first_seen));
    if (a.source === "behaviour" && c.src_ip) {
      const links = el("div", null, "toolbar");
      links.append(el("strong", "Behaviour"), button("Investigate host", () => runSearch(`ip:${c.src_ip}`)));
      if (perms.includes("rules.edit")) links.append(button("Create exception", () => {
        setDraft({kind:"suppress", behaviour:sid, sid:"", scope:"one", side:"src", ip:c.src_ip, expiry:"default"});
        location.hash="#exceptions";
      }));
      detail.append(links);
    }
    if (a.source === "suricata") {
      const tags = el("div", null, "toolbar");
      for (const id of a.techniques || []) {
        const tech = catalog?.techniques?.[id];
        tags.append(button([id, tech?.name, tech?.tactics.map(k => catalog.tactics[k]).join(", ")].filter(Boolean).join(" · "), () => filter(id)));
      }
      detail.append(tags, el("h4", "Who and where"));
      const pivots = el("div", null, "toolbar");
      for (const p of pivotsOf({ ...c, alert: { signature_id: Number(sid) } })) pivots.append(chip(document, p.kind, p.value));
      detail.append(el("p", [c.src_ip, c.src_port, "→", c.dest_ip, c.dest_port, c.proto].filter(Boolean).join(" ")), pivots);
      const lines = [c.src_ip, c.dest_ip].filter(Boolean).map(ip => [ip, el("p", "", "muted")]);
      for (const [, line] of lines) detail.append(line);
      fillGeo(geo, lines).catch(fail);
      if (c.payload_printable) detail.append(el("h4", "Payload · may contain private data"), el("pre", c.payload_printable, "log"));
      detail.append(el("h4", "Around this alert"));
      for (const [label, value] of [["Same flow", c.same_flow], ["Same host in one hour", c.host_hour], ["Source hosts in recent events", c.hosts], ["This rule over seven days", a.count_7d]]) {
        const row = el("div");
        row.append(el("span", label), " · ", el("strong", value ?? "—"));
        detail.append(row);
      }
      const links = el("div", null, "toolbar");
      if (c.src_ip) links.append(button("Investigate host", () => runSearch(`ip:${c.src_ip}`)));
      function go(view, input, value) {
        showView(view, () => {
        if (view === "rules") document.getElementById("rules-tab-find").click();
        const field = document.getElementById(input);
        field.value = value;
        field.focus();
        if (view === "rules") document.getElementById("rules-search").click();
        });
      }
      if (perms.includes("rules.edit")) links.append(button("Create exception", () => {
        setDraft(fromEvent({type:"alert",event:{...c,alert:{signature_id:Number(sid),signature:a.title}}}));
        location.hash="#exceptions";
      }), button("Review rule to disable", () => go("rules", "rules-q", sid)));
      if (ips && c.src_ip) links.append(button("Block in IPS", () => go("ips", "ips-host-address", c.src_ip)));
      detail.append(links);
    }
    detail.append(el("h4", "Notes"));
    for (const n of a.notes || []) detail.append(el("p", [n.ts, n.by, n.note].join(" · ")));
    if (act) detail.append(button("Add a note", () => {
      if (!areas.note.value.trim()) return areas.note.focus();
      act("note", a.key);
    }));
  }

  function filter(id) {
    technique = id;
    for (const k of ["state", "source", "severity", "assignee"]) areas[k].value = "";
    open("inbox");
  }
  function matrix() {
    if (!catalog?.techniques) { grid.replaceChildren(); return; }
    const counts = techniqueCounts(list);
    const columns = el("div", null, "ac-columns");
    const toggle = button(rules ? "Alert counts" : "Rule coverage", () => { rules = !rules; matrix(); });
    const untagged = button("Untagged", () => filter("untagged"));
    untagged.append(" · ", el("strong", counts.get("untagged") || 0));
    untagged.hidden = rules;
    const data = rules ? new Map(Object.entries(coverage)) : counts;
    const max = Math.max(1, ...data.values());
    for (const [key, title] of [...Object.entries(catalog.tactics), ["other", "Other"]]) {
      const column = el("section");
      column.append(el("h3", title));
      const ids = key === "other" ? [...data.keys()].filter(id => !catalog.techniques[id] && id !== "untagged") :
        Object.keys(catalog.techniques).filter(id => catalog.techniques[id].tactics.includes(key));
      for (const id of ids.sort((a, b) => (data.get(b) || 0) - (data.get(a) || 0))) {
        const count = data.get(id) || 0;
        const b = button(id, () => filter(id));
        b.append(el("strong", count), el("span", catalog.techniques[id]?.name));
        b.dataset.heat = String(Math.ceil(count * 4 / max));
        column.append(b);
      }
      if (ids.length) columns.append(column);
    }
    grid.replaceChildren(toggle, untagged, el("p", rules ? "Enabled rules by technique. A gap in coverage does not imply safety." : "Only techniques tagged by the rule are counted. Select a technique to open the inbox.", "muted"), columns);
  }
  function render() {
    if (tab === "matrix") return matrix();
    if (tab !== "inbox") return;
    const clear = byId("clear");
    clear.hidden = !technique;
    clear.textContent = technique ? `× ${technique}` : "";
    const counts = byId("counts");
    counts.replaceChildren();
    for (const state of ["new", "mine", "acknowledged", "snoozed", "resolved"]) {
      const mine = state === "mine";
      const b = button(mine ? "Mine" : stateWord(state), () => {
        areas.state.value = mine ? "" : state;
        areas.assignee.value = mine ? "mine" : "";
        render();
      });
      b.append(" ", el("strong", list.filter(a => mine ? a.assignee === me : a.state === state).length));
      counts.append(b);
    }
    const assignee = areas.assignee.value;
    const rows = list.filter(a => ["state","severity","source"].every(k => !areas[k].value || areas[k].value === a[k]) &&
      (!assignee || (assignee === "mine" ? a.assignee === me : !a.assignee)) &&
      (!technique || (a.source === "suricata" && (technique === "untagged" ? !a.techniques?.length : a.techniques?.includes(technique)))));
    const chosen = rows.find(a => a.key === selected) || rows[0];
    selected = chosen?.key;
    areas.list.replaceChildren();
    if (!rows.length) areas.list.append(el("p", "No alerts match.", "muted"));
    const groups = new Map();
    for (const a of rows) {
      const host = byId("group").value === "source" ? a.context?.src_ip || a.source : "";
      if (!groups.has(host)) groups.set(host, []);
      groups.get(host).push(a);
    }
    for (const [host, items] of groups) {
      if (host) areas.list.append(el("h3", host));
      for (const a of items) {
        const b = button("", () => { selected = a.key; render(); if (innerWidth < 900) detail.scrollIntoView({block:"start"}); });
        b.className = "ac-item";
        b.setAttribute("aria-pressed", String(selected === a.key));
        const c = a.context || {};
        b.append(el("span", severityWord(a.severity), "badge " + severityLevel(a.severity)), el("strong", a.title),
          el("span", a.range_count == null ? "" : `×${a.range_count}`), el("small", [c.src_ip, c.dest_ip, a.assignee, a.last_seen?.slice(0,16)].filter(Boolean).join(" · ")));
        areas.list.append(b);
      }
    }
    show(chosen);
  }
  return { period, render, update(data) {
    const sig = JSON.stringify(data.alerts) + JSON.stringify(data.coverage);
    if (sig === last) return;
    last = sig;
    list = data.alerts || [];
    coverage = data.coverage || {};
    render();
  }, stop() { active = false; unsubscribe(); } };
}
