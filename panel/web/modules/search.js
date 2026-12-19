// The search box of the top bar. A line such as `10.0.0.5 sid:2001219 sev:1 "bad.com"`
// becomes the filters of the Events screen, which opens with them. The words
// it knows are listed in KEYS; a bare address, a bare rule number and a bare
// domain are recognised; anything else is text for the event search. A word
// with a key that the screen cannot filter yet (for example an unknown key)
// is not dropped quietly: it is returned in `ignored` and the screen says so.
// No DOM work at import time, so node --test can load it.

export const KEYS = {
  ip: "ip",
  sid: "sid",
  sev: "severity",
  severity: "severity",
  app: "proto",
  proto: "proto",
  domain: "domain",
  src: "src",
  dst: "dst",
  port: "port",
  host: "host",
  country: "country",
  sni: "sni",
  category: "category",
};

const IPV4 = /^\d{1,3}(\.\d{1,3}){3}$/;
const IPV6 = /^[0-9a-f]*:[0-9a-f:]*:[0-9a-f:.]*$/i;
const SID = /^\d{6,9}$/;
const DOMAIN = /^(?!-)([a-z0-9-]+\.)+[a-z]{2,}$/i;
const WORD = /^([a-z]+):(.+)$/i;

// words splits a line on spaces; a quoted phrase, with or without a key in
// front of it, stays one word and loses its quotes.
export function words(text) {
  const out = [];
  for (const m of String(text || "").matchAll(/([a-z]+:)?"([^"]*)"|\S+/gi)) {
    out.push(m[2] !== undefined ? (m[1] || "") + m[2] : m[0]);
  }
  return out.filter((w) => w !== "");
}

export const isIP = (w) => IPV4.test(w) || (IPV6.test(w) && w.includes(":"));

// parseSearch gives { filters, ignored }. filters has the fields of the Events
// screen (ip, sid, severity, proto, domain, category, q), all strings.
export function parseSearch(text) {
  const filters = { ip: "", sid: "", severity: "", proto: "", domain: "", category: "", q: "" };
  const free = [];
  const ignored = [];
  for (const w of words(text)) {
    if (isIP(w)) {
      filters.ip = w;
      continue;
    }
    const m = WORD.exec(w);
    if (m && !w.startsWith("http")) {
      const key = m[1].toLowerCase();
      const value = m[2];
      if (Object.hasOwn(KEYS, key)) {
        if (key === "port" && (!/^\d+$/.test(value) || +value < 1 || +value > 65535)) ignored.push(w);
        else if (key === "country" && !/^[a-z]{2}$/i.test(value)) ignored.push(w);
        else if (KEYS[key] === "severity" && !/^[123]$/.test(value)) ignored.push(w);
        else if (KEYS[key] === "sid" && !/^\d+$/.test(value)) ignored.push(w);
        else filters[KEYS[key]] = value;
      } else {
        ignored.push(w);
      }
      continue;
    }
    if (SID.test(w)) filters.sid = w;
    else if (DOMAIN.test(w)) filters.domain = w;
    else free.push(w);
  }
  filters.q = free.join(" ");
  return { filters, ignored };
}

// hashOf is the address of a search, so that it can be shared and survives a reload.
export const hashOf = (text) => "#events?q=" + encodeURIComponent(String(text || "").trim());

// textOf reads a search back from an address; "" when the address has none.
export function textOf(hash) {
  const m = /^#\/?events\?(.*)$/.exec(String(hash || ""));
  if (!m) return "";
  try {
    return new URLSearchParams(m[1]).get("q") || "";
  } catch {
    return "";
  }
}

// The search that the next start of the Events screen applies, once.
let pending = null;
export function setPending(text) {
  const t = String(text || "").trim();
  pending = t ? parseSearch(t) : null;
}
export function takePending() {
  const p = pending;
  pending = null;
  return p;
}

// wire connects the box: Enter runs the search, Escape leaves the box, and "/"
// from anywhere that is not a field moves the focus to it.
export function wire(doc, input, onSubmit) {
  input.addEventListener("keydown", (event) => {
    if (event.key === "Enter" && input.value.trim()) onSubmit(input.value.trim());
    else if (event.key === "Escape") input.blur();
  });
  doc.addEventListener("keydown", (event) => {
    if (event.key !== "/" || event.ctrlKey || event.metaKey || event.altKey) return;
    const el = event.target || {};
    const tag = String(el.tagName || "").toLowerCase();
    if (tag === "input" || tag === "textarea" || tag === "select" || el.isContentEditable) return;
    event.preventDefault();
    input.focus();
  });
}
