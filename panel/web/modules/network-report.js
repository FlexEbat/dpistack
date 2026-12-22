import { humanBytes } from "./system.js";
import { cell } from "./events-model.js";
import { setDraft } from "./exceptions-model.js";
import { dateLocale, t } from "./i18n.js";
import * as range from "./range.js";

function el(tag, text, cls) {
  const node = document.createElement(tag);
  if (text != null) node.textContent = text;
  if (cls) node.className = cls;
  return node;
}
function button(text, fn) {
  const b = el("button", text);
  b.type = "button";
  b.onclick = fn;
  return b;
}
function input(label, value = "", type = "text") {
  const field = el("input");
  field.type = type;
  field.value = value;
  field.setAttribute("aria-label", label);
  if (type !== "number") field.placeholder = label;
  field.autocomplete = "off";
  return field;
}
function select(label, options) {
  const s = el("select");
  s.setAttribute("aria-label", label);
  for (const [value, text] of options) {
    const o = el("option", text);
    o.value = value;
    s.append(o);
  }
  return s;
}
function row(...nodes) {
  const bar = el("div", null, "toolbar");
  bar.append(...nodes);
  return bar;
}
function table(headers, rows) {
  const wrap = el("div", null, "traffic-table");
  const grid = el("table");
  const tr = el("tr");
  for (const title of headers) tr.append(el("th", title));
  grid.append(tr);
  let count = 0;
  const more = button("Show more", render);
  function render() {
    for (const values of rows.slice(count, count + 100)) {
      const line = el("tr");
      for (const value of values) {
        const td = el("td");
        td.append(value ?? "—");
        line.append(td);
      }
      grid.append(line);
    }
    count += 100;
    more.hidden = count >= rows.length;
  }
  wrap.append(grid, more);
  render();
  if (!rows.length) wrap.append(el("p", "No matches", "muted"));
  return wrap;
}
const bytes = a => a.Sent + a.Received;
const when = v => new Date(v).toLocaleString(dateLocale());
const recent = (a, now) => Date.parse(a.First) >= now - 86400000;
const names = a => Object.keys(a.Apps).sort((x, y) => a.Apps[y] - a.Apps[x]);
const series = values => {
  const max = Math.max(1, ...values);
  return values.map(x => "▁▂▃▄▅▆▇█"[Math.round(x / max * 7)]).join("");
};

export function overview(assets, now) {
  const peers = new Set(), countries = new Set();
  let active = 0, fresh = 0;
  for (const a of Object.values(assets)) {
    if (Date.parse(a.Last) >= now - 300000) active++;
    if (recent(a, now)) fresh++;
    for (const [ip,p] of Object.entries(a.Peers)) {
      if (!assets[ip]) peers.add(ip);
      if (p.Country) countries.add(p.Country);
    }
  }
  return [Object.keys(assets).length, active, peers.size, countries.size, fresh];
}

export function connections(pairs) {
  return [...pairs].sort((a,b) => b.Bytes - a.Bytes).slice(0,40);
}

function drawMap(n, open, now) {
  const pairs = n.Pairs || [];
  const top = connections(pairs);
  const ids = new Set(top.flatMap(p => [p.From,p.To]));
  for (const a of Object.values(n.Assets)) if (!Object.keys(a.Peers).length) ids.add(a.IP);
  const groups = new Map();
  for (const id of ids) {
    const name = n.Assets[id]?.Segment || "Internet";
    if (!groups.has(name)) groups.set(name, []);
    groups.get(name).push(id);
  }
  const wrap = el("div", null, "network-map card");
  if (!ids.size) return el("p", "No assets observed in this period.", "muted empty");
  const svg = (tag, attrs) => {
    const node = document.createElementNS("http://www.w3.org/2000/svg",tag);
    for (const [k,v] of Object.entries(attrs)) node.setAttribute(k,v);
    return node;
  };
  const columns = [...groups.keys()].sort((a,b) => Number(a === "Internet") - Number(b === "Internet"));
  const width = Math.max(640, columns.length * 225);
  const height = Math.max(270, Math.max(...[...groups.values()].map(g=>g.length)) * 88 + 58);
  const graph = svg("svg",{width,height,viewBox:`0 0 ${width} ${height}`});
  const lines = svg("g",{}), dots = svg("g",{});
  graph.append(lines,dots);
  const points = new Map();
  const totals = new Map();
  for (const p of top) for (const id of [p.From,p.To]) totals.set(id, (totals.get(id)||0)+p.Bytes);
  const max = Math.max(...totals.values(),1);
  columns.forEach((name,i) => {
    const group = groups.get(name);
    const x = width * (i + .5) / columns.length;
    const label = svg("text",{x,y:26,class:"net-heading"});
    label.textContent = name;
    dots.append(label);
    group.forEach((id,j) => {
      const a = n.Assets[id];
      const y = 40 + (height - 44) * (j + .5) / group.length;
      const r = 9 + 15 * Math.sqrt((totals.get(id)||0)/max);
      points.set(id,{x,y});
      const g = svg("g",{transform:`translate(${x} ${y})`});
      const text = svg("text",{y:39});
      const title = svg("title",{});
      const caption = a ? a.Name || id : id.slice(1) || "—";
      text.textContent = `${caption.length>24 ? `${caption.slice(0,21)}…` : caption}${a && recent(a,now) ? " *" : ""}`;
      title.textContent = `${caption} · ${humanBytes(totals.get(id)||0)}`;
      if (a) {
        g.setAttribute("role","button");
        g.setAttribute("tabindex","0");
        g.onclick = () => open(id);
        g.onkeydown = e => { if (["Enter"," "].includes(e.key)) { e.preventDefault(); open(id); } };
      }
      g.append(title,svg("circle",{r,class:a?.Alerts ? "net-alert" : a ? "net-local" : "net-remote"}),text);
      dots.append(g);
    });
  });
  for (const p of top) {
    const a=points.get(p.From), b=points.get(p.To);
    const dx = a.x === b.x ? 84 : (b.x-a.x)/2;
    const path = svg("path",{d:`M${a.x},${a.y} C${a.x+dx},${a.y} ${a.x+dx},${b.y} ${b.x},${b.y}`, "stroke-width":1+4*Math.sqrt(p.Bytes/Math.max(1,top[0].Bytes))});
    const title = svg("title",{});
    title.textContent = humanBytes(p.Bytes);
    path.append(title);
    lines.append(path);
  }
  wrap.append(graph);
  const result = el("div");
  result.append(wrap,el("p","Size shows traffic. A ring marks alerts. * marks a new asset. Internet peers are grouped by country.","muted"));
  if (pairs.length>40) result.append(el("p",`And ${pairs.length-40} more pairs`,"muted"));
  return result;
}

function editor(device, old, save) {
  const form = el("form", null, "card net-form");
  const name = input("Name",old?.Name);
  name.required = true;
  name.pattern = "[A-Za-z0-9_\\-]{1,32}";
  name.readOnly = !!old;
  const kind = select("Kind",["ping","tcp","http","https","dns"].map(k=>[k,k.toUpperCase()]));
  const version = select("Version",[["2c","SNMP v2c"],["3","SNMP v3 · SHA-256 / AES"]]);
  if (old) { if (device) version.value=old.Version; else kind.value=old.Kind; }
  const target = input("Target",old?.Target), resolver = input("DNS server",old?.Resolver);
  target.required=true;
  const every=input("Interval in seconds",old?.Every || 60,"number");
  every.min=30; every.max=3600;
  const threshold=input("Failures before alert",old?.Threshold || 3,"number");
  threshold.min=1;threshold.max=20;
  const creds = ["Community","User","Auth","Privacy"].map(k=>input(k,"","password"));
  function field(title,node) {
    const label=el("label",title);
    label.append(node);
    form.append(label);
    return label;
  }
  field("Name",name);
  if (device) field("Version",version); else field("Kind",kind);
  field("Target",target);
  const dns = field("DNS server",resolver);
  const secrets = ["Community","SNMP user","Authentication password","Privacy password"].map((k,i)=>field(k,creds[i]));
  function update() {
    dns.hidden = device || kind.value!=="dns";
    resolver.required=!dns.hidden;
    target.placeholder = device ? "192.0.2.1" : {ping:"192.0.2.1",tcp:"example.org:443",http:"http://example.org/",https:"https://example.org/",dns:"example.org"}[kind.value];
    secrets.forEach((f,i)=>{
      f.hidden=!device || (i===0)!==(version.value==="2c");
      creds[i].required=!f.hidden;
      if (i>=2) creds[i].minLength=8;
    });
  }
  kind.onchange=version.onchange=update;
  update();
  field("Interval in seconds",every);
  field("Failures before alert",threshold);
  const submit=el("button","Save");
  submit.type="submit";
  form.append(row(submit,button("Cancel",()=>form.remove())));
  form.onsubmit=async e=>{
    e.preventDefault();
    const data={Name:name.value,Kind:device?"snmp":kind.value,Target:target.value.trim(),Every:Number(every.value),Threshold:Number(threshold.value)};
    if (!dns.hidden) data.Resolver=resolver.value;
    if (device) {
      data.Version=version.value;
      data.Credentials=version.value==="2c"?{Community:creds[0].value}:{User:creds[1].value,Auth:creds[2].value,Privacy:creds[3].value};
    }
    submit.disabled=true;
    await save("PUT",data);
    submit.disabled=false;
  };
  return form;
}

function targets(device, list, admin, save) {
  const box=el("div"), form=el("div"), detail=el("div");
  function edit(old) {form.replaceChildren(editor(device,old,save));form.querySelector("input").focus();}
  const rates = v => v == null ? "—" : `${(v/1e6).toFixed(2)} Mb/s`;
  function ports(d) {
    detail.replaceChildren(el("h3",d.Name),row(el("span","Last sample","muted"),when(d.Device.At*1000)),table(["Port","Name","Received","Sent","Inbound","Outbound","Errors"],Object.entries(d.Device.Ports).map(([id,p])=>[id,p.Name,humanBytes(p.In),humanBytes(p.Out),rates(p.InBps),rates(p.OutBps),p.Errors])));
  }
  box.append(el("p",device?"SNMP polls start after you add a device. Enter credentials again when editing.":"Probes start after you add a monitor. Consecutive failures trigger an alert.","muted"));
  if (admin) box.append(button(device?"Add a device":"Add a monitor",()=>edit(null)));
  const heads=["Name",device?"Version":"Kind","Target","Every","Last","24 hours"];
  if (device) heads.push("Uptime","Ports","Inbound","Outbound","Errors");
  heads.push("Failure threshold");
  const rows=list.map(d=>{
    const samples=d.Samples||[], last=samples.at(-1);
    const good=samples.filter(s=>s.OK).length;
    const state=el("span",last ? last.OK ? `${last.Millis} ms` : last.Status || "Failed" : "Waiting",last ? last.OK?"badge ok":"badge crit":"muted");
    if (last) state.title=when(last.At*1000);
    const history=el("span",last ? `${(100*good/samples.length).toFixed(1)}% ${series(samples.slice(-12).map(s=>Number(s.OK)))}` : "—","mono");
    const values=[d.Name,device?d.Version:d.Kind,d.Resolver?`${d.Target} via ${d.Resolver}`:d.Target,`${d.Every} s`,state,history];
    if (device) {
      const ps=Object.values(d.Device?.Ports||{});
      const total = read => {
        const values = ps.map(read).filter(Number.isFinite);
        return last?.OK && values.length ? rates(values.reduce((a,b)=>a+b,0)) : "—";
      };
      values.push(d.Device?`${(d.Device.Uptime/8640000).toFixed(1)} d`:"—",d.Device?button(String(ps.length),()=>ports(d)):"—",total(p=>p.InBps),total(p=>p.OutBps),d.Device?ps.reduce((s,p)=>s+p.Errors,0):"—");
    }
    values.push(d.Threshold);
    if (admin) values.push(row(button("Edit",()=>edit(d)),button("Remove",()=>{
      if (confirm(t(`Remove ${d.Name}?`))) save("DELETE",{Name:d.Name});
    })));
    return values;
  });
  if (admin) heads.push("");
  box.append(form,table(heads,rows),detail);
  return box;
}

const headers=["Address","Name","Tags","First seen","Last seen","Peers","Traffic","Alerts","Applications"];
function columns(a,tags) {
  return [a.IP,a.Name||"—",(tags[a.IP]||[]).join(", "),when(a.First),when(a.Last),Object.keys(a.Peers).length,humanBytes(bytes(a)),a.Alerts,names(a).join(", ")];
}
function download(assets,tags) {
  const csv=[headers.map(t),...assets.map(a=>columns(a,tags))].map(r=>r.map(cell).join(",")).join("\r\n");
  const a=el("a");
  a.download="network.csv";
  a.href=URL.createObjectURL(new Blob([csv],{type:"text/csv;charset=utf-8"}));
  a.click();
  setTimeout(()=>URL.revokeObjectURL(a.href),1000);
}
function segments(n, areas) {
  const box=el("div");
  const keys=[...new Set([...Object.keys(n.Matrix),...Object.values(n.Matrix).flatMap(Object.keys)])].sort();
  box.append(el("h3","Traffic between segments"),table(["From / to",...keys],keys.map(src=>[src,...keys.map(dst=>humanBytes(n.Matrix[src]?.[dst]||0))])));
  const entries=n.Segments.split(",").filter(Boolean);
  const form=el("div");
  function edit(index) {
    const [label,cidr]=(entries[index]||"").split("=");
    const name=input("Name",label), prefix=input("CIDR",cidr);
    form.replaceChildren(row(name,prefix,button("Review in Settings",()=>{
      entries[index]=`${name.value}=${prefix.value}`;
      areas.stage({NET_SEGMENTS:entries.join(",")});
    })));
    name.focus();
  }
  const can=areas.me.perms.includes("settings.edit");
  box.append(el("h3","Segments"),table(["Name","CIDR",""],entries.map((s,i)=>[...s.split("="),can?row(button("Edit",()=>edit(i)),button("Remove",()=>areas.stage({NET_SEGMENTS:entries.filter((_,k)=>k!==i).join(",")}))):""])));
  if (can) box.append(button("Add segment",()=>edit(entries.length)),form);
  return box;
}

export function startReport(api, areas, onError) {
  const root=areas.report;
  const tabs=["Map","Assets","Interfaces","Segments","Monitors","Devices (SNMP)"];
  const summary=el("div",null,"net-stats"), nav=row(), main=el("div"), drawer=el("aside",null,"card network-detail");
  const layout=el("div",null,"net-layout"), message=el("p",null,"error");
  message.setAttribute("role","alert");
  drawer.hidden=true;
  layout.append(main,drawer);
  let peer=new URLSearchParams(location.hash.split("?")[1]).get("ip");
  let tab=peer?1:new URLSearchParams(location.hash.split("?")[1]).get("tab")==="devices"?5:0, data, now, visible=[], ticket=0, active=true, refresh;
  const actions=tabs.map((label,i)=>{
    const b=button(label,()=>{peer=null;tab=i;draw();});
    b.dataset.network=String(i);
    return b;
  });
  const csv=button("Export CSV",()=>download(visible,data.Tags));
  const note=el("p",null,"muted");
  nav.append(...actions,button("Refresh",()=>tab>=4?draw():load()),csv);
  root.replaceChildren(summary,note,nav,message,layout);

  function fail(err) {
    if (!active) return;
    if (err.status===401) return onError(err);
    message.textContent=err.status===413?"Choose a shorter period.":err.status===400?"Check the name, address and input format.":"Network data could not be read or saved.";
  }
  async function save(path,method,body) {
    try {
      await api(path,{method,headers:{"Content-Type":"application/json"},body:JSON.stringify(body)});
      if (active) { if (tab>=4) draw(); else load(); }
    } catch (e) {fail(e);}
  }
  function open(ip) {
    peer=ip;
    const a=data.Network.Assets[ip];
    const close=button("Close",()=>{drawer.hidden=true;peer=null;});
    const links=row(button("Search its events",()=>areas.runSearch(`ip:${ip}`)),button("Show its traffic",()=>{location.hash=`traffic?ip=${encodeURIComponent(ip)}`;}));
    drawer.replaceChildren(row(el("h3",ip),close),links);
    drawer.hidden=false;
    if (!a) {
      drawer.append(el("p","No local asset observed for this address in this period.","muted"));
      return;
    }
    const can=p=>areas.me.perms.includes(p);
    if (can("rules.edit")) links.append(button("Create exception",()=>{
      setDraft({kind:"suppress",scope:"one",side:"src",ip,sid:"",expiry:"default"});
      location.hash="exceptions";
    }));
    if (can("ips.manage")) links.append(button("Block in IPS",()=>areas.block(ip)));
    const tags=(data.Tags[ip]||[]).join(", ");
    drawer.append(el("strong",a.Name||ip),el("p",a.Segment),el("p",tags,"muted"));
    if (can("assets.edit")) {
      const field=input("Tags",tags);
      drawer.append(row(field,button("Save tags",()=>save("/api/network/tags","PUT",{Address:ip,Tags:field.value.split(",").map(x=>x.trim()).filter(Boolean)}))));
    }
    if (a.MAC) drawer.append(el("p",a.MAC,"mono"),el("p",a.Vendor),el("p","A routed capture may show the router’s MAC for several devices.","muted"));
    drawer.append(el("div","First seen","muted"),when(a.First),el("div","Last seen","muted"),when(a.Last));
    drawer.append(el("h3","Traffic"),el("p",`↑ ${humanBytes(a.Sent)}   ↓ ${humanBytes(a.Received)}`),el("div",series(a.Hours),"mono net-series"));
    drawer.append(table(["Application","Traffic"],names(a).map(k=>[k,humanBytes(a.Apps[k])])));
    const peers=Object.entries(a.Peers).sort((a,b)=>b[1].Bytes-a[1].Bytes);
    drawer.append(table(["Peer","Country","Owner","Traffic"],peers.map(([id,p])=>[id,p.Country,p.Owner,humanBytes(p.Bytes)])));
    for (const [label,items] of [["DNS queries",a.DNS],["TLS server names",a.TLS]]) {
      if (Object.keys(items).length) drawer.append(el("h3",label),el("p",Object.keys(items).join(", ")));
    }
    const alerts=Object.entries(a.Week||{});
    if (alerts.length) drawer.append(table(["Alerts in 7 days","Count"],alerts));
    drawer.append(row(el("strong",a.Alerts),button("Open in Alerts",()=>{location.hash="alerts";})));
    drawer.scrollIntoView({block:"nearest"});
  }
  function assets(all) {
    const box=el("div"), list=el("div"), search=input("Address, name or tag");
    const tags=data.Tags;
    const choices=[...new Set(all.flatMap(a=>tags[a.IP]||[]))].sort();
    const tag=select("Tags",[["","All tags"],...choices.map(k=>[k,k])]);
    function filter() {
      const q=search.value.toLowerCase();
      visible=all.filter(a=>(!tag.value||tags[a.IP]?.includes(tag.value))&&[a.IP,a.Name,...tags[a.IP]||[]].some(v=>v.toLowerCase().includes(q)));
      list.replaceChildren(table(headers,visible.map(a=>[button(a.IP,()=>open(a.IP)),...columns(a,tags).slice(1)])));
    }
    search.oninput=tag.onchange=filter;
    filter();
    box.append(row(search,tag),list);
    return box;
  }
  async function draw() {
    clearTimeout(refresh);
    const id=++ticket;
    actions.forEach((b,i)=>b.setAttribute("aria-pressed",String(tab===i)));
    areas.interfaces.hidden=tab!==2;
    drawer.hidden=true;
    main.replaceChildren();
    message.textContent="";
    if (tab>=4) {
      csv.hidden=true;
      const device=tab===5;
      const path=device?"/api/network/devices":"/api/network/monitors";
      try {
        const list=await api(path);
        if (!active||id!==ticket) return;
        main.append(targets(device,list,areas.me.role==="admin",(method,body)=>save(path,method,body)));
        refresh=setTimeout(()=>{if(!main.querySelector("form")&&!main.contains(document.activeElement)) draw();},30000);
      } catch(e){if(id===ticket) fail(e);}
      return;
    }
    csv.hidden=false;
    if (!data) return;
    const n=data.Network;
    visible=Object.values(n.Assets).sort((a,b)=>bytes(b)-bytes(a));
    if (tab===0) main.append(drawMap(n,open,now));
    if (tab===1) main.append(assets(visible));
    if (tab===3) main.append(segments(n,areas));
    if (peer) open(peer);
  }
  let request=0;
  async function load() {
    const id=++request;
    const end=Date.now();
    const period=range.pickFor("network",range.current()) || "24h";
    const params=new URLSearchParams({from:new Date(end-parseInt(period)*3600000*(period==="7d"?24:1)).toISOString(),to:new Date(end).toISOString()});
    csv.disabled=true;
    try {
      const result=await api(`/api/network?${params}`);
      if (!active||id!==request) return;
      now=end;
      data=result;
      const labels=["Assets seen","Active in 5 minutes","External peers","Countries","New in 24 hours"];
      summary.replaceChildren(...overview(data.Network.Assets,now).map((count,i)=>{
        const card=el("div",null,"card");
        card.append(el("span",labels[i],"muted"),el("strong",count));
        return card;
      }));
      note.replaceChildren(period," · ",el("span",data.Network.Live?"Limited to recent captured events.":"Only addresses observed by the sensor are shown."));
      csv.disabled=false;
      if (tab<4) draw();
    } catch(e){if(id===request&&active){data=null;summary.replaceChildren();if(tab<4){draw();fail(e);}}}
  }
  draw();
  load();
  const off=range.subscribe(load);
  return ()=>{active=false;clearTimeout(refresh);off();root.replaceChildren();};
}
