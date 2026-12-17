import { test } from "node:test";
import assert from "node:assert/strict";
import { alertURL, recentAlerts, rankings, renderRankings } from "../modules/ids-alerts.js";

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

test("each alert contributes once per rule and once per distinct endpoint", () => {
  const { rules, hosts } = rankings([
    { sid: 42, signature: "new", src: "192.0.2.1", dst: "192.0.2.1" },
    { sid: 7, signature: "other", dst: "2001:db8::1" },
    { sid: 42, signature: "old", src: "2001:db8::1", dst: "192.0.2.1" },
    { sid: 0, src: "invalid address", dst: "" },
  ]);
  assert.deepEqual(rules, [{ key: 42, description: "new", count: 2 }, { key: 7, description: "other", count: 1 }]);
  assert.deepEqual(hosts.map((h) => [h.key, h.count]), [["192.0.2.1", 2], ["2001:db8::1", 2]]);
});

test("top five is bounded after counting, with recent ties first", () => {
  const rows = Array.from({ length: 10 }, (_, n) => ({ sid: n + 1, src: "192.0.2." + (n + 1) }));
  const counts = rankings([...rows, rows.at(-1)]);
  assert.deepEqual(counts.rules.map((r) => r.key), [10, 1, 2, 3, 4]);
  assert.equal(counts.hosts.length, 5);
  assert.equal(counts.hosts[0].key, "192.0.2.10");
});

test("a missing or empty sample removes stale pivot buttons", () => {
  for (const summary of [null, { error: "offline" }, { alerts: [] }]) {
    const area = { children: ["old"], replaceChildren(...nodes) { this.children = nodes; } };
    renderRankings(area, summary);
    assert.ok(area.hidden);
    assert.deepEqual(area.children, []);
  }
});
