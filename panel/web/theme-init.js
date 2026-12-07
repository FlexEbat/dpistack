// Applies the chosen theme before the first paint, so the page does not flash
// in the other theme. A classic script: the content security policy of the
// panel allows scripts of its own origin only. The rest is modules/theme.js.
try {
  var pref = localStorage.getItem("dpistack.theme");
  if (pref === "light" || pref === "dark") document.documentElement.dataset.theme = pref;
} catch (e) {
  // Storage may be blocked; the system theme is then used.
}
