import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { queryFor, itemsFor, pivotsOf, chip, copyText, start } from "../modules/pivot.js";
import { parseSearch } from "../modules/search.js";

const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const read = (f) => readFileSync(join(web, f), "utf8");

test("a value becomes the line of the search box that finds it again, for every kind", () => {
  assert.equal(queryFor("ip", "10.0.0.5"), "ip:10.0.0.5");
  assert.equal(queryFor("domain", "bad.example.com"), "domain:bad.example.com");
  assert.equal(queryFor("sid", 2001219), "sid:2001219");
  assert.equal(queryFor("app", "tls"), "app:tls");
  assert.equal(queryFor("app", "my app"), 'app:"my app"');
  // and the search box understands every line the menu writes
  const f = (kind, value) => parseSearch(queryFor(kind, value));
  assert.equal(f("ip", "10.0.0.5").filters.ip, "10.0.0.5");
  assert.equal(f("ip", "fe80::1").filters.ip, "fe80::1");
  assert.equal(f("domain", "bad.example.com").filters.domain, "bad.example.com");
  assert.equal(f("sid", "2001219").filters.sid, "2001219");
  assert.equal(f("app", "my app").filters.proto, "my app");
  for (const [k, v] of [["ip", "10.0.0.5"], ["domain", "a.example.com"], ["sid", "2001219"], ["app", "dns"]]) assert.deepEqual(f(k, v).ignored, []);
});

test("every kind has a search and a copy, and an unknown kind has no menu", () => {
  for (const kind of ["ip", "domain", "sid", "app"]) assert.deepEqual(itemsFor(kind).map((i) => i.id), ["search", "copy"]);
  assert.deepEqual(itemsFor("country"), []);
  assert.match(itemsFor("ip")[0].label, /address/);
  assert.match(itemsFor("sid")[0].label, /rule/);
});

test("an event lists what it is about once each, in reading order", () => {
  const alert = { src_ip: "10.0.0.5", dest_ip: "1.1.1.1", app_proto: "tls", tls: { sni: "bad.com" }, alert: { signature_id: 2001219 } };
  assert.deepEqual(pivotsOf(alert), [
    { kind: "ip", value: "10.0.0.5" },
    { kind: "ip", value: "1.1.1.1" },
    { kind: "sid", value: "2001219" },
    { kind: "domain", value: "bad.com" },
    { kind: "app", value: "tls" },
  ]);
  assert.deepEqual(pivotsOf({ src_ip: "10.0.0.5", dest_ip: "10.0.0.5" }), [{ kind: "ip", value: "10.0.0.5" }]);
  assert.deepEqual(pivotsOf({ dns: { rrname: "x.org" } }), [{ kind: "domain", value: "x.org" }]);
  assert.deepEqual(pivotsOf(null), []);
  assert.deepEqual(pivotsOf({ alert: { signature_id: "abc" } }), []);
});

// A small stand in for the page.
function stand() {
  const listeners = {};
  const make = (tag) => ({
    tag, children: [], attrs: {}, dataset: {}, hidden: false, style: {}, className: "", textContent: "", offsetWidth: 220, offsetHeight: 80,
    setAttribute(k, v) { this.attrs[k] = String(v); },
    appendChild(c) { this.children.push(c); c.parent = this; return c; },
    replaceChildren(...c) { this.children = c; },
    get firstChild() { return this.children[0]; },
    addEventListener(t, f) { (this.on ||= {})[t] = f; },
    contains(n) { return n === this || this.children.includes(n); },
    closest(sel) { return sel === ".pivot-chip" && this.className === "pivot-chip" ? this : null; },
    getBoundingClientRect: () => ({ left: 10, right: 90, top: 10, bottom: 28 }),
    focus() { doc.focused = this; },
  });
  const doc = {
    documentElement: { clientWidth: 1000, clientHeight: 600 }, body: make("body"), focused: null,
    createElement: make,
    addEventListener: (t, f) => (listeners[t] ||= []).push(f),
  };
  return { doc, fire: (t, e) => (listeners[t] || []).forEach((f) => f(e)) };
}

test("a chip opens the menu under it; Search runs the line and closes, Copy copies the bare value", () => {
  const s = stand();
  const got = { search: [], copy: [] };
  start({ doc: s.doc, win: s.doc, onSearch: (q) => got.search.push(q), copy: (t) => got.copy.push(t) });
  const menu = s.doc.body.children[0];
  const c = chip(s.doc, "ip", "10.0.0.5");
  assert.equal(c.className, "pivot-chip");
  assert.equal(c.dataset.pivot, "ip:10.0.0.5");
  assert.equal(c.textContent, "10.0.0.5");
  assert.equal(menu.hidden, true);
  s.fire("click", { target: c, preventDefault() {} });
  assert.equal(menu.hidden, false);
  assert.equal(c.attrs["aria-expanded"], "true");
  assert.deepEqual(menu.children.map((b) => b.dataset.item), ["search", "copy"]);
  assert.equal(menu.children[0].attrs.role, "menuitem");
  assert.equal(s.doc.focused, menu.children[0], "the focus moves into the menu");
  menu.children[0].on.click();
  assert.deepEqual(got.search, ["ip:10.0.0.5"]);
  assert.equal(menu.hidden, true);
  assert.equal(s.doc.focused, c, "the focus goes back to the chip");
  s.fire("click", { target: c, preventDefault() {} });
  menu.children[1].on.click();
  assert.deepEqual(got.copy, ["10.0.0.5"]);
});

test("a value with a colon keeps it: the kind ends at the first colon only", () => {
  const s = stand();
  const got = [];
  start({ doc: s.doc, win: s.doc, onSearch: (q) => got.push(q), copy() {} });
  s.fire("click", { target: chip(s.doc, "ip", "fe80::1"), preventDefault() {} });
  s.doc.body.children[0].children[0].on.click();
  assert.deepEqual(got, ["ip:fe80::1"]);
});

test("the menu closes on Escape, on a click elsewhere, on scroll, and a second click on the chip", () => {
  const s = stand();
  start({ doc: s.doc, win: s.doc, onSearch() {}, copy() {} });
  const menu = s.doc.body.children[0];
  const c = chip(s.doc, "domain", "bad.com");
  const click = (target) => s.fire("click", { target, preventDefault() {} });
  click(c);
  s.fire("keydown", { key: "Escape" });
  assert.equal(menu.hidden, true);
  assert.equal(s.doc.focused, c);
  click(c);
  click({ closest: () => null });
  assert.equal(menu.hidden, true);
  click(c);
  click(c);
  assert.equal(menu.hidden, true, "a second click closes");
  click(c);
  s.fire("scroll", {});
  assert.equal(menu.hidden, true);
  const other = chip(s.doc, "sid", "2001219");
  click(c);
  click(other);
  assert.equal(c.attrs["aria-expanded"], "false", "the first chip is no longer open");
  assert.equal(other.attrs["aria-expanded"], "true");
});

test("copy uses the clipboard, and falls back to a hidden field where there is none", async () => {
  const s = stand();
  const written = [];
  assert.equal(await copyText(s.doc, { clipboard: { writeText: async (t) => written.push(t) } }, "x"), true);
  assert.deepEqual(written, ["x"]);
  let copied = 0;
  s.doc.execCommand = (c) => (c === "copy" ? ++copied : 0);
  const mk = s.doc.createElement;
  s.doc.createElement = (t) => Object.assign(mk(t), { select() {}, remove() {} });
  assert.equal(await copyText(s.doc, {}, "y"), true);
  assert.equal(await copyText(s.doc, { clipboard: { writeText: async () => { throw new Error("denied"); } } }, "z"), true);
  assert.equal(copied, 2);
  s.doc.execCommand = () => { throw new Error("no"); };
  assert.equal(await copyText(s.doc, null, "w"), false);
});

test("the chips are on the event details and the remote addresses, and the page has one menu wiring", () => {
  assert.match(read("modules/events.js"), /import \{ chip, copyText, pivotsOf \} from "\.\/pivot\.js"/);
  assert.match(read("modules/events.js"), /chip\(document, p\.kind, p\.value\)/);
  assert.match(read("modules/overview.js"), /chip\(document, "ip", d\.ip\)/);
  const app = read("app.js");
  assert.match(app, /pivot\.start\(\{ doc: document, onSearch: runSearch/);
  assert.match(app, /search\.wire\(document, \$\("global-search"\), runSearch\)/);
});
