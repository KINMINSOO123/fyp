import assert from "node:assert/strict";
import { test } from "node:test";
import { accuracyRanges, matchedForecastError, monthlyAccuracy } from "./prediction-accuracy.js";

const range = (fromDate: string, toDate: string) => ({ fromDate, toDate });

test("accuracy uses prior calendar periods and equal elapsed days", () => {
  assert.deepEqual(accuracyRanges("DAY", range("2026-01-01", "2026-01-01"), "2026-03-30"), {
    selected: range("2026-01-01", "2026-01-01"),
    previous: range("2025-12-31", "2025-12-31"),
  });
  assert.deepEqual(accuracyRanges("WEEK", range("2026-11-23", "2026-11-29"), "2026-11-25"), {
    selected: range("2026-11-23", "2026-11-25"),
    previous: range("2026-11-16", "2026-11-18"),
  });
  assert.deepEqual(accuracyRanges("MONTH", range("2026-03-10", "2026-03-10"), "2026-03-30"), {
    selected: range("2026-03-01", "2026-03-28"),
    previous: range("2026-02-01", "2026-02-28"),
  });
  assert.deepEqual(accuracyRanges("MONTH", range("2026-03-10", "2026-03-10"), "2026-04-01"), {
    selected: range("2026-03-01", "2026-03-31"),
    previous: range("2026-02-01", "2026-02-28"),
  });
  assert.deepEqual(accuracyRanges("CUSTOM", range("2026-03-01", "2026-03-04"), "2026-04-01"), {
    selected: range("2026-03-01", "2026-03-04"),
    previous: range("2026-02-25", "2026-02-28"),
  });
});

test("matching requires the exact saved forecast and a timestamp before POS", () => {
  const result = { date: "2026-11-25", categoryId: "bun", predictionId: "p",
    savedPrediction: 40, createdAt: "2026-11-25T02:00:00Z", unitsSold: 30, lostSales: 25 };
  const prediction = { id: "p", date: result.date, categoryId: "bun", units: 40,
    createdAt: "2026-11-24T10:00:00Z" };
  assert.equal(matchedForecastError(result, prediction), 15);
  assert.equal(matchedForecastError({ ...result, lostSales: 10 }, prediction), 0);
  assert.equal(matchedForecastError(result, null), null);
  for (const mismatch of [
    { id: "other" }, { date: "2026-11-24" }, { categoryId: "other" },
    { createdAt: result.createdAt }, { createdAt: "2026-11-25T02:01:00Z" },
    { units: 41 },
  ]) {
    assert.equal(matchedForecastError(result, { ...prediction, ...mismatch }), null);
  }
});

test("monthly MAE weights each matched category-date equally and keeps gaps", () => {
  assert.deepEqual(monthlyAccuracy([
    { date: "2026-01-01", absoluteError: 0 },
    { date: "2026-01-02", absoluteError: 9 },
    { date: "2026-01-02", absoluteError: 3 },
    { date: "2026-01-03", absoluteError: null },
    { date: "2026-03-01", absoluteError: null },
    { date: "2026-04-01", absoluteError: 0 },
  ]), [
    { month: "2026-01-01", sampleCount: 3, mae: 4 },
    { month: "2026-02-01", sampleCount: 0, mae: null },
    { month: "2026-03-01", sampleCount: 0, mae: null },
    { month: "2026-04-01", sampleCount: 1, mae: 0 },
  ]);
});
