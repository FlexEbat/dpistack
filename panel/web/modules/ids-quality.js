// Kernel interface totals and Suricata capture statistics have different
// scopes. Never apportion the sensor's drops among interfaces.
import { numberLocale } from "./i18n.js";
import { SERIES, seriesCard } from "./metrics.js";

export function portRates(ports, previous, now) {
  const elapsed = (now - previous?.time) / 1000;
  const rows = [];
  const counters = new Map();
  for (const port of ports || []) {
    if (port.capture !== true) continue;
    const before = previous?.counters.get(port.name);
    const delta = (key) => {
      const current = port[key];
      const old = before?.[key];
      if (!(elapsed > 0 && elapsed <= 90) || !Number.isSafeInteger(current) || !Number.isSafeInteger(old) || current < old) return null;
      return (current - old) / elapsed;
    };
    counters.set(port.name, port);
    rows.push({ name: port.name, received: port.rx_packets, dropped: port.rx_dropped, pps: delta("rx_packets"), drops: delta("rx_dropped") });
  }
  return { rows, counters, time: now };
}

function cell(tag, text) {
  const node = document.createElement(tag);
  node.textContent = text;
  return node;
}

export function portTable(rows) {
  if (!rows.length) return cell("p", "No interfaces reported.");
  const table = document.createElement("table");
  const headings = document.createElement("tr");
  for (const text of ["Interface", "Received", "Dropped", "Packets per second", "Packet drops per second"]) headings.append(cell("th", text));
  table.append(headings);
  for (const row of rows) {
    const tr = document.createElement("tr");
    tr.append(cell("th", row.name));
    for (const n of [row.received, row.dropped, row.pps, row.drops]) {
      tr.append(cell("td", Number.isFinite(n) ? n.toLocaleString(numberLocale(), { maximumFractionDigits: 3 }) : "—"));
    }
    table.append(tr);
  }
  return table;
}

export function captureCharts(history) {
  if (!history?.series) return [cell("p", "No data")];
  return SERIES.filter((def) => def.name === "pps" || def.name === "drops").map((def) => seriesCard(def, history.series[def.name], history));
}

// Group the 30 second samples into five minute buckets by timestamp.
// A missing interval must not shift later labels or become a zero.
export function portHistory(res, ports, now) {
  if (!Array.isArray(res?.times) || !Array.isArray(res.interfaces)) return [];
  const step = 300;
  const start = (Math.floor(now / 1000 / step) - 287) * step;
  return res.interfaces.filter((row) => ports.some((p) => p.name === row.name && p.capture === true)).map((row) => {
    function buckets(values) {
      const sums = Array(288).fill(0), counts = Array(288).fill(0);
      res.times.forEach((time, i) => {
        const index = Math.floor((time - start) / step);
        const v = values?.[i];
        if (!Number.isFinite(time) || time > now / 1000 || index < 0 || !Number.isFinite(v) || v < 0) return;
        sums[index] += v;
        counts[index]++;
      });
      return { available: true, values: sums.map((sum, i) => counts[i] ? sum / counts[i] : null) };
    }
    return { name: row.name, start, step, series: { pps: buckets(row.pps), drops: buckets(row.drops) } };
  });
}

export function renderPorts(area, res, ports, now) {
  const charts = portHistory(res, ports, now);
  if (!charts.length) return area.replaceChildren(cell("p", "No data"));
  area.replaceChildren();
  for (const chart of charts) {
    const grid = document.createElement("div");
    grid.className = "charts ids-history";
    grid.append(...captureCharts(chart));
    area.append(cell("h4", chart.name), grid);
  }
}
