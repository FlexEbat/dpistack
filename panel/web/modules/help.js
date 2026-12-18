import { t } from "./i18n.js";
// Tooltips from one dictionary. An element that carries data-help="id" gets a
// small (?) button after its text; the text of the id comes from help/en.json
// or help/ru.json. The tip opens on hover, on keyboard focus and on a click or
// tap, and closes on Escape. A tip is never the only place of a warning. No
// DOM work at import time, so node --test can load it.

export const TIPS_KEY = "dpistack.help.tips";
export const MAX_TIP = 280;

// readTips says whether the tips are on; they are on until someone turns them off.
export function readTips(storage) {
  try {
    return storage.getItem(TIPS_KEY) !== "0";
  } catch {
    return true;
  }
}

export function saveTips(storage, on) {
  try {
    storage.setItem(TIPS_KEY, on ? "1" : "0");
  } catch {
    // a browser that refuses storage just forgets the choice
  }
}

// place puts a box of size (w, h) under the button, kept inside the window.
export function place(rect, box, win, gap = 8) {
  const left = Math.max(gap, Math.min(rect.left, win.width - box.w - gap));
  let top = rect.bottom + gap;
  if (top + box.h > win.height - gap) top = Math.max(gap, rect.top - box.h - gap);
  return { left, top };
}

// start draws the (?) buttons and wires the tips. cfg: doc, storage, load(lang)
// returns the dictionary of a language, lang() is the language that is on.
export function start(cfg) {
  const { doc, storage } = cfg;
  const root = doc.documentElement;
  let dict = {};
  let on = readTips(storage);
  let open = null; // the button whose tip is shown
  let pinned = false; // opened by a click, so a pointer that leaves does not close it
  let muted = false; // true while the script itself moves the focus, which must not open a tip

  const pop = doc.createElement("div");
  pop.id = "help-pop";
  pop.className = "help-pop";
  pop.setAttribute("role", "tooltip");
  pop.setAttribute("data-no-i18n", "");
  pop.hidden = true;
  doc.body.appendChild(pop);

  const apply = () => root.toggleAttribute("data-tips-off", !on);

  function attach(scope = doc) {
    for (const el of scope.querySelectorAll("[data-help]")) {
      if (el.querySelector(":scope > .help-tip")) continue;
      const btn = doc.createElement("button");
      btn.type = "button";
      btn.className = "help-tip";
      btn.dataset.tip = el.dataset.help;
      btn.setAttribute("aria-label", "Help");
      btn.setAttribute("aria-expanded", "false");
      btn.textContent = "?";
      el.appendChild(btn);
    }
  }

  function show(btn, keep) {
    const text = btn.dataset.explanation ? t(btn.dataset.explanation) : dict[btn.dataset.tip];
    if (!on || !text) return;
    if (open && open !== btn) open.setAttribute("aria-expanded", "false");
    open = btn;
    pinned = keep;
    pop.textContent = text;
    pop.hidden = false;
    btn.setAttribute("aria-expanded", "true");
    btn.setAttribute("aria-describedby", pop.id);
    const at = place(btn.getBoundingClientRect(), { w: pop.offsetWidth, h: pop.offsetHeight }, { width: root.clientWidth, height: root.clientHeight });
    pop.style.left = at.left + "px";
    pop.style.top = at.top + "px";
  }

  function hide() {
    if (!open) return;
    open.setAttribute("aria-expanded", "false");
    open.removeAttribute("aria-describedby");
    open = null;
    pinned = false;
    pop.hidden = true;
  }

  const tipOf = (event) => (event.target && event.target.closest ? event.target.closest(".help-tip") : null);
  doc.addEventListener("mouseover", (event) => {
    const btn = tipOf(event);
    if (btn && !pinned) show(btn, false);
  });
  doc.addEventListener("mouseout", (event) => {
    if (tipOf(event) && !pinned) hide();
  });
  doc.addEventListener("focusin", (event) => {
    const btn = tipOf(event);
    if (btn && !muted) show(btn, false);
  });
  doc.addEventListener("focusout", (event) => {
    if (tipOf(event) && !pinned) hide();
  });
  doc.addEventListener("click", (event) => {
    const btn = tipOf(event);
    if (btn) {
      event.preventDefault();
      if (open === btn && pinned) hide();
      else show(btn, true);
    } else if (open && !pop.contains(event.target)) hide();
  });
  // the tip is fixed to the window, so a page that moves under it would leave it behind
  for (const type of ["scroll", "resize"]) (cfg.win || globalThis.window || doc).addEventListener(type, () => hide(), { capture: true, passive: true });
  doc.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && open) {
      const btn = open;
      hide();
      muted = true;
      btn.focus();
      muted = false;
    }
  });

  async function reload() {
    try {
      dict = await cfg.load(cfg.lang());
    } catch {
      dict = {};
    }
    if (open) show(open, pinned);
  }

  attach();
  apply();
  const ready = reload();
  return {
    ready,
    attach,
    reload,
    isOn: () => on,
    set(next) {
      on = Boolean(next);
      saveTips(storage, on);
      apply();
      if (!on) hide();
    },
  };
}
