// Where an address is and who owns it, as the screens show it. Pure functions
// over the answer of /api/geoip, so node --test can check them.
import { isLocal } from "./traffic-model.js";

// How much is shown beside an address: nothing, the country, the owner of the
// network, or both with the city. A setting of the user (prefs "geo").
export const MODES = ["off", "country", "owner", "full"];
export const DEFAULT_MODE = "full";

export function validMode(m) {
  return MODES.includes(m);
}

// regionName is the name of a country in the language of the user; the server
// sends the ISO code. A code the browser does not know is shown as it is.
export function regionName(code, lang) {
  if (!code) return "";
  try {
    return new Intl.DisplayNames([lang || "en"], { type: "region" }).of(code) || code;
  } catch {
    return code;
  }
}

// parts decides what to show for one address. null means nothing: the mode is
// off, or nothing is known about the address.
export function parts(info, mode, lang) {
  if (!info || mode === "off") return null;
  if (info.private) return { private: true, place: "", owner: "" };
  let place = "";
  if (mode === "country" || mode === "full") {
    const country = regionName(info.country, lang);
    place = mode === "full" && info.city ? [info.city, country].filter(Boolean).join(", ") : country;
  }
  let owner = "";
  if (mode === "owner" || mode === "full") {
    owner = info.org ? (info.asn ? `AS${info.asn} ${info.org}` : info.org) : info.asn ? `AS${info.asn}` : "";
  }
  if (!place && !owner) return null;
  return { private: false, place, owner };
}

// text joins what parts() found for a line of a table; a private address has
// no text of its own (the screen says "private network" in its own words).
export function text(p) {
  return p && !p.private ? [p.place, p.owner].filter(Boolean).join(" · ") : "";
}

// toAsk keeps the addresses worth asking the server about: the ones that are
// not local and not asked for yet, each once, at most max.
export function toAsk(ips, known, max = 100) {
  const out = [];
  const seen = new Set();
  for (const ip of ips || []) {
    if (!ip || seen.has(ip) || known.has(ip) || isLocal(ip)) continue;
    seen.add(ip);
    out.push(ip);
    if (out.length >= max) break;
  }
  return out;
}

// remoteEnd names the end of a connection that is not on this network: the
// source of an attack comes in as src, the answer of a server as dst. Both
// public: the source, which is who started it. Neither: nothing.
export function remoteEnd(src, dst) {
  if (src && !isLocal(src)) return src;
  if (dst && !isLocal(dst)) return dst;
  return "";
}
