import assert from "node:assert/strict";
import { test } from "node:test";
import type { PredictionRepo } from "./prediction.repo.js";
import type { PredictionHistoryService } from "./prediction-history.service.js";
import type { FastApiMlClient } from "./fast-api-ml.client.js";
import type { KlHolidayService } from "./kl-holiday.service.js";
import { SevenDayPreviewService, previousWeekDemand } from "./seven-day-preview.service.js";
import type { SelectedSalesObservation } from "./history-selection.service.js";
import { previewInsight } from "./seven-day-preview-insight.js";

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
    async listObservedSimulationWeather() { return []; },
    async listCategoryCreations() { return [
      { entity_id: categoryId, created_at: "2026-11-24T16:00:00Z" },
    ]; },
    async getContextData() { return { confidenceThreshold: 75, rules,
      weather: { id: "weather", condition: "RAIN" as const },
      calendarEvents: [] }; },
  } as unknown as PredictionRepo;
  const history = { async loadSelected(_id: string, date: string) {
    assert.equal(date, "2026-11-26");
    return { observations: [], distinctDayCount: 0, rejected: [] };
  } } as unknown as PredictionHistoryService;
  const ml = { async previewCategory(request: {
    category: { configuredBaseQuantity: number | null; observations: unknown[] };
    steps: Array<{ targetDate: string; factors: { weatherFactor: number } }>;
  }) {
    assert.equal(request.category.configuredBaseQuantity, 20);
    assert.equal(request.category.observations.length, 0);
    assert.equal(request.steps[0]?.factors.weatherFactor, .95);
    assert.equal(request.steps[1]?.factors.weatherFactor, 1);
    return request.steps.map((step) => ({ targetDate: step.targetDate,
      predictionMode: "COLD_START", predictedUnitsSold: 20,
      modelVersionId: null }));
  } } as unknown as FastApiMlClient;
  const holidays = { async list() { return { status: "NOT_SYNCED",
    events: [], coverage: null }; } } as unknown as KlHolidayService;
  const service = new SevenDayPreviewService(repo, history, ml, holidays,
    () => new Date("2026-11-24T16:30:00Z"));
  const result = await service.get();
  assert.equal(result.startDate, "2026-11-26");
  assert.equal(result.endDate, "2026-12-02");
  assert.equal(result.categories[0]?.totalUnits, 140);
  assert.equal(result.categories[0]?.newlyAdded, true);
  assert.equal(result.categories[0]?.days[1]?.usesProjectedHistory, true);
  assert.deepEqual(result.unavailable, []);
});
