import { test } from "node:test";
import assert from "node:assert/strict";
import { capturePolicy, bypassReading, sampleURL, tlsSample, flowSample, fraction } from "../modules/ids-visibility.js";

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

const now = Date.parse("2026-12-17T00:00Z");
const record = (up, down, app_proto, age = 0) => ({
  type: "flow", time: new Date(now - age).toISOString(),
  event: { app_proto, dest_port: 443, flow: { pkts_toserver: up, pkts_toclient: down } },
});

test("flow visibility uses the existing EVE window and excludes unrelated records", () => {
  const q = new URL(sampleURL("flow", now), "https://localhost").searchParams;
  assert.equal(q.get("limit"), "500");
  assert.equal(q.get("type"), "flow");
  assert.equal(Date.parse(q.get("since")), now - 86400000);
  const events = [record(2, 0, "tls", 86400000), record(0, 9, "QUIC"), record(9, 3, "http"),
    record(1, 0, "tls", 86400001), record(1, 0, "quic", -1), null, { ...record(1, 1, "tls"), type: "alert" }];
  assert.deepEqual(flowSample({ events }, now), { total: 3, known: 3, oneWay: 2, tls: 1, quic: 1, bytes: 0, encryptedBytes: 0, measured: 0 });
});

test("missing counters are not one way and port 443 alone does not establish encryption", () => {
  const events = [record(1, undefined, "tls"), record(0, 0), record(-1, 2), record("0", 2), record(1, 1)];
  assert.deepEqual(flowSample({ events }, now), { total: 5, known: 1, oneWay: 0, tls: 1, quic: 0, bytes: 0, encryptedBytes: 0, measured: 0 });
  assert.equal(fraction(0, 0), "No data");
  assert.match(fraction(0, 1), /^0 \/ 1/);
});

test("disabled logging, missing file and no recorded flows stay distinct", () => {
  assert.ok(flowSample(null, now).error);
  assert.notEqual(flowSample({ available: false }, now).error, flowSample({ file_present: false }, now).error);
  assert.equal(flowSample({ events: [] }, now).total, 0);
});

function sized(app, sent, received, age) {
  const row = record(1, 1, app, age);
  Object.assign(row.event.flow, { bytes_toserver: sent, bytes_toclient: received });
  return row;
}

test("TLS and QUIC volume uses both directions and the same window as the record share", () => {
  const events = [sized("TLS", 60, 10), sized("quic", 0, 20), sized("http", 5, 5),
    sized("tls", 600, 0, 86400001), sized("http", 0, 0), sized("tls", 90, undefined),
    sized("tls", 1, -1), sized("http", "100", 0)];
  const s = flowSample({ events }, now);
  assert.equal(s.total, 7);
  assert.equal(s.measured, 4);
  assert.equal(s.encryptedBytes, 90);
  assert.equal(s.bytes, 100);
});

test("zero bytes and unsafe totals have no reported share", () => {
  for (const events of [[sized("tls", 0, 0)], [sized("http", Number.MAX_SAFE_INTEGER, 0), sized("tls", 0, 1)]]) {
    const s = flowSample({ events }, now);
    assert.equal(fraction(s.encryptedBytes, s.bytes), "No data");
  }
});

test("SNI counts TLS events with a name without retaining names or assuming one event per flow", () => {
  const q = new URL(sampleURL("tls", now), "https://localhost").searchParams;
  assert.equal(q.get("type"), "tls");
  assert.equal(q.get("limit"), "500");
  assert.equal(Date.parse(q.get("since")), now - 86400000);
  const event = (tls, age = 0) => ({ type: "tls", time: new Date(now - age).toISOString(), event: { tls } });
  const named = { sni: "example.com" };
  const events = [event(named), event(named, 86400000), event({}), event({ sni: " " }), event({ sni: 1 }),
    event(named, -1), event(named, 86400001), event(null), event([]), null, { ...event(named), type: "flow" }];
  assert.deepEqual(tlsSample({ events }, now), { total: 5, named: 2 });
});

test("TLS distinguishes disabled, missing, empty and unnamed samples", () => {
  assert.notEqual(tlsSample({ available: false }, now).error, tlsSample({ file_present: false }, now).error);
  assert.ok(tlsSample(undefined, now).error);
  assert.deepEqual(tlsSample({ events: [] }, now), { total: 0, named: 0 });
  const events = [{ type: "tls", time: new Date(now).toISOString(), event: { tls: {} } }];
  assert.deepEqual(tlsSample({ events }, now), { total: 1, named: 0 });
});
