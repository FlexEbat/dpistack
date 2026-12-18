import test from "node:test";
import assert from "node:assert/strict";
import { catalogue, expectation, recentChecks } from "../modules/tests.js";

test("the catalogue marks live probes and the optional replay",()=>{
  const entries=config=>new Map(catalogue(config).flatMap(([,items])=>items.map(([id,,,live])=>[id,Boolean(live)])));
  const all=entries({live:false});
  for (const id of ["dns","http","https","icmp","known"]) assert.equal(all.get(id),true);
  assert.equal(all.get("bittorrent"),false);
  assert.equal(entries({live:true}).get("bittorrent"),true);
  assert.equal(all.get("ips"),false);
});
test("suggest the EVE field for each check type",()=>{
  assert.deepEqual(expectation("http","https://example.org/path"),["tls","sni","example.org"]);
  assert.deepEqual(expectation("http","http://example.org"),["http","hostname","example.org"]);
  assert.deepEqual(expectation("dns","example.org"),["dns","rrname","example.org"]);
});
test("the trend shows the latest ten results for only this check in time order",()=>{
  const log=Array.from({length:24},(_,i)=>({name:i%2?"dns":"http",i}));
  assert.deepEqual(recentChecks(log,"dns").map(r=>r.i),[19,17,15,13,11,9,7,5,3,1]);
});
