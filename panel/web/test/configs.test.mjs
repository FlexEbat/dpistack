import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { lineDiff, diffLines, versionLabel } from "../modules/configs-model.js";

const here = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");

test("lineDiff: equal texts have no change", () => {
  const d = lineDiff("a\nb\n", "a\nb\n");
  assert.equal(d.changed, 0);
  assert.deepEqual(d.ops.map((o) => o.op), [" ", " "]);
});

test("lineDiff: a changed, an added and a removed line", () => {
  const d = lineDiff("a\nb\nc\nd\n", "a\nB\nc\nd\ne\n");
  assert.deepEqual(d.ops.map((o) => o.op + o.text), [" a", "-b", "+B", " c", " d", "+e"]);
  assert.equal(d.changed, 3);
});

test("lineDiff: an empty side, and a text without a final newline", () => {
  assert.deepEqual(lineDiff("", "x").ops.map((o) => o.op + o.text), ["+x"]);
  assert.deepEqual(lineDiff("x", "").ops.map((o) => o.op + o.text), ["-x"]);
  assert.equal(lineDiff("a\nb", "a\nb\n").changed, 0, "a final newline alone is not a change");
});

test("lineDiff: a very large pair is refused, not computed", () => {
  const big = Array.from({ length: 6000 }, (_, i) => "line " + i).join("\n");
  const other = Array.from({ length: 6000 }, (_, i) => "other " + i).join("\n");
  const d = lineDiff(big, other);
  assert.equal(d.tooLarge, true);
});

test("diffLines: only the changes with three lines of context, and a gap marker", () => {
  const a = Array.from({ length: 30 }, (_, i) => "l" + i).join("\n");
  const b = a.replace("l15", "L15");
  const out = diffLines(lineDiff(a, b));
  assert.ok(out.includes("-l15") && out.includes("+L15"));
  assert.ok(out.includes(" l12") && out.includes(" l18"));
  assert.ok(!out.includes(" l5\n") && !out.includes(" l25"));
  assert.match(out, /\.\.\./);
  assert.equal(diffLines(lineDiff("a", "a")), "", "no change, no text");
});

test("versionLabel: the time, the lines and the size in words", () => {
  const t = versionLabel({ id: "20261130T125108Z", time: "2026-11-30T12:51:08Z", size: 1536, lines: 40 });
  assert.match(t, /2026-11-30 12:51:08/);
  assert.match(t, /40 lines/);
  assert.match(t, /1\.5 KiB/);
  assert.match(versionLabel({ id: "x", time: "2026-11-30T12:51:08Z", size: 10, lines: 1 }), /1 line,/);
});

test("the Configs screen has the versions button, the list and the comparison", () => {
  const html = here("index.html");
  for (const id of ["cfg-versions", "cfg-history", "cfg-history-list", "cfg-diff"]) assert.ok(html.includes(`id="${id}"`), id);
  const js = here("modules/configs.js");
  assert.match(js, /\/history/);
  assert.match(js, /lineDiff/);
});

import { fileInfo, marksFrom } from "../modules/configs-model.js";

test("fileInfo: every known file has a mode and a sentence, an unknown one is guessed by its name", () => {
  assert.equal(fileInfo("suricata.yaml").mode, "yaml");
  assert.equal(fileInfo("local.rules").mode, "rules");
  assert.ok(fileInfo("dpistack.conf").about.length > 10);
  assert.equal(fileInfo("x.yml").mode, "yaml");
  assert.deepEqual(fileInfo("whatever"), { mode: "plain", about: "" });
});

test("marksFrom: finds the lines a checker names, once each, and nothing else", () => {
  const out = ["<Error> - [ERRCODE: SC_ERR_YAML] - failed to parse at line 12", "suricata.yaml:30:5: mapping values are not allowed", "something without a line", "again line 12"].join("\n");
  const m = marksFrom(out);
  assert.deepEqual(m.map((x) => x.line), [12, 30]);
  assert.match(m[0].message, /failed to parse/);
  assert.doesNotMatch(m[0].message, /ERRCODE/);
  assert.deepEqual(marksFrom(""), []);
  assert.deepEqual(marksFrom("all good"), []);
  assert.equal(marksFrom(Array.from({ length: 50 }, (_, i) => "line " + (i + 1) + " bad").join("\n")).length, 20);
});

// The messages below are the formats in the source of Suricata
// (conf-yaml-loader.c and detect-engine-loader.c, main branch, 2026-12-03).
test("marksFrom: a YAML parse error counts from 0 in Suricata, from 1 in the editor", () => {
  const out = "Error: conf-yaml-loader: Failed to parse configuration file at line 41: did not find expected key\n";
  const m = marksFrom(out);
  assert.equal(m.length, 1);
  assert.equal(m[0].line, 42);
  assert.equal(m[0].severity, "error");
  assert.equal(marksFrom("<Error> - [ERRCODE: SC_ERR_CONF_YAML_ERROR(242)] - Include fields cannot be a mapping: line 7")[0].line, 8);
});

test("marksFrom: rule files and the deprecated key warning are already counted from 1", () => {
  const rules = 'Error: detect: error parsing signature "alert http any any -> any any (msg:\"x\"; sid:1;" from file /etc/suricata/rules/local.rules at line 3';
  assert.equal(marksFrom(rules)[0].line, 3);
  const warn = "Warning: conf: eve-log is deprecated. Please use eve.log on line 118.";
  assert.deepEqual(marksFrom(warn).map((x) => [x.line, x.severity]), [[118, "warning"]]);
});

// Captured from Suricata 7.0.3 (Ubuntu 24.04) on 2026-12-04 with
// `suricata -T -c <file> -S <rules>`, not written by hand: a broken line 40 in
// the YAML file, and a signature without a sid on line 3 of local.rules.
const REAL_YAML_FAILURE = "Error: conf-yaml-loader: Failed to parse configuration file at line 39: did not find expected key\n\n";
const REAL_RULES_FAILURE = [
  "i: suricata: This is Suricata version 7.0.3 RELEASE running in SYSTEM mode",
  'E: detect-parse: Signature missing required value "sid".',
  'E: detect: error parsing signature "alert tcp any any -> any any (msg:\\"broken\\" sid:1000002;)" from file /tmp/sur/local.rules at line 3',
  "E: suricata: Loading signatures failed.",
].join("\n");

test("marksFrom: the real failure of a YAML file marks the line that was broken", () => {
  assert.deepEqual(marksFrom(REAL_YAML_FAILURE, "suricata.yaml").map((m) => m.line), [40]);
});

test("marksFrom: the real failure of a rule is marked in local.rules and not in suricata.yaml", () => {
  assert.deepEqual(marksFrom(REAL_RULES_FAILURE, "local.rules").map((m) => m.line), [3]);
  assert.deepEqual(marksFrom(REAL_RULES_FAILURE, "suricata.yaml"), [], "a message about another file is not drawn here");
  assert.deepEqual(marksFrom(REAL_RULES_FAILURE).map((m) => m.line), [3], "without a file name the message is taken as it is");
});

test("marksFrom: a message that names no file is about the file being checked", () => {
  assert.deepEqual(marksFrom(REAL_YAML_FAILURE, "local.rules").map((m) => m.line), [40]);
});

test("a save from the Configs screen sends the version it opened, and a 409 offers the new version", () => {
  const src = here("modules/configs.js");
  assert.match(src, /loadedVersion = res\.version/);
  assert.match(src, /headers\["If-Match"\] = `"\$\{loadedVersion\}"`/);
  assert.match(src, /err\.status === 409 && err\.body\?\.current_version/);
});

import { start } from "../modules/configs.js";

test("Configs keeps the selected file and version when reads finish out of order", async (t) => {
  const previous = globalThis.document;
  globalThis.document = { createElement: () => ({}) };
  t.after(() => { globalThis.document = previous; });
  const name = {
    dataset: {},
    replaceChildren(first) { this.value = first?.value || ""; },
  };
  const els = {
    name, editor: { value: "" }, cm: {}, state: {}, result: {}, history: {}, diff: {},
    versions: { setAttribute() {} }, save: {}, check: {}, apply: {}, revert: {},
  };
  const requests = [];
  const api = async (path, opts) => {
    if (path === "/api/config") return { names: ["dpistack.conf", "suricata.yaml"] };
    return new Promise((resolve) => requests.push({ path, opts, resolve }));
  };
  const stop = start(api, els, assert.fail);
  await Promise.resolve();
  assert.equal(requests[0].path, "/api/config/dpistack.conf");
  name.value = "suricata.yaml";
  const selected = name.onchange();
  assert.equal(els.save.disabled, true);
  requests[1].resolve({ content: "vars:", version: "yaml" });
  await selected;
  requests[0].resolve({ content: "PANEL_PORT=9800", version: "conf" });
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(els.editor.value, "vars:");
  assert.equal(els.save.disabled, false);
  const saving = els.save.onclick();
  assert.equal(requests[2].path, "/api/config/suricata.yaml?apply=0");
  assert.equal(requests[2].opts.headers["If-Match"], '"yaml"');
  assert.equal(requests[2].opts.body, "vars:");
  requests[2].resolve({ version: "saved" });
  await saving;
  name.value = "dpistack.conf";
  const pending = name.onchange();
  stop();
  els.editor.value = "next visit";
  requests[3].resolve({ content: "outdated" });
  await pending;
  assert.equal(els.editor.value, "next visit");
});
