import { mount } from "./editor.js";
import { t } from "./i18n.js";
import { requirement, nextSid, fill, insertion } from "./rule-templates.js";
import { explain, revisionChanges } from "./rule-model.js";
import { ruleForm } from "./rule-form.js";
import { marksFrom } from "./configs-model.js";
import { testSummary } from "./ips-model.js";

const byId = (id) => document.getElementById("r2-" + id);
function node(tag, text) {
  const n = document.createElement(tag);
  if (text !== undefined) n.textContent = text;
  return n;
}

export function startEditor(api, els, onEdit, compare, fail) {
  const input = els.editor;
  const host = byId("cm");
  const search = byId("search");
  const library = byId("library");
  const preview = byId("preview");
  const form = byId("form");
  const toggle = byId("form-toggle");
  const replay = byId("replay");
  const note = byId("replay-note");
  const controller = new AbortController();
  const listen = (element, event, fn) => element.addEventListener(event, fn, { signal: controller.signal });
  let active = true;
  let cm, lib, templates = [], keywords = [], features = {}, counts = new Map();
  let ready = false, writing = false, testing = false, fromForm = false;
  let lastLine = 0;
  input.value = "";
  input.hidden = false;
  host.hidden = true;
  input.readOnly = true;
  search.value = "";
  library.replaceChildren();
  form.hidden = preview.hidden = true;
  toggle.setAttribute("aria-expanded", "false");
  note.textContent = "";
  toggle.disabled = replay.disabled = true;
  byId("keywords").textContent = "";
  byId("counts").replaceChildren();

  function caret() {
    if (cm) {
      const state = cm.view.state;
      const pos = state.selection.main.head;
      const { from, to, number, text } = state.doc.lineAt(pos);
      return { from, to, number, text, pos };
    }
    const pos = input.selectionStart;
    const before = input.value.slice(0, pos).split("\n");
    const from = pos - before.at(-1).length;
    const text = input.value.slice(from).split("\n", 1)[0];
    return { from, to: from + text.length, number: before.length, text, pos };
  }

  function replace(from, to, text) {
    if (cm) cm.view.dispatch({ changes: { from, to, insert: text }, selection: { anchor: from + text.length } });
    else {
      input.setRangeText(text, from, to, "end");
      changed(input.value);
    }
  }

  function cursor() {
    const line = caret();
    byId("line").textContent = line.number;
    byId("explain").textContent = line.text.trim() ? explain(line.text) : "Choose a rule to explain it.";
    replay.disabled = !els.canTest || !ready || testing || !/^\s*(alert|drop|pass|reject\w*)\s/.test(line.text);
    if (line.number !== lastLine) note.textContent = "";
    lastLine = line.number;
    if (form.hidden || fromForm) return;
    ruleForm(form, line.text, nextSid(input.value), (next) => {
      const current = caret();
      if (current.number !== line.number) return;
      fromForm = true;
      try { replace(current.from, current.to, next); }
      finally { fromForm = false; }
    });
  }

  function stats() {
    const table = node("table");
    const head = node("tr");
    for (const title of ["Line", "SID", "Alerts", "Hours covered"]) head.append(node("th", title));
    table.append(head);
    let total = 0;
    input.value.split("\n").forEach((line, i) => {
      if (!/^\s*(alert|drop|pass|reject\w*)\s/.test(line)) return;
      total++;
      const sid = line.match(/(?:[;(])\s*sid:\s*(\d+)\s*;/)?.[1];
      const row = counts.get("sid:" + sid);
      const tr = node("tr");
      const go = node("button", i + 1);
      go.type = "button";
      go.className = "linklike";
      go.onclick = () => {
        if (cm) cm.goTo(i + 1);
        else {
          const start = input.value.split("\n").slice(0, i).reduce((n, l) => n + l.length + 1, 0);
          input.setSelectionRange(start, start);
          input.focus();
          cursor();
        }
      };
      const th = node("th");
      th.append(go);
      tr.append(th, node("td", sid || "—"), node("td", row?.count_7d ?? "—"), node("td", row?.hours_covered ?? "—"));
      table.append(tr);
    });
    byId("total").textContent = total;
    byId("counts").replaceChildren(table);
  }

  function changed(text) {
    if (writing || !active) return;
    input.value = text;
    note.textContent = "";
    onEdit();
    cursor();
  }

  function makeEditor() {
    if (!active || !lib || !ready) return;
    cm?.destroy();
    cm = lib.createEditor(mount(host), { mode: "rules", doc: input.value, getKeywords: () => keywords,
      onChange: changed, onCursor: cursor });
    host.hidden = false;
    input.hidden = true;
    cursor();
  }

  function insert(item) {
    const sid = nextSid(input.value);
    if (!sid || !ready) return;
    const place = insertion(input.value, caret().pos, fill(item, sid, !!cm));
    if (cm) cm.insertSnippet(place.text, place.from, place.to);
    else {
      replace(place.from, place.to, place.text);
      input.focus();
    }
  }

  function renderLibrary() {
    library.replaceChildren();
    preview.hidden = true;
    const q = search.value.trim().toLowerCase();
    const groups = new Map();
    for (const item of templates) {
      const why = requirement(item, features);
      if (![item.title, item.group, t(item.title), t(item.group), item.text].join(" ").toLowerCase().includes(q)) continue;
      if (!groups.has(item.group)) {
        const group = node("section");
        group.append(node("h4", item.group));
        groups.set(item.group, group);
        library.append(group);
      }
      const row = node("div");
      row.className = why ? "rule-entry unavailable" : "rule-entry";
      const title = node("strong", item.title);
      const button = node("button", "Insert");
      button.type = "button";
      button.disabled = !!why || !ready;
      button.onclick = () => insert(item);
      title.ondblclick = () => { if (!button.disabled) insert(item); };
      row.onmouseenter = button.onfocus = () => {
        preview.textContent = fill(item, nextSid(input.value) ?? "");
        preview.hidden = false;
      };
      row.append(title, button);
      if (why) row.append(node("small", why));
      groups.get(item.group).append(row);
    }
    if (!groups.size) library.append(node("p", "No matching templates."));
  }

  listen(search, "input", renderLibrary);
  listen(toggle, "click", () => {
    form.hidden = !form.hidden;
    toggle.setAttribute("aria-expanded", String(!form.hidden));
    cursor();
  });
  listen(byId("compare"), "click", compare);
  listen(input, "input", () => changed(input.value));
  for (const event of ["click", "keyup", "select"]) listen(input, event, cursor);
  listen(replay, "click", async () => {
    if (replay.disabled) return;
    const line = caret();
    testing = replay.disabled = true;
    note.textContent = "Testing this rule on the bundled capture…";
    try {
      const res = await api("/api/ips/test", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ rule: line.text }) });
      if (active && caret().number === line.number && caret().text === line.text) note.textContent = testSummary(res);
    } catch (e) {
      if (active) { note.textContent = ""; fail(e); }
    } finally {
      testing = false;
      if (active) cursor();
    }
  });

  import("../vendor/codemirror.js").then((m) => { lib = m; makeEditor(); }).catch(() => { lib = null; });
  api("/rules/templates.json").then((items) => {
    if (!active) return;
    templates = items;
    renderLibrary();
  }).catch((e) => { if (active) fail(e); });
  const read = async (path) => {
    try { return await api(path); }
    catch (e) { if (active && e.status === 401) fail(e); return {}; }
  };
  Promise.all([read("/api/status"), read("/api/mode"), read("/api/rules/keywords"),
    els.canEdit ? read("/api/config/suricata.yaml") : {}]).then(([status, mode, info, config]) => {
    if (!active) return;
    keywords = info.keywords || [];
    const ja3 = /^\s*ja3-fingerprints:\s*(?:yes|true|auto)\b/im.test(config.content || "") ||
      (keywords.some((k) => k.name === "ja3.hash") && !/^\s*ja3-fingerprints:\s*(?:no|false)\b/im.test(config.content || ""));
    features = { ...status, mode: mode.mode, version: info.version, ja3 };
    byId("keywords").textContent = keywords.length ? info.version : "Keyword help unavailable.";
    renderLibrary();
  });
  read("/api/alert-center?source=suricata").then((data) => {
    if (!active) return;
    counts = new Map((data.alerts || []).map((r) => [r.key, r]));
    stats();
  });

  return {
    load(text) {
      ready = !!els.canEdit;
      input.readOnly = toggle.disabled = !ready;
      input.value = text;
      input.setSelectionRange(0, 0);
      makeEditor();
      cursor();
      stats();
      renderLibrary();
    },
    revise(saved) {
      const changes = revisionChanges(saved, input.value);
      if (!changes.length) return;
      writing = true;
      try {
        if (cm) { cm.view.dispatch({ changes }); input.value = cm.get(); }
        else for (const c of changes.reverse()) input.setRangeText(c.insert, c.from, c.to, "preserve");
      } finally { writing = false; }
    },
    mark(res) {
      if (!cm) return;
      const marks = [...(res?.problems || []).map((p) => ({ line: p.line, message: p.text })),
        ...(res?.warnings || []).map((w) => ({ line: w.line, message: w.text, severity: "warning" })),
        ...marksFrom(res?.suricata?.output, "local.rules")];
      cm.mark(marks);
    },
    stats,
    stop() {
      active = false;
      controller.abort();
      cm?.destroy();
      library.replaceChildren();
      form.replaceChildren();
      input.value = "";
    },
  };
}
