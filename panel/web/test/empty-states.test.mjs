import test from "node:test";
import assert from "node:assert/strict";
import { start as startEvents } from "../modules/events.js";
import { start as startTraffic } from "../modules/traffic.js";
import { start as startBackups } from "../modules/backups.js";
import { render as renderNetwork } from "../modules/network.js";

// A small stand-in for the page: elements keep their children and the
// properties that the screens set, and an element asked for by name is made.
function node() {
  const kids = [];
  return {
    textContent: "", hidden: false, className: "", value: "", checked: false, disabled: false,
    parentElement: {}, options: kids, dataset: {}, style: {}, children: kids, classList: { add() {}, remove() {}, toggle() {} },
    append(...c) { kids.push(...c); },
    replaceChildren(...c) { kids.length = 0; kids.push(...c); },
    querySelectorAll: () => [], querySelector: () => null,
    addEventListener() {}, removeEventListener() {}, setAttribute() {}, remove() {},
  };
}
const page = () => new Proxy({}, { get: (t, k) => (k in t ? t[k] : (t[k] = node())) });
const textOf = (n) => typeof n === "string" ? n : [n.textContent, ...(n.children || []).map(textOf)].join(" ");
const tick = () => new Promise((r) => setTimeout(r, 15));
const fail = (status) => Object.assign(new Error("failed"), { status });

globalThis.document = { createElement: () => node() };
globalThis.window = { location: { protocol: "http:", hostname: "host", port: "" } };

test("Events: with the viewer off the filters and the export are hidden, with events they are back", async () => {
  const els = page();
  els.limit.value = "50";
  const off = startEvents(async () => ({ available: false, reason: "event view is off (EVE_FILE=no)" }), els, () => {});
  await tick();
  off();
  assert.equal(els.filters.hidden, true);
  assert.equal(els.actions.hidden, true);
  assert.match(textOf(els.list), /event view is off/);

  const on = startEvents(async () => ({ available: true, file_present: true, types: ["alert"], events: [] }), els, () => {});
  await tick();
  on();
  assert.equal(els.filters.hidden, false);
  assert.equal(els.actions.hidden, false);
});

test("Traffic: the controls are hidden while there is no event view and shown with data", async () => {
  const els = page();
  const api = (res) => async (path) => {
    if (path === "/api/settings") throw fail(500);
    return res;
  };
  const off = startTraffic(api({ available: false, reason: "event view is off (EVE_FILE=no)" }), els, () => {});
  await tick();
  off();
  assert.equal(els.controls.hidden, true);
  assert.equal(els.body.hidden, true);

  const flow = { id: 1, type: "flow", time: "2026-11-17T09:00:00Z", event: { src_ip: "10.0.0.5", dest_ip: "1.1.1.1", src_port: 5, dest_port: 443, proto: "TCP", flow: { bytes_toserver: 1, bytes_toclient: 2, pkts_toserver: 1, pkts_toclient: 1 } } };
  const on = startTraffic(api({ available: true, file_present: true, types: ["flow"], events: [flow] }), els, () => {});
  await tick();
  on();
  assert.equal(els.controls.hidden, false);
  assert.equal(els.body.hidden, false);
});

test("Backups: a list that cannot be read leaves no loading placeholder behind", async () => {
  const els = page();
  els.list.children.push(node()); // the placeholder of the page
  const stop = startBackups(async () => { throw fail(500); }, els, () => assert.fail("a 500 is not a sign out"));
  await tick();
  stop();
  assert.match(els.error.textContent, /failed/);
  assert.equal(els.list.children.length, 0);
});

test("Network: a speed the host did not report says so, the other parts sit in a card", () => {
  const areas = { topology: node(), visibility: node(), others: node(), ifaces: node() };
  const status = { components: [{ id: "ntopng", runtime: "host", state: "active", enabled: true, version: "" }] };
  const system = { hostname: "h", interfaces: [{ name: "eth0", state: "up", rx_bytes: 1, tx_bytes: 1 }] };
  renderNetwork({ status, system, mode: null }, areas);
  assert.equal(areas.visibility.hidden, true);
  assert.match(textOf(areas.ifaces), /not reported/);
  const card = areas.others.children.find((c) => /\bcard\b/.test(c.className));
  assert.ok(card, "the parts are in a card");
  assert.match(textOf(card), /ntopng/);
});

test("IPS: IDS mode is named on its badge, and no drop rule counts is said in words", async () => {
  const { render } = await import("../modules/ips.js");
  const { headline } = await import("../modules/ips-model.js");
  assert.equal(headline({ mode: "ids" }).label, "IDS");
  assert.equal(headline(null).label, "unknown");
  const areas = { summary: node(), checks: node(), counters: node(), rules: node(), blocked: node() };
  render({ mode: "ids" }, areas);
  assert.match(textOf(areas.summary), /IDS/);
  assert.doesNotMatch(textOf(areas.summary), /\bna\b/);
  assert.match(textOf(areas.rules), /No drop rule counts/);
});

test("Events pages retained results with the same filters and cursor", async () => {
  const els = page();
  els.limit.value = "50";
  const queries = [];
  const stop = startEvents(async (path) => {
    if (path === "/api/flow-store") return { days: [], rows: 0, bytes: 0, max_hours: 720, max_bytes: 1e10, free_bytes: 1e9 };
    queries.push(new URL(path, "http://host").searchParams);
    return { available: true, file_present: true, types: ["flow"], events: [], next_cursor: queries.length === 2 ? "70:9" : "" };
  }, els, () => {});
  await tick();
  assert.equal(els.store.hidden, false);
  assert.equal(els.from.parentElement.hidden, false);
  els.port.value = "8443";
  els.from.value = "2026-01-01";
  await els.show.onclick();
  assert.equal(els.older.hidden, false);
  await els.older.onclick();
  assert.equal(queries[2].get("cursor"), "70:9");
  assert.equal(queries[2].get("port"), "8443");
  assert.equal(queries[2].get("from"), queries[1].get("from"));
  assert.equal(els.older.hidden, true);
  stop();
});

test("Traffic report tabs, details, range, page bounds and cleanup", async () => {
  const els = page();
  document.createElementNS = node;
  const make = () => {
    const n = node();
    n.listeners = {};
    n.addEventListener = (name, fn) => { n.listeners[name] = fn; };
    n.nodeType = 1;
    return n;
  };
  document.createElement = make;
  let scroll;
  document.querySelector = () => null;
  els.detail.getBoundingClientRect = () => ({ top: -50 });
  window.scrollBy = options => { scroll = options; };
  els.older = make();
  els.load = make();
  const tabs = ["connections","devices","applications","domains","countries","tls"].map(tab => {
    const n = make();
    n.dataset.tab = tab;
    return n;
  });
  els.tabs.querySelectorAll = () => tabs;
  const calls = [];
  const g = { Name:"example.org", Sent:10, Received:20, Previous:15, Flows:1, Peers:{"1.1.1.1":true}, Apps:{tls:true}, Countries:{US:true}, Buckets:Array(48).fill(0) };
  const tls = { SNI:"example.org", Version:"TLS 1.0", JA3:{Hash:"fingerprint"} };
  const data = {
    Count:101, Bytes:30, Encrypted:30, New:1, AppCounts:{tls:1,quic:1}, CountryCounts:{US:1},
    Applications:{tls:{...g,Name:"tls"}}, Domains:{test:g}, Hosts:{test:{...g,Name:"1.1.1.1"}},
    Countries:{US:{...g,Name:"US"}}, Owners:{asn:{...g,Name:"AS123"}}, Marks:Array(48).fill(0),
    TLS:[tls], Flows:[{ID:"18446744073709551615",Src:"10.0.0.2",Dst:"1.1.1.1",App:"tls",Sent:10,Received:20,TLS:tls,Risks:["Test risk"]}],
  };
  const stop = startTraffic(async path => {
    if (path === "/api/pcap") return {mode:"off"};
    if (path === "/api/flow-store") return {days:[]};
    calls.push(new URL(path,"http://host").searchParams);
    return data;
  }, els, assert.fail);
  try {
    await tick();
    assert.equal(els.error.textContent,"");
    const findRow = n => n.className === "clickable" ? n : n.children?.map(findRow).find(Boolean);
    const row = findRow(els.body);
    row.listeners.click({target:{closest:()=>false}});
    assert.deepEqual(scroll, { top: -62, behavior: "instant" });
    await tick();
    assert.match(textOf(els.detail), /Packet capture is off/);
    assert.match(textOf(els.detail),/Test risk/);
    assert.match(textOf(els.detail),/18446744073709551615/);
    els.older.listeners.click();
    await tick();
    assert.equal(calls[1].get("offset"),"100");
    assert.equal(calls[1].get("to"),calls[0].get("to"));
    for (const [i,label] of ["Duration","Peers","Previous period","NXDOMAIN","AS123","fingerprint"].entries()) {
      tabs[i].listeners.click();
      assert.ok(textOf(els.body).includes(label),label);
    }
    const checkbox = (n, value) => n.type === "checkbox" && n.value === value ? n : n.children?.map(child => checkbox(child, value)).find(Boolean);
    for (const [value, checked] of [["tls", true], ["quic", true], ["US", true], ["tls", false]]) {
      const box = checkbox(els.body, value);
      box.checked = checked;
      box.onchange();
      await tick();
    }
    assert.deepEqual(calls.at(-2).getAll("app"), ["tls", "quic"]);
    assert.deepEqual(calls.at(-1).getAll("app"), ["quic"]);
    assert.equal(calls.at(-1).get("country"), "US");
    assert.equal(calls.at(-1).get("offset"), "0");
    els.from.value=els.to.value="2026-10-14";
    els.load.listeners.click();
    await tick();
    assert.equal(Date.parse(calls.at(-1).get("to"))-Date.parse(calls.at(-1).get("from")),86400000);
  } finally {
    stop();
    delete window.scrollBy;
    delete document.querySelector;
    document.createElement = node;
  }
});
