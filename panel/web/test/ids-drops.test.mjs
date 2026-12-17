import test from "node:test";
import assert from "node:assert/strict";
import { dropInterval, hourLoss } from "../modules/ids-drops.js";

const start = Date.parse("2026-12-01T10:00:00Z");
const end = start + 30000;
function row(packets, drops, uptime = 60, time = end) {
  return { time: new Date(time).toISOString(), event: { stats: {
    uptime, capture: { kernel_packets: packets, kernel_drops: drops },
  } } };
}
const previous = row(100, 1, 30, start);
const sample = (...events) => ({ available: true, events });

test("the last two events give interval counts including a real zero", () => {
  for (const drops of [0, 25]) {
    assert.deepEqual(dropInterval(sample(row(1100, 1 + drops), previous)), { start, end, drops, packets: 1000 });
  }
});

test("resets, idle intervals and incomplete readings give no percentage", () => {
  for (const latest of [row(100, 1), row(90, 2), row(120, 0), row(120, 2, 5),
    row(120, 1, 60, start), row(120, null), row("120", 2), row(2 ** 54, 2), {}]) {
    assert.equal(dropInterval(sample(latest, previous)), null);
  }
  for (const data of [null, sample(previous), { ...sample(row(200, 1), previous), available: false },
    { ...sample(row(200, 1), previous), file_present: false }]) assert.equal(dropInterval(data), null);
});

function metrics(packets, drops) {
  return { series: { pps: { available: true, values: packets }, drops: { available: true, values: drops } } };
}

test("hourly estimate weights rates by traffic and ignores gaps on either side", () => {
  assert.deepEqual(hourLoss(metrics([100, 900, null, 50], [10, 0, 10, null])), { share: 0.01, matched: 2, total: 4 });
  assert.deepEqual(hourLoss(metrics([100], [0])), { share: 0, matched: 1, total: 1 });
  const disabled = metrics([100], [1]);
  disabled.series.drops.available = false;
  for (const data of [disabled, null, metrics([0], [0]), metrics([1], []), metrics([1], [null])]) {
    assert.equal(hourLoss(data), null);
  }
});
