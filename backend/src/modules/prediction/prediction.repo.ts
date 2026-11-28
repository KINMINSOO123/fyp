import { supabaseAdmin } from "../../config/supabase.js";
import { AppError } from "../../shared/AppError.js";
import type { PredictionResultDto } from "./fast-api-ml.client.js";
import type { PreviewProductionRow } from "./preview-production.js";
import type {
  CalendarEventType, WeatherCondition,
} from "./prediction-context.js";

export interface ActiveBreadCategory {
  id: string;
  name: string;
  displayOrder: number;
}

export interface PredictionModelReference {
  id: string;
  breadCategoryId: string;
  modelType: string;
  lifecycleStatus: string;
  artifactKey: string;
  featureVersion?: number | null;
  targetDefinition?: string;
}

export interface PredictionContextData {
  confidenceThreshold: unknown;
  rules: unknown;
  weather: { id: string; condition: WeatherCondition } | null;
  calendarEvents: Array<{ id: string; eventType: CalendarEventType }>;
}

export interface PredictionToSave {
  breadCategoryId: string;
  result: PredictionResultDto;
  weatherRecordId: string | null;
  calendarEventIds: string[];
  contextSnapshot: Record<string, unknown>;
}

export interface StoredPrediction {
  id: string;
  targetDate: string;
  breadCategoryId: string;
  breadCategoryName: string;
  predictedUnitsSold: number;
  predictionMode: "MODEL" | "COLD_START";
  confidence: number | null;
  modelVersionId: string | null;
  weatherRecordId: string | null;
  contextSnapshot: Record<string, unknown> | null;
  createdAt: string;
}

interface PredictionDbRow {
  id: string;
  target_date: string;
  bread_category_id: string;
  bread_categories: { name: string };
  predicted_units_sold: number;
  prediction_mode: "MODEL" | "COLD_START";
  confidence: number | string | null;
  model_version_id: string | null;
  weather_record_id: string | null;
  context_snapshot: Record<string, unknown> | null;
  created_at: string;
}

function mapPrediction(row: PredictionDbRow): StoredPrediction {
  return {
    id: row.id,
    targetDate: row.target_date,
    breadCategoryId: row.bread_category_id,
    breadCategoryName: row.bread_categories.name,
    predictedUnitsSold: row.predicted_units_sold,
    predictionMode: row.prediction_mode,
    confidence: row.confidence === null ? null : Number(row.confidence),
    modelVersionId: row.model_version_id,
    weatherRecordId: row.weather_record_id,
    contextSnapshot: row.context_snapshot,
    createdAt: row.created_at,
  };
}

export class PredictionRepo {
  async getBakeryTimezone(): Promise<string> {
    const { data, error } = await supabaseAdmin.from("bakery_settings")
      .select("timezone").eq("singleton_guard", true).single();
    if (error || !data || typeof data.timezone !== "string") {
      throw new AppError(409, "PREDICTION_CONFIG_INCOMPLETE",
        "Bakery timezone is not configured.");
    }
    return data.timezone;
  }

  async listActiveCategories(): Promise<ActiveBreadCategory[]> {
    const { data, error } = await supabaseAdmin.from("bread_categories")
      .select("id, name, display_order").eq("is_active", true)
      .order("display_order", { ascending: true });
    if (error || !data) throw new Error("Unable to load active bread categories.");
    return data.map((row) => ({ id: row.id, name: row.name,
      displayOrder: row.display_order }));
  }

  async listCategoryCreations(ids: string[]) {
    if (ids.length === 0) return [];
    const { data, error } = await supabaseAdmin.from("system_logs")
      .select("entity_id, created_at").eq("entity_type", "bread_categories")
      .eq("outcome", "SUCCESS")
      .in("event_type", ["CREATE_CATEGORY", "CREATE_REVIEWED_AI_BREAD"])
      .in("entity_id", ids);
    if (error || !data) throw new Error("Unable to verify category creation.");
    return data;
  }

  async listActiveModels(): Promise<PredictionModelReference[]> {
    const { data, error } = await supabaseAdmin.from("ml_model_versions")
      .select("id, bread_category_id, model_type, lifecycle_status, artifact_key, feature_version, target_definition")
      .eq("lifecycle_status", "ACTIVE");
    if (error || !data) throw new Error("Unable to load active models.");
    return data.map((row) => ({ id: row.id,
      breadCategoryId: row.bread_category_id, modelType: row.model_type,
      lifecycleStatus: row.lifecycle_status, artifactKey: row.artifact_key,
      featureVersion: row.feature_version, targetDefinition: row.target_definition }));
  }

  async listCompletedPosDates(from: string, through: string): Promise<string[]> {
    // POS writes daily_results for the entire run in one transaction.
    const dates = new Set<string>();
    const pageSize = 500;
    for (let offset = 0; ; offset += pageSize) {
      const { data, error } = await supabaseAdmin.from("daily_results")
        .select("result_date").gte("result_date", from).lte("result_date", through)
        .order("id").range(offset, offset + pageSize - 1);
      if (error || !data) throw new Error("Unable to check POS completion.");
      for (const row of data) dates.add(row.result_date);
      if (data.length < pageSize) return [...dates];
    }
  }

  async listObservedSimulationWeather(dates: string[]) {
    const { data, error } = await supabaseAdmin.from("daily_results")
      .select("result_date, simulation_snapshot")
      .eq("simulation_method", "INDEPENDENT_CURRENT_WEATHER_V3")
      .in("result_date", dates);
    if (error || !data) return [];
    return data;
  }

  async listPreviewProduction(historyStart: string, today: string, starts: string, ends: string) {
    const confirmed: PreviewProductionRow[] = [];
    const recent: PreviewProductionRow[] = [];
    const pageSize = 500;
    for (let offset = 0; ; offset += pageSize) {
      const last = offset + pageSize - 1;
      const [plans, actual] = await Promise.all([
        supabaseAdmin.from("production_decisions")
          .select("bread_category_id,target_date,final_selected_qty")
          .gte("target_date", starts).lte("target_date", ends)
          .order("id").range(offset, last),
        supabaseAdmin.from("daily_production")
          .select("bread_category_id,production_date,actual_produced")
          .gte("production_date", historyStart).lte("production_date", today)
          .order("production_date").order("id").range(offset, last),
      ]);
      if (plans.error || actual.error || !plans.data || !actual.data) {
        throw new Error("Unable to load forecast production estimates.");
      }
      confirmed.push(...plans.data.map(row => ({
        categoryId: row.bread_category_id, date: row.target_date, units: row.final_selected_qty,
      })));
      recent.push(...actual.data.map(row => ({
        categoryId: row.bread_category_id, date: row.production_date, units: row.actual_produced,
      })));
      if (plans.data.length < pageSize && actual.data.length < pageSize) {
        return { confirmed, recent };
      }
    }
  }

  async getContextData(targetDate: string): Promise<PredictionContextData> {
    const [context] = await this.getPreviewContextData([targetDate]);
    return context!;
  }

  async getPreviewContextData(dates: string[]): Promise<PredictionContextData[]> {
    const [settings, weather, events] = await Promise.all([
      supabaseAdmin.from("system_settings")
        .select("setting_key, setting_value")
        .in("setting_key", ["prediction.low_confidence_threshold",
          "prediction.context_rules"]),
      supabaseAdmin.from("weather_records")
        .select("id, weather_date, condition").in("weather_date", dates),
      supabaseAdmin.from("calendar_events")
        .select("id, event_date, event_type").in("event_date", dates)
        .eq("is_current", true)
        .order("id", { ascending: true }),
    ]);
    if (settings.error || weather.error || events.error ||
        !settings.data || !weather.data || !events.data) {
      throw new Error("Unable to load prediction context.");
    }
    const byKey = new Map(settings.data.map((row) =>
      [row.setting_key, row.setting_value]));
    const weatherByDate = new Map(weather.data.map(row => [row.weather_date, {
      id: row.id, condition: row.condition as WeatherCondition,
    }]));
    const eventsByDate = new Map<string, PredictionContextData["calendarEvents"]>();
    for (const row of events.data) {
      const daily = eventsByDate.get(row.event_date) ?? [];
      daily.push({ id: row.id, eventType: row.event_type as CalendarEventType });
      eventsByDate.set(row.event_date, daily);
    }
    return dates.map(date => ({
      confidenceThreshold: byKey.get("prediction.low_confidence_threshold"),
      rules: byKey.get("prediction.context_rules"),
      weather: weatherByDate.get(date) ?? null,
      calendarEvents: eventsByDate.get(date) ?? [],
    }));
  }

  async hasPredictionForDate(targetDate: string): Promise<boolean> {
    const { data, error } = await supabaseAdmin.from("daily_predictions")
      .select("id").eq("target_date", targetDate).limit(1);
    if (error || !data) throw new Error("Unable to check stored predictions.");
    return data.length > 0;
  }

  async saveBatch(actorUserId: string, targetDate: string,
    items: PredictionToSave[]): Promise<Array<{ id: string; breadCategoryId: string }>> {
    const { data, error } = await supabaseAdmin.rpc(
      "save_daily_predictions_batch_with_audit", {
        p_actor_user_id: actorUserId,
        p_target_date: targetDate,
        p_predictions: items.map((item) => ({
          breadCategoryId: item.breadCategoryId,
          predictedUnitsSold: item.result.predictedUnitsSold,
          predictionMode: item.result.predictionMode,
          confidence: item.result.confidence,
          modelVersionId: item.result.modelVersionId,
          weatherRecordId: item.weatherRecordId,
          calendarEventIds: item.calendarEventIds,
          contextSnapshot: item.contextSnapshot,
        })),
      },
    );
    if (error || !Array.isArray(data)) {
      if (error?.code === "42501") {
        throw new AppError(403, "FORBIDDEN", "Bakery Manager permission is required.");
      }
      if (error?.code === "P0001" || error?.code === "23505") {
        throw new AppError(409, "PREDICTION_ALREADY_EXISTS",
          "Predictions for this date already exist.");
      }
      if (error?.code === "22023") {
        throw new AppError(409, "PREDICTION_STATE_CHANGED",
          "Prediction inputs changed; refresh and try again.");
      }
      if (error?.code === "PGRST202" || error?.code === "42703") {
        throw new AppError(503, "PREDICTION_SCHEMA_NOT_READY",
          "The prediction persistence migration is not available.");
      }
      throw new Error("Unable to save the predictions.");
    }
    if (data.length !== items.length) {
      throw new Error("Prediction persistence returned an incomplete result.");
    }
    const ids = new Set(items.map((item) => item.breadCategoryId));
    const result = data as Array<{ id: string; bread_category_id: string }>;
    if (result.some((row) => typeof row.id !== "string" ||
        !ids.delete(row.bread_category_id)) || ids.size) {
      throw new Error("Prediction persistence returned a mismatched category.");
    }
    return result.map((row) => ({ id: row.id,
      breadCategoryId: row.bread_category_id }));
  }

  async listByDate(targetDate: string): Promise<StoredPrediction[]> {
    const { data, error } = await supabaseAdmin.from("daily_predictions")
      .select(`id, target_date, bread_category_id, predicted_units_sold,
        prediction_mode, confidence, model_version_id, weather_record_id,
        context_snapshot, created_at, bread_categories(name)`)
      .eq("target_date", targetDate).order("bread_category_id", { ascending: true });
    if (error?.code === "42703") {
      throw new AppError(503, "PREDICTION_SCHEMA_NOT_READY",
        "The prediction context migration is not available.");
    }
    if (error || !data) throw new Error("Unable to load stored predictions.");
    return (data as unknown as PredictionDbRow[]).map(mapPrediction);
  }
}
