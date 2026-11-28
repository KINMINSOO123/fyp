import assert from "node:assert/strict";
import { test } from "node:test";
import type { PredictionRepo } from "./prediction.repo.js";
import type { PredictionHistoryService } from "./prediction-history.service.js";
import type { FastApiMlClient } from "./fast-api-ml.client.js";
import type { KlHolidayService } from "./kl-holiday.service.js";
import { SevenDayPreviewService, previousWeekDemand } from "./seven-day-preview.service.js";
import type { SelectedSalesObservation } from "./history-selection.service.js";
import { previewInsight } from "./seven-day-preview-insight.js";
import { previewProduction } from "./preview-production.js";

test("leftovers use confirmed units, then same-weekday production, and keep missing distinct", () => {
  const estimate = previewProduction([
    { categoryId: "bun", date: "2026-11-30", units: 75 },
    { categoryId: "roll", date: "2026-11-30", units: 40 },
    { categoryId: "bun", date: "2026-12-07", units: 0 },
  ], [
    { categoryId: "bun", date: "2026-11-16", units: 78 },
    { categoryId: "bun", date: "2026-11-23", units: 83 },
    { categoryId: "bun", date: "2026-11-24", units: 200 },
  ]);
  const bun = estimate("bun", "2026-11-30", 70);
  const roll = estimate("roll", "2026-11-30", 65);
  assert.deepEqual(bun, {
    productionUnits: 75, productionSource: "CONFIRMED_PLAN", projectedLeftovers: 5,
  });
  assert.equal(roll.projectedLeftovers, 0);
  assert.equal(bun.projectedLeftovers! + roll.projectedLeftovers!, 5);
  assert.deepEqual(estimate("bun", "2026-12-14", 70), {
    productionUnits: 81, productionSource: "RECENT_PRODUCTION", projectedLeftovers: 11,
  });
  assert.equal(estimate("bun", "2026-12-07", 70).productionUnits, 0);
  assert.equal(estimate("bun", "2026-12-02", 70).projectedLeftovers, null);
});

test("reason priority uses a new-category counterfactual and skips uncovered weather", () => {
  const previousDates = Array.from({length: 7}, (_, i) => `2026-11-${18 + i}`);
  const forecast = Array.from({length: 7}, (_, i) => ({
    date: new Date(Date.UTC(2026, 10, 26 + i)).toISOString().slice(0, 10),
    units: 120,
  }));
  const history = previousDates.slice(0, 2).map((date, i) => ({date, units: 80 + i * 40}));
  const wetDays = new Map([...previousDates, ...forecast.map(day => day.date)]
    .map(date => [date, date === previousDates[0]] as const));
  const input = {history, forecast, previousDates, wetDays,
    holidays: new Map<string, boolean>(), newCategoryUnits: 140, comparable: true};
  assert.match(previewInsight(input).text, /new bread varieties/);
  assert.match(previewInsight({...input, newCategoryUnits: 70}).text, /fewer are forecast/);
  wetDays.delete(forecast[0]!.date);
  assert.match(previewInsight({...input, newCategoryUnits: 0}).text, /weekday demand/);
  const holidays = new Map([...previousDates, ...forecast.map(day => day.date)]
    .map(date => [date, [previousDates[1], forecast[0]!.date, forecast[1]!.date].includes(date)] as const));
  assert.match(previewInsight({...input, newCategoryUnits: 0, holidays}).text,
    /More public holidays/);
  assert.match(previewInsight({...input, newCategoryUnits: 0, holidays,
    forecast: forecast.map(day => ({...day, units: 90}))}).text, /weekday demand.*lower/);
  assert.deepEqual(previewInsight({...input, forecast: forecast.map(day => ({...day, units: 100}))}),
    {label: "Forecast insight", text: "Predicted demand is highest on 26 Nov."});
});

test("comparison preserves partial dates, sales proxies, and recorded zero", () => {
  const rows = Array.from({length: 7}, (_, i) => ({salesDate: `2026-11-${18+i}`,
    unitsSold: 50, lostSales: 20}) as SelectedSalesObservation);
  assert.equal(previousWeekDemand(rows, "2026-11-25").totalUnits, 490);
  assert.equal(previousWeekDemand(rows.slice(1), "2026-11-25").totalUnits, 420);
  assert.equal(previousWeekDemand([], "2026-11-25").totalUnits, null);
  rows[0]!.lostSales = null;
  assert.deepEqual(previousWeekDemand(rows, "2026-11-25").daily[0],
    {date: "2026-11-18", units: 50, salesOnly: true});
  rows.forEach(row => { row.unitsSold = 0; row.lostSales = 0; });
  rows.push({salesDate: "2026-11-25", unitsSold: 999, lostSales: 999} as SelectedSalesObservation);
  assert.equal(previousWeekDemand(rows, "2026-11-25").totalUnits, 0);
});

test("seven-day preview uses bakery dates, fallbacks and no save path", async () => {
  const categoryId = "00000000-0000-4000-8000-000000000001";
  let completed = false;
  let monthly = false;
  const rules = { baseQuantities: {}, weekdayFactors: {
    SUNDAY: 1, MONDAY: 1, TUESDAY: 1, WEDNESDAY: 1,
    THURSDAY: 1, FRIDAY: 1, SATURDAY: 1 }, monsoonMonths: [],
    monsoonFactor: 1, otherSeasonFactor: 1,
    weatherFactors: { CLEAR: 1, CLOUDY: 1, RAIN: .95,
      STORM: .9, OTHER: 1 }, weatherFallbackFactor: 1,
    holidayFactor: 1.05, nonHolidayFactor: 1,
    calendarVerifiedThrough: null, allowCalendarFallback: true };
  const repo = { async getBakeryTimezone() { return "Asia/Kuala_Lumpur"; },
    async listActiveCategories() { return [{ id: categoryId,
      name: "Bun", displayOrder: 1 }]; },
    async listActiveModels() { return []; },
    async listPreviewProduction(historyStart: string, today: string, start: string, end: string) {
      assert.equal(historyStart, monthly ? "2026-12-02" : "2026-10-29");
      assert.equal(today, monthly ? "2026-12-29" : "2026-11-25");
      assert.equal(end, monthly ? "2027-01-28" : "2026-12-02");
      return { confirmed: [{ categoryId, date: start, units: 25 }], recent: [] };
    },
    async listCompletedPosDates(from: string, through: string) {
      assert.equal(from, monthly ? "2026-11-29" : "2026-11-18");
      assert.equal(through, monthly ? "2026-12-29" : "2026-11-25");
      return completed ? [through] : [];
    },
    async listObservedSimulationWeather() { return []; },
    async listCategoryCreations() { return [
      { entity_id: categoryId, created_at: "2026-11-24T16:00:00Z" },
    ]; },
    async getPreviewContextData(dates: string[]) {
      return dates.map(() => ({ confidenceThreshold: 75, rules,
        weather: { id: "weather", condition: "RAIN" as const },
        calendarEvents: [] }));
    },
  } as unknown as PredictionRepo;
  const history = { async loadSelected(_id: string, date: string) {
    assert.equal(date, monthly ? "2026-12-30" : "2026-11-26");
    return { observations: completed ? [{
      breadCategoryId: categoryId, salesDate: monthly ? "2026-12-29" : "2026-11-25",
      unitsSold: 18, lostSales: 12,
    }] : [], distinctDayCount: completed ? 1 : 0, rejected: [] };
  } } as unknown as PredictionHistoryService;
  const ml = { async previewCategory(request: {
    category: { configuredBaseQuantity: number | null; observations: unknown[] };
    steps: Array<{ targetDate: string; factors: { weatherFactor: number } }>;
  }) {
    assert.equal(request.category.configuredBaseQuantity, 20);
    assert.equal(request.category.observations.length, completed ? 1 : 0);
    assert.equal(request.steps[0]?.factors.weatherFactor, .95);
    assert.equal(request.steps[1]?.factors.weatherFactor, 1);
    return request.steps.map((step) => ({ targetDate: step.targetDate,
      predictionMode: "COLD_START", predictedUnitsSold: 20,
      modelVersionId: null }));
  } } as unknown as FastApiMlClient;
  const holidays = { async list() { return { status: "NOT_SYNCED",
    events: [], coverage: null }; } } as unknown as KlHolidayService;
  const service = new SevenDayPreviewService(repo, history, ml, holidays,
    () => new Date(monthly ? "2026-12-28T16:30:00Z" : "2026-11-24T16:30:00Z"));
  const result = await service.get();
  assert.equal(result.startDate, "2026-11-26");
  assert.equal(result.endDate, "2026-12-02");
  assert.equal(result.categories[0]?.totalUnits, 140);
  assert.equal(result.categories[0]?.days[0]?.projectedLeftovers, 5);
  assert.equal(result.categories[0]?.days[1]?.projectedLeftovers, null);
  assert.equal(result.categories[0]?.newlyAdded, true);
  assert.equal(result.categories[0]?.days[1]?.usesProjectedHistory, true);
  assert.deepEqual(result.unavailable, []);
  assert.equal(result.previousStartDate, "2026-11-18");
  assert.equal(result.previousEndDate, "2026-11-24");
  assert.equal(result.categories[0]?.previousWeek.totalUnits, null);
  completed = true;
  const refreshed = await service.get();
  assert.equal(refreshed.previousStartDate, "2026-11-19");
  assert.equal(refreshed.previousEndDate, "2026-11-25");
  assert.equal(refreshed.startDate, result.startDate);
  assert.equal(refreshed.endDate, result.endDate);
  assert.equal(refreshed.categories[0]?.previousWeek.totalUnits, 30);
  assert.equal(refreshed.categories[0]?.previousWeek.daily.length, 1);
  assert.deepEqual(refreshed.recordedWindow.at(-1), {
    date: "2026-11-25", posCompleted: true,
  });
  assert.notDeepEqual(refreshed.insight, result.insight);

  monthly = true;
  completed = false;
  const before = await service.get(30);
  assert.equal(before.startDate, "2026-12-30");
  assert.equal(before.endDate, "2027-01-28");
  assert.equal(before.previousStartDate, "2026-11-29");
  assert.equal(before.previousEndDate, "2026-12-28");
  assert.equal(before.categories[0]?.totalUnits, 600);
  assert.equal(before.categories[0]?.days[0]?.projectedLeftovers, 5);
  assert.equal(before.categories[0]?.days.length, 30);
  assert.deepEqual(before.categories[0]?.days.slice(-2).map(day => day.targetDate),
    ["2027-01-27", "2027-01-28"]);
  assert.equal(before.categories[0]?.days[29]?.weatherSource, "CONFIGURED_FALLBACK");
  assert.equal(before.insight?.text, "Predicted demand is highest on 30 Dec.");
  completed = true;
  const after = await service.get(30);
  assert.equal(after.previousStartDate, "2026-11-30");
  assert.equal(after.previousEndDate, "2026-12-29");
  assert.equal(after.recordedWindow.length, 30);
  assert.equal(after.categories[0]?.previousWeek.totalUnits, 30);
  assert.equal(after.categories[0]?.previousWeek.daily.length, 1);
  assert.equal(after.startDate, before.startDate);
  assert.equal(after.endDate, before.endDate);
});
