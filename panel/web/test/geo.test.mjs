import test from "node:test";
import assert from "node:assert/strict";
import { parts, text, toAsk, remoteEnd, regionName, validMode, databaseCard, countryTotals, countriesShown } from "../modules/geo-model.js";
import { createGeo } from "../modules/geo.js";
import { readFileSync } from "node:fs";
const here = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");

const de = { ip: "203.0.113.9", country: "DE", city: "Berlin", asn: 64500, org: "Example Net GmbH" };

test("parts: the mode decides what is shown", () => {
  assert.deepEqual(parts(de, "full", "en"), { private: false, place: "Berlin, Germany", owner: "AS64500 Example Net GmbH" });
  assert.deepEqual(parts(de, "country", "en"), { private: false, place: "Germany", owner: "" });
  assert.deepEqual(parts(de, "owner", "en"), { private: false, place: "", owner: "AS64500 Example Net GmbH" });
  assert.equal(parts(de, "off", "en"), null);
});

test("parts: the country is named in the language of the user, a bad code stays as it is", () => {
  assert.equal(parts(de, "country", "ru").place, "Германия");
  assert.equal(regionName("ZZ", "en"), "Unknown Region");
  assert.equal(regionName("", "en"), "");
  assert.equal(regionName("not a code!", "en"), "not a code!");
});

test("parts: partial knowledge and nothing", () => {
  assert.deepEqual(parts({ ip: "x", asn: 15169 }, "full", "en"), { private: false, place: "", owner: "AS15169" });
  assert.deepEqual(parts({ ip: "x", country: "US" }, "full", "en"), { private: false, place: "United States", owner: "" });
  assert.equal(parts({ ip: "x" }, "full", "en"), null);
  assert.equal(parts(null, "full", "en"), null);
  assert.deepEqual(parts({ ip: "10.0.0.1", private: true }, "full", "en"), { private: true, place: "", owner: "" });
  assert.equal(text(parts({ ip: "10.0.0.1", private: true }, "full", "en")), "");
  assert.equal(text(parts(de, "full", "en")), "Berlin, Germany · AS64500 Example Net GmbH");
  assert.equal(text(null), "");
});

test("toAsk: public addresses, once, not the known ones, at most the limit", () => {
  const known = new Set(["8.8.8.8"]);
  assert.deepEqual(toAsk(["8.8.8.8", "1.1.1.1", "1.1.1.1", "10.0.0.5", "192.168.1.1", "", "9.9.9.9"], known), ["1.1.1.1", "9.9.9.9"]);
  assert.deepEqual(toAsk(["1.1.1.1", "9.9.9.9", "4.4.4.4"], new Set(), 2), ["1.1.1.1", "9.9.9.9"]);
  assert.deepEqual(toAsk(null, new Set()), []);
});

test("remoteEnd: the public end, the source first", () => {
  assert.equal(remoteEnd("203.0.113.9", "192.168.1.5"), "203.0.113.9");
  assert.equal(remoteEnd("192.168.1.5", "203.0.113.9"), "203.0.113.9");
  assert.equal(remoteEnd("192.168.1.5", "10.0.0.2"), "");
  assert.equal(remoteEnd("", ""), "");
});

function fakeStorage(init = {}) {
  const m = { ...init };
  return { getItem: (k) => (k in m ? m[k] : null), setItem: (k, v) => void (m[k] = v), m };
}

test("createGeo: asks once for each public address, in one request, and keeps the answer", async () => {
  const calls = [];
  const api = async (path) => {
    calls.push(path);
    return { enabled: true, attributions: [{ text: "IP Geolocation by DB-IP", url: "https://db-ip.com" }], results: { "203.0.113.9": de } };
  };
  const g = createGeo({ api, storage: fakeStorage() });
  await g.ensure(["203.0.113.9", "10.0.0.1", "203.0.113.9"]);
  await g.ensure(["203.0.113.9"]);
  assert.deepEqual(calls, ["/api/geoip?ip=203.0.113.9"]);
  assert.equal(g.text("203.0.113.9"), "Berlin, Germany · AS64500 Example Net GmbH");
  assert.deepEqual(g.parts("10.0.0.1"), { private: true, place: "", owner: "" }); // no request for it
  assert.equal(g.attributions[0].url, "https://db-ip.com");
  assert.equal(g.enabled, true);
});

test("createGeo: switched off on the server or a failing server shows nothing and does not throw", async () => {
  const off = createGeo({ api: async () => ({ enabled: false }), storage: fakeStorage() });
  await off.ensure(["203.0.113.9"]);
  assert.equal(off.enabled, false);
  assert.equal(off.parts("203.0.113.9"), null);
  const down = createGeo({ api: async () => { throw new Error("502"); }, storage: fakeStorage() });
  await down.ensure(["203.0.113.9"]);
  assert.equal(down.parts("203.0.113.9"), null);
});

test("createGeo: the mode comes from the browser, is changed by setMode and is not asked for when off", async () => {
  const st = fakeStorage({ "dpistack.geo": "owner" });
  const seen = [];
  const calls = [];
  const g = createGeo({ api: async (p) => (calls.push(p), { enabled: true, results: { "203.0.113.9": de } }), storage: st, onMode: (m) => seen.push(m) });
  assert.equal(g.mode, "owner");
  await g.ensure(["203.0.113.9"]);
  assert.equal(g.text("203.0.113.9"), "AS64500 Example Net GmbH");
  g.setMode("country");
  g.setMode("country"); // no change, no callback
  g.setMode("bogus");
  assert.equal(g.text("203.0.113.9"), "Germany");
  assert.deepEqual(seen, ["country"]);
  assert.equal(st.m["dpistack.geo"], "country");
  g.setMode("off");
  const before = calls.length;
  await g.ensure(["198.51.100.1"]);
  assert.equal(calls.length, before);
  assert.equal(g.parts("203.0.113.9"), null);
  g.adopt("full");
  assert.equal(g.mode, "full");
  assert.ok(validMode("full") && !validMode("everything"));
});

test("the Overview draws the remote addresses, the geo line of an alert and the mode menu, and the page owns one geo cache per sign-in", () => {
  const ov = here("modules/overview.js");
  assert.match(ov, /renderRemote\(conns, areas\)/);
  assert.match(ov, /remoteEnd\(a\.src, a\.dst\)/);
  assert.match(ov, /areas\.geo\.setMode\(areas\.geoMode\.value\)/);
  assert.match(here("modules/geo.js"), /\^https:\\\/\\\//); // only an https address becomes a link of the credit
  const app = here("app.js");
  assert.match(app, /history: \(\) =>[\s\S]*?get geo\(\)/);
  assert.match(app, /geo = createGeo\(\{ api, storage: store/);
  assert.match(app, /onMode: \(m\) => prefsSync\?\.save\("geo", m\)/);
  assert.match(app, /remoteBox: \$\("remote-box"\)/);
  const html = here("index.html");
  assert.match(html, /id="remote-box"/);
  for (const v of ["full", "country", "owner", "off"]) assert.match(html, new RegExp(`<option value="${v}">`));
});

test("createGeo: until the user chooses, the default of the server is used, and a choice is kept over it", async () => {
  const api = async () => ({ enabled: true, default_mode: "owner", results: { "203.0.113.9": de } });
  const g = createGeo({ api, storage: fakeStorage() });
  assert.equal(g.mode, "full"); // before the first answer
  await g.ensure(["203.0.113.9"]);
  assert.equal(g.mode, "owner");
  assert.equal(g.text("203.0.113.9"), "AS64500 Example Net GmbH");
  // a user who chose keeps their choice whatever the server says
  const mine = createGeo({ api, storage: fakeStorage({ "dpistack.geo": "country" }) });
  await mine.ensure(["203.0.113.9"]);
  assert.equal(mine.mode, "country");
  // setting the default's own value is still a choice
  const pick = createGeo({ api, storage: fakeStorage() });
  pick.setMode("full");
  await pick.ensure(["203.0.113.9"]);
  assert.equal(pick.mode, "full");
  // a default of off means nothing is asked of the server afterwards
  const off = createGeo({ api: async () => ({ enabled: true, default_mode: "off", results: {} }), storage: fakeStorage() });
  await off.ensure(["203.0.113.9"]);
  assert.equal(off.mode, "off");
  assert.equal(off.parts("203.0.113.9"), null);
});

test("databaseCard: hidden without the lookup, and the tone follows the age, the error and the files", () => {
  const day = 86400;
  const now = 1_800_000_000;
  const base = { enabled: true, databases: { country: true, city: true, asn: true }, sources: { country: "dbip", city: "dbip", asn: "open" }, updated_epoch: now - 3 * day, last_error: "" };
  assert.equal(databaseCard(null, now), null);
  assert.equal(databaseCard({ enabled: false }, now), null);
  const ok = databaseCard(base, now);
  assert.deepEqual([ok.tone, ok.state, ok.days], ["ok", "up to date", 3]);
  assert.deepEqual(ok.rows.map((r) => [r.label, r.source, r.open]), [["Country", "DB-IP Lite", true], ["City", "DB-IP Lite", true], ["Network owner", "IPtoASN", true]]);
  assert.equal(databaseCard({ ...base, updated_epoch: now - 45 * day }, now).state, "getting old");
  assert.equal(databaseCard({ ...base, updated_epoch: now - 89 * day }, now).tone, "warn");
  assert.equal(databaseCard({ ...base, updated_epoch: now - 90 * day }, now).tone, "crit");
  const failed = databaseCard({ ...base, last_error: "download failed" }, now);
  assert.deepEqual([failed.tone, failed.state, failed.error], ["warn", "last update failed", "download failed"]);
  assert.equal(databaseCard({ ...base, databases: {}, updated_epoch: 0 }, now).state, "no database yet");
  assert.equal(databaseCard({ ...base, updated_epoch: 0 }, now).days, null);
  // a file that is not open does not hide the card; it says none
  assert.equal(databaseCard({ ...base, databases: { country: true } }, now).rows[1].open, false);
});

test("Events, Traffic and Components ask the lookup for the address outside this network and for the databases", () => {
  const ev = here("modules/events.js");
  assert.match(ev, /remoteEnd\(ev\.event && ev\.event\.src_ip, ev\.event && ev\.event\.dest_ip\)/);
  assert.match(ev, /fillGeo\(els\.geo, geoLines\)/);
  const tr = here("modules/traffic.js");
  assert.match(tr, /remoteEnd\(c\.src, c\.dst\)/);
  assert.match(tr, /fillGeo\(geo, geoLines\)/);
  const co = here("modules/components.js");
  assert.match(co, /api\("\/api\/geoip"\)/);
  assert.match(co, /renderDatabases\(info, areas, \(\) => run\(\(\) => updateGeo\(api\)\)\)/);
  assert.match(co, /"\/api\/geoip\/update", \{ method: "POST" \}/);
  assert.match(here("modules/history.js"), /countryTotals\(remotes, \(ip\) => geo\.info\(ip\), geo\.lang\)/);
  const app = here("app.js");
  assert.match(app, /databases: \$\("components-databases"\)/);
  assert.match(here("index.html"), /id="components-databases"/);
  // the screens share one helper, none keeps a copy
  assert.doesNotMatch(here("modules/overview.js"), /async function fillGeo/);
});

test("countryTotals: by country, the busiest first; private, unknown and country-less addresses are left out", () => {
  const info = {
    "203.0.113.1": { country: "DE" },
    "203.0.113.2": { country: "DE" },
    "198.51.100.1": { country: "US" },
    "198.51.100.2": { country: "" },
    "10.0.0.1": { private: true },
  };
  const remotes = [
    { ip: "203.0.113.1", flows: 2, bytes: 100 },
    { ip: "203.0.113.2", flows: 1, bytes: 50 },
    { ip: "198.51.100.1", flows: 4, bytes: 400 },
    { ip: "198.51.100.2", flows: 9, bytes: 9000 },
    { ip: "10.0.0.1", flows: 9, bytes: 9000 },
    { ip: "192.0.2.9", flows: 9, bytes: 9000 },
  ];
  const rows = countryTotals(remotes, (ip) => info[ip] || null, "en");
  assert.deepEqual(rows.map((r) => [r.code, r.addresses, r.flows, r.bytes]), [["US", 1, 4, 400], ["DE", 2, 3, 150]]);
  assert.equal(rows[0].name, "United States");
  assert.equal(countryTotals(remotes, (ip) => info[ip] || null, "en", 1).length, 1);
  assert.deepEqual(countryTotals(null, () => null, "en"), []);
});

test("countriesShown: a country is shown in the modes that show one", () => {
  assert.deepEqual(["off", "country", "owner", "full"].map(countriesShown), [false, true, false, true]);
});
