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
