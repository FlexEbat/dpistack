// The theme of the panel: the system's, light or dark (task 85, section 18.101).
// The colours are in theme.css; this only sets data-theme on <html> and keeps
// the choice in the browser; a menu in the top bar and on the sign-in page
// makes the choice (topbar.js). No data-theme means the system's theme.
// theme-init.js applies the saved choice before the first paint.

export const PREFS = ["system", "light", "dark"];
export const STORE_KEY = "dpistack.theme";

// The rows of the theme menu. The names are English and are translated with the page.
export const THEME_OPTIONS = [
  { code: "system", name: "System default" },
  { code: "light", name: "Light" },
  { code: "dark", name: "Dark" },
];

export function readPref(saved) {
  return PREFS.includes(saved) ? saved : "system";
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
  // The button draws the icon of the theme that is on (the CSS reads data-mode).
  for (const b of doc.querySelectorAll("[data-theme-switch]")) b.dataset.mode = current;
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
