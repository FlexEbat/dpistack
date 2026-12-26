import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { levelOf, levelWord, checkSummary, scopeText, tokenBody, sessionRows, tokenRows, loginRows, resultWord, SCOPES, SIGN_OUT_ALL_QUESTION, TOKEN_SHOWN_ONCE, TOKEN_NAME_RE } from "../modules/security-model.js";
import { start } from "../modules/security.js";
import { startUsers, profileRows } from "../modules/account.js";

const here = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");

test("levels and words", () => {
  assert.equal(levelOf("crit"), "crit");
  assert.equal(levelOf("na"), "na");
  assert.equal(levelOf("weird"), "na");
  assert.equal(levelWord("warn"), "warning");
  assert.equal(levelWord("na"), "not known");
  assert.equal(checkSummary({ ok: 3, warn: 1, crit: 2, na: 0 }), "3 ok, 1 warning, 2 critical, 0 not known");
  assert.equal(checkSummary({ ok: 1, warn: 2, crit: 0, na: 1 }), "1 ok, 2 warnings, 0 critical, 1 not known");
  assert.equal(checkSummary(null), "");
});

test("a scope is read only or a role, and never more than the owner", () => {
  assert.match(scopeText("read"), /read only/);
  assert.match(scopeText("analyst"), /role analyst, never more than its owner may do/);
  assert.deepEqual(SCOPES, ["read", "viewer", "analyst", "operator", "admin"]);
});

test("the body of a new token is checked before it is sent", () => {
  assert.deepEqual(tokenBody("ci job", "read", "30").body, { name: "ci job", scope: "read", days: 30 });
  assert.deepEqual(tokenBody("x", "admin", 365).body, { name: "x", scope: "admin", days: 365 });
  for (const bad of ["", "Upper", "-x", "a;b", "a".repeat(33)]) assert.match(tokenBody(bad, "read", 30).error, /name is 1 to 32/, bad);
  assert.match(tokenBody("x", "root", 30).error, /Choose a scope/);
  assert.match(tokenBody("x", "custom", 30).error, /Choose a scope/);
  for (const d of ["0", "366", "1.5", "abc", "", "-1"]) assert.match(tokenBody("x", "read", d).error, /1 to 365/, d);
  assert.ok(TOKEN_NAME_RE.test("a b.c_d-e"));
});

test("session, token and login rows say what the lists need", () => {
  const s = sessionRows([{ handle: "h1", user: "an", ip: "10.0.0.1", user_agent: "Firefox", created: "2026-01-01T00:00:00Z", expires: "2026-01-01T12:00:00Z", current: true }, { handle: "h2", user: "an", created: "x", expires: "y" }]);
  assert.equal(s[0].where, "10.0.0.1");
  assert.equal(s[0].current, true);
  assert.equal(s[1].where, "unknown");
  assert.equal(s[1].client, "unknown");
  assert.equal(s[1].current, false);
  const t = tokenRows([{ id: "1", name: "a", user: "an", scope: "read", created: "2026-01-01T00:00:00Z", expires: "2026-04-01T00:00:00Z", expired: false, last_used: "2026-01-02T00:00:00Z" }, { id: "2", name: "b", user: "an", scope: "admin", created: "c", expires: "e", expired: true }]);
  assert.equal(t[0].status, "active");
  assert.equal(t[1].status, "expired");
  assert.equal(t[1].lastUsed, "not since the panel started");
  assert.notEqual(t[0].lastUsed, "not since the panel started");
  const l = loginRows([{ ts: "2026-01-01T00:00:00Z", user: "an", ip: "1.2.3.4", result: "ok" }, { ts: "x", user: "an", ip: "", result: "denied" }, { ts: "y", user: "an", result: "error" }]);
  assert.deepEqual(l.map((x) => x.level), ["ok", "warn", "warn"]);
  assert.equal(resultWord("denied"), "refused: wrong user or password");
  assert.equal(resultWord("error"), "refused: too many tries");
  assert.equal(sessionRows(null).length, 0);
});

test("the texts say what a person needs to know before they act", () => {
  assert.match(SIGN_OUT_ALL_QUESTION, /yours too/);
  assert.match(SIGN_OUT_ALL_QUESTION, /API tokens are not affected/);
  assert.match(TOKEN_SHOWN_ONCE, /only once/);
});

// ---- the screen, on a small DOM ----

function node(tag) {
  return {
    tag, textContent: "", className: "", children: [], value: "", checked: false, disabled: false, hidden: false, type: "", attrs: {}, listeners: {},
    append(...c) { this.children.push(...c); },
    replaceChildren(...c) { this.children = c; },
    setAttribute(k, v) { this.attrs[k] = v; },
    addEventListener(n, f) { this.listeners[n] = f; },
    removeEventListener(n) { delete this.listeners[n]; },
  };
}
const find = (n, pred, out = []) => (pred(n) && out.push(n), (n.children || []).forEach((c) => find(c, pred, out)), out);
const text = (n) => [n.textContent, ...(n.children || []).map(text)].join(" ");

function screen(perms, over = {}) {
  globalThis.document = { createElement: node };
  const confirms = [];
  globalThis.window = { confirm: (m) => (confirms.push(m), over.confirm ?? true) };
  Object.defineProperty(globalThis, "navigator", { value: { clipboard: { writeText: async (t) => { screen.copied = t; } } }, configurable: true, writable: true });
  const areas = {};
  for (const k of ["error", "message", "checkBox", "checkSummary", "checkList", "sessions", "tokens", "tokenAllBox", "secretBox", "secret", "secretNote", "logins", "loginScopeBox", "signOutAll"]) areas[k] = node("div");
  for (const k of ["run", "endOthers", "tokenCreate", "secretCopy", "secretHide", "tokenAll", "tokenName", "tokenScope", "tokenDays", "loginScope"]) areas[k] = node("input");
  areas.tokenDays.value = "90";
  areas.loginScope.value = "mine";
  return { areas, confirms, perms };
}

const checkDoc = { counts: { ok: 1, warn: 1, crit: 0, na: 0 }, checks: [{ id: "tls", level: "warn", title: "Encryption", detail: "plain HTTP", fix: "dpistack settings set NGINX_TLS=selfsigned" }, { id: "x", level: "ok", title: "Fine", detail: "ok", fix: "" }] };
const sessionsDoc = { sessions: [{ handle: "aaaaaaaaaaaaaaaa", user: "an", ip: "10.0.0.1", user_agent: "Firefox", created: "2026-01-01T00:00:00Z", expires: "2026-01-01T12:00:00Z", current: true }, { handle: "bbbbbbbbbbbbbbbb", user: "an", ip: "10.0.0.2", user_agent: "curl", created: "2026-01-01T00:00:00Z", expires: "2026-01-01T12:00:00Z", current: false }] };
const tokensDoc = { tokens: [{ id: "11111111", name: "backup", user: "an", scope: "read", created: "2026-01-01T00:00:00Z", expires: "2026-04-01T00:00:00Z", expired: false }] };
const loginsDoc = { logins: [{ ts: "2026-01-01T00:00:00Z", user: "an", ip: "10.0.0.1", result: "ok" }] };

function apiFor(log, over = {}) {
  return async (p, o) => {
    log.push([p, o && o.method, o && o.body]);
    if (over[p]) return over[p](o);
    if (p === "/api/security/check") return checkDoc;
    if (p.startsWith("/api/security/sessions/revoke")) return { ended: 2 };
    if (p.startsWith("/api/security/sessions")) return o && o.method === "DELETE" ? { ok: true } : sessionsDoc;
    if (p.startsWith("/api/security/tokens")) return o && o.method === "POST" ? { id: "abcd1234", token: "dpt_SECRET", expires: "2030-01-01T00:00:00Z" } : o && o.method === "DELETE" ? { ok: true } : tokensDoc;
    if (p.startsWith("/api/security/logins")) return loginsDoc;
    return {};
  };
}
const ADMIN = ["view", "audit.view", "users.manage"];
const wait = () => new Promise((r) => setTimeout(r, 15));

test("an admin sees every part: the check, sessions, tokens, history", async () => {
  const { areas, perms } = screen(ADMIN);
  const stop = start(apiFor([]), areas, () => assert.fail(), perms);
  await wait();
  stop();
  assert.equal(areas.checkSummary.textContent, "1 ok, 1 warning, 0 critical, 0 not known");
  assert.match(text(areas.checkList), /To fix: dpistack settings set NGINX_TLS=selfsigned/);
  assert.match(text(areas.sessions), /10\.0\.0\.1/);
  assert.match(text(areas.sessions), /this one/);
  assert.match(text(areas.tokens), /backup/);
  assert.match(text(areas.logins), /signed in/);
  assert.equal(areas.checkBox.hidden, false);
  assert.equal(areas.signOutAll.hidden, false);
  assert.equal(areas.tokenAllBox.hidden, false);
  assert.equal(areas.loginScopeBox.hidden, false);
  assert.equal(areas.secretBox.hidden, true, "no secret on a fresh screen");
  assert.equal(areas.tokenScope.children.length, 5);
});

test("what needs a permission is hidden and not even requested without it", async () => {
  for (const [perms, check, signOut, all] of [[["view", "audit.view"], true, false, false], [["view"], false, false, false]]) {
    const { areas } = screen(perms);
    const log = [];
    const stop = start(apiFor(log), areas, () => assert.fail(), perms);
    await wait();
    stop();
    assert.equal(!areas.checkBox.hidden, check);
    assert.equal(!areas.signOutAll.hidden, signOut);
    assert.equal(!areas.tokenAllBox.hidden, all);
    assert.equal(log.some((c) => c[0] === "/api/security/check"), check);
    assert.equal(!areas.loginScopeBox.hidden, check);
  }
});

test("making a token: refused locally when wrong, else posted, the secret shown once, the list read again", async () => {
  const { areas, perms } = screen(ADMIN);
  const log = [];
  const stop = start(apiFor(log), areas, () => assert.fail(), perms);
  await wait();
  const posts = () => log.filter((c) => c[1] === "POST" && c[0] === "/api/security/tokens");
  areas.tokenName.value = "Bad Name";
  areas.tokenScope.value = "read";
  await areas.tokenCreate.listeners.click();
  assert.match(areas.error.textContent, /name is 1 to 32/);
  assert.equal(posts().length, 0);
  areas.tokenName.value = "backup script";
  areas.tokenScope.value = "analyst";
  areas.tokenDays.value = "30";
  const before = log.filter((c) => c[0].startsWith("/api/security/tokens") && !c[1]).length;
  await areas.tokenCreate.listeners.click();
  assert.deepEqual(JSON.parse(posts()[0][2]), { name: "backup script", scope: "analyst", days: 30 });
  assert.equal(areas.secret.textContent, "dpt_SECRET");
  assert.equal(areas.secretBox.hidden, false);
  assert.match(areas.secretNote.textContent, /only once/);
  assert.equal(areas.tokenName.value, "");
  assert.equal(areas.tokenCreate.disabled, false);
  assert.ok(log.filter((c) => c[0].startsWith("/api/security/tokens") && !c[1]).length > before, "the list is read again");
  await areas.secretHide.listeners.click();
  assert.equal(areas.secret.textContent, "");
  assert.equal(areas.secretBox.hidden, true);
  stop();
});

test("the secret is cleared when the screen is left, and can be copied", async () => {
  const { areas, perms } = screen(ADMIN);
  const stop = start(apiFor([]), areas, () => assert.fail(), perms);
  await wait();
  areas.tokenName.value = "x";
  areas.tokenScope.value = "read";
  await areas.tokenCreate.listeners.click();
  await areas.secretCopy.listeners.click();
  assert.equal(screen.copied, "dpt_SECRET");
  assert.equal(areas.message.textContent, "Copied.");
  stop();
  assert.equal(areas.secret.textContent, "", "leaving the screen forgets the secret");
  assert.equal(areas.secretBox.hidden, true);
  assert.equal(areas.run.listeners.click, undefined, "the listeners are removed");
});

test("a refused token (the server says why) shows its words and the button is free again", async () => {
  const { areas, perms } = screen(["view"]);
  const stop = start(apiFor([], { "/api/security/tokens": (o) => { if (o && o.method === "POST") throw Object.assign(new Error("tokens create: the scope admin holds more than an may do"), { status: 400 }); return tokensDoc; } }), areas, () => assert.fail(), perms);
  await wait();
  areas.tokenName.value = "x";
  areas.tokenScope.value = "admin";
  await areas.tokenCreate.listeners.click();
  stop();
  assert.match(areas.error.textContent, /more than an may do/);
  assert.equal(areas.tokenCreate.disabled, false);
  assert.equal(areas.secretBox.hidden, true);
});

test("revoking a token asks first, and declining sends nothing", async () => {
  for (const [answer, sent] of [[true, true], [false, false]]) {
    const { areas, confirms, perms } = screen(ADMIN, { confirm: answer });
    const log = [];
    const stop = start(apiFor(log), areas, () => assert.fail(), perms);
    await wait();
    await find(areas.tokens, (n) => n.tag === "button" && n.textContent === "Revoke")[0].listeners.click();
    stop();
    assert.match(confirms[0], /Revoke the token "backup"/);
    assert.equal(log.some((c) => c[1] === "DELETE" && c[0] === "/api/security/tokens/11111111"), sent);
  }
});

test("ending a session, the others, and everyone", async () => {
  const { areas, confirms, perms } = screen(ADMIN);
  const log = [];
  const stop = start(apiFor(log), areas, () => assert.fail(), perms);
  await wait();
  const buttons = find(areas.sessions, (n) => n.tag === "button");
  assert.deepEqual(buttons.map((b) => b.textContent), ["Sign out", "End"], "the current one is a sign out");
  await buttons[1].listeners.click();
  assert.ok(log.some((c) => c[1] === "DELETE" && c[0] === "/api/security/sessions/bbbbbbbbbbbbbbbb"));
  assert.equal(areas.message.textContent, "Session ended.");
  await areas.endOthers.listeners.click();
  assert.ok(log.some((c) => c[1] === "POST" && c[0] === "/api/security/sessions/revoke-others"));
  assert.equal(areas.message.textContent, "2 other sessions ended.");
  assert.equal(confirms.length, 0, "ending your own others needs no question");
  await areas.signOutAll.listeners.click();
  assert.match(confirms[0], /Sign everyone out/);
  assert.ok(log.some((c) => c[1] === "POST" && c[0] === "/api/security/sessions/revoke-all"));
  stop();
});

test("signing everyone out asks first and declining sends nothing", async () => {
  const { areas, perms } = screen(ADMIN, { confirm: false });
  const log = [];
  const stop = start(apiFor(log), areas, () => assert.fail(), perms);
  await wait();
  await areas.signOutAll.listeners.click();
  stop();
  assert.ok(!log.some((c) => c[0].endsWith("revoke-all")));
});

test("the scope of the history and of the token list follow their switches", async () => {
  const { areas, perms } = screen(ADMIN);
  const log = [];
  const stop = start(apiFor(log), areas, () => assert.fail(), perms);
  await wait();
  areas.loginScope.value = "all";
  await areas.loginScope.listeners.change();
  assert.ok(log.some((c) => c[0] === "/api/security/logins?all=1"));
  areas.tokenAll.checked = true;
  await areas.tokenAll.listeners.change();
  assert.ok(log.some((c) => c[0] === "/api/security/tokens?all=1"));
  stop();
  assert.equal(areas.loginScope.listeners.change, undefined);
});

test("a failing read shows its message, one part failing leaves the others, a 401 is passed on", async () => {
  let { areas, perms } = screen(ADMIN);
  let stop = start(apiFor([], { "/api/security/check": () => { throw Object.assign(new Error("security check: jq is needed"), { status: 500 }); } }), areas, () => assert.fail(), perms);
  await wait();
  stop();
  assert.match(areas.error.textContent, /jq is needed/);
  assert.match(text(areas.sessions), /10\.0\.0\.1/, "the sessions still drew");
  assert.match(text(areas.logins), /signed in/);

  ({ areas, perms } = screen(ADMIN));
  let out = 0;
  stop = start(async () => { throw Object.assign(new Error("no"), { status: 401 }); }, areas, () => out++, perms);
  await wait();
  stop();
  assert.ok(out >= 1);
});

test("the page has the Security screen: the menu entry in Admin, every element, and the wiring", () => {
  const html = here("index.html");
  const app = here("app.js");
  assert.match(html, /id="view-security"/);
  const admin = html.match(/aria-label="Admin">[\s\S]*?<\/div>/)[0];
  assert.match(admin, /data-view="security"/);
  const ids = ["sec-error", "sec-message", "sec-check-box", "sec-check-summary", "sec-check-list", "sec-run", "sec-sessions", "sec-others", "sec-signout-all", "sec-tokens", "sec-token-all-box", "sec-token-all", "sec-token-name", "sec-token-scope", "sec-token-days", "sec-token-create", "sec-secret-box", "sec-secret", "sec-secret-note", "sec-secret-copy", "sec-secret-hide", "sec-logins", "sec-login-scope-box", "sec-login-scope"];
  for (const id of ids) {
    assert.match(html, new RegExp(`id="${id}"`), id);
    assert.ok(app.includes(`$("${id}")`), id);
  }
  assert.match(app, /"audit", "security"/);
  assert.match(html, /id="sec-secret-box" class="secret-box" hidden/, "the secret box starts hidden");
  assert.match(html, /id="sec-token-days"[^>]*value="90"/);
  assert.match(html, /There is no session key to rotate/);
  assert.match(here("app.css"), /\.secret-box/);
  assert.match(here("app.css"), /\.secret-box/);
});

test("the Security screen runs only the check, and reads nothing that belongs to the person", async () => {
  const { areas, perms } = screen(ADMIN);
  const only = {};
  for (const k of ["error", "message", "checkBox", "checkSummary", "checkList", "run"]) only[k] = areas[k]; // no personal element at all
  const log = [];
  const stop = start(apiFor(log), only, () => assert.fail(), perms, { check: true, personal: false });
  await wait();
  stop();
  assert.deepEqual(log.map((l) => l[0]), ["/api/security/check"]);
  assert.match(text(only.checkList), /To fix/);
});

test("the Account screen runs the personal lists, and the check, which runs a command on the machine, stays on Security", async () => {
  const { areas, perms } = screen(ADMIN);
  const log = [];
  const stop = start(apiFor(log), areas, () => assert.fail(), perms, { check: false, personal: true });
  await wait();
  stop();
  const paths = log.map((l) => l[0]).sort();
  assert.deepEqual(paths, ["/api/security/logins", "/api/security/sessions", "/api/security/tokens"]);
  assert.match(text(areas.sessions), /this one/);
  assert.equal(areas.checkSummary.textContent, "", "the check was not drawn");
  assert.equal(areas.tokenScope.children.length, 5);
});

test("the sessions, tokens and sign ins are tabs of Account, and Security keeps only the check", () => {
  const html = here("index.html");
  const app = here("app.js");
  const sec = html.slice(html.indexOf('id="view-security"'), html.indexOf('id="view-account"'));
  const acc = html.slice(html.indexOf('id="view-account"'), html.indexOf('id="https-notice"') > 0 ? html.indexOf('id="https-notice"') : undefined);
  for (const id of ["sec-sessions", "sec-others", "sec-tokens", "sec-token-create", "sec-secret-box", "sec-logins", "sec-login-scope"]) {
    assert.ok(!sec.includes(`id="${id}"`), `${id} left Security`);
    assert.ok(acc.includes(`id="${id}"`), `${id} is on Account`);
  }
  for (const id of ["sec-check-box", "sec-check-list", "sec-run"]) assert.ok(sec.includes(`id="${id}"`), id);
  assert.deepEqual([...acc.matchAll(/data-tab="(\w+)"/g)].map((m) => m[1]), ["profile", "signin", "sessions", "tokens", "history", "prefs", "activity"]);
  assert.deepEqual([...acc.matchAll(/data-pane="(\w+)"/g)].map((m) => m[1]), ["profile", "signin", "sessions", "tokens", "history", "prefs", "activity"]);
  assert.match(acc, /id="account-pane-profile"[^>]*data-pane="profile">/, "the first pane is shown");
  assert.match(acc, /id="account-pane-signin"[^>]*data-pane="signin" hidden>/, "the others wait");
  assert.match(acc, /id="account-pane-sessions"[^>]*hidden>/);
  assert.match(acc, /id="account-password"/, "the password form is in the Sign in pane");
  assert.match(acc, /id="acct-sec-error"[^>]*role="alert"/);
  assert.match(app, /\{ check: true, personal: false \}/);
  assert.match(app, /\{ check: false, personal: true \}/);
  assert.match(app, /startTabs\(\$\("account-tabs"\), \$\("view-account"\), "dpistack\.account\.tab"\)/);
  assert.match(app, /stopAccount\(\);\s+stopPersonal\(\);\s+stopTabs\(\);/);
});

const usersEls = () => {
  globalThis.document = { createElement: node };
  const els = {};
  for (const k of ["error", "message", "manage", "list", "newPerms"]) els[k] = node("div");
  for (const k of ["add", "newName", "newRole", "newPassword"]) els[k] = node("input");
  return els;
};
const usersDoc = { roles: ["admin", "viewer", "custom"], permissions: ["view", "rules.edit"], users: [{ name: "an", role: "admin", perms: [], two_factor: true }, { name: "bo", role: "viewer", perms: [], two_factor: false, locked_until: "2030-01-01T00:00:00Z" }] };

test("Users and roles: without users.manage the block stays hidden and nothing is requested", async () => {
  const els = usersEls();
  const log = [];
  const stop = startUsers(apiFor(log), els, () => assert.fail(), { name: "an", role: "viewer", perms: ["view"] });
  await wait();
  stop();
  assert.equal(els.manage.hidden, true);
  assert.deepEqual(log, []);
});

test("Users and roles: with users.manage the list is read and drawn, and one cannot remove or disable oneself", async () => {
  const els = usersEls();
  const log = [];
  const stop = startUsers(apiFor(log, { "/api/users": async () => usersDoc }), els, () => assert.fail(), { name: "an", role: "admin", perms: ADMIN });
  await wait();
  stop();
  assert.equal(els.manage.hidden, false);
  assert.deepEqual(log.map((l) => l[0]), ["/api/users"]);
  const rows = find(els.list, (n) => n.tag === "tr").slice(1);
  assert.equal(rows.length, 2);
  const own = find(rows[0], (n) => n.tag === "button" && ["Remove", "Disable"].includes(n.textContent));
  assert.ok(own.length === 2 && own.every((b) => b.disabled), "the own row has no Remove or Disable");
  assert.match(text(rows[1]), /locked/);
  assert.equal(els.newRole.children.length, 3);
});

test("Security carries a standing HTTPS note, shown only when the page is not on HTTPS, with the words of the pop-up", () => {
  const html = here("index.html");
  const app = here("app.js");
  const sec = html.slice(html.indexOf('id="view-security"'), html.indexOf('id="view-account"'));
  const note = sec.slice(sec.indexOf('id="sec-https"'), sec.indexOf('id="security-tabs"'));
  assert.match(note, /role="status" hidden>/, "hidden until the page is judged");
  const pop = html.slice(html.indexOf('id="https-notice"'));
  const words = (s) => s.match(/This page was opened over plain HTTP[^<]*/)[0];
  assert.equal(words(note), words(pop), "one wording, one Russian text");
  assert.match(note, /<strong>Use HTTPS<\/strong>/);
  assert.match(app, /\$\("sec-https"\)\.hidden = !httpsNotice\.needsNotice\(location\.protocol\)/);
});

test("Users and roles is a tab of Security (shown only with users.manage), and Account no longer holds the user list", () => {
  const html = here("index.html");
  const app = here("app.js");
  const sec = html.slice(html.indexOf('id="view-security"'), html.indexOf('id="view-account"'));
  const acc = html.slice(html.indexOf('id="view-account"'), html.indexOf('</main>'));
  assert.deepEqual([...sec.matchAll(/data-tab="(\w+)"/g)].map((m) => m[1]), ["check", "users"]);
  assert.deepEqual([...sec.matchAll(/data-pane="(\w+)"/g)].map((m) => m[1]), ["check", "users"]);
  assert.match(sec, /id="security-tab-users"[^>]*hidden>Users and roles</);
  for (const id of ["account-manage", "account-list", "account-add", "account-new-name", "account-new-role", "account-new-password"]) {
    assert.ok(sec.includes(`id="${id}"`), `${id} is on Security`);
    assert.ok(!acc.includes(`id="${id}"`), `${id} left Account`);
  }
  assert.match(app, /\$\("security-tab-users"\)\.hidden = !me\.perms\.includes\("users\.manage"\)/);
  assert.match(app, /startTabs\(\$\("security-tabs"\), \$\("view-security"\), "dpistack\.security\.tab"\)/);
  assert.match(app, /stopUsers\(\);\s+stopCheck\(\);\s+stopTabs\(\);/);
});

test("Profile: the name, the role, the rights and the second factor of the signed in person, read only", () => {
  const rows = (me) => Object.fromEntries(profileRows(me));
  assert.deepEqual(profileRows({ name: "an", role: "admin", perms: ["view", "users.manage"], two_factor: true }), [
    ["Name", "an"],
    ["Role", "admin"],
    ["Permissions", "users.manage, view"],
    ["Two factor sign in", "On"],
  ]);
  assert.equal(rows({ name: "bo", role: "viewer", perms: [], two_factor: false })["Permissions"], "No permissions");
  assert.equal(rows({ name: "bo", role: "viewer", perms: ["view"], two_factor_required: true })["Two factor sign in"], "Required, not set up yet");
  assert.equal(rows({ name: "bo", role: "viewer", perms: ["view"] })["Two factor sign in"], "Off");
  assert.equal(rows({ name: "bo", role: "viewer" })["Permissions"], "No permissions", "a missing list is no rights");
  const html = here("index.html");
  const pane = html.slice(html.indexOf('id="account-pane-profile"'), html.indexOf('id="account-pane-signin"'));
  assert.match(pane, /<dl id="account-profile"/);
  assert.doesNotMatch(pane, /<input|<button|<form/, "nothing to edit");
  assert.match(here("app.js"), /profile: \$\("account-profile"\)/);
  const ru = here("i18n/ru.json");
  for (const k of ["Profile", "Permissions", "No permissions", "On", "Off", "Required, not set up yet", "Your name and role are set by an administrator."]) assert.ok(ru.includes(`"${k}":`), k);
});

test("AI scopes require a distinct token kind and valid expiration", () => {
  assert.deepEqual(tokenBody("reader", "ai:read", 30).body, { name: "reader", scope: "ai:read", days: 30, kind: "ai" });
  assert.ok(tokenBody("reader", "ai:propose", 366).error);
  assert.ok(tokenBody("reader", "ai:write", 30).error);
});

test("AI scopes reveal address restrictions and submit the selected list", async (t) => {
  const { areas, perms } = screen(ADMIN);
  Object.assign(areas, { ai: true, restrictions: node("label"), addresses: node("input") });
  const log = [];
  const stop = start(apiFor(log), areas, () => assert.fail(), perms);
  t.after(stop);
  await wait();
  assert.equal(areas.restrictions.hidden, true);
  assert.deepEqual(areas.tokenScope.children.slice(-2).map((o) => o.value), ["ai:read", "ai:propose"]);
  areas.tokenScope.value = "ai:read";
  areas.tokenScope.onchange();
  assert.equal(areas.restrictions.hidden, false);
  areas.tokenName.value = "reader";
  areas.tokenDays.value = "7";
  areas.addresses.value = "192.0.2.1, 2001:db8::/32";
  await areas.tokenCreate.listeners.click();
  const post = log.find(([path, method]) => path === "/api/security/tokens" && method === "POST");
  assert.deepEqual(JSON.parse(post[2]), { kind: "ai", name: "reader", days: 7, scope: "ai:read", addresses: ["192.0.2.1", "2001:db8::/32"] });
  areas.tokenScope.value = "read";
  areas.tokenScope.onchange();
  assert.equal(areas.restrictions.hidden, true);
});
