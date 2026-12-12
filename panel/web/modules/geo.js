// The lookup of the origin and the owner of addresses, for the screens: one
// cache for the page, batched requests, and the mode the user chose. The
// lookup is a file on this host (/api/geoip), so asking is cheap; every
// failure is silent and the addresses show without it.
import { toAsk, parts, text, DEFAULT_MODE, validMode } from "./geo-model.js";
import { isLocal } from "./traffic-model.js";

export const GEO_KEY = "dpistack.geo";
const BATCH = 100;

export function createGeo({ api, storage, lang = () => "en", onMode = () => {} }) {
  const cache = new Map();
  let enabled = null; // unknown until the first answer
  let attributions = [];
  let mode = DEFAULT_MODE;
  // chosen: the user has picked a mode (here or in another browser); until
  // then the administrator's default (GEOIP_SHOW) from the server applies
  let chosen = false;
  try {
    const m = storage.getItem(GEO_KEY);
    if (validMode(m)) {
      mode = m;
      chosen = true;
    }
  } catch {
    /* no storage: the default */
  }

  const ask = async (ips) => {
    try {
      const res = await api("/api/geoip?ip=" + ips.map(encodeURIComponent).join(","));
      enabled = !!(res && res.enabled);
      attributions = (res && res.attributions) || [];
      if (!chosen && res && validMode(res.default_mode)) mode = res.default_mode;
      for (const ip of ips) cache.set(ip, (res && res.results && res.results[ip]) || { ip });
    } catch {
      enabled = enabled === null ? false : enabled;
      for (const ip of ips) if (!cache.has(ip)) cache.set(ip, { ip });
    }
  };

  return {
    get mode() {
      return mode;
    },
    // setMode changes what is shown; the caller saves it with the preferences.
    setMode(m) {
      if (!validMode(m)) return;
      chosen = true;
      if (m === mode) return;
      mode = m;
      try {
        storage.setItem(GEO_KEY, m);
      } catch {
        /* kept for this page only */
      }
      onMode(m);
    },
    // adopt takes a mode from the server's copy of the preferences.
    adopt(m) {
      if (validMode(m)) {
        mode = m;
        chosen = true;
      }
    },
    get enabled() {
      return enabled !== false;
    },
    get attributions() {
      return attributions;
    },
    // ensure fetches what is not known yet for these addresses.
    async ensure(ips) {
      if (mode === "off") return;
      const todo = toAsk(ips, cache);
      for (let i = 0; i < todo.length; i += BATCH) await ask(todo.slice(i, i + BATCH));
    },
    info(ip) {
      if (isLocal(ip)) return { ip, private: true };
      return cache.get(ip) || null;
    },
    // parts and text answer for one address with the mode and the language now.
    parts(ip) {
      return enabled === false ? null : parts(this.info(ip), mode, lang());
    },
    text(ip) {
      return text(this.parts(ip));
    },
  };
}
