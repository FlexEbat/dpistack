// The Configs screen: pick a file, edit it, check, save, save and apply, revert,
// and look through the versions that were saved before.

import { lineDiff, diffLines, versionLabel } from "./configs-model.js";

function option(value) {
  const o = document.createElement("option");
  o.value = value;
  o.textContent = value;
  return o;
}

export function start(api, els, onError) {
  let loaded = ""; // the text as the server gave it, to tell an edit from none
  let busy = false;

  const dirty = () => els.editor.value !== loaded;
  const path = () => `/api/config/${encodeURIComponent(els.name.value)}`;

  function report(ok, text, output) {
    els.result.className = ok ? "result" : "result error";
    els.result.textContent = [text, output].filter(Boolean).join("\n");
  }

  function setBusy(on) {
    busy = on;
    for (const b of [els.check, els.save, els.apply, els.revert]) b.disabled = on;
  }

  async function load(keepResult = false) {
    try {
      const res = await api(path());
      loaded = res.content;
      els.editor.value = res.content;
      if (!keepResult) els.result.textContent = "";
    } catch (err) {
      if (err.status === 401) return onError(err);
      report(false, err.message);
    }
  }

  // run sends one request and shows what came back. A refusal (422) carries
  // the checker's own words next to the sentence.
  async function run(request, okText) {
    if (busy) return false;
    setBusy(true);
    try {
      const res = await request();
      report(true, okText, res.output);
      return true;
    } catch (err) {
      if (err.status === 401) onError(err);
      else report(false, err.message, err.body?.output);
      return false;
    } finally {
      setBusy(false);
    }
  }

  const send = (query) => () =>
    api(path() + query, { method: "PUT", headers: { "Content-Type": "text/plain" }, body: els.editor.value });

  els.check.onclick = () =>
    run(
      () => api(path() + "/check", { method: "POST", headers: { "Content-Type": "text/plain" }, body: els.editor.value }),
      "Check passed, the file is unchanged.",
    );

  els.save.onclick = async () => {
    if (await run(send("?apply=0"), "Saved.")) loaded = els.editor.value;
  };

  els.apply.onclick = async () => {
    if (!confirm(`Save ${els.name.value} and apply? The component will be reloaded.`)) return;
    if (await run(send("?apply=1"), "Saved and applied.")) loaded = els.editor.value;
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
  }

  async function version(id) {
    return api(`${path()}/history/${encodeURIComponent(id)}`);
  }

  async function openHistory() {
    els.history.hidden = false;
    els.versions.setAttribute("aria-expanded", "true");
    els.diff.textContent = "";
    els.historyNote.textContent = "Loading...";
    els.historyList.replaceChildren();
    let res;
    try {
      res = await api(`${path()}/history`);
    } catch (err) {
      if (err.status === 401) return onError(err);
      els.historyNote.textContent = err.message;
      return;
    }
    const versions = res.versions || [];
    els.historyNote.textContent = versions.length
      ? "Compare shows what differs between a saved version and the editor: a line starting with - is only in the saved version, + only in the editor."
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
            const d = lineDiff(old.content, els.editor.value);
            els.diff.textContent = d.tooLarge ? "Too large to compare line by line." : diffLines(d) || "No difference from the editor.";
          } catch (err) {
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
            els.editor.value = old.content;
            report(true, `The version of ${v.time.replace("T", " ").replace("Z", "")} is in the editor. It is not saved: Save or Save and apply keeps it.`);
          } catch (err) {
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
      els.name.replaceChildren(...res.names.map(option));
      els.name.dataset.current = els.name.value;
      return load();
    })
    .catch((err) => (err.status === 401 ? onError(err) : report(false, err.message)));

  return () => {};
}
