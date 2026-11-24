import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { resolve, sep } from "node:path";
import { supabaseAdmin } from "../config/supabase.js";

type Row = Record<string, any>;

async function all(table: string, columns: string): Promise<Row[]> {
  const rows: Row[] = [];
  for (let offset = 0; ; offset += 500) {
    const { data, error } = await supabaseAdmin.from(table).select(columns)
      .range(offset, offset + 499);
    if (error || !data) throw new Error(`Cannot read ${table}: ${error?.message}`);
    rows.push(...data);
    if (data.length < 500) return rows;
  }
}

function unique(rows: Row[], key: (row: Row) => string, label: string): void {
  const seen = new Set<string>();
  for (const row of rows) {
    const value = key(row);
    if (seen.has(value)) throw new Error(`Duplicate ${label}: ${value}`);
    seen.add(value);
  }
}

async function main(): Promise<void> {
  const [models, evaluations, predictions, decisions, production, results,
    sales, batches] = await Promise.all([
    all("ml_model_versions", "id,bread_category_id,version,model_type,lifecycle_status,artifact_key,artifact_sha256,training_end"),
    all("model_evaluations", "id,model_version_id,holdout_start,holdout_end,holdout_fingerprint"),
    all("daily_predictions", "id,bread_category_id,target_date,model_version_id"),
    all("production_decisions", "id,prediction_id,bread_category_id,target_date"),
    all("daily_production", "id,production_decision_id,bread_category_id,production_date"),
    all("daily_results", "id,prediction_id,daily_production_id,bread_category_id,result_date,units_sold,simulation_method,simulation_snapshot"),
    all("daily_sales_records", "id,source_daily_result_id,bread_category_id,sales_date,units_sold,data_origin,is_validated"),
    all("inventory_batches", "id,source,direct_receipt_key"),
  ]);
  const byModel = new Map(models.map((row) => [row.id, row]));
  const byPrediction = new Map(predictions.map((row) => [row.id, row]));
  const byDecision = new Map(decisions.map((row) => [row.id, row]));
  const byProduction = new Map(production.map((row) => [row.id, row]));
  const byResult = new Map(results.map((row) => [row.id, row]));
  unique(models, (row) => `${row.bread_category_id}:${row.version}`, "model version");
  unique(predictions, (row) => `${row.bread_category_id}:${row.target_date}`, "prediction");
  unique(results, (row) => `${row.bread_category_id}:${row.result_date}`, "result");
  unique(sales.filter((row) => row.data_origin === "SIMULATION_GENERATED"),
    (row) => `${row.bread_category_id}:${row.sales_date}`, "simulation sale");
  for (const row of evaluations) {
    if (!byModel.has(row.model_version_id) ||
        row.holdout_start > row.holdout_end) throw new Error("Broken evaluation link.");
  }
  for (const row of predictions) {
    if (row.model_version_id && !byModel.has(row.model_version_id)) {
      throw new Error("Prediction references a missing model.");
    }
  }
  for (const row of decisions) {
    const prediction = byPrediction.get(row.prediction_id);
    if (!prediction || prediction.bread_category_id !== row.bread_category_id ||
        prediction.target_date !== row.target_date) {
      throw new Error("Broken prediction-to-decision link.");
    }
  }
  for (const row of production) {
    const decision = byDecision.get(row.production_decision_id);
    if (!decision || decision.bread_category_id !== row.bread_category_id ||
        decision.target_date !== row.production_date) {
      throw new Error("Broken decision-to-production link.");
    }
  }
  for (const row of results) {
    const prediction = byPrediction.get(row.prediction_id);
    const produced = byProduction.get(row.daily_production_id);
    if (!prediction || !produced ||
        prediction.bread_category_id !== row.bread_category_id ||
        produced.bread_category_id !== row.bread_category_id ||
        prediction.target_date !== row.result_date ||
        produced.production_date !== row.result_date) {
      throw new Error("Broken result relationship.");
    }
  }
  const simulations = sales.filter((row) => row.data_origin === "SIMULATION_GENERATED");
  for (const row of simulations) {
    const result = byResult.get(row.source_daily_result_id);
    if (!row.is_validated || !result ||
        result.bread_category_id !== row.bread_category_id ||
        result.result_date !== row.sales_date ||
        result.units_sold !== row.units_sold) {
      throw new Error("Broken completed-simulation sales link.");
    }
  }
  let artifactsVerified = 0;
  const root = resolve(process.cwd(), "..", "ml_service", "artifacts");
  for (const row of models) {
    if (!row.artifact_sha256) continue;
    const path = resolve(root, row.artifact_key);
    if (!path.startsWith(root + sep)) throw new Error("Model artifact leaves storage root.");
    const hash = createHash("sha256").update(await readFile(path)).digest("hex");
    if (hash !== row.artifact_sha256) throw new Error("Model artifact hash differs.");
    artifactsVerified++;
  }
  const historical = results.filter((row) =>
    row.simulation_method === "SYNTHETIC_HISTORICAL_REPLAY_V1");
  const dates = new Set(historical.map((row) => row.result_date));
  const replayBatches = batches.filter((row) =>
    String(row.source).startsWith("SYNTHETIC_REPLAY_DEMO:"));
  const counts = { models: models.length, evaluations: evaluations.length,
    predictions: predictions.length, decisions: decisions.length,
    production: production.length, results: results.length, sales: sales.length,
    simulationSales: simulations.length, historicalSimulationResults: historical.length,
    historicalSimulationDates: dates.size, inventoryBatches: batches.length,
    historicalDemoBatches: replayBatches.length, artifactsVerified };
  if (process.argv.includes("--post-migration")) {
    const migrated = await all("ml_model_versions",
      "id,model_origin,historical_source_reference,historical_planning_date,historical_selected_from_date,historical_selection_reason,historical_holdout_fingerprint,historical_holdout_metrics");
    const historicalModels = migrated.filter((row) =>
      row.model_origin === "HISTORICAL_SIMULATION");
    if (historicalModels.length !== 384 || historicalModels.some((row) =>
      !row.historical_source_reference || !row.historical_planning_date ||
      !row.historical_holdout_fingerprint || !row.historical_holdout_metrics ||
      !evaluations.some((score) => score.model_version_id === row.id &&
        score.holdout_fingerprint === row.historical_holdout_fingerprint))) {
      throw new Error("Historical model metadata or canonical evaluation is incomplete.");
    }
    const { error: legacyError } = await supabaseAdmin.from("synthetic_experiment_runs")
      .select("id").limit(1);
    if (!legacyError || !["PGRST205", "42P01"].includes(legacyError.code)) {
      throw new Error("Retired tables are still accessible or schema status is unclear.");
    }
    const audit = await supabaseAdmin.from("system_logs")
      .select("id").eq("event_type", "HISTORICAL_OPERATION_CONSOLIDATION")
      .limit(1);
    if (audit.error || !audit.data?.length) {
      throw new Error("Historical run and day metadata were not retained in audit logs.");
    }
    console.log(`Verified ${historicalModels.length} migrated historical models and retired tables.`);
  }
  const baselinePath = process.argv[2];
  if (baselinePath) {
    const baseline = JSON.parse(await readFile(baselinePath, "utf8")) as {
      counts: Record<string, number> };
    for (const [key, table] of Object.entries({
      models: "ml_model_versions", evaluations: "model_evaluations",
      predictions: "daily_predictions", decisions: "production_decisions",
      production: "daily_production", results: "daily_results",
      sales: "daily_sales_records", inventoryBatches: "inventory_batches",
    })) {
      if (counts[key as keyof typeof counts] !== baseline.counts[table]) {
        throw new Error(`Canonical ${table} count changed from backup.`);
      }
    }
  }
  console.log(JSON.stringify({ status: "PASS", counts }));
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
});
