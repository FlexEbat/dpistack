import test from "node:test";
import assert from "node:assert/strict";
import { needsNotice, buttonLabel, createNotice, NOTICE_SECONDS } from "../modules/httpsnotice.js";

// A dialog and a button that remember what was done to them.
function fakes() {
  const listeners = { dialog: {}, button: {} };
  const dialog = {
    open: false,
    opened: 0,
    addEventListener: (name, fn) => (listeners.dialog[name] = fn),
    showModal() {
      this.open = true;
      this.opened += 1;
    },
    close() {
      this.open = false;
      listeners.dialog.close?.();
    },
  };
  const button = { disabled: false, textContent: "", addEventListener: (name, fn) => (listeners.button[name] = fn) };
  let tick = null;
  let cleared = false;
  let clock = 1000; // ms; a test moves it
  return {
    clock: { now: () => clock, advance: (ms) => (clock += ms) },
    dialog,
    button,
    listeners,
    timer: { set: (fn) => ((tick = fn), 1), clear: () => (cleared = true), tick: () => tick(), cleared: () => cleared },
  };
}
const make = (f, protocol = "http:") =>
  createNotice({ dialog: f.dialog, button: f.button, protocol, setTimer: f.timer.set, clearTimer: f.timer.clear, now: f.clock.now });

test("only an address that is not https asks for the notice", () => {
  assert.equal(needsNotice("http:"), true);
  assert.equal(needsNotice("https:"), false);
  assert.equal(needsNotice("file:"), true);
});

test("the button counts the seconds down and then says it plainly", () => {
  assert.equal(NOTICE_SECONDS, 3);
  assert.equal(buttonLabel(3), "I understand (3)");
  assert.equal(buttonLabel(1), "I understand (1)");
  assert.equal(buttonLabel(0), "I understand");
});

test("over https nothing is shown", () => {
  const f = fakes();
  assert.equal(make(f, "https:").show(), false);
  assert.equal(f.dialog.open, false);
});

test("it opens at once as a modal, with the button off and three seconds on it", () => {
  const f = fakes();
  assert.equal(make(f).show(), true);
  assert.equal(f.dialog.open, true);
  assert.equal(f.button.disabled, true);
  assert.equal(f.button.textContent, "I understand (3)");
});

test("the button cannot close it before the three seconds are over", () => {
  const f = fakes();
  make(f).show();
  f.clock.advance(1000);
  f.timer.tick();
  f.clock.advance(1000);
  f.timer.tick();
  assert.equal(f.button.textContent, "I understand (1)");
  f.listeners.button.click();
  assert.equal(f.dialog.open, true, "two seconds are not three");
  f.clock.advance(1000);
  f.timer.tick();
  assert.equal(f.button.disabled, false);
  assert.equal(f.button.textContent, "I understand");
  assert.equal(f.timer.cleared(), true, "the timer stops at zero");
  f.listeners.button.click();
  assert.equal(f.dialog.open, false);
});

test("late timers that run one after the other do not shorten the three seconds", () => {
  const f = fakes();
  make(f).show();
  // a busy page: five ticks arrive together, but only a second has passed
  f.clock.advance(1000);
  for (let i = 0; i < 5; i++) f.timer.tick();
  assert.equal(f.button.disabled, true);
  assert.equal(f.button.textContent, "I understand (2)");
  f.listeners.button.click();
  assert.equal(f.dialog.open, true);
});

test("the button is refused before the deadline even when no timer has run", () => {
  const f = fakes();
  make(f).show();
  f.button.disabled = false; // a page that was changed by hand
  f.clock.advance(2999);
  f.listeners.button.click();
  assert.equal(f.dialog.open, true);
  f.clock.advance(1);
  f.listeners.button.click();
  assert.equal(f.dialog.open, false, "at three seconds the click counts, with or without a tick");
});

test("Escape does not close it, and a browser that closes it anyway sees it open again", () => {
  const f = fakes();
  make(f).show();
  let prevented = false;
  f.listeners.dialog.cancel({ preventDefault: () => (prevented = true) });
  assert.equal(prevented, true);
  f.dialog.close(); // the browser closed it by itself
  assert.equal(f.dialog.open, true);
  assert.equal(f.dialog.opened, 2);
});

test("after the button it stays closed, and a second show in the same page does nothing", () => {
  const f = fakes();
  const n = make(f);
  n.show();
  f.clock.advance(3000);
  f.timer.tick();
  f.listeners.button.click();
  assert.equal(f.dialog.open, false);
  assert.equal(n.show(), false, "a reload makes a new page and a new notice; the same page shows it once");
  assert.equal(f.dialog.open, false);
});
