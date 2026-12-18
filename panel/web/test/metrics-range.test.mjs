import test from "node:test";
import assert from "node:assert/strict";
import { parseHours } from "../modules/metrics.js";

test("an own period is a whole number of hours from 1 to 24", () => {
  for (const [text, want] of [["12", 12], [" 3 ", 3], ["12h", 12], ["24H", 24], ["1", 1], ["07", 7]]) {
    assert.equal(parseHours(text), want, text);
  }
  for (const bad of ["", "0", "25", "1.5", "-3", "abc", "100", "1d", null, undefined]) {
    assert.equal(parseHours(bad), null, String(bad));
  }
});

import { labelsFor, verdict, layout } from "../modules/metrics.js";

test("metric thresholds keep gaps distinct from zero and use the worst reading", () => {
  assert.deepEqual(verdict([["kernel", null]]), ["na", "No data"]);
  assert.equal(verdict([["kernel", 0]])[0], "ok");
  assert.equal(verdict([["kernel", 0.1]])[0], "warn");
  assert.equal(verdict([["disk", 0.04]])[0], "crit");
  assert.equal(verdict([["memory", 85], ["core", 96]])[0], "crit");
});

test("traffic ranks labels across the selected period, cores sort numerically", () => {
  const d = { "app:a": { values: [null, 10] }, "app:b": { values: [12, 1] }, "core:10": {}, "core:2": {} };
  assert.deepEqual(labelsFor(d, "app"), [":b", ":a"]);
  assert.deepEqual(labelsFor(d, "core"), [":2", ":10"]);
});

test("Host stays open, temperature is conditional and only user toggles save", () => {
  const createElement = (tag) => ({
    tag, dataset: {}, children: [], isConnected: true, setAttribute() {},
    append(...nodes) { this.children.push(...nodes); },
  });
  const doc = globalThis.document;
  globalThis.document = { createElement };
  try {
    const saved = [];
    const prefs = { metrics: { metrics_traffic: "0" }, save: (...args) => saved.push(args) };
    const groups = layout({ series: {} }, prefs);
    assert.deepEqual(groups.map((g) => g.tag), ["section", "details", "details", "details", "details"]);
    assert.deepEqual(groups.slice(1).map((g) => g.open), [true, true, false, true]);
    const traffic = groups[3];
    traffic.ontoggle();
    traffic.open = true;
    traffic.ontoggle();
    assert.deepEqual(saved, [["metrics_traffic", "1"]]);
    const hot = layout({ series: {}, groups: { host: { "temperature:zone0": { values: [null] } } } }, prefs);
    assert.equal(hot[0].children[1].children.length, groups[0].children[1].children.length + 1);
  } finally {
    globalThis.document = doc;
  }
});
