import assert from "node:assert/strict";
import { test } from "node:test";
import type { ReportRow } from "./report.service.js";
import { buildSuggestedActions, SUGGESTION_RULES } from "./suggested-actions.js";

function row(day: number, category: string, produced: number, sold: number,
  lost: number, donated = 0, wasted = 0): ReportRow {
  const leftover = produced - sold;
  return {
    dailyResultId: `${category}-${day}`, date: `2026-11-${String(day).padStart(2, "0")}`,
    breadCategoryId: category, breadCategoryName: category,
    displayOrder: category === "Bun A" ? 1 : 2,
    predictedUnitsSold: sold, produced, unitsSold: sold, lostSales: lost,
    estimatedDemand: sold + lost, leftover, donated, wasted,
    remainingUnallocated: leftover - donated - wasted,
    completedDonated: donated, trendToAllocate: leftover - donated - wasted,
    unfinishedDonationUnits: 0, salesPredictionError: 0,
    revenue: 0, ingredientCost: 0, grossProfit: 0,
    evaluationUnitsSold: null, evaluationDataOrigin: null,
    simulationMethod: "INDEPENDENT_CURRENT_WEATHER_V3",
    forecastHorizon: "NEXT_DAY", dataOrigin: "SIMULATION_GENERATED",
    evaluationPredictionError: null, leftoverRatePct: null,
    discardedWasteRatePct: null, salesFulfilmentPct: null,
    grossProfitMarginPct: null,
  };
}

test("production rule uses seven category-days, three surplus days and named rates", () => {
  assert.deepEqual(SUGGESTION_RULES, {
    minimumCompletedDays: 7, minimumSurplusDays: 3,
    minimumSurplusRate: 0.10, maximumLostDemandRate: 0.05,
    minimumDonatedSurplusShare: 0.50,
  });
  const rows = Array.from({ length: 7 }, (_, i) => row(i + 1, "Bun A", 100,
    i < 3 ? 70 : 95, 0));
  assert.equal(buildSuggestedActions(rows.slice(0, 6), []).status,
    "INSUFFICIENT_HISTORY");
  const actions = buildSuggestedActions(rows, []).actions;
  assert.equal(actions.filter((item) => item.kind === "PRODUCTION").length, 1);
  assert.match(actions[0]!.evidence, /7 of 7 days/);
  assert.match(actions[0]!.evidence, /110 units/);
  assert.equal(buildSuggestedActions(rows.map((item) => ({ ...item,
    lostSales: 50 })), []).actions.some((item) =>
    item.kind === "PRODUCTION"), false);
  const insufficientSurplus = rows.map((item, i) => ({ ...item,
    unitsSold: i < 2 ? 70 : 100, leftover: i < 2 ? 30 : 0 }));
  assert.equal(buildSuggestedActions(insufficientSurplus, []).actions.some(
    (item) => item.kind === "PRODUCTION"), false);
  const missingLost = rows.map((item) => ({ ...item,
    lostSales: null as unknown as number }));
  assert.equal(buildSuggestedActions(missingLost, []).actions.some(
    (item) => item.kind === "PRODUCTION"), false);
  assert.equal(buildSuggestedActions(missingLost, []).status,
    "MISSING_LOST_SALES");
  assert.throws(() => buildSuggestedActions([rows[0]!,
    { ...rows[0]!, dailyResultId: "duplicate-id" }], []),
    /Duplicate completed category-day/);
});

test("completed donations merge with production evidence and do not erase surplus", () => {
  const rows = Array.from({ length: 7 }, (_, i) =>
    row(i + 1, "Bun A", 100, 80, 0, 15));
  const result = buildSuggestedActions(rows, []);
  assert.equal(result.actions.filter((item) => item.kind === "PRODUCTION").length, 1);
  assert.equal(result.actions.filter((item) => item.kind === "DONATION").length, 0);
  assert.match(result.actions[0]!.evidence, /105 donated/);
  const pending = rows.map((item) => ({ ...item, completedDonated: 0,
    unfinishedDonationUnits: 15, trendToAllocate: 20 }));
  assert.equal(buildSuggestedActions(pending, []).actions[0]!.evidence.includes(
    "donated"), false);
});

test("structured bread disposal reasons guide actions; legacy stays unclassified", () => {
  const rows = [row(1, "Bun A", 100, 80, 0, 0, 8)];
  const result = buildSuggestedActions(rows, [
    { dailyResultId: "Bun A-1", reasonCode: "QUALITY_ISSUE", quantity: 2 },
    { dailyResultId: "Bun A-1", reasonCode: "EXPIRED", quantity: 3 },
    { dailyResultId: "Bun A-1", reasonCode: null, quantity: 3 },
  ]);
  const disposal = result.actions.find((item) => item.kind === "DISPOSAL")!;
  assert.match(disposal.why, /preparation, storage or packaging/);
  assert.match(disposal.why, /bread shelf life/);
  assert.match(disposal.why, /do not indicate ingredient expiry/);
  assert.equal(disposal.affectedUnits, 5);
  assert.throws(() => buildSuggestedActions(rows, []), /does not reconcile/);
});

test("mixed categories, stable priority and no matching recommendations", () => {
  const rows = [row(1, "Bun A", 100, 70, 0),
    row(1, "Bun B", 100, 100, 20)];
  const result = buildSuggestedActions(rows, []);
  assert.equal(result.actions[0]?.kind, "BALANCE");
  assert.match(result.actions[0]!.evidence, /Bun A: 30 surplus/);
  assert.match(result.actions[0]!.evidence, /Bun B: 20 lost sales/);
  assert.equal(buildSuggestedActions([], []).status, "NO_COMPLETED_RESULTS");
  assert.equal(buildSuggestedActions(Array.from({ length: 7 }, (_, i) =>
    row(i + 1, "Bun A", 100, 100, 0)), []).status, "NO_MATCH");
  const four = ["Bun D", "Bun B", "Bun A", "Bun C"].flatMap((name) =>
    Array.from({ length: 7 }, (_, i) => row(i + 1, name, 100, 80, 0)));
  const selected = buildSuggestedActions(four, []).actions;
  assert.equal(selected.length, 3);
  assert.deepEqual(selected.map((item) => item.breadCategoryName),
    ["Bun A", "Bun B", "Bun C"]);
});
