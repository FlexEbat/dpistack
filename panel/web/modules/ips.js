// The IPS screen: readiness, counters, drop rules and the latest
// blocked events, read from /api/ips, and a rule test that replays a sample
// capture offline. The separate mode controller handles confirmation
// and the countdown on both Mode and Components. Only a 401 signs the user out.

import { idsPanel } from "./ids.js";
import { dateLocale } from "./i18n.js";
import { headline, checkRows, counterRows, NO_COUNTERS, ruleLines, parseSids, requestedText, testSummary, hostRows, hostBody, pcapFileProblem, pcapSummary, pcapAlertRows, pcapProtocolRows } from "./ips-model.js";

const POLL_MS = 5000;

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// whenText shows a time of the log in the reader's own form; a text that is
// not a time is shown as it came.
export function whenText(ts) {
  const d = new Date(String(ts || "").replace(/([+-]\d\d)(\d\d)$/, "$1:$2"));
  return Number.isNaN(d.getTime()) ? String(ts || "") : d.toLocaleString(dateLocale());
}

function badge(level, text) {
  return el("span", "badge " + (level || "na"), text || level || "na");
}

function table(head, rows) {
  const t = el("table");
  const tr = el("tr");
  for (const h of head) tr.append(el("th", "", h));
  t.append(tr);
  for (const r of rows) {
    const row = el("tr");
    for (const c of r) row.append(c !== null && typeof c === "object" ? c : el("td", "", String(c)));
    t.append(row);
  }
  return t;
}

export function render(st, areas) {
  const h = headline(st);
  const top = el("p", "ips-headline");
  top.append(badge(h.level, h.label || (h.level === "crit" ? "fail" : h.level)), el("span", "", " " + h.text));
  areas.summary.replaceChildren(top);

  const checks = checkRows(st);
  areas.checks.replaceChildren(
    checks.length
      ? table(["Check", "State", "Detail"], checks.map((c) => [c.title, wrap(badge(c.level, c.state)), c.text]))
      : el("p", "muted empty", "No checks reported."),
  );

  const counters = counterRows(st);
  const cards = el("div", "kpis");
  for (const c of counters) {
    const card = el("div", "card kpi");
    card.append(el("span", "kpi-label muted", `${c.title} packets`), el("strong", "kpi-value", Number(c.value || 0).toLocaleString(dateLocale())));
    cards.append(card);
  }
  areas.counters.replaceChildren(counters.length ? cards : el("p", "muted empty", NO_COUNTERS));

  const lines = ruleLines(st);
  areas.rules.replaceChildren(...(lines.length ? lines.map((l) => el("p", "", l)) : [el("p", "muted empty", "No drop rule counts reported.")]));

  const blocked = (st && st.blocked) || [];
  areas.blocked.replaceChildren(
    blocked.length
      ? table(["Time", "From", "To", "Proto", "Rule"], blocked.map((b) => [whenText(b.time), b.src || "", b.dest || "", b.proto || "", `${b.sid} ${b.msg}`]))
      : el("p", "muted empty", "No blocked events in the recent log."),
  );
}

function wrap(node) {
  const td = el("td");
  td.append(node);
  return td;
}

export function renderTest(res, area) {
  const parts = [el("p", "", testSummary(res))];
  if (res && res.ran) {
    if ((res.requested || []).length) {
      parts.push(table(["Rule", "Result"], res.requested.map((r) => [String(r.sid), requestedText(r)])));
    }
    if ((res.matched || []).length) {
      parts.push(table(["Rule", "Result", "Message"], res.matched.map((m) => [String(m.sid), m.would_drop ? "would drop" : "alert only", m.msg || ""])));
    }
  }
  area.replaceChildren(...parts);
}

// renderHosts shows one list of hosts with a Remove button for each entry.
export function renderHosts(kind, entries, area, onRemove) {
  const rows = hostRows(entries);
  if (!rows.length) {
    area.replaceChildren(el("p", "muted empty", `The ${kind} list is empty.`));
    return;
  }
  area.replaceChildren(
    table(
      ["Address", "Rule", "Ends", "By", "Note", ""],
      rows.map((r) => {
        const td = el("td");
        const b = el("button", "", "Remove");
        b.type = "button";
        b.addEventListener("click", () => onRemove(r));
        td.append(b);
        return [r.address, String(r.sid), r.expires, r.by, r.note, td];
      }),
    ),
  );
}

export function start(api, areas, onError) {
  let running = true;
  let timer = null;
  let busy = false;
  let testing = false;

  function fail(err) {
    if (err.status === 401) return onError(err);
    areas.error.textContent = err.message;
  }

  const updateIds = areas.ids && idsPanel(api, areas.ids, onError);
  const refresh = () => once(true);
  if (areas.refresh) areas.refresh.onclick = refresh;

  async function once(force = false) {
    if (busy) return;
    busy = true;
    if (areas.refresh) areas.refresh.disabled = true;
    try {
      const st = await api("/api/ips");
      if (!running) return;
      areas.error.textContent = "";
      render(st, areas);
      const ids = st.mode === "ids";
      if (areas.ipsOnly) for (const section of areas.ipsOnly) section.hidden = ids;
      updateIds?.(ids, force);
    } catch (err) {
      if (running) {
        updateIds?.(false);
        fail(err);
      }
    } finally {
      busy = false;
      if (running && areas.refresh) areas.refresh.disabled = false;
    }
  }

  async function run() {
    if (testing) return;
    const parsed = parseSids(areas.sids.value);
    if (parsed.error) {
      areas.note.textContent = parsed.error;
      return;
    }
    testing = true;
    areas.run.disabled = true;
    areas.note.textContent = "Running the test: the rule set is loaded once, this can take a minute.";
    try {
      const body = { pcap: "bittorrent" };
      if (parsed.sids.length) body.sids = parsed.sids;
      const res = await api("/api/ips/test", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
      if (!running) return;
      areas.note.textContent = "";
      renderTest(res, areas.result);
    } catch (err) {
      if (running) {
        areas.note.textContent = "";
        fail(err);
      }
    } finally {
      testing = false;
      areas.run.disabled = false;
    }
  }

  // The lists of hosts. The area is optional so a page without it still works.
  const hosts = areas.hosts;
  const post = (path, body) => api(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });

  async function loadHosts() {
    if (!hosts) return;
    try {
      const [b, a] = await Promise.all([api("/api/ips/block"), api("/api/ips/allow")]);
      if (!running) return;
      renderHosts("block", b.entries, hosts.block, (r) => removeHost("block", r));
      renderHosts("allow", a.entries, hosts.allow, (r) => removeHost("allow", r));
    } catch (err) {
      if (running) fail(err);
    }
  }

  function hostFail(err) {
    if (err.status === 401) return onError(err);
    const out = err.body && err.body.output ? "\n" + err.body.output : "";
    hosts.msg.textContent = err.message + out;
  }

  async function addHost(kind) {
    const checked = hostBody(hosts.address.value, hosts.days.value, hosts.note.value);
    if (checked.error) {
      hosts.msg.textContent = checked.error;
      return;
    }
    const what = kind === "block" ? "Block" : "Allow";
    if (!confirm(`${what} ${checked.body.address}?\n\nThe rules are checked with Suricata and reloaded.`)) return;
    hosts.msg.textContent = "Applying: the rule set is rebuilt, this can take a minute.";
    try {
      await post("/api/ips/" + kind, checked.body);
      if (!running) return;
      hosts.msg.textContent = `${what === "Block" ? "Blocked" : "Allowed"} ${checked.body.address}.`;
      hosts.address.value = "";
      await loadHosts();
    } catch (err) {
      if (running) hostFail(err);
    }
  }

  async function removeHost(kind, row) {
    if (!confirm(`Remove ${row.address} from the ${kind} list?\n\nThe rules are checked with Suricata and reloaded.`)) return;
    hosts.msg.textContent = "Applying: the rule set is rebuilt, this can take a minute.";
    try {
      await post(`/api/ips/${kind}/remove`, { what: String(row.sid) });
      if (!running) return;
      hosts.msg.textContent = `Removed ${row.address}.`;
      await loadHosts();
    } catch (err) {
      if (running) hostFail(err);
    }
  }

  const onBlock = () => addHost("block");
  const onAllow = () => addHost("allow");
  if (hosts) {
    hosts.addBlock.addEventListener("click", onBlock);
    hosts.addAllow.addEventListener("click", onAllow);
    loadHosts();
  }

  // Analyze a capture of your own. The area is optional like the lists above.
  const pc = areas.pcap;
  let analyzing = false;
  async function analyze() {
    if (analyzing) return;
    const file = pc.file.files && pc.file.files[0];
    const problem = pcapFileProblem(file);
    if (problem) {
      pc.msg.textContent = problem;
      return;
    }
    analyzing = true;
    pc.run.disabled = true;
    pc.result.replaceChildren();
    pc.msg.textContent = "Uploading and analyzing: this can take a few minutes for a large capture.";
    try {
      const res = await api("/api/pcap/analyze", { method: "POST", headers: { "Content-Type": "application/octet-stream" }, body: file });
      if (!running) return;
      pc.msg.textContent = pcapSummary(res);
      if (res.ran) {
        const parts = [];
        const alerts = pcapAlertRows(res);
        parts.push(el("h3", "", "Alerts"));
        parts.push(alerts.length ? table(["Rule", "Times", "Severity", "Message", "Flow"], alerts) : el("p", "muted empty", "No rule matched this capture."));
        const protocols = pcapProtocolRows(res);
        parts.push(el("h3", "", "Application protocols"));
        parts.push(protocols.length ? table(["Protocol", "Flows", "Traffic"], protocols) : el("p", "muted empty", "No application protocol was recognized."));
        pc.result.replaceChildren(...parts);
      }
    } catch (err) {
      if (!running) return;
      if (err.status === 401) return onError(err);
      pc.msg.textContent = err.message;
    } finally {
      analyzing = false;
      pc.run.disabled = false;
    }
  }
  if (pc) pc.run.addEventListener("click", analyze);

  areas.run.addEventListener("click", run);
  once();
  timer = setInterval(once, POLL_MS);
  return () => {
    running = false;
    updateIds?.(false);
    if (areas.refresh) areas.refresh.onclick = null;
    if (hosts) {
      hosts.addBlock.removeEventListener("click", onBlock);
      hosts.addAllow.removeEventListener("click", onAllow);
    }
    if (pc) pc.run.removeEventListener("click", analyze);
    areas.run.removeEventListener("click", run);
    if (timer !== null) clearInterval(timer);
  };
}
