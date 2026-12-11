import { supabaseAdmin } from "../config/supabase.js";
import {
  analyzeHistoricalScope, boundedReplayRange, previewBoundedContinue, type HistoricalRows,
} from "../modules/experiments/historical-replay.preflight.js";

type DatabaseRow = Record<string, any>;

async function all(table: string): Promise<DatabaseRow[]> {
  const rows: DatabaseRow[] = [];
  const orderColumn: Record<string, string> = {
    bakery_settings: "singleton_guard", bread_categories: "id",
    simulation_baselines: "bread_category_id", daily_sales_records: "id",
    daily_predictions: "id", production_decisions: "id",
    daily_production: "id", daily_results: "id",
    inventory_log: "id", inventory_batches: "id",
    ml_model_versions: "id", donations: "id", waste_records: "id",
  };
  const key = orderColumn[table];
  if (!key) throw new Error(`Preview read order is undefined for ${table}.`);
  for (let offset = 0; ; offset += 500) {
    const { data, error } = await supabaseAdmin.from(table).select("*")
      .order(key).range(offset, offset + 499);
    if (error || !data) {
      throw new Error(`Cannot inspect ${table}: ${error?.message ?? "no data"}`);
    }
    rows.push(...data);
    if (data.length < 500) return rows;
  }
}

function yesterday(timezone: string): string {
  const parts = new Intl.DateTimeFormat("en-US", { timeZone: timezone,
    year: "numeric", month: "2-digit", day: "2-digit" })
    .formatToParts(new Date());
  const read = (type: string) => parts.find((part) => part.type === type)?.value;
  const today = `${read("year")}-${read("month")}-${read("day")}`;
  return new Date(Date.parse(`${today}T00:00:00Z`) - 86_400_000)
    .toISOString().slice(0, 10);
}

async function main(): Promise<void> {
  const args = process.argv.slice(2);
  const fullRerun = args.length === 1 && args[0] === "--full-rerun";
  const bounded = args.length === 4 && args[0] === "--from" && args[2] === "--through";
  if (args.length !== 0 && !fullRerun && !bounded) {
    throw new Error("Usage: node --env-file=.env " +
      "dist/scripts/previewHistoricalReplay.js " +
      "[--full-rerun | --from YYYY-MM-DD --through YYYY-MM-DD]");
  }
  const tables = ["bakery_settings", "bread_categories", "simulation_baselines",
    "daily_sales_records", "daily_predictions", "production_decisions",
    "daily_production", "daily_results", "inventory_log", "inventory_batches",
    "ml_model_versions", "donations", "waste_records"] as const;
  const values = await Promise.all(tables.map(all));
  const byName = Object.fromEntries(tables.map((name, index) =>
    [name, values[index]!])) as Record<typeof tables[number], DatabaseRow[]>;
  const bakery = byName.bakery_settings.find((row) =>
    row.singleton_guard === true);
  if (typeof bakery?.timezone !== "string") {
    throw new Error("Singleton bakery timezone is unavailable.");
  }
  const cutoff = yesterday(bakery.timezone);
  const rows: HistoricalRows = {
    categories: byName.bread_categories as HistoricalRows["categories"],
    baselines: byName.simulation_baselines as HistoricalRows["baselines"],
    sales: byName.daily_sales_records as HistoricalRows["sales"],
    predictions: byName.daily_predictions as HistoricalRows["predictions"],
    decisions: byName.production_decisions as HistoricalRows["decisions"],
    production: byName.daily_production as HistoricalRows["production"],
    results: byName.daily_results as HistoricalRows["results"],
    movements: byName.inventory_log as HistoricalRows["movements"],
    batches: byName.inventory_batches as HistoricalRows["batches"],
    models: byName.ml_model_versions as HistoricalRows["models"],
    donations: byName.donations as HistoricalRows["donations"],
    waste: byName.waste_records as HistoricalRows["waste"],
  };
  const preview = bounded
    ? previewBoundedContinue(rows, boundedReplayRange(args[1]!, args[3]!), cutoff)
    : analyzeHistoricalScope(rows, cutoff, fullRerun);
  console.log(JSON.stringify({ bakeryTimezone: bakery.timezone,
    ...preview,
    executionAvailable: true,
    note: "Read-only preflight. Counts are not a transaction-consistent backup. " +
      "Run the verified-backup CLI separately; the database repeats safety checks." }, null, 2));
  if (args[0] === "--full-rerun" ? !preview.canFullRerun :
      !preview.canContinue) process.exitCode = 2;
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : "Preview failed.");
  process.exitCode = 1;
});
