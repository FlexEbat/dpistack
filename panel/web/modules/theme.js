// The theme of the panel: the system's, light or dark (task 85, section 18.101).
// The colours are in theme.css; this only sets data-theme on <html> and keeps
// the choice in the browser. No data-theme means the system's theme.
// theme-init.js applies the saved choice before the first paint.

export const PREFS = ["system", "light", "dark"];
export const STORE_KEY = "dpistack.theme";

// nextPref is the theme after this one: system, light, dark, system.
export function nextPref(pref) {
  const i = PREFS.indexOf(pref);
  return PREFS[(i + 1) % PREFS.length];
}

export function readPref(saved) {
  return PREFS.includes(saved) ? saved : "system";
}

// label is what the switch says. It is English and goes through the language
// of the page like any other text.
export function label(pref) {
  if (pref === "light") return "Theme: light, click for dark";
  if (pref === "dark") return "Theme: dark, click for system";
  return "Theme: system, click for light";
}

let current = "system";

export function pref() {
  return current;
}

// paint sets the theme of the page and every switch.
export function paint(win, want) {
  const doc = win.document;
  current = readPref(want);
  if (current === "system") doc.documentElement.removeAttribute("data-theme");
  else doc.documentElement.dataset.theme = current;
  for (const b of doc.querySelectorAll("[data-theme-switch]")) {
    b.dataset.mode = current;
    b.setAttribute("aria-label", label(current));
    b.setAttribute("title", label(current));
  }
  // The colour of the browser's own bar follows the surface.
  const meta = doc.querySelector('meta[name="theme-color"]');
  const surface = win.getComputedStyle(doc.documentElement).getPropertyValue("--meta-theme").trim();
  if (meta && surface) meta.setAttribute("content", surface);
}

export function init(win = globalThis.window) {
  let saved = null;
  try {
    saved = win.localStorage.getItem(STORE_KEY);
  } catch {
    // Not remembered.
  }
  paint(win, saved);
  return current;
}

export function set(want, win = globalThis.window) {
  try {
    win.localStorage.setItem(STORE_KEY, readPref(want));
  } catch {
    // Not remembered.
  }
  paint(win, want);
  return current;
}

export function toggle(win = globalThis.window) {
  return set(nextPref(current), win);
}
