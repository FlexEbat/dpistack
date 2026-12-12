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
    get lang() {
      return lang();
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

// fillGeo writes where an address is and who owns it on the lines that wait for
// it. The lines are drawn first, with the addresses alone; the answer of the
// server is added when it comes, and a screen that has been drawn again in the
// meantime is not touched (its lines are not in the page any more).
export async function fillGeo(geo, lines) {
  if (!geo || geo.mode === "off" || !lines.length) return;
  await geo.ensure(lines.map(([ip]) => ip));
  for (const [ip, line] of lines) {
    const p = geo.parts(ip);
    line.textContent = p ? (p.private ? "private network" : [p.place, p.owner].filter(Boolean).join(" · ")) : "";
    line.hidden = !line.textContent;
  }
}

// creditOf draws the notices that the sources of the databases ask for.
export function creditOf(geo) {
  const p = document.createElement("p");
  p.className = "muted geo-credit";
  for (const a of (geo && geo.attributions) || []) {
    if (!/^https:\/\//.test(a.url || "")) continue;
    const link = document.createElement("a");
    link.className = "link";
    link.textContent = a.text;
    link.href = a.url;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    p.append(link, " ");
  }
  return p;
}
