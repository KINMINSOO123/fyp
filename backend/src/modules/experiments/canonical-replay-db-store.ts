import { supabaseAdmin } from "../../config/supabase.js";
import type { ReplayDayCounts, ReplayDayStore } from
  "./canonical-replay-daily-writer.js";

type Row = Record<string, any>;
type PredictionPayload = Record<string, unknown>;

async function rows(table: string, column: string, date: string,
  fields: string): Promise<Row[]> {
  const response = await supabaseAdmin.from(table).select(fields).eq(column, date);
  if (response.error || !response.data) {
    throw new Error(`Cannot inspect ${table} for ${date}: ${response.error?.message}`);
  }
  return response.data as Row[];
}

export interface ReplayDayInputs {
  actorUserId: string;
  predictionPayload(date: string): Promise<PredictionPayload[]>;
  ensureStock(date: string, runKey: string): Promise<void>;
  forecastCondition(date: string): string;
  simulationCondition(date: string): string;
}

export class CanonicalReplayDbStore implements ReplayDayStore {
  constructor(private readonly input: ReplayDayInputs) {}

  async counts(date: string, runKey: string): Promise<ReplayDayCounts> {
    const [predictions, decisions, production, results, sales] =
      await Promise.all([
        rows("daily_predictions", "target_date", date,
          "id,context_snapshot"),
        rows("production_decisions", "target_date", date,
          "id,prediction_id"),
        rows("daily_production", "production_date", date,
          "id,production_decision_id"),
        rows("daily_results", "result_date", date,
          "id,prediction_id,simulation_snapshot"),
        rows("daily_sales_records", "sales_date", date,
          "id,data_origin,source_daily_result_id"),
      ]);
    // Continue mode accepts complete canonical days from earlier invocations.
    // A partial day still fails closed, regardless of its original run marker.
    const predictionIds = new Set(predictions.map((item) => item.id));
    const decisionIds = new Set(decisions.filter((item) =>
      predictionIds.has(item.prediction_id)).map((item) => item.id));
    const resultIds = new Set(results.filter((item) =>
      predictionIds.has(item.prediction_id)).map((item) => item.id));
    const selected = {
      predictions: predictionIds.size,
      decisions: decisionIds.size,
      production: production.filter((item) =>
        decisionIds.has(item.production_decision_id)).length,
      results: resultIds.size,
      sales: sales.filter((item) => item.data_origin ===
        "SIMULATION_GENERATED" && resultIds.has(item.source_daily_result_id)).length,
    };
    if (decisions.length !== selected.decisions ||
        production.length !== selected.production ||
        results.length !== selected.results) {
      throw new Error(`${date} contains broken canonical links; inspect the date.`);
    }
    return selected;
  }

  async savePredictions(date: string, runKey: string): Promise<void> {
    const payload = await this.input.predictionPayload(date);
    const response = await supabaseAdmin.rpc("save_canonical_replay_predictions", {
      p_actor_user_id: this.input.actorUserId,
      p_run_key: runKey, p_replay_date: date, p_predictions: payload,
    });
    if (response.error) throw new Error(`Prediction save failed: ${response.error.message}`);
  }

  async receiveNeededStock(date: string, runKey: string): Promise<void> {
    await this.input.ensureStock(date, runKey);
  }

  async confirmPlan(date: string, runKey: string): Promise<void> {
    const response = await supabaseAdmin.rpc("confirm_canonical_replay_plan", {
      p_actor_user_id: this.input.actorUserId,
      p_run_key: runKey, p_replay_date: date,
    });
    if (response.error) throw new Error(`Plan confirmation failed: ${response.error.message}`);
  }

  async completeDay(date: string, runKey: string): Promise<void> {
    const response = await supabaseAdmin.rpc("complete_canonical_replay_day", {
      p_actor_user_id: this.input.actorUserId,
      p_run_key: runKey, p_date: date,
      p_forecast_condition: this.input.forecastCondition(date),
      p_simulation_condition: this.input.simulationCondition(date),
    });
    if (response.error) throw new Error(`Atomic POS failed: ${response.error.message}`);
  }
}
