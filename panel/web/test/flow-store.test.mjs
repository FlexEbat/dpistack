import test from "node:test";
import assert from "node:assert/strict";
import { dateBounds, quantity } from "../modules/flow-store.js";

test("local calendar selection includes the entire last day", () => {
  const p = dateBounds("2026-03-08", "2026-03-08");
  assert.equal(p.get("from"), new Date(2026, 2, 8).toISOString());
  assert.equal(p.get("to"), new Date(2026, 2, 9).toISOString());
  assert.equal(dateBounds("", "").toString(), "");
});

test("settings convert decimal and binary sizes and durations exactly", () => {
  assert.equal(quantity("size", "10 GB"), 10000000000n);
  assert.equal(quantity("size", "500 MiB"), 524288000n);
  assert.equal(quantity("duration", "6 weeks"), 1008n);
  assert.equal(quantity("duration", "30d"), 720n);
  for (const bad of ["0d", "1.5h", "3", "2 months", "2562048h"]) assert.equal(quantity("duration", bad), null);
  for (const bad of ["-1MB", "100", "3 KB", "8388608TiB"]) assert.equal(quantity("size", bad), null);
});
