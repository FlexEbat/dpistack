import test from "node:test";
import assert from "node:assert/strict";
import { packetReference } from "../modules/traffic.js";
import { localProblem } from "../modules/settings-model.js";

test("packet references keep the exact ID and send no endpoint overrides", () => {
  const ID = "18446744073709551615", Time = "2026-10-01T10:00:00.123456Z";
  assert.deepEqual(packetReference({ID, Time, Proto:"TCP", Src:"192.0.2.1"}), {flow_id:ID, time:Time});
  assert.equal(packetReference({ID, Time, Proto:"ICMP"}), null);
  assert.equal(packetReference({ID:"", Time, Proto:"UDP"}), null);
});

test("capture file limits distinguish decimal and binary units", () => {
  const key = {key:"PCAP_RING_SIZE", type:"size"};
  for (const size of ["4 MiB", "1GiB"]) assert.ok(!localProblem(key, size));
  for (const size of ["4 MB", "2GiB"]) assert.ok(localProblem(key, size));
});
