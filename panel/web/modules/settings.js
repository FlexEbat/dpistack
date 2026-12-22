import { quantity } from "./flow-store.js";
import { humanBytes } from "./system.js";
import { numberLocale } from "./i18n.js";
import { preset } from "./ids-presets.js";
// The Settings screen: every key of dpistack.conf, from the schema the server
// reports, in three columns: the categories and a search, the keys, and the
// details of the key in focus with the staged change and the profiles. A key
// that does not apply with the values as they are is dimmed, with the reason.
// A change is checked before it is applied, and Apply opens only after a
// check of exactly these values has passed; a busy port shows its holder and
// offers a free one; a heavy change (a reinstall of a component) says so and
// runs as a job that the screen follows.

import {
  GROUPS,
  HINTS,
  changedValues,
  localProblem,
  needsAccessConfirm,
  searchKeys,
  categories,
  applies,
  dependencyText,
  shown,
  pendingKeys,
  pendingLabel,
  pendingHelp,
  diffRows,
  stageSummary,
  stageText,
  stageSig,
  profileAll,
  loadProfile,
  PROFILE_NAME_RE,
  ABOUT_ID,
  ABOUT_TITLE,
  IMPACT,
  impact,
  health,
  differs,
  shownOn,
} from "./settings-model.js";
import { facts, question, statusLine } from "./version.js";
import { icon } from "./settings-icons.js";

// chips draws the impact chips of a key or of a row of the staged change.
function chips(k) {
  const box = el("span", "chips");
  for (const id of impact(k)) {
    const b = el("span", id === "rebuild" ? "badge warn" : "badge", IMPACT[id][0]);
    b.title = IMPACT[id][1];
    box.append(b);
  }
  return box;
}

// catName is the left part of a category button: its icon and its name.
function catName(id, title) {
  const box = el("span", "cat-name");
  const svg = icon(id);
  if (svg) {
    const holder = el("span", "cat-icon");
    holder.append(svg);
    box.append(holder);
  }
  box.append(el("span", "", title));
  return box;
}

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function start(api, els, onError) {
  let running = true;
  let requested = els.preset;
  let keys = [];
  let edits = {};
  let showAdvanced = false;
  let category = GROUPS[0][0];
  let query = "";
  let selected = "";
  let checkedSig = null; // the staged values that the last check passed
  let profiles = [];
  let jobTimer = null;
  const fields = new Map(); // key -> {input, note, row, dep}
  const byKey = () => new Map(keys.map((k) => [k.key, k]));
  const valueOf = (key) => (key in edits ? edits[key] : (byKey().get(key) || { value: "" }).value);

  function fail(err) {
    if (err.status === 401) return onError(err);
    els.error.textContent = err.message;
  }

  function setBusy(on) {
    for (const b of els.root.querySelectorAll("button")) b.disabled = on;
  }

  function say(text, cls) {
    els.message.textContent = text;
    els.message.className = cls || "muted";
  }

  // stage records a value for a key as an edit and redraws what depends on it.
  function stage(k, value) {
    edits[k.key] = value;
    const note = fields.get(k.key).note;
    note.textContent = localProblem(k, value);
    note.className = "field-note bad";
    checkedSig = null;
    refreshAll();
  }

  // marks draws the changed dot and the state of "Reset to default" of every row
  // from the value the row has now, saved or staged.
  function marks() {
    const kmap = byKey();
    for (const [key, f] of fields) {
      const k = kmap.get(key);
      if (!k || !f.dot) continue;
      const off = differs(k, valueOf(key));
      f.dot.hidden = !off;
      f.reset.disabled = !off;
    }
  }

  function makeInput(k) {
    let input;
    if (k.type === "enum") {
      input = el("select");
      for (const o of k.options) {
        const opt = el("option", "", o);
        opt.value = o;
        input.append(opt);
      }
    } else {
      input = el("input");
      input.type = k.type === "int" ? "number" : "text";
      if (k.type === "int") {
        if (k.min !== null) input.min = String(k.min);
        if (k.max !== null) input.max = String(k.max);
      }
      input.autocomplete = "off";
      input.spellcheck = false;
    }
    input.value = k.key in edits ? edits[k.key] : k.value;
    input.id = "set-" + k.key;
    input.addEventListener("input", () => stage(k, input.value));
    input.addEventListener("focus", () => select(k.key));
    return input;
  }

  function secretRow(k) {
    const row = el("div", "secret-row");
    const input = el("input");
    input.type = "password";
    input.autocomplete = "new-password";
    input.placeholder = k.set ? "Set (replace)" : "not set";
    if (k.set) input.title = "set; enter a new value to replace it";
    input.id = "set-" + k.key;
    const save = el("button", "", "Save");
    save.type = "button";
    save.addEventListener("click", async () => {
      if (!input.value) return;
      await secret(k, input.value);
      input.value = "";
    });
    row.append(input, save);
    if (k.set) {
      const del = el("button", "", "Remove");
      del.type = "button";
      del.addEventListener("click", async () => {
        if (window.confirm(`Remove the value of ${k.key}?`)) await secret(k, "");
      });
      row.append(del);
    }
    return { row, input };
  }

  async function secret(k, value) {
    els.error.textContent = "";
    setBusy(true);
    say("Applying…");
    try {
      await api("/api/settings/secret/" + encodeURIComponent(k.key), {
        method: "PUT",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ value }),
      });
      say(value ? "Secret saved." : "Secret removed.");
      await load();
    } catch (err) {
      fail(err);
      say("");
    } finally {
      if (running) setBusy(false);
    }
  }

  let storage;
  function makeRow(k) {
    const row = el("div", "setting");
    const label = el("label", "setting-name");
    label.htmlFor = "set-" + k.key;
    label.append(el("span", "", k.key));
    if (k.pending) {
      const b = el("span", "badge", pendingLabel(k.pending));
      b.title = pendingHelp(k.pending);
      label.append(" ", b);
    }
    const dot = k.secret ? null : el("span", "dot");
    if (dot) {
      dot.setAttribute("role", "img");
      dot.setAttribute("aria-label", "Differs from the default");
      dot.title = "Differs from the default";
      dot.hidden = true;
      label.append(dot);
    }
    label.append(chips(k));
    const body = el("div", "setting-body");
    let input;
    if (k.key === "SNMP_CREDENTIALS") {
      input = el("button", "linklike", "Managed in Network");
      input.type = "button";
      input.id = label.htmlFor;
      input.onclick = () => { location.hash = "#network?tab=devices"; };
      body.append(input);
    } else if (k.secret) {
      const sr = secretRow(k);
      input = sr.input;
      input.addEventListener("focus", () => select(k.key));
      body.append(sr.row);
    } else {
      input = makeInput(k);
      body.append(input);
    }
    if (k.type === "size" || k.type === "duration") {
      label.append(el("span", "", k.key === "PCAP_RING_SIZE" ? "Packet file limit" : k.type === "size" ? "Event history disk limit" : "Event retention"));
      const details = el("div", "hint");
      body.append(details);
      let usage;
      const update = () => {
        details.replaceChildren();
        const value = quantity(k.type, input.value);
        if (!value) return;
        const pair = (key, text) => {
          const line = el("div");
          line.append(el("span", "", key), " ", el("strong", "", text));
          details.append(line);
        };
        pair(k.type === "size" ? "Bytes" : "Hours", value.toLocaleString(numberLocale()));
        if (!usage?.days) return;
        pair("Free on disk", humanBytes(usage.free_bytes));
        const rate = usage.bytes / usage.days.length;
        if (rate > 0) {
          pair("Average daily size", humanBytes(rate));
          if (k.type === "size") pair("Estimated capacity in days", (Number(value) / rate).toLocaleString(numberLocale(), {maximumFractionDigits: 1}));
          else pair("Estimated storage at this rate", humanBytes(Number(value) * rate / 24));
        }
      };
      input.addEventListener("input", update);
      update();
      if (k.key !== "PCAP_RING_SIZE") (storage ??= api("/api/flow-store")).then((info) => { usage = info; update(); }).catch(() => {});
    }
    if (HINTS[k.key]) body.append(el("p", "hint", HINTS[k.key]));
    const dep = el("p", "field-note dep");
    body.append(dep);
    const note = el("p", "field-note");
    body.append(note);
    let reset = null;
    if (!k.secret) {
      reset = el("button", "linklike", "Reset to default");
      reset.type = "button";
      reset.disabled = true;
      reset.addEventListener("click", () => {
        input.value = k.default;
        stage(k, k.default);
      });
      body.append(reset);
    }
    fields.set(k.key, { input, note, row, dep, dot, reset });
    row.append(label, body);
    row.addEventListener("click", () => select(k.key));
    return row;
  }

  // The keys the middle column shows: the search results, or one category.
  function visibleKeys() {
    if (query.trim()) return searchKeys(keys, query, showAdvanced);
    return { items: keys.filter((k) => k.group === category && (showAdvanced || k.level === "basic")), hiddenAdvanced: 0 };
  }

  // About and updates: the build facts and the state of the update, read from
  // /api/version. The update itself, with its plan and its question, is the Build
  // info window of the top bar, which this screen opens.
  async function renderAbout() {
    fields.clear();
    const card = el("section", "card settings-group");
    card.append(el("h2", "", ABOUT_TITLE));
    const license = el("details");
    license.append(el("summary", "", "MITRE ATT&CK®"));
    card.append(license);
    api("/vendor/attack.json").then(data => license.append(el("p", "", data.license))).catch(fail);
    const body = el("div");
    card.append(body);
    els.groups.replaceChildren(card);
    let info;
    try {
      info = await api("/api/version");
    } catch (err) {
      if (err.status === 401) return onError(err);
      body.append(el("p", "muted", err.message));
      return;
    }
    if (!running || category !== ABOUT_ID) return;
    const dl = el("dl", "facts");
    for (const [label, value] of facts(info)) {
      const row = el("div", "fact");
      row.append(el("dt", "", label), el("dd", "", value));
      dl.append(row);
    }
    body.append(dl);
    const update = Boolean(info.update_available);
    body.append(el("p", update ? "" : "muted", update ? question(info) : statusLine(info)));
    if (els.openBuildInfo) {
      const open = el("button", update ? "primary" : "", update ? "Update…" : "Open Build info");
      open.type = "button";
      open.addEventListener("click", els.openBuildInfo);
      const bar = el("div", "toolbar");
      bar.append(open);
      body.append(bar);
    }
  }

  // goTo shows a key: its category, the advanced level if it needs it, and its details.
  function goTo(k) {
    category = k.group;
    query = "";
    if (els.search) els.search.value = "";
    if (k.level !== "basic") showAdvanced = true;
    if (els.advanced) els.advanced.checked = showAdvanced;
    select(k.key);
    render();
  }

  // The strip above the columns: what is set, what is staged, what the staged
  // change restarts, and the risky values, each with a way to the key.
  function renderHealth() {
    if (!els.health) return;
    const h = health(keys, edits);
    const stat = (n, label, cls) => {
      const box = el("span", "stat" + (cls ? " " + cls : ""));
      box.append(el("strong", "", String(n)), " ", el("span", "", label), " "); // the trailing space keeps the counters apart for a reader of the text
      return box;
    };
    const parts = [stat(h.total, "settings"), stat(h.changed, "differ from the default"), stat(h.staged, "staged"), stat(h.risky.length, "risky", h.risky.length ? "warn" : "")];
    if (h.touches.length) {
      const t = el("span", "stat");
      t.append(el("span", "", "The staged change restarts:"), " ", h.touches.join(", "), " ");
      parts.push(t);
    }
    const kmap = byKey();
    for (const r of h.risky) {
      const b = el("button", "linklike");
      b.type = "button";
      b.append(el("strong", "", r.key), " ", el("span", "", r.text));
      b.addEventListener("click", () => kmap.get(r.key) && goTo(kmap.get(r.key)));
      parts.push(b);
    }
    els.health.replaceChildren(...parts);
  }

  function renderMain() {
    if (category === ABOUT_ID && !query.trim()) return renderAbout();
    fields.clear();
    const { items, hiddenAdvanced } = visibleKeys();
    const card = el("section", "card settings-group");
    const searching = query.trim() !== "";
    const news = pendingKeys(keys);
    let box = null;
    if (news.length && !searching) {
      box = el("section", "card settings-group pending-box");
      box.append(el("h2", "", "New or empty settings"));
      box.append(el("p", "muted", "These settings are new in this version, empty, not valid, or features added since you last reviewed the settings. Each uses its default until you choose a value. Pick one to see it, and apply your choice like any other change. dpistack update-keys goes through them one by one."));
      const list = el("div", "actions");
      for (const k of news) {
        const b = el("button", "", k.key + " (" + pendingLabel(k.pending).toLowerCase() + ")");
        b.type = "button";
        b.addEventListener("click", () => goTo(k));
        list.append(b);
      }
      box.append(list);
    }
    card.append(el("h2", "", searching ? "Search results" : (GROUPS.find((g) => g[0] === category) || ["", ""])[1]));
    if (!items.length) {
      const hidden = searching ? 0 : keys.filter((k) => k.group === category && k.level !== "basic").length;
      card.append(el("p", "muted empty", searching ? "No setting matches." : hidden ? `All ${hidden} settings of this category are advanced settings, hidden until you turn on Show advanced settings.` : "Nothing in this category at this level."));
    }
    for (const k of items) card.append(makeRow(k));
    if (hiddenAdvanced > 0) {
      card.append(el("p", "muted", hiddenAdvanced === 1 ? "1 more match among the advanced settings. Turn on Show advanced settings to see it." : `${hiddenAdvanced} more matches among the advanced settings. Turn on Show advanced settings to see them.`));
    }
    els.groups.replaceChildren(...(box ? [box, card] : [card]));
  }

  function renderCats() {
    const list = el("div", "cat-list");
    for (const c of categories(keys, showAdvanced, edits)) {
      const b = el("button", "cat-btn");
      b.type = "button";
      const on = !query.trim() && c.id === category;
      b.setAttribute("aria-pressed", on ? "true" : "false");
      const meta = el("span", "cat-meta");
      meta.append(el("span", "muted", c.count > 0 ? String(c.count) : ""));
      if (c.advanced) meta.append(el("span", "muted", `+${c.advanced} advanced`));
      if (c.changed) meta.append(el("span", "badge warn", String(c.changed)));
      b.append(catName(c.id, c.title), meta);
      b.addEventListener("click", () => {
        category = c.id;
        query = "";
        els.search.value = "";
        render();
      });
      list.append(b);
    }
    const about = el("button", "cat-btn");
    about.type = "button";
    about.setAttribute("aria-pressed", !query.trim() && category === ABOUT_ID ? "true" : "false");
    about.append(catName(ABOUT_ID, ABOUT_TITLE));
    about.addEventListener("click", () => {
      category = ABOUT_ID;
      query = "";
      els.search.value = "";
      render();
    });
    list.append(about);
    els.cats.replaceChildren(list);
  }

  // Dim the keys that mean nothing with the values as they are, and say why.
  function renderDeps() {
    const kmap = byKey();
    for (const [key, f] of fields) {
      const k = kmap.get(key);
      const ok = applies(k, valueOf);
      f.row.classList.toggle("inactive", !ok);
      f.dep.textContent = ok ? "" : `Not used now. ${dependencyText(k)}.`;
    }
  }

  function select(key) {
    if (selected === key) return;
    selected = key;
    renderDetails();
  }

  function renderDetails() {
    const k = byKey().get(selected);
    if (!k) {
      els.details.replaceChildren(el("p", "muted", "Select a setting to see its default, the allowed values, what it depends on and what a change touches."));
      return;
    }
    const dl = el("dl", "details");
    const add = (name, text) => {
      dl.append(el("dt", "", name), el("dd", "", text));
    };
    add("Setting", k.key);
    if (HINTS[k.key]) add("What it does", HINTS[k.key]);
    if (k.type === "enum") add("Allowed", k.options.join(", "));
    else if (k.type === "int") add("Allowed", k.min !== null && k.max !== null ? `a whole number from ${k.min} to ${k.max}` : "a whole number");
    else add("Allowed", "text, checked when you press Check");
    add("Default", shown(k.default, k.effective));
    add("Saved value", k.secret ? (k.set ? "set" : "not set") : shown(k.value, k.effective));
    const dep = dependencyText(k);
    add("Depends on", dep ? dep : "nothing: it always applies");
    if (dep) add("Applies now", applies(k, valueOf) ? "yes" : "no");
    add("A change is", k.weight === "heavy" ? "heavy: it starts a reinstall or a rebuild" : "light: files are written again and components restart");
    add("It touches", (k.touches || []).length ? k.touches.join(", ") : "nothing");
    // only the screens the role can open: the menu hides the others
    const screens = shownOn(k).filter(([id]) => !els.canGo || els.canGo(id));
    if (screens.length && els.go) {
      const dd = el("dd");
      for (const [id, label] of screens) {
        const b = el("button", "linklike", label);
        b.type = "button";
        b.addEventListener("click", () => els.go(id));
        dd.append(b);
      }
      dl.append(el("dt", "", "Shown on"), dd);
    }
    els.details.replaceChildren(dl);
  }

  function renderDiff() {
    const rows = diffRows(keys, edits);
    const sum = stageSummary(rows);
    const parts = [];
    if (rows.length) {
      const t = el("table", "diff");
      const head = el("tr");
      for (const h of ["Setting", "Was", "Will be", ""]) head.append(el("th", "", h));
      t.append(head);
      for (const r of rows) {
        const tr = el("tr");
        const w = el("td");
        w.append(chips(r));
        tr.append(el("td", "", r.key), el("td", "", shown(r.from)), el("td", "", shown(r.to)), w);
        t.append(tr);
      }
      parts.push(t);
    }
    parts.push(el("p", rows.length ? "" : "muted", stageText(sum)));
    els.diff.replaceChildren(...parts);
  }

  function renderProfiles() {
    const list = el("div", "profile-list");
    if (!profiles.length) list.append(el("p", "muted empty", "No profiles yet."));
    for (const p of profiles) {
      const row = el("div", "profile");
      row.append(el("span", "profile-name", p.name), el("span", "muted", `${p.count} keys, by ${p.by}`));
      const load = el("button", "small", "Load");
      load.type = "button";
      load.addEventListener("click", () => loadProfileByName(p.name));
      const del = el("button", "small", "Delete");
      del.type = "button";
      del.addEventListener("click", () => deleteProfile(p.name));
      row.append(load, del);
      list.append(row);
    }
    els.profiles.replaceChildren(list);
  }

  function refreshAll() {
    renderHealth();
    renderCats();
    renderDeps();
    renderDiff();
    renderDetails();
    refreshDirty();
  }

  function render() {
    renderHealth();
    renderCats();
    renderMain();
    renderDeps();
    renderDiff();
    renderDetails();
    renderProfiles();
    refreshDirty();
  }

  function pending() {
    return changedValues(keys, edits);
  }

  function refreshDirty() {
    marks();
    const values = pending();
    const n = Object.keys(values).length;
    els.check.disabled = n === 0;
    els.revert.disabled = n === 0;
    els.apply.disabled = n === 0 || checkedSig !== stageSig(values);
    els.count.textContent = n ? `Changed: ${n}` : ""; // the summary above already says "No changes are staged."
  }

  async function load() {
    try {
      const res = await api("/api/settings");
      if (!running) return;
      keys = res.keys;
      const routing = requested && typeof requested === "object";
      edits = loadProfile(keys, routing ? requested.values : preset(requested, keys)).edits;
      if (requested) say("");
      if (routing) {
        showAdvanced = els.advanced.checked = true;
        category = requested.search === "BEHAVIOUR_" ? "eve" : requested.search === "NET_SEGMENTS" ? "capture" : "watch";
        query = els.search.value = requested.search;
        requested = "";
      } else if (requested) {
        showAdvanced = true;
        els.advanced.checked = true;
        category = "capture";
        if (requested !== "tune") say(Object.keys(edits).length ? "Review the staged IDS settings and check them before applying." : "No IDS changes were staged. Check the current mode and saved settings.");
        requested = "";
      }
      checkedSig = null;
      els.error.textContent = "";
      render();
      loadProfiles();
    } catch (err) {
      fail(err);
    }
  }

  function showCheck(res) {
    els.result.replaceChildren();
    for (const [key, f] of fields) {
      if (f.note.className.includes("bad") && !localProblem(keys.find((x) => x.key === key), f.input.value)) {
        f.note.textContent = "";
      }
    }
    for (const msg of res.errors || []) els.result.append(el("p", "error", msg));
    for (const w of res.warnings || []) {
      const p = el("p", "warn-line");
      p.append(
        el("span", "", `Port ${w.port} (${w.key}) is busy: ${w.holder}. `),
      );
      if (w.suggestion) {
        const use = el("button", "", `Use ${w.suggestion}`);
        use.type = "button";
        use.addEventListener("click", () => {
          edits[w.key] = String(w.suggestion);
          const f = fields.get(w.key);
          if (f) f.input.value = String(w.suggestion);
          checkedSig = null;
          refreshAll();
          p.remove();
        });
        p.append(use);
      } else {
        p.append(el("span", "muted", "No free port nearby, enter another one."));
      }
      els.result.append(p);
    }
    if (res.ok && !(res.warnings || []).length) {
      els.result.append(
        el("p", "ok-line", res.weight === "heavy" ? "Check passed. This is a heavy change: it starts a reinstall." : "Check passed."),
      );
    }
  }

  async function check() {
    const values = pending();
    if (!Object.keys(values).length) return null;
    els.error.textContent = "";
    try {
      const res = await api("/api/settings/check", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ values }),
      });
      showCheck(res);
      checkedSig = res.ok && !(res.warnings || []).length ? stageSig(values) : null;
      refreshDirty();
      return res;
    } catch (err) {
      fail(err);
      return null;
    }
  }

  async function apply() {
    const values = pending();
    if (!Object.keys(values).length) return;
    setBusy(true);
    say("Checking…");
    try {
      const res = await check();
      if (!res || !res.ok || (res.warnings || []).length) {
        say(res && (res.warnings || []).length ? "Choose another port." : "Fix what is marked.", "error");
        return;
      }
      const confirmAccess = needsAccessConfirm(values, keys);
      if (confirmAccess && !window.confirm(`The panels will be reachable from more than this machine (${values.ACCESS_MODE}). Continue?`)) {
        say("");
        return;
      }
      if (res.weight === "heavy" && !window.confirm("This change starts a reinstall or rebuild of components. It can take minutes. Continue?")) {
        say("");
        return;
      }
      say(res.weight === "heavy" ? "Starting to apply…" : "Applying…");
      const out = await api("/api/settings/apply", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ values, confirm_access: confirmAccess }),
      });
      if (res.weight === "heavy" && out.output !== "no changes") {
        followJob();
      } else {
        say("Applied.");
        els.result.replaceChildren();
        await load();
      }
    } catch (err) {
      fail(err);
      if (err.body && err.body.errors) showCheck({ ok: false, errors: err.body.errors });
      say("");
    } finally {
      if (running) setBusy(false);
      if (running) refreshDirty();
    }
  }

  // The heavy apply is a unit on the server; the screen asks how it is doing
  // until it stops.
  function followJob() {
    clearTimeout(jobTimer);
    els.jobBox.hidden = false;
    const tick = async () => {
      try {
        const j = await api("/api/settings/job");
        if (!running) return;
        els.job.textContent = (j.log || []).join("\n");
        els.job.scrollTop = els.job.scrollHeight;
        if (j.state === "active" || j.state === "activating") {
          say("Applying…");
          jobTimer = setTimeout(tick, 2000);
          return;
        }
        if (j.result === "success" || j.state === "inactive") {
          say("Applied.");
          await load();
        } else {
          say("Applying failed, details below.", "error");
        }
      } catch (err) {
        fail(err);
      }
    };
    tick();
  }

  async function loadProfiles() {
    try {
      const res = await api("/api/settings/profiles");
      if (!running) return;
      profiles = res.profiles || [];
      renderProfiles();
    } catch (err) {
      fail(err);
    }
  }

  async function loadProfileByName(name) {
    if (Object.keys(pending()).length && !window.confirm(`Replace the staged changes with the profile ${name}?`)) return;
    els.error.textContent = "";
    try {
      const res = await api("/api/settings/profiles/" + encodeURIComponent(name));
      if (!running) return;
      const out = loadProfile(keys, res.keys);
      edits = out.edits;
      checkedSig = null;
      els.result.replaceChildren();
      render();
      const n = Object.keys(out.edits).length;
      say(
        (n === 1 ? `Profile "${name}" loaded: 1 change staged, check them before applying.` : `Profile "${name}" loaded: ${n} changes staged, check them before applying.`) +
          (out.skipped.length ? ` Left out, not known here: ${out.skipped.join(", ")}.` : ""),
      );
    } catch (err) {
      fail(err);
    }
  }

  async function saveProfile(values) {
    const name = els.profileName.value.trim();
    if (!PROFILE_NAME_RE.test(name)) {
      els.error.textContent = "A profile name is 1 to 32 characters: lowercase letters, digits, - and _.";
      return;
    }
    if (!Object.keys(values).length) {
      els.error.textContent = "There is nothing to save.";
      return;
    }
    if (profiles.some((p) => p.name === name) && !window.confirm(`Replace the profile ${name}?`)) return;
    els.error.textContent = "";
    setBusy(true);
    try {
      await api("/api/settings/profiles/" + encodeURIComponent(name), {
        method: "PUT",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ values }),
      });
      say(`Profile "${name}" saved.`);
      els.profileName.value = "";
      await loadProfiles();
    } catch (err) {
      fail(err);
    } finally {
      if (running) setBusy(false);
      if (running) refreshDirty();
    }
  }

  async function deleteProfile(name) {
    if (!window.confirm(`Delete the profile ${name}?`)) return;
    els.error.textContent = "";
    try {
      await api("/api/settings/profiles/" + encodeURIComponent(name), { method: "DELETE" });
      say(`Profile "${name}" deleted.`);
      await loadProfiles();
    } catch (err) {
      fail(err);
    }
  }

  els.advanced.addEventListener("change", () => {
    showAdvanced = els.advanced.checked;
    render();
  });
  els.search.addEventListener("input", () => {
    query = els.search.value;
    renderCats();
    renderMain();
    renderDeps();
  });
  els.profileSave.addEventListener("click", () => saveProfile(pending()));
  els.profileSaveAll.addEventListener("click", () => saveProfile(profileAll(keys, edits)));
  els.check.addEventListener("click", async () => {
    setBusy(true);
    await check();
    if (running) setBusy(false);
    if (running) refreshDirty();
  });
  els.apply.addEventListener("click", apply);
  els.revert.addEventListener("click", () => {
    edits = {};
    checkedSig = null;
    els.result.replaceChildren();
    render();
  });

  load();
  api("/api/settings/job")
    .then((j) => {
      if (running && (j.state === "active" || j.state === "activating")) followJob();
    })
    .catch(() => {});

  return () => {
    running = false;
    clearTimeout(jobTimer);
  };
}
