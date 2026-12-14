import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { readTips, saveTips, place, start, MAX_TIP, TIPS_KEY } from "../modules/help.js";
import { helpMenu } from "../modules/topbar.js";

const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const read = (f) => readFileSync(join(web, f), "utf8");
const en = JSON.parse(read("help/en.json"));
const ru = JSON.parse(read("help/ru.json"));
const ids = [...read("index.html").matchAll(/\sdata-help="([^"]+)"/g)].map((m) => m[1]);

test("every id the page uses has a text in both languages, and no text is left over", () => {
  assert.ok(ids.length >= 8);
  assert.ok(!ids.includes("overview.flow"), "flow-title is rewritten by overview.js and read by its text");
  assert.equal(new Set(ids).size, ids.length, "an id is used once on the page");
  assert.deepEqual(Object.keys(en).sort(), [...ids].sort());
  assert.deepEqual(Object.keys(ru).sort(), [...ids].sort());
});

test("a tip is short, and the Russian one is not the English one", () => {
  for (const [lang, dict] of [["en", en], ["ru", ru]]) {
    for (const [id, text] of Object.entries(dict)) {
      assert.ok(text.trim().length > 0, `${lang} ${id} is empty`);
      assert.ok(text.length <= MAX_TIP, `${lang} ${id} has ${text.length} characters`);
    }
  }
  for (const id of ids) assert.notEqual(ru[id], en[id], id);
  assert.ok(readdirSync(join(web, "help")).sort().join() === "en.json,ru.json");
});

test("the help folder is embedded in the binary", () => {
  assert.match(read("embed.go"), /go:embed [^\n]*\bhelp\b/);
});

test("the tips are on until someone turns them off, and a browser that refuses storage does not break it", () => {
  const mem = new Map();
  const storage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v) };
  assert.equal(readTips(storage), true);
  saveTips(storage, false);
  assert.equal(mem.get(TIPS_KEY), "0");
  assert.equal(readTips(storage), false);
  saveTips(storage, true);
  assert.equal(readTips(storage), true);
  const broken = { getItem() { throw new Error("denied"); }, setItem() { throw new Error("denied"); } };
  assert.equal(readTips(broken), true);
  assert.doesNotThrow(() => saveTips(broken, false));
});

test("the tip sits under its button, inside the window, or above it when there is no room below", () => {
  const win = { width: 1000, height: 600 };
  assert.deepEqual(place({ left: 100, right: 118, top: 50, bottom: 68 }, { w: 300, h: 80 }, win), { left: 100, top: 76 });
  assert.equal(place({ left: 950, right: 968, top: 50, bottom: 68 }, { w: 300, h: 80 }, win).left, 692);
  assert.equal(place({ left: 100, right: 118, top: 560, bottom: 578 }, { w: 300, h: 80 }, win).top, 472);
  assert.equal(place({ left: -40, right: -22, top: 50, bottom: 68 }, { w: 300, h: 80 }, win).left, 8);
});

// A small stand in for the page: elements with the few members that help.js uses.
function stand(storage) {
  const listeners = {};
  const make = (tag) => {
    const el = {
      tag, children: [], attrs: {}, dataset: {}, hidden: false, textContent: "", style: {}, className: "", id: "",
      offsetWidth: 200, offsetHeight: 60,
      setAttribute(k, v) { this.attrs[k] = String(v); },
      removeAttribute(k) { delete this.attrs[k]; },
      appendChild(c) { this.children.push(c); c.parent = this; return c; },
      querySelector(sel) { return sel.includes(".help-tip") ? this.children.find((c) => c.className === "help-tip") || null : null; },
      getBoundingClientRect: () => ({ left: 10, right: 28, top: 10, bottom: 28 }),
      closest(sel) { return sel === ".help-tip" && this.className === "help-tip" ? this : null; },
      contains(n) { return n === this || this.children.includes(n); },
      focus() { doc.focused = this; if (this.className === "help-tip") (listeners.focusin || []).forEach((f) => f({ target: this })); },
    };
    return el;
  };
  const heading = make("h2");
  heading.dataset.help = "overview.checks";
  const root = make("html");
  root.clientWidth = 1000;
  root.clientHeight = 600;
  root.toggleAttribute = (k, on) => (on ? (root.attrs[k] = "") : delete root.attrs[k]);
  const doc = {
    documentElement: root, body: make("body"), focused: null,
    createElement: make,
    querySelectorAll: () => [heading],
    addEventListener: (t, f) => (listeners[t] ||= []).push(f),
  };
  return { doc, heading, listeners, fire: (t, e) => (listeners[t] || []).forEach((f) => f(e)), storage };
}

test("a (?) button is added once, and its tip opens on hover, closes on leave, and a click keeps it open until Escape", async () => {
  const mem = new Map();
  const storage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v) };
  const s = stand(storage);
  const tips = start({ doc: s.doc, storage, lang: () => "en", load: async () => en });
  await tips.ready;
  tips.attach();
  const [btn] = s.heading.children;
  assert.equal(s.heading.children.length, 1);
  assert.equal(btn.attrs["aria-label"], "Help");
  const pop = s.doc.body.children[0];
  assert.equal(pop.hidden, true);
  s.fire("mouseover", { target: btn });
  assert.equal(pop.hidden, false);
  assert.equal(pop.textContent, en["overview.checks"]);
  assert.equal(btn.attrs["aria-expanded"], "true");
  s.fire("mouseout", { target: btn });
  assert.equal(pop.hidden, true);
  s.fire("click", { target: btn, preventDefault() {} });
  s.fire("mouseout", { target: btn });
  assert.equal(pop.hidden, false, "a click keeps it open");
  s.fire("keydown", { key: "Escape" });
  assert.equal(pop.hidden, true, "the focus that returns to the button does not open the tip again");
  assert.equal(s.doc.focused, btn, "the focus returns to the button");
});

test("with the tips off nothing opens and the choice is kept; a language change shows the new text", async () => {
  const mem = new Map();
  const storage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v) };
  const s = stand(storage);
  let code = "en";
  const tips = start({ doc: s.doc, storage, lang: () => code, load: async (c) => (c === "ru" ? ru : en) });
  await tips.ready;
  const btn = s.heading.children[0];
  const pop = s.doc.body.children[0];
  s.fire("focusin", { target: btn });
  assert.equal(pop.textContent, en["overview.checks"]);
  code = "ru";
  await tips.reload();
  assert.equal(pop.textContent, ru["overview.checks"], "an open tip follows the language");
  tips.set(false);
  assert.equal(pop.hidden, true);
  assert.ok("data-tips-off" in s.doc.documentElement.attrs);
  assert.equal(mem.get(TIPS_KEY), "0");
  s.fire("mouseover", { target: btn });
  assert.equal(pop.hidden, true);
  tips.set(true);
  assert.ok(!("data-tips-off" in s.doc.documentElement.attrs));
});

test("a dictionary that cannot be loaded leaves the buttons without a tip and breaks nothing", async () => {
  const mem = new Map();
  const storage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v) };
  const s = stand(storage);
  const tips = start({ doc: s.doc, storage, lang: () => "en", load: async () => { throw new Error("offline"); } });
  await tips.ready;
  s.fire("mouseover", { target: s.heading.children[0] });
  assert.equal(s.doc.body.children[0].hidden, true);
});

test("the help menu in the top bar: the tips row is a checkbox that follows the switch, and the page has the menu", () => {
  const html = read("index.html");
  assert.match(html, /<button id="help-btn"[^>]*aria-haspopup="menu"[^>]*aria-controls="help-menu"/);
  assert.match(html, /id="help-menu"[^>]*hidden/);
  assert.match(html, /<button id="help-tips"[^>]*role="menuitemcheckbox"/);
  assert.match(html, /<a id="help-docs"[^>]*data-repo="tree\/main\/docs"/);
  const attrs = {};
  let click;
  const row = { setAttribute: (k, v) => (attrs[k] = v), addEventListener: (t, f) => (click = f) };
  const doc = { getElementById: (id) => (id === "help-tips" ? row : { setAttribute() {}, addEventListener() {}, contains: () => false, hidden: true }), addEventListener() {} };
  let on = true;
  helpMenu(doc, { isOn: () => on, set: (v) => (on = v) });
  assert.equal(attrs["aria-checked"], "true");
  click();
  assert.equal(on, false);
  assert.equal(attrs["aria-checked"], "false");
});
