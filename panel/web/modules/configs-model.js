// What the Configs screen works out by itself: the difference between two
// texts line by line, and the words for one saved version.

// A pair bigger than this many line pairs is not compared line by line: a
// phone should not stall on a very large rules file.
const MAX_CELLS = 16_000_000;

function lines(text) {
  if (text === "") return [];
  const out = String(text).split("\n");
  if (out[out.length - 1] === "") out.pop(); // a final newline is not a line of its own
  return out;
}

// lineDiff -> {ops: [{op: " " | "-" | "+", text}], changed, tooLarge}.
// "-" is a line only in `from`, "+" a line only in `to`.
export function lineDiff(from, to) {
  const a = lines(from);
  const b = lines(to);
  let head = 0;
  while (head < a.length && head < b.length && a[head] === b[head]) head++;
  let tail = 0;
  while (tail < a.length - head && tail < b.length - head && a[a.length - 1 - tail] === b[b.length - 1 - tail]) tail++;
  const am = a.slice(head, a.length - tail);
  const bm = b.slice(head, b.length - tail);
  if (am.length * bm.length > MAX_CELLS) return { ops: [], changed: 0, tooLarge: true };
  // The longest common subsequence of what is left in the middle.
  const w = bm.length + 1;
  const t = new Uint32Array((am.length + 1) * w);
  for (let i = am.length - 1; i >= 0; i--) {
    for (let j = bm.length - 1; j >= 0; j--) {
      t[i * w + j] = am[i] === bm[j] ? t[(i + 1) * w + j + 1] + 1 : Math.max(t[(i + 1) * w + j], t[i * w + j + 1]);
    }
  }
  const ops = a.slice(0, head).map((text) => ({ op: " ", text }));
  let i = 0;
  let j = 0;
  while (i < am.length && j < bm.length) {
    if (am[i] === bm[j]) {
      ops.push({ op: " ", text: am[i] });
      i++;
      j++;
    } else if (t[(i + 1) * w + j] >= t[i * w + j + 1]) {
      ops.push({ op: "-", text: am[i++] });
    } else {
      ops.push({ op: "+", text: bm[j++] });
    }
  }
  while (i < am.length) ops.push({ op: "-", text: am[i++] });
  while (j < bm.length) ops.push({ op: "+", text: bm[j++] });
  for (const text of a.slice(a.length - tail)) ops.push({ op: " ", text });
  return { ops, changed: ops.filter((o) => o.op !== " ").length, tooLarge: false };
}

// diffLines -> the text to show: the changed lines with `context` lines around
// them and "..." where unchanged lines were left out. "" when nothing changed.
export function diffLines(diff, context = 3) {
  const { ops } = diff;
  if (!diff.changed) return "";
  const keep = new Array(ops.length).fill(false);
  ops.forEach((o, i) => {
    if (o.op === " ") return;
    for (let k = Math.max(0, i - context); k <= Math.min(ops.length - 1, i + context); k++) keep[k] = true;
  });
  const out = [];
  let skipped = false;
  ops.forEach((o, i) => {
    if (!keep[i]) {
      skipped = true;
      return;
    }
    if (skipped) out.push("...");
    skipped = false;
    out.push(o.op + o.text);
  });
  if (skipped) out.push("...");
  return out.join("\n");
}

function sizeText(n) {
  if (n < 1024) return n + " bytes";
  return (n / 1024).toFixed(1) + " KiB";
}

// versionLabel -> "2026-11-30 12:51:08, 40 lines, 1.5 KiB".
export function versionLabel(v) {
  const when = String(v.time).replace("T", " ").replace("Z", "");
  return `${when}, ${v.lines} ${v.lines === 1 ? "line" : "lines"}, ${sizeText(v.size)}`;
}
