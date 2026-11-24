import { createHash } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { mkdir, readFile, rename, unlink } from "node:fs/promises";
import { resolve } from "node:path";
import { supabaseAdmin } from "../../config/supabase.js";
import { FastApiMlClient } from "../prediction/fast-api-ml.client.js";
import type { TrainingCandidateResponseDto } from "../prediction/fast-api-ml.client.js";
import type { EvaluationResponseDto } from "../prediction/model-evaluation.dto.js";
import { HistorySelectionService } from "../prediction/history-selection.service.js";
import type { DailySalesObservationRow, SelectedSalesObservation } from
  "../prediction/history-selection.service.js";
import { attachSavedHistoryContexts } from "../prediction/saved-history-context.js";
import type { HistoricalResultSource, HistoricalPredictionSource } from
  "../prediction/saved-history-context.js";
import { buildPredictionCategoryInput } from "../prediction/prediction-category.dto.js";
import { parsePredictionRules } from "../prediction/prediction-context.js";
import type { PredictionRules, WeatherCondition } from
  "../prediction/prediction-context.js";
import { ModelManagementRepo } from "../prediction/model-management.repo.js";
import { eligibleCompletedSimulation } from "../prediction/operational-history-eligibility.js";
import type { OperationalResultSource } from "../prediction/operational-history-eligibility.js";
import { deterministicUuid, forecastWeather, historicalMean,
  predictionFactors, replayDates, simulationWeather } from
  "./synthetic-replay.core.js";

export const REPLAY_KEY = "may-2026-synthetic-replay-v1";
export const REPLAY_ID = deterministicUuid(REPLAY_KEY);
const firstDate = "2026-06-01";
const lastDate = "2026-11-12";
const csvSha = "b0f4786840c1e27dd35f5cbc6031d858faf22123a5df4649a3429119d441c355";
type Row = Record<string, any>;

function replayEvaluationId(modelId: string, fingerprint: string): string {
  const namespace = Buffer.from("6ba7b8119dad11d180b400c04fd430c8", "hex");
  const name = `smart-bakery/replay-evaluation/${modelId}/${fingerprint}`;
  const bytes = createHash("sha1").update(namespace).update(name)
    .digest().subarray(0, 16);
  bytes[6] = (bytes[6]! & 0x0f) | 0x50;
  bytes[8] = (bytes[8]! & 0x3f) | 0x80;
  const hex = bytes.toString("hex");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

async function retainCanonicalReplayEvaluations(
  evaluated: EvaluationResponseDto,
): Promise<void> {
  for (const score of evaluated.results) {
    const id = replayEvaluationId(score.modelVersionId,
      evaluated.holdoutFingerprint);
    const existing = await supabaseAdmin.from("model_evaluations")
      .select("id,model_version_id,holdout_fingerprint,mae")
      .eq("id", id).maybeSingle();
    if (existing.error) throw new Error("Unable to inspect replay evaluation.");
    if (existing.data) {
      if (existing.data.model_version_id !== score.modelVersionId ||
          existing.data.holdout_fingerprint !== evaluated.holdoutFingerprint ||
          Math.abs(Number(existing.data.mae) - score.mae) > 0.0001) {
        throw new Error("A saved replay evaluation conflicts with the recomputed score.");
      }
      continue;
    }
    const saved = await supabaseAdmin.from("model_evaluations").insert({
      id, model_version_id: score.modelVersionId,
      holdout_start: evaluated.holdoutStart,
      holdout_end: evaluated.holdoutEnd,
      holdout_manifest: evaluated.holdoutManifest,
      holdout_fingerprint: evaluated.holdoutFingerprint,
      data_origins: evaluated.dataOrigins,
      evaluation_label: evaluated.evaluationLabel,
      mae: score.mae, rmse: score.rmse, mape: score.mape,
      r_squared: score.rSquared, sample_count: score.sampleCount,
      mape_sample_count: score.mapeSampleCount,
    });
    if (saved.error) throw new Error("Unable to retain canonical replay evaluation.");
  }
}

async function all(table: string, fields = "*"): Promise<Row[]> {
  const rows: Row[] = [];
  for (let offset = 0; ; offset += 500) {
    const { data, error } = await supabaseAdmin.from(table).select(fields)
      .range(offset, offset + 499);
    if (error || !data) throw new Error(`${table} read failed: ${error?.code ?? "NO_DATA"}`);
    rows.push(...data);
    if (data.length < 500) return rows;
  }
}

function activeActor(rows: Row[], role: string): string {
  const active = rows.filter((row) => row.role === role &&
    row.account_status === "ACTIVE").sort((a, b) =>
      String(a.user_id).localeCompare(String(b.user_id)));
  if (!active.length) throw new Error(`An active ${role} is required.`);
  return active[0]!.user_id as string;
}

function number(value: unknown, label: string): number {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) throw new Error(`Invalid ${label}.`);
  return parsed;
}

function scenarioSnapshot(row: Row): Record<string, unknown> {
  return { scenarioVersion: row.scenario_version,
    weekdayFactors: row.weekday_factors, weatherFactors: row.weather_factors,
    holidayFactor: number(row.holiday_factor, "holiday factor"),
    nonHolidayFactor: number(row.non_holiday_factor, "nonholiday factor"),
    variationMaxPct: number(row.variation_max_pct, "variation") };
}

function baselineSnapshot(rows: Row[]): Record<string, unknown> {
  return Object.fromEntries(rows.map((row) => [row.bread_category_id,
    { baseDemand: number(row.base_demand, "baseline"),
      source: row.baseline_source }]));
}

function ingredientCosts(rows: Row[]): Record<string, number> {
  return Object.fromEntries(rows.map((row) => [row.id,
    number(row.unit_cost, "ingredient cost")]));
}

interface ExperimentModel {
  modelVersionId: string;
  breadCategoryId: string;
  trainedOn: string;
  modelType: "RANDOM_FOREST" | "LINEAR_REGRESSION";
  holdoutStart: string;
  trainingEnd: string;
  artifactKey: string;
  artifactSha256: string;
  holdoutMetrics: Record<string, unknown> | null;
  comparableActiveMae: number | null;
  activatedForDate: string | null;
  activationReason: string | null;
}

function mapExperimentModels(experimental: Row[], versions: Row[]): ExperimentModel[] {
  const byId = new Map(versions.map((row) => [row.id, row]));
  return experimental.map((row) => {
    const model = byId.get(row.model_version_id);
    if (!model) throw new Error("Experiment model version is missing.");
    return { modelVersionId: row.model_version_id,
      breadCategoryId: row.bread_category_id, trainedOn: row.trained_on,
      modelType: row.model_type, holdoutStart: row.holdout_start,
      trainingEnd: row.training_end, artifactKey: model.artifact_key,
      artifactSha256: model.artifact_sha256,
      holdoutMetrics: row.holdout_metrics,
      comparableActiveMae: row.comparable_active_mae === null ? null :
        number(row.comparable_active_mae, "comparable MAE"),
      activatedForDate: row.activated_for_date,
      activationReason: row.activation_reason };
  });
}

function activeFor(models: ExperimentModel[], categoryId: string,
  date: string): ExperimentModel | null {
  return models.filter((item) => item.breadCategoryId === categoryId &&
    item.modelType === "RANDOM_FOREST" && item.activatedForDate !== null &&
    item.activatedForDate <= date).sort((a, b) =>
    b.activatedForDate!.localeCompare(a.activatedForDate!))[0] ?? null;
}

async function moveExperimentArtifacts(result: TrainingCandidateResponseDto,
  runId: string, categoryId: string): Promise<void> {
  const root = resolve(process.cwd(), "../ml_service/artifacts");
  const destDir = resolve(root, "experiments", runId, categoryId);
  await mkdir(destDir, { recursive: true });
  for (const candidate of result.candidates) {
    const expected = `models/${categoryId}/${candidate.modelVersionId}.joblib`;
    if (candidate.artifactKey !== expected) {
      throw new Error("Unexpected ML artifact location.");
    }
    const source = resolve(root, expected);
    const destination = resolve(destDir, `${candidate.modelVersionId}.joblib`);
    await rename(source, destination);
    const bytes = await readFile(destination);
    if (createHash("sha256").update(bytes).digest("hex") !== candidate.sha256) {
      throw new Error("Experiment artifact hash changed during relocation.");
    }
    candidate.artifactKey = `experiments/${runId}/${categoryId}/${candidate.modelVersionId}.joblib`;
  }
}

async function clearOrphanExperimentArtifacts(runId: string, categoryId: string,
  modelIds: string[]): Promise<void> {
  const root = resolve(process.cwd(), "../ml_service/artifacts");
  for (const id of modelIds) {
    await unlink(resolve(root, "models", categoryId, `${id}.joblib`))
      .catch((error: NodeJS.ErrnoException) => {
        if (error.code !== "ENOENT") throw error;
      });
    await unlink(resolve(root, "experiments", runId, categoryId, `${id}.joblib`))
      .catch((error: NodeJS.ErrnoException) => {
        if (error.code !== "ENOENT") throw error;
      });
  }
}

export class HistoricalReplayRunner {
  private readonly ml = FastApiMlClient.fromEnvironment();
  private readonly selector = new HistorySelectionService();
  private readonly modelRepo = new ModelManagementRepo();
  private models: ExperimentModel[] = [];
  private modelVersions: Row[] = [];
  private sales: DailySalesObservationRow[] = [];
  private results: Row[] = [];
  private predictions: Row[] = [];
  private run: Row | null = null;
  private managerId = "";
  private adminId = "";
  private categories: Row[] = [];
  private ingredients: Row[] = [];
  private recipes: Row[] = [];
  private baselines: Row[] = [];
  private scenario: Row = {};
  private rules!: PredictionRules;
  private threshold = 75;
  private holidayEvents: Row[] = [];
  private timezone = "";

  private selected(categoryId: string, date: string): SelectedSalesObservation[] {
    const results = new Map(this.results.map((result) => [result.id, result]));
    const selected = this.selector.selectForCategory(this.sales.filter((row) =>
      row.breadCategoryId === categoryId).map((row) => ({
        ...row,
        operationalHistoryEligible: row.dataOrigin === "SIMULATION_GENERATED"
          ? eligibleCompletedSimulation(row, results.get(row.sourceDailyResultId ?? "") as
            OperationalResultSource | undefined)
          : undefined,
      })), categoryId, date);
    return attachSavedHistoryContexts(selected.observations,
      this.results as HistoricalResultSource[],
      this.predictions as HistoricalPredictionSource[]);
  }

  async load(): Promise<void> {
    // A completed run is immutable. A resume command must be a clean no-op
    // even after the live catalogue or scenario has changed.
    const existing = await supabaseAdmin.from("synthetic_experiment_runs")
      .select("*").eq("id", REPLAY_ID).maybeSingle();
    if (existing.error) throw new Error("Unable to inspect replay status.");
    if (existing.data?.status === "COMPLETED") {
      this.run = existing.data;
      return;
    }
    const [profiles, categories, ingredients, recipes, baselines, scenarios,
      settings, holidays, coverage, runs, sales, results, predictions,
      bakerySettings,
      experimentModels, modelVersions] = await Promise.all([
        all("user_profiles", "user_id,role,account_status"),
        all("bread_categories", "id,name,display_order,is_active"),
        all("ingredients", "id,name,is_active,unit_cost"),
        all("recipes", "bread_category_id,ingredient_id,grams_per_unit"),
        all("simulation_baselines"), all("simulation_scenarios"),
        all("system_settings", "setting_key,setting_value"),
        all("calendar_events", "id,event_date,event_type,provider,state_code,is_current"),
        all("kl_holiday_syncs"), all("synthetic_experiment_runs"),
        all("daily_sales_records", "id,bread_category_id,sales_date,units_sold,data_origin,is_validated,source_daily_result_id,external_source_reference"),
        all("daily_results", "id,result_date,bread_category_id,prediction_id,units_sold,simulation_method,simulation_snapshot"),
        all("daily_predictions", "id,target_date,bread_category_id,context_snapshot,predicted_units_sold,prediction_mode,confidence,model_version_id"),
        all("bakery_settings", "timezone,singleton_guard"),
        all("synthetic_experiment_models"), all("ml_model_versions"),
      ]);
    this.run = runs.find((row) => row.id === REPLAY_ID) ?? null;
    const bakery = bakerySettings.find((row) => row.singleton_guard === true);
    if (typeof bakery?.timezone !== "string") {
      throw new Error("Bakery timezone is required for historical replay.");
    }
    this.timezone = bakery.timezone;
    if (this.run && (this.run.first_date !== firstDate ||
        this.run.last_date !== lastDate)) {
      throw new Error("Replay date range differs from the designated timeline.");
    }
    const originalCategoryIds = this.run
      ? new Set(Object.keys(this.run.baseline_snapshot)) : null;
    this.managerId = activeActor(profiles, "BAKERY_MANAGER");
    this.adminId = activeActor(profiles, "SYSTEM_ADMINISTRATOR");
    this.categories = categories.filter((row) => originalCategoryIds
      ? originalCategoryIds.has(row.id) : row.is_active)
      .sort((a, b) => a.display_order - b.display_order);
    this.ingredients = ingredients;
    this.recipes = recipes;
    this.baselines = baselines.filter((row) => originalCategoryIds
      ? originalCategoryIds.has(row.bread_category_id) : true);
    if (scenarios.length !== 1) throw new Error("One simulation scenario is required.");
    this.scenario = scenarios[0]!;
    const config = new Map(settings.map((row) =>
      [row.setting_key, row.setting_value]));
    this.rules = parsePredictionRules(config.get("prediction.context_rules"));
    this.threshold = number(config.get("prediction.low_confidence_threshold"),
      "confidence threshold");
    this.holidayEvents = holidays.filter((row) => row.provider ===
      "MALAYSIA_HOLIDAY_API" && row.state_code === "KUL" && row.is_current);
    const year = coverage.find((row) => row.holiday_year === 2026 &&
      row.state_code === "KUL");
    if (!year || Date.parse(year.refresh_after) <= Date.now() ||
      this.holidayEvents.filter((row) => row.event_date.startsWith("2026-")).length
        !== year.published_event_count) {
      throw new Error("Complete, current 2026 KL holiday coverage is required.");
    }
    if (this.run) {
      if (!isDeepStrictEqual(this.run.baseline_snapshot,
            baselineSnapshot(this.baselines)) ||
          !isDeepStrictEqual(this.run.scenario_snapshot,
            scenarioSnapshot(this.scenario))) {
        throw new Error("Preserved simulation baselines or scenario changed since replay began.");
      }
      this.rules = parsePredictionRules(this.run.prediction_rules_snapshot);
    }
    const replayResultIds = new Set(results.filter((row) =>
      row.simulation_snapshot?.syntheticExperiment?.runId === REPLAY_ID)
      .map((row) => row.id));
    this.sales = sales.filter((row) =>
      (row.data_origin === "IMPORTED_HISTORICAL" &&
        row.sales_date >= "2026-05-02" && row.sales_date <= "2026-05-31" &&
        row.external_source_reference?.startsWith("adapted-demo-timeline-v2:")) ||
      (row.data_origin === "SIMULATION_GENERATED" &&
        replayResultIds.has(row.source_daily_result_id)))
      .map((row) => ({ id: row.id,
      breadCategoryId: row.bread_category_id, salesDate: row.sales_date,
      unitsSold: row.units_sold, dataOrigin: row.data_origin,
      isValidated: row.is_validated,
      sourceDailyResultId: row.source_daily_result_id,
      externalSourceReference: row.external_source_reference }));
    this.results = results;
    this.predictions = predictions;
    this.models = mapExperimentModels(experimentModels.filter((row) =>
      row.run_id === REPLAY_ID), modelVersions);
    this.modelVersions = modelVersions;
    if (this.categories.length !== 8 || this.baselines.length !== 8) {
      throw new Error("Eight active categories and simulation baselines are required.");
    }
  }

  async createRun(): Promise<void> {
    if (this.run) return;
    if (this.sales.length !== 240 || this.predictions.length !== 0 ||
        this.results.length !== 0 || this.models.length !== 0) {
      throw new Error("A fresh 240-row May import and empty replay are required.");
    }
    for (const category of this.categories) {
      const dates = this.sales.filter((row) =>
        row.breadCategoryId === category.id && row.isValidated &&
        row.dataOrigin === "IMPORTED_HISTORICAL" &&
        row.externalSourceReference?.startsWith("adapted-demo-timeline-v2:") &&
        row.salesDate >= "2026-05-02" && row.salesDate <= "2026-05-31")
        .map((row) => row.salesDate);
      if (dates.length !== 30 || new Set(dates).size !== 30) {
        throw new Error(`Incomplete May import for ${category.name}.`);
      }
    }
    const row = { id: REPLAY_ID, run_key: REPLAY_KEY,
      first_date: firstDate, last_date: lastDate,
      import_csv_sha256: csvSha,
      baseline_snapshot: baselineSnapshot(this.baselines),
      ingredient_cost_snapshot: ingredientCosts(this.ingredients),
      scenario_snapshot: scenarioSnapshot(this.scenario),
      prediction_rules_snapshot: this.rules,
      status: "RUNNING" };
    const { data, error } = await supabaseAdmin.from("synthetic_experiment_runs")
      .insert(row).select("*").single();
    if (error || !data) throw new Error(`Unable to create replay: ${error?.code}`);
    this.run = data;
  }

  private async trainWeek(date: string): Promise<void> {
    for (const category of this.categories) {
      const observations = this.selected(category.id, date);
      if (observations.length < 30) {
        throw new Error(`Thirty earlier observations required for ${category.name}.`);
      }
      let pair = this.models.filter((item) =>
        item.breadCategoryId === category.id && item.trainedOn === date);
      if (pair.length === 0) {
        const holdoutCount = Math.ceil(observations.length * 0.2);
        const holdoutStart = observations[observations.length - holdoutCount]!.salesDate;
        const rfId = deterministicUuid(`${REPLAY_KEY}:${date}:${category.id}:RF`);
        const lrId = deterministicUuid(`${REPLAY_KEY}:${date}:${category.id}:LR`);
        const persisted = this.modelVersions.filter((item) =>
          item.id === rfId || item.id === lrId);
        if (persisted.length !== 0 && persisted.length !== 2) {
          throw new Error("Incomplete persisted experiment candidate pair.");
        }
        let metadata: Row[];
        if (persisted.length === 2) {
          const root = resolve(process.cwd(), "../ml_service/artifacts");
          for (const item of persisted) {
            const expectedKey = `experiments/${REPLAY_ID}/${category.id}/${item.id}.joblib`;
            if (item.bread_category_id !== category.id ||
                item.artifact_key !== expectedKey ||
                item.holdout_start !== holdoutStart ||
                item.training_end >= date ||
                item.lifecycle_status !== "CANDIDATE" ||
                createHash("sha256").update(await readFile(resolve(root, expectedKey)))
                  .digest("hex") !== item.artifact_sha256) {
              throw new Error("Persisted experiment candidate cannot be safely recovered.");
            }
          }
          metadata = persisted.map((item) => ({
            model_version_id: item.id, run_id: REPLAY_ID,
            bread_category_id: category.id, trained_on: date,
            model_type: item.model_type, holdout_start: item.holdout_start,
            training_end: item.training_end,
          }));
        } else {
          await clearOrphanExperimentArtifacts(REPLAY_ID, category.id, [rfId, lrId]);
          const trained = await this.ml.trainCandidates({ contractVersion: 1,
            breadCategoryId: category.id, rfModelVersionId: rfId,
            lrModelVersionId: lrId, holdoutStart,
            observations });
          await moveExperimentArtifacts(trained, REPLAY_ID, category.id);
          await this.modelRepo.createCandidates(this.adminId, category.id, trained);
          metadata = trained.candidates.map((item) => ({
            model_version_id: item.modelVersionId, run_id: REPLAY_ID,
            bread_category_id: category.id, trained_on: date,
            model_type: item.modelType, holdout_start: trained.holdoutStart,
            training_end: trained.trainingEnd,
          }));
          this.modelVersions.push(...trained.candidates.map((item) => ({
            id: item.modelVersionId, bread_category_id: category.id,
            model_type: item.modelType, artifact_key: item.artifactKey,
            artifact_sha256: item.sha256, holdout_start: trained.holdoutStart,
            training_end: trained.trainingEnd, lifecycle_status: "CANDIDATE",
          })));
        }
        const { error } = await supabaseAdmin.from("synthetic_experiment_models")
          .insert(metadata);
        if (error) throw new Error(`Unable to label experiment models: ${error.code}`);
        pair = metadata.map((item) => ({
          modelVersionId: item.model_version_id, breadCategoryId: category.id,
          trainedOn: date, modelType: item.model_type,
          holdoutStart: item.holdout_start, trainingEnd: item.training_end,
          artifactKey: this.modelVersions.find((row) =>
            row.id === item.model_version_id)!.artifact_key,
          artifactSha256: this.modelVersions.find((row) =>
            row.id === item.model_version_id)!.artifact_sha256,
          holdoutMetrics: null, comparableActiveMae: null,
          activatedForDate: null, activationReason: null,
        }));
        this.models.push(...pair);
      }
      if (pair.length !== 2) throw new Error("Incomplete experiment model pair.");
      const rf = pair.find((item) => item.modelType === "RANDOM_FOREST")!;
      const lr = pair.find((item) => item.modelType === "LINEAR_REGRESSION")!;
      if (rf.activationReason !== null && lr.holdoutMetrics !== null) continue;
      const previous = this.models.filter((item) =>
        item.breadCategoryId === category.id &&
        item.activatedForDate !== null && item.activatedForDate < date)
        .sort((a, b) => b.activatedForDate!.localeCompare(a.activatedForDate!))[0] ?? null;
      const nextAfter = previous ? new Date(`${previous.trainingEnd}T00:00:00Z`) : null;
      if (nextAfter) nextAfter.setUTCDate(nextAfter.getUTCDate() + 1);
      const earliest = [rf.holdoutStart,
        ...(previous ? [previous.holdoutStart,
          nextAfter!.toISOString().slice(0, 10)] : [])].sort().at(-1)!;
      const commonStart = observations.find((row) => row.salesDate >= earliest)?.salesDate;
      if (!commonStart) throw new Error("Comparable later holdout is unavailable.");
      const evaluated = await this.ml.evaluateModels({ contractVersion: 1,
        breadCategoryId: category.id, holdoutStart: commonStart,
        observations,
        models: [
          { role: "CANDIDATE_RF", modelVersionId: rf.modelVersionId,
            modelType: "RANDOM_FOREST", artifactKey: rf.artifactKey },
          { role: "BASELINE_LR", modelVersionId: lr.modelVersionId,
            modelType: "LINEAR_REGRESSION", artifactKey: lr.artifactKey },
          ...(previous ? [{ role: "CURRENT_ACTIVE_RF" as const,
            modelVersionId: previous.modelVersionId,
            modelType: "RANDOM_FOREST" as const,
            artifactKey: previous.artifactKey }] : []),
        ],
      });
      await retainCanonicalReplayEvaluations(evaluated);
      const candidate = evaluated.results.find((item) =>
        item.role === "CANDIDATE_RF")!;
      const baseline = evaluated.results.find((item) =>
        item.role === "BASELINE_LR")!;
      const activeScore = evaluated.results.find((item) =>
        item.role === "CURRENT_ACTIVE_RF")?.mae ?? null;
      const accepted = activeScore === null || candidate.mae <= activeScore;
      const summary = (item: typeof candidate) => ({
        holdoutStart: evaluated.holdoutStart,
        holdoutEnd: evaluated.holdoutEnd,
        holdoutFingerprint: evaluated.holdoutFingerprint,
        evaluationLabel: evaluated.evaluationLabel,
        dataOrigins: evaluated.dataOrigins, mae: item.mae, rmse: item.rmse,
        mape: item.mape, rSquared: item.rSquared,
        sampleCount: item.sampleCount,
      });
      const rfUpdate = { holdout_metrics: summary(candidate),
        comparable_active_mae: activeScore,
        activated_for_date: accepted ? date : null,
        activation_reason: activeScore === null ? "FIRST_EVALUATED_MODEL" :
          accepted ? "MAE_NOT_WORSE_ON_COMMON_HOLDOUT" :
            "HIGHER_MAE_RETAINED_PRIOR_MODEL" };
      const lrUpdate = { holdout_metrics: summary(baseline) };
      const [savedRf, savedLr] = await Promise.all([
        supabaseAdmin.from("synthetic_experiment_models")
          .update(rfUpdate).eq("model_version_id", rf.modelVersionId),
        supabaseAdmin.from("synthetic_experiment_models")
          .update(lrUpdate).eq("model_version_id", lr.modelVersionId),
      ]);
      if (savedRf.error || savedLr.error) {
        throw new Error("Unable to retain weekly experiment evaluation.");
      }
      rf.holdoutMetrics = rfUpdate.holdout_metrics;
      rf.comparableActiveMae = activeScore;
      rf.activatedForDate = rfUpdate.activated_for_date;
      rf.activationReason = rfUpdate.activation_reason;
      lr.holdoutMetrics = lrUpdate.holdout_metrics;
      console.log(`${date} ${category.name}: candidate MAE ${candidate.mae.toFixed(2)}, ` +
        `prior MAE ${activeScore === null ? "N/A" : activeScore.toFixed(2)}, ` +
        `${accepted ? "activated for replay" : "prior replay model retained"}.`);
    }
  }

  private holidayOn(date: string): Row[] {
    return this.holidayEvents.filter((row) => row.event_date === date);
  }

  private async predict(date: string, forecast: WeatherCondition): Promise<Row[]> {
    const stored = this.predictions.filter((row) => row.target_date === date);
    if (stored.length) {
      if (stored.length !== this.categories.length || stored.some((row) =>
        row.context_snapshot?.syntheticExperiment?.runId !== REPLAY_ID ||
        row.context_snapshot?.syntheticExperiment?.forecastCondition !== forecast)) {
        throw new Error(`Partial or mismatched saved predictions on ${date}.`);
      }
      return stored;
    }
    const events = this.holidayOn(date);
    const factors = predictionFactors(date, this.rules, forecast,
      events.length > 0);
    const payload = [];
    for (const category of this.categories) {
      const observations = this.selected(category.id, date);
      const active = activeFor(this.models, category.id, date);
      const input = buildPredictionCategoryInput({ observations,
        distinctDayCount: observations.length, rejected: [] }, {
        breadCategoryId: category.id, targetDate: date,
        configuredBaseQuantity: this.rules.baseQuantities[category.id] ?? null,
        factors, confidenceThreshold: this.threshold,
        activeModel: active ? {
          modelVersionId: active.modelVersionId,
          breadCategoryId: category.id, modelType: "RANDOM_FOREST",
          lifecycleStatus: "ACTIVE", artifactKey: active.artifactKey,
        } : null,
      });
      const result = await this.ml.predictCategory(input);
      const mean = historicalMean(observations.map((item) => item.unitsSold));
      payload.push({ breadCategoryId: category.id,
        predictedUnitsSold: result.predictedUnitsSold,
        predictionMode: result.predictionMode,
        confidence: result.confidence,
        modelVersionId: result.modelVersionId,
        calendarEventIds: events.map((event) => event.id),
        contextSnapshot: { contractVersion: 1, factors,
          confidenceThreshold: this.threshold,
          weatherSource: "SYNTHETIC_HISTORICAL_FORECAST",
          weatherCondition: forecast,
          calendarSource: "CACHED_KL_PUBLIC_HOLIDAYS",
          calendarEventIds: events.map((event) => event.id),
          selectedHistoryDayCount: observations.length,
          reason: result.reason, lowConfidence: result.lowConfidence,
          confidenceLabel: result.confidenceLabel,
          historicalMeanBaseline: mean,
          ...(result.predictionMode === "COLD_START" ? {
            baseDemand: result.baseDemand, baseSource: result.baseSource,
          } : {}),
          syntheticExperiment: { runId: REPLAY_ID, runKey: REPLAY_KEY,
            targetDate: date, forecastCondition: forecast,
            weatherMethod: "DETERMINISTIC_SYNTHETIC_HISTORICAL",
            forecastErrorRule: "Simulation weather differs on 15% of dates; " +
              "condition rotates by a deterministic seed.",
            noHistoricalWeatherApi: true } },
      });
    }
    const { data, error } = await supabaseAdmin.rpc(
      "save_synthetic_replay_predictions", {
        p_actor_user_id: this.managerId, p_run_id: REPLAY_ID,
        p_replay_date: date, p_predictions: payload,
      });
    if (error || !Array.isArray(data) || data.length !== this.categories.length) {
      throw new Error(`Replay prediction save failed for ${date}: ${error?.code ?? "INCOMPLETE"}`);
    }
    const ids = new Map(data.map((row) => [row.bread_category_id, row.id]));
    const rows = payload.map((item) => ({ id: ids.get(item.breadCategoryId),
      target_date: date, bread_category_id: item.breadCategoryId,
      context_snapshot: item.contextSnapshot,
      predicted_units_sold: item.predictedUnitsSold,
      prediction_mode: item.predictionMode, confidence: item.confidence,
      model_version_id: item.modelVersionId }));
    this.predictions.push(...rows);
    return rows;
  }

  private async restockFor(date: string, predictions: Row[]): Promise<number> {
    const required = new Map<string, number>();
    for (const prediction of predictions) {
      for (const recipe of this.recipes.filter((row) =>
        row.bread_category_id === prediction.bread_category_id)) {
        required.set(recipe.ingredient_id,
          (required.get(recipe.ingredient_id) ?? 0) +
          number(recipe.grams_per_unit, "recipe grams") *
            number(prediction.predicted_units_sold, "prediction quantity"));
      }
    }
    const batches = await all("inventory_batches",
      "id,ingredient_id,received_date,expiry_date,remaining_quantity_grams,status,direct_receipt_key");
    let restocks = 0;
    for (const [ingredientId, grams] of required) {
      const available = batches.filter((row) => row.ingredient_id === ingredientId &&
        row.status === "ACTIVE" && row.received_date <= date &&
        row.expiry_date >= date).reduce((sum, row) =>
        sum + number(row.remaining_quantity_grams, "batch balance"), 0);
      const missing = Math.max(0, Math.ceil((grams - available - 0.000001) * 1000) / 1000);
      if (missing <= 0) continue;
      const receiptKey = deterministicUuid(`${REPLAY_KEY}:${date}:${ingredientId}:restock`);
      if (batches.some((row) => row.direct_receipt_key === receiptKey)) {
        throw new Error(`Existing replay restock is insufficient for ${ingredientId}.`);
      }
      const unitCost = this.run?.ingredient_cost_snapshot?.[ingredientId];
      if (typeof unitCost !== "number" || !Number.isFinite(unitCost)) {
        throw new Error(`Missing explicit demo unit cost for ${ingredientId}.`);
      }
      const { data, error } = await supabaseAdmin.rpc("receive_synthetic_replay_batch", {
        p_actor_user_id: this.managerId, p_run_id: REPLAY_ID,
        p_replay_date: date, p_ingredient_id: ingredientId,
        p_quantity_grams: missing, p_unit_cost: unitCost,
        p_receipt_key: receiptKey,
      });
      if (error || !data || data.alreadyRecorded === true) {
        throw new Error(`Dated demo restock failed for ${date}: ${error?.code ?? "DUPLICATE"}`);
      }
      restocks++;
    }
    return restocks;
  }

  private async confirmPlan(date: string): Promise<void> {
    const { data: existing, error: readError } = await supabaseAdmin
      .from("production_decisions")
      .select("id,synthetic_experiment_run_id").eq("target_date", date);
    if (readError || !existing) throw new Error("Unable to check replay plan.");
    if (existing.length) {
      if (existing.length !== this.categories.length || existing.some((row) =>
        row.synthetic_experiment_run_id !== REPLAY_ID)) {
        throw new Error(`Incomplete or non-experiment plan on ${date}.`);
      }
      return;
    }
    const { data, error } = await supabaseAdmin.rpc(
      "confirm_synthetic_replay_plan", {
        p_actor_user_id: this.managerId, p_run_id: REPLAY_ID,
        p_replay_date: date,
      });
    if (error || data !== this.categories.length) {
      throw new Error(`Replay plan failed for ${date}: ${error?.code ?? "INCOMPLETE"}`);
    }
  }

  private async simulate(date: string, forecast: WeatherCondition,
    simulatedWeather: WeatherCondition): Promise<void> {
    const { data, error } = await supabaseAdmin.rpc(
      "complete_synthetic_replay_day", {
        p_actor_user_id: this.managerId, p_run_id: REPLAY_ID,
        p_replay_date: date, p_forecast_condition: forecast,
        p_simulation_condition: simulatedWeather,
      });
    if (error || !data || !Array.isArray(data.items) ||
        data.items.length !== this.categories.length) {
      throw new Error(`Atomic replay failed on ${date}: ${error?.code ?? "INCOMPLETE"} ${error?.message ?? ""}`);
    }
    const [newSales, newResults] = await Promise.all([
      supabaseAdmin.from("daily_sales_records").select(
        "id,bread_category_id,sales_date,units_sold,data_origin,is_validated,source_daily_result_id,external_source_reference")
        .eq("sales_date", date),
      supabaseAdmin.from("daily_results").select(
        "id,result_date,bread_category_id,prediction_id,simulation_snapshot")
        .eq("result_date", date),
    ]);
    if (newSales.error || newResults.error || !newSales.data ||
        !newResults.data || newSales.data.length !== this.categories.length ||
        newResults.data.length !== this.categories.length) {
      throw new Error(`Replay committed but reload failed on ${date}; resume safely.`);
    }
    this.results.push(...newResults.data);
    this.sales.push(...newSales.data.map((row) => ({ id: row.id,
      breadCategoryId: row.bread_category_id, salesDate: row.sales_date,
      unitsSold: row.units_sold, dataOrigin: row.data_origin,
      isValidated: row.is_validated,
      sourceDailyResultId: row.source_daily_result_id,
      externalSourceReference: row.external_source_reference })));
  }

  async replay(): Promise<void> {
    if (!this.run) throw new Error("Prepare the May experiment before replay.");
    if (this.run.status === "COMPLETED") return;
    const parts = new Intl.DateTimeFormat("en-US", { timeZone: this.timezone,
      year: "numeric", month: "2-digit", day: "2-digit" })
      .formatToParts(new Date());
    const read = (part: string) => parts.find((item) => item.type === part)?.value;
    const today = `${read("year")}-${read("month")}-${read("day")}`;
    if (lastDate >= today) {
      throw new Error("Historical replay must end before the current bakery date.");
    }
    const completedRows = await all("synthetic_experiment_days",
      "run_id,replay_date");
    const completed = new Set(completedRows.filter((row) => row.run_id === REPLAY_ID)
      .map((row) => row.replay_date));
    let missingSeen = false;
    for (const date of replayDates(firstDate, lastDate)) {
      if (!completed.has(date)) missingSeen = true;
      else if (missingSeen) {
        throw new Error("Replay has a completed day after a missing day; inspect before resuming.");
      }
    }
    let restockCount = 0;
    for (const date of replayDates(firstDate, lastDate)) {
      if (completed.has(date)) continue;
      if (new Date(`${date}T00:00:00Z`).getUTCDay() === 1) {
        await this.trainWeek(date);
      }
      const forecast = forecastWeather(REPLAY_KEY, date);
      const predictions = await this.predict(date, forecast);
      restockCount += await this.restockFor(date, predictions);
      await this.confirmPlan(date);
      // Resolve simulated weather only after predictions have been saved.
      const actual = simulationWeather(REPLAY_KEY, date, forecast);
      await this.simulate(date, forecast, actual);
      completed.add(date);
      if (completed.size % 7 === 0 || date === lastDate) {
        console.log(`Synthetic replay completed through ${date}: ` +
          `${completed.size}/165 days, ${restockCount} new demo restocks this run.`);
      }
    }
    if (completed.size !== replayDates(firstDate, lastDate).length) {
      throw new Error("Replay did not complete every required date.");
    }
    const { error } = await supabaseAdmin.from("synthetic_experiment_runs")
      .update({ status: "COMPLETED", completed_at: new Date().toISOString() })
      .eq("id", REPLAY_ID).eq("status", "RUNNING");
    if (error) throw new Error("Replay days completed but status update failed.");
  }
}
