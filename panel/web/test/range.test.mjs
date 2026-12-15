import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { SUPPORTED, VALUES, STORE_KEY, pickFor, clamped, current, set, subscribe, readStored, saveStored } from "../modules/range.js";
import { valid, plan } from "../modules/prefs-model.js";

const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const read = (f) => readFileSync(join(web, f), "utf8");

test("a screen shows the shortest of its periods that covers the range, or its longest", () => {
  assert.equal(pickFor("overview", "1h"), "1h");
  assert.equal(pickFor("overview", "7d"), "7d");
  assert.equal(pickFor("events", "6h"), "24h", "Events has no 6 hours: the next one up");
  assert.equal(pickFor("events", "1h"), "1h");
  assert.equal(pickFor("metrics", "6h"), "6h");
  assert.equal(pickFor("metrics", "7d"), "24h", "Metrics keeps 24 hours of samples: its longest");
  assert.equal(pickFor("metrics", "24h"), "24h");
});

test("no range, an unknown range and an unknown screen give no period", () => {
  assert.equal(pickFor("events", ""), "");
  assert.equal(pickFor("events", "screen"), "");
  assert.equal(pickFor("events", "30d"), "");
  assert.equal(pickFor("history", "1h"), "");
});

test("a screen that cannot show the whole range is told so", () => {
  assert.equal(clamped("metrics", "7d"), true);
  assert.equal(clamped("events", "6h"), true);
  assert.equal(clamped("overview", "7d"), false);
  assert.equal(clamped("metrics", "6h"), false);
  assert.equal(clamped("metrics", ""), false);
});

test("every range of the list is something every ranged screen can show", () => {
  for (const v of VALUES.filter((x) => x !== "screen")) for (const screen of Object.keys(SUPPORTED)) assert.ok(SUPPORTED[screen].includes(pickFor(screen, v)), `${screen} ${v}`);
});

test("the range is one value, watchers are told only of a change, and stop when they ask", () => {
  set("screen");
  assert.equal(current(), "");
  const seen = [];
  const stop = subscribe((v) => seen.push(v));
  set("6h");
  set("6h");
  set("7d");
  set("screen");
  set("nonsense");
  assert.deepEqual(seen, ["6h", "7d", ""]);
  stop();
  set("1h");
  assert.deepEqual(seen, ["6h", "7d", ""]);
  assert.equal(current(), "1h");
  set("screen");
});

test("the browser copy is read as a known value and survives a storage that refuses", () => {
  const mem = new Map();
  const storage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v) };
  assert.equal(readStored(storage), "screen");
  saveStored(storage, "24h");
  assert.equal(mem.get(STORE_KEY), "24h");
  assert.equal(readStored(storage), "24h");
  mem.set(STORE_KEY, "30d");
  assert.equal(readStored(storage), "screen");
  const broken = { getItem() { throw new Error("no"); }, setItem() { throw new Error("no"); } };
  assert.equal(readStored(broken), "screen");
  assert.doesNotThrow(() => saveStored(broken, "1h"));
});

test("the range is a preference of the account, with the values of the select", () => {
  for (const v of VALUES) assert.ok(valid("range", v), v);
  assert.ok(!valid("range", "30d"));
  assert.deepEqual(plan({}, { range: "6h" }), { apply: {}, upload: { range: "6h" } });
  assert.deepEqual(plan({ range: "screen" }, { range: "6h" }), { apply: { range: "screen" }, upload: {} }, "the account's choice, even \"each screen\", wins");
  const html = read("index.html");
  const options = [...html.match(/<select id="global-range"[^>]*>([\s\S]*?)<\/select>/)[1].matchAll(/value="([^"]+)"/g)].map((m) => m[1]);
  assert.deepEqual(options, VALUES);
});

test("Overview, Events and Metrics start from the range and follow it, and stop following when they stop", () => {
  for (const [file, screen] of [["overview.js", "overview"], ["events.js", "events"], ["metrics.js", "metrics"]]) {
    const src = read("modules/" + file);
    assert.match(src, /import \{ current as rangeNow, pickFor, subscribe as followRange \} from "\.\/range\.js"/, file);
    assert.match(src, new RegExp(`pickFor\\("${screen}", rangeNow\\(\\)\\)`), file);
    assert.match(src, /const stopRange = followRange\(/, file);
    assert.match(src, /stopRange\(\);/, file);
  }
  const app = read("app.js");
  assert.match(app, /setRange\(range\.readStored\(store\)\)/);
  assert.match(app, /prefsSync\?\.save\("range", v\)/);
  assert.match(app, /onRange: \(v\) => setRange\(v\)/);
});
