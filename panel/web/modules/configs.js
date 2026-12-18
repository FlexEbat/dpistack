// The Configs screen: pick a file, edit it, check, save, save and apply, revert,
// and look through the versions that were saved before.

import { lineDiff, diffLines, versionLabel, fileInfo, marksFrom } from "./configs-model.js";
import { tickets } from "./poll.js";
import { createAdapter } from "./editor.js";

function option(value) {
  const o = document.createElement("option");
  o.value = value;
  o.textContent = value;
  return o;
}

export function start(api, els, onError) {
  let loadedVersion = ""; // the version of that text, sent back as If-Match so a save over a newer file is refused
  let loaded = ""; // the text as the server gave it, to tell an edit from none
  const reads = tickets();
  let active = true;
  let loadedFile = "";
  let busy = false;
  let diffView = null;

  const text = (node, value) => {
    if (node) node.textContent = value;
  };
  function refresh() {
    const edited = dirty();
    text(els.state, edited ? "Unsaved changes" : "Saved");
    if (els.state) els.state.className = "state-text " + (edited ? "tone-warn" : "tone-ok");
  }
  const ed = createAdapter({
    textarea: els.editor,
    host: els.cm,
    onChange: refresh,
    onCursor: (p) => {
      text(els.pos, `Line ${p.line}, column ${p.col}`);
      text(els.lines, p.lines + (p.lines === 1 ? " line" : " lines"));
    },
  });
  // The adapter picks up the current textarea and mode when its import resolves.
  ed.load();
  els.name.replaceChildren();
  setBusy(false);

  const dirty = () => ed.value !== loaded;
  const path = () => `/api/config/${encodeURIComponent(els.name.value)}`;

  // The lines a failed check names are marked in the editor and listed under
  // it; a click on the list goes to the line.
  function showMarks(marks) {
    ed.mark(marks);
    if (!els.marks) return;
    els.marks.replaceChildren(
      ...marks.map((m) => {
        const li = document.createElement("li");
        const b = document.createElement("button");
        b.type = "button";
        b.className = "small";
        b.textContent = `Line ${m.line}: ${m.message}`;
        b.onclick = () => ed.goTo(m.line);
        li.append(b);
        return li;
      }),
    );
    els.marks.hidden = !marks.length;
  }

  function report(ok, text, output) {
    els.result.className = ok ? "result" : "result error";
    els.result.textContent = [text, output].filter(Boolean).join("\n");
    showMarks(ok ? [] : marksFrom(output, els.name.value));
  }

  function setBusy(on) {
    if (!active) return;
    busy = on;
    els.name.disabled = on || !els.name.value;
    els.cm.inert = !loadedFile;
    els.editor.readOnly = !loadedFile;
    for (const b of [els.check, els.save, els.apply, els.revert, els.versions]) b.disabled = on || !loadedFile;
  }

  async function load(keepResult = false) {
    if (!active) return;
    const ticket = reads.next();
    const file = els.name.value;
    loadedFile = "";
    setBusy(busy);
    try {
      const res = await api(path());
      if (!reads.current(ticket)) return;
      loadedFile = file;
      loaded = res.content;
      loadedVersion = res.version || "";
      const info = fileInfo(file);
      ed.setMode(info.mode);
      ed.value = res.content;
      text(els.about, info.about);
      refresh();
      if (!keepResult) {
        els.result.textContent = "";
        showMarks([]);
      }
    } catch (err) {
      if (!reads.current(ticket)) return;
      if (err.status === 401) return onError(err);
      report(false, err.message);
    } finally {
      if (reads.current(ticket)) setBusy(busy);
    }
  }

  // run sends one request and shows what came back. A refusal (422) carries
  // the checker's own words next to the sentence.
  async function run(request, okText) {
    if (!active || busy || !loadedFile || loadedFile !== els.name.value) return false;
    setBusy(true);
    try {
      const res = await request();
      if (!active) return false;
      report(true, okText, res.output);
      return true;
    } catch (err) {
      if (!active) return false;
      if (err.status === 401) onError(err);
      else {
        report(false, err.message, err.body?.output);
        if (err.status === 409 && err.body?.current_version && confirm("The file changed since you opened it. Load the new version? Your edits will be lost; press Cancel to keep editing and copy them first.")) {
          await load(true);
        }
      }
      return false;
    } finally {
      setBusy(false);
    }
  }

  const send = (query) => async () => {
    const headers = { "Content-Type": "text/plain" };
    if (loadedVersion) headers["If-Match"] = `"${loadedVersion}"`;
    const res = await api(path() + query, { method: "PUT", headers, body: ed.value });
    loadedVersion = res.version || "";
    return res;
  };

  els.check.onclick = () =>
    run(
      () => api(path() + "/check", { method: "POST", headers: { "Content-Type": "text/plain" }, body: ed.value }),
      "Check passed, the file is unchanged.",
    );

  els.save.onclick = async () => {
    if (await run(send("?apply=0"), "Saved.")) {
      loaded = ed.value;
      refresh();
    }
  };

  els.apply.onclick = async () => {
    if (!confirm(`Save ${els.name.value} and apply? The component will be reloaded.`)) return;
    if (await run(send("?apply=1"), "Saved and applied.")) {
      loaded = ed.value;
      refresh();
    }
  };

  els.revert.onclick = async () => {
    if (!confirm(`Restore the previous saved version of ${els.name.value}? Unsaved edits will be lost.`)) return;
    if (await run(() => api(path() + "/revert", { method: "POST" }), "Previous version restored.")) await load(true);
  };

  // The saved versions of the open file, newest first. Each can be compared
  // with what is in the editor now, or put into the editor (not saved).
  function closeHistory() {
    els.history.hidden = true;
    els.versions.setAttribute("aria-expanded", "false");
    els.diff.textContent = "";
    if (diffView) diffView.destroy();
    diffView = null;
    if (els.merge) {
      els.merge.replaceChildren();
      els.merge.hidden = true;
    }
  }

  async function version(id) {
    return api(`${path()}/history/${encodeURIComponent(id)}`);
  }

  async function openHistory() {
    const file = loadedFile;
    const current = () => active && loadedFile === file && !els.history.hidden;
    els.history.hidden = false;
    els.versions.setAttribute("aria-expanded", "true");
    els.diff.textContent = "";
    els.historyNote.textContent = "Loading...";
    els.historyList.replaceChildren();
    let res;
    try {
      res = await api(`${path()}/history`);
    } catch (err) {
      if (!current()) return;
      if (err.status === 401) return onError(err);
      els.historyNote.textContent = err.message;
      return;
    }
    if (!current()) return;
    const versions = res.versions || [];
    els.historyNote.textContent = versions.length
      ? "Compare puts a saved version beside the editor: the left side is the saved version, the right side is what is in the editor now."
      : "No version was saved yet. A version is kept each time the file is saved.";
    els.historyList.replaceChildren(
      ...versions.map((v) => {
        const row = document.createElement("div");
        row.className = "toolbar";
        const label = document.createElement("span");
        label.textContent = versionLabel(v);
        const compare = document.createElement("button");
        compare.type = "button";
        compare.textContent = "Compare";
        compare.onclick = async () => {
          try {
            const old = await version(v.id);
            if (!current()) return;
            if (diffView) diffView.destroy();
            if (els.merge) els.merge.replaceChildren();
            diffView = els.merge ? ed.diff(els.merge, old.content) : null;
            if (diffView) {
              els.diff.textContent = "";
              els.merge.hidden = false;
              return;
            }
            const d = lineDiff(old.content, ed.value);
            els.diff.textContent = d.tooLarge ? "Too large to compare line by line." : diffLines(d) || "No difference from the editor.";
          } catch (err) {
            if (!current()) return;
            if (err.status === 401) onError(err);
            else els.diff.textContent = err.message;
          }
        };
        const put = document.createElement("button");
        put.type = "button";
        put.textContent = "Put in the editor";
        put.onclick = async () => {
          if (dirty() && !confirm("There are unsaved edits. Replace them with this version?")) return;
          try {
            const old = await version(v.id);
            if (!current()) return;
            ed.value = old.content;
            report(true, `The version of ${v.time.replace("T", " ").replace("Z", "")} is in the editor. It is not saved: Save or Save and apply keeps it.`);
          } catch (err) {
            if (!current()) return;
            if (err.status === 401) onError(err);
            else report(false, err.message);
          }
        };
        row.append(label, compare, put);
        return row;
      }),
    );
  }

  els.versions.onclick = () => (els.history.hidden ? openHistory() : closeHistory());

  els.name.onchange = async () => {
    if (dirty() && !confirm("There are unsaved edits. Open another file?")) {
      els.name.value = els.name.dataset.current;
      return;
    }
    els.name.dataset.current = els.name.value;
    closeHistory();
    await load();
  };

  api("/api/config")
    .then((res) => {
      if (!active) return;
      els.name.replaceChildren(...res.names.map(option));
      els.name.dataset.current = els.name.value;
      return load();
    })
    .catch((err) => active && (err.status === 401 ? onError(err) : report(false, err.message)));

  return () => {
    active = false;
    reads.next();
    closeHistory();
    ed.destroy();
  };
}
