// The Preferences tab of Account: the quick switches of the top bar and the
// preferences of the account in one place. Every control calls the same
// function as its switch in the top bar, so the browser copy, the account and
// the page agree, and a change made in the top bar shows here too. No DOM work
// at import time, so node --test can load it.

export const START_STORE_KEY = "dpistack.start";

// The screens of the menu, in its order, with the names the menu shows.
export const SCREENS = [
  ["overview", "Overview"], ["alerts", "Alerts"], ["events", "Events"], ["traffic", "Traffic"], ["network", "Network"],
  ["metrics", "Metrics"], ["history", "History"], ["rules", "Rules"], ["exceptions", "Exceptions"], ["ips", "Mode"],
  ["tests", "Tests"], ["components", "Components"], ["logs", "Logs"], ["backups", "Backups"], ["configs", "Configs"],
  ["settings", "Settings"], ["audit", "Audit"], ["ai", "AI"], ["security", "Security"], ["account", "Account"],
];

// startOptions lists the screens a person can start on, in the order of the
// menu: [code, name] of every screen that visible(code) allows.
export function startOptions(visible) {
  return SCREENS.filter(([code]) => visible(code));
}

// startView is the screen of the preference when the person may use it, else "".
export function startView(storage, views, visible) {
  let v = "";
  try {
    v = storage.getItem(START_STORE_KEY) || "";
  } catch {
    return "";
  }
  return views.includes(v) && visible(v) ? v : "";
}

// The time ranges, as this tab names them (the top bar says "Range: each screen").
export const RANGES = [
  ["screen", "Each screen has its own"],
  ["1h", "Last hour"],
  ["6h", "Last 6 hours"],
  ["24h", "Last 24 hours"],
  ["7d", "Last 7 days"],
];

// fill makes the options of a select from [code, name] pairs and selects one.
function fill(doc, select, pairs, selected) {
  select.replaceChildren(
    ...pairs.map(([code, name]) => {
      const o = doc.createElement("option");
      o.value = code;
      o.textContent = name;
      return o;
    }),
  );
  select.value = selected;
}

// start wires the controls. cfg: doc, els {lang, theme, start, range, tips, tour},
// langs [{code,name}], themes [{code,name}], ranges [[code,name]], screens [[code,name]],
// and get/set functions for each, onLang(fn), onRange(fn), replay().
export function start(cfg) {
  const { doc, els } = cfg;
  const pairs = (list) => list.map((o) => [o.code, o.name]);
  fill(doc, els.lang, pairs(cfg.langs), cfg.lang());
  fill(doc, els.theme, pairs(cfg.themes), cfg.theme());
  fill(doc, els.range, cfg.ranges, cfg.range());
  fill(doc, els.start, cfg.screens, cfg.startScreen());
  els.tips.checked = cfg.tips();

  let alive = true; // i18n.onChange has no way to remove a listener, so a stopped tab ignores it
  const show = () => {
    if (!alive) return;
    els.lang.value = cfg.lang();
    els.theme.value = cfg.theme();
    els.range.value = cfg.range();
    els.start.value = cfg.startScreen();
    els.tips.checked = cfg.tips();
  };
  const onLang = () => cfg.setLang(els.lang.value);
  const onTheme = () => cfg.setTheme(els.theme.value);
  const onRange = () => cfg.setRange(els.range.value);
  const onStart = () => cfg.setStart(els.start.value);
  const onTips = () => cfg.setTips(els.tips.checked);
  const onTour = () => cfg.replay();
  els.lang.addEventListener("change", onLang);
  els.theme.addEventListener("change", onTheme);
  els.range.addEventListener("change", onRange);
  els.start.addEventListener("change", onStart);
  els.tips.addEventListener("change", onTips);
  els.tour.addEventListener("click", onTour);
  // a change from the top bar shows here at once
  const stopLang = cfg.onLang(show);
  const stopRange = cfg.onRange(show);
  return {
    show,
    stop() {
      alive = false;
      els.lang.removeEventListener("change", onLang);
      els.theme.removeEventListener("change", onTheme);
      els.range.removeEventListener("change", onRange);
      els.start.removeEventListener("change", onStart);
      els.tips.removeEventListener("change", onTips);
      els.tour.removeEventListener("click", onTour);
      if (typeof stopLang === "function") stopLang();
      if (typeof stopRange === "function") stopRange();
    },
  };
}
