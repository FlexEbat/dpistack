// Parse a conservative subset. The form must never discard an unknown
// option, change its order or reinterpret a quoted delimiter.
import { t } from "./i18n.js";

export const buffers = ["", "dns.query", "tls.sni", "http.user_agent", "http.header", "http.method", "http.uri", "ja3.hash"];
export const actions = ["alert", "drop", "pass"];
export const protocols = ["ip", "tcp", "udp", "icmp", "dns", "tls", "http", "ssh"];
const address = /^(?:any|\$[A-Z_]+|[0-9a-f:.]+(?:\/\d+)?)$/i;
const port = /^(?:any|\$[A-Z_]+|\d+(?::\d+)?)$/;
const quoted = /^(msg|content):"((?:[^"\\\r\n]|\\["\\;])*)"$/;
const escape = (v) => '"' + v.replace(/["\\;]/g, "\\$&") + '"';

export function parseRule(line) {
  const match = /^(\w+)\s+(\w+)\s+(\S+)\s+(\S+)\s+(->|<>)\s+(\S+)\s+(\S+)\s*\((.*)\)$/.exec(line.trim());
  if (!match) return null;
  const [, action, protocol, src, sport, direction, dest, dport, raw] = match;
  const fields = { action, protocol, src, sport, direction, dest, dport, message: "", category: "", matches: [] };
  const parts = raw.match(/(?:[^";]|"(?:[^"\\]|\\.)*")*;/g);
  if (!parts || parts.join("").trim() !== raw.trim()) return null;
  const opts = parts.map((v) => v.slice(0, -1).trim().replace(/^([\w.]+)\s*:\s*/, "$1:"));
  const text = (v) => v.replace(/\\(["\\;])/g, "$1");
  const msg = quoted.exec(opts.shift());
  if (msg?.[1] !== "msg") return null;
  fields.message = text(msg[2]);
  const rev = /^rev:(\d+)$/.exec(opts.pop());
  const sid = /^sid:(\d+)$/.exec(opts.pop());
  if (!rev || !sid) return null;
  fields.sid = Number(sid[1]);
  fields.rev = Number(rev[1]);
  if (/^classtype:[\w-]+$/.test(opts.at(-1))) fields.category = opts.pop().slice(10);
  let active = "";
  while (opts.length) {
    if (fields.matches.length >= 2) return null;
    const buffer = buffers.includes(opts[0]) ? opts.shift() : "";
    if (buffer) active = buffer;
    const value = quoted.exec(opts.shift());
    if (value?.[1] !== "content" || !value[2]) return null;
    const nocase = opts[0] === "nocase";
    if (nocase) opts.shift();
    const endswith = opts[0] === "endswith";
    if (endswith) opts.shift();
    fields.matches.push({ buffer, value: text(value[2]), nocase, endswith, active });
  }
  return buildRule(fields) ? fields : null;
}

export function buildRule(f) {
  if (!actions.includes(f.action) || !protocols.includes(f.protocol) || !["->", "<>"].includes(f.direction) ||
      !address.test(f.src) || !address.test(f.dest) || !port.test(f.sport) || !port.test(f.dport) ||
      !f.message || !/^[\w-]*$/.test(f.category) || ![f.sid, f.rev].every((v) => Number.isSafeInteger(v) && v > 0 && v <= 4294967295) ||
      f.matches.length > 2) return null;
  const parts = ["msg:" + escape(f.message)];
  for (const m of f.matches) {
    if (!buffers.includes(m.buffer) || !m.value) return null;
    if (m.buffer) parts.push(m.buffer);
    parts.push("content:" + escape(m.value));
    if (m.nocase) parts.push("nocase");
    if (m.endswith) parts.push("endswith");
  }
  if (f.category) parts.push("classtype:" + f.category);
  parts.push("sid:" + f.sid, "rev:" + f.rev);
  const line = [f.action, f.protocol, f.src, f.sport, f.direction, f.dest, f.dport, "(" + parts.join("; ") + ";)"].join(" ");
  return /[\r\n\0]/.test(line) ? null : line;
}

export function explain(line) {
  const f = parseRule(line);
  if (!f || f.matches.some((m) => m.value.includes("|"))) return "Cannot explain this rule. Edit it as text.";
  const verb = t({ alert: "Alert on", drop: "Drop in IPS", pass: "Skip inspection of" }[f.action]);
  const src = [f.src, f.sport].join(" ");
  const dst = [f.dest, f.dport].join(" ");
  const path = f.direction === "->" ? t(`from ${src} to ${dst}`) : t(`between ${src} and ${dst}`);
  const clauses = f.matches.map((m) => {
    const buffer = m.active || t("payload");
    const what = m.endswith ? t(`${buffer} ends with “${m.value}”`) : t(`${buffer} contains “${m.value}”`);
    return m.nocase ? t(`${what} ignoring case`) : what;
  });
  const base = [verb, f.protocol.toUpperCase(), path].join(" ");
  return clauses.length ? t(`${base} when ${clauses.join(t(" and "))}.`) : base + ".";
}

export function revisionChanges(original, text) {
  const ids = (line) => /(?:^|;)\s*sid:\s*(\d+)\s*;/.exec(line)?.[1];
  const saved = new Map(original.split("\n").filter((l) => !/^\s*#/.test(l)).map((line) => [ids(line), line]));
  const changes = [];
  let pos = 0;
  for (const line of text.split("\n")) {
    const sid = ids(line);
    const old = sid && saved.get(sid);
    const rev = /;\s*rev:\s*(\d+)\s*;\s*\)$/.exec(line);
    if (old && rev && !/^\s*#/.test(line) && old.trim() !== line.trim() &&
        /;\s*rev:\s*(\d+)\s*;\s*\)$/.exec(old)?.[1] === rev[1] && Number(rev[1]) < 4294967295) {
      const from = pos + rev.index + rev[0].indexOf(rev[1]);
      changes.push({ from, to: from + rev[1].length, insert: String(Number(rev[1]) + 1) });
    }
    pos += line.length + 1;
  }
  return changes;
}
