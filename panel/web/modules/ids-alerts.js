// The EVE reader keeps a bounded window. Its alert records are distinct
// from watchdog notifications and do not establish which rules would drop.
import { chip } from "./pivot.js";
import { isIP } from "./search.js";
import { numberLocale } from "./i18n.js";
import { alertsOf, severityCounts } from "./overview-model.js";

const DAY = 24 * 60 * 60 * 1000;
const LIMIT = 500;

export function alertURL(now, days = 1) {
  return "/api/eve?type=alert&limit=" + LIMIT + "&since=" + encodeURIComponent(new Date(now - days * DAY).toISOString());
}

export function recentAlerts(res, now) {
  if (res?.available === false) return { error: "The event view is off." };
  if (res?.file_present === false) return { error: "eve.json does not exist yet: Suricata has not created it." };
  if (!Array.isArray(res?.events)) return { error: "No data" };
  const events = res.events.filter((row) => {
    const time = Date.parse(row?.time);
    return time >= now - DAY && time <= now && row.type === "alert" && row.event?.alert;
  });
  const alerts = alertsOf({ events });
  return { alerts, counts: severityCounts(alerts), limited: events.length >= LIMIT };
}

// Input is newest first. Keep the newest description when the same SID
// appears under different names. Neither endpoint implies responsibility.
export function rankings(alerts) {
  const rules = new Map();
  const hosts = new Map();
  function add(map, key, description = "") {
    if (!map.has(key)) map.set(key, { key, description, count: 0 });
    map.get(key).count++;
  }
  for (const a of alerts) {
    if (Number.isSafeInteger(a.sid) && a.sid > 0) add(rules, a.sid, a.signature);
    for (const ip of new Set([a.src, a.dst])) {
      if (typeof ip === "string" && isIP(ip)) add(hosts, ip);
    }
  }
  // Stable sorting puts the more recently seen item first on a tie.
  const top = (map) => [...map.values()].sort((a, b) => b.count - a.count).slice(0, 5);
  return { rules: top(rules), hosts: top(hosts) };
}

function item(tag, text) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  return node;
}

function list(title, kind, rows) {
  const box = item("section");
  box.className = "card";
  box.append(item("h3", title));
  if (!rows.length) {
    box.append(item("p", "No data"));
    return box;
  }
  const table = item("table");
  const head = item("tr");
  head.append(item("th", kind === "sid" ? "Rule" : "Hosts"), item("th", "Alerts"));
  table.append(head);
  for (const row of rows) {
    const tr = item("tr");
    const td = item("td");
    td.append(chip(document, kind, row.key));
    if (row.description) td.append(item("span", row.description));
    tr.append(td, item("td", row.count.toLocaleString(numberLocale())));
    table.append(tr);
  }
  box.append(table);
  return box;
}

export function renderRankings(area, summary) {
  area.hidden = !summary?.alerts?.length;
  if (area.hidden) return area.replaceChildren();
  const { rules, hosts } = rankings(summary.alerts);
  const note = item("p", "Based on the same 24 hour alert sample. Each address counts once per alert, as source or destination. Choose a rule or address to search Events.");
  note.className = "muted";
  area.replaceChildren(list("Top alerting rules", "sid", rules), list("Hosts in alerts", "ip", hosts), note);
}
