import { supabaseAdmin } from "../../config/supabase.js";
import { monthlyReplayMetrics } from "./synthetic-replay.core.js";
import type { ReplayMetricRow } from "./synthetic-replay.core.js";

type Row = Record<string, any>;

async function pageAll(table: string, fields: string): Promise<Row[]> {
  const rows: Row[] = [];
  for (let offset = 0; ; offset += 500) {
    const { data, error } = await supabaseAdmin.from(table).select(fields)
      .range(offset, offset + 499);
    if (error || !data) throw new Error(`Unable to load experiment ${table}.`);
    rows.push(...data);
    if (data.length < 500) return rows;
  }
}

export class SyntheticExperimentReportService {
  async get() {
    const { data: run, error } = await supabaseAdmin
      .from("synthetic_experiment_runs").select("*")
      .eq("run_key", "may-2026-synthetic-replay-v1").maybeSingle();
    if (error) throw new Error("The experiment reporting schema is unavailable.");
    if (!run) return null;
    const [days, models, results, predictions, sales, batches] =
      await Promise.all([
        pageAll("synthetic_experiment_days", "run_id,replay_date"),
        pageAll("synthetic_experiment_models",
          "run_id,bread_category_id,trained_on,model_type,holdout_metrics,comparable_active_mae,activated_for_date,activation_reason"),
        pageAll("daily_results",
          "result_date,bread_category_id,prediction_id,predicted_units_sold,estimated_demand,units_sold,lost_sales,simulation_method,simulation_snapshot"),
        pageAll("daily_predictions", "id,context_snapshot"),
        pageAll("daily_sales_records", "data_origin,sales_date"),
        pageAll("inventory_batches", "source"),
      ]);
    const byPrediction = new Map(predictions.map((row) => [row.id, row]));
    const experimentResults = results.filter((row) =>
      row.simulation_method === "SYNTHETIC_HISTORICAL_REPLAY_V1" &&
      row.simulation_snapshot?.syntheticExperiment?.runId === run.id);
    const metricRows: ReplayMetricRow[] = experimentResults.map((row) => {
      const prediction = byPrediction.get(row.prediction_id);
      const baseline = prediction?.context_snapshot?.historicalMeanBaseline;
      if (!Number.isSafeInteger(baseline) || baseline < 0) {
        throw new Error("An experiment historical-mean snapshot is missing.");
      }
      return { date: row.result_date, breadCategoryId: row.bread_category_id,
        predictedUnitsSold: row.predicted_units_sold,
        simulatedDemand: row.estimated_demand, unitsSold: row.units_sold,
        lostSales: row.lost_sales, historicalMeanBaseline: baseline };
    });
    const experimentModels = models.filter((row) => row.run_id === run.id);
    return { id: run.id,
      label: "SYNTHETIC SIMULATION EXPERIMENT — not real bakery sales or real-world accuracy",
      status: run.status, firstDate: run.first_date, lastDate: run.last_date,
      completedDays: days.filter((row) => row.run_id === run.id).length,
      expectedDays: 165,
      importedMayRows: sales.filter((row) => row.data_origin ===
        "IMPORTED_HISTORICAL" && row.sales_date >= "2026-05-02" &&
        row.sales_date <= "2026-05-31").length,
      demoRestockBatches: batches.filter((row) => row.source ===
        `SYNTHETIC_REPLAY_DEMO:${run.id}`).length,
      candidateModels: experimentModels.length,
      activatedModels: experimentModels.filter((row) =>
        row.activated_for_date !== null).length,
      rejectedByMae: experimentModels.filter((row) =>
        row.activation_reason === "HIGHER_MAE_RETAINED_PRIOR_MODEL").length,
      monthly: monthlyReplayMetrics(metricRows),
      weeklyTraining: experimentModels.filter((row) =>
        row.model_type === "RANDOM_FOREST").map((row) => ({
          date: row.trained_on, breadCategoryId: row.bread_category_id,
          candidateMae: row.holdout_metrics?.mae ?? null,
          candidateRmse: row.holdout_metrics?.rmse ?? null,
          comparableActiveMae: row.comparable_active_mae,
          evaluationLabel: row.holdout_metrics?.evaluationLabel ?? null,
          activated: row.activated_for_date !== null,
          decision: row.activation_reason,
        })).sort((a, b) => a.date.localeCompare(b.date) ||
          a.breadCategoryId.localeCompare(b.breadCategoryId)),
    };
  }
}
