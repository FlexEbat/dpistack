import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { words, parseSearch, hashOf, textOf, setPending, takePending, wire } from "../modules/search.js";
import { viewFromHash } from "../modules/shell.js";
import { filterEvents } from "../modules/events-model.js";

const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const read = (f) => readFileSync(join(web, f), "utf8");

test("a line is split into words; a quoted phrase stays whole, with or without a key", () => {
  assert.deepEqual(words('10.0.0.5  sid:2001219 "bad.com"'), ["10.0.0.5", "sid:2001219", "bad.com"]);
  assert.deepEqual(words('category:"Potentially Bad Traffic" x'), ["category:Potentially Bad Traffic", "x"]);
  assert.deepEqual(words('   '), []);
});

test("keys set the filters of the Events screen, and sev, app and sni are the screen's severity, protocol and TLS server name", () => {
  const { filters, ignored } = parseSearch("ip:10.0.0.5 sid:2001219 sev:1 app:tls sni:bad.com category:Malware");
  assert.deepEqual(filters, { ip: "10.0.0.5", sid: "2001219", severity: "1", proto: "tls", sni: "bad.com", domain: "", category: "Malware", q: "" });
  assert.deepEqual(ignored, []);
});

test("a bare address, rule number and domain are recognised; other words are text", () => {
  assert.deepEqual(parseSearch("10.0.0.5").filters.ip, "10.0.0.5");
  assert.deepEqual(parseSearch("fe80::1").filters.ip, "fe80::1");
  assert.equal(parseSearch("2001219").filters.sid, "2001219");
  assert.equal(parseSearch("bad.example.com").filters.domain, "bad.example.com");
  const t = parseSearch("scan from outside");
  assert.equal(t.filters.q, "scan from outside");
  assert.equal(t.filters.ip + t.filters.sid + t.filters.domain, "");
  assert.equal(parseSearch("12345").filters.sid, "", "five digits are not a rule number");
  assert.equal(parseSearch("12345").filters.q, "12345");
});

test("a word the screen cannot filter yet is reported, not dropped quietly", () => {
  const r = parseSearch("src:10.0.0.5 port:443 country:DE sev:9 sid:abc evil");
  assert.deepEqual(r.ignored, ["sev:9", "sid:abc"]);
  assert.equal(r.filters.src, "10.0.0.5");
  assert.equal(r.filters.port, "443");
  assert.equal(r.filters.country, "DE");
  assert.equal(r.filters.q, "evil");
  assert.equal(r.filters.severity, "");
  assert.equal(parseSearch("https://example.com/x").filters.q, "https://example.com/x", "a link is text, not a key");
});

test("the filters of a search select the events that the screen would show", () => {
  const ev = (src, dest, sid, sev, sni) => ({ event: { src_ip: src, dest_ip: dest, proto: "TCP", app_proto: "tls", tls: { sni }, alert: { signature_id: sid, severity: sev, category: "x" } } });
  const events = [ev("10.0.0.5", "1.1.1.1", 2001219, 1, "bad.com"), ev("10.0.0.6", "1.1.1.1", 2001219, 3, "ok.com"), ev("10.0.0.5", "8.8.8.8", 5, 1, "ok.com")];
  assert.equal(filterEvents(events, parseSearch("10.0.0.5 sev:1").filters).length, 2);
  assert.equal(filterEvents(events, parseSearch("sid:2001219 app:tls").filters).length, 2);
  assert.equal(filterEvents(events, parseSearch("bad.com").filters).length, 1);
});

test("a search lives in the address, and a plain screen address still names its screen", () => {
  const h = hashOf('sid:2001219 "bad.com"');
  assert.equal(h, "#events?q=sid%3A2001219%20%22bad.com%22");
  assert.equal(textOf(h), 'sid:2001219 "bad.com"');
  assert.equal(textOf("#events"), "");
  assert.equal(textOf("#alerts?q=x"), "");
  assert.equal(viewFromHash(h, ["events", "alerts"]), "events");
  assert.equal(viewFromHash("#/events?q=x", ["events"]), "events");
  assert.equal(viewFromHash("#nothing?q=x", ["events"]), "");
});

test("a pending search is used once", () => {
  setPending("10.0.0.5 sev:1");
  assert.equal(takePending().filters.ip, "10.0.0.5");
  assert.equal(takePending(), null);
  setPending("   ");
  assert.equal(takePending(), null);
});

test("Enter runs the search, Escape leaves the box, and / opens it only from outside a field", () => {
  const log = [];
  const handlers = { input: null, doc: null };
  const input = { value: "  sid:1  ", addEventListener: (_t, f) => (handlers.input = f), blur: () => log.push("blur"), focus: () => log.push("focus") };
  const doc = { addEventListener: (_t, f) => (handlers.doc = f) };
  wire(doc, input, (text) => log.push("go:" + text));
  handlers.input({ key: "Enter" });
  input.value = "   ";
  handlers.input({ key: "Enter" });
  handlers.input({ key: "Escape" });
  assert.deepEqual(log, ["go:sid:1", "blur"]);
  log.length = 0;
  let prevented = 0;
  const press = (key, target, mods = {}) => handlers.doc({ key, target, preventDefault: () => prevented++, ...mods });
  press("/", { tagName: "BODY" });
  press("/", { tagName: "INPUT" });
  press("/", { tagName: "TEXTAREA" });
  press("/", { tagName: "DIV", isContentEditable: true });
  press("/", { tagName: "BODY" }, { ctrlKey: true });
  press("a", { tagName: "BODY" });
  assert.deepEqual(log, ["focus"]);
  assert.equal(prevented, 1);
});

test("the page has the box, hidden by role, and the screens take the search", () => {
  const html = read("index.html");
  assert.match(html, /<div id="search-box" class="gsearch"><input id="global-search" type="search"[^>]*aria-label="Search events"/);
  const app = read("app.js");
  assert.match(app, /\$\("search-box"\)\.hidden = !account\.visibleViews\(\["events"\]/);
  assert.match(app, /search\.takePending\(\)/);
  assert.match(read("modules/events.js"), /export function start\(api, els, onError, initial = null\)/);
});

test("EveBox search accepts all fields and distinguishes literal phrases", () => {
  const { filters, ignored } = parseSearch('src:192.0.2.1 dst:2001:db8::1 ip:192.0.2.1 port:443 host:proxy country:DE app:tls sni:bad.com domain:example.org sid:2001219 sev:2 category:"Possible Leak" flow_id:18446744073709551615 suppressed:true "bad.com"');
  assert.deepEqual(ignored, []);
  assert.deepEqual(filters, {
    src:"192.0.2.1", dst:"2001:db8::1", ip:"192.0.2.1", port:"443", host:"proxy", country:"DE",
    proto:"tls", sni:"bad.com", domain:"example.org", sid:"2001219", severity:"2", category:"Possible Leak",
    flow_id:"18446744073709551615", suppressed:"true", q:"bad.com",
  });
  assert.equal(parseSearch('"sid:2001219" "192.0.2.1"').filters.q, "sid:2001219 192.0.2.1");
});

test("bad values and duplicate fields are reported, keeping the first value", () => {
  const bad = ["src:300.1.1.1","dst:bad::bad::1","flow_id:18446744073709551616","sid:0","port:65536","sev:","country:XYZ","port:80","proto:udp"];
  const {filters, ignored} = parseSearch(["port:443","app:tls",...bad].join(" "));
  assert.equal(filters.port, "443");
  assert.equal(filters.proto, "tls");
  assert.deepEqual(ignored,bad);
});
