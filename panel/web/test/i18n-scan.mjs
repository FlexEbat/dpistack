// Lists the English texts that the panel can show, so a test can check that
// every one has a Russian text (task 84, section 18.100). It reads index.html
// and the scripts; it does not run them.
//
//   node test/i18n-scan.mjs          the texts that have no entry yet
//   node test/i18n-scan.mjs --all    every text found

import { readFileSync, readdirSync } from "node:fs";
import { makeTranslator } from "../modules/i18n.js";

const web = new URL("../", import.meta.url);
const read = (f) => readFileSync(new URL(f, web), "utf8");

// scanScript returns the string and template literals of a script. A hole of
// a template is written {} in the text. "joined" is true when the literal is
// one piece of a text made with + (it cannot be translated as a whole).
export function scanScript(src) {
  const out = [];
  let i = 0;
  const n = src.length;
  let prevSig = ""; // the last significant character, to tell a regex from a division

  function readString(q) {
    let text = "";
    i++;
    while (i < n && src[i] !== q) {
      if (src[i] === "\\") {
        text += src[i + 1] === "n" ? "\n" : src[i + 1];
        i += 2;
      } else text += src[i++];
    }
    i++;
    return text;
  }

  function readTemplate() {
    let text = "";
    i++;
    while (i < n && src[i] !== "`") {
      if (src[i] === "\\") {
        text += src[i + 1] === "n" ? "\n" : src[i + 1];
        i += 2;
      } else if (src[i] === "$" && src[i + 1] === "{") {
        i += 2;
        let depth = 1;
        const start = i;
        while (i < n && depth > 0) {
          const c = src[i];
          if (c === "{") depth++;
          else if (c === "}") depth--;
          else if (c === '"' || c === "'") {
            readString(c);
            continue;
          } else if (c === "`") {
            readTemplate();
            continue;
          }
          i++;
        }
        const inner = src.slice(start, i - 1);
        for (const lit of scanScript(inner)) out.push(lit);
        text += "{}";
      } else text += src[i++];
    }
    i++;
    return text;
  }

  while (i < n) {
    const c = src[i];
    if (c === "/" && src[i + 1] === "/") {
      while (i < n && src[i] !== "\n") i++;
    } else if (c === "/" && src[i + 1] === "*") {
      i = src.indexOf("*/", i + 2);
      i = i < 0 ? n : i + 2;
    } else if (c === '"' || c === "'") {
      const before = src.slice(Math.max(0, i - 3), i);
      const text = readString(c);
      const after = src.slice(i, i + 4);
      out.push({ text, joined: /\+\s*$/.test(before) || /^\s*\+/.test(after) });
      prevSig = c;
    } else if (c === "`") {
      const text = readTemplate();
      out.push({ text, joined: false });
      prevSig = c;
    } else if (c === "/" && (/[(,=:[!&|?{};]|^$/.test(prevSig) || /\b(return|typeof|case|in|of|delete|void|throw|else|yield)\s*$/.test(src.slice(Math.max(0, i - 12), i)))) {
      // A regular expression literal: skip it.
      i++;
      let cls = false;
      while (i < n && (src[i] !== "/" || cls) && src[i] !== "\n") {
        if (src[i] === "\\") i++;
        else if (src[i] === "[") cls = true;
        else if (src[i] === "]") cls = false;
        i++;
      }
      i++;
      prevSig = "x";
    } else {
      if (!/\s/.test(c)) prevSig = c;
      i++;
    }
  }
  return out;
}

// looksLikeText keeps what a person could read: a phrase of two words or more,
// or one word that starts with a capital. Selectors, paths, keys and
// identifiers are left out.
export function looksLikeText(s) {
  const t = s.trim();
  if (t.length < 2 || !/[A-Za-z]{2}/.test(t)) return false;
  if (/^[.#/\-@]/.test(t) || /:\/\/|=>|^[a-z]+:\S/.test(t)) return false;
  // A lowercase phrase is text when it has a word that code does not have (no, is, of, the...).
  if (/^[a-z][a-z ,']+$/.test(t) && /\b(is|are|no|not|of|the|to|for|in|on|with|and|or|from|it|has|was|be|can|by|at|an|a)\b/.test(t) && t.split(/\s+/).length >= 2) return true;
  if (/^[a-z0-9_.:/\-[\]="'*>+~, ]+$/.test(t) && !/\s[A-Za-z]{3,}\s+[A-Za-z]{3,}/.test(t)) return false;
  const words = t.split(/\s+/).filter((w) => /[A-Za-z]{2}/.test(w));
  if (words.length >= 2) return true;
  return /^[A-Z][A-Za-z]{2,}[.:!?]?$/.test(t);
}

// scanHtml returns the texts of index.html: text nodes, a few attributes, the title.
export function scanHtml(src) {
  const out = [];
  // What the page does not translate leaves a gap, so the text around it
  // stays in the pieces that the browser makes of it.
  const body = src.replace(/<(script|style|svg|pre|code)\b[\s\S]*?<\/\1>/gi, "<i></i>");
  for (const m of body.matchAll(/>([^<>]+)</g)) {
    const t = m[1].replace(/\s+/g, " ").trim();
    if (/[A-Za-z]{2}/.test(t)) out.push(t);
  }
  for (const m of src.matchAll(/\s(?:aria-label|title|placeholder|alt)="([^"]+)"/g)) out.push(m[1]);
  return out;
}

export function modulesList() {
  return readdirSync(new URL("modules/", web))
    .filter((f) => f.endsWith(".js") && f !== "i18n.js")
    .sort();
}

// collect returns { file, text, joined } for every text found.
export function collect() {
  const found = [];
  for (const t of scanHtml(read("index.html"))) found.push({ file: "index.html", text: t, joined: false });
  for (const f of ["app.js", ...modulesList().map((m) => "modules/" + m)]) {
    for (const lit of scanScript(read(f))) {
      if (looksLikeText(lit.text)) found.push({ file: f, text: lit.text, joined: lit.joined });
    }
  }
  return found;
}

export function loadDictionary() {
  return JSON.parse(read("i18n/ru.json"));
}

export function loadIgnore() {
  return new Set(JSON.parse(read("i18n/ignore.json")).texts);
}

if (process.argv[1] && process.argv[1].endsWith("i18n-scan.mjs")) {
  const translate = makeTranslator(loadDictionary());
  const ignore = loadIgnore();
  const all = process.argv.includes("--all");
  const seen = new Set();
  for (const f of collect()) {
    const key = f.text.trim().replace(/\{\}/g, "0");
    if (seen.has(key)) continue;
    seen.add(key);
    if (all || (!ignore.has(key) && translate(key) === null)) console.log(`${f.joined ? "+" : " "} ${f.file}\t${JSON.stringify(key)}`);
  }
}
