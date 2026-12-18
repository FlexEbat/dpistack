// Keeps the theme, the language and the system block of Overview with the
// user, not with the browser. They stay in localStorage too, so the page is
// painted before the sign-in is known; the server is asked once after each
// sign-in and told after each change. Every failure is silent: these are
// looks, and a page that cannot reach the server keeps the browser's own.
import { plan, valid } from "./prefs-model.js";
import { TIPS_KEY } from "./help.js";
import { TOUR_KEY } from "./tour.js";
import { STORE_KEY as RANGE_KEY } from "./range.js";
import { START_STORE_KEY as START_KEY } from "./preferences.js";

export const SYSTEM_KEY = "dpistack.overview.system";
export const GEO_KEY = "dpistack.geo";

const WAIT_MS = 2500;

// start({api, theme, i18n, storage}) returns {save, stop}. api is the page's
// fetch helper (it throws on an error status); theme and i18n are the modules.
export function start({ api, theme, i18n, storage, wait = WAIT_MS, onGeo = () => {}, onTips = () => {}, onRange = () => {} }) {
  let active = true;
  const metrics = {};
  const notify = (v) => {
    try {
      onGeo(v);
    } catch {
      /* a screen that is not there */
    }
  };

  const local = () => {
    const get = (k) => {
      try {
        return storage.getItem(k);
      } catch {
        return null;
      }
    };
    const out = {};
    const t = get(theme.STORE_KEY);
    const l = get(i18n.STORE_KEY);
    const s = get(SYSTEM_KEY);
    const g = get(GEO_KEY);
    const tp = get(TIPS_KEY);
    const tr = get(TOUR_KEY);
    const rg = get(RANGE_KEY);
    const sv = get(START_KEY);
    if (t !== null) out.theme = t;
    if (l !== null) out.lang = l;
    if (s !== null) out.system_box = s;
    if (g !== null) out.geo = g;
    if (tp !== null) out.tips = tp;
    if (tr !== null) out.tour = tr;
    if (rg !== null) out.range = rg;
    if (sv !== null) out.start = sv;
    return out;
  };

  const put = (changes) =>
    api("/api/me/prefs", { method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify(changes) });

  const sync = async () => {
    try {
      const got = await api("/api/me/prefs");
      if (!active) return;
      const { apply, upload } = plan(got && got.prefs, local());
      for (const [k, v] of Object.entries(apply)) {
        if (k.startsWith("metrics_") && !(k in metrics)) metrics[k] = v;
      }
      if (apply.theme) theme.set(apply.theme);
      if (apply.lang) await i18n.setLang(apply.lang);
      if (apply.system_box) {
        try {
          storage.setItem(SYSTEM_KEY, apply.system_box);
        } catch {
          /* not kept */
        }
      }
      if (apply.geo) {
        try {
          storage.setItem(GEO_KEY, apply.geo);
        } catch {
          /* not kept */
        }
        notify(apply.geo);
      }
      if (apply.tips) {
        try {
          storage.setItem(TIPS_KEY, apply.tips);
        } catch {
          /* not kept */
        }
        try {
          onTips(apply.tips);
        } catch {
          /* a page without tips */
        }
      }
      if (apply.tour) {
        try {
          storage.setItem(TOUR_KEY, apply.tour);
        } catch {
          /* not kept */
        }
      }
      if (apply.start) {
        try {
          storage.setItem(START_KEY, apply.start);
        } catch {
          /* not kept */
        }
      }
      if (apply.range) {
        try {
          storage.setItem(RANGE_KEY, apply.range);
        } catch {
          /* not kept */
        }
        try {
          onRange(apply.range);
        } catch {
          /* a page without the range */
        }
      }
      if (Object.keys(upload).length) await put(upload);
    } catch {
      /* the browser's own choices stay */
    }
  };

  const ready = Promise.race([sync(), new Promise((r) => setTimeout(r, wait))]);

  return {
    ready,
    metrics,
    // save tells the server about one change the user made.
    save(key, value) {
      if (!active || !valid(key, value)) return;
      if (key.startsWith("metrics_")) metrics[key] = value;
      put({ [key]: value }).catch(() => {});
    },
    stop() {
      active = false;
    },
  };
}
