import { supabaseAdmin } from "../config/supabase.js";
import { SyntheticExperimentReportService } from
  "../modules/experiments/synthetic-experiment-report.service.js";
import { REPLAY_ID } from "../modules/experiments/historical-replay.runner.js";

type Row = Record<string, any>;

async function all(table: string, fields: string): Promise<Row[]> {
  const rows: Row[] = [];
  for (let offset = 0; ; offset += 500) {
    const { data, error } = await supabaseAdmin.from(table).select(fields)
      .range(offset, offset + 499);
    if (error || !data) throw new Error(`Unable to verify ${table}: ${error?.code}`);
    rows.push(...data);
    if (data.length < 500) return rows;
  }
}

function requireState(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(`Replay verification failed: ${message}`);
}

async function main(): Promise<void> {
  const [report, predictions, decisions, production, results, sales,
    batches, movements, notifications, deliveries, models, profiles,
    categories, recipes, ingredients, baselines, scenarios, holidays,
    coverage, logs] = await Promise.all([
    new SyntheticExperimentReportService().get(),
    all("daily_predictions", "id,target_date,bread_category_id,model_version_id,context_snapshot"),
    all("production_decisions", "id,target_date,bread_category_id,synthetic_experiment_run_id"),
    all("daily_production", "id,production_date,bread_category_id"),
    all("daily_results", "id,result_date,bread_category_id,prediction_id,simulation_method,simulation_snapshot,estimated_demand,units_sold,lost_sales,produced,leftover"),
    all("daily_sales_records", "id,sales_date,bread_category_id,data_origin,source_daily_result_id,is_validated"),
    all("inventory_batches", "id,ingredient_id,source,direct_receipt_key,initial_quantity_grams,remaining_quantity_grams"),
    all("inventory_log", "id,batch_id,change_grams,reason"),
    all("notifications", "id"), all("notification_deliveries", "id"),
    all("synthetic_experiment_models", "model_version_id,run_id,bread_category_id,trained_on,training_end,activated_for_date,activation_reason"),
    all("user_profiles", "user_id"), all("bread_categories", "id"),
    all("recipes", "bread_category_id,ingredient_id"),
    all("ingredients", "id"), all("simulation_baselines", "bread_category_id"),
    all("simulation_scenarios", "singleton_guard"), all("calendar_events", "id"),
    all("kl_holiday_syncs", "holiday_year,state_code"),
    all("system_logs", "id"),
  ]);
  requireState(report?.status === "COMPLETED" && report.completedDays === 165,
    "all 165 chronological days must be complete");
  requireState(predictions.length === 1320 && decisions.length === 1320 &&
    production.length === 1320 && results.length === 1320,
    "one prediction, decision, production and result per category/day");
  const imported = sales.filter((row) => row.data_origin === "IMPORTED_HISTORICAL");
  const simulated = sales.filter((row) => row.data_origin === "SIMULATION_GENERATED");
  requireState(imported.length === 240 && simulated.length === 1320 &&
    sales.length === 1560 && sales.every((row) => row.is_validated),
    "May and replay sales origin/count");
  requireState(imported.every((row) => row.sales_date >= "2026-05-02" &&
    row.sales_date <= "2026-05-31") &&
    !sales.some((row) => row.sales_date === "2026-05-01"),
    "May dates remain exactly May 2-31");
  const unique = (rows: Row[], dateKey: string) => new Set(rows.map((row) =>
    `${row[dateKey]}:${row.bread_category_id}`)).size === rows.length;
  requireState(unique(predictions, "target_date") &&
    unique(decisions, "target_date") && unique(results, "result_date") &&
    unique(sales, "sales_date"), "duplicate category/day records");
  const byPrediction = new Map(predictions.map((row) => [row.id, row]));
  const byResult = new Map(results.map((row) => [row.id, row]));
  const byModel = new Map(models.map((row) => [row.model_version_id, row]));
  requireState(results.every((row) => row.simulation_method ===
    "SYNTHETIC_HISTORICAL_REPLAY_V1" &&
    row.simulation_snapshot?.syntheticExperiment?.runId === REPLAY_ID &&
    row.estimated_demand === row.units_sold + row.lost_sales &&
    row.leftover === row.produced - row.units_sold &&
    byPrediction.get(row.prediction_id)?.target_date === row.result_date),
  "saved simulation provenance and quantities");
  requireState(simulated.every((row) =>
    byResult.get(row.source_daily_result_id)?.result_date === row.sales_date),
  "simulation sales link to the exact result date");
  requireState(predictions.every((row) =>
    row.context_snapshot?.syntheticExperiment?.runId === REPLAY_ID &&
    (row.model_version_id === null || (
      byModel.get(row.model_version_id)?.run_id === REPLAY_ID &&
      byModel.get(row.model_version_id)!.training_end < row.target_date &&
      byModel.get(row.model_version_id)!.activated_for_date <= row.target_date))),
  "model activation occurs within the replay timeline");
  const demoBatches = batches.filter((row) => row.source ===
    `SYNTHETIC_REPLAY_DEMO:${REPLAY_ID}`);
  const receipts = movements.filter((row) => row.reason === "RESTOCK");
  const deductions = movements.filter((row) =>
    row.reason === "PRODUCTION_DEDUCTION");
  requireState(demoBatches.length === 2310 && batches.length === 2310 &&
    receipts.length === 2310 &&
    new Set(demoBatches.map((row) => row.direct_receipt_key)).size === 2310 &&
    demoBatches.every((row) => receipts.filter((movement) =>
      movement.batch_id === row.id).length === 1),
  "each dated demo batch has one recorded receipt");
  requireState(deductions.length > 0 && notifications.length === 0 &&
    deliveries.length === 0, "FEFO deductions and no historical push alerts");
  requireState(models.length === 384 && models.every((row) =>
    row.run_id === REPLAY_ID && row.training_end < row.trained_on),
  "24 weekly RF/LR candidate pairs per category");
  requireState(profiles.length >= 3 && categories.length === 8 &&
    recipes.length > 0 && ingredients.length === 14 &&
    baselines.length === 8 && scenarios.length === 1 &&
    holidays.length >= 18 && coverage.some((row) =>
      row.holiday_year === 2026 && row.state_code === "KUL") &&
    logs.length >= 115, "preserved setup, holidays and audit logs");
  console.log(JSON.stringify({ status: report.status, replayDays: report.completedDays,
    importedMayRows: imported.length, replaySalesRows: simulated.length,
    predictions: predictions.length, results: results.length,
    demoRestockBatches: demoBatches.length,
    receiptMovements: receipts.length,
    fefoDeductionMovements: deductions.length,
    experimentCandidates: models.length,
    activatedCandidates: report.activatedModels,
    higherMaeRejected: report.rejectedByMae,
    historicalPushNotifications: notifications.length,
    monthly: report.monthly }, null, 2));
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : "Verification failed.");
  process.exitCode = 1;
});
