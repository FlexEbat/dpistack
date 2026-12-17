import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { nextSid, fill, requirement, insertion, SID_MIN, SID_MAX } from "../modules/rule-templates.js";
import { parseRule, buildRule, explain, revisionChanges } from "../modules/rule-model.js";

const dir = new URL("../rules/templates/", import.meta.url);
const templates = readdirSync(dir).filter((n) => n.endsWith(".json")).map((n) => JSON.parse(readFileSync(new URL(n, dir))));
const ru = JSON.parse(readFileSync(new URL("../i18n/ru.json", import.meta.url))).strings;
const ready = { version: "8.0.8 RELEASE", mode: "ips", ndpi_plugin: "loaded", ja3: true, suricata_geoip: "active" };

test("the library has unique translated templates, complete fields and explicit dependencies", () => {
  assert.ok(templates.length >= 20);
  assert.equal(new Set(templates.map((item) => item.id)).size, templates.length);
  for (const item of templates) {
    assert.ok(ru[item.group] && ru[item.title], item.title);
    const line = fill(item, 9001000);
    assert.match(line, /^(alert|drop|pass) \w+ .+ \(msg:"[^"]+";.*sid:9001000; rev:1;\)$/, item.id);
    assert.ok(!line.includes("$" + "{"));
    assert.equal(requirement(item, ready), "");
    assert.equal(!!requirement(item, {}), !!item.needs || item.mode === "ips");
    assert.ok(fill(item, 9001001, true).includes(":9001001}"));
  }
});

test("allocation avoids duplicates and reuses holes even with the highest SID present", () => {
  assert.equal(nextSid(""), 9001000);
  assert.equal(nextSid(["sid:9001000;", "sid:9001002;", "sid:" + SID_MIN + ";", "sid:" + SID_MAX + ";"].join(" ")), 9001001);
  assert.equal(nextSid("alert tcp any any -> any any (sid:2000123;)"), 9001000);
});

test("insert uses the current line without cutting a rule in half", () => {
  const file = "one\n  \ntwo\nthree";
  for (const [pos, expected] of [[4, "one\nnew\ntwo\nthree"], [8, "one\n  \ntwo\nnew\nthree"], [7, "one\n  \nnew\ntwo\nthree"]]) {
    const { from, to, text } = insertion(file, pos, "new");
    assert.equal(file.slice(0, from) + text + file.slice(to), expected);
  }
  const dns = fill(templates.find((t) => t.id === "dns-domain"), 9001001, true);
  assert.equal(dns.split("{1:example.org}").length, 3);
});

test("the form preserves simple matches, quoted delimiters and directions", () => {
  const line = fill(templates[0], 9001000);
  const fields = parseRule(line);
  assert.equal(buildRule(fields), line);
  assert.match(explain(line), /dns.query ends with “example.org” ignoring case/);
  fields.direction = "<>";
  fields.message = 'note; say "test"';
  fields.matches.push({ value: "next", buffer: "", nocase: false, endswith: false });
  const changed = buildRule(fields);
  assert.equal(parseRule(changed).message, fields.message);
  assert.equal(buildRule(parseRule(changed)), changed);
  assert.match(explain(changed), /between/);
  fields.src = "any any (";
  assert.equal(buildRule(fields), null);
});

test("unsupported options and invalid rules are never silently simplified", () => {
  for (const line of ["bad", "# commented", fill(templates.find((t) => t.id === "syn-burst"), 9001001),
    fill(templates[0], 9001000).replace("nocase;", "pcre:\"/text/\";")]) {
    assert.equal(parseRule(line), null);
    assert.match(explain(line), /Cannot explain/);
  }
});

test("revision advances once relative to the saved SID and respects manual increments", () => {
  const a = fill(templates[0], 9001000);
  const b = a.replace("example.org", "example.net");
  const [change] = revisionChanges(a, b);
  assert.equal(b.slice(0, change.from) + change.insert + b.slice(change.to), b.replace("rev:1", "rev:2"));
  for (const v of [a, "# " + b, b.replace("rev:1", "rev:2"), b.replace("9001000", "9001001")]) {
    assert.deepEqual(revisionChanges(a, v), []);
  }
});
