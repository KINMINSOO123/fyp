import assert from "node:assert/strict";
import { test } from "node:test";
import { forecastWeather, simulationWeather, replayDates,
  monthlyReplayMetrics, historicalMean } from "./synthetic-replay.core.js";
import { resolve } from "node:path";
import { readMayDemoPackage } from "../sales-import/may-demo-package.js";
import { buildImportPlan, MAY_DATASET, SOURCE_PRODUCTS } from
  "../sales-import/adapted-demo-import.js";
import { HistorySelectionService } from
  "../prediction/history-selection.service.js";

test("replay covers the exact June-November dates without May 1", () => {
  const dates = replayDates();
  assert.equal(dates[0], "2026-06-01");
  assert.equal(dates.at(-1), "2026-11-12");
  assert.equal(dates.length, 165);
});

test("historical forecast and simulation weather are deterministic but separate", () => {
  const forecast = forecastWeather("run", "2026-07-01");
  assert.equal(forecast, forecastWeather("run", "2026-07-01"));
  assert.equal(simulationWeather("run", "2026-07-01", forecast),
    simulationWeather("run", "2026-07-01", forecast));
});

test("monthly metrics keep demand and fulfilled-sales errors separate", () => {
  const rows = [{ date: "2026-06-01", breadCategoryId: "a",
    predictedUnitsSold: 10, simulatedDemand: 15, unitsSold: 8,
    lostSales: 7, historicalMeanBaseline: 12 }];
  const metrics = monthlyReplayMetrics(rows)[0]!;
  assert.equal(metrics.demandMae, 5);
  assert.equal(metrics.soldMae, 2);
  assert.equal(metrics.historicalMeanDemandMae, 3);
  assert.equal(metrics.stockoutCategoryDays, 1);
  assert.equal(historicalMean([0, 10]), 5);
});

test("May ZIP validates 240 adapted rows across May 2-31 without changing quantities", () => {
  const csv = readMayDemoPackage(resolve(process.cwd(),
    "../data/demo/Bakery_Sales_May_2026_Dummy.zip"));
  const categories = Object.keys(SOURCE_PRODUCTS).map((name, index) => ({
    id: `00000000-0000-4000-8000-${String(index + 1).padStart(12, "0")}`,
    name, isActive: true,
  }));
  const plan = buildImportPlan(csv, categories, [], "2026-11-13", MAY_DATASET);
  assert.equal(plan.canApply, true);
  assert.equal(plan.accepted.length, 240);
  assert.equal(plan.rejected.length, 0);
  assert.equal(plan.conflicts.length, 0);
  assert.ok(plan.accepted.every((row) => row.sales_date >= "2026-05-02" &&
    row.sales_date <= "2026-05-31" && row.units_sold >= 0 &&
    row.data_origin === "IMPORTED_HISTORICAL" && row.is_validated &&
    row.source_daily_result_id === null));
  assert.ok(plan.categories.every((category) => category.eligibleDatesAfter === 30));
});

test("completed simulation sales enter canonical history", () => {
  const row = { id: "sale", breadCategoryId: "category",
    salesDate: "2026-06-01", unitsSold: 0,
    dataOrigin: "SIMULATION_GENERATED", isValidated: true,
    sourceDailyResultId: "result", externalSourceReference: null,
    operationalHistoryEligible: true };
  const selector = new HistorySelectionService();
  assert.equal(selector.selectForCategory([row], "category", "2026-06-02")
    .distinctDayCount, 1);
});
