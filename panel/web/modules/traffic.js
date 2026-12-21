// Traffic uses a retained report when available. Standalone panels without
// a store keep the bounded live viewer.
import * as range from "./range.js";
import { chip } from "./pivot.js";
import { setDraft } from "./exceptions-model.js";
import { cell } from "./events-model.js";
import { stackedChart, sparkline } from "./charts.js";
import { renderReport } from "./history.js";

import { dateBounds } from "./flow-store.js";
import { dateLocale, t } from "./i18n.js";
import { applications, availability, connections, detail, devices, domains, filterConnections, filterDomains, ntopngUrl } from "./traffic-model.js";
import { humanBytes } from "./system.js";
import { remoteEnd } from "./geo-model.js";
import { fillGeo } from "./geo.js";

const POLL_MS = 10000;
const SHOWN = 100; // rows drawn per table; the filter narrows the rest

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

// bytesCell is a number with a thin bar under it, to compare the rows.
function bytesCell(value, max) {
  const box = el("span", "cellbar");
  box.append(el("span", "", humanBytes(value)));
  const track = el("i", "cellbar-track");
  const fill = el("i", "cellbar-fill");
  fill.style.width = (max > 0 ? Math.min(1, value / max) * 100 : 0).toFixed(1) + "%";
  track.append(fill);
  box.append(track);
  return box;
}

// chips shows the first applications as small tags and counts the rest.
function chips(apps, limit = 3) {
  const box = el("span", "chips");
  for (const a of apps.slice(0, limit)) box.append(el("span", "tag", a));
  if (apps.length > limit) box.append(el("span", "muted mono", "+" + (apps.length - limit)));
  return box;
}

function table(heads, rows, onRow) {
  const t = el("table");
  const head = el("tr");
  for (const h of heads) head.append(el("th", "", h));
  t.append(head);
  for (const cells of rows) {
    const tr = el("tr");
    cells.values.forEach((v) => {
      const td = el("td");
      if (v && typeof v === "object" && v.nodeType) td.append(v);
      else td.textContent = String(v);
      tr.append(td);
    });
    if (onRow && cells.key) {
      tr.className = "clickable";
      tr.tabIndex = 0;
      tr.addEventListener("click", (ev) => { if (!ev.target.closest("button,a")) onRow(cells.key); });
      tr.addEventListener("keydown", (ev) => {
        if (ev.target === tr && (ev.key === "Enter" || ev.key === " ")) {
          ev.preventDefault();
          onRow(cells.key);
        }
      });
    }
    t.append(tr);
  }
  return t;
}

const endpoint = (ip, port) => (port ? ip + ":" + port : ip);

// view builds what every tab draws from one set of answers and the filter.
export function view(data, state) {
  const conns = connections(data.flow);
  const avail = availability(data, conns);
  if (!avail.ready) return { avail, conns };
  const all = devices(conns, { external: state.external });
  const text = state.text.trim().toLowerCase();
  return {
    avail,
    conns,
    devices: all.filter((d) => !text || d.ip.toLowerCase().includes(text) || d.apps.some((a) => a.includes(text))),
    apps: applications(filterConnections(conns, { text: state.text, device: state.device })),
    domains: filterDomains(domains(data.dns, data.tls), { text: state.text, device: state.device }),
    connections: filterConnections(conns, { text: state.text, device: state.device }),
  };
}

function renderNotes(v, area, ntopng) {
  area.replaceChildren();
  for (const n of v.avail.notes) area.append(el("p", v.avail.ready ? "muted" : "muted empty", n));
  if (ntopng) {
    const p = el("p", "muted");
    const a = el("a", "", "Open ntopng");
    a.href = ntopng;
    a.target = "_blank";
    a.rel = "noopener noreferrer";
    p.append("Per host history and live flows: ", a, ".");
    area.append(p);
  }
}

function renderDetail(state, data, area, pick) {
  if (!state.device) {
    area.hidden = true;
    area.replaceChildren();
    return;
  }
  const d = detail(state.device, connections(data.flow), data.dns, data.tls);
  area.hidden = false;
  const head = el("div", "toolbar");
  head.append(el("strong", "", state.device));
  const clear = el("button", "", "Clear device");
  clear.type = "button";
  clear.addEventListener("click", () => pick(""));
  head.append(clear);
  area.replaceChildren(head);
  if (!d.device) {
    area.append(el("p", "muted empty", "This address is not in the newest flow events."));
    return;
  }
  area.append(
    el("p", "muted", `${d.device.flows} connections, ${humanBytes(d.device.sent)} sent, ${humanBytes(d.device.received)} received, ${d.device.peers} other addresses, last seen ${when(d.device.last)}.`),
  );
  if (d.apps.length) area.append(table(["Application", "Connections", "Traffic"], d.apps.map((a) => ({ values: [a.app, a.flows, humanBytes(a.bytes)] }))));
  if (d.domains.length) area.append(table(["Domain", "Seen via", "Times"], d.domains.map((x) => ({ values: [x.domain, x.via.join(", "), x.count] }))));
}

function renderTab(tab, v, area, pick, geo, selectFlow) {
  const rows = (list) => list.slice(0, SHOWN);
  const more = (list) => (list.length > SHOWN ? el("p", "muted", `Showing ${SHOWN} of ${list.length}; use the filter to narrow the list.`) : null);
  let list;
  let node;
  const geoLines = [];
  switch (tab) {
    case "devices":
      list = v.devices;
      node = list.length
        ? table(
            ["Address", "Connections", "Sent", "Received", "Applications", "Other addresses", "Last seen"],
            rows(list).map((d) => ({ key: d.ip, values: [d.ip, d.flows, bytesCell(d.sent, Math.max(...list.map((x) => x.sent))), bytesCell(d.received, Math.max(...list.map((x) => x.received))), chips(d.apps), d.peers, when(d.last)] })),
            pick,
          )
        : el("p", "muted empty", "No device matches. Private addresses only; switch on external addresses to see the rest.");
      break;
    case "applications":
      list = v.apps;
      node = list.length
        ? table(["Application", "Connections", "Traffic", "Source hosts"], rows(list).map((a) => ({ values: [a.app, a.flows, humanBytes(a.bytes), a.hosts] })))
        : el("p", "muted empty", "No application matches.");
      break;
    case "domains":
      list = v.domains;
      node = list.length
        ? table(["Domain", "Seen via", "Times", "Hosts", "Last seen"], rows(list).map((d) => ({ values: [d.domain, d.via.join(", "), d.count, d.hosts.length, when(d.last)] })))
        : el("p", "muted empty", "No domain matches.");
      break;
    default:
      list = v.connections;
      node = list.length
        ? table(
            ["Time", "From", "To", "Remote end", "Protocol", "Application", "Sent", "Received", "Duration"],
            list.map((c) => {
              // where the end outside this network is and who owns it, added when the lookup answers
              const far = remoteEnd(c.src, c.dst);
              const line = el("span", "muted geo-line");
              if (far) geoLines.push([far, line]);
              return { key: c.id && c, values: [when(c.time), endpoint(c.src, c.sport), endpoint(c.dst, c.dport), line, c.proto, c.app, humanBytes(c.sent), humanBytes(c.received), c.age + " s"] };
            }), selectFlow,
          )
        : el("p", "muted empty", "No connection matches.");
  }
  area.replaceChildren(node);
  fillGeo(geo, geoLines);
  const extra = tab === "connections" ? null : more(list);
  if (extra) area.append(extra);
}

function networkPeer() {
  return new URLSearchParams(globalThis.location?.hash?.split("?")[1]).get("ip") || "";
}

function live(api, els, onError) {
  let running = true;
  let timer = null;
  let request = 0;
  let busy = false;

  let data = { flow: null, dns: null, tls: null };
  let ntopng = "";
  const state = { tab: "devices", text: "", device: "", external: false };

  const selectedFlow = el("div", "");
  function selectFlow(c) {
    selectedFlow.replaceChildren(el("strong", "mono", `${c.id} · ${c.proto}`), action("Close", () => selectedFlow.replaceChildren()));
    packetControls(api, selectedFlow, {ID:c.id, Time:c.time, Proto:c.proto}, els.canDownload, onError);
  }

  function draw() {
    const v = view(data, state);
    renderNotes(v, els.notes, v.avail.ready ? ntopng : "");
    els.body.hidden = !v.avail.ready;
    els.detail.hidden = !v.avail.ready;
    els.controls.hidden = !v.avail.ready;
    if (!v.avail.ready) {
      els.detail.replaceChildren();
      return;
    }
    for (const b of els.tabs.querySelectorAll("button[data-tab]")) b.setAttribute("aria-pressed", String(b.dataset.tab === state.tab));
    renderDetail(state, data, els.detail, pick);
    if (state.tab === "connections") { els.detail.hidden = false; els.detail.append(selectedFlow); }
    else selectedFlow.replaceChildren();
    renderTab(state.tab, v, els.body, pick, els.geo, selectFlow);
  }

  function pick(ip) {
    state.device = ip;
    if (ip) state.tab = "connections";
    draw();
  }

  async function once() {
    const ticket = ++request;
    els.older.hidden = true;

    busy = true;
    const get = type => api(`/api/eve?limit=500&type=${type}`);
    const [flow, dns, tls, settings] = await Promise.allSettled([get("flow"), get("dns"), get("tls"), api("/api/settings")]);
    if (ticket !== request) return;
    busy = false;
    if (!running) return;
    for (const r of [flow, dns, tls, settings]) {
      if (r.status === "rejected" && r.reason && r.reason.status === 401) return onError(r.reason);
    }
    const ok = (r) => (r.status === "fulfilled" ? r.value : null);
    data = { flow: ok(flow), dns: ok(dns), tls: ok(tls) };

    if (settings.status === "fulfilled") ntopng = ntopngUrl(settings.value, window.location);
    els.error.textContent = flow.status === "rejected" ? "The panel could not read the events." : "";
    draw();
  }

  const onTab = (ev) => {
    const b = ev.target.closest("button[data-tab]");
    if (!b) return;
    state.tab = b.dataset.tab;
    draw();
  };
  const onText = () => {
    state.text = els.text.value;
    draw();
  };
  const onExternal = () => {
    state.external = els.external.checked;
    draw();
  };
  state.text = els.text.value = networkPeer();
  els.external.checked = false;
  els.tabs.addEventListener("click", onTab);
  els.text.addEventListener("input", onText);
  els.external.addEventListener("change", onExternal);

  once();
  timer = setInterval(() => {
    if (!busy) once();
  }, POLL_MS);
  return () => {
    running = false;
    if (timer !== null) clearInterval(timer);
    els.tabs.removeEventListener("click", onTab);
    els.text.removeEventListener("input", onText);
    els.external.removeEventListener("change", onExternal);
  };
}

const total = g => g.Sent + g.Received;
const ranked = groups => Object.values(groups).sort((a,b) => total(b)-total(a) || b.Flows-a.Flows);
const percent = (n,d) => d ? `${(100*n/d).toFixed(1)}%` : "—";
const pivot = (kind,value) => value ? chip(document,kind,value) : "—";
function link(label,href) {
  const a = el("a","link",label);
  a.href = href;
  return a;
}
function action(label,fn) {
  const b = el("button","",label);
  b.type = "button";
  b.onclick = fn;
  return b;
}
function list(values,kind) {
  const line = el("div","chips");
  for (const name of Object.keys(values)) line.append(pivot(kind,name));
  return line;
}
export function tlsFlags(tls, now = Date.now()) {
  const flags = [];
  if (/^(TLS\s*)?1\.[01]$/i.test(tls.Version)) flags.push("Obsolete TLS");
  if (tls.Subject && tls.Subject === tls.Issuerdn) flags.push("Possibly self-signed");
  const expiry = Date.parse(tls.NotAfter);
  if (expiry < now) flags.push("Expired");
  else if (expiry <= now+30*86400000) flags.push("Expires within 30 days");
  return flags;
}
export function packetReference(f) {
  if (!/^[1-9]\d{0,19}$/.test(f.ID) || !Number.isFinite(Date.parse(f.Time)) || !/^(TCP|UDP)$/i.test(f.Proto)) return null;
  return {flow_id:String(f.ID), time:f.Time};
}

async function packetControls(api, area, flow, allowed, onError) {
  const box = el("div", "toolbar");
  const status = el("span", "muted");
  status.setAttribute("role", "status");
  box.append(status);
  area.append(box);
  try {
    const ring = await api("/api/pcap");
    if (ring.mode === "off") {
      status.textContent = "Packet capture is off.";
      return;
    }
    box.prepend(el("strong", "", ring.mode === "alerts" ? "Packets from the alert onward" : "All packets"), humanBytes(ring.capacity));
    if (!ring.files) {
      status.textContent = "No packets retained yet.";
      return;
    }
    box.append(el("span", "", "Oldest packet"), when(new Date(ring.oldest * 1000).toISOString()));
    const ref = packetReference(flow);
    if (!allowed || !ref) {
      status.textContent = allowed ? "Select a recorded TCP or UDP flow." : "Packet download permission required.";
      return;
    }
    const button = action("Download PCAP", async () => {
      button.disabled = true;
      status.textContent = "Extracting packets…";
      try {
        const blob = await api("/api/pcap", {method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(ref)});
        const url = URL.createObjectURL(blob);
        const a = document.createElement("a");
        a.href = url;
        a.download = `flow-${ref.flow_id}.pcap`;
        a.click();
        setTimeout(() => URL.revokeObjectURL(url), 30000);
        status.textContent = humanBytes(blob.size);
      } catch (error) {
        status.textContent = error.message;
        if (error.status === 401) onError(error);
      } finally {
        button.disabled = false;
      }
    });
    box.append(button, el("small", "muted", "Downloads are audited and may contain sensitive data."));
  } catch (error) {
    status.textContent = "Packet capture status unavailable.";
    if (error.status === 401) onError(error);
  }
}

function flowDetail(f,area,api,els,onError) {
  const title = el("div","toolbar");
  title.append(el("strong","mono",`${f.ID || "—"} · ${f.Proto}`),pivot("ip",f.Src),String(f.Sport),"→",pivot("ip",f.Dst),String(f.Dport),pivot("app",f.App),f.DPI ? "nDPI" : "",action("Close",()=>area.replaceChildren()));
  area.replaceChildren(title);
  packetControls(api, area, f, els.canDownload, onError);
  const line = (label,value) => {
    const row = el("p","");
    row.append(el("strong","",label)," · ",value || "—");
    area.append(row);
  };
  line("Sent",humanBytes(f.Sent));
  line("Received",humanBytes(f.Received));
  line("Packets",String(f.Packets));
  line("Duration",`${f.Age} s`);
  line("Active days in the last 30 days",String(f.Days));
  line("Prior DNS answer",pivot("domain",f.DNS));
  line("Risks (nDPI)",f.Risks?.join(", "));
  line("Alerts",f.Alerts?.join(", "));
  if (f.TLS) {
    line("TLS",pivot("domain",f.TLS.SNI));
    line("Version",f.TLS.Version);
    line("JA3",f.TLS.JA3.Hash);
    line("Certificate",[f.TLS.Subject,f.TLS.Issuerdn,f.TLS.NotAfter].filter(Boolean).join(" · "));
  }
  const links = el("div","toolbar");
  if (f.ID) links.append(link("Same flow events",`#events?q=flow_id:${f.ID}`));
  links.append(link("Search this host",`#events?q=ip:${encodeURIComponent(f.Src)}`),action("Create exception",()=>{
    setDraft({kind:"suppress",scope:"one",side:"src",ip:f.Src,sid:"",expiry:"default"});
    location.hash="exceptions";
  }));
  area.append(links);
  // Account for the wrapping toolbar on desktop and the static header on mobile.
  const header = document.querySelector("#overview > header");
  const inset = header && getComputedStyle(header).position === "sticky" ? header.offsetHeight : 0;
  window.scrollBy({top: area.getBoundingClientRect().top - inset - 12, behavior: "instant"});
}

function chart(data,from,to) {
  const step = (to-from)/48;
  const apps = ranked(data.Applications);
  const names = apps.slice(0,5).map(g=>g.Name);
  if (apps.length>5) names.push(t("Other"));
  const series = names.map((name,i)=>({name,tone:`c${i+1}`,values:Array(48).fill(0)}));
  apps.forEach((g,i)=>g.Buckets.forEach((n,j)=>{series[Math.min(i,5)].values[j]+=n*8000/step;}));
  const labels = data.Marks.map((_,i)=>new Date(from+i*step).toLocaleString(dateLocale(),{month:"short",day:"numeric",hour:"2-digit",minute:"2-digit"}));
  const markers = data.Marks.flatMap((n,index)=>n?[{index,severity:2}]:[]);
  const root = el("div","");
  const key = el("div","toolbar");
  key.append(el("strong","","Bits per second"));
  for (const s of series) key.append(el("i",`dot tone-${s.tone}`),s.name);
  root.append(key,stackedChart({series,labels,markers,format:n=>Math.round(n).toLocaleString()}));
  return root;
}

function reportRows(tab,data,area) {
  const rows = [];
  const add = (...values)=>rows.push({values});
  let heads;
  if (tab==="connections") {
    heads=["Time","From","To","Application","Bytes","Duration","Alerts"];
    for (const f of data.Flows || []) {
      const dest = el("div","");
      dest.append(pivot("ip",f.Dst),el("small","muted",` ${f.Dport} · ${f.Country} ${f.Owner}`));
      if (f.TLS?.SNI || f.DNS) dest.append(pivot("domain",f.TLS?.SNI || f.DNS));
      const source = el("div","");
      source.append(pivot("ip",f.Src),el("small","muted",` ${f.Sport} · ${f.Proto}`));
      rows.push({key:f,values:[when(f.Time),source,dest,pivot("app",f.App),humanBytes(total(f)),`${f.Age} s`,f.Alerts?.length || 0]});
    }
  } else if (tab==="devices") {
    heads=["Host","Sent","Received","Flows","Peers","Applications","Countries","Alerts","Traffic"];
    for (const g of ranked(data.Hosts)) {
      const host=el("div","");
      host.append(pivot("ip",g.Name),link("Network",`#network?ip=${encodeURIComponent(g.Name)}`));
      add(host,humanBytes(g.Sent),humanBytes(g.Received),g.Flows,Object.keys(g.Peers).length,list(g.Apps,"app"),Object.keys(g.Countries).join(", "),g.Alerts,sparkline({rx:g.Buckets,tx:[],label:g.Name}));
    }
  } else if (tab==="applications") {
    heads=["Application","Flows","Bytes","Share","Previous period","Change"];
    for (const g of ranked(data.Applications)) add(pivot("app",g.Name),g.Flows,bytesCell(total(g),data.Bytes),percent(total(g),data.Bytes),humanBytes(g.Previous),percent(total(g)-g.Previous,g.Previous));
  } else if (tab==="domains") {
    heads=["Domain","Hosts","Records","NXDOMAIN","New"];
    for (const g of ranked(data.Domains)) add(pivot("domain",g.Name),list(g.Peers,"ip"),g.Flows,percent(g.NX,g.Answers),g.New?"✓":"");
  } else if (tab==="countries") {
    heads=["Country / ASN","Bytes","Flows","Peers"];
    for (const g of [...ranked(data.Countries),...ranked(data.Owners)]) add(g.Name,bytesCell(total(g),data.Bytes),g.Flows,list(g.Peers,"ip"));
  } else {
    heads=["Server name","Records","Version","JA3","Certificate","Expires","Warnings"];
    const events=data.TLS || [];
    const counts=new Map();
    for (const x of events) counts.set(x.SNI,(counts.get(x.SNI)||0)+1);
    const versions = new Map();
    for (const x of events) versions.set(x.Version || "—", (versions.get(x.Version || "—") || 0) + 1);
    const summary = el("div", "toolbar");
    for (const [version,n] of versions) summary.append(el("span", "tag", `${version} · ${percent(n,events.length)}`));
    area.append(summary);
    const old=events.filter(x=>tlsFlags(x).includes("Obsolete TLS")).length;
    area.append(el("p","muted",`${t("Obsolete TLS")} · ${percent(old,events.length)}`));
    if (!events.some(x=>x.JA3.Hash)) area.append(el("p","muted","JA3 unavailable. Check ja3-fingerprints in Suricata."));
    for (const x of events.sort((a,b)=>counts.get(b.SNI)-counts.get(a.SNI))) add(pivot("domain",x.SNI),counts.get(x.SNI),x.Version,x.JA3.Hash,x.Subject,when(x.NotAfter),tlsFlags(x).map(t).join(", "));
  }
  if (tab === "connections") {
    return {heads, rows, csv: [
      ["time", "flow_id", "src_ip", "src_port", "dest_ip", "dest_port", "proto", "application", "sent", "received", "packets", "seconds", "country", "owner", "sni", "risks", "alerts"],
      ...(data.Flows || []).map(f => [f.Time, f.ID, f.Src, f.Sport, f.Dst, f.Dport, f.Proto, f.App, f.Sent, f.Received, f.Packets, f.Age, f.Country, f.Owner, f.TLS?.SNI, f.Risks?.join(", "), f.Alerts?.join(", ")]),
    ]};
  }
  return {heads,rows};
}

function exportRows({heads, rows, csv: raw}) {
  const values = raw || [heads.map(t), ...rows.map(r => r.values.map(v => {
    if (!v?.nodeType) return v;
    const chips = [...v.querySelectorAll(".pivot-chip")];
    return chips.length ? chips.map(c => c.textContent).join(", ") : v.textContent;
  }))];
  const csv = values.map(row=>row.map(cell).join(",")).join("\r\n");
  const url=URL.createObjectURL(new Blob([csv],{type:"text/csv;charset=utf-8"}));
  const a=link("",url);
  a.download="traffic.csv";
  a.click();
  setTimeout(()=>URL.revokeObjectURL(url),1000);
}

function retained(api, els, onError, info) {
  const abort=new AbortController();
  const listen=(node,type,fn)=>node.addEventListener(type,fn,{signal:abort.signal});
  let ticket=0, timer, busy=false, offset=0, tab="connections", data, bounds, custom=false, selected;
  const filters=new URLSearchParams();
  let appliedDates = new URLSearchParams();
  const tabs=[...els.tabs.querySelectorAll("button[data-tab]")];
  const external=els.external.parentElement;
  external.hidden=true;
  els.controls.hidden=els.period.hidden=els.body.hidden=els.detail.hidden=false;
  els.text.value=networkPeer();
  els.from.value=els.to.value="";
  els.detail.replaceChildren();
  els.body.replaceChildren();
  const layout=el("div","traffic-layout");
  const facets=el("aside","traffic-facets"), main=el("div","traffic-main");
  layout.append(facets,main);
  els.body.append(layout);
  const back = action("Previous page", () => load(Math.max(0, offset - 100), true));
  const csv=action("Export CSV",()=>exportRows(selected));
  const reset=action("Clear filters",()=>{
    for (const k of [...filters.keys()]) filters.delete(k);
    els.text.value="";
    load();
  });
  csv.disabled=true;
  els.controls.append(reset,csv);
  els.period.append(back);
  back.hidden=els.older.hidden=true;
  tabs.forEach(b=>{
    b.hidden=false;
    if (b.dataset.tab==="connections") b.textContent="Flows";
    if (b.dataset.tab==="devices") b.textContent="Hosts";
    listen(b,"click",()=>{tab=b.dataset.tab;els.detail.replaceChildren();if(data)draw();});
  });
  function facet(key,label,options) {
    const field=el("label","",label);
    const select=el("select","");
    for (const [value,name] of options) {
      const option=el("option","",name);
      option.value=value;
      select.append(option);
    }
    select.value=filters.get(key)||"";
    select.name=key;
    select.onchange=()=>{
      if(select.value) filters.set(key,select.value);
      else filters.delete(key);
      load();
    };
    field.append(select);
    facets.append(field);
  }
  function choices(key, label, counts) {
    const field = el("fieldset", "");
    field.append(el("legend", "", label));
    const selected = new Set(filters.getAll(key));
    const entries = Object.entries(counts).sort((a, b) => b[1] - a[1]);
    for (const value of selected) {
      if (!Object.hasOwn(counts, value)) entries.push([value, 0]);
    }
    const group = el("div", "traffic-choices");
    for (const [value, count] of entries) {
      const row = el("label", "");
      const box = el("input", "");
      box.type = "checkbox";
      box.name = key;
      box.value = value;
      box.checked = selected.has(value);
      box.onchange = () => {
        if (box.checked) filters.append(key, value);
        else filters.delete(key, value);
        load();
      };
      row.append(box, el("span", "", value), el("small", "muted", count));
      group.append(row);
    }
    if (!entries.length) group.append(el("small", "muted", "No matches"));
    field.append(group);
    facets.append(field);
  }
  function draw() {
    for (const b of tabs) b.setAttribute("aria-pressed", String(b.dataset.tab === tab));
    const active = document.activeElement;
    facets.replaceChildren();
    facet("direction", "Direction", [["", "Both"], ["out", "Outbound"], ["in", "Inbound"]]);
    choices("app", "Application", data.AppCounts);
    choices("country", "Country", data.CountryCounts);
    if (active?.type === "checkbox") {
      const replacement = [...facets.querySelectorAll("input")].find(b => b.name === active.name && b.value === active.value);
      replacement?.focus({preventScroll: true});
      replacement?.scrollIntoView({block: "nearest"});
    }
    facet("encrypted","Encrypted",[["","All"],["yes","Yes"],["no","No"]]);
    facet("alerts","Alerts",[["","All"],["yes","With alerts"]]);
    facet("sort","Sort by",[["","Newest first"],["bytes","Bytes"]]);
    const tiles=el("div","toolbar");
    for (const [label,value] of [["Bytes",humanBytes(data.Bytes)],["Flows",data.Count],["Hosts",Object.keys(data.Hosts).length],["Countries",Object.keys(data.Countries).length],["Encrypted share",percent(data.Encrypted,data.Bytes)],["New destinations",data.New]]) {
      const box=el("div","");
      box.append(el("div","muted",label),el("strong","",value));
      tiles.append(box);
    }
    els.notes.replaceChildren(tiles,el("p","muted",`${when(bounds.get("from"))} – ${when(bounds.get("to"))}`));
    const from=Date.parse(bounds.get("from"));
    if (info.first && from < Date.parse(info.first)) {
      els.notes.append(link("Limited retention. See daily totals in History.", "#history"));
      const day = bounds.get("from").slice(0,10);
      const older = el("details", "");
      older.append(el("summary", "", day));
      const body = el("div", "");
      older.append(body);
      els.notes.append(older);
      older.ontoggle = async () => {
        if (!older.open || body.childElementCount) return;
        try {
          const res = await api(`/api/history/report?kind=daily&date=${day}`);
          if (older.isConnected) renderReport(res, body, els.geo);
        } catch (e) {
          if (older.isConnected && e.status === 401) onError(e);
          body.textContent = "No matches";
        }
      };
    }
    main.replaceChildren();
    if(data.Count) main.append(chart(data,from,Date.parse(bounds.get("to"))));
    selected=reportRows(tab,data,main);
    const flows=tab==="connections";
    back.hidden=!flows||!offset;
    els.older.hidden=!flows||offset+100>=data.Count;
    csv.disabled=!selected.rows.length;
    if (!selected.rows.length) main.append(el("p","muted empty","No matches"));
    else {
      const wrap=el("div","traffic-table");
      const render = count => {
        wrap.replaceChildren(table(selected.heads, selected.rows.slice(0, count), f => flowDetail(f, els.detail, api, els, onError)));
        if (count < selected.rows.length) wrap.append(action("Show more", () => render(count + SHOWN)));
      };
      render(SHOWN);
      main.append(wrap);
    }
  }
  async function load(next=0,paging=false) {
    clearTimeout(timer);
    const id=++ticket;
    busy=true;
    els.detail.replaceChildren();
    csv.disabled=true;
    const p=new URLSearchParams(filters);
    if(els.text.value)p.set("q",els.text.value);
    const now=Date.now();
    const hours={"1h":1,"6h":6,"24h":24,"7d":168}[range.current()]||24;
    const dates = appliedDates;
    p.set("to",dates.get("to")||new Date(now).toISOString());
    p.set("from",dates.get("from")||new Date(Date.parse(p.get("to"))-hours*3600000).toISOString());
    if(paging && bounds) {
      p.set("from",bounds.get("from"));
      p.set("to",bounds.get("to"));
    }
    p.set("offset",String(next));
    try {
      const res=await api(`/api/flow-store/traffic?${p}`);
      if(id!==ticket)return;
      offset=next;
      bounds=p;
      data=res;
      els.error.textContent="";
      draw();
    } catch(e) {
      if(id!==ticket)return;
      if(e.status===401)return onError(e);
      els.error.textContent="Could not load traffic. Try a shorter period.";
      back.hidden=els.older.hidden=true;
      main.replaceChildren();
      els.notes.replaceChildren();
      csv.disabled=true;
      data=null;
    } finally {if(id===ticket)busy=false;}
  }
  listen(els.text,"input",()=>{clearTimeout(timer);timer=setTimeout(()=>load(),250);});
  listen(els.load, "click", () => {
    appliedDates = dateBounds(els.from.value, els.to.value);
    custom = appliedDates.size > 0;
    load();
  });
  listen(els.older,"click",()=>load(offset+100,true));
  const unsubscribe = range.subscribe(() => {
    custom = false;
    appliedDates = new URLSearchParams();
    els.from.value = els.to.value = "";
    load();
  });
  const poll = setInterval(() => {
    if (busy || custom || offset || document.hidden || els.detail.childElementCount) return;
    if (els.notes.querySelector("details[open]") || els.body.contains(document.activeElement)) return;
    load();
  }, POLL_MS);
  load();
  return ()=>{
    ++ticket;
    clearTimeout(timer);
    clearInterval(poll);
    els.detail.replaceChildren();
    els.notes.replaceChildren();
    abort.abort();
    unsubscribe();
    back.remove();reset.remove();csv.remove();layout.remove();
    external.hidden=false;
    for(const b of tabs){
      b.hidden=["countries","tls"].includes(b.dataset.tab);
      if(b.dataset.tab==="connections") b.textContent="Connections";
      if(b.dataset.tab==="devices") b.textContent="Devices";
    }
  };
}

export function start(api, els, onError) {
  let stopped=false,stop;
  els.period.hidden=true;
  api("/api/flow-store").then(info=>{
    if(!stopped)stop=info.days?retained(api,els,onError,info):live(api,els,onError);
  }).catch(e=>{
    if(stopped)return;
    if(e.status===401)onError(e);
    else stop=live(api,els,onError);
  });
  return ()=>{stopped=true;stop?.();};
}
