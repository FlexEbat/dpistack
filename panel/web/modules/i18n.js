// The language of the panel, English or Russian (task 84, section 18.100).
//
// The English text is the key. A module keeps returning English words, as it
// always did, and this file translates them where they meet the page: the
// text nodes, a few attributes, the title of the page and the messages of
// confirm() and alert(). So a model module and its test stay in English, and
// a string that has no entry is shown as it is.
//
// Dictionary (i18n/ru.json):
//   strings   { "English text": "Russian text" }
//   patterns  [{ "en": "{n} new alerts", "ru": "{n} новых", "plural": "n" }]
// A pattern is a text with holes. "ru" is a text, or an object with the forms
// one, few, many and other that Intl.PluralRules picks by the number in the
// hole named by "plural".
//
// No DOM work at import time, so node --test can load it.

// The languages of the language menu: the code, the letters of the country
// that the menu shows beside the name, and the name in the language itself.
// A language is added here and in a dictionary file, nowhere else.
export const LANG_OPTIONS = [
  { code: "en", tag: "GB", name: "English" },
  { code: "ru", tag: "RU", name: "Русский" },
];
export const LANGS = LANG_OPTIONS.map((o) => o.code);
export const STORE_KEY = "dpistack.lang";

const HOLE = /\{([a-z][a-z0-9_]*)\}/g;

// pickLang is the saved language, else the language of the browser, else English.
export function pickLang(saved, navigatorLangs) {
  if (LANGS.includes(saved)) return saved;
  for (const l of navigatorLangs || []) {
    const code = String(l || "").slice(0, 2).toLowerCase();
    if (LANGS.includes(code)) return code;
  }
  return "en";
}

// pluralForm is one, few, many or other for the number n in the language.
export function pluralForm(lang, n) {
  try {
    return new Intl.PluralRules(lang).select(Number(n));
  } catch {
    return "other";
  }
}

// holes lists the names of the holes of a template, in order.
export function holes(template) {
  return [...String(template).matchAll(HOLE)].map((m) => m[1]);
}

function escapeRe(s) {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

// compilePattern turns "{n} new alerts" into a matcher. A hole that is called
// n, count or a name ending in _n takes digits only; any other takes any text,
// also none (the s of "time{s}").
export function compilePattern(p) {
  const names = [];
  let src = "";
  let last = 0;
  const text = String(p.en);
  for (const m of text.matchAll(HOLE)) {
    src += escapeRe(text.slice(last, m.index));
    const numeric = m[1] === "n" || m[1] === "count" || m[1].endsWith("_n");
    src += numeric ? "(\\d[\\d\\s.,\\u00a0]*)" : "([\\s\\S]*?)";
    names.push(m[1]);
    last = m.index + m[0].length;
  }
  src += escapeRe(text.slice(last));
  return { re: new RegExp("^" + src + "$"), names, ru: p.ru, plural: p.plural || "" };
}

function fill(template, values) {
  return template.replace(HOLE, (all, name) => (name in values ? values[name] : all));
}

function render(compiled, match, lang, nested) {
  const values = {};
  compiled.names.forEach((name, i) => {
    const v = match[i + 1];
    // A hole that holds words (a verb, a kind of list) is translated on its own.
    const numeric = name === "n" || name === "count" || name.endsWith("_n");
    const inner = numeric || !/[A-Za-z]{2}/.test(v) ? null : nested(v);
    values[name] = inner === null ? v : inner;
  });
  let ru = compiled.ru;
  if (ru && typeof ru === "object") {
    const n = compiled.plural ? Number(String(values[compiled.plural]).replace(/[^\d.]/g, "")) : 0;
    ru = ru[pluralForm(lang, n)] || ru.other || "";
  }
  return typeof ru === "string" && ru ? fill(ru, values) : null;
}

// makeTranslator builds translate(text) for a dictionary. It returns the
// Russian text, or null when there is nothing to put in place of the text.
export function makeTranslator(dict, lang = "ru") {
  const strings = (dict && dict.strings) || {};
  const patterns = ((dict && dict.patterns) || []).map(compilePattern);

  let depth = 0;
  function nest(v) {
    depth++;
    try {
      return one(v);
    } finally {
      depth--;
    }
  }

  function one(text) {
    if (Object.prototype.hasOwnProperty.call(strings, text)) return strings[text];
    for (const p of patterns) {
      const m = p.re.exec(text);
      if (m) {
        const out = render(p, m, lang, (v) => (depth < 3 ? nest(v) : null));
        if (out !== null) return out;
      }
    }
    return null;
  }

  return function translate(text) {
    if (typeof text !== "string" || !text) return null;
    const lead = text.match(/^\s*/)[0];
    const tail = text.match(/\s*$/)[0];
    const core = text.slice(lead.length, text.length - tail.length);
    if (!core) return null;
    let out = one(core);
    // Text in the HTML breaks lines where the source does; the entry has one space.
    if (out === null && /\s{2,}|\n/.test(core)) out = one(core.replace(/\s+/g, " "));
    if (out === null && core.includes("\n")) {
      // A message of several lines: each line on its own, and the blank lines kept.
      let any = false;
      out = core
        .split("\n")
        .map((line) => {
          const t = line.trim() ? one(line.trim()) : null;
          if (t === null) return line;
          any = true;
          return t;
        })
        .join("\n");
      if (!any) out = null;
    }
    if (out === null) out = joined(core);
    return out === null ? null : lead + out + tail;
  };

  // A line made of parts that the page joins with a separator: " · " (a part
  // that has no entry stays as it is, it is a name or a value), or ", " (all
  // parts must have an entry, else the line is a sentence).
  function joined(core) {
    for (const [sep, partial] of [[" · ", true], [", ", false]]) {
      if (!core.includes(sep)) continue;
      const parts = core.split(sep);
      const out = parts.map((p) => (/[A-Za-z]{2}/.test(p) ? one(p) : p));
      const hits = out.filter((x, i) => x !== null && out[i] !== parts[i]).length;
      if (hits === 0) continue;
      if (!partial && out.some((x) => x === null)) continue;
      return out.map((x, i) => (x === null ? parts[i] : x)).join(sep);
    }
    return null;
  }
}

// The names of the date and number formats of a language.
export function locales(lang) {
  return lang === "ru" ? { date: "ru-RU", number: "ru-RU" } : { date: "en-GB", number: "en-US" };
}

// ---- The page. Everything below needs a browser. ----

let current = "en";

// The locale of dates and of numbers for the language that is on.
export const dateLocale = () => locales(current).date;
export const numberLocale = () => locales(current).number;

const SKIP = "script, style, textarea, pre, code, .cm-editor, [data-no-i18n]";
const ATTRS = ["aria-label", "title", "placeholder", "alt"];

let translate = () => null;
let dictionary = null;
let observer = null;
const textOrig = new WeakMap(); // text node -> { en, out }
const attrOrig = new WeakMap(); // element -> { attr: { en, out } }
const listeners = [];

export function lang() {
  return current;
}

// onChange calls fn(lang) after the language changed.
export function onChange(fn) {
  listeners.push(fn);
}

// t translates a text that is made in a script and does not go through the page.
export function t(text) {
  if (current === "en") return text;
  const out = translate(text);
  return out === null ? text : out;
}

function skipped(node) {
  const el = node.nodeType === 1 ? node : node.parentElement;
  return !el || Boolean(el.closest && el.closest(SKIP));
}

function paintText(node) {
  if (skipped(node)) return;
  const known = textOrig.get(node);
  // The page wrote this text itself when it is not what we left there.
  if (known && node.data === known.out) {
    // Writing the same text is still a change for the observer and would call this again.
    if (current === "en") {
      if (node.data !== known.en) node.data = known.en;
    } else {
      const out = translate(known.en);
      if (out !== null && out !== node.data) {
        node.data = out;
        known.out = out;
      }
    }
    return;
  }
  const en = node.data;
  if (current === "en") {
    textOrig.set(node, { en, out: en });
    return;
  }
  const out = translate(en);
  textOrig.set(node, { en, out: out === null ? en : out });
  if (out !== null && out !== en) node.data = out;
}

// The attributes of the code editor (its labels) are translated, its text is not.
function attrsSkipped(el) {
  return Boolean(el.closest && el.closest("[data-no-i18n]"));
}

function paintAttrs(el) {
  if (attrsSkipped(el)) return;
  let rec = attrOrig.get(el);
  for (const attr of ATTRS) {
    if (!el.hasAttribute || !el.hasAttribute(attr)) continue;
    const now = el.getAttribute(attr);
    const known = rec && rec[attr];
    let en = now;
    if (known && now === known.out) en = known.en;
    const out = current === "en" ? en : translate(en);
    const shown = out === null ? en : out;
    if (!rec) {
      rec = {};
      attrOrig.set(el, rec);
    }
    rec[attr] = { en, out: shown };
    if (shown !== now) el.setAttribute(attr, shown);
  }
}

function walk(root) {
  if (!root) return;
  if (root.nodeType === 3) return paintText(root);
  if (root.nodeType !== 1) return;
  paintAttrs(root);
  if (skipped(root)) {
    // not its text, but the attributes of what is inside
    for (const el of root.querySelectorAll ? root.querySelectorAll("*") : []) paintAttrs(el);
    return;
  }
  for (let n = root.firstChild; n; n = n.nextSibling) walk(n);
}

function paintTitle(doc) {
  if (!doc) return;
  if (doc.__titleEn === undefined || doc.title !== doc.__titleOut) doc.__titleEn = doc.title;
  const out = current === "en" ? doc.__titleEn : translate(doc.__titleEn);
  doc.__titleOut = out === null ? doc.__titleEn : out;
  if (doc.title !== doc.__titleOut) doc.title = doc.__titleOut;
}

function observe(doc) {
  if (observer || typeof MutationObserver === "undefined") return;
  observer = new MutationObserver((records) => {
    for (const r of records) {
      if (r.type === "childList") r.addedNodes.forEach(walk);
      else if (r.type === "characterData") paintText(r.target);
      else if (r.type === "attributes") paintAttrs(r.target);
    }
    paintTitle(doc);
  });
  observer.observe(doc.body, {
    subtree: true,
    childList: true,
    characterData: true,
    attributes: true,
    attributeFilter: ATTRS,
  });
}

async function load(l, fetcher) {
  if (l === "en") return null;
  const res = await fetcher(`i18n/${l}.json`, { credentials: "same-origin" });
  if (!res.ok) throw new Error("dictionary " + l);
  return res.json();
}

// init reads the language, loads its dictionary and paints the page once.
// A dictionary that cannot be loaded leaves the page in English.
export async function init(win = globalThis.window) {
  if (!win || !win.document) return "en";
  let saved = null;
  try {
    saved = win.localStorage.getItem(STORE_KEY);
  } catch {
    // Storage may be blocked; the language is then not remembered.
  }
  const want = pickLang(saved, win.navigator && (win.navigator.languages || [win.navigator.language]));
  patchDialogs(win);
  await apply(win, want);
  observe(win.document);
  return current;
}

async function apply(win, want) {
  let dict = null;
  try {
    dict = await load(want, win.fetch.bind(win));
  } catch {
    want = "en";
  }
  dictionary = dict;
  translate = dict ? makeTranslator(dict, want) : () => null;
  current = want;
  const doc = win.document;
  doc.documentElement.lang = want;
  walk(doc.body);
  paintTitle(doc);
  paintSwitches(doc);
  for (const fn of listeners) fn(want);
}

// setLang changes the language and keeps the choice in the browser.
export async function setLang(want, win = globalThis.window) {
  if (!LANGS.includes(want)) return current;
  try {
    win.localStorage.setItem(STORE_KEY, want);
  } catch {
    // Not remembered, as above.
  }
  await apply(win, want);
  return current;
}

// The button of the language menu shows the code of the language that is on.
// Its label ("Language") is plain page text and is translated with the rest.
function paintSwitches(doc) {
  for (const b of doc.querySelectorAll("[data-lang-switch]")) {
    const code = b.querySelector(".lang-code");
    if (code && code.textContent !== current.toUpperCase()) code.textContent = current.toUpperCase();
  }
}

// confirm() and alert() show a text the page made, so it is translated first.
function patchDialogs(win) {
  if (win.__i18nDialogs) return;
  win.__i18nDialogs = true;
  for (const name of ["confirm", "alert"]) {
    const original = win[name];
    if (typeof original !== "function") continue;
    win[name] = (message) => original.call(win, t(String(message === undefined ? "" : message)));
  }
}

// dictionaryLoaded tells a test whether a dictionary is on.
export function dictionaryLoaded() {
  return dictionary !== null;
}
