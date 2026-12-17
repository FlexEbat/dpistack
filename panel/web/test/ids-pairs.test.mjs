import test from "node:test";
import assert from "node:assert/strict";
import { homePairs } from "../modules/ids-pairs.js";

test("auto matches the installer and counts a conversation once", () => {
  const a = "10.1.2.3", b = "172.31.255.9", c = "192.168.3.4";
  assert.equal(homePairs("auto", [[a,b], [b,a], [a,b], [b,c], [c,a], [a,a]]), 3);
  assert.equal(homePairs("auto", [[a,"172.32.0.1"], [a,"172.15.0.1"], [a,"192.169.0.1"]]), 0);
});

test("explicit networks handle host prefixes and equivalent IPv6 spellings", () => {
  const flows = [["2001:db8::1","fd00::a"], ["fd00::a","2001:0db8:0::1"], ["10.0.0.1","192.0.2.1"]];
  assert.equal(homePairs("2001:db8::/32, fd00::a/128,10.0.0.1/32,192.0.2.1", flows), 2);
  assert.equal(homePairs("0.0.0.0/0", flows), 1);
  assert.equal(homePairs("::/0", flows), 1);
});

test("unknown policy or no usable host pair is distinct from outside traffic", () => {
  for (const home of [null, "", {}, "10.0.0.1/33", "::/129", "auto,", "bad"]) {
    assert.equal(homePairs(home, [["10.0.0.1","10.0.0.2"]]), null);
  }
  assert.equal(homePairs("auto", []), null);
  for (const dst of ["10.0.0.1", undefined, "0.0.0.0", "224.0.0.1", "255.255.255.255", "10.0.1.256", "::1"]) {
    assert.equal(homePairs("auto", [["10.0.0.1",dst]]), null);
  }
  assert.equal(homePairs("::/0", [["fd00::1","ff02::1"], ["::","::1"], ["::1",":::"]]), null);
});
