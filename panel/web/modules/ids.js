// Passive capture on Mode. A gap at the end of a series is not zero, and
// an old measurement must not be presented as a current rate.
import { numberLocale } from "./i18n.js";
import { renderVisibility } from "./network.js";
import { portRates, portTable, captureCharts, renderPorts } from "./ids-quality.js";
import { alertURL, recentAlerts, renderRankings } from "./ids-alerts.js";
import { renderPolicy, renderBypass, renderLoss, sampleURL, pairPanel, tlsSample, renderTLS } from "./ids-visibility.js";
import { tickets } from "./poll.js";
import { reviewEvents, describe, review, renderReview } from "./ids-review.js";
import { renderChecks, renderSummary } from "./ids-checks.js";
import { renderCoverage, renderCategories } from "./ids-coverage.js";

function rate(series) {
  const value = series?.available && series.values?.at(-1);
  return Number.isFinite(value) && value >= 0 ? value : null;
}

export function readings(system, metrics, stats) {
  const interfaces = system?.interfaces || [];
  const selected = interfaces.filter((item) => item.capture === true);
  const set = stats?.ruleset;
  return {
    interfaces: interfaces.some((item) => typeof item.capture === "boolean") ? selected : null,
    packets: rate(metrics?.series?.pps),
    drops: rate(metrics?.series?.drops),
    enabled: set?.present ? set.enabled : null,
    disabled: set?.present ? set.disabled : null,
    local: stats?.local?.enabled,
  };
}

function value(n) {
  if (!Number.isFinite(n)) return "No data";
  if (n > 0 && n < 0.01) return "< " + (0.01).toLocaleString(numberLocale());
  return n.toLocaleString(numberLocale(), { maximumFractionDigits: 2 });
}

function card(title, rows) {
  const box = document.createElement("section");
  box.className = "card ids-card";
  const heading = document.createElement("h3");
  heading.textContent = title;
  const list = document.createElement("dl");
  for (const [label, text] of rows) {
    const term = document.createElement("dt");
    term.textContent = label;
    const data = document.createElement("dd");
    data.textContent = text;
    list.append(term, data);
  }
  box.append(heading, list);
  return box;
}

function alertCard(summary) {
  const title = "Alerts in the last 24 hours";
  const c = summary.counts;
  const box = card(title, c ? [
    ["Alerts", value(summary.alerts.length)],
    ["High", value(c.high)], ["Medium", value(c.medium)], ["Low", value(c.low)], ["Unknown", value(c.unknown)],
  ] : []);
  const note = document.createElement("p");
  note.className = "muted";
  note.textContent = summary.error || (summary.limited
    ? "Only the latest 500 alerts are shown. Earlier alerts may be missing."
    : "Counts use the alerts retained by the panel.");
  box.append(note);
  return box;
}

export function draw(areas, [system, metrics, stats, status, summary]) {
  const r = readings(system, metrics, stats);
  const ports = r.interfaces?.map((item) => [item.name, item.state || "unknown"]);
  areas.cards.replaceChildren(
    card("Capture", [
      ...(ports?.length ? ports : [["Interfaces", ports ? "no interface is captured" : "No data"]]),
      ["Packets per second", value(r.packets)],
      ["Packet drops per second", value(r.drops)],
    ]),
    card("Detection", [
      ["Enabled rules", value(r.enabled)],
      ["Disabled rules", value(r.disabled)],
      ["Enabled local rules", value(r.local)],
    ]),
    alertCard(summary),
  );
  renderVisibility(status, areas.visibility);
  renderRankings(areas.rankings, summary);
  renderCoverage(areas.coverage, stats);
}

// The parent already polls readiness. Read the slower sources only on entry,
// on manual refresh and once per sampling interval while in IDS.
export function idsPanel(api, areas, onError) {
  const seq = tickets();
  // Reading all settings can be slow. It must not delay the live readings.
  const policy = tickets();
  const pairs = pairPanel(areas.flows);
  async function loadPolicy() {
    const ticket = policy.next();
    try {
      const settings = await api("/api/settings");
      if (!policy.current(ticket)) return;
      renderPolicy(areas.policy, settings);
      pairs.settings(settings);
      if (areas.offloads) areas.offloads.hidden = !Array.isArray(settings?.keys) || !settings.keys.some((k) => k?.key === "SURICATA_RUNTIME" && k.value === "native");
    } catch (err) {
      if (!policy.current(ticket)) return;
      if (err.status === 401) return onError(err);
      renderPolicy(areas.policy, null);
      pairs.settings(null);
      if (areas.offloads) areas.offloads.hidden = true;
    }
  }
  async function loadReview(ticket, eve, now) {
    const current = () => seq.current(ticket);
    const events = reviewEvents(eve, now);
    if (!events) return renderReview(areas.review, null);
    try {
      const rules = await describe(api, events, current);
      if (current()) renderReview(areas.review, review(events, rules, now));
    } catch (err) {
      if (!current()) return;
      if (err.status === 401) return onError(err);
      renderReview(areas.review, null);
    }
  }
  let previous;
  let active = false;
  let next = 0;
  async function update(ids, force = false) {
    if (!ids) {
      seq.next();
      policy.next();
      areas.policy.replaceChildren();
      areas.bypass.replaceChildren();
      areas.loss.replaceChildren();
      pairs.clear();
      areas.tls.replaceChildren();
      for (const area of [areas.review, areas.categories, areas.history, areas.diagnostics, areas.score]) area.replaceChildren();
      active = false;
      areas.root.hidden = true;
      areas.cards.replaceChildren();
      areas.visibility.replaceChildren();
      renderRankings(areas.rankings, null);
      areas.coverage.replaceChildren();
      areas.ports.replaceChildren();
      areas.charts.replaceChildren();
      previous = undefined;
      return;
    }
    if (!force && active && Date.now() < next) return;
    if (!active || force) loadPolicy();
    active = true;
    const now = Date.now();
    next = now + 30000;
    const ticket = seq.next();
    // Timestamp the interface reading before waiting for slower rule queries.
    const results = await Promise.allSettled([
      api("/api/system").then((system) => ({ system, time: performance.now() })),
      api("/api/metrics?range=1h"),
      api("/api/rules/stats"),
      api("/api/status"),
      api("/api/metrics?range=24h"),
      api(alertURL(now, 7)),
      api("/api/eve?type=stats&limit=2"),
      api(sampleURL("flow", now)),
      api(sampleURL("tls", now)),
      api(sampleURL("dns", now)),
      api(sampleURL("quic", now)),
      api("/api/rules/facets"),
      api("/api/system/interfaces/history?range=24h"),
    ]);
    if (!seq.current(ticket)) return;
    const denied = results.find((r) => r.status === "rejected" && r.reason?.status === 401);
    if (denied) return onError(denied.reason);
    const [sample, metrics, stats, status, history, eve, counters, flows, tls, dns, quic, facets, historyByPort] = results.map((r) => r.value);
    draw(areas, [sample?.system, metrics, stats, status, recentAlerts(eve, now)]);
    renderBypass(areas.bypass, counters);
    renderLoss(areas.loss, counters, metrics);
    pairs.flows(flows, now);
    loadReview(ticket, eve, now);
    renderCategories(areas.categories, facets);
    const ports = sample?.system?.interfaces || [];
    renderChecks(areas.diagnostics, counters, flows, now, ports);
    renderPorts(areas.history, historyByPort, ports, Date.now());
    renderTLS(areas.tls, tlsSample(tls, now));
    previous = portRates(sample?.system?.interfaces, previous, sample?.time);
    renderSummary(areas.score, counters, previous.rows, rate(metrics?.series?.pps), dns, quic, now);
    areas.ports.replaceChildren(portTable(previous.rows));
    areas.charts.replaceChildren(...captureCharts(history));
    areas.root.hidden = false;
  }
  return update;
}
