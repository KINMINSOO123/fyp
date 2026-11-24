import { createHash } from "node:crypto";
import { mkdir, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { supabaseAdmin } from "../config/supabase.js";
import { REPLAY_ID } from "../modules/experiments/historical-replay.runner.js";

async function rows(table: string, columns: string): Promise<Record<string, any>[]> {
  const result: Record<string, any>[] = [];
  for (let offset = 0; ; offset += 500) {
    const { data, error } = await supabaseAdmin.from(table).select(columns)
      .range(offset, offset + 499);
    if (error || !data) throw new Error(`Unable to read ${table}: ${error?.code}`);
    result.push(...data);
    if (data.length < 500) return result;
  }
}

async function main(): Promise<void> {
const [runs, days, categories, sales, predictions, results] = await Promise.all([
  rows("synthetic_experiment_runs", "id,status,first_date,last_date,baseline_snapshot,scenario_snapshot,import_csv_sha256"),
  rows("synthetic_experiment_days", "run_id,replay_date"),
  rows("bread_categories", "id,name,display_order,is_active"),
  rows("daily_sales_records", "sales_date,bread_category_id,units_sold,data_origin,is_validated,source_daily_result_id"),
  rows("daily_predictions", "id,target_date,bread_category_id,context_snapshot"),
  rows("daily_results", "id,result_date,bread_category_id,prediction_id,estimated_demand,units_sold,lost_sales,simulation_method,simulation_snapshot"),
]);
const run = runs.find((row) => row.id === REPLAY_ID);
if (!run || run.status !== "COMPLETED" || days.filter((row) =>
  row.run_id === REPLAY_ID).length !== 165 || categories.filter((row) =>
  row.is_active).length !== 8 || sales.length !== 1560 ||
  predictions.length !== 1320 || results.length !== 1320) {
  throw new Error("The saved replay is incomplete or has changed.");
}
const byResult = new Map(results.map((row) => [row.id, row]));
const byPrediction = new Map(predictions.map((row) => [row.id, row]));
const may = sales.filter((row) => row.data_origin === "IMPORTED_HISTORICAL");
const replay = sales.filter((row) => row.data_origin === "SIMULATION_GENERATED");
if (may.length !== 240 || replay.length !== 1320 ||
    !sales.every((row) => row.is_validated) ||
    !may.every((row) => row.sales_date >= "2026-05-02" &&
      row.sales_date <= "2026-05-31") ||
    !results.every((row) => row.simulation_method ===
      "SYNTHETIC_HISTORICAL_REPLAY_V1" &&
      row.simulation_snapshot?.syntheticExperiment?.runId === REPLAY_ID)) {
  throw new Error("The source history or replay provenance is inconsistent.");
}
const observations = sales.map((sale) => {
  const result = sale.source_daily_result_id ?
    byResult.get(sale.source_daily_result_id) : null;
  const prediction = result ? byPrediction.get(result.prediction_id) : null;
  if (result && (!prediction || result.result_date !== sale.sales_date ||
      prediction.target_date !== sale.sales_date ||
      result.bread_category_id !== sale.bread_category_id ||
      prediction.bread_category_id !== sale.bread_category_id)) {
    throw new Error("Historical context link is inconsistent.");
  }
  const factors = prediction?.context_snapshot?.factors ?? null;
  if (factors !== null &&
      ["weekdayFactor", "monsoonFactor", "weatherFactor", "holidayFactor"]
        .some((key) => typeof factors[key] !== "number" ||
          !Number.isFinite(factors[key]) || factors[key] < 0)) {
    throw new Error("Historical factors are invalid.");
  }
  return { date: sale.sales_date, categoryId: sale.bread_category_id,
    unitsSold: sale.units_sold,
    simulatedDemand: result?.estimated_demand ?? null,
    contextFactors: factors, origin: sale.data_origin };
}).sort((a, b) => a.categoryId.localeCompare(b.categoryId) ||
  a.date.localeCompare(b.date));
const payload = { label: "SYNTHETIC_STOCKOUT_COMPARISON_SOURCE_V1",
  sourceReplayId: REPLAY_ID, firstDate: run.first_date,
  lastDate: run.last_date, mayCsvSha256: run.import_csv_sha256,
  baselineSnapshot: run.baseline_snapshot,
  scenarioSnapshot: run.scenario_snapshot,
  categories: categories.filter((row) => row.is_active).map((row) => ({
    id: row.id, name: row.name, displayOrder: row.display_order })),
  observations };
const body = JSON.stringify(payload);
const directory = resolve(process.cwd(), "../data/experiments");
await mkdir(directory, { recursive: true });
const output = resolve(directory, "stockout-comparison-source-v1.json");
await writeFile(output, body, { flag: "wx" });
console.log(JSON.stringify({ output,
  sha256: createHash("sha256").update(body).digest("hex"),
  observations: observations.length }));
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : "Export failed.");
  process.exitCode = 1;
});
