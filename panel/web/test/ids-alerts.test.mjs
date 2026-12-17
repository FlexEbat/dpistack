import { test } from "node:test";
import assert from "node:assert/strict";
import { alertURL, recentAlerts } from "../modules/ids-alerts.js";

const now = Date.parse("2026-12-17T01:00Z");
const day = 86400000;
function row(severity, age = 0) {
  return { type: "alert", time: new Date(now - age).toISOString(), event: { alert: { severity } } };
}

test("the IDS reader requests a rolling day within the EVE limit", () => {
  const q = new URL(alertURL(now), "https://localhost").searchParams;
  assert.equal(q.get("type"), "alert");
  assert.equal(q.get("limit"), "500");
  assert.equal(Date.parse(q.get("since")), now - day);
});

test("severity counts exclude future, invalid, old and unrelated records", () => {
  const events = [row(1, day), row(2), row(3), row(5), row(null), row(1, day + 1), row(3, -1), null,
    { ...row(1), time: "unknown" }, { ...row(2), type: "flow" }, { ...row(1), event: {} }];
  const summary = recentAlerts({ events }, now);
  assert.deepEqual(summary.counts, { high: 1, medium: 1, low: 1, unknown: 2 });
  assert.equal(summary.alerts.length, 5);
  assert.equal(summary.limited, false);
});

test("an empty period differs from unavailable events and a capped result", () => {
  for (const res of [null, {}, { available: false, events: [] }, { file_present: false, events: [] }]) {
    assert.ok(recentAlerts(res, now).error);
    assert.equal(recentAlerts(res, now).counts, undefined);
  }
  assert.equal(recentAlerts({ events: [] }, now).alerts.length, 0);
  assert.ok(recentAlerts({ events: Array(500).fill(row(1)) }, now).limited);
});
