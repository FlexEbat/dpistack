import { test } from "node:test";
import assert from "node:assert/strict";
import { readings, idsPanel } from "../modules/ids.js";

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
  return { cards: el(), visibility: el(), root: { hidden: true } };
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
  assert.equal(calls, 4);
  await update(true, true);
  assert.equal(calls, 8);
  await update(false);
  assert.equal(areas.root.hidden, true);
  assert.equal(areas.cards.children.length, 0);
});

test("a late IDS response cannot reopen the panel after the mode changed", async () => {
  const areas = fixture();
  const update = idsPanel(async () => ({}), areas, assert.fail);
  const old = update(true);
  await update(false);
  await old;
  assert.equal(areas.root.hidden, true);
  assert.equal(areas.cards.children.length, 0);
});
