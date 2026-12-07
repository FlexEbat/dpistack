// The menus of the top bar. The bar itself carries five controls: the user
// menu, the link to GitHub, the version, the language menu and the theme
// switch; what the host, the state and the mode say is on the screens that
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

// userMenu wires the button of the user menu: open and close, Escape and a
// click outside close it and give the focus back to the button.
export function userMenu(doc = document) {
  const btn = doc.getElementById("user-btn");
  const menu = doc.getElementById("user-menu");
  if (!btn || !menu) return { close() {} };
  const set = (open) => {
    menu.hidden = !open;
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

// langMenu turns each [data-lang-anchor] (a language button and room for its
// menu) into a menu of languages. A click on the button opens the menu and
// changes nothing; a click on a language changes it, closes the menu and gives
// the focus back to the button. The names are written in their own language and
// are not translated (data-no-i18n). lang is { options, current(), select(code),
// onChange(fn) }, which i18n.js provides.
export function langMenu(doc, lang) {
  const parts = [];
  for (const anchor of doc.querySelectorAll("[data-lang-anchor]")) {
    const btn = anchor.querySelector("[data-lang-switch]");
    if (!btn) continue;
    const menu = doc.createElement("div");
    menu.className = "menu-pop lang-pop";
    menu.setAttribute("role", "menu");
    menu.setAttribute("aria-label", "Language");
    menu.setAttribute("data-no-i18n", "");
    menu.hidden = true;
    const rows = [];
    for (const item of langItems(lang.options, lang.current())) {
      const row = doc.createElement("button");
      row.type = "button";
      row.setAttribute("role", "menuitemradio");
      row.dataset.lang = item.code;
      const tag = doc.createElement("span");
      tag.className = "lang-tag";
      tag.textContent = item.tag;
      const name = doc.createElement("span");
      name.textContent = item.name;
      row.append(tag, name);
      row.addEventListener("click", async () => {
        await lang.select(item.code);
        set(false);
        btn.focus();
      });
      menu.appendChild(row);
      rows.push({ row, code: item.code });
    }
    anchor.appendChild(menu);
    const mark = () => {
      for (const r of rows) r.row.setAttribute("aria-checked", String(r.code === lang.current()));
    };
    const set = (open) => {
      menu.hidden = !open;
      btn.setAttribute("aria-expanded", String(open));
      if (open) {
        mark();
        const on = rows.find((r) => r.code === lang.current());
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
  lang.onChange(() => parts.forEach((p) => p.mark()));
  return { close: () => parts.forEach((p) => p.set(false)) };
}
