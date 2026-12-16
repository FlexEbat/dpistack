// The "My activity" tab of Account: the newest audit entries of the signed in
// person, from /api/me/activity. The panel picks the entries; the screen only
// words them.

import { describe } from "./audit.js";

const WORDS = { ok: ["ok", "ok"], denied: ["warn", "denied"], error: ["crit", "error"] };

export function activityRows(list) {
  return (list || []).map((e) => {
    const [level, word] = WORDS[e.result] || ["na", e.result || ""];
    return {
      when: String(e.ts || "").replace("T", " ").replace("Z", " UTC"),
      what: describe(e.action, e.target),
      from: e.ip || "",
      level,
      word,
    };
  });
}

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// start reads the list now and again each time the tab is opened.
export function start(api, els, onError) {
  let running = true;

  function draw(res) {
    const rows = activityRows(res.entries);
    if (!res.enabled) return els.list.replaceChildren(el("p", "muted empty", "The audit log is switched off (the panel runs without -audit-file)."));
    if (!rows.length) return els.list.replaceChildren(el("p", "muted empty", "Nothing on record for your account."));
    const table = el("table");
    const head = el("tr");
    for (const h of ["When", "Action", "From", "Result"]) head.append(el("th", "", h));
    table.append(head);
    for (const r of rows) {
      const tr = el("tr");
      for (const text of [r.when, r.what, r.from]) tr.append(el("td", "", text));
      const result = el("td");
      result.append(el("span", "badge " + r.level, r.word));
      tr.append(result);
      table.append(tr);
    }
    els.list.replaceChildren(table);
  }

  async function load() {
    try {
      const res = await api("/api/me/activity");
      if (running) draw(res);
    } catch (err) {
      if (!running) return;
      if (err.status === 401) return onError(err);
      els.list.replaceChildren(el("p", "error", err.message));
    }
  }

  els.tab.addEventListener("click", load);
  load();
  return () => {
    running = false;
    els.tab.removeEventListener("click", load);
  };
}
