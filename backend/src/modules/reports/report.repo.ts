import { supabaseAdmin } from "../../config/supabase.js";
import { AppError } from "../../shared/AppError.js";
import { DailySalesRecordRepo } from "../prediction/daily-sales-record.repo.js";
import { matchedForecastError, type AccuracyRow } from "./prediction-accuracy.js";

export interface StoredReportRow {
  dailyResultId: string;
  date: string;
  breadCategoryId: string;
  breadCategoryName: string;
  displayOrder: number;
  predictedUnitsSold: number;
  produced: number;
  unitsSold: number;
  lostSales: number;
  estimatedDemand: number;
  leftover: number;
  donated: number;
  wasted: number;
  remainingUnallocated: number;
  salesPredictionError: number;
  revenue: number;
  ingredientCost: number;
  grossProfit: number;
  evaluationUnitsSold: number | null;
  evaluationDataOrigin: "ACTUAL_TRANSACTION" | "IMPORTED_HISTORICAL" |
    "SIMULATION_GENERATED" | null;
  simulationMethod: string;
  forecastHorizon: "NEXT_DAY" | "SAME_DAY";
}

function finite(value: unknown, field: string): number {
  const parsed = Number(value);
  if (value === null || value === undefined || !Number.isFinite(parsed)) {
    throw new Error(`Invalid stored ${field}.`);
  }
  return parsed;
}

function whole(value: unknown, field: string, signed = false): number {
  const parsed = finite(value, field);
  if (!Number.isSafeInteger(parsed) || (!signed && parsed < 0)) {
    throw new Error(`Invalid stored ${field}.`);
  }
  return parsed;
}

function money(value: unknown, field: string, signed = false): number {
  const parsed = finite(value, field);
  if ((!signed && parsed < 0) ||
      !Number.isSafeInteger(Math.round(parsed * 100)) ||
      Math.abs(parsed * 100 - Math.round(parsed * 100)) > 0.00001) {
    throw new Error(`Invalid stored ${field}.`);
  }
  return parsed;
}

function rowOf(row: Record<string, unknown>): StoredReportRow {
  if (row.lost_sales === null || row.lost_sales === undefined) {
    throw new AppError(503, "REPORT_DATA_INCOMPLETE",
      "A completed result has missing lost-sales information.");
  }
  const origin = row.evaluation_data_origin;
  const method = row.simulation_method;
  const horizon = row.forecast_horizon;
  if (horizon !== "NEXT_DAY" && horizon !== "SAME_DAY") {
    throw new Error("Invalid stored forecast horizon.");
  }
  if (origin !== null && origin !== "ACTUAL_TRANSACTION" &&
      origin !== "IMPORTED_HISTORICAL" && origin !== "SIMULATION_GENERATED") {
    throw new Error("Invalid stored history origin.");
  }
  if (method !== "PREDICTION_SCALED_V1" &&
      method !== "INDEPENDENT_BASELINE_V2" &&
      method !== "INDEPENDENT_CURRENT_WEATHER_V3" &&
      method !== "SYNTHETIC_HISTORICAL_REPLAY_V1") {
    throw new Error("Invalid stored simulation method.");
  }
  const result: StoredReportRow = {
    dailyResultId: String(row.daily_result_id), date: String(row.result_date),
    breadCategoryId: String(row.bread_category_id),
    breadCategoryName: String(row.bread_category_name),
    displayOrder: whole(row.display_order, "category order"),
    predictedUnitsSold: whole(row.predicted_units_sold, "prediction"),
    produced: whole(row.produced, "production"),
    unitsSold: whole(row.units_sold, "sales"),
    lostSales: whole(row.lost_sales, "lost sales"),
    estimatedDemand: whole(row.estimated_demand, "estimated demand"),
    leftover: whole(row.leftover, "leftover"),
    donated: whole(row.donated, "donated"),
    wasted: whole(row.wasted, "wasted"),
    remainingUnallocated: whole(row.remaining_unallocated_leftover,
      "unallocated leftover"),
    salesPredictionError: whole(row.sales_prediction_error,
      "prediction error", true),
    revenue: money(row.revenue, "revenue"),
    ingredientCost: money(row.ingredient_cost, "ingredient cost"),
    grossProfit: money(row.gross_profit, "gross profit", true),
    evaluationUnitsSold: row.evaluation_units_sold === null ? null :
      whole(row.evaluation_units_sold, "evaluation sales"),
    evaluationDataOrigin: origin,
    simulationMethod: method,
    forecastHorizon: horizon,
  };
  if (result.leftover !== result.produced - result.unitsSold ||
      result.estimatedDemand !== result.unitsSold + result.lostSales ||
      result.leftover !== result.donated + result.wasted +
        result.remainingUnallocated ||
      result.salesPredictionError !== result.unitsSold -
        result.predictedUnitsSold ||
      Math.round(result.grossProfit * 100) !==
        Math.round(result.revenue * 100) -
        Math.round(result.ingredientCost * 100) ||
      (result.evaluationUnitsSold === null) !==
        (result.evaluationDataOrigin === null)) {
    throw new Error("Stored report totals are inconsistent.");
  }
  return result;
}

export class ReportRepo {
  async accuracyRows(fromDate: string | null, toDate: string,
    breadCategoryId: string | null): Promise<AccuracyRow[]> {
    const rows: AccuracyRow[] = [];
    const pageSize = 500;
    // daily_results is written by the atomic POS transaction. Its composite
    // foreign key links the exact forecast for that date and category.
    for (let offset = 0; ; offset += pageSize) {
      let query = supabaseAdmin.from("daily_results").select(
        "id,result_date,bread_category_id,prediction_id,created_at,predicted_units_sold,units_sold,lost_sales,prediction:daily_predictions!daily_results_prediction_context_fk(id,target_date,bread_category_id,created_at,predicted_units_sold)")
        .lte("result_date", toDate);
      if (fromDate) query = query.gte("result_date", fromDate);
      if (breadCategoryId) query = query.eq("bread_category_id", breadCategoryId);
      const { data, error } = await query
        .order("result_date").order("id").range(offset, offset + pageSize - 1);
      if (error || !data) throw new AppError(503, "PREDICTION_ACCURACY_UNAVAILABLE",
        "Unable to load linked forecasts and completed simulations.");
      for (const row of data) {
        // Untyped PostgREST clients infer an array for some embedded relations.
        const prediction = Array.isArray(row.prediction) ? row.prediction[0] : row.prediction;
        rows.push({ date: row.result_date, absoluteError: matchedForecastError({
          date: row.result_date, categoryId: row.bread_category_id,
          createdAt: row.created_at, predictionId: row.prediction_id,
          savedPrediction: row.predicted_units_sold, unitsSold: row.units_sold,
          lostSales: row.lost_sales,
        }, prediction ? {
          id: prediction.id, date: prediction.target_date,
          categoryId: prediction.bread_category_id, createdAt: prediction.created_at,
          units: prediction.predicted_units_sold,
        } : null) });
      }
      if (data.length < pageSize) return rows;
    }
  }

  async historyBefore(categoryId: string, date: string) {
    return new DailySalesRecordRepo().listBeforeDate(categoryId, date);
  }

  async validDemandModelResults(rows: StoredReportRow[]): Promise<Set<string>> {
    const valid = new Set<string>();
    const results = new Map<string, string>();
    for (let start = 0; start < rows.length; start += 100) {
      const batch = await supabaseAdmin.from("daily_results")
        .select("id,prediction_id")
        .in("id", rows.slice(start, start + 100).map((row) => row.dailyResultId));
      if (batch.error || !batch.data) throw new AppError(503,
        "PLANNING_COMPARISON_UNAVAILABLE", "Prediction links are unavailable.");
      for (const row of batch.data) results.set(row.id, row.prediction_id);
    }
    const predictionIds = [...new Set(results.values())];
    const predictions = new Map<string, { target_date: string;
      bread_category_id: string; predicted_units_sold: number;
      prediction_mode: string; model_version_id: string | null }>();
    for (let start = 0; start < predictionIds.length; start += 100) {
      const batch = await supabaseAdmin.from("daily_predictions")
        .select("id,target_date,bread_category_id,predicted_units_sold,prediction_mode,model_version_id")
        .in("id", predictionIds.slice(start, start + 100));
      if (batch.error || !batch.data) throw new AppError(503,
        "PLANNING_COMPARISON_UNAVAILABLE", "Prediction details are unavailable.");
      for (const row of batch.data) predictions.set(row.id, row);
    }
    const modelIds = [...new Set([...predictions.values()].flatMap((row) =>
      row.prediction_mode === "MODEL" && row.model_version_id ?
        [row.model_version_id] : []))];
    const validModels = new Map<string, string>();
    for (let start = 0; start < modelIds.length; start += 100) {
      const batch = await supabaseAdmin.from("ml_model_versions")
        .select("id,bread_category_id,model_type,target_definition")
        .in("id", modelIds.slice(start, start + 100));
      if (batch.error || !batch.data) throw new AppError(503,
        "PLANNING_COMPARISON_UNAVAILABLE", "Model details are unavailable.");
      for (const model of batch.data) if (model.model_type === "RANDOM_FOREST" &&
          model.target_definition === "DEMAND_SOLD_PLUS_LOST_V2") {
        validModels.set(model.id, model.bread_category_id);
      }
    }
    for (const row of rows) {
      const predictionId = results.get(row.dailyResultId);
      const prediction = predictionId && predictions.get(predictionId);
      if (!prediction) throw new AppError(503, "PLANNING_COMPARISON_UNAVAILABLE",
        "A completed result has no saved prediction.");
      if (prediction.target_date !== row.date ||
          prediction.bread_category_id !== row.breadCategoryId ||
          prediction.predicted_units_sold !== row.predictedUnitsSold) {
        throw new AppError(503, "PLANNING_COMPARISON_UNAVAILABLE",
          "A result and its prediction do not match.");
      }
      if (prediction.prediction_mode === "MODEL" && prediction.model_version_id &&
          validModels.get(prediction.model_version_id) === row.breadCategoryId) {
        valid.add(row.dailyResultId);
      }
    }
    return valid;
  }

  async todayAllocationEligibility(categoryIds: string[]): Promise<Set<string>> {
    const eligibleCategoryIds = new Set<string>();
    for (let start = 0; start < categoryIds.length; start += 100) {
      const { data, error } = await supabaseAdmin.from("bread_categories")
        .select("id,shelf_life_hours")
        .in("id", categoryIds.slice(start, start + 100));
      if (error || !data) throw new AppError(503, "TODAY_ACTIONS_UNAVAILABLE",
        "Bread eligibility is unavailable.");
      // The result has a bakery date but no verified baking timestamp.
      // Only a shelf life covering the full bakery day is safe to suggest.
      for (const row of data) if (row.shelf_life_hours >= 24) {
        eligibleCategoryIds.add(row.id);
      }
    }
    return eligibleCategoryIds;
  }
  async disposalReasonsByResult(dailyResultIds: string[]): Promise<Array<{
    dailyResultId: string; reasonCode: string | null; quantity: number;
  }>> {
    const records: Array<{ dailyResultId: string; reasonCode: string | null;
      quantity: number }> = [];
    for (let start = 0; start < dailyResultIds.length; start += 100) {
      const ids = dailyResultIds.slice(start, start + 100);
      for (let offset = 0; ; offset += 500) {
        const { data, error } = await supabaseAdmin.from("waste_records")
          .select("id,daily_result_id,reason_code,quantity")
          .in("daily_result_id", ids)
          .order("id", { ascending: true }).range(offset, offset + 499);
        if (error || !data) throw new AppError(503, "SUGGESTED_ACTIONS_UNAVAILABLE",
          "Disposal evidence is unavailable.");
        for (const row of data) {
          records.push({ dailyResultId: row.daily_result_id,
            reasonCode: row.reason_code,
            quantity: whole(row.quantity, "disposal quantity") });
        }
        if (data.length < 500) break;
      }
    }
    return records;
  }
  async completedDonations(dailyResultIds: string[]): Promise<Map<string, number>> {
    const totals = new Map<string, number>();
    // Query the selected result IDs, not donation_date: a later handover belongs
    // to the day on which its bread was produced and sold.
    for (let start = 0; start < dailyResultIds.length; start += 100) {
      const ids = dailyResultIds.slice(start, start + 100);
      for (let offset = 0; ; offset += 500) {
        const { data, error } = await supabaseAdmin.from("donations")
          .select("id,daily_result_id,quantity")
          .in("daily_result_id", ids).eq("status", "COMPLETED")
          .order("id", { ascending: true }).range(offset, offset + 499);
        if (error || !data) throw new AppError(503, "WASTE_TREND_UNAVAILABLE",
          "Completed donation quantities are unavailable.");
        for (const row of data) {
          const quantity = whole(row.quantity, "completed donation quantity");
          if (quantity === 0) throw new Error("Invalid completed donation quantity.");
          totals.set(row.daily_result_id,
            (totals.get(row.daily_result_id) ?? 0) + quantity);
        }
        if (data.length < 500) break;
      }
    }
    return totals;
  }
  async disposalByReason(fromDate: string, toDate: string,
    breadCategoryId: string | null): Promise<Array<{ reasonCode: string; quantity: number }>> {
    const { data, error } = await supabaseAdmin.rpc("report_disposal_by_reason", {
      p_from_date: fromDate, p_to_date: toDate,
      p_bread_category_id: breadCategoryId,
    });
    if (error || !data) throw new AppError(503, "DISPOSAL_REPORT_UNAVAILABLE",
      "The disposal breakdown migration is unavailable.");
    return data.map((row: { reason_code: string; quantity: number }) => ({
      reasonCode: row.reason_code, quantity: Number(row.quantity),
    }));
  }
  async categories(): Promise<Array<{ id: string; name: string; isActive: boolean }>> {
    const { data, error } = await supabaseAdmin.from("bread_categories")
      .select("id,name,is_active").order("display_order", { ascending: true });
    if (error || !data) throw new AppError(503, "REPORT_CATEGORIES_UNAVAILABLE",
      "Unable to load report categories.");
    return data.map((row) => ({ id: row.id, name: row.name,
      isActive: row.is_active }));
  }

  async getBakeryTimezone(): Promise<string> {
    const { data, error } = await supabaseAdmin.from("bakery_settings")
      .select("timezone").eq("singleton_guard", true).single();
    if (error || !data || typeof data.timezone !== "string") {
      throw new AppError(503, "BAKERY_SETTINGS_UNAVAILABLE",
        "Bakery timezone is unavailable.");
    }
    return data.timezone;
  }

  private resultQuery(fromDate: string, toDate: string, breadCategoryId: string | null) {
    const query = supabaseAdmin.from("report_result_summary").select(
        "daily_result_id,result_date,bread_category_id,bread_category_name,display_order,predicted_units_sold,produced,units_sold,lost_sales,estimated_demand,leftover,donated,wasted,remaining_unallocated_leftover,sales_prediction_error,revenue,ingredient_cost,gross_profit,evaluation_units_sold,evaluation_data_origin,simulation_method,forecast_horizon")
      .gte("result_date", fromDate).lte("result_date", toDate);
    return breadCategoryId ? query.eq("bread_category_id", breadCategoryId) : query;
  }

  private async readResultPage(fromDate: string, toDate: string,
    breadCategoryId: string | null, offset: number, limit: number, ascending: boolean) {
    const { data, error } = await this.resultQuery(fromDate, toDate, breadCategoryId)
      .order("result_date", { ascending })
      .order("display_order", { ascending: true })
      .order("daily_result_id", { ascending: true })
      .range(offset, offset + limit - 1);
    if (error || !data) throw new AppError(503, "REPORT_SCHEMA_NOT_READY",
      "The report summary migration is unavailable.");
    return data.map(rowOf);
  }

  listRecordPage(fromDate: string, toDate: string, breadCategoryId: string | null,
    offset: number, limit: number): Promise<StoredReportRow[]> {
    return this.readResultPage(fromDate, toDate, breadCategoryId, offset, limit, false);
  }

  async list(fromDate: string, toDate: string, breadCategoryId: string | null):
    Promise<StoredReportRow[]> {
    const rows: StoredReportRow[] = [];
    const pageSize = 500;
    for (let offset = 0; ; offset += pageSize) {
      const page = await this.readResultPage(fromDate, toDate, breadCategoryId,
        offset, pageSize, true);
      rows.push(...page);
      if (page.length < pageSize) return rows;
    }
  }
}
