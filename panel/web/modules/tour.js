// The guided tour of the first sign in: at most nine short steps, each lights one
// item of the side menu and explains it in a small card next to it. The card
// is not a modal: nothing behind it is blocked, Escape or "Skip the tour" ends
// it, and it skips the screens that the account may not see. No DOM work at
// import time, so node --test can load it.

import { TIPS_KEY } from "./help.js";

export const TOUR_KEY = "dpistack.tour";
export { TIPS_KEY };
export const MAX_WORDS = 25;

export const STEPS = [
  { view: "overview", title: "Overview", text: "Start here: the state of the stack, the traffic of the last hours and what needs your attention." },
  { view: "alerts", title: "Alerts", text: "New alerts wait here. Open one to see why it fired, who it involves and what to do next." },
  { view: "events", title: "Events", text: "Every event Suricata wrote. Search them, filter them, and click an address or a rule number to pivot." },
  { view: "traffic", title: "Traffic", text: "Who talks to whom, with which application and how much. Network shows the path traffic takes to the sensor." },
  { view: "metrics", title: "Insights", text: "Charts of the host and the stack over time; History keeps the daily totals for longer." },
  { view: "rules", title: "Protect", text: "Choose rule sets, switch rules off, add exceptions and, in IPS mode, block hosts." },
  { view: "tests", title: "Verify", text: "Run tests that prove detection works and see their result." },
  { view: "components", title: "Platform", text: "The installed parts, their logs, backups and configuration files, with the state of each." },
  { view: "settings", title: "Admin", text: "Settings, the audit trail, security checks and your own account live here." },
];

// stepsFor keeps the steps whose menu item the person can see.
export const stepsFor = (visible) => STEPS.filter((s) => visible(s.view));

// done says whether the tour was shown or skipped before.
export function done(storage) {
  try {
    return storage.getItem(TOUR_KEY) === "done";
  } catch {
    return false;
  }
}

export function markDone(storage) {
  try {
    storage.setItem(TOUR_KEY, "done");
  } catch {
    // the account preference still remembers it
  }
}

// card puts the card beside the lit item, kept inside the window.
export function card(rect, box, win, gap = 16) {
  const left = Math.min(rect.right + gap, Math.max(8, win.width - box.w - 8));
  const top = Math.max(8, Math.min(rect.top - 8, win.height - box.h - 8));
  return { left, top };
}

// create({doc, onEnd}) returns { start(visible), running(), stop() }.
export function create(cfg) {
  const { doc } = cfg;
  let box = null;
  let steps = [];
  let at = 0;
  let lit = null;
  let before = null;

  const button = (text, onClick) => {
    const b = doc.createElement("button");
    b.type = "button";
    b.textContent = text;
    b.addEventListener("click", onClick);
    return b;
  };

  function unlight() {
    if (lit) lit.classList.remove("tour-lit");
    lit = null;
  }

  function end() {
    if (!box) return;
    unlight();
    box.remove();
    box = null;
    delete doc.body.dataset.tour;
    if (before && before.focus) before.focus();
    before = null;
    cfg.onEnd();
  }

  function render() {
    unlight();
    const step = steps[at];
    const target = doc.querySelector(`button[data-view="${step.view}"]`);
    if (target) {
      lit = target;
      target.classList.add("tour-lit");
    }
    const last = at === steps.length - 1;
    box.replaceChildren();
    const count = doc.createElement("p");
    count.className = "tour-count muted";
    count.textContent = `${at + 1} of ${steps.length}`;
    const title = doc.createElement("h2");
    title.id = "tour-title";
    title.textContent = step.title;
    const text = doc.createElement("p");
    text.textContent = step.text;
    const row = doc.createElement("div");
    row.className = "toolbar";
    const back = button("Back", () => {
      at -= 1;
      render();
    });
    back.hidden = at === 0;
    const next = button(last ? "Done" : "Next", () => {
      if (last) end();
      else {
        at += 1;
        render();
      }
    });
    const skip = button("Skip the tour", end);
    skip.className = "tour-skip";
    row.append(back, next, skip);
    box.append(count, title, text, row);
    if (target && target.getBoundingClientRect) {
      const pos = card(target.getBoundingClientRect(), { w: box.offsetWidth || 320, h: box.offsetHeight || 160 }, { width: doc.documentElement.clientWidth, height: doc.documentElement.clientHeight });
      box.style.left = pos.left + "px";
      box.style.top = pos.top + "px";
    }
    next.focus();
  }

  doc.addEventListener("keydown", (event) => {
    if (!box) return;
    if (event.key === "Escape") {
      event.preventDefault();
      end();
    } else if (event.key === "Tab") {
      // the focus stays in the card only while the tour is open
      const items = [...box.querySelectorAll("button")].filter((b) => !b.hidden);
      if (!items.length) return;
      const first = items[0];
      const lastItem = items[items.length - 1];
      if (event.shiftKey && doc.activeElement === first) {
        event.preventDefault();
        lastItem.focus();
      } else if (!event.shiftKey && doc.activeElement === lastItem) {
        event.preventDefault();
        first.focus();
      }
    }
  });

  return {
    running: () => box !== null,
    // start opens the tour with the steps of the screens that visible(view) allows.
    start(visible) {
      if (box) return false;
      steps = stepsFor(visible);
      if (!steps.length) return false;
      at = 0;
      before = doc.activeElement;
      box = doc.createElement("div");
      box.id = "tour";
      box.className = "tour";
      box.setAttribute("role", "dialog");
      box.setAttribute("aria-modal", "false");
      box.setAttribute("aria-labelledby", "tour-title");
      doc.body.appendChild(box);
      doc.body.dataset.tour = "1";
      render();
      return true;
    },
    stop: end,
  };
}
