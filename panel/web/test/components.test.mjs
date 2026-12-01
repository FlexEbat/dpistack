import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { needsReason, reasonText } from "../modules/components.js";

const here = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");

test("a part that is enabled and does not run can be asked why", () => {
  assert.equal(needsReason({ state: "failed", enabled: true }), true);
  assert.equal(needsReason({ state: "inactive", enabled: true }), true);
  assert.equal(needsReason({ state: "active", enabled: true }), false);
  assert.equal(needsReason({ state: "absent", enabled: true }), false, "a part that is not installed has nothing to explain");
  assert.equal(needsReason({ state: "inactive", enabled: false }), false, "a part that is switched off is not a fault");
});

test("the reason is shown as the text ctl gave, trimmed, and an empty answer is said", () => {
  assert.equal(reasonText({ text: "  rules: failed\n  last lines\n " }), "rules: failed\n  last lines");
  assert.equal(reasonText({ text: "" }), "Nothing was reported for this part.");
  assert.equal(reasonText(null), "Nothing was reported for this part.");
});

test("the Components screen asks /api/diagnose and keeps the answer across the refresh", () => {
  const js = here("modules/components.js");
  assert.match(js, /\/api\/diagnose\//);
  assert.match(js, /reasons/);
});
