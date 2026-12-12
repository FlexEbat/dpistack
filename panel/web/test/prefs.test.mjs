import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { plan, valid, VALUES } from "../modules/prefs-model.js";
import { start, SYSTEM_KEY } from "../modules/prefs.js";

const here = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");

test("valid: only the three keys and their own values", () => {
  assert.ok(valid("theme", "dark"));
  assert.ok(valid("lang", "ru"));
  assert.ok(valid("system_box", "1"));
  assert.ok(!valid("theme", "purple"));
  assert.ok(!valid("colour", "red"));
  assert.ok(!valid("toString", "x")); // not a key that merely exists on every object
  assert.ok(!valid("theme", undefined));
});

test("plan: the server wins where it differs, the browser fills what the server lacks", () => {
  assert.deepEqual(plan({ theme: "dark", lang: "ru" }, { theme: "light", lang: "ru" }), { apply: { theme: "dark" }, upload: {} });
  assert.deepEqual(plan({}, { theme: "light", system_box: "1" }), { apply: {}, upload: { theme: "light", system_box: "1" } });
  assert.deepEqual(plan({ lang: "ru" }, {}), { apply: { lang: "ru" }, upload: {} }); // a fresh browser takes the choice
  assert.deepEqual(plan(null, null), { apply: {}, upload: {} });
  assert.deepEqual(plan({ theme: "purple" }, { theme: "dark" }), { apply: {}, upload: { theme: "dark" } }); // a bad server value is not applied
  assert.deepEqual(plan({ lang: "ru" }, { lang: "xx" }), { apply: { lang: "ru" }, upload: {} }); // a bad local value is replaced, not sent
  for (const key of Object.keys(VALUES)) assert.deepEqual(plan({ [key]: VALUES[key][0] }, { [key]: VALUES[key][0] }), { apply: {}, upload: {} });
});

function harness({ server = {}, stored = {}, fail = false } = {}) {
  const calls = [];
  const mem = { ...stored };
  const storage = { getItem: (k) => (k in mem ? mem[k] : null), setItem: (k, v) => void (mem[k] = v) };
  const theme = { STORE_KEY: "dpistack.theme", set: (v) => void calls.push("theme.set " + v) };
  const i18n = { STORE_KEY: "dpistack.lang", setLang: async (v) => void calls.push("lang.set " + v) };
  const api = async (path, opts = {}) => {
    calls.push((opts.method || "GET") + " " + path + (opts.body ? " " + opts.body : ""));
    if (fail) throw Object.assign(new Error("down"), { status: 502 });
    return opts.method === "PUT" ? { prefs: {} } : { prefs: server };
  };
  return { calls, mem, run: () => start({ api, theme, i18n, storage, wait: 50 }) };
}

test("start: a choice made in another browser is applied before the first screen", async () => {
  const h = harness({ server: { theme: "dark", lang: "ru", system_box: "1" }, stored: { "dpistack.theme": "light" } });
  const p = h.run();
  await p.ready;
  assert.deepEqual(h.calls, ["GET /api/me/prefs", "theme.set dark", "lang.set ru"]);
  assert.equal(h.mem[SYSTEM_KEY], "1");
});

test("start: what only this browser stored is sent up once, a default is not", async () => {
  const h = harness({ server: {}, stored: { "dpistack.theme": "dark" } });
  await h.run().ready;
  assert.deepEqual(h.calls, ["GET /api/me/prefs", 'PUT /api/me/prefs {"theme":"dark"}']);
});

test("start: a server that is down changes nothing and does not stop the page", async () => {
  const h = harness({ fail: true, stored: { "dpistack.theme": "dark" } });
  const p = h.run();
  await p.ready;
  assert.deepEqual(h.calls, ["GET /api/me/prefs"]);
  p.save("lang", "ru"); // still silent
  await new Promise((r) => setTimeout(r, 5));
});

test("save: one change goes up, a bad one and one after stop do not", async () => {
  const h = harness();
  const p = h.run();
  await p.ready;
  h.calls.length = 0;
  p.save("theme", "light");
  p.save("theme", "purple");
  p.save("colour", "red");
  p.stop();
  p.save("lang", "ru");
  await new Promise((r) => setTimeout(r, 5));
  assert.deepEqual(h.calls, ['PUT /api/me/prefs {"theme":"light"}']);
});

test("start does not wait for a server that does not answer", async () => {
  const never = () => new Promise(() => {});
  const p = start({ api: never, theme: { STORE_KEY: "t", set() {} }, i18n: { STORE_KEY: "l", setLang() {} }, storage: { getItem: () => null, setItem() {} }, wait: 20 });
  const t0 = Date.now();
  await p.ready;
  assert.ok(Date.now() - t0 < 1000);
});

test("the page starts the sync after sign-in, saves the menus and the system block, and stops it at the sign-in page", () => {
  const app = here("app.js");
  assert.match(app, /prefsSync = startPrefs\(\{ api, theme, i18n, storage: store, onGeo: /);
  assert.match(app, /await prefsSync\.ready/);
  assert.match(app, /prefsSync\?\.save\("lang", code\)/);
  assert.match(app, /prefsSync\?\.save\("theme", code\)/);
  assert.match(app, /addEventListener\("dpistack:pref"/);
  assert.match(app, /function showLogin\(\) \{\n  prefsSync\?\.stop\(\);/);
  assert.match(here("modules/overview.js"), /new CustomEvent\("dpistack:pref", \{ detail: \{ key: "system_box"/);
  assert.equal(SYSTEM_KEY, "dpistack.overview.system");
  assert.match(here("modules/overview.js"), /const SYSTEM_KEY = "dpistack\.overview\.system"/);
});
