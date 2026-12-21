// Panel suppressions preserve EVE records. Engine limits still reload Suricata.

import { defaultText, expiryText, formToBody, ordered, scopeText, summary, stateOf, takeDraft, thresholdText, parseThreshold } from "./exceptions-model.js";

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function start(api, els, onError) {
  let running = true;
  let list = null;
  let editing = "", counts = {}, rows = [], revision = 0;
  const get = id => document.getElementById(`exc-${id}`);
  const abort = new AbortController();
  const listen = (node, type, fn) => node.addEventListener(type, fn, { signal: abort.signal });
  const button = (text, fn) => {
    const b = el("button", "", text);
    b.type = "button";
    b.onclick = fn;
    return b;
  };
  function reset() {
    editing = "";
    get("cancel").hidden = true;
    els.kind.disabled = false;
    els.add.textContent = "Add exception";
    get("dest").value = "";
    fillForm({kind:"suppress",sid:"",scope:"one",side:"src",ip:"",expiry:"default"});
  }
  function bodyFor(e) {
    return { kind:"suppress",scope:"panel",replace:e.id,sid:e.sid,behaviour:e.behaviour,track:e.track==="any"?"":e.track,
      ip:e.ip==="any"?"":e.ip,dest:e.dest,note:e.note,days:30 };
  }
  async function change(e,pause) {
    try {
      await post("/api/exceptions",{...bodyFor(e),pause});
      await load();
    } catch (err) { fail(err); }
  }
  function edit(e) {
    editing = e.id;
    get("cancel").hidden = false;
    els.kind.disabled = true;
    els.add.textContent = "Save";
    els.days.value = Math.max(1,e.days_left ?? 30);
    get("dest").value = e.dest || "";
    fillForm({...e,scope:e.track==="any"?"everyone":"one",side:e.track==="dst"?"dst":"src",
      ip:e.ip==="any"?"":e.ip,expiry:e.days_left==null?"never":"days"});
    if (e.behaviour) get("check").focus(); else els.sid.focus();
  }
  function filtered() {
    const query = get("filter").value.trim().toLowerCase();
    return rows.filter(r => r.time*1000 >= Date.now()-Number(get("range").value)*86400000 &&
      [r.suppressed_by,r.note,r.event.src_ip,r.event.dest_ip,r.event.alert.signature_id,r.event.alert.signature]
        .some(v => String(v ?? "").toLowerCase().includes(query)));
  }
  function renderLog() {
    const box = get("rows");
    box.replaceChildren();
    const matches = filtered();
    if (!matches.length) box.append(el("p","muted","No matching alerts."));
    for (const r of matches) {
      const e = r.event;
      const item = el("details");
      item.append(el("summary","",`${e.timestamp} · ${e.alert.signature_id ?? ""} ${e.alert.signature} · ${e.src_ip} → ${e.dest_ip} · ${r.suppressed_by} ${r.note}`),
        el("pre","",JSON.stringify(e,null,2)));
      box.append(item);
    }
  }
  async function importFile() {
    const file = get("import").files[0];
    if (!file || !list) return;
    get("import").value = "";
    try {
      const bodies = parseThreshold(await file.text(),list.today);
      if (!bodies.length || !confirm("Import suppressions into the panel and rate limits into Suricata? Each successful entry is saved immediately.")) return;
      for (const body of bodies) await post("/api/exceptions",body);
    } catch (err) {
      fail(err);
    } finally {
      if (running) await load();
    }
  }
  function download(name, content) {
    const link = el("a");
    link.href = URL.createObjectURL(new Blob([content],{type:"text/plain"}));
    link.download = name;
    link.click();
    setTimeout(()=>URL.revokeObjectURL(link.href),1000);
  }
  function invalidate() {
    revision++;
    get("impact").textContent = "";
  }

  const post = (path, body) =>
    api(path, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });

  function fail(err) {
    if (err.status === 401) return onError(err);
    // A refusal of the checker carries its words in body.output.
    const out = err.body && err.body.output ? "\n" + err.body.output : "";
    els.error.textContent = err.message + out;
    els.message.textContent = "";
  }

  // The form shows only the fields the chosen kind uses.
  function syncForm() {
    const limit = els.kind.value === "limit";
    invalidate();
    get("check-box").hidden = limit;
    get("rule").hidden = !limit && Boolean(get("check").value);
    get("preview").hidden = limit;
    get("pair").hidden = limit || els.scope.value==="everyone" || els.side.value!=="src";
    const everyone = !limit && els.scope.value === "everyone";
    els.scopeBox.hidden = limit;
    els.sideBox.hidden = everyone;
    els.ipBox.hidden = limit || everyone;
    els.countBox.hidden = !limit;
    els.secondsBox.hidden = !limit;
    els.daysBox.hidden = els.expiry.value !== "days";
  }

  function readForm() {
    return {
      kind: els.kind.value,
      sid: els.sid.value,
      behaviour: els.kind.value === "suppress" ? get("check").value : "",
      scope: els.scope.value,
      side: els.side.value,
      ip: els.ip.value,
      count: els.count.value,
      seconds: els.seconds.value,
      expiry: els.expiry.value,
      days: els.days.value,
      note: els.note.value,
    };
  }

  function fillForm(d) {
    els.kind.value = d.kind;
    get("check").value = d.behaviour || "";
    els.sid.value = d.behaviour ? "" : d.sid;
    els.scope.value = d.scope;
    els.side.value = d.side;
    els.ip.value = d.ip;
    els.expiry.value = d.expiry;
    els.note.value = d.note || "";
    els.message.textContent = d.signature ? `Rule ${d.sid}: ${d.signature}. Scope starts as the source address of the alert; change it if needed.` : "";
    syncForm();
  }

  async function add(preview = false) {
    els.error.textContent = "";
    const checked = formToBody(readForm());
    if (checked.problem) {
      els.error.textContent = checked.problem;
      return;
    }
    if (checked.body.kind==="suppress") {
      checked.body.scope="panel";
      if (!get("pair").hidden) checked.body.dest=get("dest").value.trim();
      if (editing) checked.body.replace=editing;
      if (preview) {
        const request=++revision;
        try {
          const result=await post("/api/exceptions/preview",checked.body);
          if (running && request===revision) get("impact").textContent =
            `Last 24 hours in recent events: ${result.hidden} of ${result.total} alerts for this rule would be hidden. Other rules: 0.`;
        } catch (err) { if (running && request===revision) fail(err); }
        return;
      }
    }
    if (checked.warnings.length && !confirm(`${checked.warnings.join("\n")}\n\nAdd it?`)) return;
    els.add.disabled = true;
    els.message.textContent = checked.body.scope==="panel" ? "" : "Checking the file with Suricata and reloading...";
    try {
      const res = await post("/api/exceptions", checked.body);
      if (!running) return;
      reset();
      els.message.textContent = checked.body.scope==="panel" ? "Panel exception saved." : `Added ${res.id}. Suricata reloaded.`;
      els.sid.value = "";
      els.note.value = "";
      await load();
    } catch (err) {
      fail(err);
    } finally {
      els.add.disabled = false;
    }
  }

  async function remove(entry) {
    if (!confirm(`Remove this exception?\n\nRule ${entry.behaviour || entry.sid}: ${scopeText(entry)}`)) return;
    els.error.textContent = "";
    try {
      await post("/api/exceptions/remove", { id: entry.id });
      if (!running) return;
      els.message.textContent = `Removed ${entry.id}.`;
      await load();
    } catch (err) {
      fail(err);
    }
  }

  function render() {
    els.summary.textContent = summary(list);
    els.hint.textContent = defaultText(list);
    const query=get("search").value.trim().toLowerCase();
    const entries = ordered(list.entries).filter(e=>
      (!get("state").value || get("state").value===stateOf(e)) &&
      [e.behaviour,e.sid,e.ip,e.dest,e.note,e.by,e.id].some(v=>String(v??"").toLowerCase().includes(query)));
    if (!entries.length) {
      els.list.replaceChildren();
      return;
    }
    const t = el("table");
    const head = el("tr");
    for (const h of ["Rule", "Applies to", "State", "Expiry", "Added by", "Note", ""]) head.append(el("th", "", h));
    t.append(head);
    for (const e of entries) {
      const tr = el("tr");
      if (e.kind === "other") {
        tr.append(el("td", "", "not managed"), el("td", "", e.note), el("td", "", "never expires"), el("td", "", ""), el("td", "", "A line written by hand; edit it in Configs."), el("td"));
      } else {
        tr.append(
          el("td", "", `${e.behaviour || e.sid} (${e.kind === "limit" ? "limit" : "silent"})`),
          el("td", "", scopeText(e)),
          el("td","",stateOf(e)),
          el("td", "", expiryText(e)),
          el("td", "", `${e.by || ""} ${e.added || ""}`),
          el("td", "", e.note || ""),
        );
        const td = el("td");
        const b = el("button", "", "Remove");
        b.type = "button";
        b.addEventListener("click", () => remove(e));
        if (e.scope==="panel") {
          const c=counts[e.id] || {};
          const last=c.last?new Date(c.last*1000).toLocaleString():"—";
          td.append(el("p","muted",`Hits: ${c.day||0} in 24 hours, ${c.week||0} in 7 days, ${c.total||0} total. Last: ${last}. Eligible notifications: ${c.would_notify||0}.`),
            button("Edit",()=>edit(e)),button("Renew 30 days",()=>change(e,0)),
            button("Pause 24 hours",()=>change(e,24)));
        } else td.append(el("span","muted","Engine"));
        const history = el("details");
        history.append(el("summary","","History of this rule"));
        history.ontoggle = async () => {
          if (!history.open || history.childElementCount>1) return;
          try {
            const [info, recent] = await Promise.all([
              api(`/api/rules/describe?sids=${e.sid}`),
              api(`/api/eve?type=alert&limit=500&q=${e.sid}`),
            ]);
            const rule=info.rules.find(r=>r.sid===e.sid);
            if (rule) history.append(el("p","",`${rule.action} · ${rule.msg} · ${rule.where}`));
            for (const row of recent.events.filter(row=>row.event.alert?.signature_id===e.sid)) {
              history.append(el("p","",`${row.time} · ${row.event.src_ip} → ${row.event.dest_ip}`));
            }
          } catch (err) { fail(err); }
        };
        td.append(b);
        if (!e.behaviour) td.append(history);
        tr.append(td);
      }
      t.append(tr);
    }
    els.list.replaceChildren(t);
  }

  async function load() {
    try {
      list = await api("/api/exceptions");
      if (!running) return;
      render();
      rows=[];
      renderLog();
      const request=list;
      do {
        const result=await api(`/api/exceptions/suppressed?offset=${rows.length}`);
        if (!running || request!==list) return;
        counts=result.counts;
        rows.push(...result.rows);
        if (!result.rows.length || rows.length>=result.size) break;
      } while (running);
      renderLog();
      render();
    } catch (err) {
      if (err.status!==403) fail(err);
    }
  }

  for (const k of ["search","state"]) listen(get(k),"input",()=>list && render());
  for (const k of ["filter","range"]) listen(get(k),"input",renderLog);
  listen(get("export"),"click",()=>download("suppressed.json",JSON.stringify(filtered())));
  listen(get("transfer"),"click",()=>list && download("exceptions.txt",thresholdText(list.entries)));
  listen(get("import"),"change",importFile);
  listen(get("review"),"click",()=>{get("state").value="Expiring";get("search").value="";if(list)render();});
  listen(get("preview"),"click",()=>add(true));
  listen(get("cancel"),"click",reset);
  listen(get("check"),"change",syncForm);
  listen(els.side,"change",syncForm);
  listen(els.sid.closest(".card"),"input",invalidate);
  const onChange = () => syncForm();
  const onAdd = () => add();
  for (const k of ["kind", "scope", "expiry"]) els[k].addEventListener("change", onChange);
  els.add.addEventListener("click", onAdd);

  const d = takeDraft();
  if (d) fillForm(d);
  else {
    els.kind.value = "suppress";
    els.scope.value = "one";
    els.expiry.value = "default";
    syncForm();
  }
  load();
  return () => {
    running = false;
    abort.abort();
    for (const k of ["kind", "scope", "expiry"]) els[k].removeEventListener("change", onChange);
    els.add.removeEventListener("click", onAdd);
  };
}
