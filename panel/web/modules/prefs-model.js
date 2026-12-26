// What follows a user from one browser to another: the same settings
// that the server keeps (internal/prefs). Pure functions, so the rule is
// tested without a page.

export const VALUES = {
  metrics_suricata: ["0", "1"],
  metrics_pipeline: ["0", "1"],
  metrics_traffic: ["0", "1"],
  metrics_alerts: ["0", "1"],
  theme: ["light", "dark", "system"],
  lang: ["en", "ru"],
  system_box: ["0", "1"],
  geo: ["off", "country", "owner", "full"],
  tips: ["0", "1"],
  tour: ["done"],
  range: ["screen", "1h", "6h", "24h", "7d"],
  start: ["overview", "alerts", "events", "traffic", "network", "metrics", "history", "rules", "exceptions", "ips", "tests", "components", "logs", "backups", "configs", "settings", "audit", "ai", "security", "account"],
};

export function valid(key, value) {
  return Object.hasOwn(VALUES, key) && VALUES[key].includes(value);
}

// plan compares what the server keeps with what this browser has stored on
// its own. The server wins where it has a value that differs (a second
// browser takes the choice of the first); where it has none, the value this
// browser stored is sent up, so a choice made before this feature is not lost.
// A value the browser never stored is not sent: a default is not a choice.
export function plan(server, local) {
  const apply = {};
  const upload = {};
  for (const key of Object.keys(VALUES)) {
    const s = server && server[key];
    const l = local && local[key];
    if (valid(key, s)) {
      if (s !== l) apply[key] = s;
    } else if (valid(key, l)) {
      upload[key] = l;
    }
  }
  return { apply, upload };
}
