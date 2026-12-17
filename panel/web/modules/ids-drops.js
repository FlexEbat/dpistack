// EVE returns newest first. A counter reset or an idle interval has no
// measurable drop share, even when both drop counters are zero.
export function dropInterval(res) {
  if (!res?.available || res.file_present === false || !Array.isArray(res.events)) return null;
  const [last, first] = res.events;
  const start = Date.parse(first?.time);
  const end = Date.parse(last?.time);
  if (!(end > start)) return null;
  const a = first.event?.stats;
  const b = last.event?.stats;
  if (!a?.capture || !b?.capture || b.uptime < a.uptime) return null;
  const counters = [a.capture, b.capture].flatMap((c) => [c.kernel_packets, c.kernel_drops]);
  if (!counters.every((n) => Number.isSafeInteger(n) && n >= 0)) return null;
  const packets = b.capture.kernel_packets - a.capture.kernel_packets;
  const drops = b.capture.kernel_drops - a.capture.kernel_drops;
  return packets > 0 && drops >= 0 ? { start, end, drops, packets } : null;
}

// Each bucket covers the same time. Sum rates over matching buckets
// before dividing so a quiet period has less weight than a busy one.
export function hourLoss(metrics) {
  const { pps, drops } = metrics?.series || {};
  if (!pps?.available || !drops?.available || !Array.isArray(pps.values) ||
      !Array.isArray(drops.values) || pps.values.length !== drops.values.length) return null;
  let received = 0, lost = 0, matched = 0;
  for (const [i, packets] of pps.values.entries()) {
    const count = drops.values[i];
    if (![packets, count].every((v) => Number.isFinite(v) && v >= 0)) continue;
    received += packets;
    lost += count;
    matched++;
  }
  return received > 0 ? { share: lost / received, matched, total: pps.values.length } : null;
}
