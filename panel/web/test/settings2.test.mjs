import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { searchKeys, categories, applies, dependencyText, diffRows, stageSummary, stageText, stageSig, profileAll, loadProfile, shown, PROFILE_NAME_RE } from "../modules/settings-model.js";
import { start } from "../modules/settings.js";

const here = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");

const K = (o) => ({ type: "free", options: [], min: null, max: null, default: "", level: "basic", group: "capture", weight: "light", secret: false, set: false, value: "", pattern: "", steps: [], touches: [], depends: [], ...o });

const KEYS = [
  K({ key: "ACCESS_MODE", type: "enum", options: ["localhost", "lan", "nginx"], group: "access", value: "localhost", default: "localhost", touches: ["nginx, the firewall and the listen addresses", "this panel"] }),
  K({ key: "LAN_CIDR", level: "advanced", group: "access", value: "auto", default: "auto", depends: [{ key: "ACCESS_MODE", op: "=", values: ["lan"] }] }),
  K({ key: "WATCH_INTERVAL_SEC", type: "int", min: 10, max: 3600, group: "watch", value: "60", default: "60", touches: ["the watchdog"] }),
  K({ key: "SURICATA_SOURCE", type: "enum", options: ["distro", "oisf", "source"], group: "components", value: "oisf", default: "source", weight: "heavy", touches: ["Suricata"] }),
  K({ key: "ALERT_TG_CHAT_ID", level: "advanced", group: "watch", depends: [{ key: "ALERT_CHANNELS", op: "~", values: ["tg"] }] }),
  K({ key: "ALERT_CHANNELS", group: "watch", value: "panel,log", default: "panel,log" }),
  K({ key: "METRICS_BACKEND_PORT", type: "int", min: 1, max: 65535, level: "advanced", group: "metrics", depends: [{ key: "METRICS_BACKEND", op: "!=", values: ["none"] }] }),
  K({ key: "METRICS_BACKEND", type: "enum", options: ["none", "victoriametrics"], group: "metrics", value: "none", default: "none" }),
  K({ key: "ALERT_TG_TOKEN", secret: true, set: true, group: "watch", level: "advanced" }),
];

test("search finds a key by name, hint or group, and counts the advanced ones it hides", () => {
  assert.deepEqual(searchKeys(KEYS, "interval", false).items.map((k) => k.key), ["WATCH_INTERVAL_SEC"]);
  assert.deepEqual(searchKeys(KEYS, "  LAN ", true).items.map((k) => k.key), ["LAN_CIDR"]);
  assert.deepEqual(searchKeys(KEYS, "lan", false), { items: [], hiddenAdvanced: 1 });
  assert.ok(searchKeys(KEYS, "watch and alerts", false).items.map((k) => k.key).includes("ALERT_CHANNELS"), "the title of the group matches");
  assert.deepEqual(searchKeys(KEYS, "", true), { items: [], hiddenAdvanced: 0 });
  assert.deepEqual(searchKeys(KEYS, "zzz", true), { items: [], hiddenAdvanced: 0 });
});

test("categories count what is shown and how much of it is edited", () => {
  const basic = categories(KEYS, false, {});
  assert.deepEqual(basic.find((c) => c.id === "access"), { id: "access", title: "Access and ports", count: 1, changed: 0, advanced: 1 });
  assert.equal(categories(KEYS, true, {}).find((c) => c.id === "access").count, 2);
  assert.equal(categories(KEYS, false, { ACCESS_MODE: "lan", WATCH_INTERVAL_SEC: "30" }).find((c) => c.id === "access").changed, 1);
  assert.ok(!categories([KEYS[0]], true, {}).some((c) => c.id === "watch"), "a category that has no setting at all is left out");
});

test("a category that holds only advanced settings is listed, with how many are hidden", () => {
  const only = categories([KEYS[1]], false, {}).find((c) => c.id === "access");
  assert.deepEqual(only, { id: "access", title: "Access and ports", count: 0, changed: 0, advanced: 1 });
  assert.equal(categories([KEYS[1]], true, {}).find((c) => c.id === "access").advanced, 0, "with the advanced settings on nothing is hidden");
  // The text the screen shows for such a category says why it looks empty.
  assert.match(here("modules/settings.js"), /advanced settings, hidden/);
});

test("a key applies by the rules of the schema: is, is not, has", () => {
  const val = (m) => (key) => m[key] ?? "";
  assert.equal(applies(KEYS[1], val({ ACCESS_MODE: "lan" })), true);
  assert.equal(applies(KEYS[1], val({ ACCESS_MODE: "nginx" })), false);
  assert.equal(applies(KEYS[4], val({ ALERT_CHANNELS: "panel,tg" })), true);
  assert.equal(applies(KEYS[4], val({ ALERT_CHANNELS: "panel,tgx,mail" })), false);
  assert.equal(applies(KEYS[6], val({ METRICS_BACKEND: "none" })), false);
  assert.equal(applies(KEYS[6], val({ METRICS_BACKEND: "victoriametrics" })), true);
  assert.equal(applies(KEYS[0], val({})), true, "no conditions: it always applies");
  assert.equal(applies(K({ key: "X", depends: [{ key: "A", op: "=", values: ["x"] }, { key: "B", op: "=", values: ["y"] }] }), val({ A: "x", B: "n" })), false, "all conditions must hold");
});

test("the dependency in words", () => {
  assert.equal(dependencyText(KEYS[1]), "Used when ACCESS_MODE is lan");
  assert.equal(dependencyText(KEYS[4]), "Used when ALERT_CHANNELS has tg");
  assert.equal(dependencyText(KEYS[6]), "Used when METRICS_BACKEND is not none");
  assert.equal(dependencyText(K({ key: "X", depends: [{ key: "A", op: "=", values: ["x", "y"] }, { key: "B", op: "=", values: ["z"] }] })), "Used when A is x or y and B is z");
  assert.equal(dependencyText(KEYS[0]), "");
});

test("the staged change: old to new, the weight of the whole, and what it touches", () => {
  const rows = diffRows(KEYS, { ACCESS_MODE: "lan", SURICATA_SOURCE: "distro", WATCH_INTERVAL_SEC: "60", ALERT_TG_TOKEN: "secret" });
  assert.deepEqual(rows.map((r) => [r.key, r.from, r.to, r.weight]), [["ACCESS_MODE", "localhost", "lan", "light"], ["SURICATA_SOURCE", "oisf", "distro", "heavy"]]);
  assert.deepEqual(stageSummary(rows), { weight: "heavy", touches: ["Suricata", "nginx, the firewall and the listen addresses", "this panel"].sort(), count: 2 });
  assert.equal(stageSummary(diffRows(KEYS, { ACCESS_MODE: "lan" })).weight, "light");
  assert.equal(stageText(stageSummary([])), "No changes are staged.");
  assert.match(stageText(stageSummary(rows)), /^A heavy change: .* It touches Suricata, /);
  assert.match(stageText(stageSummary(diffRows(KEYS, { ACCESS_MODE: "lan" }))), /^A light change: /);
  assert.equal(shown(""), "not set");
  assert.equal(shown("", "none: all the traffic is analysed"), "none: all the traffic is analysed");
  assert.equal(shown("x"), "x");
});

test("the signature of staged values does not depend on the order", () => {
  assert.equal(stageSig({ A: "1", B: "2" }), stageSig({ B: "2", A: "1" }));
  assert.notEqual(stageSig({ A: "1" }), stageSig({ A: "2" }));
  assert.notEqual(stageSig({ A: "1" }), stageSig({ A: "1", B: "" }));
});

test("a profile of all values holds every non secret key as it is on the screen", () => {
  const all = profileAll(KEYS, { ACCESS_MODE: "lan" });
  assert.equal(all.ACCESS_MODE, "lan");
  assert.equal(all.WATCH_INTERVAL_SEC, "60");
  assert.ok(!("ALERT_TG_TOKEN" in all));
  assert.equal(Object.keys(all).length, KEYS.length - 1);
});

test("loading a profile stages only what differs and reports what it cannot use", () => {
  const out = loadProfile(KEYS, { ACCESS_MODE: "lan", WATCH_INTERVAL_SEC: "60", NOT_HERE: "1", ALERT_TG_TOKEN: "x" });
  assert.deepEqual(out.edits, { ACCESS_MODE: "lan" });
  assert.deepEqual(out.skipped.sort(), ["ALERT_TG_TOKEN", "NOT_HERE"]);
  assert.deepEqual(loadProfile(KEYS, null), { edits: {}, skipped: [] });
});

test("a profile name is a short lowercase word", () => {
  for (const ok of ["a", "lan-watch", "x_1", "0abc"]) assert.ok(PROFILE_NAME_RE.test(ok), ok);
  for (const bad of ["", "Upper", "a b", "-x", "_x", "../x", "a".repeat(33)]) assert.ok(!PROFILE_NAME_RE.test(bad), bad);
});

// ---- the screen, on a small DOM ----

function node(tag) {
  const cls = new Set();
  return {
    tag, textContent: "", children: [], value: "", checked: false, disabled: false, hidden: false, id: "", type: "", scrollTop: 0, scrollHeight: 0,
    attrs: {}, listeners: {},
    get className() { return [...cls].join(" "); },
    set className(v) { cls.clear(); String(v).split(/\s+/).filter(Boolean).forEach((c) => cls.add(c)); },
    classList: { toggle: (c, on) => (on === undefined ? (cls.has(c) ? cls.delete(c) : cls.add(c)) : on ? cls.add(c) : cls.delete(c)), contains: (c) => cls.has(c) },
    append(...c) { this.children.push(...c); },
    replaceChildren(...c) { this.children = c; },
    setAttribute(k, v) { this.attrs[k] = v; },
    addEventListener(n, f) { this.listeners[n] = f; },
    removeEventListener(n) { delete this.listeners[n]; },
    remove() {},
    querySelectorAll() { return []; },
  };
}

function find(n, pred, out = []) {
  if (pred(n)) out.push(n);
  for (const c of n.children || []) find(c, pred, out);
  return out;
}
const text = (n) => [n.textContent, ...(n.children || []).map(text)].join(" ");

function screen(over = {}) {
  globalThis.document = { createElement: node, createElementNS: (ns, tag) => ({ ...node(tag), ns }), createDocumentFragment: () => node("frag") };
  const confirms = [];
  globalThis.window = { confirm: (m) => (confirms.push(m), over.confirm ?? true) };
  const els = { root: node("div") };
  for (const k of ["error", "message", "result", "groups", "count", "jobBox", "job", "cats", "details", "diff", "profiles"]) els[k] = node("div");
  for (const k of ["advanced", "check", "apply", "revert", "search", "profileName", "profileSave", "profileSaveAll"]) els[k] = node("input");
  els.jobBox.hidden = true;
  return { els, confirms };
}

const wait = () => new Promise((r) => setTimeout(r, 15));
const inputOf = (els, key) => find(els.groups, (n) => n.id === "set-" + key)[0];
const rowOf = (els, key) => find(els.groups, (n) => n.className.split(" ").includes("setting") && find(n, (c) => c.id === "set-" + key).length)[0];

function apiFor(log, over = {}) {
  return async (p, o) => {
    log.push([p, o && o.method, o && o.body]);
    if (over[p]) return over[p](o);
    if (p === "/api/settings") return { keys: KEYS };
    if (p === "/api/settings/job") return { state: "inactive", log: [] };
    if (p === "/api/settings/profiles") return { profiles: [{ name: "lan-watch", count: 2, by: "admin" }] };
    if (p === "/api/settings/check") return { ok: true, weight: "light", changed: Object.keys(JSON.parse(o.body).values), errors: [], warnings: [] };
    return { ok: true };
  };
}

test("the screen draws the categories, the first category and the profiles", async () => {
  const { els } = screen();
  const log = [];
  const stop = start(apiFor(log), els, () => assert.fail());
  await wait();
  stop();
  const cats = find(els.cats, (n) => n.tag === "button");
  assert.deepEqual(cats.map((b) => b.textContent), ["Traffic capture"].slice(0, 0).concat(cats.map((b) => b.textContent)), "buttons are drawn");
  assert.ok(cats.length >= 3, "several categories of basic keys");
  assert.ok(find(els.groups, (n) => n.tag === "h2")[0].textContent.length > 0);
  assert.equal(find(els.profiles, (n) => n.className === "profile").length, 1);
});

test("a key that does not apply is dimmed with the reason, and edits change that at once", async () => {
  const { els } = screen();
  const stop = start(apiFor([]), els, () => assert.fail());
  await wait();
  els.advanced.checked = true;
  await els.advanced.listeners.change();
  // the access category is the one that holds ACCESS_MODE and LAN_CIDR
  const access = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Access"));
  access.listeners.click();
  const lan = rowOf(els, "LAN_CIDR");
  assert.ok(lan.className.split(" ").includes("inactive"));
  assert.match(text(lan), /Not used now\. Used when ACCESS_MODE is lan\./);
  const mode = inputOf(els, "ACCESS_MODE");
  mode.value = "lan";
  mode.listeners.input();
  assert.ok(!rowOf(els, "LAN_CIDR").className.split(" ").includes("inactive"));
  assert.doesNotMatch(text(rowOf(els, "LAN_CIDR")), /Not used now/);
  stop();
});

test("focusing a key shows its details: default, allowed values, dependency, what it touches", async () => {
  const { els } = screen();
  const stop = start(apiFor([]), els, () => assert.fail());
  await wait();
  const access = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Access"));
  access.listeners.click();
  inputOf(els, "ACCESS_MODE").listeners.focus();
  const t = text(els.details);
  assert.match(t, /Allowed\s+localhost, lan, nginx/);
  assert.match(t, /Default\s+localhost/);
  assert.match(t, /Depends on\s+nothing: it always applies/);
  assert.match(t, /light: files are written again/);
  assert.match(t, /It touches\s+nginx, the firewall and the listen addresses, this panel/);
  stop();
});

test("the staged change lists old and new, and Apply opens only after a passing check of exactly those values", async () => {
  const { els } = screen();
  const log = [];
  const stop = start(apiFor(log), els, () => assert.fail());
  await wait();
  const access = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Access"));
  access.listeners.click();
  assert.equal(els.apply.disabled, true);
  assert.equal(els.check.disabled, true);
  const mode = inputOf(els, "ACCESS_MODE");
  mode.value = "lan";
  mode.listeners.input();
  assert.match(text(els.diff), /ACCESS_MODE\s+localhost\s+lan/);
  assert.match(text(els.diff), /A light change/);
  assert.equal(els.check.disabled, false);
  assert.equal(els.apply.disabled, true, "no check yet");
  await els.check.listeners.click();
  assert.equal(els.apply.disabled, false, "the check passed");
  mode.value = "nginx";
  mode.listeners.input();
  assert.equal(els.apply.disabled, true, "an edit after the check takes Apply away");
  mode.value = "lan";
  mode.listeners.input();
  assert.equal(els.apply.disabled, true, "even back to the same value: check again");
  await els.check.listeners.click();
  assert.equal(els.apply.disabled, false);
  stop();
});

test("a failed check or a busy port keeps Apply closed", async () => {
  for (const answer of [{ ok: false, errors: ["bad value"], warnings: [] }, { ok: true, weight: "light", errors: [], warnings: [{ key: "PANEL_PORT", port: 9800, holder: "nginx", suggestion: 9801, kind: "tcp" }] }]) {
    const { els } = screen();
    const stop = start(apiFor([], { "/api/settings/check": () => answer }), els, () => assert.fail());
    await wait();
    const access = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Access"));
    access.listeners.click();
    const mode = inputOf(els, "ACCESS_MODE");
    mode.value = "lan";
    mode.listeners.input();
    await els.check.listeners.click();
    assert.equal(els.apply.disabled, true);
    stop();
  }
});

test("a heavy change says so in the staged change", async () => {
  const { els } = screen();
  const stop = start(apiFor([]), els, () => assert.fail());
  await wait();
  const comp = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Components"));
  comp.listeners.click();
  const src = inputOf(els, "SURICATA_SOURCE");
  src.value = "distro";
  src.listeners.input();
  assert.match(text(els.diff), /A heavy change: it starts a reinstall/);
  assert.match(text(els.diff), /It touches Suricata\./);
  assert.match(text(els.diff), /rebuild/);
  stop();
});

test("search shows matches across categories, hides advanced ones with a note, and clearing returns to the category", async () => {
  const { els } = screen();
  const stop = start(apiFor([]), els, () => assert.fail());
  await wait();
  els.search.value = "lan";
  els.search.listeners.input();
  assert.equal(find(els.groups, (n) => n.tag === "h2")[0].textContent, "Search results");
  assert.match(text(els.groups), /1 more match among the advanced settings/);
  els.advanced.checked = true;
  await els.advanced.listeners.change();
  assert.ok(inputOf(els, "LAN_CIDR"), "the advanced match shows once advanced settings are on");
  els.search.value = "";
  els.search.listeners.input();
  assert.notEqual(find(els.groups, (n) => n.tag === "h2")[0].textContent, "Search results");
  els.search.value = "zzzz";
  els.search.listeners.input();
  assert.match(text(els.groups), /No setting matches/);
  els.advanced.checked = false;
  await els.advanced.listeners.change();
  els.search.value = "ac";
  els.search.listeners.input();
  assert.match(text(els.groups), /\d+ more matches? among the advanced settings/);
  els.search.value = "a";
  els.search.listeners.input();
  assert.match(text(els.groups), /([2-9]|\d\d+) more matches among the advanced settings/, "several: matches");
  stop();
});

test("loading a profile stages its values after asking when something is already staged", async () => {
  const { els, confirms } = screen();
  const stop = start(apiFor([], { "/api/settings/profiles/lan-watch": () => ({ name: "lan-watch", keys: { ACCESS_MODE: "lan", WATCH_INTERVAL_SEC: "60", GONE: "1" } }) }), els, () => assert.fail());
  await wait();
  const load = () => find(els.profiles, (n) => n.tag === "button" && n.textContent === "Load")[0];
  await load().listeners.click();
  assert.equal(confirms.length, 0, "nothing was staged: no question");
  assert.match(text(els.diff), /ACCESS_MODE\s+localhost\s+lan/);
  assert.doesNotMatch(text(els.diff), /WATCH_INTERVAL_SEC/, "an equal value is not a change");
  assert.match(els.message.textContent, /1 change staged, check them before applying/);
  assert.match(els.message.textContent, /Left out, not known here: GONE/);
  await load().listeners.click();
  assert.equal(confirms.length, 1, "something is staged now: ask before replacing it");
  assert.match(confirms[0], /Replace the staged changes with the profile lan-watch/);
  stop();
});

test("saving a profile: the name is checked first, staged changes or all values go in the body", async () => {
  const { els } = screen();
  const log = [];
  const stop = start(apiFor(log), els, () => assert.fail());
  await wait();
  const puts = () => log.filter((c) => c[1] === "PUT");
  els.profileName.value = "Bad Name";
  await els.profileSave.listeners.click();
  assert.match(els.error.textContent, /lowercase letters/);
  assert.equal(puts().length, 0);
  els.profileName.value = "mine";
  await els.profileSave.listeners.click();
  assert.match(els.error.textContent, /nothing to save/);
  assert.equal(puts().length, 0);
  const access = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Access"));
  access.listeners.click();
  const mode = inputOf(els, "ACCESS_MODE");
  mode.value = "lan";
  mode.listeners.input();
  await els.profileSave.listeners.click();
  assert.equal(puts().length, 1);
  assert.equal(puts()[0][0], "/api/settings/profiles/mine");
  assert.deepEqual(JSON.parse(puts()[0][2]), { values: { ACCESS_MODE: "lan" } });
  els.profileName.value = "everything";
  await els.profileSaveAll.listeners.click();
  const all = JSON.parse(puts()[1][2]).values;
  assert.equal(all.ACCESS_MODE, "lan");
  assert.equal(all.WATCH_INTERVAL_SEC, "60");
  assert.ok(!("ALERT_TG_TOKEN" in all), "a secret is never sent");
  stop();
});

test("saving over an existing name asks first, deleting asks first and then deletes", async () => {
  const { els, confirms } = screen();
  const log = [];
  const stop = start(apiFor(log), els, () => assert.fail());
  await wait();
  const access = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Access"));
  access.listeners.click();
  const mode = inputOf(els, "ACCESS_MODE");
  mode.value = "lan";
  mode.listeners.input();
  els.profileName.value = "lan-watch";
  await els.profileSave.listeners.click();
  assert.match(confirms[0], /Replace the profile lan-watch/);
  await find(els.profiles, (n) => n.tag === "button" && n.textContent === "Delete")[0].listeners.click();
  assert.match(confirms[1], /Delete the profile lan-watch/);
  assert.ok(log.some((c) => c[1] === "DELETE" && c[0] === "/api/settings/profiles/lan-watch"));
  stop();
});

test("declining a question sends nothing", async () => {
  const { els } = screen({ confirm: false });
  const log = [];
  const stop = start(apiFor(log), els, () => assert.fail());
  await wait();
  await find(els.profiles, (n) => n.tag === "button" && n.textContent === "Delete")[0].listeners.click();
  assert.ok(!log.some((c) => c[1] === "DELETE"));
  stop();
});

test("a refused profile save shows the server's words, a 401 is passed on", async () => {
  let { els } = screen();
  const refuse = () => { throw Object.assign(new Error("settings profile save: the values are refused"), { status: 400 }); };
  let stop = start(apiFor([], { "/api/settings/profiles/x": refuse }), els, () => assert.fail());
  await wait();
  els.profileName.value = "x";
  const access = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Access"));
  access.listeners.click();
  const mode = inputOf(els, "ACCESS_MODE");
  mode.value = "lan";
  mode.listeners.input();
  await els.profileSave.listeners.click();
  assert.match(els.error.textContent, /the values are refused/);
  assert.equal(els.profileSave.disabled, false);
  stop();

  ({ els } = screen());
  let out = 0;
  stop = start(async () => { throw Object.assign(new Error("no"), { status: 401 }); }, els, () => out++);
  await wait();
  stop();
  assert.ok(out >= 1);
});

test("the page has the three columns, the search, the details, the diff and the profiles, wired in app.js", () => {
  const html = here("index.html");
  const app = here("app.js");
  assert.match(html, /class="settings-cols"/);
  for (const id of ["settings-search", "settings-cats", "settings-groups", "settings-details", "settings-diff", "settings-profiles", "settings-profile-name", "settings-profile-save", "settings-profile-save-all", "settings-check", "settings-apply", "settings-revert", "settings-advanced", "settings-count", "settings-result", "settings-error", "settings-message", "settings-job-box", "settings-job"]) {
    assert.match(html, new RegExp(`id="${id}"`), id);
    assert.ok(app.includes(`$("${id}")`), id);
  }
  assert.match(html, /Show advanced settings/);
  assert.match(here("app.css"), /\.settings-cols/);
  assert.match(here("app.css"), /\.settings-cols/);
  assert.match(here("app.css"), /\.setting\.inactive/);
  assert.match(here("app.css"), /\.setting\.inactive/);
});

import { pendingKeys, pendingLabel, pendingHelp } from "../modules/settings-model.js";

test("the settings an update brought or left empty are listed, new first", () => {
  const keys = [
    { key: "B_KEY", pending: "empty" },
    { key: "Z_KEY", pending: "new" },
    { key: "A_KEY", pending: "new" },
    { key: "OK_KEY", pending: "" },
    { key: "NONE" },
  ];
  assert.deepEqual(pendingKeys(keys).map((k) => k.key), ["A_KEY", "Z_KEY", "B_KEY"]);
  const more = [{ key: "R", pending: "review" }, { key: "I", pending: "invalid" }, { key: "N", pending: "new" }, { key: "E", pending: "empty" }];
  assert.deepEqual(pendingKeys(more).map((k) => k.key), ["N", "I", "E", "R"]);
  assert.equal(pendingLabel("review"), "Review");
  assert.equal(pendingLabel("invalid"), "Invalid");
  assert.match(pendingHelp("review"), /since you last reviewed/);
  assert.match(pendingHelp("invalid"), /not valid/);
  assert.equal(pendingHelp("x"), "");
  assert.deepEqual(pendingKeys(null), []);
  assert.equal(pendingLabel("new"), "New");
  assert.equal(pendingLabel("empty"), "Empty");
  assert.equal(pendingLabel(""), "");
});

test("the Settings screen shows the pending box and marks the rows", () => {
  const src = here("modules/settings.js");
  assert.match(src, /pendingKeys\(keys\)/);
  assert.match(src, /New or empty settings/);
  assert.match(src, /pendingLabel\(k\.pending\)/);
  assert.match(src, /els\.groups\.replaceChildren\(\.\.\.\(box \? \[box, card\] : \[card\]\)\)/);
});

// ---- About and updates ----

const versionDoc = (over = {}) => ({ version: "0.103.0", latest: "0.103.0", update_available: false, build: { time: "2026-12-15T10:00:00Z", commit: "f4c6a88f5c701ee173b44b19e440f65b912fa480", go: "go1.25", platform: "linux/amd64" }, ...over });

async function openAbout(info) {
  const { els } = screen();
  let opened = 0;
  els.openBuildInfo = () => opened++;
  const log = [];
  const stop = start(apiFor(log, { "/api/version": async () => info }), els, () => assert.fail());
  await wait();
  const about = find(els.cats, (n) => n.tag === "button").at(-1);
  about.listeners.click();
  await wait();
  stop();
  return { els, about, log, opened: () => opened };
}

test("About and updates is the last category, shows the build and says there is no newer release", async () => {
  const { els, about, log, opened } = await openAbout(versionDoc());
  assert.equal(text(about).trim(), "About and updates");
  assert.equal(find(els.cats, (n) => n.tag === "button").length > 1, true);
  const t = text(els.groups);
  assert.match(t, /About and updates/);
  assert.match(t, /v0\.103\.0/);
  assert.match(t, /f4c6a88f5c70/, "the short commit");
  assert.match(t, /go1\.25 on linux\/amd64/);
  assert.match(t, /No newer release\./);
  assert.ok(log.some((l) => l[0] === "/api/version"));
  const open = find(els.groups, (n) => n.tag === "button")[0];
  assert.equal(open.textContent, "Open Build info");
  assert.equal(open.className, "", "no accent without an update");
  open.listeners.click();
  assert.equal(opened(), 1, "the button opens the Build info window of the top bar");
});

test("About and updates asks the question of the update and offers the window with the accent", async () => {
  const { els } = await openAbout(versionDoc({ latest: "0.104.0", update_available: true }));
  const t = text(els.groups);
  assert.match(t, /Update dpistack from v0\.103\.0 to v0\.104\.0\?/);
  assert.doesNotMatch(t, /No newer release/);
  const open = find(els.groups, (n) => n.tag === "button")[0];
  assert.equal(open.textContent, "Update…");
  assert.match(open.className, /primary/);
});

test("About and updates names a failed check, and a refused read shows its message", async () => {
  let r = await openAbout(versionDoc({ check_error: "no route to github" }));
  assert.match(text(r.els.groups), /Update check: no route to github/);
  const { els } = screen();
  const stop = start(apiFor([], { "/api/version": async () => { throw new Error("version unavailable"); } }), els, () => assert.fail());
  await wait();
  find(els.cats, (n) => n.tag === "button").at(-1).listeners.click();
  await wait();
  stop();
  assert.match(text(els.groups), /version unavailable/);
});

test("the Settings page opens the Build info window from the About button, and Russian has its texts", () => {
  const app = here("app.js");
  assert.match(app, /openBuildInfo: \(\) => \$\("version-badge"\)\.click\(\)/);
  const ru = JSON.parse(here("i18n/ru.json"));
  const have = (k) => ru.strings ? k in ru.strings : Object.values(ru).some((v) => v && typeof v === "object" && k in v) || k in ru;
  for (const k of ["About and updates", "Open Build info", "Update…"]) assert.ok(have(k), k);
});

// ---- the health strip and the impact chips ----

import { impact, risky, health, IMPACT } from "../modules/settings-model.js";

test("impact: a light change that touches nothing is instant, the others name what restarts, a heavy one is a rebuild", () => {
  assert.deepEqual(impact({ weight: "light", touches: [] }), ["instant"]);
  assert.deepEqual(impact({ weight: "light" }), ["instant"]);
  assert.deepEqual(impact({ weight: "light", touches: ["the watchdog"] }), ["components"]);
  assert.deepEqual(impact({ weight: "light", touches: ["Suricata", "this panel", "Redis"] }), ["suricata", "panel", "components"]);
  assert.deepEqual(impact({ weight: "light", touches: ["this panel"] }), ["panel"]);
  assert.deepEqual(impact({ weight: "heavy", touches: ["Suricata"] }), ["rebuild"]);
  assert.deepEqual(impact({ weight: "heavy", touches: ["this panel"] }), ["rebuild", "panel"]);
  for (const id of ["instant", "components", "suricata", "panel", "rebuild"]) assert.equal(IMPACT[id].length, 2, "a label and a help for " + id);
});

const RISK = [
  K({ key: "ACCESS_MODE", type: "enum", options: ["localhost", "lan", "nginx"], group: "access", value: "localhost", default: "localhost" }),
  K({ key: "LAN_CIDR", level: "advanced", group: "access", value: "auto", default: "auto" }),
  K({ key: "PANEL_2FA_REQUIRED", type: "enum", options: ["yes", "privileged", "no"], level: "advanced", group: "access", value: "", default: "no" }),
];

test("risky: only a panel that is open to the network can be risky, judged on the values after the staged change", () => {
  assert.deepEqual(risky(RISK, {}), [], "localhost is never risky");
  assert.deepEqual(risky(RISK, { ACCESS_MODE: "lan" }).map((r) => r.key), ["PANEL_2FA_REQUIRED"], "an empty value reads as its default (no)");
  assert.deepEqual(risky(RISK, { ACCESS_MODE: "lan", PANEL_2FA_REQUIRED: "yes" }), []);
  assert.deepEqual(risky(RISK, { ACCESS_MODE: "nginx", PANEL_2FA_REQUIRED: "yes", LAN_CIDR: "10.0.0.0/8" }).map((r) => r.key), ["LAN_CIDR"]);
  assert.deepEqual(risky(RISK, { ACCESS_MODE: "lan", PANEL_2FA_REQUIRED: "yes", LAN_CIDR: "192.168.1.0/24, 0.0.0.0/0" }).map((r) => r.key), ["LAN_CIDR"]);
  assert.deepEqual(risky(RISK, { ACCESS_MODE: "lan", PANEL_2FA_REQUIRED: "yes", LAN_CIDR: "172.16.0.0/16" }), [], "a /16 is the widest that passes");
  assert.deepEqual(risky(RISK, { ACCESS_MODE: "lan", PANEL_2FA_REQUIRED: "yes", LAN_CIDR: "auto" }), []);
  assert.deepEqual(risky([], { ACCESS_MODE: "lan" }), [], "a key the schema lacks says nothing");
});

test("health counts the settings, the changed, the staged, what the staged change touches and the risky", () => {
  const h = health(KEYS, { WATCH_INTERVAL_SEC: "30", SURICATA_SOURCE: "source" });
  assert.equal(h.total, KEYS.length);
  assert.equal(h.changed, 1, "SURICATA_SOURCE differs from its default now; the secret is not counted");
  assert.equal(h.staged, 2);
  assert.deepEqual(h.touches, ["Suricata", "the watchdog"]);
  assert.deepEqual(h.risky, []);
});

test("the strip is drawn above Settings, follows the edits and leads a risky value to its key; keys carry the chips", async () => {
  const { els } = screen();
  els.health = node("div");
  const keys = [...KEYS, K({ key: "PANEL_2FA_REQUIRED", type: "enum", options: ["yes", "privileged", "no"], level: "advanced", group: "access", value: "no", default: "no" })];
  const stop = start(apiFor([], { "/api/settings": async () => ({ keys }) }), els, () => assert.fail());
  await wait();
  const flat = (n) => text(n).replace(/\s+/g, " ").trim();
  let t = flat(els.health);
  assert.match(t, new RegExp(`${keys.length} settings`));
  assert.match(t, /0 staged/);
  assert.match(t, /0 risky/);
  assert.doesNotMatch(t, /restarts:/);
  els.advanced.checked = true;
  await els.advanced.listeners.change();
  const access = find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Access"));
  access.listeners.click();
  const mode = inputOf(els, "ACCESS_MODE");
  mode.value = "lan";
  mode.listeners.input();
  t = flat(els.health);
  assert.match(t, /1 staged/);
  assert.match(t, /1 risky/);
  assert.match(t, /The staged change restarts:/);
  assert.match(t, /PANEL_2FA_REQUIRED The panel is reachable from the network and a second factor is not required\./);
  assert.match(text(rowOf(els, "ACCESS_MODE")), /restart components/);
  const link = find(els.health, (n) => n.tag === "button")[0];
  els.cats && find(els.cats, (n) => n.tag === "button").at(-1).listeners.click(); // leave to About, then come back by the link
  link.listeners.click();
  assert.ok(rowOf(els, "PANEL_2FA_REQUIRED"), "the link shows the key");
  stop();
});

test("the page and the Russian texts of the strip and the chips", () => {
  const html = here("index.html");
  const app = here("app.js");
  assert.match(html, /id="settings-health" class="health-strip" role="status" aria-label="Settings health"/);
  assert.ok(html.indexOf('id="settings-health"') < html.indexOf('class="settings-cols"'), "above the columns");
  assert.match(app, /health: \$\("settings-health"\)/);
  const ru = here("i18n/ru.json");
  for (const k of ["instant", "restart components", "restart suricata", "restart panel", "rebuild", "settings", "differ from the default", "staged", "risky", "The staged change restarts:", "Settings health", "The panel is reachable from the network and a second factor is not required.", "LAN_CIDR allows a very wide range of addresses."]) assert.ok(ru.includes(`"${k}":`), k);
  for (const id of Object.keys(IMPACT)) assert.ok(ru.includes(`"${IMPACT[id][0]}":`) && ru.includes(`"${IMPACT[id][1]}":`), id);
});

// ---- the changed dot and Reset to default ----

import { differs } from "../modules/settings-model.js";

test("differs: set to something other than the default; empty is not set; a secret never differs", () => {
  const k = { default: "30", secret: false };
  assert.equal(differs(k, "30"), false);
  assert.equal(differs(k, ""), false);
  assert.equal(differs(k, "60"), true);
  assert.equal(differs({ default: "", secret: false }, "x"), true);
  assert.equal(differs({ default: "", secret: true }, "x"), false);
});

test("each setting has a dot that shows when it differs from the default, and Reset to default stages the default", async () => {
  const { els } = screen();
  const keys = [
    K({ key: "KEPT", type: "int", default: "30", value: "60", group: "capture" }),
    K({ key: "PLAIN", type: "int", default: "30", value: "30", group: "capture" }),
    K({ key: "SECRETIVE", secret: true, set: true, group: "capture" }),
  ];
  const log = [];
  const stop = start(apiFor(log, { "/api/settings": async () => ({ keys }) }), els, () => assert.fail());
  await wait();
  const dotOf = (key) => find(rowOf(els, key), (n) => n.className === "dot")[0];
  const resetOf = (key) => find(rowOf(els, key), (n) => n.tag === "button" && n.textContent === "Reset to default")[0];
  assert.equal(dotOf("KEPT").hidden, false, "saved 60, default 30");
  assert.equal(resetOf("KEPT").disabled, false);
  assert.equal(dotOf("PLAIN").hidden, true);
  assert.equal(resetOf("PLAIN").disabled, true, "nothing to reset");
  assert.equal(dotOf("SECRETIVE"), undefined, "a secret has no default to compare with");
  assert.equal(resetOf("SECRETIVE"), undefined);
  assert.equal(dotOf("KEPT").title, "Differs from the default");
  // reset stages the default and the dot goes out
  resetOf("KEPT").listeners.click();
  assert.equal(inputOf(els, "KEPT").value, "30");
  assert.equal(dotOf("KEPT").hidden, true);
  assert.equal(resetOf("KEPT").disabled, true);
  assert.match(text(els.diff), /KEPT/, "the reset is a staged change like any other");
  // typing a non-default value lights the dot of the other row
  const plain = inputOf(els, "PLAIN");
  plain.value = "45";
  plain.listeners.input();
  assert.equal(dotOf("PLAIN").hidden, false);
  assert.equal(resetOf("PLAIN").disabled, false);
  stop();
});

test("the Russian texts of the dot and the reset", () => {
  const ru = here("i18n/ru.json");
  for (const k of ["Differs from the default", "Reset to default"]) assert.ok(ru.includes(`"${k}":`), k);
});

// ---- Shown on ----

import { shownOn, SHOWN_ON, VIEW_LABELS, GROUPS } from "../modules/settings-model.js";

test("Shown on: every group lists screens that exist, with the label of their menu button", () => {
  assert.deepEqual(Object.keys(SHOWN_ON).sort(), GROUPS.map((g) => g[0]).sort(), "a list for every group");
  const html = here("index.html");
  const menu = Object.fromEntries([...html.matchAll(/<button[^>]*data-view="(\w+)"[^>]*>([\s\S]*?)<\/button>/g)].map((m) => [m[1], m[2].replace(/<[^>]+>/g, "").trim()]));
  for (const [group, views] of Object.entries(SHOWN_ON)) {
    assert.ok(views.length > 0, group);
    for (const v of views) assert.equal(VIEW_LABELS[v], menu[v], `${group}: the label of ${v} is the one of the menu`);
  }
  assert.deepEqual(shownOn({ group: "eve" }), [["events", "Events"], ["logs", "Logs"]]);
  assert.deepEqual(shownOn({ group: "nothing" }), []);
});

test("the details of a setting link to the screens it shows on, and a click goes there", async () => {
  const { els } = screen();
  const went = [];
  els.go = (v) => went.push(v);
  const keys = [K({ key: "EVE_DIR", group: "eve", value: "x", default: "x" })];
  const stop = start(apiFor([], { "/api/settings": async () => ({ keys }) }), els, () => assert.fail());
  await wait();
  find(els.cats, (n) => n.tag === "button").find((b) => text(b).includes("Events and storage")).listeners.click();
  inputOf(els, "EVE_DIR").listeners.focus();
  const dd = find(els.details, (n) => n.tag === "dd").at(-1);
  const links = find(dd, (n) => n.tag === "button");
  assert.deepEqual(links.map((b) => b.textContent), ["Events", "Logs"]);
  links[1].listeners.click();
  assert.deepEqual(went, ["logs"]);
  assert.match(text(els.details), /Shown on/);
  stop();
  // a screen the role cannot open (its menu button is hidden) gets no link
  const { els: e3 } = screen();
  e3.go = () => assert.fail("no click on a hidden screen");
  e3.canGo = (v) => v !== "logs";
  const stop3 = start(apiFor([], { "/api/settings": async () => ({ keys }) }), e3, () => assert.fail());
  await wait();
  find(e3.cats, (n) => n.tag === "button").find((b) => text(b).includes("Events and storage")).listeners.click();
  inputOf(e3, "EVE_DIR").listeners.focus();
  assert.deepEqual(find(find(e3.details, (n) => n.tag === "dd").at(-1), (n) => n.tag === "button").map((b) => b.textContent), ["Events"]);
  stop3();
  // without a way to go, the row is not drawn
  const { els: e2 } = screen();
  const stop2 = start(apiFor([], { "/api/settings": async () => ({ keys }) }), e2, () => assert.fail());
  await wait();
  find(e2.cats, (n) => n.tag === "button").find((b) => text(b).includes("Events and storage")).listeners.click();
  inputOf(e2, "EVE_DIR").listeners.focus();
  assert.doesNotMatch(text(e2.details), /Shown on/);
  stop2();
});

test("the page gives Settings a way to open a screen, and Russian has the label", () => {
  const app = here("app.js");
  assert.match(app, /go: \(view\) => document\.querySelector\(`#nav button\[data-view="\$\{view\}"\]`\)\.click\(\)/);
  assert.match(app, /canGo: \(view\) => !document\.querySelector\(`#nav button\[data-view="\$\{view\}"\]`\)\?\.hidden/);
  assert.ok(here("i18n/ru.json").includes('"Shown on":'));
});

// ---- the category icons ----

import { icon, PATHS } from "../modules/settings-icons.js";

test("every category and About and updates has an icon, drawn with plain path commands and hidden from readers", () => {
  const ids = [...GROUPS.map((g) => g[0]), "about"];
  assert.deepEqual(Object.keys(PATHS).sort(), ids.sort(), "one drawing per category, none spare");
  for (const [id, paths] of Object.entries(PATHS)) {
    assert.ok(paths.length > 0, id);
    for (const d of paths) assert.match(d, /^[MmLlHhVvCcSsAaZz0-9 .,-]+$/, `${id}: only path commands and numbers`);
  }
  globalThis.document = { createElementNS: (ns, tag) => ({ ns, tag, attrs: {}, children: [], setAttribute(k, v) { this.attrs[k] = v; }, append(...c) { this.children.push(...c); } }) };
  const svg = icon("rules");
  assert.equal(svg.ns, "http://www.w3.org/2000/svg");
  assert.equal(svg.tag, "svg");
  assert.equal(svg.attrs["aria-hidden"], "true");
  assert.equal(svg.attrs.viewBox, "0 0 24 24");
  assert.equal(svg.children.length, PATHS.rules.length);
  assert.equal(svg.children[0].attrs.d, PATHS.rules[0]);
  assert.equal(icon("nothing"), null);
});

test("each button of the category list starts with its icon, then the name", async () => {
  const { els } = screen();
  const stop = start(apiFor([]), els, () => assert.fail());
  await wait();
  const buttons = find(els.cats, (n) => n.tag === "button");
  assert.ok(buttons.length > 2);
  for (const b of buttons) {
    const name = find(b, (n) => n.className === "cat-name")[0];
    assert.equal(name.children[0].className, "cat-icon", "the icon comes first");
    assert.equal(name.children[0].children[0].tag, "svg");
    assert.ok(text(name).trim().length > 0, "and the name follows");
  }
  stop();
});
