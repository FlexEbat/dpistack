import { humanBytes } from "./system.js";
import { dateLocale, numberLocale } from "./i18n.js";

function cell(tag, text) {
  const node = document.createElement(tag);
  node.textContent = text;
  return node;
}

export function showStorage(root, info) {
  root.hidden = !info.days;
  if (root.hidden) return;
  const summary = cell("summary", "Event history and disk use");
  const totals = document.createElement("div");
  totals.className = "toolbar";
  function item(label, value) {
    const box = document.createElement("div");
    box.append(cell("div", label), cell("strong", value));
    totals.append(box);
  }
  const time = (stamp) => stamp ? new Date(stamp).toLocaleString(dateLocale()) : "—";
  item("Oldest event", time(info.first));
  item("Newest event", time(info.last));
  item("Stored events", info.rows.toLocaleString(numberLocale()));
  item("Used", humanBytes(info.bytes));
  item("Disk limit", humanBytes(info.max_bytes));
  item("Free on disk", humanBytes(info.free_bytes));
  item("Retention in hours", info.max_hours.toLocaleString(numberLocale()));
  item("Days until disk limit at this rate", info.days_left?.toLocaleString(numberLocale(), {maximumFractionDigits: 1}) ?? "—");
  const table = document.createElement("table");
  const header = document.createElement("tr");
  for (const title of ["Day (UTC)", "Rows", "File size"]) header.append(cell("th", title));
  table.append(header);
  for (const d of [...info.days].reverse()) {
    const row = document.createElement("tr");
    row.append(cell("td", d.date), cell("td", d.rows.toLocaleString(numberLocale())), cell("td", humanBytes(d.bytes)));
    table.append(row);
  }
  root.replaceChildren(summary, totals, table);
}

// Both dates include the whole local calendar day. The API upper bound is exclusive.
export function dateBounds(from, to) {
  const params = new URLSearchParams();
  if (from) params.set("from", new Date(`${from}T00:00:00`).toISOString());
  if (to) {
    const end = new Date(`${to}T00:00:00`);
    end.setDate(end.getDate() + 1);
    params.set("to", end.toISOString());
  }
  return params;
}

export function quantity(type, text) {
  const match = /^([1-9]\d{0,17})[ \t]*([a-z]+)$/i.exec(text.trim());
  if (!match) return null;
  const sizes = { mb: 1e6, gb: 1e9, tb: 1e12, mib: 2**20, gib: 2**30, tib: 2**40 };
  const hours = { h: 1, hour: 1, hours: 1, d: 24, day: 24, days: 24, w: 168, week: 168, weeks: 168 };
  const units = type === "size" ? sizes : hours;
  const unit = match[2].toLowerCase();
  if (!Object.hasOwn(units, unit)) return null;
  const n = BigInt(match[1]) * BigInt(units[unit]);
  return n * (type === "size" ? 1n : 3600000000000n) > 9223372036854775807n ? null : n;
}
