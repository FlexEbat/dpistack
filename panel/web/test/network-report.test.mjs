import test from "node:test";
import assert from "node:assert/strict";
import { connections, overview } from "../modules/network-report.js";

test("the map limits only its drawing to the forty busiest pairs", () => {
  const pairs = Array.from({length: 50}, (_, Bytes) => ({ Bytes }));
  const shown = connections(pairs);
  assert.equal(shown.length, 40);
  assert.equal(shown[0].Bytes, 49);
  assert.equal(shown.at(-1).Bytes, 10);
  assert.equal(pairs[0].Bytes, 0);
});

test("shared external peers and countries count once", () => {
  const now = Date.now();
  const a = {First: new Date(now).toISOString(), Last: new Date(now).toISOString(), Peers: {remote: {Country:"DE"}}};
  const b = {...a,First:"2001-01-01",Peers:{...a.Peers,local:{}}};
  assert.deepEqual(overview({local:a,second:b}, now), [2,2,1,1,1]);
});
