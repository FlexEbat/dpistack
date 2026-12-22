// The menus of the top bar. The bar itself carries six controls: the user
// menu, the help menu, the link to GitHub, the version, the language menu and
// the theme switch; what the host, the state and the mode say is on the screens that
// own them. No DOM work at import time, so node --test can load it.

// moveIndex is the item that an arrow key reaches in a menu of n items.
export function moveIndex(index, n, key) {
  if (n <= 0) return -1;
  if (key === "Home") return 0;
  if (key === "End") return n - 1;
  if (key === "ArrowDown") return (index + 1) % n;
  if (key === "ArrowUp") return (index - 1 + n) % n;
  return index;
}

// langItems is what the language menu draws: one row for each language, the
// one that is on marked.
export function langItems(options, current) {
  return options.map((o) => ({ code: o.code, tag: o.tag, name: o.name, checked: o.code === current }));
}

// Position relative to the trigger after the toolbar has wrapped. Keep the
// nearest edge inside the viewport, including when a short screen rotates.
export function menuOffset(left, width, viewport) {
  return Math.max(8, Math.min(left, viewport - width - 8)) - left;
}

function fitMenu(doc, btn, menu) {
  const win = doc.defaultView;
  if (!win) return;
  const place = () => {
    menu.style.translate = "";
    menu.style.maxHeight = "";
    const box = menu.getBoundingClientRect();
    const trigger = btn.getBoundingClientRect();
    const dx = menuOffset(box.left, box.width, doc.documentElement.clientWidth);
    const below = win.innerHeight - box.top - 8;
    const above = trigger.top - 16;
    const up = below < box.height && above > below;
    menu.style.maxHeight = Math.max(0, up ? above : below) + "px";
    const dy = up ? trigger.top - 8 - menu.offsetHeight - box.top : 0;
    menu.style.translate = dx + "px " + dy + "px";
  };
  return (open) => {
    if (open) {
      place();
      win.addEventListener("resize", place);
      win.addEventListener("scroll", place);
    } else {
      win.removeEventListener("resize", place);
      win.removeEventListener("scroll", place);
    }
  };
}

// popMenu wires a button and its menu: open and close, Escape and a click
// outside close it and give the focus back to the button.
export function popMenu(doc, buttonId, menuId) {
  const btn = doc.getElementById(buttonId);
  const menu = doc.getElementById(menuId);
  if (!btn || !menu) return { close() {} };
  const fit = fitMenu(doc, btn, menu);
  const set = (open) => {
    menu.hidden = !open;
    fit?.(open);
    btn.setAttribute("aria-expanded", String(open));
  };
  btn.addEventListener("click", () => set(menu.hidden));
  doc.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && !menu.hidden) {
      set(false);
      btn.focus();
    }
  });
  doc.addEventListener("click", (event) => {
    if (!menu.hidden && !menu.contains(event.target) && !btn.contains(event.target)) set(false);
  });
  return { close: () => set(false) };
}

// userMenu is the menu of the signed-in account.
export const userMenu = (doc = document) => popMenu(doc, "user-btn", "user-menu");

// helpMenu is the menu of the ? button: the page tips on or off, and the
// documentation. tips is { isOn(), set(on) } from help.js.
export function helpMenu(doc, tips) {
  const menu = popMenu(doc, "help-btn", "help-menu");
  const row = doc.getElementById("help-tips");
  if (!row) return menu;
  const mark = () => row.setAttribute("aria-checked", String(tips.isOn()));
  mark();
  row.addEventListener("click", () => {
    tips.set(!tips.isOn());
    mark();
  });
  return menu;
}

// choiceMenu turns each anchor (a button and room for its menu) into a menu of
// choices. A click on the button opens the menu and changes nothing; a click on
// a row makes the choice, closes the menu and gives the focus back to the
// button. Escape and a click outside close it; ArrowDown opens it from the
// button; arrow keys, Home and End move between the rows.
//   anchor   selector of the element that holds the button
//   button   selector of the button inside it
//   cls      the class of the menu, beside menu-pop
//   label    the accessible name of the menu (English, translated with the page)
//   rows     [{ code, parts: [text, ...] }]; each part is one span of the row
//   noI18n   true when the texts are names in their own language
//   current() the code that is on; select(code) makes the choice
//   onChange(fn) calls fn when the choice is changed from elsewhere
export function choiceMenu(doc, cfg) {
  const parts = [];
  for (const anchor of doc.querySelectorAll(cfg.anchor)) {
    const btn = anchor.querySelector(cfg.button);
    if (!btn) continue;
    const menu = doc.createElement("div");
    menu.className = "menu-pop choice-pop " + cfg.cls;
    menu.setAttribute("role", "menu");
    menu.setAttribute("aria-label", cfg.label);
    if (cfg.noI18n) menu.setAttribute("data-no-i18n", "");
    menu.hidden = true;
    const rows = [];
    for (const item of cfg.rows) {
      const row = doc.createElement("button");
      row.type = "button";
      row.setAttribute("role", "menuitemradio");
      row.dataset.choice = item.code;
      for (const [n, text] of item.parts.entries()) {
        const span = doc.createElement("span");
        if (item.parts.length > 1 && n === 0) span.className = "choice-tag";
        span.textContent = text;
        row.appendChild(span);
      }
      row.addEventListener("click", async () => {
        await cfg.select(item.code);
        mark();
        set(false);
        btn.focus();
      });
      menu.appendChild(row);
      rows.push({ row, code: item.code });
    }
    anchor.appendChild(menu);
    const mark = () => {
      for (const r of rows) r.row.setAttribute("aria-checked", String(r.code === cfg.current()));
    };
    const fit = fitMenu(doc, btn, menu);
    const set = (open) => {
      menu.hidden = !open;
      fit?.(open);
      btn.setAttribute("aria-expanded", String(open));
      if (open) {
        mark();
        const on = rows.find((r) => r.code === cfg.current());
        (on || rows[0]).row.focus();
      }
    };
    btn.addEventListener("click", () => set(menu.hidden));
    btn.addEventListener("keydown", (event) => {
      if (event.key === "ArrowDown" && menu.hidden) {
        event.preventDefault();
        set(true);
      }
    });
    menu.addEventListener("keydown", (event) => {
      const at = rows.findIndex((r) => r.row === doc.activeElement);
      const to = moveIndex(at, rows.length, event.key);
      if (to !== at && to >= 0) {
        event.preventDefault();
        rows[to].row.focus();
      }
    });
    parts.push({ btn, menu, set, mark });
  }
  doc.addEventListener("keydown", (event) => {
    if (event.key !== "Escape") return;
    for (const p of parts) {
      if (!p.menu.hidden) {
        p.set(false);
        p.btn.focus();
      }
    }
  });
  doc.addEventListener("click", (event) => {
    for (const p of parts) {
      if (!p.menu.hidden && !p.menu.contains(event.target) && !p.btn.contains(event.target)) p.set(false);
    }
  });
  if (cfg.onChange) cfg.onChange(() => parts.forEach((p) => p.mark()));
  return { close: () => parts.forEach((p) => p.set(false)) };
}

// langMenu is the menu of languages: the country letters and the name of each
// language in its own language (not translated). lang is { options, current(),
// select(code), onChange(fn) }, which i18n.js provides.
export function langMenu(doc, lang) {
  return choiceMenu(doc, {
    anchor: "[data-lang-anchor]",
    button: "[data-lang-switch]",
    cls: "lang-pop",
    label: "Language",
    noI18n: true,
    rows: langItems(lang.options, lang.current()).map((o) => ({ code: o.code, parts: [o.tag, o.name] })),
    current: lang.current,
    select: lang.select,
    onChange: lang.onChange,
  });
}

// themeMenu is the menu of themes: the system's, light and dark. The names are
// plain page text and are translated. theme is { options, current(), select(code) }.
export function themeMenu(doc, theme) {
  return choiceMenu(doc, {
    anchor: "[data-theme-anchor]",
    button: "[data-theme-switch]",
    cls: "theme-pop",
    label: "Theme",
    rows: theme.options.map((o) => ({ code: o.code, parts: [o.name] })),
    current: theme.current,
    select: theme.select,
  });
}
