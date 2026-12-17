// The EVE reader keeps a bounded window. Its alert records are distinct
// from watchdog notifications and do not establish which rules would drop.
import { alertsOf, severityCounts } from "./overview-model.js";

const DAY = 24 * 60 * 60 * 1000;
const LIMIT = 500;

export function alertURL(now) {
  return "/api/eve?type=alert&limit=" + LIMIT + "&since=" + encodeURIComponent(new Date(now - DAY).toISOString());
}

export function recentAlerts(res, now) {
  if (res?.available === false) return { error: "The event view is off." };
  if (res?.file_present === false) return { error: "eve.json does not exist yet: Suricata has not created it." };
  if (!Array.isArray(res?.events)) return { error: "No data" };
  const events = res.events.filter((row) => {
    const time = Date.parse(row?.time);
    return time >= now - DAY && time <= now && row.type === "alert" && row.event?.alert;
  });
  const alerts = alertsOf({ events });
  return { alerts, counts: severityCounts(alerts), limited: res.events.length >= LIMIT };
}
