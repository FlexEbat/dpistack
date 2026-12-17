// The current rules are a what-if estimate. IDS records allowed traffic
// even for a drop rule. Never infer a rule action from the alert message.
import { isIP } from "./search.js";

const DAY = 86400000;

export function reviewEvents(res, now) {
  if (!Array.isArray(res?.events) || res.available === false || res.file_present === false) return null;
  return res.events.filter((row) => {
    const t = Date.parse(row?.time);
    return row?.type === "alert" && row.event?.alert && t <= now && t >= now - 7 * DAY;
  });
}

export async function describe(api, events, current) {
  const ids = [...new Set(events.map((e) => e.event.alert.signature_id)
    .filter((id) => Number.isSafeInteger(id) && id > 0 && id <= 4294967295))];
  const rules = new Map();
  for (let i = 0; i < ids.length && current(); i += 20) {
    const batch = ids.slice(i, i + 20);
    const res = await api("/api/rules/describe?sids=" + batch.join(","));
    if (!Array.isArray(res?.rules)) break;
    for (const rule of res.rules) {
      if (batch.includes(rule?.sid) && typeof rule.action === "string" && typeof rule.enabled === "boolean") rules.set(rule.sid, rule);
    }
  }
  return rules;
}

function totals() {
  return { hits: 0, day: 0, hosts: new Set(), flows: new Set(), unknown: 0 };
}

export function review(events, rules, now) {
  const all = totals();
  const rows = new Map();
  let unresolved = 0;
  for (const row of events) {
    const e = row.event;
    const rule = rules.get(e.alert.signature_id);
    if (!rule) { unresolved++; continue; }
    if (!rule.enabled || rule.action !== "drop") continue;
    if (!rows.has(rule.sid)) rows.set(rule.sid, { ...totals(), sid: rule.sid, title: rule.msg });
    for (const group of [all, rows.get(rule.sid)]) {
      group.hits++;
      if (Date.parse(row.time) >= now - DAY) group.day++;
      if (typeof e.src_ip === "string" && isIP(e.src_ip)) group.hosts.add(e.src_ip);
      if (Number.isSafeInteger(e.flow_id) && e.flow_id > 0) group.flows.add(e.flow_id);
      else group.unknown++;
    }
  }
  return { all, unresolved, rows: [...rows.values()].sort((a, b) => b.hits - a.hits || a.sid - b.sid) };
}

function el(tag, text) {
  const n = document.createElement(tag);
  n.textContent = text;
  return n;
}

export function renderReview(area, result) {
  if (!result) return area.replaceChildren(el("p", "No data"));
  const table = document.createElement("table");
  const head = document.createElement("tr");
  for (const title of ["Rule", "Alerts in 24 hours", "Alerts in 7 days", "Known flows", "Source addresses"]) head.append(el("th", title));
  table.append(head);
  for (const row of [result.all, ...result.rows.slice(0, 10)]) {
    const tr = document.createElement("tr");
    tr.append(el("th", row.sid ? [row.sid, row.title].join(" · ") : "All matching rules"));
    for (const n of [row.day, row.hits, row.flows.size, row.hosts.size]) tr.append(el("td", String(n)));
    table.append(tr);
  }
  area.replaceChildren(table);
  for (const [label, n] of [["Alerts without a known rule action", result.unresolved], ["Matching alerts without a usable flow ID", result.all.unknown]]) {
    if (n) {
      const note = el("p", label);
      note.append(el("strong", " · " + n));
      area.append(note);
    }
  }
}
