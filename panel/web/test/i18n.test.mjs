import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { pickLang, pluralForm, holes, makeTranslator, locales, init, setLang, lang, t, LANG_OPTIONS, LANGS } from "../modules/i18n.js";
import { collect, loadDictionary, loadIgnore, scanScript, looksLikeText } from "./i18n-scan.mjs";

const dict = loadDictionary();
const translate = makeTranslator(dict);

// ---- the engine ----

test("the language is the saved one, else the browser's, else English", () => {
  assert.equal(pickLang("ru", ["en-US"]), "ru");
  assert.equal(pickLang("en", ["ru-RU"]), "en");
  assert.equal(pickLang(null, ["de-DE", "ru-RU"]), "ru");
  assert.equal(pickLang("fr", ["de-DE"]), "en");
  assert.equal(pickLang(null, []), "en");
  assert.equal(pickLang(null, undefined), "en");
});

test("Russian has one, few and many for numbers", () => {
  assert.equal(pluralForm("ru", 1), "one");
  assert.equal(pluralForm("ru", 21), "one");
  assert.equal(pluralForm("ru", 3), "few");
  assert.equal(pluralForm("ru", 5), "many");
  assert.equal(pluralForm("ru", 11), "many");
  assert.equal(pluralForm("en", 1), "one");
});

test("a text is translated whole, and the space around it is kept", () => {
  const tr = makeTranslator({ strings: { "Sign in": "Войти" }, patterns: [] });
  assert.equal(tr("Sign in"), "Войти");
  assert.equal(tr("  Sign in\n"), "  Войти\n");
  assert.equal(tr("Sign out"), null);
  assert.equal(tr(""), null);
  assert.equal(tr(null), null);
});

test("text that the HTML breaks over lines is found by its one-space form", () => {
  const tr = makeTranslator({ strings: { "one two three": "раз два три" }, patterns: [] });
  assert.equal(tr("one two\n      three"), "раз два три");
});

test("a pattern fills its holes and picks the plural form of the number", () => {
  const tr = makeTranslator(
    {
      strings: { "Block": "Заблокировать" },
      patterns: [
        { en: "{n} new alerts", plural: "n", ru: { one: "{n} новое", few: "{n} новых", many: "{n} новых!", other: "{n} новых?" } },
        { en: "{a} {b}?", ru: "{a} {b}?" },
        { en: "{n} time{s}, last {t}", ru: "{n} раз, последний {t}" },
      ],
    },
    "ru",
  );
  assert.equal(tr("1 new alerts"), "1 новое");
  assert.equal(tr("22 new alerts"), "22 новых");
  assert.equal(tr("5 new alerts"), "5 новых!");
  assert.equal(tr("Block 10.0.0.1?"), "Заблокировать 10.0.0.1?");
  assert.equal(tr("3 times, last 5 min"), "3 раз, последний 5 min");
  assert.equal(tr("1 time, last now"), "1 раз, последний now");
});

test("a message of several lines is translated line by line", () => {
  const tr = makeTranslator({ strings: { "Hello": "Привет", "Add it?": "Добавить?" }, patterns: [] });
  assert.equal(tr("Hello\n\nAdd it?"), "Привет\n\nДобавить?");
  assert.equal(tr("Hello\n\nfoo"), "Привет\n\nfoo");
  assert.equal(tr("foo\nbar"), null);
});

test("parts joined with a dot or a comma are translated part by part", () => {
  const tr = makeTranslator({ strings: { "starts on boot": "запускается при загрузке", "1 exception": "1 исключение", "expired": "истекло" }, patterns: [] });
  assert.equal(tr("native · 7.0.5 · starts on boot"), "native · 7.0.5 · запускается при загрузке");
  assert.equal(tr("1 exception, expired"), "1 исключение, истекло");
  // a comma line that is a sentence is left alone unless every part has an entry
  assert.equal(tr("1 exception, and more"), null);
});

test("a hole that holds words is translated on its own", () => {
  const tr = makeTranslator(
    { strings: { "block": "блокировки" }, patterns: [{ en: "The {a} list is empty.", ru: "Список {a} пуст." }] },
    "ru",
  );
  assert.equal(tr("The block list is empty."), "Список блокировки пуст.");
  assert.equal(tr("The 10.0.0.1 list is empty."), "Список 10.0.0.1 пуст.");
});

test("dates and numbers follow the language", () => {
  assert.deepEqual(locales("ru"), { date: "ru-RU", number: "ru-RU" });
  assert.deepEqual(locales("en"), { date: "en-GB", number: "en-US" });
});

// ---- the dictionary ----

test("the dictionary has no empty or untranslated entries and no Russian keys", () => {
  for (const [en, ru] of Object.entries(dict.strings)) {
    assert.ok(ru && typeof ru === "string", `empty text for ${en}`);
    assert.ok(!/[\u0400-\u04ff]/.test(en), `a Russian key: ${en}`);
    assert.ok(/[\u0400-\u04ff]/.test(ru) || /^[\d\s.,:;()/-]+$/.test(ru), `no Russian in the text of ${en}`);
  }
});

test("every pattern has the same holes in both languages and all plural forms", () => {
  const seen = new Set();
  for (const p of dict.patterns) {
    assert.ok(!seen.has(p.en), `a pattern twice: ${p.en}`);
    seen.add(p.en);
    const need = new Set(holes(p.en).filter((h) => h !== "s"));
    const forms = typeof p.ru === "string" ? [p.ru] : Object.values(p.ru);
    if (typeof p.ru === "object") {
      assert.ok(p.plural && holes(p.en).includes(p.plural), `plural names a hole: ${p.en}`);
      for (const f of ["one", "few", "many", "other"]) assert.ok(p.ru[f], `form ${f} of ${p.en}`);
    }
    for (const f of forms) {
      const got = new Set(holes(f));
      for (const h of got) assert.ok(holes(p.en).includes(h), `a hole ${h} of the Russian text is not in ${p.en}`);
      for (const h of need) assert.ok(got.has(h), `the hole ${h} of ${p.en} is lost in the Russian text`);
      assert.ok(/[\u0400-\u04ff]/.test(f), `no Russian in ${p.en}`);
    }
  }
});

// ---- the panel ----

test("every text of the panel has a Russian text", () => {
  const ignore = loadIgnore();
  const missing = [];
  const joined = [];
  const seen = new Set();
  for (const f of collect()) {
    const key = f.text.trim().replace(/\{\}/g, "0");
    if (seen.has(key + f.file)) continue;
    seen.add(key + f.file);
    if (ignore.has(key)) continue;
    if (f.joined) joined.push(`${f.file}: ${key}`);
    else if (translate(key) === null) missing.push(`${f.file}: ${key}`);
  }
  assert.deepEqual(missing, [], "texts with no Russian text (add them to i18n/ru.json):\n" + missing.join("\n"));
  assert.deepEqual(joined, [], "texts made with + cannot be translated whole; write one template:\n" + joined.join("\n"));
});

test("the scanner reads strings, templates and regular expressions", () => {
  const found = scanScript('const a = "One two"; const b = `Hi ${name}, ${"x y"}`; const r = /["\'`]/g; const c = x ? "Three four" : "";');
  const texts = found.map((l) => l.text);
  assert.ok(texts.includes("One two"));
  assert.ok(texts.includes("Hi {}, {}"));
  assert.ok(texts.includes("Three four"));
  assert.ok(looksLikeText("Save and apply"));
  assert.ok(!looksLikeText("div.card h2"));
  assert.ok(!looksLikeText("set-"));
});

test("English is the default and a script text is returned as it is", () => {
  assert.equal(lang(), "en");
  assert.equal(t("Sign in"), "Sign in");
});


test("every error that the API sends has a Russian text", () => {
  const dir = new URL("../../internal/api/", import.meta.url);
  const missing = [];
  for (const f of readdirSync(dir).filter((n) => n.endsWith(".go") && !n.endsWith("_test.go"))) {
    const src = readFileSync(new URL(f, dir), "utf8");
    for (const m of src.matchAll(/writeError\(w, http\.\w+, "((?:[^"\\]|\\.)*)"/g)) {
      const text = m[1].replace(/\\"/g, '"');
      // A message that ends in a colon or a number word has the rest added after it: the pattern holds a hole.
      const probe = /(: |to |of )$/.test(text) ? text + "x" : text;
      if (translate(probe) === null && !loadIgnore().has(text)) missing.push(`${f}: ${text}`);
    }
  }
  assert.deepEqual(missing, [], "API errors with no Russian text:\n" + missing.join("\n"));
});

// ---- the page, with a small stand in for the DOM ----

let writes = 0; // every write to a text node counts: the real observer fires for each one, equal text too
class Text {
  constructor(data, parent) {
    this.nodeType = 3;
    this._data = data;
    this.parentElement = parent;
  }
  get data() {
    return this._data;
  }
  set data(v) {
    writes++;
    this._data = v;
  }
}
class El {
  constructor(tag, attrs = {}, parent = null) {
    this.nodeType = 1;
    this.tag = tag;
    this.attrs = { ...attrs };
    this.children = [];
    this.parentElement = parent;
    this.dataset = {};
  }
  add(child) {
    child.parentElement = this;
    this.children.push(child);
    return child;
  }
  get firstChild() {
    return this.children[0] || null;
  }
  get textContent() {
    return this.children[0].data;
  }
  set textContent(v) {
    this.children[0].data = v;
  }
  get nextSibling() {
    const sibs = this.parentElement ? this.parentElement.children : [];
    return sibs[sibs.indexOf(this) + 1] || null;
  }
  hasAttribute(a) {
    return a in this.attrs;
  }
  getAttribute(a) {
    return this.attrs[a];
  }
  setAttribute(a, v) {
    this.attrs[a] = v;
  }
  querySelector(sel) {
    return sel === ".lang-code" ? this.children.find((c) => c.cls === "lang-code") || null : null;
  }
  closest(sel) {
    for (let n = this; n; n = n.parentElement) {
      if (n.nodeType === 1 && (["script", "style", "textarea", "pre", "code"].includes(n.tag) || "data-no-i18n" in n.attrs)) return n;
    }
    return null;
  }
}
Text.prototype.nextSibling = null;
Object.defineProperty(Text.prototype, "nextSibling", {
  get() {
    const sibs = this.parentElement ? this.parentElement.children : [];
    return sibs[sibs.indexOf(this) + 1] || null;
  },
});

function page(language = "en") {
  const body = new El("body");
  const h = body.add(new El("h1"));
  const hText = h.add(new Text("Sign in", h));
  const btn = body.add(new El("button", { "aria-label": "Close", title: "Close" }));
  const bText = btn.add(new Text("Save", btn));
  const code = body.add(new El("code"));
  const cText = code.add(new Text("Save", code));
  const user = body.add(new El("span", { "data-no-i18n": "" }));
  const uText = user.add(new Text("Settings", user));
  const sw = body.add(new El("button", { "data-lang-switch": "", "aria-label": "Language", title: "Language" }));
  const swCode = sw.add(new El("span"));
  swCode.cls = "lang-code";
  const swText = swCode.add(new Text("EN", swCode));
  const store = new Map(language ? [["dpistack.lang", language]] : []);
  const doc = {
    body,
    title: "Settings",
    documentElement: { lang: "en" },
    querySelectorAll: () => [sw],
  };
  const win = {
    document: doc,
    localStorage: { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => store.set(k, String(v)) },
    navigator: { languages: ["en-US"] },
    fetch: async (url) => ({ ok: url === "i18n/ru.json", json: async () => dict }),
    confirm: (m) => m,
    alert: (m) => m,
  };
  return { win, doc, hText, bText, cText, uText, btn, sw, swText, store };
}

test("the page starts in the saved language and a choice of language changes it and back", async () => {
  const p = page("ru");
  assert.equal(await init(p.win), "ru");
  assert.equal(p.hText.data, "Войти");
  assert.equal(p.bText.data, "Сохранить");
  assert.equal(p.btn.attrs["aria-label"], "Закрыть");
  assert.equal(p.btn.attrs.title, "Закрыть");
  assert.equal(p.cText.data, "Save", "code is not translated");
  assert.equal(p.uText.data, "Settings", "marked text is not translated");
  assert.equal(p.doc.title, "Настройки");
  assert.equal(p.doc.documentElement.lang, "ru");
  assert.equal(p.swText.data, "RU");
  assert.equal(p.sw.attrs["aria-label"], "Язык");
  assert.equal(p.sw.attrs.title, "Язык");

  await setLang("en", p.win);
  assert.equal(lang(), "en");
  assert.equal(p.hText.data, "Sign in");
  assert.equal(p.btn.attrs["aria-label"], "Close");
  assert.equal(p.doc.title, "Settings");
  assert.equal(p.doc.documentElement.lang, "en");
  assert.equal(p.store.get("dpistack.lang"), "en");
  assert.equal(p.sw.attrs["aria-label"], "Language");

  await setLang("ru", p.win);
  assert.equal(p.hText.data, "Войти");
  assert.equal(p.store.get("dpistack.lang"), "ru");
});

test("repainting a page that is already right writes nothing, so the observer cannot loop", async () => {
  const p = page("en");
  await init(p.win);
  const settled = writes;
  // what the observer does for each mutation record: paint the node again
  for (let i = 0; i < 3; i++) await setLang("en", p.win);
  assert.equal(writes, settled, "a text node was written with the text it already had");
  await setLang("ru", p.win);
  const inRu = writes;
  await setLang("ru", p.win);
  assert.equal(writes, inRu, "a text node was written again in Russian");
});

test("a dictionary that cannot be loaded leaves the page in English", async () => {
  const p = page("ru");
  p.win.fetch = async () => ({ ok: false });
  assert.equal(await init(p.win), "en");
  assert.equal(p.hText.data, "Sign in");
});

test("confirm and alert show the Russian text, and t() translates a script text", async () => {
  const p = page("ru");
  await init(p.win);
  assert.equal(p.win.confirm("Reload Suricata rules without stopping it?"), "Перезагрузить правила Suricata без остановки?");
  assert.equal(p.win.alert("Nothing found."), "Ничего не найдено.");
  assert.equal(p.win.confirm("Some text with no entry"), "Some text with no entry");
  assert.equal(t("Sign in"), "Войти");
  await setLang("en", p.win);
  assert.equal(t("Sign in"), "Sign in");
});

test("the files of the dictionary are embedded in the binary", () => {
  const embed = readFileSync(new URL("../embed.go", import.meta.url), "utf8");
  assert.match(embed, /go:embed [^\n]*\bi18n\b/);
});

test("the language menu lists every language that has a dictionary, once, with its own name", () => {
  assert.deepEqual(LANGS, LANG_OPTIONS.map((o) => o.code));
  assert.equal(new Set(LANGS).size, LANGS.length);
  for (const o of LANG_OPTIONS) {
    assert.match(o.tag, /^[A-Z]{2}$/, o.code);
    assert.ok(o.name.trim(), o.code);
    if (o.code !== "en") assert.ok(readdirSync(new URL("../i18n/", import.meta.url)).includes(o.code + ".json"), `no dictionary for ${o.code}`);
  }
});

test("event inspection translates rule history and preserves decimal flow IDs", () => {
  assert.equal(translate("Rule 9997771: Archive fixture"), "Правило 9997771: Archive fixture");
  assert.equal(translate("Archive fixture (severity 2) 192.0.2.1"), "Archive fixture (важность 2) 192.0.2.1");
  assert.equal(translate("Flow 18446744073709551615 · 2 events on this page, oldest first"), "2 события потока 18446744073709551615 на странице, сначала старые");
});
