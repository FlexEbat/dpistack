// The themes of the panel (task 85, section 18.101): the contrast of every
// text and surface pair of both themes, the theme module and the early script.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import { PREFS, nextPref, readPref, label, init, set, toggle, pref } from "../modules/theme.js";

const read = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");
const css = read("theme.css");

// ---- the palette of each theme, read from theme.css ----

function blockOf(selector) {
  const start = css.indexOf(selector + " {");
  assert.ok(start >= 0, "no block for " + selector);
  let depth = 0;
  let i = css.indexOf("{", start);
  const open = i;
  for (; i < css.length; i++) {
    if (css[i] === "{") depth++;
    else if (css[i] === "}" && --depth === 0) break;
  }
  return css.slice(open + 1, i);
}

function vars(body) {
  const out = {};
  for (const m of body.matchAll(/--([a-z0-9-]+):\s*([^;]+);/g)) out[m[1]] = m[2].trim();
  return out;
}

const LIGHT = vars(blockOf(':root,\n:root[data-theme="light"]'));
const DARK = vars(blockOf(':root[data-theme="dark"]'));

// resolve follows var(--x) to a hex colour; null for a mix, which has no single colour
function colour(theme, name, depth = 0) {
  const v = theme[name];
  if (v === undefined || depth > 6) return null;
  if (/^#[0-9a-f]{6}$/i.test(v)) return v;
  const alias = v.match(/^var\(--([a-z0-9-]+)\)$/);
  return alias ? colour(theme, alias[1], depth + 1) : null;
}

const channel = (c) => {
  const s = c / 255;
  return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
};
function luminance(hex) {
  const n = parseInt(hex.slice(1), 16);
  return 0.2126 * channel((n >> 16) & 255) + 0.7152 * channel((n >> 8) & 255) + 0.0722 * channel(n & 255);
}
export function contrast(a, b) {
  const [x, y] = [luminance(a), luminance(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
}
function mix(top, bottom, alpha) {
  const t = parseInt(top.slice(1), 16);
  const b = parseInt(bottom.slice(1), 16);
  const ch = (shift) => Math.round(((t >> shift) & 255) * alpha + ((b >> shift) & 255) * (1 - alpha));
  return "#" + ((ch(16) << 16) | (ch(8) << 8) | ch(0)).toString(16).padStart(6, "0");
}

// Text must reach 4.5:1, a part of a control or a mark 3:1 (WCAG 2.2, 1.4.3 and 1.4.11).
const TEXT = [
  ["text", "bg"], ["text", "card"], ["text", "raise"], ["text", "well"],
  ["text-2", "bg"], ["text-2", "card"], ["text-2", "raise"],
  ["muted", "bg"], ["muted", "card"],
  ["accent", "bg"], ["accent", "card"],
  ["on-accent", "accent"],
  ["red", "bg"], ["red", "card"], ["amber", "bg"], ["amber", "card"], ["green", "bg"], ["green", "card"],
  ["md-on-secondary-container", "md-secondary-container"],
  ["md-on-primary-container", "md-primary-container"],
  ["md-on-error", "md-error"],
  ["md-on-error-container", "md-error-container"],
];
const MARKS = [
  ["edge-strong", "bg"], ["edge-strong", "card"],
  ["accent", "raise"],
  ["sev-3", "card"], ["grey", "card"],
  ["c1", "card"], ["c2", "card"], ["c3", "card"], ["c4", "card"], ["c5", "card"], ["c6", "card"],
  ["c1", "bg"], ["c2", "bg"], ["c3", "bg"], ["c4", "bg"], ["c5", "bg"], ["c6", "bg"],
];

for (const [name, theme] of [["light", LIGHT], ["dark", DARK]]) {
  test(`${name} theme: every text pair reaches 4.5:1`, () => {
    for (const [fg, bg] of TEXT) {
      const [a, b] = [colour(theme, fg), colour(theme, bg)];
      assert.ok(a && b, `${fg} or ${bg} has no colour in the ${name} theme`);
      assert.ok(contrast(a, b) >= 4.5, `${name}: ${fg} ${a} on ${bg} ${b} is ${contrast(a, b).toFixed(2)}:1`);
    }
  });

  test(`${name} theme: every mark and control edge reaches 3:1`, () => {
    for (const [fg, bg] of MARKS) {
      const [a, b] = [colour(theme, fg), colour(theme, bg)];
      assert.ok(a && b, `${fg} or ${bg} has no colour in the ${name} theme`);
      assert.ok(contrast(a, b) >= 3, `${name}: ${fg} ${a} on ${bg} ${b} is ${contrast(a, b).toFixed(2)}:1`);
    }
  });

  test(`${name} theme: text stays readable on the glass, which is a mix of the surface and what is behind it`, () => {
    const pct = Number(theme.glass.match(/ (\d+)%/)[1]) / 100;
    const glass = mix(colour(theme, "md-surface-container"), colour(theme, "md-surface"), pct);
    // the worst case behind it is the other end of the surfaces, a card or the page glow
    for (const behind of ["md-surface", "md-surface-container-highest", "md-surface-container-lowest"]) {
      const g = mix(colour(theme, "md-surface-container"), colour(theme, behind), pct);
      for (const fg of ["text", "text-2", "muted"]) {
        assert.ok(contrast(colour(theme, fg), g) >= 4.5, `${name}: ${fg} on glass over ${behind} is ${contrast(colour(theme, fg), g).toFixed(2)}:1`);
      }
    }
    assert.ok(glass);
  });
}

test("both themes define the same tokens", () => {
  assert.deepEqual(Object.keys(LIGHT).sort(), Object.keys(DARK).sort());
  const system = vars(blockOf("@media (prefers-color-scheme: dark) {\n  :root:not([data-theme=\"light\"])"));
  assert.deepEqual(Object.keys(system).sort(), Object.keys(DARK).sort(), "the system dark theme is the dark theme");
});

// ---- the module ----

class Doc {
  constructor() {
    this.attrs = {};
    this.switches = [new Sw(), new Sw()];
    this.meta = { content: "", setAttribute: (k, v) => (this.meta[k] = v) };
    this.documentElement = {
      dataset: {},
      removeAttribute: (k) => delete this.documentElement.dataset[k.replace("data-", "")],
    };
  }
  querySelectorAll() {
    return this.switches;
  }
  querySelector() {
    return this.meta;
  }
}
class Sw {
  constructor() {
    this.dataset = {};
    this.attrs = {};
  }
  setAttribute(k, v) {
    this.attrs[k] = v;
  }
}
function win(saved) {
  const store = new Map(saved ? [["dpistack.theme", saved]] : []);
  const document = new Doc();
  return {
    document,
    store,
    localStorage: { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => store.set(k, v) },
    getComputedStyle: () => ({ getPropertyValue: () => " #0e1415 " }),
  };
}

test("the themes go system, light, dark, system", () => {
  assert.deepEqual(PREFS, ["system", "light", "dark"]);
  assert.equal(nextPref("system"), "light");
  assert.equal(nextPref("light"), "dark");
  assert.equal(nextPref("dark"), "system");
  assert.equal(readPref("blue"), "system");
  assert.equal(readPref(null), "system");
});

test("each theme has its own label, in whole sentences", () => {
  assert.equal(label("system"), "Theme: system, click for light");
  assert.equal(label("light"), "Theme: light, click for dark");
  assert.equal(label("dark"), "Theme: dark, click for system");
});

test("the saved theme is applied, a click moves on and is kept, system removes data-theme", () => {
  const w = win("dark");
  assert.equal(init(w), "dark");
  assert.equal(w.document.documentElement.dataset.theme, "dark");
  assert.equal(w.document.switches[0].dataset.mode, "dark");
  assert.equal(w.document.switches[1].attrs["aria-label"], "Theme: dark, click for system");
  assert.equal(w.document.meta["content"], "#0e1415");

  assert.equal(toggle(w), "system");
  assert.equal("theme" in w.document.documentElement.dataset, false);
  assert.equal(w.store.get("dpistack.theme"), "system");
  assert.equal(toggle(w), "light");
  assert.equal(w.document.documentElement.dataset.theme, "light");
  assert.equal(pref(), "light");
  assert.equal(set("nonsense", w), "system");
});

test("a page without storage still works", () => {
  const w = win(null);
  w.localStorage = { getItem: () => { throw new Error("blocked"); }, setItem: () => { throw new Error("blocked"); } };
  assert.equal(init(w), "system");
  assert.equal(toggle(w), "light");
});

test("the early script sets the saved theme and ignores anything else", () => {
  const src = read("theme-init.js");
  const run = (saved) => {
    const el = { dataset: {} };
    runInNewContext(src, { localStorage: { getItem: () => saved }, document: { documentElement: el } });
    return el.dataset.theme;
  };
  assert.equal(run("dark"), "dark");
  assert.equal(run("light"), "light");
  assert.equal(run("system"), undefined);
  assert.equal(run("<script>"), undefined);
  assert.doesNotThrow(() => runInNewContext(src, { localStorage: { getItem: () => { throw new Error("x"); } }, document: { documentElement: { dataset: {} } } }));
});

test("the page loads the theme before the styles of the app and the early script, and motion can be reduced", () => {
  const html = read("index.html");
  assert.ok(html.indexOf("theme.css") < html.indexOf("app.css"));
  assert.match(html, /<script src="theme-init\.js"><\/script>/);
  const app = read("app.css");
  assert.match(app, /@media \(prefers-reduced-motion: reduce\)/);
  assert.match(app, /::view-transition-old\(root\)/);
});
