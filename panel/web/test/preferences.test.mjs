import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { SCREENS, RANGES, START_STORE_KEY, startOptions, startView, start } from "../modules/preferences.js";
import { VALUES as RANGE_VALUES } from "../modules/range.js";
import { valid, plan } from "../modules/prefs-model.js";

const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const read = (f) => readFileSync(join(web, f), "utf8");
const codes = SCREENS.map(([c]) => c);

test("the screens of the start list are the screens of the page, the preference and the Go list", () => {
  const app = read("app.js");
  const views = JSON.parse(app.match(/const VIEWS = (\[.*?\]);/)[1]);
  assert.deepEqual([...codes].sort(), [...views].sort());
  for (const c of codes) assert.ok(valid("start", c), c);
  assert.ok(!valid("start", "dashboard"));
  const go = read("../internal/prefs/prefs.go");
  const list = go.match(/"start": \{([^}]*)\}/)[1].match(/"(\w+)"/g).map((q) => q.slice(1, -1));
  assert.deepEqual(list, codes, "prefs.go lists the same screens in the same order");
  for (const [, name] of SCREENS) assert.match(read("index.html"), new RegExp(`>\\s*${name}\\s*<`), `${name} is a name that the menu has`);
});

test("only the screens a role may use are offered as the start, in menu order", () => {
  assert.deepEqual(startOptions(() => true).map(([c]) => c), codes);
  assert.deepEqual(startOptions((v) => v === "events" || v === "overview").map(([c]) => c), ["overview", "events"]);
});

test("the start screen is the saved one if it is a screen the person may use, else nothing", () => {
  const mem = new Map();
  const storage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v) };
  const all = () => true;
  assert.equal(startView(storage, codes, all), "");
  mem.set(START_STORE_KEY, "alerts");
  assert.equal(startView(storage, codes, all), "alerts");
  assert.equal(startView(storage, codes, (v) => v !== "alerts"), "", "a screen the role may not use opens Overview instead");
  mem.set(START_STORE_KEY, "dashboard");
  assert.equal(startView(storage, codes, all), "");
  const broken = { getItem() { throw new Error("no"); } };
  assert.equal(startView(broken, codes, all), "");
});

test("the start screen follows the account like the other preferences", () => {
  assert.deepEqual(plan({}, { start: "events" }), { apply: {}, upload: { start: "events" } });
  assert.deepEqual(plan({ start: "alerts" }, { start: "events" }), { apply: { start: "alerts" }, upload: {} });
  assert.deepEqual(RANGES.map(([c]) => c), RANGE_VALUES);
});

// A small stand in for the controls.
function controls() {
  const ctl = (extra = {}) => {
    const el = {
      value: "", checked: false, children: [], on: {}, ...extra,
      addEventListener(t, f) { this.on[t] = f; },
      removeEventListener(t) { delete this.on[t]; },
      replaceChildren(...c) { this.children = c; },
    };
    return el;
  };
  const doc = { createElement: () => ({ value: "", textContent: "" }) };
  return { doc, els: { lang: ctl(), theme: ctl(), start: ctl(), range: ctl(), tips: ctl(), tour: ctl() } };
}

test("the tab fills its controls from the state, and a change calls the function of the top bar switch", () => {
  const { doc, els } = controls();
  const state = { lang: "ru", theme: "dark", range: "6h", start: "events", tips: false };
  const calls = [];
  const listeners = { lang: [], range: [] };
  const tab = start({
    doc, els,
    langs: [{ code: "en", name: "English" }, { code: "ru", name: "Русский" }],
    themes: [{ code: "system", name: "System default" }, { code: "dark", name: "Dark" }],
    ranges: RANGES, screens: startOptions(() => true),
    lang: () => state.lang, theme: () => state.theme, range: () => state.range, startScreen: () => state.start, tips: () => state.tips,
    setLang: (v) => calls.push(["lang", v]), setTheme: (v) => calls.push(["theme", v]), setRange: (v) => calls.push(["range", v]),
    setStart: (v) => calls.push(["start", v]), setTips: (v) => calls.push(["tips", v]), replay: () => calls.push(["tour"]),
    onLang: (f) => listeners.lang.push(f), onRange: (f) => { listeners.range.push(f); return () => listeners.range.pop(); },
  });
  assert.equal(els.lang.children.length, 2);
  assert.equal(els.start.children.length, SCREENS.length);
  assert.equal(els.range.children.length, RANGES.length);
  assert.deepEqual([els.lang.value, els.theme.value, els.range.value, els.start.value, els.tips.checked], ["ru", "dark", "6h", "events", false]);
  els.lang.value = "en"; els.lang.on.change();
  els.theme.value = "system"; els.theme.on.change();
  els.range.value = "7d"; els.range.on.change();
  els.start.value = "alerts"; els.start.on.change();
  els.tips.checked = true; els.tips.on.change();
  els.tour.on.click();
  assert.deepEqual(calls, [["lang", "en"], ["theme", "system"], ["range", "7d"], ["start", "alerts"], ["tips", true], ["tour"]]);
  // a change made in the top bar shows here at once
  state.lang = "en"; state.range = "24h"; state.tips = true;
  listeners.lang[0]();
  assert.deepEqual([els.lang.value, els.range.value, els.tips.checked], ["en", "24h", true]);
  tab.stop();
  assert.equal(listeners.range.length, 0, "the range watcher is removed");
  assert.deepEqual(Object.keys(els.lang.on).concat(Object.keys(els.tour.on)), []);
  state.lang = "ru";
  listeners.lang[0]();
  assert.equal(els.lang.value, "en", "a stopped tab ignores the language listener that cannot be removed");
});

// elementFrom returns the text of the <div> whose attributes start at `at`, up to its own closing tag
// (a count of nested divs), so a test does not depend on what the page holds after the element.
function elementFrom(html, at) {
  const open = html.lastIndexOf("<div", at);
  let depth = 0;
  for (const m of html.slice(open).matchAll(/<div\b|<\/div>/g)) {
    depth += m[0] === "</div>" ? -1 : 1;
    if (depth === 0) return html.slice(open, open + m.index + m[0].length);
  }
  throw new Error("the element is not closed");
}

test("the page has the tab and the six controls, and app.js gives them the same functions as the top bar", () => {
  const html = read("index.html");
  const pane = elementFrom(html, html.indexOf('id="account-pane-prefs"'));
  for (const id of ["pref-lang", "pref-theme", "pref-start", "pref-range", "pref-tips", "pref-tour"]) assert.ok(pane.includes(`id="${id}"`), id);
  assert.match(html, /id="account-tab-prefs" data-tab="prefs"/);
  const app = read("app.js");
  assert.match(app, /select: chooseLang/);
  assert.match(app, /select: chooseTheme/);
  assert.match(app, /setLang: chooseLang,\s+setTheme: chooseTheme,\s+setRange: chooseRange,/);
  assert.match(app, /setTips: chooseTips,/);
  assert.match(app, /shell\.viewFromHash\(location\.hash, VIEWS\) \|\| preferences\.startView\(store, VIEWS,/);
  assert.match(app, /prefsSync\?\.save\("start", v\)/);
});
