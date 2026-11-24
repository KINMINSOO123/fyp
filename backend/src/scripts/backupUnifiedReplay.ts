import { createHash } from "node:crypto";
import { cp, mkdir, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { supabaseAdmin } from "../config/supabase.js";

const tables = [
  "synthetic_experiment_runs", "synthetic_experiment_days",
  "synthetic_experiment_models", "ml_model_versions", "model_evaluations",
  "daily_predictions", "daily_results", "daily_sales_records",
  "production_decisions", "daily_production", "inventory_batches",
  "inventory_log", "inventory", "sales_transactions",
  "prediction_calendar_events", "feature_importance", "system_logs",
  "donations", "waste_records",
] as const;

async function all(table: string): Promise<unknown[]> {
  const rows: unknown[] = [];
  for (let offset = 0; ; offset += 500) {
    const result = await supabaseAdmin.from(table).select("*")
      .range(offset, offset + 499);
    if (result.error || !result.data) {
      throw new Error(`Backup read failed for ${table}: ${result.error?.code}`);
    }
    rows.push(...result.data);
    if (result.data.length < 500) return rows;
  }
}

async function main(): Promise<void> {
  const root = resolve(process.cwd(), "..", "backups");
  await mkdir(root, { recursive: true });
  const stamp = new Date().toISOString().replaceAll(":", "-");
  const destination = resolve(root, `unified-replay-${stamp}`);
  await mkdir(destination, { recursive: false });
  const counts: Record<string, number> = {};
  const hashes: Record<string, string> = {};
  for (const table of tables) {
    const rows = await all(table);
    counts[table] = rows.length;
    const content = JSON.stringify(rows, null, 2);
    hashes[table] = createHash("sha256").update(content).digest("hex");
    await writeFile(resolve(destination, `${table}.json`), content,
      { flag: "wx" });
  }
  const artifacts = resolve(process.cwd(), "..", "ml_service", "artifacts");
  await cp(artifacts, resolve(destination, "artifacts"), { recursive: true });
  await writeFile(resolve(destination, "manifest.json"),
    JSON.stringify({ createdAt: new Date().toISOString(), counts, hashes,
      source: "Supabase read-only snapshot plus local ML artifacts" }, null, 2),
    { flag: "wx" });
  console.log(`Backup created: ${destination}`);
  console.log(JSON.stringify(counts));
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
});
