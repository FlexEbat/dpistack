// Opens every screen of the panel at three widths in headless Chromium, writes
// a screenshot of each and fails when a screen scrolls sideways or the page
// throws. It also drives the HTTPS notice, which the plain http address shows. Usage: node check.mjs <panel url> <output directory>
import fs from "node:fs";
import chromium from "@sparticuz/chromium";
import puppeteer from "puppeteer-core";

const [url = "http://127.0.0.1:9800/", out = "shots"] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });

const WIDTHS = [
  [390, 844],
  [768, 1024],
  [1440, 900],
];
const VIEWS = ["overview", "network", "traffic", "events", "metrics", "alerts", "rules", "exceptions", "ips", "components", "logs", "tests", "backups", "configs", "settings", "history", "audit", "security", "account"];

const browser = await puppeteer.launch({
  args: [...chromium.args, "--no-sandbox"],
  executablePath: await chromium.executablePath(),
  headless: "shell",
});
const page = await browser.newPage();
const problems = [];
// The notice stamps its own opening and the moment its button starts to work,
// so the three seconds are measured in the page and not by this script.
await page.evaluateOnNewDocument(() => {
  const orig = HTMLDialogElement.prototype.showModal;
  HTMLDialogElement.prototype.showModal = function () {
    const first = this.id === "https-notice" && window.__noticeOpenedAt === undefined;
    if (first) window.__noticeOpenedAt = performance.now();
    const result = orig.call(this);
    if (first) {
      const b = this.querySelector("#https-notice-ok");
      window.__noticeFirst = { disabled: b.disabled, text: b.textContent };
    }
    return result;
  };
  window.addEventListener("DOMContentLoaded", () => {
    const b = document.querySelector("#https-notice-ok");
    new MutationObserver(() => {
      if (!b.disabled && window.__noticeEnabledAt === undefined) window.__noticeEnabledAt = performance.now();
    }).observe(b, { attributes: true, attributeFilter: ["disabled"] });
  });
});
// UI_SYSTEM=1 opens the folded system metrics of the Overview; UI_FULL=1 takes the whole page, not the first screen.
if (process.env.UI_SYSTEM) await page.evaluateOnNewDocument(() => localStorage.setItem("dpistack.overview.system", "1"));
page.on("console", (m) => {
  if (/Content Security Policy|violates the following/i.test(m.text())) problems.push(`CSP: ${m.text().slice(0, 90)} at ${m.location().url}:${m.location().lineNumber}:${m.location().columnNumber}`);
});
page.on("pageerror", (e) => problems.push(`script error: ${e.message}`));

await page.setViewport({ width: 1440, height: 900 });
await page.goto(url, { waitUntil: "networkidle0" });
// the sign-in page, at the widest and the narrowest width
await page.screenshot({ path: `${out}/login-1440.png` });
await page.setViewport({ width: 390, height: 844 });
await page.screenshot({ path: `${out}/login-390.png` });
await page.setViewport({ width: 1440, height: 900 });
await page.type("#password", "correct horse");
await page.click("#login-form button[type=submit]");

// The HTTPS notice: this check opens the panel over plain http, so it must
// appear over the dashboard, with its button off and counting down, survive
// Escape, work no earlier than three seconds after it opened and then close with the button, and appear
// again after a reload. Only then do the screens get their turn.
async function useNotice(label) {
  await page.waitForSelector("#https-notice[open]", { timeout: 60000 });
  // the state at the moment it opened, taken in the page, and the blur of its background
  const first = await page.evaluate(() => ({
    ...window.__noticeFirst,
    blur: getComputedStyle(document.querySelector("#https-notice"), "::backdrop").backdropFilter,
  }));
  if (!first.disabled || !/^I understand \(\d\)$/.test(first.text)) problems.push(`${label}: the notice button must start disabled with a countdown, it was ${JSON.stringify(first)}`);
  if (!/blur/.test(first.blur)) problems.push(`${label}: the background of the notice is not blurred (${first.blur})`);
  for (let k = 0; k < 4; k++) await page.keyboard.press("Escape"); // the browser gives in after two
  if (!(await page.evaluate(() => document.querySelector("#https-notice").open))) problems.push(`${label}: Escape closed the notice`);
  // One step in the page, so a slow browser cannot let the three seconds pass
  // between looking and clicking: a click while the button is off does nothing.
  const early = await page.evaluate(() => {
    const b = document.querySelector("#https-notice-ok");
    const wasOff = b.disabled;
    b.click();
    return { wasOff, open: document.querySelector("#https-notice").open };
  });
  if (early.wasOff && !early.open) problems.push(`${label}: a click on the disabled button closed the notice`);
  if (label === "first load") await page.screenshot({ path: `${out}/https-notice.png` });
  await page.waitForFunction(() => !document.querySelector("#https-notice-ok").disabled, { timeout: 60000 });
  const t = await page.evaluate(() => [window.__noticeOpenedAt, window.__noticeEnabledAt, performance.now()]);
  const waited = t[1] - t[0];
  if (!(waited >= 2900)) problems.push(`${label}: the button worked ${Math.round(waited)} ms after the notice opened (opened ${Math.round(t[0])}, enabled ${Math.round(t[1])}, now ${Math.round(t[2])}), three seconds were asked`);
  const text = await page.evaluate(() => document.querySelector("#https-notice-ok").textContent);
  if (text !== "I understand") problems.push(`${label}: the button says ${JSON.stringify(text)} when it works`);
  const state = await page.evaluate(() => {
    const d = document.querySelector("#https-notice");
    const r = document.querySelector("#https-notice-ok").getBoundingClientRect();
    return { open: d.open, display: getComputedStyle(d).display, w: Math.round(r.width), h: Math.round(r.height) };
  });
  if (!state.open || !state.w) {
    problems.push(`${label}: the notice was gone before its button was used: ${JSON.stringify(state)}`);
    return;
  }
  await page.click("#https-notice-ok");
  await page.waitForFunction(() => !document.querySelector("#https-notice").open, { timeout: 3000 });
}
await useNotice("first load");
await page.reload({ waitUntil: "domcontentloaded" });
await useNotice("after a reload");
await new Promise((r) => setTimeout(r, 2500));

for (const [w, h] of WIDTHS) {
  await page.setViewport({ width: w, height: h });
  for (const v of VIEWS) {
    const found = await page.evaluate((v) => {
      const b = document.querySelector(`button[data-view="${v}"]`);
      if (b) b.click();
      return !!b;
    }, v);
    if (!found) continue; // a screen that this build does not have
    await new Promise((r) => setTimeout(r, 900));
    const o = await page.evaluate(() => ({
      sw: document.documentElement.scrollWidth,
      cw: document.documentElement.clientWidth,
      note: document.querySelector(".devnote-top")?.getBoundingClientRect().top ?? -1,
    }));
    if (o.sw > o.cw) problems.push(`${v} at ${w}px scrolls sideways (${o.sw} > ${o.cw})`);
    if (o.note !== 0) problems.push(`${v} at ${w}px: the note is not at the very top (${o.note})`);
    if (process.env.UI_FULL) await page.evaluate(() => document.querySelectorAll(".js-reveal").forEach((e) => e.classList.add("in")));
    await page.screenshot({ path: `${out}/${v}-${w}.png`, fullPage: !!process.env.UI_FULL });
  }
}
// The config editor: CodeMirror must load under the panel's own content
// security policy, colour each kind of file and hold the text it was given.
{
  await page.setViewport({ width: 1440, height: 900 });
  await page.evaluate(() => document.querySelector('button[data-view="configs"]')?.click());
  await page.waitForFunction(() => document.querySelector("#cfg-cm:not([hidden])")?.shadowRoot?.querySelector(".cm-editor"), { timeout: 10000 }).catch(() => problems.push("configs: the code editor did not load"));
  for (const [file, token, shot] of [["suricata.yaml", ".tok-propertyName", "configs-yaml"], ["local.rules", ".tok-keyword", "configs-rules"]]) {
    await page.select("#cfg-name", file);
    // the editor colours text in time slices: wait for the colour, up to 6 seconds
    await page.waitForFunction((token) => document.querySelector("#cfg-cm")?.shadowRoot?.querySelector(token), { timeout: 6000 }, token).catch(() => {});
    await new Promise((r) => setTimeout(r, 400));
    const o = await page.evaluate((token) => ({ lines: document.querySelector("#cfg-cm").shadowRoot.querySelectorAll(".cm-line").length, tokens: document.querySelector("#cfg-cm").shadowRoot.querySelectorAll(token).length, status: document.querySelector("#cfg-state")?.textContent }), token);
    if (o.lines < 3) problems.push(`configs: ${file} shows ${o.lines} lines`);
    if (!o.tokens) problems.push(`configs: ${file} has no ${token} colouring`);
    if (o.status !== "Saved") problems.push(`configs: ${file} says "${o.status}" before any edit`);
    await page.mouse.click(700, 450); // a click makes the headless browser paint the new text
    await new Promise((r) => setTimeout(r, 400));
    await page.screenshot({ path: `${out}/${shot}-1440.png` });
  }
}
// Every setting of the schema is drawn, in a category, with its input and its
// description. The categories that hold only advanced keys show up with the
// advanced settings on, so that is how they are counted.
{
  const schema = JSON.parse(fs.readFileSync(new URL("./settings.json", import.meta.url), "utf8")).keys.map((k) => k.key);
  await page.setViewport({ width: 1440, height: 900 });
  await page.evaluate(() => document.querySelector('button[data-view="settings"]')?.click());
  await new Promise((r) => setTimeout(r, 900));
  await page.evaluate(() => {
    const a = document.getElementById("settings-advanced");
    if (a && !a.checked) a.click();
  });
  const cats = await page.evaluate(() => document.querySelectorAll("#settings-cats .cat-btn").length);
  const shown = new Set();
  for (let i = 0; i < cats; i++) {
    await page.evaluate((i) => document.querySelectorAll("#settings-cats .cat-btn")[i].click(), i);
    await new Promise((r) => setTimeout(r, 250));
    const rows = await page.evaluate(() =>
      [...document.querySelectorAll("#settings-groups label[for^='set-']")].map((l) => ({
        key: l.htmlFor.slice(4),
        input: !!document.getElementById(l.htmlFor),
        hint: !!l.parentElement?.querySelector(".hint"),
      })),
    );
    for (const r of rows) {
      shown.add(r.key);
      if (!r.input) problems.push(`settings: ${r.key} has no input`);
      if (!r.hint) problems.push(`settings: ${r.key} has no description`);
    }
  }
  const missing = schema.filter((k) => !shown.has(k));
  if (missing.length) problems.push(`settings: not drawn in any category: ${missing.join(", ")}`);
}
await browser.close();

if (problems.length) {
  console.error("ui-check FAILED:\n" + [...new Set(problems)].join("\n"));
  process.exit(1);
}
console.log(`ui-check ok: all settings drawn, ${VIEWS.length} screens at ${WIDTHS.map((x) => x[0]).join(", ")} px, shots in ${out}`);
