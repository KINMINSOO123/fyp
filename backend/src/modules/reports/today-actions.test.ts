import assert from "node:assert/strict";
import { test } from "node:test";
import type { ReportRow } from "./report.service.js";
import { buildTodayActions } from "./today-actions.js";

function result(category: string, date: string, remaining: number,
  leftover = remaining, lostSales = 0): ReportRow {
  return {
    dailyResultId: `${date}-${category}`, date, breadCategoryId: category,
    breadCategoryName: category, displayOrder: category === "A" ? 1 : 2,
    produced: 100, unitsSold: 100 - leftover, leftover,
    remainingUnallocated: remaining, lostSales,
    estimatedDemand: 100 - leftover + lostSales,
    donated: leftover - remaining, completedDonated: leftover - remaining,
    wasted: 0, trendToAllocate: remaining, unfinishedDonationUnits: 0,
    predictedUnitsSold: 100, salesPredictionError: -leftover,
    revenue: 0, ingredientCost: 0, grossProfit: 0,
    evaluationUnitsSold: null, evaluationDataOrigin: null,
    simulationMethod: "INDEPENDENT_CURRENT_WEATHER_V3",
    forecastHorizon: "NEXT_DAY", dataOrigin: "SIMULATION_GENERATED",
    evaluationPredictionError: null, leftoverRatePct: null,
    discardedWasteRatePct: null, salesFulfilmentPct: null,
    grossProfitMarginPct: null,
  };
}

test("today allocation action changes with partial and completed allocation", () => {
  const eligible = new Set(["A"]);
  const date = "2026-11-23";
  const full = buildTodayActions(date, [result("A", date, 20)], eligible);
  assert.equal(full.actions[0]?.kind, "ALLOCATION");
  assert.match(full.actions[0]!.evidence, /20 units awaiting/);
  const partial = buildTodayActions(date, [result("A", date, 5, 20)], eligible);
  assert.match(partial.actions[0]!.evidence, /5 units awaiting/);
  const resolved = buildTodayActions(date, [result("A", date, 0, 20)], eligible);
  assert.equal(resolved.actions.some((item) => item.kind === "ALLOCATION"), false);
  assert.equal(buildTodayActions(date, [result("A", date, 20)],
    new Set()).status, "ELIGIBILITY_UNVERIFIED");
  const mixed = buildTodayActions(date, [result("A", date, 20, 20, 3)],
    new Set());
  assert.equal(mixed.status, "MATCHES");
  assert.equal(mixed.hasUnverifiedBread, true);
  assert.equal(mixed.actions[0]?.kind, "PRODUCTION");
});

test("today actions use only current bakery date and separate categories", () => {
  const date = "2026-11-23";
  const rows = [result("A", date, 10), result("B", date, 0, 0, 8)];
  const actions = buildTodayActions(date, rows, new Set(["A"])).actions;
  assert.ok(actions.some((item) => item.kind === "PRODUCTION"));
  assert.equal(actions[0]?.kind, "ALLOCATION");
  assert.equal(actions.length, 2);
  assert.throws(() => buildTodayActions("2026-11-24", rows,
    new Set(["A"])), /mismatched result date/);
  assert.equal(buildTodayActions("2026-11-24", [], new Set()).status,
    "NO_COMPLETED_RESULTS");
});
