import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { activityRows } from "../modules/activity.js";

test("an entry is worded as on the Audit screen, with its result", () => {
  assert.deepEqual(activityRows([{ ts: "2026-12-16T08:02:00Z", action: "POST /api/login", target: "/api/login", ip: "192.168.1.20", result: "denied" }]), [
    { when: "2026-12-16 08:02:00 UTC", what: "Sign in", from: "192.168.1.20", level: "warn", word: "denied" },
  ]);
  assert.equal(activityRows([{ action: "POST /x", result: "odd" }])[0].level, "na");
  assert.deepEqual(activityRows(null), []);
});

test("the tab is wired to the route of the own entries", () => {
  const here = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");
  assert.match(here("index.html"), /<div id="account-activity"/);
  assert.match(here("app.js"), /activity\.start\(api, \{ list: \$\("account-activity"\), tab: \$\("account-tab-activity"\) \}/);
  assert.match(here("modules/activity.js"), /api\("\/api\/me\/activity"\)/);
});
