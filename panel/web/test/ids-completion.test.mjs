import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { reviewEvents, review, describe } from "../modules/ids-review.js";
import { categories } from "../modules/ids-coverage.js";
import { portHistory } from "../modules/ids-quality.js";
import { decoderReadings, dnsHints } from "../modules/ids-checks.js";
import { preset } from "../modules/ids-presets.js";

const now = Date.parse("2026-12-17T00:00:00Z");
const day = 86400000;
function alert(sid, flow_id, age = 0) {
  return { type: "alert", time: new Date(now - age).toISOString(),
    event: { flow_id, src_ip: "10.0.0.1", alert: { signature_id: sid, action: "allowed" } } };
}

test("seven day review uses current actions and distinct flow IDs across rules", () => {
  const events = reviewEvents({ events: [alert(1, 21), alert(1, 21), alert(2, 21, 7 * day),
    alert(1, 2 ** 54), alert(3, 10), alert(4, 20), alert(5, 6), alert(1, 10, 7 * day + 1), alert(1, 2, -1)] }, now);
  const rules = new Map([1, 2, 3, 4].map((sid) => [sid, { sid, action: sid === 4 ? "alert" : "drop", enabled: sid !== 3 }]));
  const { all, rows, unresolved } = review(events, rules, now);
  assert.deepEqual([all.hits, all.day, all.hosts.size, all.flows.size, all.unknown, unresolved], [4, 3, 1, 1, 1, 1]);
  assert.deepEqual(rows.map((r) => r.sid), [1, 2]);
  assert.equal(reviewEvents({ available: false, events: [] }, now), null);
});

test("one lookup per unique SID, batches of 20, legacy responses stay unknown, cancellation stops batches", async () => {
  const events = Array.from({ length: 42 }, (_, i) => alert(i % 41 + 1, i));
  const calls = [];
  const api = async (path) => {
    const ids = path.split("=")[1].split(",").map(Number);
    calls.push(ids.length);
    return { rules: ids.map((sid) => ({ sid, enabled: true, action: sid > 1 ? "drop" : undefined })) };
  };
  assert.equal((await describe(api, events, () => true)).size, 40);
  assert.deepEqual(calls, [20, 20, 1]);
  calls.length = 0;
  await describe(api, events, () => !calls.length);
  assert.deepEqual(calls, [20]);
});

test("category coverage requires consistent classified counts", () => {
  const row = { name: "test", count: 2, enabled: 0, disabled: 2 };
  assert.deepEqual(categories({ classes: [row, { name: "legacy" }, { ...row, count: 1 }] }), [row]);
});

test("only capture ports appear and packet and drop history preserve separate gaps", () => {
  const end = now / 1000;
  const data = { times: [end - 600, end - 570, end, end + 1],
    interfaces: [{ name: "eth0", pps: [10, 20, null, 2], drops: [0, null, 3, 4] }, { name: "other" }] };
  const rows = portHistory(data, [{ name: "eth0", capture: true }], now);
  assert.equal(rows.length, 1);
  assert.deepEqual(rows[0].series.pps.values.slice(-3), [15, null, null]);
  assert.deepEqual(rows[0].series.drops.values.slice(-3), [0, null, 3]);
});

test("decoder readings distinguish missing, zero, invalid and nonzero", () => {
  const stats = { decoder: { vlan: 0, gre: 5, invalid: -1 }, tcp: { reassembly_gap: 2 }, flow: { memcap: 7 } };
  const data = { available: true, events: [{ time: new Date(now).toISOString(), event: { stats } }] };
  const s = decoderReadings(data);
  assert.deepEqual([s.vlan, s.gre, s.invalid, s.erspan, s.gaps, s.flows], [0, 5, null, null, 2, 7]);
  assert.deepEqual(decoderReadings({ ...data, available: false }), {});
});

test("port clues do not classify normal HTTPS as DNS", () => {
  const rows = [["TCP", 443, "tls"], ["UDP", 853, "quic"], ["TCP", 853, "tls"], ["TCP", 443, "doh2"]];
  const events = rows.map(([proto, dest_port, app_proto]) => ({ type: "flow", time: new Date(now).toISOString(), event: { flow: {}, proto, dest_port, app_proto } }));
  assert.deepEqual(dnsHints({ events, available: true }, now), { dot: 1, doq: 1, doh: 1 });
  assert.deepEqual(dnsHints({ events: [], available: true }, now), {});
});

test("full preset follows installer groups and types and never lowers larger buffers or changes bypass", () => {
  const keys = Object.entries({ SURICATA_MODE: "ids", SURICATA_RUNTIME: "native", EVE_TYPES: "drop,tls", RULES_GROUPS: "custom",
    RULES_SOURCES: "et/open", CAPTURE_RING_SIZE: "16384", STREAM_MEMCAP: "2gb", FLOW_MEMCAP: "128mb" }).map(([key, value]) => ({ key, value }));
  const full = preset("full", keys);
  const source = readFileSync(new URL("../../../lib/config.sh", import.meta.url), "utf8");
  for (const key of ["EVE_TYPES", "RULES_GROUPS"]) {
    const list = source.split("[" + key + "]='")[1].split("'")[0];
    for (const item of list.split(",")) assert.ok(full[key].split(",").includes(item));
  }
  assert.ok(full.RULES_GROUPS.startsWith("custom,"));
  assert.ok(full.EVE_TYPES.startsWith("drop,tls,"));
  assert.equal(full.FLOW_MEMCAP, "256mb");
  for (const k of ["CAPTURE_RING_SIZE", "STREAM_MEMCAP", "NIC_OFFLOADS_OFF", "BPF_FILTER"]) assert.ok(!(k in full));
  assert.deepEqual(preset("light", keys), { EVE_TYPES: "alert,flow,dns,tls,http,stats" });
  assert.deepEqual(preset("offloads", keys), { NIC_OFFLOADS_OFF: "yes" });
  keys[0].value = "ips";
  assert.deepEqual(preset("full", keys), {});
});

test("visibility requires a complete interval, and rate comparisons require every capture port", async () => {
  const { visibilityScore, rateGap } = await import("../modules/ids-checks.js");
  const row = (n) => ({ time: new Date(now + n).toISOString(), event: { stats: {
    capture: { kernel_packets: n, kernel_drops: 0 }, decoder: { invalid: 0 },
    flow: { memcap: 0 }, tcp: { reassembly_gap: n, ssn_memcap_drop: 0, segment_memcap_drop: 0 },
  } } });
  const res = { available: true, events: [row(100), row(1)] };
  assert.equal(visibilityScore(res), 83);
  delete res.events[0].event.stats.flow;
  assert.equal(visibilityScore(res), null);
  assert.equal(rateGap([{ pps: 60 }, { pps: 40 }], 80), 0.2);
  assert.equal(rateGap([{ pps: 60 }, { pps: null }], 20), null);
  assert.equal(rateGap([{ pps: 10 }], 20), null);
});
