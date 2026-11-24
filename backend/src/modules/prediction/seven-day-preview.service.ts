import { AppError } from "../../shared/AppError.js";
import { bakeryDate } from "../../shared/bakery-date.js";
import { buildPredictionCategoryInput } from "./prediction-category.dto.js";
import { parsePredictionRules, resolvePredictionContext } from "./prediction-context.js";
import type { PredictionRepo } from "./prediction.repo.js";
import type { PredictionHistoryService } from "./prediction-history.service.js";
import type { FastApiMlClient } from "./fast-api-ml.client.js";
import type { KlHolidayService } from "./kl-holiday.service.js";

const plusDays = (date: string, days: number) => {
  const value = new Date(`${date}T00:00:00Z`);
  value.setUTCDate(value.getUTCDate() + days);
  return value.toISOString().slice(0, 10);
};

export class SevenDayPreviewService {
  constructor(private readonly providedRepo?: PredictionRepo,
    private readonly providedHistory?: PredictionHistoryService,
    private readonly providedMl?: FastApiMlClient,
    private readonly providedHolidays?: KlHolidayService,
    private readonly now: () => Date = () => new Date()) {}

  async get() {
    const repo = this.providedRepo ?? new (await import("./prediction.repo.js")).PredictionRepo();
    const history = this.providedHistory ?? new (await import("./prediction-history.service.js")).PredictionHistoryService();
    const ml = this.providedMl ?? (await import("./fast-api-ml.client.js")).FastApiMlClient.fromEnvironment();
    const holidays = this.providedHolidays ?? new (await import("./kl-holiday.service.js")).KlHolidayService();
    const updatedAt = this.now().toISOString();
    const timezone = await repo.getBakeryTimezone();
    const startDate = plusDays(bakeryDate(this.now(), timezone), 1);
    const [categories, models] = await Promise.all([
      repo.listActiveCategories(), repo.listActiveModels(),
    ]);
    const dates = Array.from({ length: 7 }, (_, index) => plusDays(startDate, index));
    const years = [...new Set(dates.map((date) => Number(date.slice(0, 4))))];
    const coverage = new Map(await Promise.all(years.map(async (year) =>
      [year, await holidays.list(year)] as const)));
    const contexts = await Promise.all(dates.map(async (date, index) => {
      const data = await repo.getContextData(date);
      const rules = parsePredictionRules(data.rules);
      const year = coverage.get(Number(date.slice(0, 4)));
      const apiHoliday = year?.status === "READY" ? {
        date, stateCode: "KUL", isHoliday: year.events.some((event) =>
          event.eventDate === date), sourceUrl: year.coverage!.sourceUrl,
        holidays: [],
      } : null;
      // Stored forecast provenance is supported for tomorrow only. Later dates
      // use the explicitly configured missing-weather fallback.
      const resolved = resolvePredictionContext(date, rules,
        index === 0 ? data.weather : null, data.calendarEvents, apiHoliday);
      return { date, factors: resolved.factors,
        weatherSource: resolved.weatherSource,
        calendarSource: resolved.calendarSource,
        threshold: data.confidenceThreshold };
    }));
    if (contexts.some((item) => typeof item.threshold !== "number" ||
        !Number.isFinite(item.threshold) || item.threshold < 0 || item.threshold > 100)) {
      throw new AppError(409, "PREDICTION_CONFIG_INCOMPLETE",
        "Confidence threshold is unavailable.");
    }
    const active = new Map(models.map((model) => [model.breadCategoryId, model]));
    const results = await Promise.allSettled(categories.map(async (category) => {
      const selected = await history.loadSelected(category.id, startDate);
      const model = active.get(category.id);
      if (model && selected.distinctDayCount >= 30 &&
          model.targetDefinition !== "DEMAND_SOLD_PLUS_LOST_V2") {
        throw new AppError(409, "MODEL_TARGET_UPGRADE_REQUIRED",
          "An active model still uses the older sales target.");
      }
      const input = buildPredictionCategoryInput(selected, {
        breadCategoryId: category.id, targetDate: startDate,
        configuredBaseQuantity: 20, factors: contexts[0]!.factors,
        confidenceThreshold: contexts[0]!.threshold as number,
        activeModel: model ? { modelVersionId: model.id,
          breadCategoryId: category.id, modelType: model.modelType,
          lifecycleStatus: model.lifecycleStatus,
          artifactKey: model.artifactKey } : null,
      });
      const forecast = await ml.previewCategory({ category: input,
        steps: contexts.map((item) => ({ targetDate: item.date,
          factors: item.factors })) });
      return { breadCategoryId: category.id, breadCategoryName: category.name,
        totalUnits: forecast.reduce((sum, item) => sum + item.predictedUnitsSold, 0),
        days: forecast.map((item, index) => ({ ...item,
          usesProjectedHistory: index > 0,
          weatherSource: contexts[index]!.weatherSource,
          calendarSource: contexts[index]!.calendarSource })) };
    }));
    const updatedAtBakery = new Intl.DateTimeFormat("en-GB", {
      timeZone: timezone, day: "2-digit", month: "short", year: "numeric",
      hour: "2-digit", minute: "2-digit", hour12: false,
    }).format(this.now());
    return { label: "7-day demand forecast preview", updatedAt,
      updatedAtBakery, timezone,
      startDate, endDate: dates[6], categories: results.flatMap((result) =>
        result.status === "fulfilled" ? [result.value] : []),
      unavailable: results.flatMap((result, index) => result.status === "rejected"
        ? [{ breadCategoryId: categories[index]!.id,
          breadCategoryName: categories[index]!.name,
          reason: result.reason instanceof AppError ? result.reason.code :
            "FORECAST_UNAVAILABLE" }] : []) };
  }
}
