import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { menuOffset, moveIndex, langItems, langMenu, themeMenu, userMenu } from "../modules/topbar.js";

const here = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");

test("the panel has a light and a dark theme and a switch for them", () => {
  const theme = here("theme.css");
  assert.match(theme, /color-scheme:\s*light/);
  assert.match(theme, /color-scheme:\s*dark/);
  assert.match(theme, /:root\[data-theme="dark"\]/);
  assert.match(theme, /prefers-color-scheme:\s*dark/);
  const html = here("index.html");
  assert.match(html, /id="theme-btn"/);
  assert.match(html, /id="login-theme"/);
  for (const id of ["theme-btn", "login-theme"]) {
    const btn = html.match(new RegExp(`<button id="${id}"[^>]*>`))[0];
    assert.match(btn, /aria-haspopup="menu"/, id);
    assert.match(btn, /aria-expanded="false"/, id);
    assert.match(html, new RegExp(`data-theme-anchor><button id="${id}"`), `${id} sits in a menu anchor`);
  }
  assert.match(html, /theme-init\.js/);
});

test("the top bar holds search, the account menu, help, GitHub, the version, the language menu and the theme, and nothing else", () => {
  const html = here("index.html");
  const bar = html.slice(html.indexOf('<div class="corner">'), html.indexOf("</header>"));
  const ids = [...bar.matchAll(/\sid="([^"]+)"/g)].map((m) => m[1]);
  assert.deepEqual(ids.sort(), ["github-link", "global-range", "global-search", "help-btn", "help-docs", "help-menu", "help-tips", "help-tour", "logout", "search-box", "theme-btn", "translate-btn", "user-account", "user-btn", "user-menu", "user-name", "version-badge", "version-text"]);
  assert.match(html, /id="user-menu"[^>]*hidden/);
  assert.doesNotMatch(bar, /chip static/);
  for (const gone of ["top-host", "top-state", "top-mode", "top-bell"]) assert.doesNotMatch(html, new RegExp(`id="${gone}"`), gone);
});

test("the language button opens a menu and does not change the language itself (the theme button is a menu button too)", () => {
  const html = here("index.html");
  for (const id of ["translate-btn", "login-lang"]) {
    const btn = html.match(new RegExp(`<button id="${id}"[^>]*>`))[0];
    assert.match(btn, /aria-haspopup="menu"/, id);
    assert.match(btn, /aria-expanded="false"/, id);
    assert.match(html, new RegExp(`data-lang-anchor><button id="${id}"`), `${id} sits in a menu anchor`);
  }
});

test("the user menu opens, and Escape and an outside click close it", () => {
  const listeners = { click: [], keydown: [] };
  const doc = {
    addEventListener: (t, f) => listeners[t].push(f),
    getElementById: (id) => (id === "user-btn" ? btn : menu),
  };
  let focused = false;
  const btn = { attrs: {}, setAttribute(k, v) { this.attrs[k] = v; }, addEventListener: (t, f) => (btn.onclick = f), contains: (n) => n === btn, focus() { focused = true; } };
  const menu = { hidden: true, contains: (n) => n === menu };
  userMenu(doc);
  btn.onclick();
  assert.equal(menu.hidden, false);
  assert.equal(btn.attrs["aria-expanded"], "true");
  listeners.keydown[0]({ key: "Escape" });
  assert.equal(menu.hidden, true);
  assert.equal(focused, true);
  btn.onclick();
  listeners.click[0]({ target: {} });
  assert.equal(menu.hidden, true);
  btn.onclick();
  listeners.click[0]({ target: menu });
  assert.equal(menu.hidden, false);
});

test("arrow keys move through a menu and wrap", () => {
  assert.equal(moveIndex(0, 2, "ArrowDown"), 1);
  assert.equal(moveIndex(1, 2, "ArrowDown"), 0);
  assert.equal(moveIndex(0, 2, "ArrowUp"), 1);
  assert.equal(moveIndex(0, 3, "End"), 2);
  assert.equal(moveIndex(2, 3, "Home"), 0);
  assert.equal(moveIndex(1, 3, "a"), 1);
  assert.equal(moveIndex(0, 0, "ArrowDown"), -1);
});

test("the menu marks the language that is on", () => {
  const options = [{ code: "en", tag: "GB", name: "English" }, { code: "ru", tag: "RU", name: "Русский" }];
  assert.deepEqual(langItems(options, "ru").map((i) => [i.code, i.checked]), [["en", false], ["ru", true]]);
});

// A small stand in for the page: elements with attributes, children, focus and listeners.
function dom() {
  const listeners = { click: [], keydown: [] };
  let active = null;
  const el = (tag) => ({
    tag, hidden: false, className: "", textContent: "", attrs: {}, dataset: {}, children: [], on: {},
    setAttribute(k, v) { this.attrs[k] = String(v); },
    addEventListener(t, f) { (this.on[t] ||= []).push(f); },
    append(...n) { this.children.push(...n); },
    appendChild(n) { this.children.push(n); return n; },
    contains(n) { return n === this || this.children.some((c) => c.contains && c.contains(n)); },
    focus() { active = this; },
  });
  const btn = el("button");
  const anchor = el("div");
  anchor.querySelector = () => btn;
  anchor.children.push(btn);
  const doc = {
    createElement: el,
    querySelectorAll: () => [anchor],
    addEventListener: (t, f) => listeners[t].push(f),
    get activeElement() { return active; },
  };
  return { doc, btn, anchor, listeners, active: () => active, menu: () => anchor.children[1] };
}

function language() {
  let now = "en";
  const seen = [];
  const changed = [];
  return {
    options: [{ code: "en", tag: "GB", name: "English" }, { code: "ru", tag: "RU", name: "Русский" }],
    current: () => now,
    select: async (c) => { now = c; seen.push(c); changed.forEach((f) => f(c)); },
    onChange: (f) => changed.push(f),
    seen,
  };
}

test("a click on the language button opens the menu and changes nothing", () => {
  const d = dom();
  const lang = language();
  langMenu(d.doc, lang);
  const menu = d.menu();
  assert.equal(menu.hidden, true);
  assert.equal(menu.attrs.role, "menu");
  assert.ok("data-no-i18n" in menu.attrs, "the names are not translated");
  assert.deepEqual(menu.children.map((r) => r.children.map((c) => c.textContent)), [["GB", "English"], ["RU", "Русский"]]);
  d.btn.on.click[0]();
  assert.equal(menu.hidden, false);
  assert.equal(d.btn.attrs["aria-expanded"], "true");
  assert.deepEqual(lang.seen, [], "opening the menu does not choose a language");
  assert.equal(menu.children[0].attrs["aria-checked"], "true");
  assert.equal(menu.children[1].attrs["aria-checked"], "false");
  assert.equal(d.active(), menu.children[0], "the focus goes to the language that is on");
});

test("choosing a language changes it, closes the menu and returns the focus to the button", async () => {
  const d = dom();
  const lang = language();
  langMenu(d.doc, lang);
  const menu = d.menu();
  d.btn.on.click[0]();
  await menu.children[1].on.click[0]();
  assert.deepEqual(lang.seen, ["ru"]);
  assert.equal(menu.hidden, true);
  assert.equal(d.btn.attrs["aria-expanded"], "false");
  assert.equal(d.active(), d.btn);
  assert.equal(menu.children[1].attrs["aria-checked"], "true", "the mark follows the choice");
});

test("Escape and a click outside close the language menu, a click inside does not", () => {
  const d = dom();
  langMenu(d.doc, language());
  const menu = d.menu();
  d.btn.on.click[0]();
  d.listeners.keydown[0]({ key: "Escape" });
  assert.equal(menu.hidden, true);
  assert.equal(d.active(), d.btn);
  d.btn.on.click[0]();
  d.listeners.click[0]({ target: {} });
  assert.equal(menu.hidden, true);
  d.btn.on.click[0]();
  d.listeners.click[0]({ target: menu.children[0] });
  assert.equal(menu.hidden, false);
  d.btn.on.click[0]();
  assert.equal(menu.hidden, true, "the button closes an open menu");
});

test("arrow keys move the focus between the languages", () => {
  const d = dom();
  langMenu(d.doc, language());
  const menu = d.menu();
  d.btn.on.click[0]();
  let stopped = 0;
  menu.on.keydown[0]({ key: "ArrowDown", preventDefault: () => stopped++ });
  assert.equal(d.active(), menu.children[1]);
  menu.on.keydown[0]({ key: "ArrowDown", preventDefault: () => stopped++ });
  assert.equal(d.active(), menu.children[0], "it wraps");
  assert.equal(stopped, 2);
  menu.hidden = true;
  d.btn.on.keydown[0]({ key: "ArrowDown", preventDefault: () => stopped++ });
  assert.equal(menu.hidden, false, "ArrowDown on the button opens the menu");
});

test("the theme menu lists the three themes, opens without choosing and marks the one that is on", async () => {
  const d = dom();
  let now = "system";
  const chosen = [];
  themeMenu(d.doc, { options: [{ code: "system", name: "System default" }, { code: "light", name: "Light" }, { code: "dark", name: "Dark" }], current: () => now, select: (c) => { now = c; chosen.push(c); } });
  const menu = d.menu();
  assert.equal(menu.attrs["aria-label"], "Theme");
  assert.equal("data-no-i18n" in menu.attrs, false, "the names of themes are translated");
  assert.deepEqual(menu.children.map((r) => r.children.map((c) => c.textContent)), [["System default"], ["Light"], ["Dark"]]);
  d.btn.on.click[0]();
  assert.deepEqual(chosen, []);
  assert.equal(menu.children[0].attrs["aria-checked"], "true");
  await menu.children[2].on.click[0]();
  assert.deepEqual(chosen, ["dark"]);
  assert.equal(menu.hidden, true);
  assert.equal(d.active(), d.btn);
  d.btn.on.click[0]();
  assert.equal(menu.children[2].attrs["aria-checked"], "true");
  assert.equal(menu.children[0].attrs["aria-checked"], "false");
});

test("wrapped menus stay inside the viewport with an eight pixel gutter", () => {
  assert.equal(menuOffset(-170, 220, 390), 178);
  assert.equal(menuOffset(-116, 220, 768), 124);
  assert.equal(menuOffset(214, 180, 320), -82);
  assert.equal(menuOffset(64, 180, 320), 0);
});
