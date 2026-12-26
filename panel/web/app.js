import { start as startOverview } from "./modules/overview.js";
import { start as startComponents } from "./modules/components.js";
import { start as startConfigs } from "./modules/configs.js";
import { start as startRules } from "./modules/rules.js";
import { start as startLogs } from "./modules/logs.js";
import { parseLive } from "./modules/events-model.js";
import { start as startEvents } from "./modules/events.js";
import { start as startMetrics } from "./modules/metrics.js";
import { start as startTests } from "./modules/tests.js";
import { start as startAlerts } from "./modules/alerts.js";
import { start as startIfaces } from "./modules/ifaces.js";
import { start as startMode } from "./modules/mode.js";
import { start as startNetwork } from "./modules/network.js";
import { start as startIps } from "./modules/ips.js";
import { start as startAlertCenter } from "./modules/alertcenter.js";
import { start as startTraffic } from "./modules/traffic.js";
import { start as startRules2 } from "./modules/rules2.js";
import { start as startTabs } from "./modules/tabs.js";
import { start as startExceptions } from "./modules/exceptions.js";
import { start as startHistory } from "./modules/history.js";
import * as topbar from "./modules/topbar.js";
import * as help from "./modules/help.js";
import * as search from "./modules/search.js";
import * as pivot from "./modules/pivot.js";
import * as tourMod from "./modules/tour.js";
import * as range from "./modules/range.js";
import * as preferences from "./modules/preferences.js";
import { start as startSettings } from "./modules/settings.js";
import * as ai from "./modules/ai.js";
import * as account from "./modules/account.js";
import * as activity from "./modules/activity.js";
import * as login from "./modules/login.js";
import * as httpsNotice from "./modules/httpsnotice.js";
import * as security from "./modules/security.js";
import { start as startAudit } from "./modules/audit.js";
import { start as startBackups } from "./modules/backups.js";
import * as shell from "./modules/shell.js";
import * as i18n from "./modules/i18n.js";
import * as theme from "./modules/theme.js";
import { start as startPrefs } from "./modules/prefs.js";
import { createGeo } from "./modules/geo.js";
import { start as startVersion } from "./modules/version.js";
import { menu, noteHeight, revealOnce, skipLink } from "./modules/chrome.js";

const REPO_URL = "https://github.com/FlexEbat/dpistack";
const $ = (id) => document.getElementById(id);

function cookie(name) {
  const hit = document.cookie.split("; ").find((c) => c.startsWith(name + "="));
  return hit ? decodeURIComponent(hit.slice(name.length + 1)) : "";
}

async function api(path, options = {}) {
  const headers = { ...options.headers };
  if (options.method && options.method !== "GET") {
    headers["X-CSRF-Token"] = cookie("dpistack_csrf");
  }
  const res = await fetch(path, { ...options, headers });
  if (res.ok && path === "/api/pcap" && options.method === "POST") {
    if (res.headers.get("Content-Type") !== "application/vnd.tcpdump.pcap") throw new Error("packet export unavailable");
    return res.blob();
  }
  const body = await (path.startsWith("/api/eve?") ? res.text().then(parseLive) : res.json()).catch(() => ({}));
  if (!res.ok) {
    const err = new Error(body.error || `Error ${res.status}`);
    err.status = res.status;
    err.body = body; // a refusal carries the checker's words in body.output
    if (res.status === 403) err.message = account.refusal(body) || err.message;
    throw err;
  }
  return body;
}


// The heading of the sign-in page names the step that is showing: the form,
// the second factor, its set up, or the recovery codes. The steps are shown
// and hidden in several places, so the heading follows the `hidden` attribute.
const LOGIN_STEPS = [
  ["login-form", "Sign in"],
  ["login-totp-form", "Two factor sign in"],
  ["login-enrol-form", "Set up two factor"],
  ["login-recovery", "Save your recovery codes"],
];
function followLoginSteps() {
  const title = $("login-title");
  if (!title) return;
  const update = () => {
    const shown = LOGIN_STEPS.find(([id]) => !$(id).hidden);
    if (shown) title.textContent = shown[1];
  };
  const watch = new MutationObserver(update);
  for (const [id] of LOGIN_STEPS) watch.observe($(id), { attributes: true, attributeFilter: ["hidden"] });
  update();
}
followLoginSteps();

function show(id) {
  $("login").hidden = id !== "login";
  $("overview").hidden = id !== "overview";
}

const VIEWS = ["overview", "network", "traffic", "components", "ips", "settings", "configs", "rules", "exceptions", "logs", "events", "metrics", "history", "tests", "alerts", "audit", "security", "backups", "account", "ai"];
let me = { name: "", role: "", perms: ["view"] };
let stopView = null;

// Every screen starts when shown and returns a stop function, so a hidden
// screen polls nothing and holds no stream.
const SCREENS = {
  overview: () =>
    startOverview(
      api,
      { overall: $("overall"), components: $("components"), checks: $("checks"), error: $("overview-error"), hostBox: $("host-box"), host: $("host"), ifaces: $("host-ifaces"), glanceBox: $("glance-box"), cards: $("glance-cards"), warnings: $("glance-warnings"), alertsBox: $("alerts-box"), severity: $("alerts-severity"), recent: $("alerts-recent"), trafficBox: $("traffic-box"), traffic: $("traffic"), flowBox: $("flow-box"), flowNote: $("flow-note"), flowRange: $("flow-range"), flowGroup: $("flow-group"), flowTitle: $("flow-title"), appsTitle: $("apps-title"), flowLegend: $("flow-legend"), flowChart: $("flow-chart"), appsBox: $("apps-box"), apps: $("apps-list"), talkersBox: $("talkers-box"), talkers: $("talkers-list"), remoteBox: $("remote-box"), remote: $("remote-list"), remoteCredit: $("remote-credit"), geoMode: $("geo-mode"), get geo() { return geo; }, systemToggle: $("system-toggle"), systemBox: $("system-box") },
      showLogin,
    ),
  components: () => {
    const stopList = startComponents(
      api,
      { list: $("components-list"), error: $("components-error"), message: $("components-message"), databases: $("components-databases") },
      showLogin,
    );
    const stopIfaces = startIfaces(
      api,
      {
        root: $("ifaces"),
        error: $("ifaces-error"),
        message: $("ifaces-message"),
        list: $("ifaces-list"),
        name: $("ifaces-name"),
        add: $("ifaces-add"),
      },
      showLogin,
    );
    return () => {
      stopList();
      stopIfaces();
    };
  },
  settings: () =>
    startSettings(
      api,
      {
        root: $("view-settings"),
        preset: idsPreset,
        error: $("settings-error"),
        message: $("settings-message"),
        result: $("settings-result"),
        groups: $("settings-groups"),
        count: $("settings-count"),
        advanced: $("settings-advanced"),
        check: $("settings-check"),
        apply: $("settings-apply"),
        revert: $("settings-revert"),
        jobBox: $("settings-job-box"),
        job: $("settings-job"),
        search: $("settings-search"),
        cats: $("settings-cats"),
        details: $("settings-details"),
        diff: $("settings-diff"),
        profiles: $("settings-profiles"),
        profileName: $("settings-profile-name"),
        profileSave: $("settings-profile-save"),
        profileSaveAll: $("settings-profile-save-all"),
        health: $("settings-health"),
        go: (view) => document.querySelector(`#nav button[data-view="${view}"]`).click(),
        canGo: (view) => !document.querySelector(`#nav button[data-view="${view}"]`)?.hidden,
        openBuildInfo: () => $("version-badge").click(),
      },
      showLogin,
    ),
  configs: () =>
    startConfigs(
      api,
      {
        name: $("cfg-name"),
        editor: $("cfg-editor"),
        cm: $("cfg-cm"),
        about: $("cfg-about"),
        state: $("cfg-state"),
        lines: $("cfg-lines"),
        pos: $("cfg-pos"),
        marks: $("cfg-marks"),
        merge: $("cfg-merge"),
        check: $("cfg-check"),
        save: $("cfg-save"),
        apply: $("cfg-apply"),
        revert: $("cfg-revert"),
        versions: $("cfg-versions"),
        history: $("cfg-history"),
        historyNote: $("cfg-history-note"),
        historyList: $("cfg-history-list"),
        diff: $("cfg-diff"),
        result: $("cfg-result"),
      },
      showLogin,
    ),
  rules: () => {
    const stopRules = startRules(
      api,
      {
        root: $("view-rules"),
        error: $("rules-error"),
        message: $("rules-message"),
        update: $("rules-update"),
        last: $("rules-last"),
        updateOutput: $("rules-update-output"),
        sources: $("rules-sources"),
        url: $("rules-url"),
        urlAdd: $("rules-url-add"),
        groups: $("rules-groups"),
        group: $("rules-group"),
        groupAdd: $("rules-group-add"),
        q: $("rules-q"),
        search: $("rules-search"),
        results: $("rules-results"),
        disabled: $("rules-disabled"),
        dropping: $("rules-dropping"),
      },
      showLogin,
    );
    const stopRules2 = startRules2(
      api,
      {
        error: $("rules-error"), message: $("rules-message"), stats: $("r2-stats"), history: $("r2-history"),
        class: $("r2-class"), source: $("r2-source"), state: $("r2-state"), text: $("r2-text"), find: $("r2-find"),
        findNote: $("r2-find-note"), findResults: $("r2-find-results"),
        editor: $("r2-editor"), canTest: me.perms.includes("tests.run") && me.perms.includes("rules.edit"), canEdit: me.perms.includes("configs.edit") && me.perms.includes("rules.edit"), reload: $("r2-reload"), check: $("r2-check"), save: $("r2-save"), apply: $("r2-apply"),
        report: $("r2-report"), versions: $("r2-versions"), diff: $("r2-diff"),
      },
      showLogin,
    );
    const stopTabs = startTabs($("rules-tabs"), $("view-rules"), "dpistack.rules.tab");
    return () => {
      stopRules();
      stopRules2();
      stopTabs();
    };
  },
  logs: () =>
    startLogs(
      api,
      {
        component: $("log-component"),
        lines: $("log-lines"),
        show: $("log-show"),
        follow: $("log-follow"),
        output: $("log-output"),
        error: $("logs-error"),
      },
      showLogin,
    ),
  tests: () =>
    startTests(
      api,
      { error: $("tests-error"), buttons: $("tests-buttons"), note: $("tests-note"), result: $("tests-result") },
      showLogin, me,
    ),
  ips: () =>
    startIps(
      api,
      { ids: { root: $("ids-panel"), review: $("ids-review"), categories: $("ids-categories"), history: $("ids-history"), diagnostics: $("ids-checks"), score: $("ids-score"), offloads: $("ids-offloads"), policy: $("ids-policy"), bypass: $("ids-bypass"), loss: $("ids-loss"), flows: $("ids-flows"), tls: $("ids-tls"), cards: $("ids-cards"), rankings: $("ids-rankings"), visibility: $("ids-visibility"), coverage: $("ids-coverage"), ports: $("ids-ports"), charts: $("ids-charts") },
        ipsOnly: [$("ips-live"), $("ips-latest")], refresh: $("ips-refresh"),
        error: $("ips-error"), summary: $("ips-summary"), checks: $("ips-checks"), counters: $("ips-counters"), rules: $("ips-rules"), blocked: $("ips-blocked"), sids: $("ips-sids"), run: $("ips-run"), note: $("ips-test-note"), result: $("ips-test-result"), pcap: { file: $("ips-pcap-file"), run: $("ips-pcap-run"), msg: $("ips-pcap-msg"), result: $("ips-pcap-result") }, hosts: { block: $("ips-block"), allow: $("ips-allow"), address: $("ips-host-address"), days: $("ips-host-days"), note: $("ips-host-note"), addBlock: $("ips-host-block"), addAllow: $("ips-host-allow"), msg: $("ips-host-msg") } },
      showLogin,
    ),
  network: () =>
    startNetwork(api, { report: $("network-report"), interfaces: $("network-interfaces"), me, runSearch,
      block(ip) { showView("ips", () => { const field = $("ips-host-address"); field.value = ip; field.focus(); }); },
      stage(values) { idsPreset = { values, search: "NET_SEGMENTS" }; showView("settings"); }, error: $("network-error"), topology: $("network-topology"), visibility: $("network-visibility"), others: $("network-others"), ifaces: $("network-ifaces") }, showLogin),
  history: () =>
    startHistory(
      api,
      {
        kind: $("history-kind"),
        date: $("history-date"),
        load: $("history-load"),
        message: $("history-message"),
        report: $("history-report"),
        known: $("history-known"),
        get geo() {
          return geo;
        },
      },
      showLogin,
    ),
  exceptions: () =>
    startExceptions(
      api,
      {
        error: $("exc-error"), message: $("exc-message"), summary: $("exc-summary"), hint: $("exc-hint"), list: $("exc-list"),
        kind: $("exc-kind"), sid: $("exc-sid"), scope: $("exc-scope"), scopeBox: $("exc-scope-box"), side: $("exc-side"), sideBox: $("exc-side-box"),
        ip: $("exc-ip"), ipBox: $("exc-ip-box"), count: $("exc-count"), countBox: $("exc-count-box"), seconds: $("exc-seconds"), secondsBox: $("exc-seconds-box"),
        expiry: $("exc-expiry"), days: $("exc-days"), daysBox: $("exc-days-box"), note: $("exc-note"), add: $("exc-add"),
      },
      showLogin,
    ),
  traffic: () =>
    startTraffic(
      api,
      {
        canDownload: me.perms.includes("pcap.download"),
        period: $("traffic-period"),
        from: $("traffic-from"),
        to: $("traffic-to"),
        load: $("traffic-load"),
        older: $("traffic-older"),
        error: $("traffic-error"), notes: $("traffic-notes"), controls: $("traffic-controls"), tabs: $("traffic-tabs"), text: $("traffic-q"), external: $("traffic-external"), detail: $("traffic-detail"), body: $("traffic-body"), get geo() { return geo; } },
      showLogin,
    ),
  alerts: () => {
    const center = startAlertCenter(
      api,
      { error: $("ac-error"), summary: $("ac-summary"), state: $("ac-state"), source: $("ac-source"), severity: $("ac-severity"), assignee: $("ac-assignee"), note: $("ac-note"), refresh: $("ac-refresh"), list: $("ac-list"), history: $("ac-history") },
      showLogin,
      me.perms.includes("events.ack"),
      me.name, { perms: me.perms, showView, runSearch, geo, stage(values, search) {
        idsPreset = { values, search };
        showView("settings");
      } },
    );
    const feed = startAlerts(
      api,
      { error: $("alerts-error"), check: $("al-check"), limit: $("al-limit"), refresh: $("al-refresh"), list: $("al-list") },
      showLogin,
    );
    return () => {
      center();
      feed();
    };
  },
  audit: () =>
    startAudit(
      api,
      {
        error: $("audit-error"),
        form: $("audit-form"),
        user: $("audit-user"),
        action: $("audit-action"),
        result: $("audit-result"),
        since: $("audit-since"),
        limit: $("audit-limit"),
        csv: $("audit-csv"),
        json: $("audit-json"),
        list: $("audit-list"),
      },
      showLogin,
    ),
  backups: () =>
    startBackups(
      api,
      {
        error: $("backups-error"),
        message: $("backups-message"),
        create: $("backups-create"),
        result: $("backups-result"),
        list: $("backups-list"),
      },
      showLogin,
    ),
  security: () => {
    // the tab "Users and roles" is for a role that may manage users
    $("security-tab-users").hidden = !me.perms.includes("users.manage");
    // the pop-up shows once per page load; this note stays on Security for as long as the page is not on HTTPS
    $("sec-https").hidden = !httpsNotice.needsNotice(location.protocol);
    const stopTabs = startTabs($("security-tabs"), $("view-security"), "dpistack.security.tab");
    const stopCheck = security.start(
      api,
      {
        error: $("sec-error"),
        message: $("sec-message"),
        checkBox: $("sec-check-box"),
        checkSummary: $("sec-check-summary"),
        checkList: $("sec-check-list"),
        run: $("sec-run"),
      },
      showLogin,
      me.perms,
      { check: true, personal: false },
    );
    const stopUsers = account.startUsers(
      api,
      {
        error: $("sec-error"),
        message: $("sec-message"),
        manage: $("account-manage"),
        list: $("account-list"),
        add: $("account-add"),
        newName: $("account-new-name"),
        newRole: $("account-new-role"),
        newPerms: $("account-new-perms"),
        newPassword: $("account-new-password"),
      },
      showLogin,
      me,
    );
    return () => {
      stopUsers();
      stopCheck();
      stopTabs();
    };
  },
  ai: () => ai.start(api, me),
  account: () => {
    const stopTabs = startTabs($("account-tabs"), $("view-account"), "dpistack.account.tab");
    // the lists that belong to the person: sessions, tokens and sign ins
    const stopPersonal = security.start(
      api,
      {
        error: $("acct-sec-error"),
        message: $("acct-sec-message"),
        sessions: $("sec-sessions"),
        endOthers: $("sec-others"),
        signOutAll: $("sec-signout-all"),
        tokens: $("sec-tokens"),
        tokenAllBox: $("sec-token-all-box"),
        tokenAll: $("sec-token-all"),
        tokenName: $("sec-token-name"),
        tokenScope: $("sec-token-scope"),
        ai: me.ai, restrictions: $("ai-restrict"), addresses: $("ai-addresses"),
        tokenDays: $("sec-token-days"),
        tokenCreate: $("sec-token-create"),
        secretBox: $("sec-secret-box"),
        secret: $("sec-secret"),
        secretNote: $("sec-secret-note"),
        secretCopy: $("sec-secret-copy"),
        secretHide: $("sec-secret-hide"),
        logins: $("sec-logins"),
        loginScopeBox: $("sec-login-scope-box"),
        loginScope: $("sec-login-scope"),
      },
      showLogin,
      me.perms,
      { check: false, personal: true },
    );
    // the preferences of the account, with the same functions as the switches of the top bar
    const prefView = preferences.start({
      doc: document,
      els: { lang: $("pref-lang"), theme: $("pref-theme"), start: $("pref-start"), range: $("pref-range"), tips: $("pref-tips"), tour: $("pref-tour") },
      langs: i18n.LANG_OPTIONS,
      themes: theme.THEME_OPTIONS,
      ranges: preferences.RANGES,
      screens: preferences.startOptions((v) => account.visibleViews([v], me.perms).length > 0),
      lang: i18n.lang,
      theme: theme.pref,
      range: () => range.current() || "screen",
      startScreen: () => preferences.startView(store, VIEWS, (v) => account.visibleViews([v], me.perms).length > 0) || "overview",
      tips: tips.isOn,
      setLang: chooseLang,
      setTheme: chooseTheme,
      setRange: chooseRange,
      setStart: (v) => {
        try {
          store.setItem(preferences.START_STORE_KEY, v);
        } catch {
          /* the account still remembers it */
        }
        prefsSync?.save("start", v);
      },
      setTips: chooseTips,
      replay: () => tour.start(menuHas),
      onLang: i18n.onChange,
      onRange: range.subscribe,
    });
    const stopActivity = activity.start(api, { list: $("account-activity"), tab: $("account-tab-activity") }, showLogin);
    const showPrefs = () => prefView.show();
    $("account-tab-prefs").addEventListener("click", showPrefs);
    const stopAccount = account.start(
      api,
      {
        error: $("account-error"),
        message: $("account-message"),
        who: $("account-who"),
        profile: $("account-profile"),
        passwordForm: $("account-password"),
        current: $("account-current"),
        next: $("account-next"),
        tfStatus: $("account-2fa-status"),
        tfStart: $("account-2fa-start"),
        tfStartPassword: $("account-2fa-start-password"),
        tfSetup: $("account-2fa-setup"),
        tfQr: $("account-2fa-qr"),
        tfSecret: $("account-2fa-secret"),
        tfConfirm: $("account-2fa-confirm"),
        tfConfirmCode: $("account-2fa-confirm-code"),
        tfCodes: $("account-2fa-codes"),
        tfCodeList: $("account-2fa-codelist"),
        tfCopy: $("account-2fa-copy"),
        tfSaved: $("account-2fa-saved"),
        tfManage: $("account-2fa-manage"),
        tfOff: $("account-2fa-off"),
        tfPassword: $("account-2fa-password"),
        tfCode: $("account-2fa-code"),
        tfNewCodes: $("account-2fa-newcodes"),
      },
      showLogin,
      me,
    );
    return () => {
      stopAccount();
      stopPersonal();
      stopTabs();
      stopActivity();
      $("account-tab-prefs").removeEventListener("click", showPrefs);
      prefView.stop();
    };
  },
  metrics: () =>
    startMetrics(
      api,
      { prefs: prefsSync, error: $("metrics-error"), ranges: $("mx-ranges"), charts: $("mx-charts"), customHours: $("mx-custom-hours"), customApply: $("mx-custom-apply"), rangeHint: $("mx-range-hint") },
      showLogin,
    ),
  events: () =>
    startEvents(
      api,
      {
        error: $("events-error"),
        src: $("ev-src"),
        dst: $("ev-dst"),
        port: $("ev-port"),
        host: $("ev-host"),
        country: $("ev-country"),
        sni: $("ev-sni"),
        from: $("ev-from"),
        to: $("ev-to"),
        store: $("ev-store"),
        flow_id: $("ev-flow"),
        clear: $("ev-clear"),
        clearSearch() {
          $("global-search").value = "";
          history.replaceState(null, "", "#events");
        },
        older: $("ev-older"),
        filters: $("ev-filters"),
        actions: $("ev-actions"),
        type: $("ev-type"),
        q: $("ev-q"),
        limit: $("ev-limit"),
        show: $("ev-show"),
        follow: $("ev-follow"),
        list: $("ev-list"),
        range: $("ev-range"),
        ip: $("ev-ip"),
        sid: $("ev-sid"),
        category: $("ev-category"),
        proto: $("ev-proto"),
        severity: $("ev-severity"),
        domain: $("ev-domain"), suppressed: $("ev-suppressed"),
        group: $("ev-group"),
        exportJSON: $("ev-export-json"),
        exportCSV: $("ev-export-csv"),
        status: $("ev-status"),
        get geo() {
          return geo;
        },
      },
      showLogin,
      search.takePending(),
    ),
};

let idsPreset = "";
let current = "";
let navigation = 0;

function showView(name, ready) {
  if (name === "ai" && !me.ai) name = "overview";
  const ticket = ++navigation;
  const changingScreen = current !== name;
  current = name;
  if (name === "ips") history.replaceState(null, "", shell.hashOf(name));
  if (shell.viewFromHash(location.hash, VIEWS) !== name) location.hash = shell.hashOf(name);
  const btn = document.querySelector(`#nav button[data-view="${name}"]`);
  if (btn) $("page-title").textContent = (name === "ips" ? $("mode-label") : btn).textContent.trim();
  show("overview"); // the signed-in page
  const swap = () => {
    if (ticket !== navigation) return;
    stopView?.();
    if (name === "ips" || name === "components") $(name === "ips" ? "page-mode" : "components-mode").append($("mode"));
    for (const v of VIEWS) $("view-" + v).hidden = v !== name;
    for (const b of document.querySelectorAll("#nav button[data-view]")) {
      if (b.dataset.view === name) b.setAttribute("aria-current", "page");
      else b.removeAttribute("aria-current");
    }
    // A long table can leave the next screen scrolled past its heading.
    if (changingScreen) window.scrollTo({ top: 0, behavior: "instant" });
    stopView = SCREENS[name]();
    idsPreset = "";
    ready?.();
  };
  // A change of screen is a cross fade where the browser can do it (the View
  // Transitions API), and a plain swap where it cannot or motion is reduced.
  if (document.startViewTransition && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
    shell.transition(document, swap, () => ticket !== navigation);
  } else swap();
}

let stopMode = null;
let stopVersion = null;
// The preferences of the signed-in user (theme, language, the system block): kept on
// the server, started after each sign-in and stopped when the sign-in page shows.
let prefsSync = null;
// Where an address is and who owns it (task 87): one cache for the page, one per sign-in.
let geo = null;

const notice = httpsNotice.createNotice({
  dialog: $("https-notice"),
  button: $("https-notice-ok"),
  protocol: location.protocol,
});

async function showOverview() {
  // Who is signed in decides which entries of the menu are shown.
  me = await api("/api/me").catch(() => me);
  // What this user chose in another browser is applied before the first screen.
  prefsSync?.stop();
  geo = createGeo({ api, storage: store, lang: () => i18n.lang, onMode: (m) => prefsSync?.save("geo", m) });
  prefsSync = startPrefs({ api, theme, i18n, storage: store, onGeo: (m) => geo?.adopt(m), onTips: (v) => tips.set(v === "1"), onRange: (v) => setRange(v) }); // store: the browser storage, or one that keeps nothing
  await prefsSync.ready;
  for (const b of document.querySelectorAll("#nav button[data-view]")) {
    b.hidden = (b.dataset.view === "ai" && !me.ai) || !account.visibleViews([b.dataset.view], me.perms).length;
  }
  shell.syncGroups(document);
  stopMode?.();
  $("ids-presets").hidden = !me.perms.includes("settings.edit");
  for (const name of ["full", "light", "offloads", "tune"]) {
    $("ids-" + name).onclick = () => {
      idsPreset = name;
      showView("settings");
    };
  }
  $("mode-actions").hidden = !me.perms.includes("ips.manage");
  stopMode = startMode(api, {
    error: $("mode-error"), status: $("mode-status"), message: $("mode-message"),
    ips: $("mode-ips"), ids: $("mode-ids"), confirm: $("mode-confirm"),
    badge: $("mode-badge"), active: () => current === "components" || current === "ips",
  }, showLogin);
  // The address names the screen; one the user may not use opens Overview.
  const wanted = shell.viewFromHash(location.hash, VIEWS) || preferences.startView(store, VIEWS, (v) => account.visibleViews([v], me.perms).length > 0);
  const allowed = wanted && account.visibleViews([wanted], me.perms).length;
  if (allowed && wanted === "events") {
    $("global-search").value = search.textOf(location.hash);
    search.setPending($("global-search").value);
  }
  showView(allowed ? wanted : "overview");
  // The first sign in of an account shows the tour once, when the person is not typing.
  setTimeout(() => {
    const a = document.activeElement;
    if (!tourMod.done(store) && !(a && /^(input|textarea|select)$/i.test(a.tagName))) tour.start(menuHas);
  }, 1200);
  // A page that was not opened over HTTPS says so, once for each load of it.
  notice.show();
  // The corner: the version, and the update when there is one.
  // The repository links are set here, so the page itself carries no external address.
  for (const a of document.querySelectorAll("a[data-repo]")) {
    a.href = REPO_URL + (a.dataset.repo ? "/" + a.dataset.repo : "");
  }
  // The top bar: the name of the signed-in user.
  $("user-name").textContent = me.name || "User";
  $("user-account").hidden = !account.visibleViews(["account"], me.perms).length;
  $("search-box").hidden = !account.visibleViews(["events"], me.perms).length;
  stopVersion?.();
  stopVersion = startVersion(api, {
    badge: $("version-badge"),
    badgeText: $("version-text"),
    banner: $("update-banner"),
    facts: $("build-facts"),
    close: $("update-close"),
    dialog: $("update-dialog"),
    text: $("update-text"),
    status: $("update-status"),
    log: $("update-log"),
    plan: $("update-plan"),
    planBox: $("update-plan-box"),
    yes: $("update-yes"),
    no: $("update-no"),
  });
}

function showLogin() {
  prefsSync?.stop();
  prefsSync = null;
  navigation++;
  stopMode?.();
  stopMode = null;
  stopVersion?.();
  stopVersion = null;
  stopView?.();
  stopView = null;
  show("login");
  $("password").value = "";
  $("password").focus();
}

// The language menu is on the sign-in page and in the top bar; a click opens it
// and a choice in it changes the language.
// Language and theme are changed here and on the Preferences tab of Account, by the same functions.
const chooseLang = (code) => {
  prefsSync?.save("lang", code);
  return i18n.setLang(code);
};
const chooseTheme = (code) => {
  prefsSync?.save("theme", code);
  return theme.set(code);
};
topbar.langMenu(document, { options: i18n.LANG_OPTIONS, current: i18n.lang, select: chooseLang, onChange: i18n.onChange });
// The theme menu, likewise: the system's theme, light, dark.
theme.init();
topbar.themeMenu(document, { options: theme.THEME_OPTIONS, current: theme.pref, select: chooseTheme });
window.addEventListener("dpistack:pref", (e) => prefsSync?.save(e.detail.key, e.detail.value));

async function boot() {
  await i18n.init(); // the language is on before the first screen is shown
  try {
    await api("/api/status");
    showOverview();
  } catch (err) {
    if (err.status === 401) {
      showLogin();
    } else {
      showOverview(); // the screen shows the error text itself
    }
  }
}

$("login-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  $("login-error").textContent = "";
  try {
    const res = await api("/api/login", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ username: $("username").value.trim(), password: $("password").value }),
    });
    $("password").value = "";
    if (login.needsEnrolment(res)) {
      enrolment.start(res.ticket);
      return;
    }
    if (login.needsSecondFactor(res)) {
      secondFactor.start(res.ticket);
      return;
    }
    await boot();
  } catch (err) {
    $("login-error").textContent = err.message;
  }
});

// The second step of a sign-in whose password was right: the code of the
// authenticator app, or a recovery code. The ticket from the first step is
// kept here only, in memory, until the code is accepted.
const secondFactor = (() => {
  let ticket = "";
  let recovery = false;
  const form = $("login-totp-form");
  const input = $("login-totp-code");
  function paint() {
    const m = login.fieldFor(recovery);
    $("login-totp-label").textContent = m.label;
    input.pattern = m.pattern;
    input.maxLength = m.maxLength;
    input.inputMode = m.inputMode;
    input.value = "";
    $("login-totp-mode").textContent = m.switchText;
    $("login-totp-error").textContent = "";
  }
  function back() {
    ticket = "";
    recovery = false;
    form.hidden = true;
    $("login-form").hidden = false;
    $("password").focus();
  }
  $("login-totp-mode").addEventListener("click", () => {
    recovery = !recovery;
    paint();
    input.focus();
  });
  $("login-totp-back").addEventListener("click", back);
  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    $("login-totp-error").textContent = "";
    try {
      await api("/api/login/totp", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(login.secondFactorBody(ticket, recovery, input.value)),
      });
      ticket = "";
      input.value = "";
      form.hidden = true;
      $("login-form").hidden = false;
      await boot();
    } catch (err) {
      $("login-totp-error").textContent = err.message;
      // A ticket that ended or was used up cannot be tried again.
      if (login.ticketIsGone(err)) back();
      else input.select();
    }
  });
  return {
    start(t) {
      ticket = t;
      recovery = false;
      $("login-form").hidden = true;
      form.hidden = false;
      paint();
      input.focus();
    },
  };
})();

// A sign-in whose password was right but whose account has no second factor
// while the settings require one: show the QR code, take the first code, then
// show the recovery codes once. The ticket stays in memory only.
const enrolment = (() => {
  let ticket = "";
  const form = $("login-enrol-form");
  const input = $("login-enrol-code");
  const codes = $("login-recovery");
  const post = (path, body) =>
    api(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
  function back() {
    ticket = "";
    input.value = "";
    $("login-enrol-secret").textContent = "";
    $("login-enrol-qr").src = "";
    form.hidden = true;
    $("login-form").hidden = false;
    $("password").focus();
  }
  $("login-enrol-back").addEventListener("click", back);
  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    $("login-enrol-error").textContent = "";
    try {
      const res = await post("/api/login/totp/enable", login.enrolBody(ticket, input.value));
      ticket = "";
      input.value = "";
      $("login-enrol-secret").textContent = "";
      $("login-enrol-qr").src = "";
      form.hidden = true;
      $("login-recovery-list").textContent = account.recoveryText(res.recovery);
      codes.hidden = false;
    } catch (err) {
      $("login-enrol-error").textContent = err.message;
      if (login.ticketIsGone(err)) back();
      else input.select();
    }
  });
  $("login-recovery-copy").addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText($("login-recovery-list").textContent);
    } catch {
      /* the codes are selectable text: copy by hand */
    }
  });
  $("login-recovery-done").addEventListener("click", async () => {
    $("login-recovery-list").textContent = "";
    codes.hidden = true;
    $("login-form").hidden = false;
    await boot();
  });
  return {
    async start(t) {
      ticket = t;
      $("login-form").hidden = true;
      $("login-enrol-error").textContent = "";
      try {
        const res = await post("/api/login/totp/setup", { ticket });
        $("login-enrol-qr").src = res.qr || "";
        $("login-enrol-qr").hidden = !res.qr;
        $("login-enrol-secret").textContent = res.secret;
        form.hidden = false;
        input.focus();
      } catch (err) {
        back();
        $("login-error").textContent = err.message;
      }
    },
  };
})();

const navMenu = menu();
noteHeight();
for (const b of document.querySelectorAll("#nav button[data-view]")) {
  b.addEventListener("click", () => {
    showView(b.dataset.view);
    navMenu.close();
  });
}
skipLink();
revealOnce(document);
let store = { getItem: () => null, setItem() {} };
try {
  store = window.localStorage; // some browsers refuse even the property
} catch {
  // the menu then starts expanded every time
}
shell.collapse(document, store);
window.addEventListener("hashchange", () => {
  const name = shell.viewFromHash(location.hash, VIEWS);
  if (name === "ips" && current === name) history.replaceState(null, "", shell.hashOf(name));
  if (!name || $("overview").hidden) return;
  if (!account.visibleViews([name], me.perms).length) return showView("overview");
  const line = name === "events" ? search.textOf(location.hash) : "";
  if (name === current && (!line || line === $("global-search").value)) return;
  if (line) {
    $("global-search").value = line;
    search.setPending(line);
  }
  showView(name);
});

const tips = help.start({
  doc: document,
  storage: store,
  lang: i18n.lang,
  load: async (code) => {
    const res = await fetch("help/" + code + ".json", { credentials: "same-origin" });
    if (!res.ok) throw new Error("help " + res.status);
    return res.json();
  },
});
i18n.onChange(() => tips.reload());
const menuHas = (view) => {
  const b = document.querySelector(`button[data-view="${view}"]`);
  return Boolean(b) && !b.hidden && b.offsetParent !== null;
};
const tour = tourMod.create({
  doc: document,
  onEnd: () => {
    tourMod.markDone(store);
    prefsSync?.save("tour", "done");
  },
});
const chooseTips = (on) => {
  tips.set(on);
  prefsSync?.save("tips", on ? "1" : "0");
};
const helpControl = topbar.helpMenu(document, { isOn: tips.isOn, set: chooseTips });
$("help-tour").addEventListener("click", () => {
  helpControl.close();
  tour.start(menuHas);
});
// The one time range: the select in the top bar, the browser copy, the account and the screens agree.
function setRange(v) {
  if (!range.VALUES.includes(v)) return;
  $("global-range").value = v;
  range.set(v === "screen" ? "" : v);
}
function chooseRange(v) {
  range.saveStored(store, v);
  setRange(v);
  prefsSync?.save("range", v);
}
$("global-range").addEventListener("change", () => chooseRange($("global-range").value));
setRange(range.readStored(store));
function runSearch(text) {
  search.setPending(text);
  $("global-search").value = text;
  showView("events");
  history.replaceState(null, "", search.hashOf(text)); // the search stays in the address, so it can be shared
}
search.wire(document, $("global-search"), runSearch);
pivot.start({ doc: document, onSearch: runSearch, copy: (text) => pivot.copyText(document, navigator, text) });
const userMenu = topbar.userMenu(document);
$("user-account").addEventListener("click", () => {
  userMenu.close();
  showView("account");
});

$("logout").addEventListener("click", async () => {
  userMenu.close();
  await api("/api/logout", { method: "POST" }).catch(() => {});
  showLogin();
});

boot();
