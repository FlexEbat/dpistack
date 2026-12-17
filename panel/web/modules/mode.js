// The shared mode block on Components and Mode: IDS or IPS. Switching to IPS can
// cut the host off the network when the rules are wrong, so it is confirmed
// first, and then a countdown runs: unless "Confirm IPS" is pressed
// before it ends, the server takes the mode back to IDS by itself.

const POLL_MS = 5000;

export function start(api, els, onError) {
  let running = true;
  let remaining = 0;
  let pending = false;
  let ticker = null;
  let poller = null;
  let busy = false;
  let last = { mode: "ids", method: "", pending: false, remaining_sec: 0 };

  els.status.textContent = "";
  els.message.textContent = "";
  els.message.dataset.keep = "";
  els.ips.disabled = els.ids.disabled = els.confirm.hidden = true;
  if (els.badge) els.badge.hidden = true;

  function fail(err) {
    if (!running) return;
    if (els.badge) els.badge.hidden = true;
    if (err.status === 401) return onError(err);
    els.error.textContent = err.message;
  }

  function stopTicker() {
    if (ticker !== null) clearInterval(ticker);
    ticker = null;
  }

  function paint(st) {
    last = st;
    const name = st.mode === "ips" ? "IPS" : "IDS";
    els.status.textContent = `Mode: ${name}` + (st.mode === "ips" ? ` (method ${st.method})` : "");
    const gateway = st.pending && st.mode === "ids";
    els.confirm.textContent = gateway ? "Confirm gateway" : "Confirm IPS";
    els.ips.disabled = busy || gateway || (st.mode === "ips" && !st.pending);
    els.ids.disabled = busy || st.mode === "ids";
    els.confirm.hidden = !st.pending;
    els.confirm.disabled = busy;
    if (gateway) {
      els.message.textContent = `Check connectivity. Gateway forwarding reverts in ${remaining} s unless confirmed.`;
    } else if (st.pending) {
      els.message.textContent = `Confirm IPS: in ${remaining} s the mode goes back to IDS.`;
    } else if (!els.message.dataset.keep) {
      els.message.textContent = "";
    }
  }

  // render takes the state from the server and starts or stops the countdown.
  function render(st) {
    stopTicker();
    if (els.badge) {
      els.badge.textContent = st.mode.toUpperCase();
      els.badge.hidden = false;
    }
    pending = st.pending;
    remaining = st.remaining_sec;
    paint(st);
    if (!st.pending) return;
    ticker = setInterval(() => {
      remaining = Math.max(0, remaining - 1);
      paint({ ...st, pending: true });
      // at zero the server decides: ask it what became of the switch
      if (remaining === 0) {
        stopTicker();
        setTimeout(load, 3000);
      }
    }, 1000);
  }

  // keepError: the read after a failed switch must not wipe the message that
  // says why it failed (the same fault as R86 on the interfaces block).
  async function load(keepError = false, afterPost = false) {
    if (!running) return;
    try {
      const st = await api("/api/mode");
      if (!running || (busy && !afterPost)) return;
      if (!keepError) els.error.textContent = "";
      render(st);
    } catch (err) {
      fail(err);
    }
  }

  function setBusy(on) {
    busy = on;
    paint(last);
  }

  async function post(path, body) {
    els.error.textContent = "";
    els.message.dataset.keep = "";
    els.message.textContent = "Applying, this may take a minute…";
    setBusy(true);
    try {
      const res = await api(path, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body || {}),
      });
      if (!running) return;
      els.message.textContent = res.output || "Done";
      els.message.dataset.keep = "1";
      if (res.mode) render(res.mode);
      else await load(false, true);
    } catch (err) {
      if (!running) return;
      els.message.textContent = "";
      fail(err);
      await load(true, true); // the mode as the server has it, the error stays
    } finally {
      if (running) setBusy(false);
    }
  }

  els.ips.onclick = () => {
    const ok = confirm(
      `Enable IPS? Suricata will be restarted, and the host traffic will go through it and may be blocked by drop rules. After enabling you have a short time to press "Confirm IPS"; if you miss it, the mode returns to IDS by itself.`,
    );
    if (ok) post("/api/mode", { mode: "ips", acknowledged: true });
  };
  els.ids.onclick = () => {
    if (confirm("Go back to IDS mode? Suricata will be restarted.")) post("/api/mode", { mode: "ids" });
  };
  els.confirm.onclick = () => post("/api/mode/confirm");

  load();
  let ticks = 0;
  poller = setInterval(() => {
    // Elsewhere only the menu badge needs a refresh, once a minute.
    if (!pending && !busy && (els.active?.() !== false || ++ticks >= 12)) {
      ticks = 0;
      load();
    }
  }, POLL_MS);
  return () => {
    running = false;
    stopTicker();
    if (poller !== null) clearInterval(poller);
  };
}
