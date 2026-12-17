import { test } from "node:test";
import assert from "node:assert/strict";
import { portRates } from "../modules/ids-quality.js";
import { labelsOf } from "../modules/metrics.js";

const port = (name, rx_packets, rx_dropped) => ({ name, capture: true, rx_packets, rx_dropped });
test("capture ports use elapsed seconds and match by name across reordered readings", () => {
  const first = portRates([port("a", 100, 4), port("b", 75, 0)], undefined, 1000);
  assert.equal(first.rows[0].pps, null);
  const next = portRates([port("b", 75, 0), port("a", 120, 5), { ...port("c", 1, 0), capture: false }], first, 5000);
  assert.deepEqual(next.rows, [
    { name: "b", received: 75, dropped: 0, pps: 0, drops: 0 },
    { name: "a", received: 120, dropped: 5, pps: 5, drops: 0.25 },
  ]);
});

test("resets, disappearing ports, missing counters and long pauses leave gaps", () => {
  const first = portRates([port("a", 80, 2)], undefined, 0);
  for (const [current, time] of [[port("a", 0, 0), 2000], [port("b", 100, 3), 2000], [port("a"), 2000], [port("a", 100, 3), 0], [port("a", 100, 3), 100000]]) {
    const [row] = portRates([current], first, time).rows;
    assert.equal(row.pps, null);
    assert.equal(row.drops, null);
  }
  assert.equal(portRates([], first, 1000).counters.size, 0);
});

test("the 24 hour chart accepts Unix seconds from the metrics API and retains ISO support", () => {
  const start = 1796000000;
  const labels = labelsOf(180, { start, step: 480 });
  assert.equal(labels.length, 180);
  assert.notEqual(labels[0], labels[1]);
  assert.deepEqual(labels, labelsOf(180, { start: new Date(start * 1000).toISOString(), step: 480 }));
});
