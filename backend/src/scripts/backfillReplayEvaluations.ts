import { readFile } from "node:fs/promises";
import { resolve, sep } from "node:path";
import { supabaseAdmin } from "../config/supabase.js";

type Row = Record<string, unknown> & { id: string; model_version_id: string;
  holdout_fingerprint: string };
type Model = { id: string; model_type: string; artifact_key: string;
  artifact_sha256: string; training_start: string; training_end: string;
  holdout_start: string; training_fingerprint: string; feature_version: number };

function chunks<T>(items: T[], size: number): T[][] {
  const result: T[][] = [];
  for (let i = 0; i < items.length; i += size) result.push(items.slice(i, i + size));
  return result;
}

async function main(): Promise<void> {
  const index = process.argv.indexOf("--backup");
  const backup = index >= 0 ? process.argv[index + 1] : undefined;
  const apply = process.argv.includes("--apply");
  const backupRoot = resolve("../backups");
  if (!backup || !resolve(backup).startsWith(`${backupRoot}${sep}`)) {
    throw new Error("Pass --backup with a workspace backup directory.");
  }
  const read = async <T>(name: string): Promise<T> =>
    JSON.parse(await readFile(resolve(backup, name), "utf8")) as T;
  const rows = await read<Row[]>("verified_replay_evaluations.json");
  const savedModels = await read<Model[]>("ml_model_versions.json");
  const replayModels = await read<Array<{ model_version_id: string;
    run_id: string; holdout_metrics: { holdoutFingerprint: string } | null }>>(
      "synthetic_experiment_models.json");
  const runs = await read<Array<{ id: string; run_key: string; status: string }>>(
    "synthetic_experiment_runs.json");
  const run = runs.find((item) =>
    item.run_key === "may-2026-synthetic-replay-v1");
  if (!run || run.status !== "COMPLETED" || rows.length !== 568 ||
      new Set(rows.map((row) => row.id)).size !== rows.length) {
    throw new Error("The verified backfill or completed backup is incomplete.");
  }
  const liveRun = await supabaseAdmin.from("synthetic_experiment_runs")
    .select("id,status").eq("run_key", run.run_key).single();
  if (liveRun.error || liveRun.data?.id !== run.id ||
      liveRun.data.status !== "COMPLETED") {
    throw new Error("The designated live replay differs from the backup.");
  }
  const backupModels = new Map(savedModels.map((item) => [item.id, item]));
  const replayIds = [...new Set(replayModels.filter((item) =>
    item.run_id === run.id).map((item) => item.model_version_id))];
  if (replayIds.length !== 384) {
    throw new Error("The backed-up replay model count changed.");
  }
  for (const batch of chunks(replayIds, 100)) {
    const [models, experiment] = await Promise.all([
      supabaseAdmin.from("ml_model_versions")
        .select("id,model_type,artifact_key,artifact_sha256,training_start,training_end,holdout_start,training_fingerprint,feature_version")
        .in("id", batch),
      supabaseAdmin.from("synthetic_experiment_models")
        .select("model_version_id,run_id,holdout_metrics").in("model_version_id", batch),
    ]);
    if (models.error || experiment.error || models.data?.length !== batch.length ||
        experiment.data?.length !== batch.length) {
      throw new Error("Live replay model metadata is incomplete.");
    }
    for (const live of models.data) {
      const saved = backupModels.get(live.id);
      if (!saved || Object.keys(live).some((key) =>
        String(live[key as keyof typeof live]) !==
          String(saved[key as keyof Model]))) {
        throw new Error(`Live model metadata changed: ${live.id}`);
      }
    }
    for (const live of experiment.data) {
      const saved = replayModels.find((item) =>
        item.model_version_id === live.model_version_id);
      if (!saved || live.run_id !== run.id ||
          live.holdout_metrics?.holdoutFingerprint !==
            saved.holdout_metrics?.holdoutFingerprint) {
        throw new Error(`Live replay evaluation changed: ${live.model_version_id}`);
      }
    }
  }
  const existing = new Set<string>();
  const sameNumeric = (live: unknown, saved: unknown) =>
    live === null || saved === null
      ? live === saved
      : Math.abs(Number(live) - Number(saved)) <= 0.0001;
  for (const batch of chunks(rows, 100)) {
    const current = await supabaseAdmin.from("model_evaluations")
      .select("id,model_version_id,holdout_fingerprint,mae,rmse,mape,r_squared,sample_count,mape_sample_count")
      .in("id", batch.map((row) => row.id));
    if (current.error || !current.data) {
      throw new Error("Unable to inspect canonical evaluations.");
    }
    for (const live of current.data) {
      const saved = batch.find((row) => row.id === live.id);
      if (!saved || live.model_version_id !== saved.model_version_id ||
          live.holdout_fingerprint !== saved.holdout_fingerprint ||
          ["mae", "rmse", "mape", "r_squared"].some((key) =>
            !sameNumeric(live[key as keyof typeof live], saved[key])) ||
          live.sample_count !== saved.sample_count ||
          live.mape_sample_count !== saved.mape_sample_count) {
        throw new Error(`Existing canonical evaluation conflicts: ${live.id}`);
      }
      existing.add(live.id);
    }
  }
  const pending = rows.filter((row) => !existing.has(row.id));
  console.log(`Verified canonical replay evaluations: ${rows.length}; ` +
    `already present: ${existing.size}; pending: ${pending.length}.`);
  if (!apply) return;
  for (const batch of chunks(pending, 25)) {
    const inserted = await supabaseAdmin.from("model_evaluations")
      .insert(batch).select("id");
    if (inserted.error || inserted.data?.length !== batch.length) {
      throw new Error("Canonical evaluation insert failed; rerun safely after inspection: " +
        (inserted.error?.message ?? "incomplete response"));
    }
  }
  console.log(`Inserted ${pending.length} canonical replay evaluations.`);
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
});
