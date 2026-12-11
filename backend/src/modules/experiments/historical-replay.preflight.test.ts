import assert from "node:assert/strict";
import test from "node:test";
import { analyzeHistoricalScope, boundedReplayRange, previewBoundedContinue, type HistoricalRows } from
  "./historical-replay.preflight.js";

function base(): HistoricalRows {
  return { categories: [{ id: "bread", name: "Bread", is_active: true,
    historical_first_eligible_date: "2026-06-01" }],
    baselines: [{ bread_category_id: "bread" }],
    sales: [{ bread_category_id: "bread", sales_date: "2026-05-31",
      data_origin: "IMPORTED_HISTORICAL", is_validated: true }],
    predictions: [], decisions: [], production: [], results: [],
    movements: [], batches: [], models: [], donations: [], waste: [] };
}

function complete(rows: HistoricalRows, date: string) {
  const prediction = `prediction-${date}`;
  const decision = `decision-${date}`;
  rows.predictions.push({ id: prediction, target_date: date,
    context_snapshot: { syntheticExperiment: { runId: "old-run" } } });
  rows.decisions.push({ id: decision, target_date: date,
    prediction_id: prediction });
  rows.production.push({ id: `production-${date}`, production_date: date,
    production_decision_id: decision });
  rows.results.push({ id: `result-${date}`, result_date: date,
    prediction_id: prediction,
    simulation_method: "SYNTHETIC_HISTORICAL_REPLAY_V1" });
}

test("preflight counts completed canonical dates and permits a suffix gap", () => {
  const rows = base();
  complete(rows, "2026-06-01");
  const preview = analyzeHistoricalScope(rows, "2026-06-03");
  assert.deepEqual(preview.completedDates, ["2026-06-01"]);
  assert.deepEqual(preview.missingDates, ["2026-06-02", "2026-06-03"]);
  assert.equal(preview.counts.results, 1);
  assert.equal(preview.canContinue, true);
});

test("preflight blocks an earlier gap before a later completed date", () => {
  const rows = base();
  complete(rows, "2026-06-03");
  const preview = analyzeHistoricalScope(rows, "2026-06-03");
  assert.equal(preview.canContinue, false);
  assert.match(preview.conflicts.join(" "), /completed historical day follows/);
});

test("bounded continue can append 29–30 November without filling the 27 November gap", () => {
  const rows = base();
  complete(rows, "2026-11-28");
  const range = boundedReplayRange("2026-11-29", "2026-11-30");
  assert.equal(analyzeHistoricalScope(rows, "2026-11-30").canContinue, false);
  assert.deepEqual(previewBoundedContinue(rows, range, "2026-11-30"), {
    firstDate: "2026-11-29", lastDate: "2026-11-30",
    requestedDates: ["2026-11-29", "2026-11-30"],
    conflicts: [], canContinue: true, canFullRerun: false,
  });
  assert.throws(() => previewBoundedContinue(rows, range, "2026-11-29"), /bakery date/);
  complete(rows, "2026-12-01");
  assert.equal(previewBoundedContinue(rows, range, "2026-12-01").canContinue, false);
});

test("bounded continue rejects an existing prediction and invalid range", () => {
  const rows = base();
  rows.predictions.push({ id: "existing", target_date: "2026-11-29", context_snapshot: null });
  const range = boundedReplayRange("2026-11-29", "2026-11-30");
  assert.equal(previewBoundedContinue(rows, range, "2026-11-30").canContinue, false);
  assert.throws(() => boundedReplayRange("2026-11-30", "2026-11-29"), /Bounded continue/);
});

test("preflight blocks outside stock use and counts existing allocations", () => {
  const rows = base();
  complete(rows, "2026-06-01");
  rows.batches.push({ id: "batch", received_date: "2026-06-01",
    source: "SYNTHETIC_REPLAY_DEMO:old-run" });
  rows.movements.push({ id: "manual", batch_id: "batch",
    production_decision_id: null, effective_date: "2026-06-04",
    reason: "DISCARD" });
  rows.donations.push({ id: "donation", daily_result_id: "result-2026-06-01" });
  const preview = analyzeHistoricalScope(rows, "2026-06-01");
  assert.equal(preview.canFullRerun, false);
  assert.match(preview.conflicts.join(" "), /other inventory movements/);
  assert.equal(preview.counts.donationsAndDisposals, 1);
});

test("an allocated completed day can be skipped by continue", () => {
  const rows = base();
  complete(rows, "2026-06-01");
  rows.donations.push({ id: "donation", daily_result_id: "result-2026-06-01" });
  const preview = analyzeHistoricalScope(rows, "2026-06-02");
  assert.equal(preview.canContinue, true);
  assert.equal(preview.counts.donationsAndDisposals, 1);
});

test("preflight reports a missing baseline and categories starting today", () => {
  const rows = base();
  rows.categories.push({ id: "new", name: "New Bread", is_active: true,
    historical_first_eligible_date: "2026-11-19" });
  const preview = analyzeHistoricalScope(rows, "2026-06-01");
  assert.deepEqual(preview.missingBaselines, ["New Bread"]);
  assert.deepEqual(preview.startsTodayCategories, ["New Bread"]);
  assert.equal(preview.canContinue, false);
});

test("a configured new category is excluded from the earlier historical range", () => {
  const rows = base();
  rows.categories.push({ id: "new", name: "New Bread", is_active: true,
    historical_first_eligible_date: "2026-11-19" });
  rows.baselines.push({ bread_category_id: "new" });
  const preview = analyzeHistoricalScope(rows, "2026-06-01");
  assert.deepEqual(preview.startsTodayCategories, ["New Bread"]);
  assert.equal(preview.canContinue, true);
});

test("full-rerun preview includes all ordinary dates in the selected range", () => {
  const rows = base();
  rows.predictions.push({ id: "manual-prediction",
    target_date: "2026-11-16", context_snapshot: {} });
  rows.results.push({ id: "manual-result", result_date: "2026-11-16",
    prediction_id: "manual-prediction",
    simulation_method: "INDEPENDENT_CURRENT_WEATHER_V3" });
  rows.donations.push({ id: "handover", daily_result_id: "manual-result" });
  const unauthorized = analyzeHistoricalScope(rows, "2026-11-18");
  assert.equal(unauthorized.canFullRerun, false);
  const authorized = analyzeHistoricalScope(rows, "2026-11-18", true);
  assert.equal(authorized.canContinue, false);
  assert.equal(authorized.canFullRerun, true);
  assert.equal(authorized.fullRerunCounts.donationsAndDisposals, 1);
});

test("later movements sharing an affected batch block the full rerun", () => {
  const rows = base();
  complete(rows, "2026-06-01");
  rows.batches.push({ id: "batch", received_date: "2026-06-01",
    source: "SYNTHETIC_REPLAY_DEMO:old-run" });
  rows.movements.push({ id: "later", batch_id: "batch",
    production_decision_id: null, effective_date: "2026-06-03",
    reason: "DISCARD" });
  const preview = analyzeHistoricalScope(rows, "2026-06-02");
  assert.equal(preview.canFullRerun, false);
  assert.match(preview.fullRerunConflicts.join(" "), /later stock movements/);
});
