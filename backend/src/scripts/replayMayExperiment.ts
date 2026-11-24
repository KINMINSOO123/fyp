import { createHash } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { readFile, unlink } from "node:fs/promises";
import { isAbsolute, relative, resolve } from "node:path";
import { supabaseAdmin } from "../config/supabase.js";
import { buildImportPlan, MAY_DATASET } from
  "../modules/sales-import/adapted-demo-import.js";
import { AdaptedDemoImportRepo } from
  "../modules/sales-import/adapted-demo-import.repo.js";
import { readMayDemoPackage } from
  "../modules/sales-import/may-demo-package.js";
import { HistoricalReplayRunner } from
  "../modules/experiments/historical-replay.runner.js";

const expectedManifest =
  "e732fa30f3d1aca137a9b0115ad06450030a21708b59df18840e8c8484ad2f26";
type BackupEntry = { status?: string; sha256?: string };
type Manifest = { tables: Record<string, BackupEntry>;
  modelArtifacts: Record<string, { sha256: string }> };
const resetTables = ["notification_deliveries", "notifications", "donations",
  "waste_records", "daily_sales_records", "sales_transactions",
  "daily_results", "daily_production", "inventory_log",
  "inventory_batches", "restock_request_items", "restock_requests",
  "production_decisions", "prediction_calendar_events",
  "daily_predictions", "model_evaluations", "feature_importance",
  "ml_model_versions", "weather_records", "inventory"] as const;

function hash(bytes: Buffer): string {
  return createHash("sha256").update(bytes).digest("hex");
}

async function verifyBackup(backupDir: string): Promise<Manifest> {
  const root = resolve(backupDir);
  const manifestBytes = await readFile(resolve(root, "manifest.json"));
  if (hash(manifestBytes) !== expectedManifest) {
    throw new Error("The reviewed backup manifest changed; reset blocked.");
  }
  const manifest = JSON.parse(manifestBytes.toString("utf8")) as Manifest;
  for (const [table, item] of Object.entries(manifest.tables)) {
    if (item.status !== "BACKED_UP") continue;
    if (hash(await readFile(resolve(root, `${table}.json`))) !== item.sha256) {
      throw new Error(`Backup checksum failed for ${table}.`);
    }
  }
  for (const [name, item] of Object.entries(manifest.modelArtifacts)) {
    const target = resolve(root, "model-artifacts", name);
    if (hash(await readFile(target)) !== item.sha256) {
      throw new Error(`Backup checksum failed for model artifact ${name}.`);
    }
  }
  console.log(`Verified backup: ${Object.keys(manifest.tables).length} table entries, ` +
    `${Object.keys(manifest.modelArtifacts).length} model artifacts.`);
  return manifest;
}

function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonical).join(",")}]`;
  if (value && typeof value === "object") {
    const object = value as Record<string, unknown>;
    return `{${Object.keys(object).sort().map((key) =>
      `${JSON.stringify(key)}:${canonical(object[key])}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

async function assertLiveResetMatchesBackup(backupDir: string): Promise<void> {
  const root = resolve(backupDir);
  for (const table of resetTables) {
    const saved = JSON.parse(await readFile(resolve(root, `${table}.json`),
      "utf8")) as Array<Record<string, unknown>>;
    const live: Array<Record<string, unknown>> = [];
    for (let offset = 0; ; offset += 500) {
      const { data, error } = await supabaseAdmin.from(table).select("*")
        .range(offset, offset + 499);
      if (error || !data) throw new Error(`Unable to verify live ${table}.`);
      live.push(...data);
      if (data.length < 500) break;
    }
    const keys = new Set(saved.flatMap((row) => Object.keys(row)));
    const project = (rows: Array<Record<string, unknown>>) => rows.map((row) =>
      canonical(Object.fromEntries([...keys].map((key) =>
        [key, row[key]])))).sort();
    if (!isDeepStrictEqual(project(saved), project(live))) {
      throw new Error(`Live ${table} changed since the reviewed backup; reset stopped.`);
    }
  }
  console.log("Live reset-scope rows match the verified backup.");
}

async function retireOriginalArtifacts(manifest: Manifest): Promise<void> {
  const root = resolve(process.cwd(), "../ml_service/artifacts");
  let retired = 0;
  for (const [name, item] of Object.entries(manifest.modelArtifacts)) {
    if (isAbsolute(name) || name.split(/[\\/]/).includes("..")) {
      throw new Error("Invalid backed-up artifact path.");
    }
    const source = resolve(root, name);
    const distance = relative(root, source);
    if (distance.startsWith("..") || isAbsolute(distance)) {
      throw new Error("Artifact path escaped its root.");
    }
    let bytes: Buffer;
    try { bytes = await readFile(source); }
    catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") continue;
      throw error;
    }
    if (hash(bytes) !== item.sha256) {
      throw new Error(`Current artifact ${name} changed; retirement blocked.`);
    }
    await unlink(source);
    retired++;
  }
  console.log(`Retired ${retired} old model artifacts after verified database reset.`);
}

async function prepare(backupDir: string, zipPath: string): Promise<void> {
  const manifest = await verifyBackup(backupDir);
  const csv = readMayDemoPackage(resolve(zipPath));
  const importRepo = new AdaptedDemoImportRepo();
  const [categories, bakeryDate] = await Promise.all([
    importRepo.loadCategories(), importRepo.getBakeryDate(),
  ]);
  const preview = buildImportPlan(csv, categories, [], bakeryDate, MAY_DATASET);
  if (!preview.canApply || preview.accepted.length !== 240) {
    throw new Error("The May ZIP did not pass the existing import validation workflow.");
  }
  const before = await importRepo.loadExistingSales();
  if (before.length === 248) {
    await assertLiveResetMatchesBackup(backupDir);
    const { data: reset, error } = await supabaseAdmin.rpc(
      "reset_prior_demo_experiment", { p_manifest_sha256: expectedManifest });
    if (error || !reset) {
      throw new Error(`Atomic reset failed: ${error?.code ?? "NO_RESULT"} ${error?.message ?? ""}`);
    }
    console.log(`Atomic reset: ${JSON.stringify(reset)}`);
  } else if (before.length !== 0 && before.length !== 240) {
    throw new Error("Unrecognized partial data state; prepare stopped without changes.");
  }
  const plan = buildImportPlan(csv, categories,
    await importRepo.loadExistingSales(), bakeryDate, MAY_DATASET);
  if (!plan.canApply || plan.accepted.length +
      plan.identicalExisting.length !== 240) {
    throw new Error("The May import or resumed state failed validation.");
  }
  await retireOriginalArtifacts(manifest);
  const inserted = plan.accepted.length ?
    await importRepo.insertAccepted(plan.accepted) : 0;
  if (inserted !== plan.accepted.length) {
    throw new Error("May import returned an incomplete count.");
  }
  console.log(`May import: ${inserted} inserted, ` +
    `${plan.identicalExisting.length} verified identical; no May 1 row.`);
  const runner = new HistoricalReplayRunner();
  await runner.load();
  await runner.createRun();
  console.log("Prepared the labelled synthetic experiment. Run --replay to continue.");
}

async function main(): Promise<void> {
  throw new Error("The fixed 2026 May replay/reset command is retired. It " +
    "uses obsolete experiment tables and a broad reset scope. Do not run it " +
    "against the consolidated operational database.");
  /* Retained only to document the previous command's behavior during migration.
  const [action, ...args] = process.argv.slice(2);
  if (action === "--prepare" && args.length === 2) {
    await prepare(args[0]!, args[1]!);
  } else if (action === "--replay" && args.length === 0) {
    const runner = new HistoricalReplayRunner();
    await runner.load();
    await runner.replay();
  } else {
    throw new Error("Usage: --prepare <verified-backup-dir> <May-zip> | --replay");
  }
  */
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : "Replay failed.");
  process.exitCode = 1;
});
