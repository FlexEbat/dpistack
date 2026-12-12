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

// The Databases card of the Components screen (task 87). The sources are named
// as their projects name them; the kinds are what each database answers.
export const SOURCE_NAME = { dbip: "DB-IP Lite", open: "IPtoASN", maxmind: "MaxMind GeoLite2", custom: "your own address" };
export const KINDS = [
  ["country", "Country"],
  ["city", "City"],
  ["asn", "Network owner"],
];
// The same limits as the watchdog check geoip.age, so the card and the
// watchdog never disagree (D351).
export const AGE_WARN_DAYS = 45;
export const AGE_CRIT_DAYS = 90;

// databaseCard says what the card shows for the answer of /api/geoip, or null
// when the lookup is off and there is nothing to show. nowSec is the time in
// seconds, a parameter so that a test can fix it.
export function databaseCard(info, nowSec) {
  if (!info || !info.enabled) return null;
  const open = info.databases || {};
  const sources = info.sources || {};
  const rows = KINDS.map(([kind, label]) => ({ kind, label, source: SOURCE_NAME[sources[kind]] || "", open: !!open[kind] }));
  const days = info.updated_epoch > 0 ? Math.max(0, Math.floor((nowSec - info.updated_epoch) / 86400)) : null;
  let tone = "ok";
  let state = "up to date";
  if (!rows.some((r) => r.open)) {
    tone = "warn";
    state = "no database yet";
  } else if (days !== null && days >= AGE_CRIT_DAYS) {
    tone = "crit";
    state = "old";
  } else if (info.last_error) {
    tone = "warn";
    state = "last update failed";
  } else if (days !== null && days >= AGE_WARN_DAYS) {
    tone = "warn";
    state = "getting old";
  }
  return { tone, state, rows, days, error: info.last_error || "" };
}

// countriesShown says whether the mode lets a country be shown (task 87): the
// owner of a network alone is not a country.
export function countriesShown(mode) {
  return mode === "country" || mode === "full";
}

// countryTotals adds up the addresses outside this network that a report names
// (ip, flows, bytes) by country, the busiest by traffic first. infoOf answers
// for one address with what /api/geoip said (country as an ISO code, or private);
// an address with no country is left out, it is not a country of its own.
export function countryTotals(remotes, infoOf, lang, top = 10) {
  const by = new Map();
  for (const r of remotes || []) {
    const info = infoOf(r.ip);
    if (!info || info.private || !info.country) continue;
    const c = by.get(info.country) || { code: info.country, name: regionName(info.country, lang), addresses: 0, flows: 0, bytes: 0 };
    c.addresses += 1;
    c.flows += Number(r.flows) || 0;
    c.bytes += Number(r.bytes) || 0;
    by.set(info.country, c);
  }
  return [...by.values()].sort((a, b) => b.bytes - a.bytes || a.name.localeCompare(b.name)).slice(0, top);
}
