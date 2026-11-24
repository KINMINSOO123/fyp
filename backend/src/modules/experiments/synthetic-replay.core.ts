import { createHash } from "node:crypto";
import type { ColdStartFactorsDto } from "../prediction/prediction-category.dto.js";
import type { PredictionRules, WeatherCondition } from
  "../prediction/prediction-context.js";

const conditions: WeatherCondition[] =
  ["CLEAR", "CLOUDY", "RAIN", "STORM", "OTHER"];
const weekdays = ["SUNDAY", "MONDAY", "TUESDAY", "WEDNESDAY",
  "THURSDAY", "FRIDAY", "SATURDAY"] as const;

export function replayDates(first = "2026-06-01", last = "2026-11-12"): string[] {
  const dates: string[] = [];
  for (const cursor = new Date(`${first}T00:00:00Z`);
    cursor.toISOString().slice(0, 10) <= last;
    cursor.setUTCDate(cursor.getUTCDate() + 1)) {
    dates.push(cursor.toISOString().slice(0, 10));
  }
  return dates;
}

function digest(key: string): Buffer {
  return createHash("sha256").update(key).digest();
}

export function deterministicUuid(key: string): string {
  const bytes = digest(key).subarray(0, 16);
  bytes[6] = (bytes[6]! & 0x0f) | 0x50;
  bytes[8] = (bytes[8]! & 0x3f) | 0x80;
  const hex = bytes.toString("hex");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export function forecastWeather(runKey: string, date: string): WeatherCondition {
  // This is a reproducible DEMO forecast, never a historical observation.
  return conditions[digest(`${runKey}:${date}:forecast-v1`)[0]! % conditions.length]!;
}

export function simulationWeather(runKey: string, date: string,
  forecast: WeatherCondition): WeatherCondition {
  // A distinct synthetic realization differs on 15% of dates. The forecast
  // is never replaced or retroactively changed in a saved prediction.
  const bytes = digest(`${runKey}:${date}:simulation-weather-v1`);
  if (bytes.readUInt16BE(0) % 100 >= 15) return forecast;
  const index = conditions.indexOf(forecast);
  return conditions[(index + 1 + bytes[2]! % (conditions.length - 1)) %
    conditions.length]!;
}

export function predictionFactors(date: string, rules: PredictionRules,
  forecast: WeatherCondition, isHoliday: boolean): ColdStartFactorsDto {
  const parsed = new Date(`${date}T00:00:00Z`);
  const weekday = weekdays[parsed.getUTCDay()]!;
  const month = parsed.getUTCMonth() + 1;
  return {
    weekdayFactor: rules.weekdayFactors[weekday]!,
    monsoonFactor: rules.monsoonMonths.includes(month)
      ? rules.monsoonFactor : rules.otherSeasonFactor,
    weatherFactor: rules.weatherFactors[forecast],
    holidayFactor: isHoliday ? rules.holidayFactor : rules.nonHolidayFactor,
  };
}

export function historicalMean(units: readonly number[]): number {
  if (!units.length) throw new Error("Historical mean requires earlier observations.");
  return Math.round(units.reduce((sum, value) => sum + value, 0) / units.length);
}

export interface ReplayMetricRow {
  date: string;
  breadCategoryId: string;
  predictedUnitsSold: number;
  simulatedDemand: number;
  unitsSold: number;
  lostSales: number;
  historicalMeanBaseline: number;
}

export interface MonthlyReplayMetric {
  month: string;
  observationCount: number;
  demandMae: number;
  demandRmse: number;
  soldMae: number;
  soldRmse: number;
  historicalMeanDemandMae: number;
  historicalMeanDemandRmse: number;
  stockoutCategoryDays: number;
  stockoutDistinctDays: number;
}

export function monthlyReplayMetrics(rows: readonly ReplayMetricRow[]): MonthlyReplayMetric[] {
  const grouped = new Map<string, ReplayMetricRow[]>();
  for (const row of rows) {
    const month = row.date.slice(0, 7);
    grouped.set(month, [...(grouped.get(month) ?? []), row]);
  }
  const score = (items: ReplayMetricRow[],
    error: (item: ReplayMetricRow) => number) => ({
    mae: items.reduce((sum, item) => sum + Math.abs(error(item)), 0) / items.length,
    rmse: Math.sqrt(items.reduce((sum, item) =>
      sum + error(item) ** 2, 0) / items.length),
  });
  return [...grouped].sort(([a], [b]) => a.localeCompare(b)).map(([month, items]) => {
    const demand = score(items, (row) => row.simulatedDemand - row.predictedUnitsSold);
    const sold = score(items, (row) => row.unitsSold - row.predictedUnitsSold);
    const historical = score(items, (row) =>
      row.simulatedDemand - row.historicalMeanBaseline);
    return { month, observationCount: items.length,
      demandMae: demand.mae, demandRmse: demand.rmse,
      soldMae: sold.mae, soldRmse: sold.rmse,
      historicalMeanDemandMae: historical.mae,
      historicalMeanDemandRmse: historical.rmse,
      stockoutCategoryDays: items.filter((row) => row.lostSales > 0).length,
      stockoutDistinctDays: new Set(items.filter((row) => row.lostSales > 0)
        .map((row) => row.date)).size };
  });
}
