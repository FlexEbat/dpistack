// The traffic block of the Overview: bytes over time by application, the
// ranking of applications and the busiest devices. Pure functions over the
// rows of connections() (flow events), so node --test can check them.
// The server keeps the newest 500 flows, so every number here is "in the
// newest flows", and the caption of the block says so.
import { applications, devices } from "./traffic-model.js";

const MAX_SERIES = 5;

function stamp(c) {
  const t = Date.parse(c.time);
  return Number.isNaN(t) ? null : t;
}

// timeline puts the flows into equal time buckets and splits each bucket by
// application: the biggest MAX_SERIES applications keep their own series, the
// rest are summed as "Other". Flows without a time are left out.
export function timeline(conns, { buckets = 24 } = {}) {
  const timed = conns.map((c) => ({ c, t: stamp(c) })).filter((x) => x.t !== null);
  if (!timed.length) return null;
  let from = Math.min(...timed.map((x) => x.t));
  let to = Math.max(...timed.map((x) => x.t));
  if (to - from < 60000) {
    from = to - 60000;
  }
  const width = (to - from) / buckets;
  const rank = applications(timed.map((x) => x.c)).map((a) => a.app);
  const keep = rank.filter((a) => a !== "unknown").slice(0, MAX_SERIES);
  const names = [...keep];
  const other = rank.length > keep.length;
  if (other) names.push("Other");
  const values = names.map(() => new Array(buckets).fill(0));
  for (const { c, t } of timed) {
    let i = Math.floor((t - from) / width);
    if (i >= buckets) i = buckets - 1;
    const k = keep.indexOf(c.app || "unknown");
    values[k >= 0 ? k : names.length - 1][i] += c.sent + c.received;
  }
  const starts = Array.from({ length: buckets }, (_, i) => from + i * width);
  return { names, values, starts, from, to, width, flows: timed.length };
}

// bucketOf says which bucket a moment falls in, or -1 outside the window.
export function bucketOf(line, ms) {
  if (!line || ms < line.from || ms > line.to) return -1;
  const i = Math.floor((ms - line.from) / line.width);
  return i >= line.starts.length ? line.starts.length - 1 : i;
}

// ranking is the list of applications by bytes with each one's share of the
// total, for thin bars. At most n rows.
export function ranking(conns, n = 6) {
  const apps = applications(conns).filter((a) => a.bytes > 0);
  const total = apps.reduce((sum, a) => sum + a.bytes, 0);
  return apps.slice(0, n).map((a) => ({ app: a.app, bytes: a.bytes, flows: a.flows, share: total ? a.bytes / total : 0 }));
}

// talkers is the list of the busiest private addresses by bytes, with the
// share of the busiest one so the bars compare.
export function talkers(conns, n = 6) {
  const rows = devices(conns).filter((d) => d.total > 0).slice(0, n);
  const top = rows.length ? rows[0].total : 0;
  return rows.map((d) => ({ ip: d.ip, bytes: d.total, flows: d.flows, share: top ? d.total / top : 0 }));
}

// remotes is the list of the busiest addresses that are not on this network,
// the other ends of the flows, by bytes, with the share of the busiest one so
// the bars compare. Who they are and where they are is added by the screen.
export function remotes(conns, n = 6) {
  const rows = devices(conns, { external: true })
    .filter((d) => !d.local && d.total > 0)
    .slice(0, n);
  const top = rows.length ? rows[0].total : 0;
  return rows.map((d) => ({ ip: d.ip, bytes: d.total, flows: d.flows, peers: d.peers, share: top ? d.total / top : 0 }));
}

// fromHistory turns the answer of /api/traffic/history into the same shape
// timeline() gives, plus the share of each application in the whole span. An
// answer with no traffic at all gives null, and the caller falls back to the
// newest flows.
export function fromHistory(res) {
  if (!res || !Array.isArray(res.apps) || !Array.isArray(res.times) || !res.times.length) return null;
  const apps = res.apps.filter((a) => a && typeof a.name === "string" && Array.isArray(a.bytes) && a.total > 0);
  if (!apps.length) return null;
  const width = (res.step_sec || 300) * 1000;
  const starts = res.times.map((t) => t * 1000);
  const all = apps.reduce((n, a) => n + a.total, 0);
  return {
    by: res.by === "device" ? "device" : "app",
    device: typeof res.device === "string" ? res.device : "",
    names: apps.map((a) => a.name),
    values: apps.map((a) => res.times.map((_, i) => (typeof a.bytes[i] === "number" ? a.bytes[i] : 0))),
    starts,
    from: starts[0],
    to: starts[starts.length - 1] + width,
    width,
    flows: apps.reduce((n, a) => n + (a.flows || 0), 0),
    since: res.since ? res.since * 1000 : 0,
    totals: apps.map((a) => ({ app: a.name, bytes: a.total, share: all > 0 ? a.total / all : 0 })),
  };
}
