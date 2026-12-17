// The catalogue lives in rules/templates. Runtime code only fills the fields.
export const SID_MIN = 9000000;
export const SID_MAX = 9999999;
export function nextSid(text) {
  const used = new Set([...text.matchAll(/\bsid\s*:\s*(\d+)\s*;/g)].map((m) => Number(m[1])));
  for (let n = 9001000; n <= SID_MAX; n++) if (!used.has(n)) return n;
  for (let n = SID_MIN; n < 9001000; n++) if (!used.has(n)) return n;
  return null;
}

export function requirement(t, host) {
  if (t.mode === "ips" && host.mode !== "ips") return "Needs IPS mode.";
  if (t.needs === "geoip" && host.suricata_geoip !== "active") return "Needs an active GeoIP database and GeoIP2 support.";
  if (t.needs === "ndpi" && host.ndpi_plugin !== "loaded") return "Needs the nDPI plugin.";
  if (t.needs === "ja3" && !host.ja3) return "Needs JA3 fingerprinting.";
  if (t.needs === "dataset" && !(parseInt(host.version, 10) >= 7)) return "Needs Suricata 7 or later.";
  return "";
}

export function fill(template, sid, snippet = false) {
  const fields = { ...template.sample, sid };
  const names = Object.keys(fields);
  return template.text.replace(/\$\{(\w+)\}/g, (_, key) => {
    if (!(key in fields)) throw new Error("Missing template field.");
    return snippet ? "$" + "{" + (names.indexOf(key) + 1) + ":" + fields[key] + "}" : String(fields[key]);
  });
}

// Keep an existing rule intact even if the caret is in the middle of it.
export function insertion(text, cursor, rule) {
  const start = text.lastIndexOf("\n", cursor - 1) + 1;
  const next = text.indexOf("\n", cursor);
  const end = next < 0 ? text.length : next;
  if (!text.slice(start, end).trim()) return { from: start, to: end, text: rule };
  if (cursor === start) return { from: start, to: start, text: rule + "\n" };
  return { from: end, to: end, text: "\n" + rule };
}
