// The Tests screen: run the verification tests and show every result as a
// row with its status and the reason. "Last result" is read from the server,
// so it is still there after the panel or the page is restarted.

import { dateLocale, t as translate } from "./i18n.js";
const STATUS = { pass: "passed", fail: "failed", skip: "skipped" };
function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}



function when(iso) {
  if (!iso) return "";
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? iso : d.toLocaleString(dateLocale());
}

// rows draws the results. The status is a word as well as a style, so it
// reads without colour.
export function rows(results) {
  const t = el("table");
  const head = el("tr");
  for (const h of ["Test", "Status", "Time, ms", "Reason", "When"]) head.append(el("th", "", h));
  t.append(head);
  for (const r of results) {
    const tr = el("tr");
    const st = el("td", `status-${STATUS[r.status] ? r.status : "unknown"}`, STATUS[r.status] || r.status);
    tr.append(el("td", "", r.name), st, el("td", "", r.duration_ms === undefined ? "" : String(r.duration_ms)), el("td", "", r.detail || ""), el("td", "", when(r.timestamp)));
    t.append(tr);
  }
  return t;
}

export function catalogue(config) {
  return [
    ["Capture and pipeline", [
      ["packets", "Capture activity", "Compare the last two packet counters"],
      ["fresh", "EVE freshness", "Check for updates in the last two minutes"],
      ["capture", "Mirror visibility", "Look for traffic between other hosts"],
    ]],
    ["Detection", [
      ["bittorrent", "BitTorrent replay", config.live ? "Replay also touches the interface" : "Replay a sample capture offline", config.live],
      ["local", "Local rule", "Replay the first local rule on the sample capture"],
      ["known", "Known test alert", "http://testmynids.org/uid/index.html", true],
    ]],
    ["Applications", [
      ["https", "HTTPS and server name", config.url || "TEST_HTTPS_URL", true],
      ["dns", "DNS lookup", "example.org", true],
      ["http", "Plain HTTP", "http://example.org/", true],
      ["icmp", "ICMP echo", "example.org", true],
    ]],
    ["Enrichment", [
      ["ndpi", "nDPI plugin", "Check Suricata keyword support"],
      ["geoip", "GeoIP lookup", "Find the country for 1.1.1.1 locally"],
    ]],
    ["Protection", [["ips", "IPS rule test", "Simulate drops on a sample capture"]]],
    ["Platform", [
      ["disk", "Disk space", "Check for at least 1 GiB free"],
      ["clock", "Clock", "Check time synchronization"],
      ["cert", "Panel certificate", "Check validity for the next seven days"],
      ["backup", "Last backup", "Find the latest scheduled archive"],
    ]],
    ["Delivery", ["log", "tg", "mail", "webhook", "syslog"].map((id,i) =>
      [`delivery-${id}`, ["Log", "Telegram", "Email", "Webhook", "Syslog"][i], "Send a marked test message", id !== "log"])],
    ["Custom checks", (config.checks || []).map(c => [c.id, c.name, c.address, true])],
  ];
}

export function expectation(kind, address) {
  if (kind === "dns") return ["dns", "rrname", address];
  try {
    const url = new URL(address);
    return url.protocol === "https:" ? ["tls", "sni", url.hostname] : ["http", "hostname", url.hostname];
  } catch {
    return ["http", "hostname", ""];
  }
}

export function recentChecks(history, name) {
  return history.filter(r => r.name === name).slice(0,10).reverse();
}

function button(label, fn, cls) {
  const b = el("button", cls, label);
  b.type = "button";
  b.onclick = fn;
  return b;
}

export function start(api, els, onError, me) {
  const get = id => document.getElementById(`tests-${id}`);
  const edit = me.perms.includes("settings.edit");
  const canRun = me.perms.includes("tests.run");
  const operator = canRun && ["operator","admin"].includes(me.role);
  let running = true, busy = false, history = [], results = [], config = {}, timer, shown = 50;
  const post = (url, body) => api(url,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)});
  const plan = get("plan"), custom = get("custom");
  plan.hidden = !edit;
  custom.hidden = !operator;
  plan.open = custom.open = false;
  get("form").reset();

  function fail(err) {
    if (err.status === 401) return onError(err);
    els.error.textContent = err.message;
  }

  function drawLog() {
    const log = get("log");
    log.replaceChildren(history.length ? rows(history.slice(0,shown)) : el("p","muted","No tests have run yet."));
    if (history.length > shown) log.append(button("Show more",()=>{ shown+=50; drawLog(); }));
  }

  function draw() {
    const latest = new Map(results.map(r=>[r.name,r]));
    const groups = catalogue(config);
    const labels = new Map(groups.flatMap(([,items])=>items.map(([id,label])=>[id,label])));
    for (const r of history) if (!latest.has(r.name) && labels.has(r.name)) latest.set(r.name,r);
    const all = button("Run all",()=>run("all"),"primary");
    all.disabled = busy || !canRun;
    all.title = "Run built in checks including live traffic. Mirror visibility and delivery are manual.";
    els.buttons.replaceChildren(all,el("span","muted",config.schedule && config.schedule!=="off" ? `Daily at ${config.schedule}` : "Schedule off"));
    if (history.length) els.buttons.append(el("span","muted",`Last run ${when(history[0].timestamp)}`));
    const totals = new Map();
    for (const r of latest.values()) if (labels.has(r.name)) totals.set(r.status,(totals.get(r.status)||0)+1);
    for (const [status,n] of totals) {
      const count = el("span",`status-${status}`,n);
      count.append(" ",el("span","",STATUS[status]));
      els.buttons.append(count);
    }
    const root = els.result;
    root.replaceChildren();
    for (const [title,items] of groups) {
      if (!items.length) continue;
      const group = el("section","card check-group");
      group.append(el("h3","",title));
      for (const [id,label,detail,live] of items) {
        const r = latest.get(id);
        const row = el("div","check-row");
        const info = el("div");
        info.append(el("strong","",label));
        if (live) {
          const tag = el("span","chip","Live traffic");
          tag.title = "Sends traffic from the sensor";
          info.append(" ",tag);
        }
        info.append(el("div","muted",detail));
        const disabled = id==="known" && !config.known;
        const outcome = el("div");
        outcome.append(el("span",`status-${r?.status || "unknown"}`,disabled ? "Disabled" : STATUS[r?.status] || "Not run"));
        if (r) outcome.append(" ",el("span","muted",`${r.duration_ms} ms`),el("div","muted",r.detail));
        const trend = el("div","check-trend");
        const series = recentChecks(history,id);
        for (const mark of series) {
          const point = el("span",`status-${mark.status}`,mark.status==="pass" ? "●" : mark.status==="fail" ? "×" : "–");
          point.title = `${when(mark.timestamp)} · ${translate(STATUS[mark.status])} · ${mark.duration_ms} ms`;
          trend.append(point);
        }
        const actions = el("div","toolbar");
        const delivery = id.startsWith("delivery-");
        const b = button("Run",()=>run(id,undefined,live || delivery));
        b.disabled = busy || !canRun || disabled || (delivery && !edit);
        if (live) b.title = "Sends traffic from the sensor";
        actions.append(b);
        if (delivery && r?.status==="fail") {
          const link = el("a","","Open Alerts");
          link.href="#alerts";
          actions.append(link);
        }
        if (id.startsWith("custom-")) actions.append(button("Remove",async()=>{
          if (!confirm("Remove this check from the schedule and catalogue?")) return;
          try { await api(`/api/tests/custom/${id}`,{method:"DELETE"}); await load(); } catch(err) { fail(err); }
        }));
        row.append(info,outcome,trend,actions);
        group.append(row);
      }
      root.append(group);
    }
    drawLog();
  }

  async function load() {
    try {
      const [last,log,data] = await Promise.all([
        api("/api/tests/last"), api("/api/tests/history"),
        operator ? api("/api/tests/custom") : api("/api/settings"),
      ]);
      if (!running) return;
      if (operator) config=data;
      else {
        const values = new Map((data.keys||[]).map(k=>[k.key,k.value]));
        config={schedule:values.get("TEST_SCHEDULE"),known:values.get("TEST_KNOWN_ALERT")==="yes",live:values.get("TEST_BT_LIVE")==="yes",url:values.get("TEST_HTTPS_URL")};
      }
      if (!plan.open) {
        get("time").value = config.schedule==="off" ? "" : config.schedule || "";
        get("known").checked = Boolean(config.known);
      }
      history = Array.isArray(log) ? log : [];
      results = last.results || [];
      busy = Boolean(last.running);
      draw();
      if (busy) timer=setTimeout(load,3000);
    } catch (err) { if (running) fail(err); }
  }

  async function run(id,body,live=false) {
    if (busy || ((live || id==="all") && !confirm("Run this check? It sends traffic from the sensor."))) return;
    busy=true;
    els.error.textContent="";
    els.note.textContent="The test is running, please wait…";
    draw();
    try {
      const answer=await post(`/api/tests/${id}`,body);
      if (!running) return;
      const names = new Map(catalogue(config).flatMap(([,items])=>items.map(([key,label])=>[key,label])));
      els.note.textContent=answer.map(r=>`${body?.name || translate(names.get(r.name) || r.name)} · ${translate(STATUS[r.status])} · ${translate(r.detail)}`).join("\n");
    } catch (err) {
      if (running) { els.note.textContent=""; fail(err); }
    } finally {
      busy=false;
      if (running) await load();
    }
  }

  async function savePlan(off) {
    const time=get("time").value;
    if (busy) return;
    if (!off && !time) { els.error.textContent="Choose a daily time."; return; }
    const values={TEST_SCHEDULE:off?"off":time,TEST_KNOWN_ALERT:get("known").checked?"yes":"no"};
    try {
      const check=await post("/api/settings/check",{values});
      if (!check.ok || check.warnings?.length) throw new Error("Review the test settings in Settings.");
      await post("/api/settings/apply",{values});
      plan.open=false;
      els.error.textContent="";
      await load();
    } catch(err) { fail(err); }
  }
  get("off").onclick=()=>savePlan(true);
  get("save-plan").onclick=()=>savePlan(false);
  const suggest=()=>{
    const [event,field,value]=expectation(get("kind").value,get("address").value.trim());
    get("event").value=`${event}.${field}`;
    get("value").value=value;
  };
  get("kind").onchange=suggest;
  get("address").oninput=suggest;
  get("form").onsubmit=async e=>{
    e.preventDefault();
    const kind=get("kind").value, address=get("address").value.trim();
    const [event,field]=expectation(kind,address);
    const body={name:get("name").value.trim(),kind,address,event,field,value:get("value").value.trim(),timeout:Number(get("timeout").value)};
    if (e.submitter?.value!=="save") return run("once",body,true);
    try {
      await post("/api/tests/custom",body);
      custom.open=false;
      get("form").reset();
      els.error.textContent="";
      await load();
    } catch(err) { fail(err); }
  };
  load();
  return ()=>{running=false;clearTimeout(timer);};
}
