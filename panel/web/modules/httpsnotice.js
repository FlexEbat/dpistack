// The notice that recommends HTTPS: a pop-up over the dashboard with a blurred
// background, shown when the page was not opened over HTTPS. Its button works
// after a countdown of three seconds, and nothing else closes it.

export const NOTICE_SECONDS = 3;

// needsNotice is true for every protocol except https: (a panel that sits
// behind a proxy is judged by what the browser sees, which is the address).
export function needsNotice(protocol) {
  return protocol !== "https:";
}

// buttonLabel is the text of the button: the seconds left, then plain.
export function buttonLabel(left) {
  return left > 0 ? `I understand (${left})` : "I understand";
}

// createNotice wires the dialog and its button. show() opens it once per page
// load, which is once per reload of the dashboard; it does nothing over HTTPS.
// The countdown is read from the clock, not counted in ticks: a page that was
// busy runs its late timers one after the other, and that must not shorten the
// three seconds. The timer and the clock are parameters so a test does not have
// to wait.
export function createNotice({
  dialog,
  button,
  protocol,
  setTimer = setInterval,
  clearTimer = clearInterval,
  now = () => performance.now(),
  seconds = NOTICE_SECONDS,
}) {
  let shown = false;
  let acknowledged = false;
  let deadline = 0;
  let timer = null;

  const remaining = () => (shown ? Math.max(0, Math.ceil((deadline - now()) / 1000)) : 0);
  const paint = () => {
    const left = remaining();
    button.disabled = left > 0;
    button.textContent = buttonLabel(left);
  };
  const open = () => {
    if (!dialog.open) dialog.showModal();
  };

  // Escape would close a dialog; the button is the only way.
  dialog.addEventListener("cancel", (event) => event.preventDefault());
  // A browser may close it anyway (Escape pressed again and again): it opens
  // again until the button was used. The change of the open attribute is seen
  // in the same turn, before anything is painted, while the close event may
  // come much later; the event stays as the second way.
  const reopen = () => {
    if (!shown || acknowledged) return;
    open();
    // and once more on the next turn, in case the browser was still in the
    // middle of closing it when this ran
    setTimeout(() => {
      if (!acknowledged) open();
    }, 0);
  };
  dialog.addEventListener("close", reopen);
  if (typeof MutationObserver === "function" && typeof Node === "function" && dialog instanceof Node) {
    new MutationObserver(reopen).observe(dialog, { attributes: true, attributeFilter: ["open"] });
  }
  button.addEventListener("click", () => {
    if (remaining() > 0) return;
    acknowledged = true;
    dialog.close();
  });

  return {
    show() {
      if (shown || !needsNotice(protocol)) return false;
      shown = true;
      deadline = now() + seconds * 1000;
      paint();
      open();
      timer = setTimer(() => {
        paint();
        if (remaining() <= 0) clearTimer(timer);
      }, 250);
      return true;
    },
  };
}
