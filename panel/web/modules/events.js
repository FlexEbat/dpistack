import { dateBounds, showStorage } from "./flow-store.js";
import { tickets } from "./poll.js";
import { dateLocale } from "./i18n.js";
import { fromEvent, setDraft } from "./exceptions-model.js";
import { blockTargets } from "./ips-model.js";
import { remoteEnd } from "./geo-model.js";
import { chip, copyText, pivotsOf } from "./pivot.js";
import { current as rangeNow, pickFor, subscribe as followRange } from "./range.js";
import { fillGeo } from "./geo.js";
import { parseLive, rawEvent, readEvent, activeFilters, exportName, filterEvents, groupBy, related, since, sidHistory, toCSV, toJSON } from "./events-model.js";

// The Events screen: the newest events of eve.json by type, a text filter,
// and a live tail (SSE) that adds only new events of the chosen type.

const MAX_ROWS = 500; // the most the screen keeps, as much as the server gives

const SEVERITY_WORD = { 1: "high", 2: "medium", 3: "low" };

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function option(value, text) {
  const o = document.createElement("option");
  o.value = value;
  o.textContent = text;
  return o;
}

const endpoint = (e) => (e.src_ip ? `${e.src_ip}${e.src_port ? ":" + e.src_port : ""}` : "") +
  (e.dest_ip ? ` → ${e.dest_ip}${e.dest_port ? ":" + e.dest_port : ""}` : "");

// summarize is the one line shown for an event; the whole event is one click
// away. Fields are read defensively: eve.json differs between versions.
export function summarize(type, e) {
  const where = endpoint(e);
  switch (type) {
    case "alert": {
      const a = e.alert || {};
      return [a.signature, a.severity ? `(severity ${a.severity})` : "", where, e.proto].filter(Boolean).join(" ");
    }
    case "dns": {
      const d = e.dns || {};
      return [d.type, d.rrname, d.rrtype, where].filter(Boolean).join(" ");
    }
    case "tls":
      return [e.tls?.sni, e.tls?.version, where].filter(Boolean).join(" ");
    case "http":
      return [e.http?.http_method, e.http?.hostname, e.http?.url, where].filter(Boolean).join(" ");
    case "flow":
    case "netflow":
      return [where, e.proto, e.app_proto].filter(Boolean).join(" ");
    default:
      return where || JSON.stringify(e).slice(0, 120);
  }
}

function when(iso) {
  if (!iso) return "";
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? iso : d.toLocaleString(dateLocale());
}

export function start(api, els, onError, initial = null) {
  const requests = tickets();
  let archived = false;
  let next = "";
  let previousQuery = "";
  let source = null;
  let running = true;
  let loaded = []; // the events of the last load, newest first
  let timer = null;
  let geoLines = []; // [address, line] of the rows drawn last, filled when the lookup answers

  function stopFollow() {
    source?.close();
    source = null;
    els.follow.textContent = "Follow";
  }

  const filters = () => ({
    ip: els.ip.value,
    src: els.src.value,
    dst: els.dst.value,
    port: els.port.value,
    host: els.host.value,
    country: els.country.value,
    sni: els.sni.value,
    flow_id: els.flow_id.value,
    sid: els.sid.value,
    category: els.category.value,
    proto: els.proto.value,
    severity: els.severity.value,
    domain: els.domain.value,
  });

  function note(text) {
    els.list.replaceChildren(el("p", "muted empty", text));
    els.status.textContent = "";
  }

  // inline puts a small block under an event: its related events, the history
  // of its rule. It is replaced when asked again.
  function inline(details, name, lines) {
    details.querySelector(`[data-inline="${name}"]`)?.remove();
    const box = el("div", "muted");
    box.dataset.inline = name;
    for (const l of lines) box.append(el("div", "", l));
    details.append(box);
    return box;
  }

  // Page through exact matches independently of the visible table.
  async function inspect(ev, details, name, cursor = "") {
    const flow = name === "related";
    const id = flow ? ev.event.flow_id : ev.event.alert.signature_id;
    const params = new URLSearchParams({ limit: "500" });
    if (!flow) params.set("type", "alert");
    params.set(archived ? (flow ? "flow_id" : "sid") : "q", id);
    if (cursor) params.set("cursor", cursor);
    try {
      const res = await api(`${archived ? "/api/flow-store/events" : "/api/eve"}?${params}`);
      if (!running || !details.isConnected) return;
      let box;
      if (flow) {
        // The store matched the exact unsigned ID before paging.
        const rel = archived ? [...res.events].reverse() : related(res.events, id);
        box = inline(details, name, [
          rel.length === 1 ? `Flow ${id} · 1 event on this page` : `Flow ${id} · ${rel.length} events on this page, oldest first`,
          ...rel.map((x) => `${when(x.time)}  ${x.type}  ${summarize(x.type, x.event)}`),
        ]);
      } else {
        const h = sidHistory(res.events, id);
        const list = (xs) => xs.map((x) => `${x.value} (${x.count})`).join(", ") || "—";
        box = inline(details, name, [
          `Rule ${h.sid}${h.signature ? ": " + h.signature : ""}`,
          h.count === 1 ? `1 alert on this page at ${when(h.first)}.` : `${h.count} alerts on this page, first ${when(h.first)}, last ${when(h.last)}.`,
          `Most often from: ${list(h.sources)}`,
          `Most often to: ${list(h.destinations)}`,
        ]);
      }
      if (res.next_cursor) {
        const older = el("button", "", "Older matches");
        older.type = "button";
        older.onclick = () => inspect(ev, details, name, res.next_cursor);
        box.append(older);
      }
    } catch (err) {
      if (!running) return;
      if (err.status === 401) onError(err);
      else els.error.textContent = err.message;
    }
  }

  function row(ev) {
    const tr = el("tr");
    const sev = ev.type === "alert" && ev.event && ev.event.alert ? Number(ev.event.alert.severity) : 0;
    if (sev) tr.className = "sev-" + (sev >= 1 && sev <= 3 ? sev : 0);
    const kind = el("td", "", ev.type);
    if (ev.suppressed_by) kind.append(el("span","chip",`Suppressed by ${ev.suppressed_by}`));
    if (sev) kind.append(" ", el("span", "tag sev-text", SEVERITY_WORD[sev] || "unknown"));
    tr.append(el("td", "", when(ev.time)), kind);
    const td = el("td");
    const details = el("details");
    details.append(el("summary", "", summarize(ev.type, ev.event) || "(no description)"));
    const raw = el("pre", "log", rawEvent(ev));
    raw.tabIndex = 0;
    raw.setAttribute("aria-label", "Raw JSON");
    // what the event is about, each value a button with the pivot menu
    const about = pivotsOf(ev.event);
    if (about.length) {
      const line = el("div", "toolbar pivots");
      line.append(el("span", "muted", "Search for"));
      for (const p of about) line.append(chip(document, p.kind, p.value));
      details.append(line);
    }
    const actions = el("div", "toolbar");
    const add = (label, fn) => {
      const b = el("button", "", label);
      b.type = "button";
      b.addEventListener("click", fn);
      actions.append(b);
    };
    add("Copy JSON", async () => {
      const ok = await copyText(document, navigator, raw.textContent);
      els.status.textContent = ok ? "JSON copied" : "Could not copy JSON";
    });
    add("Download JSON", () => download("event", "json", "application/json", raw.textContent));
    if (ev.event.flow_id != null) add("Related events", () => inspect(ev, details, "related"));
    if (ev.event && ev.event.alert && Number.isInteger(ev.event.alert.signature_id)) add("History of this rule", () => inspect(ev, details, "history"));
    // An alert has a rule number, so an exception can start from it: the
    // Exceptions screen opens with the rule and the source address filled in.
    if (ev.type==="flow" && ev.event.src_ip) {
      add("Create exception",()=>{
        setDraft({kind:"suppress",sid:"",scope:"one",side:"src",ip:ev.event.src_ip,expiry:"default"});
        location.hash="#exceptions";
      });
    }
    if (fromEvent(ev)) {
      add("Create exception", () => {
        setDraft(fromEvent(ev));
        location.hash = "#exceptions";
      });
    }
    // The hosts of an alert can be blocked from here: the same list as on the IPS screen.
    for (const t of blockTargets(ev)) {
      add(`Block ${t.side} ${t.ip}`, async () => {
        if (!confirm(`Block ${t.ip}?\n\nA Suricata rule will drop its traffic (only alerts in IDS mode). The rules are checked and reloaded.`)) return;
        try {
          await api("/api/ips/block", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ address: t.ip, note: "from an event" }),
          });
          alert(`Blocked ${t.ip}. It is on the IPS screen, where it can be removed.`);
        } catch (err) {
          alert(err.message + (err.body && err.body.output ? "\n" + err.body.output : ""));
        }
      });
    }
    details.append(actions, raw);
    td.append(details);
    // where the other end is and who owns it, added when the lookup answers
    const far = remoteEnd(ev.event && ev.event.src_ip, ev.event && ev.event.dest_ip);
    if (far) {
      const line = el("div", "muted geo-line");
      line.hidden = true;
      td.append(line);
      geoLines.push([far, line]);
    }
    tr.append(td);
    return tr;
  }

  function renderGroups(events, by) {
    const groups = groupBy(events, by);
    if (!groups.length) {
      els.list.replaceChildren(el("p", "muted empty", "Nothing to group here: this grouping needs alerts or addresses in the loaded events."));
      return;
    }
    const t = el("table");
    const head = el("tr");
    for (const h of ["Group", "Events", "Worst severity", "Last seen"]) head.append(el("th", "", h));
    t.append(head);
    for (const g of groups.slice(0, 200)) {
      const tr = el("tr");
      tr.className = "clickable";
      tr.tabIndex = 0;
      const open = () => {
        // A click on a group filters by it and shows its events.
        els[g.field === "sid" ? "sid" : g.field === "category" ? "category" : "ip"].value = g.value;
        els.group.value = "";
        if (archived) load();
        else render();
      };
      tr.addEventListener("click", open);
      tr.addEventListener("keydown", (e) => {
        if (e.key === "Enter" || e.key === " ") {
          e.preventDefault();
          open();
        }
      });
      tr.append(el("td", "", g.key), el("td", "", String(g.count)), el("td", "", g.severity ? String(g.severity) : ""), el("td", "", when(g.last)));
      t.append(tr);
    }
    els.list.replaceChildren(t);
  }

  function shownEvents() {
    return (archived && !source ? loaded : filterEvents(loaded, filters())).filter(e => !els.suppressed.checked || e.suppressed_by);
  }

  function render() {
    const shown = shownEvents();
    const n = archived ? 0 : activeFilters(filters());
    const [s, l] = [shown.length, loaded.length];
    els.status.textContent = !n
      ? `Showing ${s} of ${l} loaded events.`
      : n === 1
        ? `Showing ${s} of ${l} loaded events, 1 filter on the loaded events.`
        : `Showing ${s} of ${l} loaded events, ${n} filters on the loaded events.`;
    if (!loaded.length) return;
    if (!shown.length) {
      els.list.replaceChildren(el("p", "muted empty", "No loaded event passes these filters. They work on the newest events that were loaded; raise Show or widen the time."));
      return;
    }
    if (els.group.value) return renderGroups(shown, els.group.value);
    const t = el("table", "event-rows");
    const head = el("tr");
    for (const h of ["Time", "Type", "Event"]) head.append(el("th", "", h));
    geoLines = [];
    t.append(head, ...shown.slice(0, MAX_ROWS).map(row));
    els.list.replaceChildren(t);
    fillGeo(els.geo, geoLines);
  }

  function fillTypes(types) {
    const chosen = els.type.value;
    const names = [...new Set(["alert", ...types, ...Array.from(els.type.options, (o) => o.value).filter(Boolean)])].sort();
    els.type.replaceChildren(option("", "All types"), ...names.map((n) => option(n, n)));
    els.type.value = names.includes(chosen) || chosen === "" ? chosen : "alert";
  }

  async function load(older = false) {
    clearTimeout(refresh);
    const ticket = requests.next();
    stopFollow();
    els.follow.disabled = archived && Boolean(els.country.value || els.to.value || els.from.value);
    els.error.textContent = "";
    const query = archived ? dateBounds(els.from.value, els.to.value) : new URLSearchParams();
    query.set("limit", els.limit.value);
    if (els.type.value) query.set("type", els.type.value);
    if (els.q.value.trim()) query.set("q", els.q.value.trim());
    const from = since(els.range.value);
    if (from && !query.has("from")) query.set(archived ? "from" : "since", from);
    if (archived) {
      query.set("raw", "true");
      for (const [k, value] of Object.entries(filters())) {
        if (value) query.set(({ proto: "app", severity: "sev" })[k] || k, value.trim());
      }
      if (els.suppressed.checked) query.set("suppressed", "true");
    }
    const params = older === true ? new URLSearchParams(previousQuery) : query;
    if (older === true) params.set("cursor", next);
    els.older.hidden = true;
    loaded = [];
    els.list.replaceChildren();
    els.status.textContent = "";
    try {
      const res = await api(archived ? `/api/flow-store/events?${params}` : `/api/eve?${params}`);
      if (!running || !requests.current(ticket)) return false;
      if (older !== true) previousQuery = String(query);
      next = res.next_cursor || "";
      els.older.hidden = !next;
      if (!res.available) {
        // The viewer is switched off: say so instead of showing an empty list.
        note(res.reason || "Event view is unavailable.");
        // the filters and the export have nothing to act on
        els.filters.hidden = els.actions.hidden = true;
        return false;
      }
      els.filters.hidden = els.actions.hidden = false;
      fillTypes(res.types);
      if (!res.file_present) {
        note("eve.json does not exist yet: Suricata has not created it.");
        return true;
      }
      loaded = res.events.map(readEvent);
      if (res.events.length === 0) {
        note("No events match this query.");
        return true;
      }
      render();
      return true;
    } catch (err) {
      if (!running || !requests.current(ticket)) return false;
      if (err.status === 401) onError(err);
      else els.error.textContent = err.message;
      return false;
    }
  }

  function download(kind, ext, mime, text) {
    const blob = new Blob([text], { type: mime });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = exportName(kind, ext);
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }

  function exportAs(ext) {
    const shown = shownEvents();
    if (!shown.length) {
      els.error.textContent = "There is nothing to export: no loaded event passes the filters.";
      return;
    }
    els.error.textContent = "";
    if (ext === "csv") download("events", "csv", "text/csv;charset=utf-8", toCSV(shown));
    else download("events", "json", "application/json", toJSON(shown));
  }

  async function follow() {
    if (source) return stopFollow();
    if (!(await load())) return;
    const text = els.q.value.trim().toLowerCase();
    const query = els.type.value ? `?type=${encodeURIComponent(els.type.value)}` : "";
    source = new EventSource(`/api/eve/stream${query}`);
    els.follow.textContent = "Stop following";
    source.onmessage = (message) => {
      let ev;
      try {
        ev = parseLive(message.data);
      } catch {
        return;
      }
      // The stream filters by type only; the text filter is applied here and
      // the others by render().
      if (text && !JSON.stringify(ev.event).toLowerCase().includes(text)) return;
      loaded.unshift(ev);
      if (loaded.length > MAX_ROWS) loaded.length = MAX_ROWS;
      // Many events in a burst draw once.
      if (timer === null) {
        timer = setTimeout(() => {
          timer = null;
          if (running) render();
        }, 300);
      }
    };
    source.addEventListener("error", (event) => {
      els.error.textContent = event.data || "The event stream connection was lost";
      stopFollow();
    });
  }

  let refresh = null;
  const onFilter = () => {
    if (!archived) render();
    else {
      stopFollow();
      requests.next();
      els.older.hidden = true;
      clearTimeout(refresh);
      refresh = setTimeout(load, 350);
    }
  };
  const filterEls = [els.flow_id, els.src, els.dst, els.host, els.port, els.country, els.sni, els.suppressed, els.ip, els.sid, els.category, els.proto, els.severity, els.domain];
  for (const f of filterEls) f.addEventListener("input", onFilter);
  const onJSON = () => exportAs("json");
  const onCSV = () => exportAs("csv");
  els.exportJSON.addEventListener("click", onJSON);
  els.exportCSV.addEventListener("click", onCSV);
  els.group.onchange = render;
  els.show.onclick = load;
  els.older.onclick = () => load(true);
  els.from.onchange = els.to.onchange = () => {
    els.range.value = "";
    load();
  };
  els.follow.onclick = follow;
  els.type.onchange = load;
  els.range.onchange = () => {
    els.from.value = els.to.value = "";
    load();
  };
  els.q.onkeydown = (event) => {
    if (event.key === "Enter") load();
  };

  function applyFilters(f) {
    fillTypes([]);
    els.type.value = f.sid || f.severity || f.category || f.suppressed ? "alert" : "";
    els.suppressed.checked = f.suppressed === "true";
    for (const k of [...Object.keys(filters()), "q", "from", "to", "range", "group"]) els[k].value = f[k] || "";
  }
  els.clear.onclick = () => {
    applyFilters({});
    els.clearSearch();
    return load();
  };
  if (initial) applyFilters(initial.filters);
  // the one range of the top bar is this screen's period; the screen's own control can still change it
  const takeRange = () => {
    const p = pickFor("events", rangeNow());
    if (p) els.range.value = p;
    return Boolean(p);
  };
  if (!els.from.value && !els.to.value) takeRange();
  const stopRange = followRange(() => {
    if (takeRange() && running) els.range.onchange();
  });
  const historyFields = [els.from, els.to, els.country];
  for (const field of historyFields) field.parentElement.hidden = true;
  els.store.hidden = true;
  const first = api("/api/flow-store").then((info) => {
    if (!running) return;
    archived = Boolean(info.days);
    for (const field of historyFields) field.parentElement.hidden = !archived;
    showStorage(els.store, info);
    return load();
  }, () => running && load());
  if (initial?.ignored.length) first.then((ok) => {
    if (ok && running) els.error.textContent = `Ignored by the search, not supported yet: ${initial.ignored.join(" ")}`;
  });
  return () => {
    running = false;
    clearTimeout(refresh);
    stopRange();
    stopFollow();
    if (timer !== null) clearTimeout(timer);
    for (const f of filterEls) f.removeEventListener("input", onFilter);
    els.exportJSON.removeEventListener("click", onJSON);
    els.exportCSV.removeEventListener("click", onCSV);
  };
}
