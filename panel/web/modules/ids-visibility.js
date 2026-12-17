// Saved configuration is distinct from observed traffic. Missing settings
// and counters must not imply that filtering or bypass is off.
import { dateLocale, numberLocale } from "./i18n.js";

export function capturePolicy(settings) {
  const keys = Array.isArray(settings?.keys) ? settings.keys : [];
  function read(name) {
    const row = keys.find((k) => k?.key === name);
    return row && !row.secret && typeof row.value === "string" ? row.value : null;
  }
  const file = read("EVE_FILE");
  return {
    filter: read("BPF_FILTER"),
    types: file === "yes" ? read("EVE_TYPES")?.split(",").filter(Boolean) : null,
    fileOff: file === "no",
    offloads: read("NIC_OFFLOADS_OFF"),
  };
}

export function bypassReading(res) {
  if (!res?.available || res.file_present === false) return null;
  const row = res.events?.[0];
  const count = row?.event?.stats?.flow?.bypassed;
  if (!Number.isSafeInteger(count) || count < 0 || !Number.isFinite(Date.parse(row.time))) return null;
  return { count, time: row.time };
}

function el(tag, text) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  return node;
}

function section(title, text, detail) {
  const box = el("section");
  box.className = "card ids-fact";
  box.append(el("h3", title), el("p", text));
  if (detail) {
    const note = el("p", detail);
    note.className = "muted";
    box.append(note);
  }
  return box;
}

export function renderPolicy(area, settings) {
  const policy = capturePolicy(settings);
  const filter = section("Capture filter", policy.filter === null ? "No data" :
    policy.filter ? "Only packets matching this filter reach Suricata." : "No capture filter is configured.");
  if (policy.filter) filter.append(el("code", policy.filter));
  const types = policy.fileOff ? "Event file logging is off." : policy.types?.length ? policy.types.join(", ") : "No data";
  const offloads = policy.offloads === "yes" ? "The installer is set to disable packet offloads on capture interfaces." :
    policy.offloads === "no" ? "The installer leaves packet offloads unchanged." : "No data";
  area.replaceChildren(filter, section("Event types in the log file", types),
    section("Packet offloads", offloads, "The network adapter can combine packets before inspection. This setting does not report the live adapter state."));
}

export function renderBypass(area, res) {
  const sample = bypassReading(res);
  const flow = section("Flow bypass", "When Suricata bypasses a flow, later packets can skip inspection.");
  if (sample) {
    flow.append(el("strong", "Bypassed flows"), el("span", sample.count.toLocaleString(numberLocale())),
      el("small", new Date(sample.time).toLocaleString(dateLocale())));
  } else flow.append(el("small", "No bypass count was reported."));
  area.replaceChildren(flow, section("Queue bypass", "In IPS with NFQUEUE, traffic passes unchecked if no process is listening on the queue. This does not apply to IDS."));
}
