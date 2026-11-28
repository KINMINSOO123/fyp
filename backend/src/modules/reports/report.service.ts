import { AppError } from "../../shared/AppError.js";
import { bakeryDate, nextBakeryBoundary } from "../../shared/bakery-date.js";
import { isCalendarDate } from "../prediction/history-selection.service.js";
import type { ReportRepo, StoredReportRow } from "./report.repo.js";
import { buildSuggestedActions, type SuggestionResult } from "./suggested-actions.js";
import { buildTodayActions, type TodayActions } from "./today-actions.js";
import { buildPlanningComparison, type PlanningComparison } from
  "./historical-planning-comparison.js";
import { accuracyRanges, accuracySummary, monthlyAccuracy } from "./prediction-accuracy.js";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export type ReportPeriod = "DAY" | "WEEK" | "CUSTOM";
export type ReportFilters = {
  period: ReportPeriod; fromDate: string; toDate: string;
  breadCategoryId: string | null;
};
export type ReportRow = StoredReportRow & {
  dataOrigin: "SIMULATION_GENERATED";
  completedDonated: number;
  trendToAllocate: number;
  unfinishedDonationUnits: number;
  evaluationPredictionError: number | null;
  leftoverRatePct: number | null;
  discardedWasteRatePct: number | null;
  salesFulfilmentPct: number | null;
  grossProfitMarginPct: number | null;
};
export type ReportTotals = {
  resultCount: number; predictedUnitsSold: number; produced: number;
  unitsSold: number; lostSales: number; estimatedDemand: number;
  leftover: number; donated: number; wasted: number;
  remainingUnallocated: number; salesPredictionError: number;
  revenue: number; ingredientCost: number; grossProfit: number;
  leftoverRatePct: number | null; discardedWasteRatePct: number | null;
  salesFulfilmentPct: number | null; grossProfitMarginPct: number | null;
};
export type Report = {
  filters: ReportFilters; timezone: string;
  generatedAt: string; sourceLabel: "SIMULATED_OPERATIONAL_RESULTS";
  totals: ReportTotals; rows: ReportRow[];
  disposalByReason: Array<{ reasonCode: string; label: string; quantity: number }>;
  suggestedActions: SuggestionResult;
  planningComparison: PlanningComparison | null;
};
type DataRepo = Pick<ReportRepo, "getBakeryTimezone" | "list" | "categories" |
  "completedDonations" | "disposalReasonsByResult" | "todayAllocationEligibility"> &
  Partial<Pick<ReportRepo, "disposalByReason" | "historyBefore" |
    "validDemandModelResults" | "accuracyRows" | "listRecordPage" |
    "homeStockSummary" | "homeHistory" | "disposalEvidence">>;

const reasonLabels: Record<string, string> = {
  OVERPRODUCTION: "Overproduction", EXPIRED: "Expired",
  QUALITY_ISSUE: "Quality issue", DAMAGED: "Damaged", OTHER: "Other",
  LEGACY_UNCLASSIFIED: "Legacy / Unclassified",
  UNALLOCATED_AT_CUTOFF: "End-of-day unsold bread",
};

function ratio(numerator: number, denominator: number): number | null {
  return denominator === 0 ? null : numerator / denominator * 100;
}

function dateMs(date: string): number {
  return Date.parse(`${date}T00:00:00Z`);
}

function isoDate(milliseconds: number): string {
  return new Date(milliseconds).toISOString().slice(0, 10);
}

function weekFor(date: string): [string, string] {
  const weekday = new Date(dateMs(date)).getUTCDay();
  const monday = dateMs(date) - ((weekday + 6) % 7) * 86_400_000;
  return [isoDate(monday), isoDate(monday + 6 * 86_400_000)];
}

function parseFilters(raw: unknown, today: string): ReportFilters {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) {
    throw new AppError(400, "VALIDATION_ERROR", "Invalid report filters.");
  }
  const query = raw as Record<string, unknown>;
  if (Object.keys(query).some((key) =>
    !["period", "date", "fromDate", "toDate", "breadCategoryId"].includes(key))) {
    throw new AppError(400, "VALIDATION_ERROR", "Invalid report filters.");
  }
  const period = query.period === undefined ? "DAY" : query.period;
  const category = query.breadCategoryId === undefined ? null : query.breadCategoryId;
  if ((period !== "DAY" && period !== "WEEK" && period !== "CUSTOM") ||
      (category !== null && (typeof category !== "string" || !uuid.test(category)))) {
    throw new AppError(400, "VALIDATION_ERROR", "Invalid report period or category.");
  }
  let fromDate: string;
  let toDate: string;
  if (period === "CUSTOM") {
    if (query.date !== undefined || typeof query.fromDate !== "string" ||
        typeof query.toDate !== "string" ||
        !isCalendarDate(query.fromDate) || !isCalendarDate(query.toDate)) {
      throw new AppError(400, "VALIDATION_ERROR",
        "A custom report needs valid fromDate and toDate.");
    }
    fromDate = query.fromDate;
    toDate = query.toDate;
  } else {
    if (query.fromDate !== undefined || query.toDate !== undefined ||
        (query.date !== undefined &&
         (typeof query.date !== "string" || !isCalendarDate(query.date)))) {
      throw new AppError(400, "VALIDATION_ERROR", "Invalid report date.");
    }
    const date = typeof query.date === "string" ? query.date : today;
    [fromDate, toDate] = period === "WEEK" ? weekFor(date) : [date, date];
  }
  if (fromDate > toDate || (dateMs(toDate) - dateMs(fromDate)) / 86_400_000 > 365 ||
      fromDate > today) {
    throw new AppError(400, "VALIDATION_ERROR",
      "Report range must be valid, at most 366 days, and not start in the future.");
  }
  return { period, fromDate, toDate, breadCategoryId: category as string | null };
}

function cents(value: number): number { return Math.round(value * 100); }

export function buildReport(filters: ReportFilters, timezone: string,
  generatedAt: string, stored: StoredReportRow[],
  completedDonations: Map<string, number>): Report {
  const resultIds = new Set<string>();
  const rows: ReportRow[] = stored.map((item) => {
    if (resultIds.has(item.dailyResultId)) {
      throw new AppError(503, "WASTE_TREND_INCONSISTENT",
        "Duplicate completed result in the report.");
    }
    resultIds.add(item.dailyResultId);
    const completedDonated = completedDonations.get(item.dailyResultId) ?? 0;
    const unfinishedDonationUnits = item.donated - completedDonated;
    const trendToAllocate = item.leftover - completedDonated - item.wasted;
    if (!Number.isSafeInteger(completedDonated) || completedDonated < 0 ||
        item.leftover !== item.produced - item.unitsSold ||
        item.leftover !== item.donated + item.wasted + item.remainingUnallocated ||
        unfinishedDonationUnits < 0 || trendToAllocate < 0 ||
        trendToAllocate !== item.remainingUnallocated + unfinishedDonationUnits) {
      throw new AppError(503, "WASTE_TREND_INCONSISTENT",
        "Waste allocations do not reconcile with completed surplus.");
    }
    return {
      ...item,
      dataOrigin: "SIMULATION_GENERATED",
      completedDonated, trendToAllocate, unfinishedDonationUnits,
      evaluationPredictionError: item.evaluationUnitsSold === null ? null :
        item.evaluationUnitsSold - item.predictedUnitsSold,
      leftoverRatePct: ratio(item.leftover, item.produced),
      discardedWasteRatePct: ratio(item.wasted, item.produced),
      salesFulfilmentPct: ratio(item.unitsSold, item.estimatedDemand),
      grossProfitMarginPct: ratio(item.grossProfit, item.revenue),
    };
  });
  const sum = (field: keyof StoredReportRow): number =>
    rows.reduce((total, row) => total + Number(row[field]), 0);
  const revenue = rows.reduce((total, row) => total + cents(row.revenue), 0) / 100;
  const ingredientCost = rows.reduce((total, row) =>
    total + cents(row.ingredientCost), 0) / 100;
  const grossProfit = revenue - ingredientCost;
  const produced = sum("produced");
  const estimatedDemand = sum("estimatedDemand");
  const totals: ReportTotals = {
    resultCount: rows.length,
    predictedUnitsSold: sum("predictedUnitsSold"),
    produced, unitsSold: sum("unitsSold"), lostSales: sum("lostSales"),
    estimatedDemand, leftover: sum("leftover"), donated: sum("donated"),
    wasted: sum("wasted"), remainingUnallocated: sum("remainingUnallocated"),
    salesPredictionError: sum("salesPredictionError"),
    revenue, ingredientCost, grossProfit,
    leftoverRatePct: ratio(sum("leftover"), produced),
    discardedWasteRatePct: ratio(sum("wasted"), produced),
    salesFulfilmentPct: ratio(sum("unitsSold"), estimatedDemand),
    grossProfitMarginPct: ratio(grossProfit, revenue),
  };
  return { filters, timezone, generatedAt,
    sourceLabel: "SIMULATED_OPERATIONAL_RESULTS", totals, rows,
    disposalByReason: [],
    suggestedActions: { status: "NO_COMPLETED_RESULTS", actions: [] },
    planningComparison: null };
}

export class ReportService {
  constructor(private readonly providedRepo?: DataRepo,
    private readonly now: () => Date = () => new Date()) {}
  private async repo(): Promise<DataRepo> {
    return this.providedRepo ?? new (
      await import("./report.repo.js")
    ).ReportRepo();
  }

  async homeStock(date: unknown) {
    const repo = await this.repo();
    const today = bakeryDate(this.now(), await repo.getBakeryTimezone());
    if (date !== today) throw new AppError(409, "BAKERY_DATE_CHANGED", "Refresh the bakery date.");
    if (!repo.homeStockSummary) throw new AppError(503, "HOME_STOCK_UNAVAILABLE", "Stock summaries are unavailable.");
    return repo.homeStockSummary(today, isoDate(dateMs(today) + 3 * 86_400_000));
  }

  async homeHistory(date: unknown) {
    if (typeof date !== "string" || !isCalendarDate(date)) {
      throw new AppError(400, "VALIDATION_ERROR", "A valid history date is required.");
    }
    const repo = await this.repo();
    const today = bakeryDate(this.now(), await repo.getBakeryTimezone());
    if (date !== today) throw new AppError(409, "BAKERY_DATE_CHANGED", "Refresh the bakery date.");
    if (!repo.homeHistory) throw new AppError(503, "HOME_HISTORY_UNAVAILABLE", "Chart history is unavailable.");
    return repo.homeHistory(today, isoDate(dateMs(today) - 365 * 86_400_000));
  }

  async predictionAccuracy(raw: unknown, fullHistory: boolean) {
    const repo = await this.repo();
    const today = bakeryDate(this.now(), await repo.getBakeryTimezone());
    const query = raw as Record<string, unknown>;
    if (!query || typeof query !== "object" || Array.isArray(query) ||
        (fullHistory && Object.keys(query).some(key => key !== "breadCategoryId"))) {
      throw new AppError(400, "VALIDATION_ERROR", "Invalid accuracy report filters.");
    }
    const period = query.period === "MONTH" ? "MONTH" : query.period ?? "DAY";
    const filters = parseFilters(period === "MONTH" ? { ...query, period: "DAY" } : query, today);
    const accuracyRows = repo.accuracyRows?.bind(repo);
    if (!accuracyRows) throw new AppError(503, "PREDICTION_ACCURACY_UNAVAILABLE",
      "Prediction accuracy is unavailable.");
    if (fullHistory) {
      return { months: monthlyAccuracy(await accuracyRows(null, today, filters.breadCategoryId)) };
    }
    const ranges = accuracyRanges(period as string, filters, today);
    const summary = async (range: { fromDate: string; toDate: string }) => ({
      fromDate: range.fromDate, toDate: range.toDate,
      ...accuracySummary(await accuracyRows(range.fromDate,
        range.toDate < today ? range.toDate : today, filters.breadCategoryId)),
    });
    const [selected, previous] = await Promise.all([
      summary(ranges.selected), summary(ranges.previous),
    ]);
    return { selected, previous };
  }

  async get(rawQuery: unknown): Promise<Report> {
    const repo = await this.repo();
    const timezone = await repo.getBakeryTimezone();
    const now = this.now();
    const generatedAt = now.toISOString();
    const today = bakeryDate(now, timezone);
    const filters = parseFilters(rawQuery, today);
    const stored = await repo.list(filters.fromDate, filters.toDate,
      filters.breadCategoryId);
    const completed = await repo.completedDonations(stored.map((row) =>
      row.dailyResultId));
    const report = buildReport(filters, timezone, generatedAt, stored, completed);
    report.suggestedActions = buildSuggestedActions(report.rows,
      await repo.disposalReasonsByResult(stored.map((row) => row.dailyResultId)));
    if (report.rows.length && repo.historyBefore &&
        repo.validDemandModelResults) {
      const valid = await repo.validDemandModelResults(stored);
      const history = new Map();
      const categories = [...new Set(report.rows.filter((row) =>
        valid.has(row.dailyResultId)).map((row) => row.breadCategoryId))];
      for (const categoryId of categories) {
        history.set(categoryId, await repo.historyBefore(categoryId,
          filters.toDate < today ? isoDate(dateMs(filters.toDate) + 86_400_000) :
            isoDate(dateMs(today) + 86_400_000)));
      }
      report.planningComparison = buildPlanningComparison(report.rows,
        valid, history);
    }
    if (repo.disposalByReason) {
      const values = await repo.disposalByReason(filters.fromDate,
        filters.toDate, filters.breadCategoryId);
      report.disposalByReason = values.map((value) => ({ ...value,
        label: reasonLabels[value.reasonCode] ?? "Legacy / Unclassified" }));
      if (report.disposalByReason.reduce((sum, item) => sum + item.quantity, 0) !==
          report.totals.wasted) throw new Error("Disposal reason totals do not reconcile.");
    }
    return report;
  }

  async disposalEvidence(raw: Record<string, unknown>) {
    const { reason, ...query } = raw;
    if (reason !== "DAMAGED" && reason !== "EXPIRED") {
      throw new AppError(400, "VALIDATION_ERROR", "Invalid disposal evidence reason.");
    }
    const repo = await this.repo();
    const today = bakeryDate(this.now(), await repo.getBakeryTimezone());
    const filters = parseFilters(query, today);
    if (!repo.disposalEvidence) throw new AppError(503, "DISPOSAL_EVIDENCE_UNAVAILABLE",
      "Couldn’t load disposal evidence.");
    return repo.disposalEvidence(filters.fromDate, filters.toDate, filters.breadCategoryId, reason);
  }

  async dailyRecords(raw: Record<string, unknown>) {
    const { page: rawPage = "1", ...query } = raw;
    if (typeof rawPage !== "string" || !/^[1-9]\d{0,5}$/.test(rawPage)) {
      throw new AppError(400, "VALIDATION_ERROR", "Invalid daily records page.");
    }
    const page = Number(rawPage);
    const pageSize = 25;
    const repo = await this.repo();
    const timezone = await repo.getBakeryTimezone();
    const now = this.now();
    const filters = parseFilters(query, bakeryDate(now, timezone));
    if (!repo.listRecordPage) throw new AppError(503, "DAILY_RECORDS_UNAVAILABLE",
      "Daily records are unavailable.");
    const stored = await repo.listRecordPage(filters.fromDate, filters.toDate,
      filters.breadCategoryId, (page - 1) * pageSize, pageSize + 1);
    const visible = stored.slice(0, pageSize);
    const completed = await repo.completedDonations(visible.map(row => row.dailyResultId));
    return {
      page,
      hasMore: stored.length > pageSize,
      rows: buildReport(filters, timezone, now.toISOString(), visible, completed).rows,
    };
  }

  async todayActions(): Promise<TodayActions> {
    const repo = await this.repo();
    const timezone = await repo.getBakeryTimezone();
    const now = this.now();
    const date = bakeryDate(now, timezone);
    const stored = await repo.list(date, date, null);
    const completed = await repo.completedDonations(stored.map((row) =>
      row.dailyResultId));
    const report = buildReport({ period: "DAY", fromDate: date, toDate: date,
      breadCategoryId: null }, timezone, now.toISOString(), stored, completed);
    const eligible = report.rows.length === 0 ? new Set<string>() :
      await repo.todayAllocationEligibility(report.rows.map((row) =>
        row.breadCategoryId));
    return { ...buildTodayActions(date, report.rows, eligible),
      nextBoundaryAt: nextBakeryBoundary(now, timezone) };
  }

  async categories() { return (await this.repo()).categories(); }
}
