const channels = { panel: "Panel", log: "Log file", tg: "Telegram", mail: "Email", webhook: "Webhook", syslog: "Syslog" };
const events = { behaviour: "Behaviour", monitor: "Monitor failed", sev1: "Suricata severity 1", sev2: "Suricata severity 2", sev3: "Suricata severity 3", crit: "Watchdog critical", warn: "Watchdog warning", device: "New device", check: "Check failed", backup: "Backup failed" };

export function legacyRoutes(v) {
  if (v.ALERT_ROUTES != null) return v.ALERT_ROUTES;
  const routes = [];
  const all = v.ALERT_CHANNELS || "panel,log";
  for (const c of all.split(",")) if (c !== "panel") routes.push("crit:" + c, "warn:" + c);
  for (const c of (v.DETECT_NOTIFY_CHANNELS || all).split(",")) if (c !== "panel") {
    routes.push("device:" + c, "sev1:" + c);
    if (["medium", "low"].includes(v.DETECT_NOTIFY_SEVERITY)) routes.push("sev2:" + c);
    if (v.DETECT_NOTIFY_SEVERITY === "low") routes.push("sev3:" + c);
  }
  return routes.join(",");
}

function el(tag, text, cls) {
  const n = document.createElement(tag);
  if (text) n.textContent = text;
  if (cls) n.className = cls;
  return n;
}
export async function notifications(api, root, options, fail) {
  const container = el("div");
  root.replaceChildren(container);
  const edit = options.perms.includes("settings.edit");
  const log = el("div"), feedback = el("p", null, "muted");
  feedback.setAttribute("role", "status");
  async function history() {
    const data = await api("/api/alert-center/deliveries");
    log.replaceChildren();
    for (const d of data.deliveries || []) {
      const row = el("p");
      row.append(el("small", new Date(d.ts).toLocaleString()), " · ", el("strong", channels[d.channel]),
        " · ", el("span", d.result, d.result === "failed" ? "error" : "muted"), " ", el("span", d.summary), " ", el("span", d.reason));
      log.append(row);
    }
    if (!log.childElementCount) log.append(el("p", "No deliveries yet.", "muted"));
  }
  try {
    const { keys } = await api("/api/settings");
    const values = Object.fromEntries(keys.filter(k => !k.secret).map(k => [k.key, k.value]));
    const routes = new Set(legacyRoutes(values).split(",").filter(Boolean));
    const cards = el("div", null, "ac-cards");
    const address = { tg: values.ALERT_TG_CHAT_ID, mail: values.ALERT_MAIL_TO, webhook: values.ALERT_WEBHOOK_FORMAT, syslog: values.ALERT_SYSLOG_TARGET };
    const secret = { tg: "ALERT_TG_TOKEN", mail: "ALERT_SMTP_URL", webhook: "ALERT_WEBHOOK_URL" };
    const setup = { tg: "ALERT_TG", mail: "ALERT_", webhook: "ALERT_WEBHOOK", syslog: "ALERT_SYSLOG" };
    for (const [id, label] of Object.entries(channels)) {
      const card = el("section", null, "card");
      const enabled = id === "panel" || [...routes].some(r => r.endsWith(":" + id));
      card.append(el("strong", label), " ", el("span", enabled ? "On" : "Off", enabled ? "badge ok" : "badge na"));
      if (address[id]) card.append(el("p", address[id]));
      if (secret[id]) card.append(el("p", keys.some(k => k.key === secret[id] && k.set) ? "Secret set" : "Secret missing", "muted"));
      if (edit && setup[id]) {
        const b = el("button", enabled ? "Edit" : "Set up", "small");
        b.onclick = () => options.stage({}, setup[id]);
        card.append(b);
      }
      if (edit && id !== "panel" && options.perms.includes("tests.run")) {
        const test = el("button", "Test", "small");
        card.append(test);
        test.onclick = async () => {
          if (!window.confirm("Send one test message using the saved channel settings?")) return;
          test.disabled = true;
          feedback.textContent = "";
          try {
            await api("/api/alert-center/test", { method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify({channel:id}) });
            feedback.textContent = "Test sent.";
          } catch (e) { fail(e); }
          finally { test.disabled = false; history().catch(fail); }
        };
      }
      cards.append(card);
    }
    const table = el("table"), head = el("tr"), scroll = el("div", null, "ac-scroll");
    for (const label of ["Event", ...Object.values(channels)]) head.append(el("th", label));
    table.append(head);
    scroll.append(table);
    const checks = [];
    for (const [event, title] of Object.entries(events)) {
      const tr = el("tr");
      tr.append(el("th", title));
      for (const [id, label] of Object.entries(channels)) {
        const td = el("td"), box = el("input");
        box.type = "checkbox";
        box.disabled = !edit || id === "panel";
        box.value = `${event}:${id}`;
        box.setAttribute("aria-label", `${title} · ${label}`);
        box.checked = id === "panel" || routes.has(box.value);
        if (id !== "panel") checks.push(box);
        td.append(box);
        tr.append(td);
      }
      table.append(tr);
    }
    const controls = el("div", null, "toolbar");
    function input(text, type, value) {
      const label = el("label", text), field = el("input");
      field.type = type;
      field.disabled = !edit;
      if (type === "checkbox") field.checked = value;
      else field.value = value;
      label.append(" ", field);
      controls.append(label);
      return field;
    }
    const detections = input("Send detections", "checkbox", values.DETECT_NOTIFY === "yes");
    const devices = input("Notify on new devices", "checkbox", values.DEVICE_NEW_NOTIFY === "yes");
    const limit = input("Messages per hour per channel", "number", values.DETECT_NOTIFY_MAX_PER_HOUR || 20);
    const dedup = input("Repeat interval in minutes", "number", values.DETECT_NOTIFY_DEDUP_MIN || 60);
    const quiet = input("Quiet hours", "checkbox", !!values.ALERT_QUIET_HOURS);
    const [start, end] = (values.ALERT_QUIET_HOURS || "22:00-07:00").split("-");
    const from = input("From", "time", start), to = input("Until", "time", end);
    const detailed = input("Include details", "checkbox", values.ALERT_MESSAGE === "detailed");
    const preview = el("pre", null, "log");
    detailed.onchange = () => { preview.textContent = detailed.checked ? "[dpistack] sensor: HIGH detection: Example (sid 42, Policy) 192.0.2.1:1000 -> 192.0.2.2:443 TCP" : "HIGH Example 192.0.2.1 -> 192.0.2.2"; };
    detailed.onchange();
    const save = el("button", "Review in Settings", "primary");
    save.hidden = !edit;
    save.onclick = () => {
      const selected = checks.filter(c => c.checked).map(c => c.value);
      const used = [...new Set(selected.map(r => r.split(":")[1]))];
      options.stage({ ALERT_ROUTES:selected.join(","), ALERT_CHANNELS:["panel",...used].join(","),
        ALERT_MESSAGE:detailed.checked ? "detailed" : "short", ALERT_QUIET_HOURS:quiet.checked ? `${from.value}-${to.value}` : "",
        DETECT_NOTIFY_MAX_PER_HOUR:limit.value, DETECT_NOTIFY_DEDUP_MIN:dedup.value,
        DETECT_NOTIFY:detections.checked ? "yes":"no", DEVICE_NEW_NOTIFY:devices.checked ? "yes":"no" }, "");
    };
    const refresh = el("button","Refresh","small");
    refresh.onclick = () => history().catch(fail);
    container.append(cards, feedback, el("h3", "Routing"), scroll, controls,
      el("p","Quiet hours use sensor time. Only critical and severity 1 messages pass.", "muted"),
      el("h4","Preview"), preview, save, el("h3", "Last 50 deliveries"), refresh, log);
    await history();
  } catch (e) { container.remove(); fail(e); }
}
