import test from "node:test";
import assert from "node:assert/strict";
import { logLevel } from "../modules/logs.js";

test("a log line reads as an error, a warning or plain", () => {
  assert.equal(logLevel("2/12/2026 -- 08:14:41 - <Error> - [ERRCODE: SC_ERR_PCAP_DISPATCH(20)] - not up"), "err");
  assert.equal(logLevel("rules update failed with status 1"), "err");
  assert.equal(logLevel("level=ERROR msg=x"), "err");
  assert.equal(logLevel("08:14:42 - <Warning> - the option is deprecated"), "warn");
  assert.equal(logLevel("WARN something"), "warn");
  assert.equal(logLevel("08:00:01 - <Info> - CPUs/cores online: 4"), "");
  assert.equal(logLevel("1 rule files processed. 48212 rules successfully loaded, 0 rules failed, 0 rules skipped"), "");
  assert.equal(logLevel("3 rules failed to load"), "err");
  assert.equal(logLevel(""), "");
});
