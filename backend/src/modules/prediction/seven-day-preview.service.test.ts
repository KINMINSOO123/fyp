import assert from "node:assert/strict";
import { test } from "node:test";
import type { PredictionRepo } from "./prediction.repo.js";
import type { PredictionHistoryService } from "./prediction-history.service.js";
import type { FastApiMlClient } from "./fast-api-ml.client.js";
import type { KlHolidayService } from "./kl-holiday.service.js";
import { SevenDayPreviewService } from "./seven-day-preview.service.js";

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
  assert.equal(result.categories[0]?.days[1]?.usesProjectedHistory, true);
  assert.deepEqual(result.unavailable, []);
});
