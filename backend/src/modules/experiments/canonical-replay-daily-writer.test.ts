import assert from "node:assert/strict";
import test from "node:test";
import { CanonicalReplayDailyWriter, type ReplayDayCounts,
  type ReplayDayStore } from "./canonical-replay-daily-writer.js";

test("a failure between prediction and confirmation resumes without resaving predictions", async () => {
  const counts: ReplayDayCounts = { predictions: 0, decisions: 0,
    production: 0, results: 0, sales: 0 };
  const calls: string[] = [];
  let failOnce = true;
  const store: ReplayDayStore = {
    async counts() { return { ...counts }; },
    async savePredictions() { calls.push("predictions"); counts.predictions = 2; },
    async receiveNeededStock() {
      calls.push("restock");
      if (failOnce) { failOnce = false; throw new Error("injected failure"); }
    },
    async confirmPlan() { calls.push("plan"); counts.decisions = 2; },
    async completeDay() {
      calls.push("pos"); counts.production = 2;
      counts.results = 2; counts.sales = 2;
    },
  };
  const writer = new CanonicalReplayDailyWriter(store);
  await assert.rejects(writer.run("2026-06-01", "canonical-run-1", 2),
    /injected failure/);
  await writer.run("2026-06-01", "canonical-run-1", 2);
  await writer.run("2026-06-01", "canonical-run-1", 2);
  assert.deepEqual(calls, ["predictions", "restock", "restock", "plan", "pos"]);
});

test("partial persisted days stop before another stock movement", async () => {
  let writes = 0;
  const store: ReplayDayStore = {
    async counts() { return { predictions: 2, decisions: 1,
      production: 0, results: 0, sales: 0 }; },
    async savePredictions() { writes++; },
    async receiveNeededStock() { writes++; },
    async confirmPlan() { writes++; },
    async completeDay() { writes++; },
  };
  await assert.rejects(new CanonicalReplayDailyWriter(store)
    .run("2026-06-01", "canonical-run-1", 2), /partial canonical/);
  assert.equal(writes, 0);
});
