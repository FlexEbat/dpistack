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
  flow_id: "flow_id",
  suppressed: "suppressed",
};

const IPV4 = /^\d{1,3}(\.\d{1,3}){3}$/;
const IPV6 = /^[0-9a-f]*:[0-9a-f:]*:[0-9a-f:.]*$/i;
const SID = /^\d{6,9}$/;
const DOMAIN = /^(?!-)([a-z0-9-]+\.)+[a-z]{2,}$/i;
const WORD = /^([a-z_]+):(.*)$/i;

// Remember when an entire word was quoted. "bad.com" is free text,
// while bad.com searches the domain and sni:"bad.com" searches TLS.
function tokens(text) {
  const out = [];
  for (const m of String(text || "").matchAll(/([a-z_]+:)?"((?:\\.|[^"\\])*)"|\S+/gi)) {
    const value = m[2] === undefined ? m[0] : (m[1] || "") + m[2].replace(/\\(["\\])/g, "$1");
    if (value) out.push({ value, quoted: !m[1] && m[2] !== undefined });
  }
  return out;
}

export const words = (text) => tokens(text).map((w) => w.value);

export function isIP(w) {
  if (IPV4.test(w)) return w.split(".").every((n) => +n <= 255 && String(+n) === n);
  if (!IPV6.test(w)) return false;
  try {
    return Boolean(new URL(`http://[${w}]/`).hostname);
  } catch {
    return false;
  }
}

function valid(key, value) {
  if (!value.trim() || Array.from(value).length > 256) return false;
  if (["ip", "src", "dst"].includes(key)) return isIP(value);
  if (key === "country") return /^[a-z]{2}$/i.test(value);
  if (key === "severity") return /^[123]$/.test(value);
  if (key === "suppressed") return value === "true";
  if (key === "flow_id") return /^(0|[1-9]\d{0,19})$/.test(value) && BigInt(value) <= 18446744073709551615n;
  if (key === "port" || key === "sid") return /^[1-9]\d*$/.test(value) && +value <= (key === "port" ? 65535 : 4294967295);
  return true;
}

export function parseSearch(text) {
  const filters = { ip: "", sid: "", severity: "", proto: "", domain: "", category: "", q: "" };
  const free = [];
  const ignored = [];
  for (const { value: w, quoted } of tokens(text)) {
    if (quoted || /^https?:\/\//i.test(w)) {
      free.push(w);
      continue;
    }
    const m = WORD.exec(w);
    let key, value = w;
    if (isIP(w)) key = "ip";
    else if (m) {
      key = KEYS[m[1].toLowerCase()];
      value = m[2];
    } else if (SID.test(w)) key = "sid";
    else if (DOMAIN.test(w)) key = "domain";
    else {
      free.push(w);
      continue;
    }
    if (typeof key !== "string" || !valid(key, value) || filters[key]) ignored.push(w);
    else filters[key] = value;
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
