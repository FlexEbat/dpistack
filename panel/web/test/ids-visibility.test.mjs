import { test } from "node:test";
import assert from "node:assert/strict";
import { capturePolicy, bypassReading } from "../modules/ids-visibility.js";

const settings = (obj) => ({ keys: Object.entries(obj).map(([key, value]) => ({ key, value })) });
test("an absent filter and a deliberately empty filter are different", () => {
  assert.equal(capturePolicy(null).filter, null);
  assert.equal(capturePolicy(settings({ BPF_FILTER: "" })).filter, "");
  const cfg = settings({ BPF_FILTER: "not port 22", EVE_FILE: "yes", EVE_TYPES: "flow,tls", NIC_OFFLOADS_OFF: "no" });
  assert.deepEqual(capturePolicy(cfg), { filter: "not port 22", fileOff: false, types: ["flow", "tls"], offloads: "no" });
  cfg.keys[0].secret = true;
  assert.equal(capturePolicy(cfg).filter, null);
});

test("disabled logging never advertises configured events as recorded", () => {
  const policy = capturePolicy(settings({ EVE_FILE: "no", EVE_TYPES: "alert,stats" }));
  assert.equal(policy.fileOff, true);
  assert.equal(policy.types, null);
});

test("bypass uses the last timestamped scalar counter, including a real zero", () => {
  const time = "2026-12-17T00:00:00Z";
  const response = (bypassed) => ({ available: true, events: [{ time, event: { stats: { flow: { bypassed } } } }] });
  for (const count of [0, 27]) assert.deepEqual(bypassReading(response(count)), { time, count });
  for (const count of [null, -1, "7", {}, undefined]) assert.equal(bypassReading(response(count)), null);
  assert.equal(bypassReading({ ...response(9), file_present: false }), null);
  assert.equal(bypassReading(null), null);
});
