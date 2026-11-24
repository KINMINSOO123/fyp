import assert from "node:assert/strict";
import { test } from "node:test";
import type { DailySalesObservationRow } from
  "../prediction/history-selection.service.js";
import type { ReportRow } from "./report.service.js";
import { buildPlanningComparison } from "./historical-planning-comparison.js";

const category = "category-a";
function observation(date: string, sold: number, lost: number | null,
  origin = "SIMULATION_GENERATED"): DailySalesObservationRow {
  return { id: `${origin}-${date}`, breadCategoryId: category,
    salesDate: date, unitsSold: sold, lostSales: lost,
    dataOrigin: origin, isValidated: true,
    sourceDailyResultId: origin === "SIMULATION_GENERATED" ? `result-${date}` : null,
    externalSourceReference: origin === "SIMULATION_GENERATED" ? null : `demo-${date}`,
    operationalHistoryEligible: origin === "SIMULATION_GENERATED" };
}
function row(date: string, predicted: number, sold: number,
  lost: number): ReportRow {
  return { dailyResultId: `result-${date}`, date,
    breadCategoryId: category, breadCategoryName: "Bun", displayOrder: 1,
    predictedUnitsSold: predicted, unitsSold: sold, lostSales: lost,
    forecastHorizon: "NEXT_DAY" } as ReportRow;
}

test("same category-date demand compares two hypothetical plans, not actual waste", () => {
  const target = row("2026-06-01", 90, 50, 30); // Demand 80.
  const result = buildPlanningComparison([target],
    new Set([target.dailyResultId]), new Map([[category, [
      observation("2026-05-30", 60, null, "IMPORTED_HISTORICAL"),
      observation("2026-05-31", 80, null, "IMPORTED_HISTORICAL"),
    ]]]));
  assert.equal(result.pairedCategoryDays, 1);
  assert.equal(result.demandUnits, 80);
  assert.equal(result.historicalMeanSurplus, 0); // Mean plan 70.
  assert.equal(result.historicalMeanLostSales, 10);
  assert.equal(result.modelSurplus, 10);
  assert.equal(result.modelLostSales, 0);
  assert.equal(result.importedProxyPairs, 1);
});

test("later demand never enters its own historical mean", () => {
  const target = row("2026-06-01", 85, 80, 0);
  const result = buildPlanningComparison([target],
    new Set([target.dailyResultId]), new Map([[category, [
      observation("2026-05-31", 60, 10),
      observation("2026-06-01", 500, 0),
      observation("2026-06-02", 500, 0),
    ]]]));
  assert.equal(result.historicalMeanLostSales, 10); // Earlier demand 70.
  assert.equal(result.modelSurplus, 5);
});

test("only linked model predictions with earlier history are paired", () => {
  const candidate = row("2026-06-01", 90, 80, 0);
  const cold = row("2026-06-02", 90, 80, 0);
  const result = buildPlanningComparison([candidate, cold],
    new Set([candidate.dailyResultId]), new Map([[category, []]]));
  assert.equal(result.status, "NO_MATCH");
  assert.deepEqual(result.excluded, { notModel: 1, noEarlierHistory: 1 });
});
