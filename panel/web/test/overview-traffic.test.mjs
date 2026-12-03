import { test } from "node:test";
import assert from "node:assert/strict";
import { timeline, bucketOf, ranking, talkers } from "../modules/overview-traffic.js";
import { stackLayers } from "../modules/charts.js";

const flow = (time, src, dst, app, sent, received) => ({ time, src, dst, app, sent, received });
const T = (min) => `2026-11-17T09:${String(min).padStart(2, "0")}:00Z`;
const rows = [
  flow(T(0), "10.0.0.5", "93.1.1.1", "tls", 100, 900),
  flow(T(10), "10.0.0.5", "93.1.1.1", "tls", 100, 900),
  flow(T(30), "10.0.0.7", "198.51.100.20", "bittorrent", 500, 500),
  flow(T(59), "10.0.0.5", "8.8.8.8", "dns", 10, 10),
];

test("timeline splits bytes by application into equal buckets", () => {
  const line = timeline(rows, { buckets: 6 });
  assert.deepEqual(line.names, ["tls", "bittorrent", "dns"]);
  assert.equal(line.starts.length, 6);
  const total = line.values.flat().reduce((a, b) => a + b, 0);
  assert.equal(total, 3020, "no byte is lost or counted twice");
  assert.equal(line.values[0][0], 1000, "the first flow sits in the first bucket");
  assert.equal(line.values[2][5], 20, "the last flow sits in the last bucket");
});

test("the smaller applications are summed as Other", () => {
  const many = Array.from({ length: 8 }, (_, i) => flow(T(i), "10.0.0.5", "1.1.1.1", "app" + i, 100 * (8 - i), 0));
  const line = timeline(many, { buckets: 4 });
  assert.equal(line.names.length, 6);
  assert.equal(line.names[5], "Other");
});

test("no timed flow means no timeline, and a single instant still gets a window", () => {
  assert.equal(timeline([flow("", "a", "b", "tls", 1, 1)]), null);
  const one = timeline([flow(T(5), "10.0.0.5", "1.1.1.1", "tls", 10, 10)], { buckets: 4 });
  assert.ok(one.to - one.from >= 60000);
  assert.equal(bucketOf(one, Date.parse(T(5))), 3);
  assert.equal(bucketOf(one, Date.parse(T(5)) + 120000), -1);
});

test("ranking gives shares that add up, and talkers compare to the busiest", () => {
  const r = ranking(rows);
  assert.equal(r[0].app, "tls");
  assert.ok(Math.abs(r.reduce((s, a) => s + a.share, 0) - 1) < 1e-9);
  const t = talkers(rows);
  assert.equal(t[0].ip, "10.0.0.5");
  assert.equal(t[0].share, 1);
  assert.ok(t[1].share < 1);
});

test("stackLayers stacks: each layer sits on the one below and an empty layer draws nothing", () => {
  const g = stackLayers([[1, 2], [1, 2], [0, 0]], { w: 100, h: 100, pad: { t: 0, r: 0, b: 0, l: 0 }, max: 4 });
  assert.equal(g.layers.length, 3);
  assert.equal(g.layers[2], "");
  assert.deepEqual(g.totals, [2, 4]);
  assert.equal(g.y(4), 0);
});

import { warningLink } from "../modules/overview.js";

test("every kind of warning has a way out, an unknown one has none", () => {
  assert.equal(warningLink("rules has failed.").href, "#components");
  assert.equal(warningLink("watch is stopped but set to start on boot.").label, "Why?");
  assert.equal(warningLink("Suricata is running but no interface is set to be captured.").label, "Set up capture");
  assert.equal(warningLink("12 packets were dropped on the capture interfaces since boot.").href, "#network");
  assert.equal(warningLink("The disk / is more than 90 % full.").href, "#settings");
  assert.equal(warningLink("something new"), null);
});

import { whenText } from "../modules/ips.js";

test("whenText reads the time of a Suricata log and leaves other text alone", () => {
  assert.match(whenText("2026-12-02T08:41:12+0000"), /^02\/12\/2026/);
  assert.equal(whenText("not a time"), "not a time");
  assert.equal(whenText(undefined), "");
});
