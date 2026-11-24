import { resolve } from "node:path";
import { supabaseAdmin } from "../config/supabase.js";
import { buildImportPlan, MAY_DATASET } from
  "../modules/sales-import/adapted-demo-import.js";
import { AdaptedDemoImportRepo } from
  "../modules/sales-import/adapted-demo-import.repo.js";
import { readMayDemoPackage } from
  "../modules/sales-import/may-demo-package.js";

async function main(): Promise<void> {
  const args = process.argv.slice(2);
  if (args.length !== 2 || !["--dry-run", "--apply"].includes(args[1]!) ||
      args[0]!.startsWith("--")) {
    throw new Error("Usage: importMaySales <May-package.zip> --dry-run|--apply");
  }
  const apply = args[1] === "--apply";
  const csv = readMayDemoPackage(resolve(args[0]!));
  const repo = new AdaptedDemoImportRepo();
  const [categories, existing, bakeryDate, baselines] = await Promise.all([
    repo.loadCategories(), repo.loadExistingSales(), repo.getBakeryDate(),
    supabaseAdmin.from("simulation_baselines")
      .select("bread_category_id, base_demand, baseline_source"),
  ]);
  if (baselines.error || !baselines.data) {
    throw new Error("Unable to inspect preserved simulation baselines.");
  }
  const plan = buildImportPlan(csv, categories, existing, bakeryDate, MAY_DATASET);
  const baselineByCategory = new Map(baselines.data.map((row) =>
    [row.bread_category_id, { value: Number(row.base_demand),
      source: row.baseline_source }]));
  console.log(`Mode: ${apply ? "APPLY" : "DRY RUN"}; May CSV SHA-256: ${MAY_DATASET.csvSha256}`);
  console.log(`Adapted synthetic demonstration data; original provenance columns are unchanged.`);
  console.table(plan.categories.map((item) => {
    const mean = plan.accepted.filter((row) => row.bread_category_id === item.id)
      .reduce((sum, row) => sum + row.units_sold, 0) / (item.accepted || 1);
    const baseline = item.id ? baselineByCategory.get(item.id) : undefined;
    return { category: item.name, id: item.id, rows: item.packageRows,
      accepted: item.accepted, alreadyImported: item.identicalExisting,
      rejected: item.rejected, conflicts: item.conflicts,
      from: item.firstDate, through: item.lastDate,
      eligibleAfter: item.eligibleDatesAfter,
      mayMean: item.accepted ? Number(mean.toFixed(2)) : null,
      simulationBaseline: baseline?.value ?? null,
      baselineDifferencePct: item.accepted && baseline && mean > 0
        ? Number((((baseline.value - mean) / mean) * 100).toFixed(1)) : null,
    };
  }));
  console.log(JSON.stringify({ accepted: plan.accepted.length,
    alreadyImported: plan.identicalExisting.length, rejected: plan.rejected,
    conflicts: plan.conflicts, earlierDemoRows: plan.previousDemoRows.length,
    issues: plan.issues, permitted: plan.canApply }, null, 2));
  if (!apply) return;
  if (!plan.canApply) throw new Error("May import blocked by validation or existing data.");
  console.log(`Inserted ${await repo.insertAccepted(plan.accepted)} validated May records.`);
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : "May import failed.");
  process.exitCode = 1;
});
