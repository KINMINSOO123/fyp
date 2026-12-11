import { isCalendarDate } from "../prediction/history-selection.service.js";
import { replayDates } from "./synthetic-replay.core.js";

export const HISTORICAL_FIRST_DATE = "2026-06-01";
export type BoundedReplayRange = { from: string; through: string };

export function boundedReplayRange(from: string, through: string): BoundedReplayRange {
  if (!isCalendarDate(from) || !isCalendarDate(through) ||
      from <= HISTORICAL_FIRST_DATE || through < from) {
    throw new Error("Bounded continue requires --from after 2026-06-01 and --through on or after --from.");
  }
  return { from, through };
}

export function previewBoundedContinue(rows: HistoricalRows, range: BoundedReplayRange,
  bakeryYesterday: string) {
  const { from, through } = range;
  if (through > bakeryYesterday) throw new Error("Replay range must end before the current bakery date.");
  const inRange = (date: string) => date >= from && date <= through;
  const conflicts: string[] = [];
  if (rows.categories.some(category => category.is_active &&
      !isCalendarDate(category.historical_first_eligible_date ?? ""))) {
    conflicts.push("An active category has no valid historical eligibility date.");
  }
  if (rows.results.some(row => row.result_date >= from) ||
      rows.production.some(row => row.production_date >= from) ||
      rows.movements.some(row => row.effective_date >= from && row.reason !== "RESTOCK") ||
      rows.predictions.some(row => inRange(row.target_date)) ||
      rows.decisions.some(row => inRange(row.target_date)) ||
      rows.sales.some(row => inRange(row.sales_date))) {
    conflicts.push("Bounded continue requires empty dates after completed operations and stock usage.");
  }
  const missingBaselines = rows.categories.filter(category => category.is_active &&
    category.historical_first_eligible_date! <= through &&
    !rows.baselines.some(baseline => baseline.bread_category_id === category.id))
    .map(category => category.name);
  if (missingBaselines.length) {
    conflicts.push(`Missing stored simulation baseline: ${missingBaselines.join(", ")}.`);
  }
  return { firstDate: from, lastDate: through, requestedDates: replayDates(from, through),
    conflicts, canContinue: conflicts.length === 0, canFullRerun: false };
}
export const HISTORICAL_METHODS = new Set([
  "SYNTHETIC_HISTORICAL_REPLAY_V1",
  "HISTORICAL_REPLAY_DEMAND_V2",
]);

export interface HistoricalRows {
  categories: Array<{ id: string; name: string; is_active: boolean;
    historical_first_eligible_date?: string | null }>;
  baselines: Array<{ bread_category_id: string }>;
  sales: Array<{ bread_category_id: string; sales_date: string;
    data_origin: string; is_validated: boolean;
    source_daily_result_id?: string | null }>;
  predictions: Array<{ id: string; target_date: string;
    model_version_id?: string | null;
    context_snapshot: Record<string, unknown> | null }>;
  decisions: Array<{ id: string; target_date: string;
    prediction_id: string }>;
  production: Array<{ id: string; production_date: string;
    production_decision_id: string }>;
  results: Array<{ id: string; result_date: string;
    prediction_id: string; simulation_method: string }>;
  movements: Array<{ id: string; batch_id: string;
    production_decision_id: string | null; effective_date: string;
    reason: string }>;
  batches: Array<{ id: string; received_date: string;
    source: string | null }>;
  models: Array<{ id: string; model_origin: string;
    historical_planning_date: string | null;
    training_start?: string; training_end?: string }>;
  donations: Array<{ id: string; daily_result_id: string }>;
  waste: Array<{ id: string; daily_result_id: string }>;
}

export interface HistoricalPreview {
  firstDate: string;
  lastDate: string;
  dateCount: number;
  completedDates: string[];
  missingDates: string[];
  counts: Record<string, number>;
  fullRerunCounts: Record<string, number>;
  missingBaselines: string[];
  startsTodayCategories: string[];
  conflicts: string[];
  fullRerunConflicts: string[];
  replacementScope: "FULL_RANGE" | "NONE";
  canContinue: boolean;
  canFullRerun: boolean;
}

function historicalPrediction(row: HistoricalRows["predictions"][number]): boolean {
  const marker = row.context_snapshot?.historicalReplay ??
    row.context_snapshot?.syntheticExperiment;
  return typeof marker === "object" && marker !== null &&
    !Array.isArray(marker) && (
      typeof (marker as Record<string, unknown>).runId === "string" ||
      typeof (marker as Record<string, unknown>).runKey === "string");
}

export function analyzeHistoricalScope(rows: HistoricalRows,
  lastDate: string, fullRerun = false): HistoricalPreview {
  if (!isCalendarDate(lastDate) || lastDate < HISTORICAL_FIRST_DATE) {
    throw new Error("Historical cutoff must be on or after 1 June 2026.");
  }
  if (rows.categories.some((category) =>
    typeof category.historical_first_eligible_date !== "string" ||
    !isCalendarDate(category.historical_first_eligible_date))) {
    throw new Error("Apply the historical category eligibility migration before preview.");
  }
  const inRange = (date: string) =>
    date >= HISTORICAL_FIRST_DATE && date <= lastDate;
  const dates = replayDates(HISTORICAL_FIRST_DATE, lastDate);
  const predictions = rows.predictions.filter((r) => inRange(r.target_date));
  const decisions = rows.decisions.filter((r) => inRange(r.target_date));
  const production = rows.production.filter((r) => inRange(r.production_date));
  const results = rows.results.filter((r) => inRange(r.result_date));
  const replayResults = results.filter((r) => HISTORICAL_METHODS.has(r.simulation_method));
  const replayPredictionIds = new Set(replayResults.map((r) => r.prediction_id));
  const replayPredictions = predictions.filter((r) =>
    historicalPrediction(r) || replayPredictionIds.has(r.id));
  const replayDecisionIds = new Set(decisions.filter((r) =>
    replayPredictionIds.has(r.prediction_id)).map((r) => r.id));
  const replayMovements = rows.movements.filter((r) =>
    r.production_decision_id !== null && replayDecisionIds.has(r.production_decision_id));
  const replayBatches = rows.batches.filter((r) =>
    r.source?.startsWith("SYNTHETIC_REPLAY_DEMO:") === true);
  const replayBatchIds = new Set(replayBatches.map((r) => r.id));
  const replayMovementIds = new Set(replayMovements.map((r) => r.id));
  const replayResultIds = new Set(replayResults.map((r) => r.id));
  const fullResultIds = new Set(results.map((r) => r.id));
  const fullDecisionIds = new Set(decisions.map((r) => r.id));
  const byDate = new Map<string, number>();
  for (const result of results) {
    byDate.set(result.result_date, (byDate.get(result.result_date) ?? 0) + 1);
  }
  const eligibleCount = (date: string) => rows.categories.filter((category) =>
    category.is_active && category.historical_first_eligible_date! <= date).length;
  const completedDates = dates.filter((date) => eligibleCount(date) > 0 &&
    byDate.get(date) === eligibleCount(date));
  const missingDates = dates.filter((date) => eligibleCount(date) > 0 &&
    byDate.get(date) !== eligibleCount(date));
  const missingBaselines = rows.categories.filter((category) =>
    category.is_active && !rows.baselines.some((base) =>
      base.bread_category_id === category.id)).map((category) => category.name);
  const startsTodayCategories = rows.categories.filter((category) =>
    category.is_active && category.historical_first_eligible_date ===
      "2026-11-19").map((category) => category.name);
  const knownHistoricalCategories = rows.categories.filter((category) =>
    rows.sales.some((sale) => sale.bread_category_id === category.id &&
      sale.sales_date < HISTORICAL_FIRST_DATE && sale.is_validated));
  const conflicts: string[] = [];
  const fullRerunConflicts: string[] = [];
  const outsideMovements = rows.movements.filter((r) =>
    replayBatchIds.has(r.batch_id) && !replayMovementIds.has(r.id) &&
    r.reason !== "RESTOCK");
  if (outsideMovements.length) {
    const message = `${outsideMovements.length} other inventory movements use ` +
      "historical replay batches.";
    conflicts.push(message);
    if (outsideMovements.some((r) => !inRange(r.effective_date))) {
      fullRerunConflicts.push(message);
    }
  }
  const allocationCount = rows.donations.filter((r) =>
    replayResultIds.has(r.daily_result_id)).length +
    rows.waste.filter((r) => replayResultIds.has(r.daily_result_id)).length;
  const allAllocationCount = rows.donations.filter((r) =>
    fullResultIds.has(r.daily_result_id)).length +
    rows.waste.filter((r) => fullResultIds.has(r.daily_result_id)).length;
  if (missingBaselines.length) {
    const message = `Missing stored simulation baseline: ${missingBaselines.join(", ")}.`;
    conflicts.push(message);
    if (knownHistoricalCategories.some((category) =>
      missingBaselines.includes(category.name))) fullRerunConflicts.push(message);
  }
  const firstMissing = missingDates[0];
  if (firstMissing && completedDates.some((date) => date > firstMissing)) {
    conflicts.push(`A completed historical day follows the missing ${firstMissing}; ` +
      "continue would change earlier training or shared stock.");
  }
  for (const date of missingDates) {
    const count = byDate.get(date) ?? 0;
    if (count > 0) conflicts.push(`${date} has ${count} of ${eligibleCount(date)} ` +
      "results; inspect the partial operational day before continuing.");
  }
  for (const date of completedDates) {
    const resultCount = byDate.get(date)!;
    const predictionCount = predictions.filter((r) =>
      r.target_date === date).length;
    const decisionCount = decisions.filter((r) =>
      r.target_date === date).length;
    const productionCount = production.filter((r) =>
      r.production_date === date).length;
    if (resultCount !== predictionCount || resultCount !== decisionCount ||
        resultCount !== productionCount) {
      const message = `${date} has incomplete operational links: ` +
        `${predictionCount} predictions, ${decisionCount} decisions, ` +
        `${productionCount} production, ${resultCount} results.`;
      conflicts.push(message);
    }
    if (resultCount !== eligibleCount(date)) {
      const message = `${date} has ${resultCount} historical results for ` +
        `${eligibleCount(date)} eligible categories.`;
      conflicts.push(message);
    }
  }
  const overlappingNormalModels = rows.models.filter((model) =>
    model.model_origin === "STANDARD" &&
    typeof model.training_start === "string" &&
    typeof model.training_end === "string" &&
    model.training_start <= lastDate &&
    model.training_end >= HISTORICAL_FIRST_DATE);
  const approved = new Set([
    "017c889c-1d73-4b11-972d-8a82bbe4f867",
    "547e729d-46bb-47c6-945f-e29fc9a63533",
    "64a2e82c-fa48-4fcb-9c83-617c5087c8ef",
    "94ffff23-a6c6-44c2-8e0f-4026bdbdc1d4",
    "6c7e4d49-7104-4bdc-9458-53d774adf95d",
    "77111459-838d-4b81-87bf-09e1bbe6d370",
  ]);
  if (overlappingNormalModels.some((model) => !approved.has(model.id))) {
    fullRerunConflicts.push("Additional normal models overlap the replacement range.");
  }
  if (rows.predictions.some((prediction) =>
    prediction.model_version_id && approved.has(prediction.model_version_id) &&
    !inRange(prediction.target_date))) {
    fullRerunConflicts.push("Approved models have predictions outside the range.");
  }
  const outsideImports = rows.sales.filter((sale) =>
    inRange(sale.sales_date) && sale.data_origin !== "SIMULATION_GENERATED");
  if (outsideImports.length) {
    fullRerunConflicts.push(`${outsideImports.length} non-simulation sales rows ` +
      "fall inside the replacement range.");
  }
  const fullMovements = rows.movements.filter((r) =>
    r.production_decision_id !== null && fullDecisionIds.has(r.production_decision_id));
  const affectedBatchIds = new Set([
    ...fullMovements.map((r) => r.batch_id),
    ...rows.batches.filter((r) => inRange(r.received_date)).map((r) => r.id),
  ]);
  const laterShared = rows.movements.filter((r) =>
    r.effective_date > lastDate && affectedBatchIds.has(r.batch_id));
  if (laterShared.length) {
    fullRerunConflicts.push(`${laterShared.length} later stock movements use ` +
      "batches affected by the rebuild.");
  }
  return { firstDate: HISTORICAL_FIRST_DATE, lastDate,
    dateCount: dates.length, completedDates, missingDates,
    counts: { predictions: replayPredictions.length,
      decisions: replayDecisionIds.size,
      production: production.filter((r) => replayDecisionIds.has(
        r.production_decision_id)).length,
      results: replayResults.length,
      sales: rows.sales.filter((r) => r.data_origin === "SIMULATION_GENERATED" &&
        r.source_daily_result_id !== null &&
        replayResultIds.has(r.source_daily_result_id ?? "")).length,
      movements: replayMovements.length,
      restockBatches: replayBatches.length,
      models: rows.models.filter((r) =>
        r.model_origin === "HISTORICAL_SIMULATION" &&
        r.historical_planning_date !== null &&
        inRange(r.historical_planning_date)).length,
      donationsAndDisposals: allocationCount },
    fullRerunCounts: { predictions: predictions.length,
      decisions: decisions.length, production: production.length,
      results: results.length,
      sales: rows.sales.filter((r) => r.data_origin === "SIMULATION_GENERATED" &&
        r.source_daily_result_id !== null &&
        fullResultIds.has(r.source_daily_result_id ?? "")).length,
      productionMovements: fullMovements.length,
      datedBatches: rows.batches.filter((r) => inRange(r.received_date)).length,
      donationsAndDisposals: allAllocationCount },
    missingBaselines, startsTodayCategories, conflicts,
    fullRerunConflicts, replacementScope: fullRerun ? "FULL_RANGE" : "NONE",
    canContinue: conflicts.length === 0,
    canFullRerun: fullRerun && fullRerunConflicts.length === 0 };
}
