// The Alert Center: the alerts of the watchdog and of Suricata with
// the state a person gave them, and what people decided. Everything is read
// from /api/alert-center; a decision is one POST, after which the list is read
// again. Without the permission events.ack there are no buttons. Only a 401
// signs the user out.

import { workspace } from "./inbox.js";
import { dateLocale } from "./i18n.js";
import { actionsFor, assignActions, query, summaryLine, decisions, actionWord, bodyFor, SNOOZE_CHOICES } from "./alertcenter-model.js";

const POLL_MS = 10000;

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function start(api, areas, onError, canAck, me, options = { perms: [] }) {
  let running = true;
  let timer = null;
  let busy = false, pending = false;
  let acting = false;

  function fail(err) {
    if (err.status === 401) return onError(err);
    areas.error.textContent = err.message;
  }

  const inbox = workspace(api, areas, me, options, fail, once, canAck ? act : null, row);

  function row(alert) {
    const td = el("div", "toolbar");
    if (canAck) {
      for (const a of [...actionsFor(alert), ...assignActions(alert, me)]) {
        if (a.action === "snooze") {
          const sel = el("select");
          sel.setAttribute("aria-label", "Snooze for");
          for (const d of SNOOZE_CHOICES) {
            const o = el("option", "", d);
            o.value = d;
            sel.append(o);
          }
          const b = el("button", "small", a.label);
          b.type = "button";
          b.addEventListener("click", () => act("snooze", alert.key, sel.value));
          td.append(sel, b);
        } else {
          const b = el("button", "small", a.label);
          b.type = "button";
          b.addEventListener("click", () => act(a.action, alert.key, ""));
          td.append(b);
        }
      }
    }
    return td;
  }

  function renderHistory(res) {
    const rows = decisions(res);
    if (!rows.length) {
      areas.history.replaceChildren(el("p", "muted empty", "Nobody has changed an alert yet."));
      return;
    }
    const t = el("table");
    const head = el("tr");
    for (const h of ["Time", "Who", "Did", "Alert"]) head.append(el("th", "", h));
    t.append(head);
    for (const r of rows) {
      const tr = el("tr");
      const what = el("td", "", actionWord(r.action));
      if (r.to) what.append(" → " + r.to);
      if (r.note) what.append(": " + r.note); // the note is the person's own text, a node of its own
      tr.append(el("td", "", new Date(r.ts).toLocaleString(dateLocale())), el("td", "", r.by || ""), what, el("td", "", `${r.key} ${r.title || ""}`));
      t.append(tr);
    }
    areas.history.replaceChildren(t);
  }

  async function once() {
    if (busy) { pending = true; return; }
    const period = inbox.period.value;
    busy = true;
    try {
      const [list, hist] = await Promise.all([api("/api/alert-center" + query({ range: period })), api("/api/alert-center/history")]);
      if (!running || period !== inbox.period.value) return;
      areas.error.textContent = "";
      areas.summary.textContent = summaryLine(list.counts);
      inbox.update(list);
      renderHistory(hist);
    } catch (err) {
      if (running) fail(err);
    } finally {
      busy = false;
      if (running && pending) { pending = false; once(); }
    }
  }

  async function act(action, key, dur) {
    if (acting) return;
    const built = bodyFor(action, key, dur, areas.note.value.trim());
    if (built.error) {
      areas.error.textContent = built.error;
      return;
    }
    acting = true;
    let refused = "";
    try {
      await api("/api/alert-center", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(built.body) });
      if (!running) return;
      areas.note.value = "";
      areas.error.textContent = "";
    } catch (err) {
      if (running) {
        fail(err);
        refused = areas.error.textContent;
      }
    } finally {
      acting = false;
    }
    if (running) await once();
    // Reading the list again must not wipe the words of a refused change.
    if (running && refused) areas.error.textContent = refused;
  }

  const onChange = () => inbox.render();
  for (const k of ["state", "source", "severity", "assignee"]) if (areas[k]) areas[k].addEventListener("change", onChange);
  areas.refresh.addEventListener("click", once);
  once();
  timer = setInterval(once, POLL_MS);
  return () => {
    running = false;
    if (timer !== null) clearInterval(timer);
    for (const k of ["state", "source", "severity", "assignee"]) if (areas[k]) areas[k].removeEventListener("change", onChange);
    inbox.stop();
    areas.refresh.removeEventListener("click", once);
  };
}
