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
const VIEWS = ["overview", "network", "traffic", "events", "metrics", "alerts", "rules", "exceptions", "ips", "components", "logs", "tests", "backups", "configs", "settings", "history", "audit", "security", "account", "ai"];

const browser = await puppeteer.launch({
  args: [...chromium.args, "--no-sandbox"],
  executablePath: await chromium.executablePath(),
  headless: "shell",
});
const page = await browser.newPage();
await page.evaluateOnNewDocument(() => localStorage.setItem("dpistack.tour", "done")); // the tour has its own step below; elsewhere it would sit over the screens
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
      // Probe the disabled button before a slow screenshot or Escape dispatch
      // can run out the countdown and turn the probe into a real dismissal.
      window.__noticeFirst = { disabled: b.disabled, text: b.textContent };
      if (b.disabled) b.click();
      window.__noticeFirst.stayedOpen = this.open;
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
// the other steps of the sign-in (two factor, recovery code, enrolment, saved
// codes): login.js shows them after the server asks, so here each one is shown
// by hand to look at its layout, and the page is reloaded before signing in
for (const [id, shot] of [["login-totp-form", "login-totp"], ["login-enrol-form", "login-enrol"], ["login-recovery", "login-recovery"]]) {
  for (const width of [1440, 390]) {
    await page.setViewport({ width, height: width === 390 ? 844 : 900 });
    await page.evaluate((show) => {
      for (const f of ["login-form", "login-totp-form", "login-enrol-form", "login-recovery"]) document.getElementById(f).hidden = f !== show;
      if (show === "login-enrol-form") document.getElementById("login-enrol-secret").textContent = "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP";
      if (show === "login-recovery") document.getElementById("login-recovery-list").textContent = ["a1b2-c3d4", "e5f6-a7b8", "c9d0-e1f2", "a3b4-c5d6", "e7f8-a9b0", "c1d2-e3f4", "a5b6-c7d8", "e9f0-a1b2"].join("\n");
    }, id);
    const box = await page.evaluate(() => { const b = document.querySelector(".login-box").getBoundingClientRect(); return { r: b.right, w: window.innerWidth, sw: document.documentElement.scrollWidth }; });
    if (box.sw > box.w) problems.push(`sign-in step ${id} is wider than the screen at ${width} px (${box.sw} > ${box.w})`);
    await page.screenshot({ path: `${out}/${shot}-${width}.png` });
  }
}
await page.evaluate(() => { document.getElementById("login-form").hidden = false; for (const f of ["login-totp-form", "login-enrol-form", "login-recovery"]) document.getElementById(f).hidden = true; });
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
  if (!first.stayedOpen) problems.push(`${label}: a click on the disabled button closed the notice`);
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

// The glass of the top bar and the sidebar and the soft glow of the page are
// expensive to paint without a graphics card, and the passes below look at
// content and layout, so a constructable style sheet (the content security
// policy lets it through) switches them off. The theme pass at the end looks
// at the glass with the sheet removed.
const quiet = (on) =>
  page.evaluate((on) => {
    if (!on) return void (document.adoptedStyleSheets = []);
    const sheet = new CSSStyleSheet();
    sheet.replaceSync("* { backdrop-filter: none !important; -webkit-backdrop-filter: none !important; } body::before { display: none !important; }");
    document.adoptedStyleSheets = [sheet];
  }, on);
await quiet(true);

// Interrupt several animations before the first frame. The final screen
// must win and the pageerror listener must see no rejected transitions.
await page.evaluate(() => {
  for (const name of ["network", "components", "ips", "overview", "settings", "network"]) {
    document.querySelector(`button[data-view="${name}"]`).click();
  }
});
await page.waitForSelector("#view-network", { visible: true });
const lastView = await page.evaluate(() => [location.hash, document.querySelector('#nav button[aria-current="page"]')?.dataset.view]);
if (lastView.join() !== "#network,network") problems.push("rapid navigation: " + lastView.join());

// Old bookmarks still open the shared switch without adding a history entry.
await page.evaluate(() => { location.hash = "#ips"; });
await page.waitForSelector("#page-mode #mode-ids:enabled", { visible: true });
const modePage = await page.evaluate(() => [location.hash, document.querySelector("#mode-badge").textContent, document.querySelector("#page-title").textContent]);
if (modePage.join() !== "#mode,IPS,Mode") problems.push("Mode redirect or badge: " + modePage.join());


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
    if (v === "ai") {
      const connected = await page.evaluate(() => {
        const card = document.querySelector("#ai-body .card");
        return card?.offsetWidth > 0 && card.textContent.includes("/mcp") && card.textContent.includes("/api/ai/v1");
      });
      if (!connected) problems.push(`AI at ${w}px: the connection details are missing`);
    }
    // the tables of Audit and Rules are read with data: no cell may be squeezed
    // to a sliver, the audit rows must show, and rule counts line up on the right
    // Overview: the chart counts the flows from the history the panel stored,
    // and the period buttons are there (the panel reads the sample at start)
    if (v === "overview") {
      await page.waitForFunction(() => document.getElementById("flow-range")?.dataset.source === "history", { timeout: 20000 }).catch(() => problems.push(`overview at ${w}px: the traffic chart does not use the stored history`));
      const pr = await page.evaluate(() => ({ buttons: document.querySelectorAll("#flow-range button[data-period]").length, pressed: document.querySelectorAll('#flow-range button[aria-pressed="true"]').length, note: document.getElementById("flow-note")?.textContent || "" }));
      if (pr.buttons !== 5 || pr.pressed !== 1) problems.push(`overview at ${w}px: period buttons ${pr.buttons}, pressed ${pr.pressed}`);
      if (!/^Counted since /.test(pr.note)) problems.push(`overview at ${w}px: the note does not say since when the history counts: "${pr.note}"`);
      // every warning of the fixture has a way out: its row has a link
      const wr = await page.evaluate(() => {
        const box = [...document.querySelectorAll("#view-overview section, #view-overview div")].find((n) => n.querySelector(":scope > .section-head h2")?.textContent === "Needs attention");
        const rows = box ? [...box.querySelectorAll("li")] : [];
        return { rows: rows.length, unlinked: rows.filter((r) => !r.querySelector("a.link")).map((r) => r.textContent.trim().slice(0, 40)) };
      });
      if (wr.rows < 3) problems.push(`overview at ${w}px: only ${wr.rows} warnings, the fixture has more`);
      if (wr.unlinked.length) problems.push(`overview at ${w}px: warnings with no link: ${wr.unlinked.join(" | ")}`);
      if (w === 1440) {
        // the history by device: the chart is by address, a device opens its
        // applications, "All devices" goes back and "Applications" returns
        const title = () => page.evaluate(() => document.getElementById("flow-title")?.textContent || "");
        const legend = () => page.evaluate(() => [...document.querySelectorAll("#flow-legend li")].map((l) => l.textContent.trim()));
        await page.click('#flow-group button[data-group="device"]');
        await page.waitForFunction(() => document.getElementById("flow-title")?.textContent === "Traffic by device", { timeout: 10000 }).catch(() => problems.push("overview: the Devices button does not group the chart by device"));
        await page.screenshot({ path: `${out}/overview-devices-1440.png` });
        const names = await legend();
        if (!names.length || !names.filter((n) => n !== "Other devices").every((n) => /^[0-9a-f.:]+$/i.test(n))) problems.push(`overview: the legend of the device chart is not addresses: ${names.join(", ")}`);
        const first = await page.$("#apps-list button[data-device]");
        if (!first) problems.push("overview: the list of devices has no device to open");
        else {
          const ip = await page.evaluate((b) => b.dataset.device, first);
          await first.click();
          await page.waitForFunction((ip) => document.getElementById("flow-title")?.textContent === "Traffic of " + ip + " by application", { timeout: 10000 }, ip).catch(() => problems.push(`overview: a device in the list does not open its applications (${ip})`));
          await page.screenshot({ path: `${out}/overview-device-apps-1440.png` });
          const apps = await legend();
          if (!apps.length || apps.some((n) => /^\d+\.\d+\.\d+\.\d+$/.test(n))) problems.push(`overview: the applications of a device are not application names: ${apps.join(", ")}`);
          if ((await page.$('#flow-group button[data-group="clear"]')) === null) problems.push("overview: no way back to all devices from one device");
          await page.click('#flow-group button[data-group="clear"]');
          await page.waitForFunction(() => document.getElementById("flow-title")?.textContent === "Traffic by device", { timeout: 10000 }).catch(() => problems.push("overview: All devices does not go back to the devices"));
        }
        await page.click('#flow-group button[data-group="app"]');
        await page.waitForFunction(() => document.getElementById("flow-title")?.textContent === "Traffic by application", { timeout: 10000 }).catch(() => problems.push("overview: Applications does not go back to the applications"));
        await page.click('#flow-range button[data-period="flows"]');
        await page.waitForFunction(() => document.getElementById("flow-range")?.dataset.source === "flows", { timeout: 10000 }).catch(() => problems.push("overview: the Newest flows button does not switch the chart"));
        if (await page.evaluate(() => !document.getElementById("flow-group").hidden)) problems.push("overview: the group buttons stay with Newest flows, which has no devices stored");
        await page.click('#flow-range button[data-period="24h"]');
        await page.waitForFunction(() => document.getElementById("flow-range")?.dataset.source === "history", { timeout: 10000 }).catch(() => problems.push("overview: the 24 hours button does not switch back to the history"));
      }
    }
    if (v === "traffic") {
      try {
        await page.waitForSelector("#traffic-body tr.clickable", { visible: true, timeout: 10000 });
        // The fixture includes TLS.YouTube, TLS.Microsoft365 and QUIC.Google.
        const share = await page.$eval("#traffic-notes", root => [...root.querySelectorAll("strong")].find(node => node.textContent.includes("%"))?.textContent);
        if (share !== "91.9%") problems.push(`traffic: encrypted byte share at ${w}px is ${share}`);
        await page.click("#traffic-body tr.clickable td:first-child");
        await page.waitForSelector("#traffic-detail .pivot-chip", { visible: true });
        await page.waitForFunction(() => document.querySelector("#traffic-detail").innerText.includes("Packet capture is off."));
        const covered = await page.evaluate(() => {
          const header = document.querySelector("#overview > header");
          const edge = getComputedStyle(header).position === "sticky" ? header.getBoundingClientRect().bottom : 0;
          return document.querySelector("#traffic-detail .pivot-chip").getBoundingClientRect().top < edge;
        });
        if (covered) problems.push(`traffic: header covers flow details at ${w}px`);
        for (const tab of ["devices", "applications", "domains", "countries", "tls", "connections"]) {
          await page.click(`#traffic-tabs [data-tab="${tab}"]`);
          await page.waitForSelector(`#traffic-tabs [data-tab="${tab}"][aria-pressed=true]`, {timeout: 3000});
          if (tab !== "countries" && !await page.$("#traffic-body td")) problems.push(`traffic: empty ${tab} at ${w}px`);
        }
        await page.click('#traffic-body input[name="app"][value="BitTorrent"]');
        await page.waitForFunction(() => {
          const apps = [...document.querySelectorAll('#traffic-body td [data-pivot^="app:"]')];
          return apps.length && apps.every(b => b.dataset.pivot === "app:BitTorrent");
        }, {timeout: 10000});
      } catch (err) {
        problems.push(`traffic at ${w}px: ${err.message}`);
      }
    }
    // Network: the panel samples the interface counters (every second here), so
    // after a few seconds at least one interface has a drawn line, not "collecting"
    if (v === "network") {
      await page.waitForFunction(() => {
        const card = document.querySelector("#network-visibility");
        return card?.offsetWidth > 0 && card.querySelector(".badge.ok") && card.innerText.includes("3 local hosts") && card.innerText.includes("Last checked:");
      }, { timeout: 5000 }).catch(() => problems.push(`network at ${w}px: missing capture verdict, count or timestamp`));
      await page.waitForSelector('#network-report .net-stats strong', {timeout: 20000});
      for (const tab of [1,3,4,5,2]) {
        await page.evaluate(i => document.querySelector(`#network-report [data-network="${i}"]`).click(), tab);
        await page.waitForSelector(`#network-report [data-network="${tab}"][aria-pressed=true]`);
      }
      await page.waitForSelector("#network-ifaces table",{visible:true});
      await page.waitForFunction(() => document.querySelectorAll("#view-network svg.spark path.spark-line").length > 0, { timeout: 20000 }, 0).catch(() => problems.push(`network at ${w}px: no sparkline was drawn for any interface`));
      const sp = await page.evaluate(() => [...document.querySelectorAll("#view-network svg.spark")].map((s) => ({ w: s.getBoundingClientRect().width, label: s.getAttribute("aria-label") })));
      if (sp.some((x) => x.w < 40 || !/^Received .* sent .* now$/.test(x.label))) problems.push(`network at ${w}px: a sparkline is too narrow or has no label: ${JSON.stringify(sp.slice(0, 2))}`);
    }
    if (v === "audit" || v === "rules") {
      const t = await page.evaluate((v) => {
        const root = document.getElementById("view-" + v);
        const cells = [...root.querySelectorAll("td")].filter((c) => c.offsetParent && c.textContent.trim());
        return {
          rows: root.querySelectorAll("tr").length,
          narrow: cells.filter((c) => c.getBoundingClientRect().width < 44).map((c) => c.textContent.trim().slice(0, 20)),
          numLeft: v === "rules" ? [...root.querySelectorAll("td.num")].filter((c) => getComputedStyle(c).textAlign !== "right").length : 0,
          badges: root.querySelectorAll("td .badge").length,
        };
      }, v);
      if (t.rows < 5) problems.push(`${v} at ${w}px: only ${t.rows} table rows, the fixture data is not shown`);
      if (t.narrow.length) problems.push(`${v} at ${w}px: cells squeezed under 44 px: ${t.narrow.slice(0, 4).join(" | ")}`);
      if (t.numLeft) problems.push(`rules at ${w}px: ${t.numLeft} number cells are not right aligned`);
      if (!t.badges) problems.push(`${v} at ${w}px: no result badge`);
    }
    if (process.env.UI_FULL) await page.evaluate(() => document.querySelectorAll(".js-reveal").forEach((e) => e.classList.add("in")));
    await page.screenshot({ path: `${out}/${v}-${w}.png`, fullPage: !!process.env.UI_FULL });
  }
}
// Check alert detail, matrix drill-down and the channel grid on a narrow screen.
{
  await page.setViewport({ width: 390, height: 844 });
  await page.evaluate(() => document.querySelector('button[data-view="alerts"]').click());
  await page.waitForSelector("#ac-matrix", { visible: true });
  await page.evaluate(() => document.querySelector("#ac-matrix").click());
  await page.waitForSelector('.ac-columns [data-heat="4"]', { visible: true });
  if (await page.evaluate(() => document.documentElement.scrollWidth > innerWidth)) problems.push("ATT&CK matrix overflows");
  await page.evaluate(() => document.querySelector('.ac-columns [data-heat="4"]').click());
  await page.waitForFunction(() => document.querySelectorAll(".ac-item").length === 1 && document.querySelector("#ac-detail").innerText.includes("T1071"));
  await page.evaluate(() => document.querySelector("#ac-behaviour").click());
  await page.waitForSelector("#ac-findings td", {visible:true});
  if (await page.evaluate(() => document.querySelectorAll("#ac-findings tr").length !== 8 ||
    document.documentElement.scrollWidth > innerWidth)) problems.push("behaviour checks missing or overflow");
  await page.evaluate(() => document.querySelector("#ac-notifications").click());
  await page.waitForSelector("#ac-routing table", { visible: true });
  if (await page.evaluate(() => document.querySelectorAll("#ac-routing table input").length !== 60 ||
    document.documentElement.scrollWidth > innerWidth)) problems.push("alert routing grid missing or overflows");
}
// Exercise the embedded template catalogue, editor and live check together.
// The command fixture validates the request without writing to local.rules.
{
  await page.setViewport({ width: 1440, height: 900 });
  await page.evaluate(() => document.querySelector('button[data-view="rules"]').click());
  await page.waitForSelector("#rules-tab-custom", { visible: true });
  await page.evaluate(() => document.querySelector("#rules-tab-custom").click());
  await page.waitForFunction(() => document.querySelector("#r2-cm:not([hidden])")?.shadowRoot?.querySelector(".cm-editor") &&
    document.querySelectorAll(".rule-entry").length >= 20 && document.querySelector(".rule-entry button:enabled"));
  await page.evaluate(() => document.querySelector(".rule-entry button:enabled").click());
  await page.keyboard.type("unit.example");
  await page.keyboard.press("Tab");
  await page.keyboard.press("Escape");
  await page.waitForSelector("#r2-report .badge.ok", { visible: true });
  const result = await page.evaluate(() => {
    const line = document.querySelector("#r2-editor").value.split("\n")[0];
    return { linked: line.split("unit.example").length === 3, sid: line.includes("sid:9001000;"),
      explain: document.querySelector("#r2-explain").innerText.includes("unit.example") };
  });
  if (!result.linked || !result.sid || !result.explain) problems.push("rules: template fields, suggested SID or explanation missing");
  await page.evaluate(() => document.querySelector("#r2-form-toggle").click());
  await page.waitForSelector("#r2-form input[name=message]", { visible: true });
  for (const width of [390, 768, 1440]) {
    await page.setViewport({ width, height: 900 });
    if (await page.evaluate(() => document.documentElement.scrollWidth > innerWidth)) problems.push("rules: editor overflows at " + width);
  }
  await page.evaluate(() => document.querySelector("#rules-tab-overview").click());
}
// The config editor: CodeMirror must load under the panel's own content
// security policy, colour each kind of file and hold the text it was given.
{
  await page.setViewport({ width: 1440, height: 900 });
  await page.evaluate(() => document.querySelector('button[data-view="configs"]')?.click());
  // The screen has already been opened at each width. Wait for this visit's
  // file list and editor. The rules and ntopng modes share a token class.
  await page.waitForSelector("#view-configs:not([hidden]) #cfg-name:enabled option[value='suricata.yaml']");
  for (const [file, token, key, shot] of [
    ["suricata.yaml", ".tok-propertyName", "HOME_NET", "configs-yaml"],
    ["local.rules", ".tok-keyword", "alert", "configs-rules"],
    ["ntopng.conf", ".tok-keyword", "--redis", "configs-ntopng"],
  ]) {
    await page.select("#cfg-name", file);
    await page.waitForFunction((token, key) => {
      const root = document.querySelector("#cfg-cm:not([hidden]):not([inert])")?.shadowRoot;
      const content = root?.querySelector(".cm-content");
      if (!content) return false;
      const plain = getComputedStyle(content).color;
      return [...content.querySelectorAll(token)].some((e) => e.textContent === key && getComputedStyle(e).color !== plain);
    }, { timeout: 10000 }, token, key).catch(() => problems.push(`configs: ${file} did not colour ${key} as ${token}`));
    const o = await page.evaluate(() => {
      const root = document.querySelector("#cfg-cm").shadowRoot;
      return {
        editors: root?.querySelectorAll(".cm-editor").length || 0,
        lines: root?.querySelectorAll(".cm-line").length || 0,
        status: document.querySelector("#cfg-state").textContent,
      };
    });
    if (o.editors !== 1) problems.push(`configs: ${file} has ${o.editors} editors`);
    if (o.lines < 3) problems.push(`configs: ${file} shows ${o.lines} lines`);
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
  // the strip above the columns counts the settings, and every key row carries impact chips
  const strip = await page.evaluate(() => ({
    text: document.getElementById("settings-health").textContent.replace(/\s+/g, " ").trim(),
    chips: document.querySelectorAll("#settings-groups .setting .chips .badge").length,
  }));
  if (!/^\d+ settings \d+ differ from the default \d+ staged \d+ risky/.test(strip.text) || strip.chips < 1) problems.push(`settings: the health strip or the impact chips are wrong ${JSON.stringify(strip)}`);
  // a focused setting shows its details with the screens it is shown on, and each setting has a dot and a reset button
  const detail = await page.evaluate(() => {
    const first = document.querySelector("#settings-groups .setting input, #settings-groups .setting select");
    if (first) first.focus();
    return { links: document.querySelectorAll("#settings-details dd button").length, resets: document.querySelectorAll("#settings-groups .setting-body button.linklike").length, dots: document.querySelectorAll("#settings-groups .setting-name .dot").length };
  });
  const iconCount = await page.evaluate(() => ({ cats: document.querySelectorAll("#settings-cats .cat-btn").length, icons: document.querySelectorAll("#settings-cats .cat-btn .cat-icon svg").length }));
  if (iconCount.icons !== iconCount.cats) problems.push(`settings: the category icons are ${JSON.stringify(iconCount)}`);
  if (detail.links < 1 || detail.resets < 1 || detail.resets !== detail.dots) problems.push(`settings: the details links, dots and reset buttons are ${JSON.stringify(detail)}`);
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
      if (r.key === "CAPTURE_TOPOLOGY" && r.input) {
        const enabled = await page.$eval("#set-CAPTURE_TOPOLOGY", (s) =>
          [...s.options].filter((o) => !o.disabled).map((o) => o.value));
        if (enabled.join(",") !== "local,gateway,bridge,tunnel") problems.push("settings: expected all four capture modes");
      }
      if (!r.input) problems.push(`settings: ${r.key} has no input`);
      if (!r.hint) problems.push(`settings: ${r.key} has no description`);
    }
  }
  const missing = schema.filter((k) => !shown.has(k));
  if (missing.length) problems.push(`settings: not drawn in any category: ${missing.join(", ")}`);
}
// The language menu of the top bar: the button opens a menu and changes
// nothing, a choice in the menu changes the language.
const chooseLanguage = async (code) => {
  await page.evaluate(() => document.getElementById("translate-btn").click());
  await page.evaluate((c) => document.querySelector(`#overview .lang-pop button[data-choice="${c}"]`).click(), code);
};
const chooseTheme = async (code) => {
  await page.evaluate(() => document.getElementById("theme-btn").click());
  await page.evaluate((c) => document.querySelector(`#overview .theme-pop button[data-choice="${c}"]`).click(), code);
};
// A menu can be clipped on the left without increasing scrollWidth. Check
// the rendered labels too, including the translated menu on a wrapped row.
async function checkMenus() {
  for (const width of [320, 390, 768, 844]) {
    await page.setViewport({ width, height: 568 });
    const failures = await page.evaluate(() => {
      window.scrollTo({ top: 0, behavior: "instant" });
      const errors = [];
      for (const id of ["help-btn", "user-btn", "theme-btn", "translate-btn"]) {
        const trigger = document.getElementById(id);
        trigger.click();
        const menu = trigger.parentElement.querySelector(".menu-pop");
        const box = menu.getBoundingClientRect();
        if (!box.width || box.left < 0 || box.right > innerWidth || box.top < 0 || box.bottom > innerHeight) errors.push(id);
        for (const item of menu.querySelectorAll("button")) {
          const range = document.createRange();
          range.selectNodeContents(item);
          const r = range.getBoundingClientRect();
          if (r.left < box.left - 1 || r.right > box.right + 1 || item.scrollWidth > item.clientWidth + 1) errors.push(id + " label");
        }
        trigger.click();
      }
      return errors;
    });
    if (failures.length) problems.push("menus at " + width + "px: " + failures.join(", "));
  }
  await page.setViewport({ width: 1440, height: 900 });
}
// Russian: the menu switches the whole panel, the choice is kept, and no
// screen gets wider than the window. The English pass above has already
// checked each screen's content, so here only the layout and the headings.
{
  await page.setViewport({ width: 1440, height: 900 });
  // the top bar holds search, the account menu, help, GitHub, the version, the language and the theme, and nothing else
  const bar = await page.evaluate(() => [...document.querySelectorAll("#overview > header .corner > *")].filter((e) => e.offsetParent).map((e) => e.id || e.querySelector("button, a")?.id));
  const allowed = new Set(["theme-btn", "translate-btn", "version-badge", "github-link", "user-btn", "help-btn", "search-box", "global-range"]);
  const extra = bar.filter((id) => !allowed.has(id));
  if (extra.length) problems.push(`top bar: unexpected controls ${JSON.stringify(extra)}`);
  for (const need of ["theme-btn", "translate-btn", "github-link", "user-btn", "help-btn", "search-box", "global-range"]) if (!bar.includes(need)) problems.push(`top bar: ${need} is missing`);
  await checkMenus();
  // the ? menu and the tips: the menu opens and closes with Escape, a tip opens on a click
  // beside its heading and stays inside the window, and the switch hides every (?)
  await page.evaluate(() => document.getElementById("help-btn").click());
  const hm = await page.evaluate(() => {
    const m = document.getElementById("help-menu");
    return { shown: !m.hidden && m.offsetParent !== null, rows: [...m.querySelectorAll("button, a")].map((e) => e.id) };
  });
  if (!hm.shown) problems.push("help: the ? button does not open the menu");
  if (hm.rows.join() !== "help-tour,help-tips,help-docs") problems.push(`help: the menu holds ${JSON.stringify(hm.rows)}`);
  await page.keyboard.press("Escape");
  if (await page.evaluate(() => !document.getElementById("help-menu").hidden)) problems.push("help: Escape did not close the menu");
  await page.evaluate(() => document.querySelector('button[data-view="overview"]').click());
  await new Promise((r) => setTimeout(r, 600));
  const seen = () => page.evaluate(() => [...document.querySelectorAll(".help-tip")].filter((e) => e.offsetParent !== null).length);
  if (!(await seen())) problems.push("help: the Overview shows no (?) beside its headings");
  await page.evaluate(() => [...document.querySelectorAll(".help-tip")].find((e) => e.offsetParent !== null)?.scrollIntoView({ block: "center", behavior: "instant" }));
  await new Promise((r) => setTimeout(r, 300)); // the scroll event closes a tip, so it comes before the click
  await page.evaluate(() => [...document.querySelectorAll(".help-tip")].find((e) => e.offsetParent !== null)?.click());
  const tip = await page.evaluate(() => {
    const p = document.getElementById("help-pop");
    const r = p.getBoundingClientRect();
    return { shown: !p.hidden, text: p.textContent.length, inside: r.left >= 0 && r.right <= document.documentElement.clientWidth && r.top >= 0 && r.bottom <= document.documentElement.clientHeight };
  });
  if (!tip.shown || tip.text < 20) problems.push(`help: a click on a (?) did not open its tip (${JSON.stringify(tip)})`);
  else if (!tip.inside) problems.push("help: the tip is outside the window");
  await page.keyboard.press("Escape");
  if (await page.evaluate(() => !document.getElementById("help-pop").hidden)) problems.push("help: Escape did not close the tip");
  await page.evaluate(() => { document.getElementById("help-btn").click(); document.getElementById("help-tips").click(); });
  if (await seen()) problems.push("help: a (?) stays on the page with the tips off");
  await page.evaluate(() => document.getElementById("help-tips").click());
  if (!(await seen())) problems.push("help: the (?) did not come back with the tips on");
  await page.keyboard.press("Escape");
  // the tour opens from the ? menu on a wide screen, lights the first menu item, steps, and Escape ends it
  await page.evaluate(() => { document.getElementById("help-btn").click(); document.getElementById("help-tour").click(); });
  await new Promise((r) => setTimeout(r, 300));
  const t1 = await page.evaluate(() => {
    const c = document.getElementById("tour");
    return c ? { count: c.querySelector(".tour-count")?.textContent, lit: document.querySelectorAll("#nav .tour-lit").length, inside: c.getBoundingClientRect().right <= document.documentElement.clientWidth && c.getBoundingClientRect().bottom <= document.documentElement.clientHeight } : null;
  });
  if (!t1 || !/^1 of \d+$/.test(t1.count || "")) problems.push(`tour: the card is ${JSON.stringify(t1)}`);
  else {
    if (t1.lit !== 1) problems.push(`tour: ${t1.lit} menu items are lit`);
    if (!t1.inside) problems.push("tour: the card is outside the window");
    await page.evaluate(() => [...document.querySelectorAll("#tour button")].find((b) => b.textContent === "Next").click());
    const t2 = await page.evaluate(() => document.querySelector("#tour .tour-count")?.textContent);
    if (!/^2 of \d+$/.test(t2 || "")) problems.push(`tour: Next gave ${t2}`);
    await page.keyboard.press("Escape");
    if (await page.evaluate(() => Boolean(document.getElementById("tour")) || document.querySelectorAll("#nav .tour-lit").length > 0 || "tour" in document.body.dataset)) problems.push("tour: Escape did not end it");
  }
  // the one time range sets the period of Overview, Events and Metrics (the nearest one each has)
  await page.select("#global-range", "6h");
  const periodOf = async (view, read) => {
    await page.evaluate((v) => document.querySelector(`button[data-view="${v}"]`).click(), view);
    await new Promise((r) => setTimeout(r, 900));
    return page.evaluate(read);
  };
  const ov = await periodOf("overview", () => [...document.querySelectorAll("#flow-range button")].find((b) => b.getAttribute("aria-pressed") === "true")?.dataset.period);
  const ev = await periodOf("events", () => document.getElementById("ev-range").value);
  const mx = await periodOf("metrics", () => [...document.querySelectorAll("#mx-ranges button[data-range]")].find((b) => b.getAttribute("aria-pressed") === "true")?.dataset.range);
  if (ov !== "6h" || ev !== "24h" || mx !== "6h") problems.push(`range: 6 hours gave overview ${ov}, events ${ev}, metrics ${mx}`);
  await page.select("#global-range", "screen");
  await page.evaluate(() => {
    const r = document.getElementById("ev-range");
    r.value = "";
    r.dispatchEvent(new Event("change")); // the later steps want the events of the fixture, whatever their age
  });
  // Account: the sessions, tokens and sign ins are tabs and are read when the tab is opened; Security keeps the check
  await page.evaluate(() => document.querySelector('button[data-view="account"]').click());
  await new Promise((r) => setTimeout(r, 900));
  const tabs = await page.evaluate(async () => {
    const out = {};
    const done = { sessions: () => !document.querySelector("#sec-sessions .skeleton") && document.getElementById("sec-sessions").textContent.length > 0, tokens: () => document.getElementById("sec-tokens").textContent.length > 0, history: () => !document.querySelector("#sec-logins .skeleton") && document.getElementById("sec-logins").textContent.length > 0 };
    for (const name of ["sessions", "tokens", "history"]) {
      document.getElementById("account-tab-" + name).click();
      await new Promise((r) => setTimeout(r, 500));
      out[name] = { shown: !document.getElementById("account-pane-" + name).hidden, others: ["profile", "signin", "sessions", "tokens", "history", "activity"].filter((n) => n !== name && !document.getElementById("account-pane-" + n).hidden).length, filled: done[name]() };
    }
    document.getElementById("account-tab-signin").click();
    out.back = !document.getElementById("account-pane-signin").hidden && Boolean(document.getElementById("account-password"));
    return out;
  });
  for (const name of ["sessions", "tokens", "history"]) if (!tabs[name].shown || tabs[name].others !== 0 || !tabs[name].filled) problems.push(`account: the ${name} tab is ${JSON.stringify(tabs[name])}`);
  if (!tabs.back) problems.push("account: the Sign in tab did not come back");
  // My activity lists the own entries of the audit log; the sign in of this run is one of them
  await page.evaluate(() => document.getElementById("account-tab-activity").click());
  await new Promise((r) => setTimeout(r, 500));
  const activity = await page.evaluate(() => ({ shown: !document.getElementById("account-pane-activity").hidden, rows: document.querySelectorAll("#account-activity tr").length }));
  if (!activity.shown || activity.rows < 2) problems.push(`account: the My activity tab is ${JSON.stringify(activity)}`);
  // the first tab is the Profile of the signed in person: name, role, permissions, second factor
  await page.evaluate(() => document.getElementById("account-tab-profile").click());
  const profile = await page.evaluate(() => ({ shown: !document.getElementById("account-pane-profile").hidden, rows: [...document.querySelectorAll("#account-profile dt")].map((e) => e.textContent) }));
  if (!profile.shown || profile.rows.join() !== "Name,Role,Permissions,Two factor sign in") problems.push(`account: the Profile tab is ${JSON.stringify(profile)}`);
  // the Preferences tab holds the six controls with their options, and its time range is the one of the top bar
  await page.evaluate(() => document.getElementById("account-tab-prefs").click());
  await new Promise((r) => setTimeout(r, 400));
  const pf = await page.evaluate(() => ({
    shown: !document.getElementById("account-pane-prefs").hidden,
    lang: document.getElementById("pref-lang").options.length,
    start: document.getElementById("pref-start").options.length,
    range: document.getElementById("pref-range").options.length,
    langNow: document.getElementById("pref-lang").value,
  }));
  if (!pf.shown || pf.lang < 2 || pf.start < 5 || pf.range !== 5 || !pf.langNow) problems.push(`preferences: the tab is ${JSON.stringify(pf)}`);
  await page.select("#pref-range", "6h");
  if ((await page.evaluate(() => document.getElementById("global-range").value)) !== "6h") problems.push("preferences: the time range of the tab did not reach the top bar");
  await page.select("#pref-range", "screen");
  await page.evaluate(() => document.getElementById("account-tab-signin").click());
  await page.evaluate(() => document.querySelector('button[data-view="security"]').click());
  await new Promise((r) => setTimeout(r, 900));
  if (await page.evaluate(() => document.getElementById("view-security").querySelectorAll("#sec-sessions, #sec-tokens, #sec-logins").length > 0 || document.getElementById("sec-check-list").querySelector(".skeleton") !== null)) problems.push("security: it still holds the personal lists or never drew the check");
  // the fixture is served over plain HTTP, so Security shows the standing HTTPS note above its tabs
  if (await page.evaluate(() => document.getElementById("sec-https").hidden || !document.getElementById("view-security").contains(document.getElementById("sec-https")))) problems.push("security: the HTTPS note is not shown over plain HTTP");
  // Security has a second tab, "Users and roles", for a role that may manage users: the list is drawn there and not on Account
  await page.evaluate(() => document.getElementById("security-tab-users").click());
  await new Promise((r) => setTimeout(r, 600));
  const secUsers = await page.evaluate(() => ({
    shown: !document.getElementById("security-pane-users").hidden,
    checkHidden: document.getElementById("security-pane-check").hidden,
    rows: document.querySelectorAll("#account-list tr").length,
    onAccount: Boolean(document.getElementById("view-account").querySelector("#account-list")),
  }));
  if (!secUsers.shown || !secUsers.checkHidden || secUsers.rows < 2 || secUsers.onAccount) problems.push(`security: the Users and roles tab is ${JSON.stringify(secUsers)}`);
  await page.evaluate(() => document.getElementById("security-tab-check").click());
  // the search box opens Events with the filters of the line, keeps the line in the
  // address, and says which words it could not use
  await page.click("#global-search");
  await page.type("#global-search", "sid:2001219 sev:1 app:tls");
  await page.keyboard.press("Enter");
  await page.waitForFunction(() => !document.getElementById("view-events").hidden, { timeout: 10000 }).catch(() => problems.push("search: Enter did not open Events"));
  const sr = await page.evaluate(() => ({ sid: document.getElementById("ev-sid").value, sev: document.getElementById("ev-severity").value, proto: document.getElementById("ev-proto").value, hash: location.hash }));
  if (sr.sid !== "2001219" || sr.sev !== "1" || sr.proto !== "tls") problems.push(`search: the filters are ${JSON.stringify(sr)}`);
  if (!sr.hash.startsWith("#events?q=")) problems.push(`search: the address is ${sr.hash}`);
  await page.$eval("#global-search", (e) => (e.value = ""));
  await page.type("#global-search", "port:443 unsupported:evil");
  await page.keyboard.press("Enter");
  await page.waitForFunction(() => document.getElementById("ev-port").value === "443" && /unsupported:evil/.test(document.getElementById("events-error").textContent), { timeout: 10000 }).catch(() => problems.push("search: a word that cannot be used was not named"));
  await page.waitForSelector("#ev-store:not([hidden]) tr td", { timeout: 10000 });
  // EveBox parity: the rotated archive alone has this alert and flow.
  await page.$eval("#global-search", (e) => (e.value = ""));
  await page.type("#global-search", 'src:192.0.2.1 port:8443 category:"Parity fixture"');
  await page.keyboard.press("Enter");
  await page.waitForFunction(() => document.querySelector("#ev-list summary")?.textContent.includes("Archive fixture"), { timeout: 15000 });
  await page.$eval("#ev-list summary", (e) => e.click());
  const raw = await page.$eval("#ev-list pre", (e) => e.textContent);
  if (!raw.includes('"flow_id":18446744073709551615')) problems.push("events: raw ID lost precision");
  for (const [action, section] of [["Related events", "related"], ["History of this rule", "history"]]) {
    await page.$eval("#ev-list details", (row, name) => [...row.querySelectorAll("button")].find((b) => b.textContent === name).click(), action);
    await page.waitForSelector(`#ev-list [data-inline="${section}"]`, { timeout: 15000 });
  }
  const rel = await page.$eval('#ev-list [data-inline="related"]', (e) => e.innerText);
  if (!rel.includes("18446744073709551615") || !rel.includes("2 events") || rel.includes("192.0.2.2")) problems.push("events: incorrect related flow");
  const rule = await page.$eval('#ev-list [data-inline="history"]', (e) => e.innerText);
  if (!rule.includes("9997771") || !rule.includes("192.0.2.1")) problems.push("events: wrong rule history");
  await page.$eval("#ev-clear", (e) => e.click());
  await page.waitForFunction(() => location.hash === "#events" && !document.querySelector("#global-search").value && !document.querySelector("#ev-category").value && !document.querySelector("#ev-port").value);
  // a value of an event is a button with the pivot menu: its search fills the filters of Events
  await page.evaluate(() => {
    for (const id of ["ev-q", "ev-port", "ev-ip", "ev-sid", "ev-category", "ev-proto", "ev-domain", "ev-severity"]) document.getElementById(id).value = ""; // the last search left its filters
    document.querySelector('button[data-view="events"]').click();
  });
  await new Promise((r) => setTimeout(r, 900));
  await page.evaluate(() => document.querySelector("#ev-list details summary")?.click());
  const chipText = await page.evaluate(() => document.querySelector("#view-events .pivot-chip")?.textContent || "");
  if (!chipText) problems.push("pivot: an open event has no value buttons");
  else {
    await page.evaluate(() => document.querySelector("#view-events .pivot-chip").click());
    const pm = await page.evaluate(() => {
      const m = document.getElementById("pivot-menu");
      return { shown: !m.hidden, items: [...m.querySelectorAll("button")].length };
    });
    if (!pm.shown || pm.items !== 2) problems.push(`pivot: the menu is ${JSON.stringify(pm)}`);
    await page.evaluate(() => document.querySelector("#pivot-menu button").click());
    await new Promise((r) => setTimeout(r, 900));
    const pv = await page.evaluate(() => ({ ip: document.getElementById("ev-ip").value, sid: document.getElementById("ev-sid").value, hash: location.hash, box: document.getElementById("global-search").value }));
    if (pv.ip !== chipText) problems.push(`pivot: searching ${chipText} gave the address filter ${JSON.stringify(pv.ip)}`);
    if (!pv.hash.startsWith("#events?q=") || pv.box !== "ip:" + chipText) problems.push(`pivot: the address is ${pv.hash} and the box ${pv.box}`);
  }
  await page.evaluate(() => document.getElementById("translate-btn").click());
  const opened = await page.evaluate(() => {
    const m = document.querySelector("#overview .lang-pop");
    return { shown: !!m && !m.hidden && m.offsetParent !== null, lang: document.documentElement.lang, items: m ? [...m.querySelectorAll("button")].map((b) => b.textContent) : [] };
  });
  if (!opened.shown) problems.push("language: the button does not open the menu");
  if (opened.lang !== "en") problems.push(`language: opening the menu changed the language to ${opened.lang}`);
  if (opened.items.join("|") !== "GBEnglish|RUРусский") problems.push(`language: the menu lists ${JSON.stringify(opened.items)}`);
  await page.screenshot({ path: `${out}/language-menu-1440.png` });
  await page.evaluate(() => document.querySelector('#overview .lang-pop button[data-choice="ru"]').click());
  await page.waitForFunction(() => document.documentElement.lang === "ru", { timeout: 10000 }).catch(() => problems.push("language: the menu does not switch the page to Russian"));
  const closed = await page.evaluate(() => document.querySelector("#overview .lang-pop").hidden);
  if (!closed) problems.push("language: the menu stays open after a choice");
  const kept = await page.evaluate(() => localStorage.getItem("dpistack.lang"));
  if (kept !== "ru") problems.push(`language: the choice is not kept (${kept})`);
  const code = await page.evaluate(() => document.querySelector("#translate-btn .lang-code")?.textContent);
  if (code !== "RU") problems.push(`language: the button shows ${code}, not RU`);
  await checkMenus();
  const brands = new Set(["dpistack", "Suricata", "nDPI", "EveBox", "ntopng", "IDS", "IPS", "DNS", "TLS", "BitTorrent", "GitHub", "Grafana"]);
  for (const [w, h] of WIDTHS) {
    await page.setViewport({ width: w, height: h });
    for (const v of VIEWS) {
      const found = await page.evaluate((v) => {
        const b = document.querySelector(`button[data-view="${v}"]`);
        if (b) b.click();
        return !!b;
      }, v);
      if (!found) continue;
      await new Promise((r) => setTimeout(r, 600));
      const wide = await page.evaluate(() => ({ sw: document.documentElement.scrollWidth, cw: document.documentElement.clientWidth }));
      if (wide.sw > wide.cw) problems.push(`ru ${v} at ${w}px: the page scrolls sideways (${wide.sw} > ${wide.cw})`);
      // the headings of the screen must not be left in English
      const english = await page.evaluate((v) => {
        const root = document.getElementById("view-" + v);
        if (!root) return [];
        return [...root.querySelectorAll("h1, h2, h3, th, button, label")]
          .filter((e) => e.offsetParent)
          .map((e) => e.textContent.trim())
          .filter((t) => /^[A-Z][a-z]{2,}[A-Za-z ,.'-]*$/.test(t)); // a capitalised word or phrase; ids and keys (suricata, IFACES) are names
      }, v);
      const left = english.filter((t) => !brands.has(t));
      if (left.length) problems.push(`ru ${v} at ${w}px: English left in ${[...new Set(left)].slice(0, 6).join(" | ")}`);
      await page.screenshot({ path: `${out}/ru-${v}-${w}.png` });
    }
  }
}
// Themes: the button of the theme opens a menu of the system's theme, light and
// dark, and changes nothing until a row is chosen. Each
// theme is looked at on every screen: no sideways scroll, the glass blurs,
// the choice is kept.
{
  await quiet(false);
  await page.setViewport({ width: 1440, height: 900 });
  await chooseLanguage("en");
  await page.waitForFunction(() => document.documentElement.lang === "en", { timeout: 10000 }).catch(() => problems.push("theme: could not go back to English"));
  await page.evaluate(() => document.getElementById("theme-btn").click());
  const menu = await page.evaluate(() => {
    const m = document.querySelector("#overview .theme-pop");
    return { shown: !!m && !m.hidden && m.offsetParent !== null, theme: document.documentElement.dataset.theme ?? "none", rows: m ? [...m.querySelectorAll("button")].map((b) => b.textContent) : [] };
  });
  if (!menu.shown) problems.push("theme: the button does not open the menu");
  if (menu.theme !== "none") problems.push(`theme: opening the menu changed the theme to ${menu.theme}`);
  if (menu.rows.join("|") !== "System default|Light|Dark") problems.push(`theme: the menu lists ${JSON.stringify(menu.rows)}`);
  await page.screenshot({ path: `${out}/theme-menu-1440.png` });
  await page.keyboard.press("Escape");
  for (const [step, want] of [[1, "light"], [2, "dark"]]) {
    await chooseTheme(want);
    const got = await page.evaluate(() => document.documentElement.dataset.theme);
    if (got !== want) problems.push(`theme: choosing ${want} gives ${got}`);
    const kept = await page.evaluate(() => localStorage.getItem("dpistack.theme"));
    if (kept !== want) problems.push(`theme: the choice is not kept (${kept})`);
    const surface = await page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--md-surface").trim());
    const dark = surface < "#80";
    if (dark !== (want === "dark")) problems.push(`theme: the ${want} theme has the surface ${surface}`);
    const glass = await page.evaluate(() => {
      const h = document.querySelector("#overview > header");
      const n = document.querySelector("nav#nav");
      return { header: getComputedStyle(h).backdropFilter, nav: getComputedStyle(n).backdropFilter };
    });
    if (!/blur/.test(glass.header) || !/blur/.test(glass.nav)) problems.push(`theme ${want}: the top bar and the sidebar are not glass (${JSON.stringify(glass)})`);
    for (const [w, h] of WIDTHS.filter(([w]) => w !== 768)) { // the middle width adds no layout that the two ends do not have
      await page.setViewport({ width: w, height: h });
      for (const v of VIEWS) {
        const found = await page.evaluate((v) => {
          const b = document.querySelector(`button[data-view="${v}"]`);
          if (b) b.click();
          return !!b;
        }, v);
        if (!found) continue;
        await new Promise((r) => setTimeout(r, 400));
        const wide = await page.evaluate(() => ({ sw: document.documentElement.scrollWidth, cw: document.documentElement.clientWidth }));
        if (wide.sw > wide.cw) problems.push(`${want} ${v} at ${w}px: the page scrolls sideways (${wide.sw} > ${wide.cw})`);
        // a screenshot is the slow part: a few screens, the others are only measured
        if (v === "overview" || (w === 1440 && ["events", "settings", "components"].includes(v))) await page.screenshot({ path: `${out}/${want}-${v}-${w}.png` });
      }
    }
    await page.setViewport({ width: 1440, height: 900 });
  }
  // the system's theme: data-theme is gone
  await chooseTheme("system");
  const system = await page.evaluate(() => document.documentElement.dataset.theme ?? "none");
  if (system !== "none") problems.push(`theme: choosing the system's theme leaves data-theme=${system}`);
}

await browser.close();

if (problems.length) {
  console.error("ui-check FAILED:\n" + [...new Set(problems)].join("\n"));
  process.exit(1);
}
console.log(`ui-check ok: all settings drawn, ${VIEWS.length} screens at ${WIDTHS.map((x) => x[0]).join(", ")} px, shots in ${out}`);
