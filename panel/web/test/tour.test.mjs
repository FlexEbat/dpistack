import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { STEPS, MAX_WORDS, stepsFor, done, markDone, card, create, TOUR_KEY } from "../modules/tour.js";
import { plan, valid } from "../modules/prefs-model.js";

const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const read = (f) => readFileSync(join(web, f), "utf8");

test("the tour has at most nine steps of 25 words or fewer, each on a screen the page has", () => {
  assert.ok(STEPS.length >= 1 && STEPS.length <= 9);
  const html = read("index.html");
  assert.equal(new Set(STEPS.map((s) => s.view)).size, STEPS.length);
  for (const s of STEPS) {
    assert.ok(s.text.split(/\s+/).length <= MAX_WORDS, `${s.view} has too many words`);
    assert.ok(s.title.trim());
    assert.match(html, new RegExp(`data-view="${s.view}"`), `${s.view} is not a screen of the menu`);
  }
});

test("a step is skipped when the person cannot see its menu item", () => {
  assert.equal(stepsFor(() => true).length, STEPS.length);
  assert.deepEqual(stepsFor((v) => v === "overview" || v === "alerts").map((s) => s.view), ["overview", "alerts"]);
  assert.equal(stepsFor(() => false).length, 0);
});

test("whether the tour was shown is read and kept in the browser storage, and a broken storage does not throw", () => {
  const mem = new Map();
  const storage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v) };
  assert.equal(done(storage), false);
  markDone(storage);
  assert.equal(mem.get(TOUR_KEY), "done");
  assert.equal(done(storage), true);
  const broken = { getItem() { throw new Error("no"); }, setItem() { throw new Error("no"); } };
  assert.equal(done(broken), false);
  assert.doesNotThrow(() => markDone(broken));
});

test("the tour and the tips follow the account: the keys are known and the values are checked", () => {
  assert.ok(valid("tips", "0") && valid("tips", "1") && !valid("tips", "2"));
  assert.ok(valid("tour", "done") && !valid("tour", "seen"));
  assert.deepEqual(plan({}, { tour: "done", tips: "0" }), { apply: {}, upload: { tour: "done", tips: "0" } });
  assert.deepEqual(plan({ tour: "done", tips: "1" }, { tips: "0" }), { apply: { tour: "done", tips: "1" }, upload: {} });
  assert.deepEqual(plan({}, {}), { apply: {}, upload: {} });
});

test("the card sits beside the lit item and inside the window", () => {
  const win = { width: 1000, height: 700 };
  assert.deepEqual(card({ left: 10, right: 220, top: 100, bottom: 130 }, { w: 340, h: 180 }, win), { left: 236, top: 92 });
  assert.equal(card({ left: 10, right: 220, top: 650, bottom: 680 }, { w: 340, h: 180 }, win).top, 512);
  assert.equal(card({ left: 10, right: 220, top: -50, bottom: -20 }, { w: 340, h: 180 }, win).top, 8);
  assert.ok(card({ left: 600, right: 980, top: 100, bottom: 130 }, { w: 340, h: 180 }, win).left <= 652);
});

// A small stand in for the page.
function stand(views) {
  const listeners = {};
  const make = (tag) => {
    const el = {
      tag, children: [], attrs: {}, dataset: {}, hidden: false, style: {}, className: "", textContent: "", id: "", offsetWidth: 340, offsetHeight: 180, on: {}, removed: false,
      classes: new Set(),
      classList: { add: (c) => el.classes.add(c), remove: (c) => el.classes.delete(c) },
      setAttribute(k, v) { this.attrs[k] = String(v); },
      appendChild(c) { this.children.push(c); return c; },
      append(...cs) { this.children.push(...cs); },
      replaceChildren(...cs) { this.children = cs; },
      remove() { this.removed = true; doc.body.children = doc.body.children.filter((c) => c !== this); },
      addEventListener(t, f) { this.on[t] = f; },
      querySelectorAll(sel) { return sel === "button" ? flat(this).filter((c) => c.tag === "button") : []; },
      getBoundingClientRect: () => ({ left: 10, right: 220, top: 100, bottom: 130 }),
      focus() { doc.activeElement = this; },
    };
    return el;
  };
  const flat = (e) => e.children.flatMap((c) => [c, ...flat(c)]);
  const items = Object.fromEntries(views.map((v) => [v, make("button")]));
  const doc = {
    body: make("body"), documentElement: { clientWidth: 1000, clientHeight: 700 }, activeElement: null, createElement: make,
    querySelector: (sel) => items[(/data-view="(\w+)"/.exec(sel) || [])[1]] || null,
    addEventListener: (t, f) => (listeners[t] ||= []).push(f),
  };
  return { doc, items, fire: (t, e) => (listeners[t] || []).forEach((f) => f({ preventDefault() {}, ...e })), card: () => doc.body.children.find((c) => c.id === "tour"), buttons: () => flat(doc.body.children.find((c) => c.id === "tour")).filter((c) => c.tag === "button") };
}
const allViews = STEPS.map((s) => s.view);
const label = (b) => b.textContent;

test("the tour opens at step one with the first item lit, goes forward and back, and Done ends it once", () => {
  const s = stand(allViews);
  let ended = 0;
  const tour = create({ doc: s.doc, onEnd: () => ended++ });
  assert.equal(tour.start(() => true), true);
  assert.equal(tour.start(() => true), false, "it does not open twice");
  const box = s.card();
  assert.equal(box.attrs["aria-modal"], "false", "it never blocks the page");
  assert.equal(box.children[0].textContent, `1 of ${STEPS.length}`);
  assert.equal(box.children[1].textContent, STEPS[0].title);
  assert.ok(s.items[STEPS[0].view].classes.has("tour-lit"));
  assert.equal(s.doc.body.dataset.tour, "1");
  const by = (name) => s.buttons().find((b) => label(b) === name);
  assert.equal(by("Back").hidden, true);
  by("Next").on.click();
  assert.equal(s.card().children[0].textContent, `2 of ${STEPS.length}`);
  assert.ok(!s.items[STEPS[0].view].classes.has("tour-lit"));
  assert.ok(s.items[STEPS[1].view].classes.has("tour-lit"));
  by("Back").on.click();
  assert.equal(s.card().children[0].textContent, `1 of ${STEPS.length}`);
  for (let i = 1; i < STEPS.length; i++) by("Next").on.click();
  assert.equal(s.card().children[0].textContent, `${STEPS.length} of ${STEPS.length}`);
  assert.equal(by("Next"), undefined, "the last step says Done");
  by("Done").on.click();
  assert.equal(s.card(), undefined);
  assert.equal(ended, 1);
  assert.equal(s.doc.body.dataset.tour, undefined);
  assert.ok(![...Object.values(s.items)].some((i) => i.classes.has("tour-lit")));
});

test("Escape and Skip the tour end it for good, with the focus back where it was", () => {
  for (const how of ["escape", "skip"]) {
    const s = stand(allViews);
    const before = s.doc.createElement("input");
    s.doc.activeElement = before;
    let ended = 0;
    const tour = create({ doc: s.doc, onEnd: () => ended++ });
    tour.start(() => true);
    if (how === "escape") s.fire("keydown", { key: "Escape" });
    else s.buttons().find((b) => label(b) === "Skip the tour").on.click();
    assert.equal(s.card(), undefined);
    assert.equal(ended, 1);
    assert.equal(s.doc.activeElement, before);
    s.fire("keydown", { key: "Escape" });
    assert.equal(ended, 1, "a later Escape ends nothing");
    assert.equal(tour.running(), false);
  }
});

test("a menu the role cannot see is not in the tour, and a person who sees none gets no tour", () => {
  const s = stand(allViews);
  const tour = create({ doc: s.doc, onEnd() {} });
  assert.equal(tour.start((v) => v !== "rules" && v !== "settings"), true);
  assert.equal(s.card().children[0].textContent, `1 of ${STEPS.length - 2}`);
  tour.stop();
  const s2 = stand([]);
  const none = create({ doc: s2.doc, onEnd() { throw new Error("must not end"); } });
  assert.equal(none.start(() => false), false);
  assert.equal(s2.card(), undefined);
});

test("Tab stays inside the card while it is open", () => {
  const s = stand(allViews);
  const tour = create({ doc: s.doc, onEnd() {} });
  tour.start(() => true);
  const visible = s.buttons().filter((b) => !b.hidden);
  let stopped = 0;
  s.doc.activeElement = visible[visible.length - 1];
  s.fire("keydown", { key: "Tab", preventDefault: () => stopped++ });
  assert.equal(s.doc.activeElement, visible[0]);
  s.doc.activeElement = visible[0];
  s.fire("keydown", { key: "Tab", shiftKey: true, preventDefault: () => stopped++ });
  assert.equal(s.doc.activeElement, visible[visible.length - 1]);
  assert.equal(stopped, 2);
});

test("the page starts the tour once after sign in, never while someone types, saves it as done, and the ? menu replays it", () => {
  const app = read("app.js");
  assert.match(app, /!tourMod\.done\(store\) && !\(a && \/\^\(input\|textarea\|select\)\$\/i\.test\(a\.tagName\)\)/);
  assert.match(app, /tourMod\.markDone\(store\);\s+prefsSync\?\.save\("tour", "done"\)/);
  assert.match(app, /onTips: \(v\) => tips\.set\(v === "1"\)/);
  assert.match(app, /prefsSync\?\.save\("tips", on \? "1" : "0"\)/);
  assert.match(app, /\$\("help-tour"\)\.addEventListener\("click"/);
  assert.match(read("index.html"), /<button id="help-tour" type="button" role="menuitem">Take the tour<\/button>/);
});
