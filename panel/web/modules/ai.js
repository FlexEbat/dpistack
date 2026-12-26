// Treat proposal arguments and audit details as data even during translation.
function node(tag, text, literal = false) {
  const n = document.createElement(tag);
  if (literal) n.dataset.noI18n = "";
  n.textContent = text;
  return n;
}
export function start(api, me) {
  const body = document.getElementById("ai-body");
  const tabs = document.getElementById("ai-tabs");
  const error = document.getElementById("ai-error");
  let ticket = 0;
  const send = (path, data, method = "POST") => api(path, { method, headers: { "Content-Type": "application/json" }, body: JSON.stringify(data) });
  function button(label, fn) {
    const b = node("button", label);
    b.type = "button";
    b.onclick = async () => {
      b.disabled = true;
      try { await fn(); } catch (e) { error.textContent = e.message; }
      finally { b.disabled = false; }
    };
    return b;
  }
  function card(title) {
    const section = node("section", "");
    section.className = "card";
    section.append(node("h2", title));
    body.append(section);
    return section;
  }
  function connect() {
    const c = card("Connect an AI client");
    c.append(node("p", "Use a dedicated token over HTTPS. Network data can contain misleading instructions. Review every proposed change."));
    const url = location.origin + "/mcp";
    for (const value of [url, location.origin + "/api/ai/v1", location.origin + "/api/ai/v1/openapi.json",
      JSON.stringify({ mcpServers: { dpistack: { url, headers: { Authorization: "Bearer <token>" } } } }, null, 2)]) {
      c.append(node("pre", value, true), button("Copy", () => navigator.clipboard.writeText(value)));
    }
    c.append(node("p", "Choose ai:read for inspection or ai:propose for requests. Manage tokens in Account."));
    c.append(button("Manage tokens", () => {
      try { sessionStorage.setItem("dpistack.account.tab", "tokens"); } catch { /* storage disabled */ }
      document.querySelector('[data-view="account"]').click();
      document.getElementById("account-tab-tokens").click();
    }));
  }
  function tool(t, auto) {
    const c = card(t.name);
    c.append(node("p", t.action ? (t.name === "run_check" ? "Diagnostic check" : "Requires human approval") : "Read only"));
    c.append(node("p", t.description), node("p", t.enabled ? "Enabled" : "Disabled"));
    if (t.name === "run_check") c.append(node("p", auto ? "Automatic approval" : "Manual approval"));
    if (me.role !== "admin") return;
    async function update(enabled, automatic) {
      if (automatic && !confirm("Allow automatic disk, clock and event freshness checks?")) return;
      await send("/api/ai/tools", { name: t.name, enabled, auto: automatic }, "PUT");
      await load("tools");
    }
    c.append(button(t.enabled ? "Disable" : "Enable", () => update(!t.enabled, false)));
    if (t.enabled && t.name === "run_check") c.append(button(auto ? "Require approval" : "Allow automatic checks", () => update(true, !auto)));
  }
  function proposal(p) {
    const c = card(p.tool);
    c.append(node("p", p.state), node("p", [p.token, p.owner, p.reviewer, p.expires].filter(Boolean).join(" · "), true));
    if (p.result) c.append(node("p", p.result));
    c.append(node("pre", JSON.stringify(p.args, null, 2), true));
    if (p.state !== "pending") return;
    const decide = async (action, args) => {
      await send("/api/ai/proposals/" + p.id + "/" + action, { revision: p.revision, args });
      await load("proposals");
    };
    if (p.tool === "propose_exception") {
      const result = node("p", "");
      c.append(button("Preview impact", async () => {
        const { sid, ip, days, note } = p.args;
        const data = await send("/api/exceptions/preview", { kind: "suppress", scope: "panel", sid: Number(sid), days: Number(days), track: "src", ip, note });
        result.textContent = `Last 24 hours in recent events: ${data.hidden} of ${data.total} alerts for this rule would be hidden. Other rules: 0.`;
      }), result);
    }
    const actions = node("div", "");
    actions.className = "toolbar";
    actions.append(button("Approve", () => {
      if (confirm("Apply this proposal now?")) return decide("approve");
    }), button("Reject", () => decide("reject")), button("Edit", () => {
      actions.remove();
      const fields = {};
      for (const [k,v] of Object.entries(p.args)) {
        const label = node("label", k, true);
        fields[k] = node("textarea", "");
        fields[k].value = v;
        label.append(fields[k]);
        c.append(label);
      }
      c.append(button("Save for review", () => decide("edit", Object.fromEntries(Object.entries(fields).map(([k,v]) => [k,v.value])))));
    }));
    c.append(actions);
  }
  async function load(tab) {
    const current = ++ticket;
    for (const b of tabs.children) b.setAttribute("aria-pressed", String(b.dataset.ai === tab));
    body.replaceChildren();
    error.textContent = "";
    if (tab === "connect") return connect();
    try {
      const data = await api("/api/ai/" + tab);
      if (current !== ticket) return;
      for (const t of data.tools || []) tool(t, data.auto);
      for (const p of (data.proposals || []).reverse()) proposal(p);
      for (const a of data.entries || []) card(a.action).append(node("p", [a.ts, a.user, a.target, a.detail, a.result].join(" · "), true));
      if (!body.children.length) body.append(node("p", "No entries yet."));
    } catch (e) { if (current === ticket) error.textContent = e.message; }
  }
  tabs.onclick = (event) => { if (event.target.dataset.ai) load(event.target.dataset.ai); };
  load("connect");
  return () => { ticket++; tabs.onclick = null; body.replaceChildren(); };
}
