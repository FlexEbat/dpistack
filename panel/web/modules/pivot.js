// The pivot menu: an address, a domain, a rule number or an application is a
// small button; a click opens one menu with what can be done with it. In this
// part the menu searches the events for the value and copies it. Every item is
// a call that exists. No DOM work at import time, so node --test can load it.

import { domainOf } from "./events-model.js";
import { place } from "./help.js";

const SEARCH = {
  ip: "Search events with this address",
  domain: "Search events with this domain",
  sid: "Search events with this rule",
  app: "Search events with this application",
};

// queryFor is the line of the search box that finds the value again.
export function queryFor(kind, value) {
  const v = String(value);
  const word = /\s/.test(v) ? `"${v}"` : v;
  if (kind === "ip") return `ip:${v}`;
  if (kind === "domain") return `domain:${word}`;
  if (kind === "sid") return `sid:${v}`;
  if (kind === "app") return `app:${word}`;
  return word;
}

// itemsFor lists the items of the menu of a kind; an unknown kind has none.
export function itemsFor(kind) {
  if (!SEARCH[kind]) return [];
  return [
    { id: "search", label: SEARCH[kind] },
    { id: "copy", label: "Copy" },
  ];
}

// pivotsOf lists what an event is about, in the order a person reads it.
export function pivotsOf(e) {
  const out = [];
  const add = (kind, value) => {
    if (value !== undefined && value !== null && String(value) !== "" && !out.some((p) => p.kind === kind && p.value === String(value))) out.push({ kind, value: String(value) });
  };
  if (!e) return out;
  add("ip", e.src_ip);
  add("ip", e.dest_ip);
  if (e.alert && Number.isInteger(e.alert.signature_id)) add("sid", e.alert.signature_id);
  add("domain", domainOf(e));
  add("app", e.app_proto);
  return out;
}

// chip makes the button for a value; start opens the menu when it is clicked.
export function chip(doc, kind, value, text) {
  const b = doc.createElement("button");
  b.type = "button";
  b.className = "pivot-chip";
  b.dataset.pivot = kind + ":" + value;
  b.setAttribute("aria-haspopup", "menu");
  b.setAttribute("aria-expanded", "false");
  b.textContent = text === undefined ? String(value) : text;
  return b;
}

// copyText puts the text on the clipboard; a page without the clipboard API
// (plain http on a local network) falls back to a hidden field.
export async function copyText(doc, nav, text) {
  try {
    if (nav && nav.clipboard && nav.clipboard.writeText) {
      await nav.clipboard.writeText(text);
      return true;
    }
  } catch {
    // fall through to the field
  }
  try {
    const ta = doc.createElement("textarea");
    ta.value = text;
    ta.setAttribute("readonly", "");
    ta.className = "visually-hidden";
    doc.body.appendChild(ta);
    ta.select();
    const ok = doc.execCommand("copy");
    ta.remove();
    return Boolean(ok);
  } catch {
    return false;
  }
}

// start wires the menu. cfg: doc, onSearch(line), copy(text).
export function start(cfg) {
  const { doc } = cfg;
  const root = doc.documentElement;
  const menu = doc.createElement("div");
  menu.id = "pivot-menu";
  menu.className = "menu-pop pivot-menu";
  menu.setAttribute("role", "menu");
  menu.hidden = true;
  doc.body.appendChild(menu);
  let open = null;

  const chipOf = (event) => (event.target && event.target.closest ? event.target.closest(".pivot-chip") : null);

  function close(focus) {
    if (!open) return;
    const btn = open;
    open = null;
    menu.hidden = true;
    btn.setAttribute("aria-expanded", "false");
    if (focus) btn.focus();
  }

  function show(btn) {
    const at = btn.dataset.pivot.indexOf(":");
    const kind = btn.dataset.pivot.slice(0, at);
    const value = btn.dataset.pivot.slice(at + 1);
    const items = itemsFor(kind);
    if (!items.length) return;
    close(false);
    open = btn;
    menu.replaceChildren();
    for (const item of items) {
      const b = doc.createElement("button");
      b.type = "button";
      b.setAttribute("role", "menuitem");
      b.dataset.item = item.id;
      b.textContent = item.label;
      b.addEventListener("click", () => {
        close(true);
        if (item.id === "search") cfg.onSearch(queryFor(kind, value));
        else if (item.id === "copy") cfg.copy(value);
      });
      menu.appendChild(b);
    }
    menu.hidden = false;
    btn.setAttribute("aria-expanded", "true");
    const pos = place(btn.getBoundingClientRect(), { w: menu.offsetWidth, h: menu.offsetHeight }, { width: root.clientWidth, height: root.clientHeight });
    menu.style.left = pos.left + "px";
    menu.style.top = pos.top + "px";
    if (menu.firstChild && menu.firstChild.focus) menu.firstChild.focus();
  }

  doc.addEventListener("click", (event) => {
    const btn = chipOf(event);
    if (btn) {
      event.preventDefault();
      if (open === btn) close(false);
      else show(btn);
    } else if (open && !menu.contains(event.target)) close(false);
  });
  doc.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && open) close(true);
  });
  // the menu is fixed to the window, so a page that moves under it would leave it behind
  for (const type of ["scroll", "resize"]) (cfg.win || globalThis.window || doc).addEventListener(type, () => close(false), { capture: true, passive: true });
  return { close };
}
