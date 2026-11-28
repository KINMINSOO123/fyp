import { AppError } from "../../shared/AppError.js";
import { bakeryDate } from "../../shared/bakery-date.js";
import { buildPredictionCategoryInput } from "./prediction-category.dto.js";
import { parsePredictionRules, resolvePredictionContext } from "./prediction-context.js";
import type { PredictionRepo } from "./prediction.repo.js";
import type { PredictionHistoryService } from "./prediction-history.service.js";
import type { FastApiMlClient } from "./fast-api-ml.client.js";
import type { KlHolidayService } from "./kl-holiday.service.js";
import type { SelectedSalesObservation } from "./history-selection.service.js";
import { previewInsight } from "./seven-day-preview-insight.js";
import { previewProduction } from "./preview-production.js";

const RECENT_PRODUCTION_DAYS = 28;

const plusDays = (date: string, days: number) => {
  const value = new Date(`${date}T00:00:00Z`);
  value.setUTCDate(value.getUTCDate() + days);
  return value.toISOString().slice(0, 10);
};

type PreviewHorizon = 7 | 30;

function recordedDates(today: string, posCompleted: boolean, horizon: PreviewHorizon) {
  const endDate = plusDays(today, posCompleted ? 0 : -1);
  const startDate = plusDays(endDate, 1 - horizon);
  return { startDate, endDate,
    dates: Array.from({ length: horizon }, (_, index) => plusDays(startDate, index)) };
}

// Keep recorded days separate and mark units-sold proxies when lost sales are unknown.
export function previousWeekDemand(observations: SelectedSalesObservation[], today: string,
    posCompleted = false, horizon: PreviewHorizon = 7) {
  const { startDate, endDate, dates } = recordedDates(today, posCompleted, horizon);
  const daily = observations.filter(row => dates.includes(row.salesDate) &&
    Number.isSafeInteger(row.unitsSold) && row.unitsSold >= 0 &&
    (row.lostSales == null || (Number.isSafeInteger(row.lostSales) && row.lostSales >= 0)))
    .map(row => ({ date: row.salesDate, units: row.unitsSold + (row.lostSales ?? 0),
      salesOnly: row.lostSales == null }));
  return { startDate, endDate,
    daily, totalUnits: daily.length ? daily.reduce((sum, row) => sum + row.units, 0) : null };
}

export class SevenDayPreviewService {
  constructor(private readonly providedRepo?: PredictionRepo,
    private readonly providedHistory?: PredictionHistoryService,
    private readonly providedMl?: FastApiMlClient,
    private readonly providedHolidays?: KlHolidayService,
    private readonly now: () => Date = () => new Date()) {}

  async get(horizon: PreviewHorizon = 7) {
    const repo = this.providedRepo ?? new (await import("./prediction.repo.js")).PredictionRepo();
    const history = this.providedHistory ?? new (await import("./prediction-history.service.js")).PredictionHistoryService();
    const ml = this.providedMl ?? (await import("./fast-api-ml.client.js")).FastApiMlClient.fromEnvironment();
    const holidays = this.providedHolidays ?? new (await import("./kl-holiday.service.js")).KlHolidayService();
    const updatedAt = this.now().toISOString();
    const timezone = await repo.getBakeryTimezone();
    const today = bakeryDate(new Date(updatedAt), timezone);
    const startDate = plusDays(today, 1);
    const [categories, models, completedDates] = await Promise.all([
      repo.listActiveCategories(), repo.listActiveModels(),
      repo.listCompletedPosDates(plusDays(today, -horizon), today),
    ]);
    const posCompleted = completedDates.includes(today);
    const { startDate: previousStartDate, endDate: previousEndDate, dates: previousDates } =
      recordedDates(today, posCompleted, horizon);
    const creations = horizon === 7
      ? await repo.listCategoryCreations(categories.map(category => category.id)).catch(() => [])
      : [];
    const newlyAdded = new Set(creations.filter(row => {
      const date = bakeryDate(new Date(row.created_at), timezone);
      return date >= previousStartDate && date <= today;
    }).map(row => row.entity_id));
    const dates = Array.from({ length: horizon }, (_, index) => plusDays(startDate, index));
    const years = [...new Set([...previousDates, ...dates].map(date => Number(date.slice(0, 4))))];
    const coverage = new Map(await Promise.all(years.map(async (year) =>
      [year, await holidays.list(year).catch(() => null)] as const)));
    const holidayDays = new Map<string, boolean>();
    for (const date of [...previousDates, ...dates]) {
      const year = coverage.get(Number(date.slice(0, 4)));
      if (year?.status === "READY") {
        holidayDays.set(date, year.events.some(event => event.eventDate === date));
      }
    }
    const isWet = (value: unknown) => value === "RAIN" || value === "STORM";
    const observations = horizon === 7 ? await repo.listObservedSimulationWeather(previousDates) : [];
    const observedDays = new Map<string, Set<boolean>>();
    for (const row of observations) {
      const weather = row.simulation_snapshot?.currentWeather;
      if (weather?.provider !== "OPENWEATHER_CURRENT" ||
          !["CLEAR", "CLOUDY", "RAIN", "STORM", "OTHER"].includes(weather.condition) ||
          !Number.isFinite(Date.parse(weather.providerTimestamp)) ||
          bakeryDate(new Date(weather.providerTimestamp), timezone) !== row.result_date) continue;
      const values = observedDays.get(row.result_date) ?? new Set<boolean>();
      values.add(isWet(weather.condition));
      observedDays.set(row.result_date, values);
    }
    const wetDays = new Map<string, boolean>();
    for (const [date, values] of observedDays) {
      if (values.size === 1) wetDays.set(date, [...values][0]!);
    }
    const endDate = dates[horizon - 1]!;
    const [contextData, production] = await Promise.all([
      repo.getPreviewContextData(dates),
      repo.listPreviewProduction(
        plusDays(today, 1 - RECENT_PRODUCTION_DAYS), today, startDate, endDate,
      ).catch(() => null),
    ]);
    const estimateProduction = production
      ? previewProduction(production.confirmed, production.recent) : null;
    const contexts = dates.map((date, index) => {
      const data = contextData[index]!;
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
      if (data.weather) wetDays.set(date, isWet(data.weather.condition));
      if (data.calendarEvents.some(event => event.eventType === "PUBLIC_HOLIDAY")) {
        holidayDays.set(date, true);
      }
      return { date, factors: resolved.factors,
        weatherSource: resolved.weatherSource,
        calendarSource: resolved.calendarSource,
        threshold: data.confidenceThreshold };
    });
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
        previousWeek: previousWeekDemand(selected.observations, today, posCompleted, horizon),
        newlyAdded: newlyAdded.has(category.id),
        totalUnits: forecast.reduce((sum, item) => sum + item.predictedUnitsSold, 0),
        days: forecast.map((item, index) => ({ ...item,
          ...estimateProduction?.(category.id, item.targetDate, item.predictedUnitsSold),
          usesProjectedHistory: index > 0,
          weatherSource: contexts[index]!.weatherSource,
          calendarSource: contexts[index]!.calendarSource })) };
    }));
    const updatedAtBakery = new Intl.DateTimeFormat("en-GB", {
      timeZone: timezone, day: "2-digit", month: "short", year: "numeric",
      hour: "2-digit", minute: "2-digit", hour12: false,
    }).format(this.now());
    const available = results.flatMap(result => result.status === "fulfilled" ? [result.value] : []);
    const insightFor = (selected: typeof available, all: boolean) => {
      const history = new Map<string, number>();
      for (const category of selected) {
        for (const day of category.previousWeek.daily) {
          history.set(day.date, (history.get(day.date) ?? 0) + day.units);
        }
      }
      return previewInsight({
        history: [...history].map(([date, units]) => ({ date, units })),
        forecast: dates.map(date => ({ date, units: selected.reduce((sum, category) =>
          sum + (category.days.find(day => day.targetDate === date)?.predictedUnitsSold ?? 0), 0) })),
        previousDates, wetDays, holidays: holidayDays,
        newCategoryUnits: all ? selected.reduce((sum, category) =>
          sum + (category.newlyAdded ? category.totalUnits : 0), 0) : 0,
        comparable: horizon === 7 && (!all || selected.length === categories.length),
      });
    };
    return { label: `${horizon}-day demand forecast preview`, horizon, updatedAt,
      updatedAtBakery, timezone,
      startDate, endDate,
      productionEstimatesUnavailable: production === null,
      previousStartDate, previousEndDate,
      recordedWindow: previousDates.map(date => ({
        date, posCompleted: completedDates.includes(date),
      })),
      insight: available.length ? insightFor(available, true) : null,
      weatherLimited: contexts.some(item => item.weatherSource === "CONFIGURED_FALLBACK"),
      categories: available.map(category => ({ ...category, insight: insightFor([category], false) })),
      unavailable: results.flatMap((result, index) => result.status === "rejected"
        ? [{ breadCategoryId: categories[index]!.id,
          breadCategoryName: categories[index]!.name,
          reason: result.reason instanceof AppError ? result.reason.code :
            "FORECAST_UNAVAILABLE" }] : []) };
  }
}
