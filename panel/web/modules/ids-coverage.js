// The merged rules, local rules and individual feeds overlap. Never add the
// rows together. Keep the missing part of a downloaded source visible.
import { statsRows, statsNote } from "./rules2-model.js";
import { numberLocale } from "./i18n.js";
import { ago } from "./overview.js";

export function coverageRows(stats, now = Date.now()) {
  const times = [stats?.ruleset?.updated, null, ...(stats?.sources || []).map((s) => s.fetched)];
  return statsRows(stats).map((row, i) => {
    const counts = [row.enabled, row.disabled, row.missing ?? 0];
    const valid = counts.every((n) => Number.isSafeInteger(n) && n >= 0);
    const total = valid ? counts.reduce((a, b) => a + b, 0) : 0;
    return {
      ...row,
      age: row.fetched && Date.parse(times[i]) <= now ? ago(times[i], now) : "",
      shares: total ? counts.map((n) => (100 * n) / total) : [],
    };
  });
}

function node(tag, text) {
  const n = document.createElement(tag);
  if (text !== undefined) n.textContent = text;
  return n;
}

function coverageBar(shares) {
  const bar = node("span");
  bar.className = "coverage-bar";
  bar.setAttribute("aria-hidden", "true");
  for (const width of shares) {
    const part = node("i");
    part.style.width = width + "%";
    bar.append(part);
  }
  return bar;
}

export function renderCoverage(area, stats) {
  if (!stats?.ruleset) {
    area.replaceChildren(node("p", "No data"));
    return;
  }
  const table = node("table");
  const head = node("tr");
  for (const text of ["Rule sets", "Enabled", "Disabled", "Not loaded", "Updated"]) head.append(node("th", text));
  table.append(head);
  for (const row of coverageRows(stats)) {
    const tr = node("tr");
    const title = node("th", row.name);
    title.scope = "row";
    if (row.shares.length) title.append(coverageBar(row.shares));
    tr.append(title);
    for (const n of [row.enabled, row.disabled, row.missing]) {
      tr.append(node("td", Number.isFinite(n) ? n.toLocaleString(numberLocale()) : "—"));
    }
    const updated = node("td", row.note || row.fetched || "—");
    if (row.age) updated.append(node("small", row.age));
    tr.append(updated);
    table.append(tr);
  }
  const note = node("p", statsNote(stats));
  note.className = "muted";
  area.replaceChildren(table, note);
}

export function categories(res) {
  if (!Array.isArray(res?.classes)) return [];
  return res.classes.filter((c) => typeof c?.name === "string" &&
    [c.enabled, c.disabled].every((n) => Number.isSafeInteger(n) && n >= 0) &&
    c.enabled + c.disabled === c.count && c.count > 0);
}

export function renderCategories(area, res) {
  const rows = categories(res);
  if (!rows.length) return area.replaceChildren(node("p", "No data"));
  const table = node("table");
  const head = node("tr");
  for (const title of ["Category", "Enabled", "Disabled"]) head.append(node("th", title));
  table.append(head);
  for (const row of rows) {
    const tr = node("tr");
    const title = node("th", row.name);
    title.scope = "row";
    title.append(coverageBar([100 * row.enabled / row.count, 100 * row.disabled / row.count]));
    tr.append(title, node("td", row.enabled.toLocaleString(numberLocale())), node("td", row.disabled.toLocaleString(numberLocale())));
    table.append(tr);
  }
  area.replaceChildren(table);
}
