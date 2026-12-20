// The one time range of the top bar. The screens that have a period of their
// own (Overview chart, Events, Metrics) take it as their period and follow it
// when it changes; each maps it to the nearest period it has, never to a
// shorter one, and shows what it used in its own control. "screen" means
// that every screen keeps its own. State is one value in this module; no DOM
// work at import time, so node --test can load it.

export const STORE_KEY = "dpistack.range";
export const VALUES = ["screen", "1h", "6h", "24h", "7d"];

// The periods that each screen can show.
export const SUPPORTED = {
  network: ["1h", "6h", "24h", "7d"],
  traffic: ["1h", "6h", "24h", "7d"],
  overview: ["1h", "6h", "24h", "7d"],
  events: ["15m", "1h", "24h", "7d"],
  metrics: ["1h", "6h", "12h", "24h"],
};

const HOURS = { "15m": 0.25, "1h": 1, "6h": 6, "12h": 12, "24h": 24, "7d": 168 };

// pickFor gives the period of a screen for the range: the shortest one that
// covers it, or the longest the screen has; "" when no range is chosen.
export function pickFor(screen, value) {
  const list = SUPPORTED[screen];
  if (!list || !HOURS[value]) return "";
  return list.find((p) => HOURS[p] >= HOURS[value]) || list[list.length - 1];
}

// clamped says whether the screen cannot show the whole range asked for.
export function clamped(screen, value) {
  const p = pickFor(screen, value);
  return p !== "" && HOURS[p] !== HOURS[value];
}

let value = "";
const watchers = new Set();

// current is the chosen range, or "" when every screen keeps its own.
export const current = () => value;

export function set(next) {
  const v = HOURS[next] ? next : "";
  if (v === value) return;
  value = v;
  for (const f of [...watchers]) f(value);
}

// subscribe calls f(range) on every change and returns the function that stops it.
export function subscribe(f) {
  watchers.add(f);
  return () => watchers.delete(f);
}

export function readStored(storage) {
  try {
    const v = storage.getItem(STORE_KEY);
    return VALUES.includes(v) ? v : "screen";
  } catch {
    return "screen";
  }
}

export function saveStored(storage, v) {
  try {
    storage.setItem(STORE_KEY, v);
  } catch {
    // the account preference still remembers it
  }
}
