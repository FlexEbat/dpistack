import { startEditor } from "./rule-editor.js";
// The Rules v2 part of the Rules screen: the rule sets with their
// counts, the history of updates, a rule search by category, source, state
// and text, and an editor for local.rules with a check and a history of
// changes. Every number is the answer of a `dpistack` verb behind
// /api/rules/*; the words and the checks are in rules2-model.js. Saving goes
// through the same /api/config/local.rules as the Configs screen.

import { numberLocale } from "./i18n.js";
import { checkReport, diffSummary, findNote, findQuery, findRows, historyRows, lineDiff, statsNote, statsRows, versionRows } from "./rules2-model.js";
import { humanBytes } from "./system.js";

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function table(heads, rows, numeric = []) {
  const t = el("table");
  const head = el("tr");
  heads.forEach((h, i) => head.append(el("th", numeric.includes(i) ? "num" : "", h)));
  t.append(head);
  for (const cells of rows) {
    const tr = el("tr");
    for (const c of cells) tr.append(c instanceof Node ? c : el("td", "", c === null || c === undefined ? "" : String(c)));
    t.append(tr);
  }
  return t;
}

const num = (n) => (n === null || n === undefined ? "n/a" : Number(n).toLocaleString(numberLocale()));

// A cell that holds a number: right aligned, so the digits line up.
const numCell = (n) => el("td", "num", num(n));

// A rule set: its name, and under it the note when it has one.
function nameCell(r) {
  const td = el("td");
  td.append(el("div", "", r.name));
  if (r.note) td.append(el("div", "muted", r.note));
  return td;
}

// The result of an update as a badge: a failed one is red.
const resultBadge = (r) => {
  const td = el("td");
  td.append(el("span", r.result.startsWith("failed") ? "badge crit" : "badge ok", r.result.startsWith("failed") ? "failed" : "updated"));
  if (r.result.startsWith("failed")) td.append(el("span", "muted", " the previous rules were restored"));
  return td;
};

export function start(api, els, onError) {
  let running = true;
  let saved = ""; // local.rules as the server has it
  let savedVersion = ""; // its version, sent back as If-Match
  let checked = null; // { text, canSave } of the last check
  let canEdit = false;
  let timer, generation = 0, checking = false, saving = false, pending = false;
  function invalidate() {
    generation++;
    clearTimeout(timer);
    checked = null;
    pending = false;
    els.report.replaceChildren();
    els.diff.replaceChildren();
  }

  const say = (text, bad) => {
    els.message.textContent = bad ? "" : text;
    els.error.textContent = bad ? text : "";
  };
  const fail = (err) => {
    if (err.status === 401) return onError(err);
    say(err.message, true);
  };

  function renderStats(stats) {
    els.stats.replaceChildren(
      table(
        ["Rules", "Total", "Enabled", "Disabled", "Not loaded", "Downloaded"],
        statsRows(stats).map((r) => [nameCell(r), numCell(r.total), numCell(r.enabled), numCell(r.disabled), numCell(r.missing), r.fetched]),
        [1, 2, 3, 4],
      ),
      el("p", "muted", statsNote(stats)),
    );
  }

  function renderHistory(h) {
    const rows = historyRows(h).slice(0, 10);
    els.history.replaceChildren(rows.length ? table(["Time", "Result", "Rules"], rows.map((r) => [r.time, resultBadge(r), r.detail])) : el("p", "muted", "No update has been recorded yet. The history starts with the next update."));
  }

  function fillSelect(select, first, values) {
    const keep = select.value;
    select.replaceChildren(...[["", first], ...values.map((v) => [v, v])].map(([v, t]) => {
      const o = el("option", "", t);
      o.value = v;
      return o;
    }));
    select.value = values.includes(keep) ? keep : "";
  }

  async function loadFacets() {
    try {
      const f = await api("/api/rules/facets");
      if (!running) return;
      fillSelect(els.class, "any category", (f.classes || []).map((c) => c.name));
      fillSelect(els.source, "any source", f.sources || []);
    } catch (err) {
      if (err.status === 401) onError(err);
    }
  }

  async function loadOverview() {
    const [stats, history] = await Promise.allSettled([api("/api/rules/stats"), api("/api/rules/history")]);
    if (!running) return;
    for (const r of [stats, history]) if (r.status === "rejected" && r.reason && r.reason.status === 401) return onError(r.reason);
    if (stats.status === "fulfilled") renderStats(stats.value);
    else els.stats.replaceChildren(el("p", "muted empty", "The counts could not be read."));
    if (history.status === "fulfilled") renderHistory(history.value);
    else els.history.replaceChildren(el("p", "muted empty", "The history could not be read."));
  }

  async function find() {
    const q = findQuery({ class: els.class.value, source: els.source.value, state: els.state.value, text: els.text.value });
    if (q.problem) {
      els.findNote.textContent = q.problem;
      els.findResults.replaceChildren();
      return;
    }
    els.error.textContent = "";
    try {
      const res = await api(`/api/rules/find?${q.query}`);
      if (!running) return;
      els.findNote.textContent = findNote(res);
      const rows = findRows(res);
      els.findResults.replaceChildren(rows.length ? table(["Rule", "Description", "Category", "State"], rows.map((r) => [r.sid, r.msg, r.class, r.state])) : "");
    } catch (err) {
      fail(err);
    }
  }

  // The editor: local.rules, with the check and the history of changes.
  function setReport(report) {
    els.report.replaceChildren();
    if (!report.verdict) return;
    const verdict = el("p", "report-verdict");
    verdict.append(el("span", `badge ${report.canSave ? "ok" : "crit"}`, report.canSave ? "Passed" : "Problems found"), el("span", "", report.verdict));
    els.report.append(verdict);
    if (report.lines.length) {
      const list = el("ul", "report-list");
      for (const l of report.lines) list.append(el("li", l.kind === "problem" ? "problem" : "warning", l.text));
      els.report.append(list);
    }
  }

  function syncButtons() {
    const dirty = els.editor.value !== saved;
    const ok = checked && checked.text === els.editor.value && checked.canSave;
    els.check.disabled = !canEdit || checking || saving;
    els.reload.disabled = saving;
    els.save.disabled = !canEdit || !ok || !dirty || saving || checking;
    els.apply.disabled = !canEdit || !ok || !dirty || saving || checking;
  }

  async function loadLocal() {
    invalidate();
    const request = generation;
    syncButtons();
    try {
      const res = await api("/api/config/local.rules");
      if (!running || request !== generation) return;
      saved = res.content;
      savedVersion = res.version || "";
    } catch (err) {
      if (!running || request !== generation) return;
      if (err.status === 403) {
        canEdit = false;
        editor.load("");
        els.report.replaceChildren(el("p", "muted", "Editing custom rules needs the permission to edit configuration files."));
        syncButtons();
        return;
      }
      if (/file missing/.test(String(err && err.message))) {
        saved = "";
        savedVersion = "";
      }
      else return fail(err);
    }
    if (!running) return;
    canEdit = !!els.canEdit;
    editor.load(saved);
    checked = null;
    syncButtons();
    await loadVersions();
  }

  async function loadVersions() {
    try {
      const h = await api("/api/config/local.rules/history");
      if (!running) return;
      const rows = versionRows(h);
      els.versions.replaceChildren();
      els.diff.replaceChildren();
      if (!rows.length) {
        els.versions.append(el("p", "muted", "No earlier version yet: a version is kept each time the file is saved."));
        return;
      }
      els.versions.append(
        table(["Saved", "Size", "Lines", ""], rows.slice(0, 20).map((v) => {
          const td = el("td");
          const b = el("button", "", "Compare with the editor");
          b.type = "button";
          b.addEventListener("click", () => showDiff(v));
          td.append(b);
          return [v.time, humanBytes(v.size), v.lines, td];
        })),
      );
    } catch (err) {
      if (err.status === 401) onError(err);
    }
  }

  async function showDiff(v) {
    try {
      const res = v ? await api(`/api/config/local.rules/history/${encodeURIComponent(v.id)}`) : { content: saved };
      if (!running) return;
      const diff = lineDiff(res.content, els.editor.value);
      const box = el("div");
      box.append(el("p", "muted", v ? `${v.time} against the editor: ${diffSummary(diff)}` : diffSummary(diff)));
      if (diff) {
        const pre = el("pre", "log");
        for (const d of diff.filter((x) => x.type !== "same").slice(0, 300)) pre.append(el("div", d.type === "add" ? "" : "muted", (d.type === "add" ? "+ " : "- ") + d.text));
        box.append(pre);
        const restore = el("button", "", "Put this version in the editor");
        restore.type = "button";
        restore.addEventListener("click", () => {
          editor.load(res.content);
          onEdit();
        });
        if (v && canEdit) box.append(restore);
      }
      els.diff.replaceChildren(box);
    } catch (err) {
      fail(err);
    }
  }

  async function check() {
    if (!running || !canEdit) return;
    if (checking || saving) { pending = true; return; }
    clearTimeout(timer);
    const request = generation;
    checking = true;
    checked = null;
    editor.revise(saved);
    syncButtons();
    say("Checking the file with Suricata...");
    els.check.disabled = true;
    const text = els.editor.value;
    try {
      const res = await api("/api/rules/local/check", { method: "POST", headers: { "Content-Type": "text/plain" }, body: text });
      if (!running || request !== generation) return;
      editor.mark(res);
      const report = checkReport(res);
      checked = { text, canSave: report.canSave };
      setReport(report);
      say(report.canSave ? "The file is sound." : "The file has problems, see below.", !report.canSave);
    } catch (err) {
      if (running && request === generation) fail(err);
    } finally {
      checking = false;
      if (running) syncButtons();
      if (pending) { pending = false; check(); }
    }
  }

  async function save(apply) {
    if (!canEdit || checking || saving || !checked?.canSave || checked.text !== els.editor.value) return;
    const body = checked.text;
    if (apply && !confirm("Save local.rules and apply? The rules will be reloaded.")) return;
    saving = true;
    syncButtons();
    try {
      const headers = { "Content-Type": "text/plain" };
      if (savedVersion) headers["If-Match"] = `"${savedVersion}"`;
      const done = await api(`/api/config/local.rules?apply=${apply ? 1 : 0}`, { method: "PUT", headers, body });
      savedVersion = (done && done.version) || "";
      if (!running) return;
      saved = body;
      say(apply ? "Saved and applied." : "Saved.");
      await Promise.all([loadVersions(), loadOverview(), loadFacets()]);
    } catch (err) {
      if (running) fail(err);
    } finally {
      saving = false;
      if (running) syncButtons();
      if (pending) { pending = false; check(); }
    }
  }

  function onEdit() {
    invalidate();
    syncButtons();
    const request = generation;
    queueMicrotask(() => { if (running && generation === request) editor.mark(null); });
    timer = setTimeout(() => {
      if (!running || generation !== request) return;
      editor.stats();
      if (els.editor.value !== saved) check();
      else say("");
    }, 600);
  }
  const editor = startEditor(api, els, onEdit, () => showDiff(null), fail);
  const onFind = () => find();
  const onCheck = () => check();
  const onSave = () => save(false);
  const onApply = () => save(true);
  const onReload = () => loadLocal();
  const onKey = (e) => {
    if (e.key === "Enter") find();
  };

  els.find.addEventListener("click", onFind);
  els.text.addEventListener("keydown", onKey);
  els.check.addEventListener("click", onCheck);
  els.save.addEventListener("click", onSave);
  els.apply.addEventListener("click", onApply);
  els.reload.addEventListener("click", onReload);

  loadOverview();
  loadFacets();
  loadLocal();
  return () => {
    running = false;
    clearTimeout(timer);
    editor.stop();
    els.find.removeEventListener("click", onFind);
    els.text.removeEventListener("keydown", onKey);
    els.check.removeEventListener("click", onCheck);
    els.save.removeEventListener("click", onSave);
    els.apply.removeEventListener("click", onApply);
    els.reload.removeEventListener("click", onReload);
  };
}
