import { test } from "node:test";
import assert from "node:assert/strict";
import { readings, idsPanel } from "../modules/ids.js";
import { coverageRows } from "../modules/ids-coverage.js";

const series = (values) => ({ available: true, values });
test("IDS shows only capture ports, keeps disabled and local counts separate and preserves zero", () => {
  const port = { name: "mirror0", capture: true, state: "up" };
  const system = { interfaces: [port, { name: "admin0", capture: false }] };
  const metrics = { series: { pps: series([5, 0]), drops: series([0, 0.003]) } };
  const stats = { ruleset: { present: true, enabled: 19, disabled: 4 }, local: { enabled: 0 } };
  assert.deepEqual(readings(system, metrics, stats), { interfaces: [port], packets: 0, drops: 0.003, enabled: 19, disabled: 4, local: 0 });
});

test("missing counters, a gap in the current sample and unavailable rules are not zero", () => {
  const metrics = { series: { pps: series([17, null]), drops: { available: false, values: [0] } } };
  const r = readings({}, metrics, { ruleset: { present: false, enabled: 0 } });
  assert.equal(r.interfaces, null);
  assert.equal(r.packets, null);
  assert.equal(r.drops, null);
  assert.equal(r.enabled, null);
  assert.deepEqual(readings({ interfaces: [{ capture: false }] }).interfaces, []);
});

function fixture() {
  const el = () => ({ children: [], append(...xs) { this.children.push(...xs); }, replaceChildren(...xs) { this.children = xs; } });
  globalThis.document = { createElement: el };
  return { score: el(), diagnostics: el(), review: el(), history: el(), categories: el(), flows: el(), tls: el(), policy: el(), bypass: el(), loss: el(), cards: el(), rankings: el(), visibility: el(), coverage: el(), ports: el(), charts: el(), root: { hidden: true } };
}

test("a partial failure leaves other readings, a manual check refreshes, and IPS clears the cards", async () => {
  const areas = fixture();
  let calls = 0;
  const update = idsPanel(async (path) => {
    calls++;
    if (path === "/api/system") throw new Error("offline");
    if (path === "/api/rules/stats") return { local: { enabled: 3 } };
    return {};
  }, areas, assert.fail);
  await update(true);
  assert.equal(areas.root.hidden, false);
  assert.equal(areas.cards.children[0].children[1].children[1].textContent, "No data");
  assert.equal(areas.cards.children[1].children[1].children.at(-1).textContent, "3");
  await update(true);
  assert.equal(calls, 14);
  await update(true, true);
  assert.equal(calls, 28);
  await update(false);
  assert.equal(areas.root.hidden, true);
  assert.equal(areas.cards.children.length, 0);
  assert.equal(areas.tls.children.length, 0);
});

test("a late IDS response cannot reopen the panel after the mode changed", async () => {
  const areas = fixture();
  const update = idsPanel(async () => ({}), areas, assert.fail);
  const old = update(true);
  await update(false);
  await old;
  assert.equal(areas.root.hidden, true);
  assert.equal(areas.cards.children.length, 0);
  assert.equal(areas.tls.children.length, 0);
});

test("coverage keeps sources separate and includes missing rules in the bar", () => {
  const time = "2026-12-01T10:00:00Z";
  const rows = coverageRows({
    ruleset: { present: true, enabled: 8, disabled: 2, updated: time },
    local: { enabled: 0, disabled: 0 },
    sources: [
      { name: "one", cached: true, enabled: 4, disabled: 3, missing: 1, fetched: time },
      { name: "two", cached: false, fetched: time },
    ],
  }, Date.parse(time) + 3600000);
  assert.deepEqual(rows[0].shares, [80, 20, 0]);
  assert.equal(rows[0].age, "1 h ago");
  assert.deepEqual(rows[1].shares, []);
  assert.deepEqual(rows[2].shares, [50, 37.5, 12.5]);
  assert.equal(rows[2].age, "1 h ago");
  assert.equal(rows[3].age, "");
  assert.equal(rows[3].enabled, null);
  assert.deepEqual(rows[3].shares, []);
});

test("incomplete counts and future timestamps do not invent proportions or ages", () => {
  const [row] = coverageRows({ ruleset: { present: true, enabled: 10, updated: "2030-01-01" } }, 0);
  assert.deepEqual(row.shares, []);
  assert.equal(row.age, "");
  assert.deepEqual(coverageRows(null), []);
});

test("slow settings do not delay readings or restore stale policy after leaving IDS", async () => {
  const areas = fixture();
  let resolve;
  const settings = new Promise((done) => { resolve = done; });
  const update = idsPanel(async (path) => path === "/api/settings" ? settings : {}, areas, assert.fail);
  await update(true);
  assert.equal(areas.root.hidden, false);
  assert.equal(areas.policy.children.length, 0);
  await update(false);
  resolve({ keys: [{ key: "BPF_FILTER", value: "port 443" }] });
  await new Promise((done) => setImmediate(done));
  assert.equal(areas.policy.children.length, 0);
});
