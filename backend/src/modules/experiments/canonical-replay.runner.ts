import { createHash } from "node:crypto";
import { mkdir, readFile, rename, rm } from "node:fs/promises";
import { resolve } from "node:path";
import { supabaseAdmin } from "../../config/supabase.js";
import { FastApiMlClient } from "../prediction/fast-api-ml.client.js";
import { HistorySelectionService, type DailySalesObservationRow,
  type SelectedSalesObservation } from "../prediction/history-selection.service.js";
import { attachSavedHistoryContexts } from "../prediction/saved-history-context.js";
import { eligibleCompletedSimulation } from "../prediction/operational-history-eligibility.js";
import type { OperationalResultSource } from "../prediction/operational-history-eligibility.js";
import type { HistoricalResultSource, HistoricalPredictionSource } from
  "../prediction/saved-history-context.js";
import { buildPredictionCategoryInput } from "../prediction/prediction-category.dto.js";
import { COLD_START_FALLBACK_UNITS } from
  "../prediction/prediction-orchestration.service.js";
import { parsePredictionRules } from "../prediction/prediction-context.js";
import { CanonicalReplayDailyWriter } from "./canonical-replay-daily-writer.js";
import { CanonicalReplayDbStore } from "./canonical-replay-db-store.js";
import { deterministicUuid, forecastWeather, historicalMean,
  predictionFactors, replayDates, simulationWeather } from
  "./synthetic-replay.core.js";

type Row = Record<string, any>;
const weatherSeed = "canonical-historical-weather-v1";
const artifactRoot = resolve(process.cwd(), "../ml_service/artifacts");

async function all(table: string, fields = "*"): Promise<Row[]> {
  const output: Row[] = [];
  const orderColumn: Record<string, string> = {
    user_profiles: "user_id", bread_categories: "id", recipes: "id",
    ingredients: "id", simulation_baselines: "bread_category_id",
    daily_predictions: "id", daily_results: "id",
    daily_sales_records: "id", ml_model_versions: "id",
    calendar_events: "id", kl_holiday_syncs: "holiday_year",
    system_settings: "setting_key", inventory_batches: "id",
  };
  const key = orderColumn[table];
  if (!key) throw new Error(`Replay read order is undefined for ${table}.`);
  for (let start = 0; ; start += 500) {
    const response = await supabaseAdmin.from(table).select(fields)
      .order(key).range(start, start + 499);
    if (response.error || !response.data) {
      throw new Error(`Cannot read ${table}: ${response.error?.message}`);
    }
    output.push(...response.data);
    if (response.data.length < 500) return output;
  }
}

function numeric(value: unknown, name: string): number {
  const result = Number(value);
  if (!Number.isFinite(result)) throw new Error(`Invalid ${name}.`);
  return result;
}

function actor(profiles: Row[], role: string): string {
  const selected = profiles.find((item) => item.role === role &&
    item.account_status === "ACTIVE");
  if (!selected) throw new Error(`Active ${role} account is required.`);
  return selected.user_id;
}

async function moveArtifacts(runKey: string, categoryId: string,
  candidates: Array<{ modelVersionId: string; artifactKey: string;
    sha256: string }>): Promise<void> {
  const destination = resolve(artifactRoot, "experiments", runKey, categoryId);
  await mkdir(destination, { recursive: true });
  for (const item of candidates) {
    const expected = `models/${categoryId}/${item.modelVersionId}.joblib`;
    if (item.artifactKey !== expected) throw new Error("Unexpected ML artifact path.");
    const source = resolve(artifactRoot, expected);
    const target = resolve(destination, `${item.modelVersionId}.joblib`);
    const sourceBytes = await readFile(source);
    if (createHash("sha256").update(sourceBytes).digest("hex") !== item.sha256) {
      throw new Error("Trained artifact checksum mismatch.");
    }
    await rm(target, { force: true }); // Only this deterministic, unsaved run artifact.
    await rename(source, target);
    item.artifactKey = `experiments/${runKey}/${categoryId}/${item.modelVersionId}.joblib`;
  }
}

export class CanonicalReplayRunner {
  private readonly ml = FastApiMlClient.fromEnvironment();
  private readonly selector = new HistorySelectionService();
  private profiles: Row[] = [];
  private categories: Row[] = [];
  private recipes: Row[] = [];
  private ingredients: Row[] = [];
  private baselines: Row[] = [];
  private predictions: Row[] = [];
  private results: Row[] = [];
  private sales: DailySalesObservationRow[] = [];
  private models: Row[] = [];
  private holidays: Row[] = [];
  private job: Row = {};
  private threshold = 75;
  private validatedArtifacts = new Set<string>();

  private async assertModelReady(model: Row, date: string): Promise<void> {
    if (model.target_definition !== "DEMAND_SOLD_PLUS_LOST_V2" ||
        model.feature_version !== 2 || model.training_end >= date ||
        !model.artifact_sha256) {
      throw new Error("Replay model is incompatible with demand-target prediction.");
    }
    if (this.validatedArtifacts.has(model.id)) return;
    const result = await this.ml.validateModelArtifact({ contractVersion: 1,
      modelVersionId: model.id, breadCategoryId: model.bread_category_id,
      lifecycleStatus: model.lifecycle_status,
      artifactKey: model.artifact_key,
      artifactSha256: model.artifact_sha256 });
    if (!result.valid || result.featureVersion !== 2 ||
        !result.trainingEnd || result.trainingEnd !== model.training_end) {
      throw new Error("Replay model artifact failed validation.");
    }
    this.validatedArtifacts.add(model.id);
  }

  private selected(categoryId: string, date: string): SelectedSalesObservation[] {
    const results = new Map(this.results.map((row) => [row.id, row]));
    const history = this.selector.selectForCategory(this.sales.filter((row) =>
      row.breadCategoryId === categoryId).map((row) => ({ ...row,
        operationalHistoryEligible: row.dataOrigin === "SIMULATION_GENERATED"
          ? eligibleCompletedSimulation(row, results.get(row.sourceDailyResultId ?? "") as
            OperationalResultSource | undefined)
          : undefined,
      })), categoryId, date);
    return attachSavedHistoryContexts(history.observations,
      this.results as HistoricalResultSource[],
      this.predictions as HistoricalPredictionSource[]);
  }

  private selectedModel(categoryId: string, date: string): Row | null {
    return this.models.filter((row) => row.bread_category_id === categoryId &&
      row.model_origin === "HISTORICAL_SIMULATION" &&
      row.target_definition === "DEMAND_SOLD_PLUS_LOST_V2" &&
      row.model_type === "RANDOM_FOREST" &&
      row.historical_selected_from_date !== null &&
      row.historical_selected_from_date <= date && row.training_end < date)
      .sort((a, b) => String(b.historical_selected_from_date).localeCompare(
        String(a.historical_selected_from_date)))[0] ?? null;
  }

  private eligible(date: string): Row[] {
    return this.categories.filter((row) => row.is_active &&
      row.historical_first_eligible_date <= date);
  }

  private verifyMaySeed(): void {
    const dates = replayDates("2026-05-02", "2026-05-31");
    for (const category of this.eligible("2026-06-01")) {
      const seed = this.sales.filter((row) =>
        row.breadCategoryId === category.id &&
        row.salesDate >= "2026-05-02" && row.salesDate <= "2026-05-31");
      if (seed.length !== 30 || dates.some((date) =>
        !seed.some((row) => row.salesDate === date && row.isValidated &&
          row.dataOrigin === "IMPORTED_HISTORICAL" &&
          row.externalSourceReference?.startsWith("adapted-demo-timeline-v2:")))) {
        throw new Error(`The validated May demonstration seed is incomplete for ${category.name}.`);
      }
    }
  }

  async load(): Promise<void> {
    const [profiles, categories, recipes, ingredients, baselines,
      predictions, results,
      sales, models, holidays, coverage, settings] = await Promise.all([
      all("user_profiles", "user_id,role,account_status"),
      all("bread_categories", "id,name,display_order,is_active,historical_first_eligible_date"),
      all("recipes", "bread_category_id,ingredient_id,grams_per_unit"),
      all("ingredients", "id,name,is_active,unit_cost"),
      all("simulation_baselines", "bread_category_id,base_demand,baseline_source"),
      all("daily_predictions", "id,target_date,bread_category_id,context_snapshot"),
      all("daily_results", "id,result_date,bread_category_id,prediction_id,units_sold,lost_sales,simulation_method,simulation_snapshot"),
      all("daily_sales_records", "id,bread_category_id,sales_date,units_sold,data_origin,is_validated,source_daily_result_id,external_source_reference"),
      all("ml_model_versions"),
      all("calendar_events", "id,event_date,provider,state_code,is_current"),
      all("kl_holiday_syncs"),
      all("system_settings", "setting_key,setting_value"),
    ]);
    this.profiles = profiles;
    this.categories = categories.sort((a, b) =>
      a.display_order - b.display_order || String(a.id).localeCompare(String(b.id)));
    this.recipes = recipes;
    this.ingredients = ingredients;
    this.baselines = baselines;
    this.predictions = predictions;
    this.results = results;
    this.models = models;
    this.holidays = holidays.filter((row) => row.provider ===
      "MALAYSIA_HOLIDAY_API" && row.state_code === "KUL" && row.is_current);
    const coverage2026 = coverage.find((row) => row.holiday_year === 2026 &&
      row.state_code === "KUL");
    if (!coverage2026 || Date.parse(coverage2026.refresh_after) <= Date.now() ||
        this.holidays.filter((row) => row.event_date.startsWith("2026-"))
          .length !== coverage2026.published_event_count) {
      throw new Error("Complete current 2026 KL holiday coverage is required.");
    }
    const byResult = new Map(results.map((row) => [row.id, row]));
    this.sales = sales.map((row) => {
      const result = byResult.get(row.source_daily_result_id);
      return { id: row.id, breadCategoryId: row.bread_category_id,
        salesDate: row.sales_date, unitsSold: row.units_sold,
        dataOrigin: row.data_origin, isValidated: row.is_validated,
        sourceDailyResultId: row.source_daily_result_id,
        externalSourceReference: row.external_source_reference,
        lostSales: result ? result.lost_sales : null };
    });
    const threshold = settings.find((row) => row.setting_key ===
      "prediction.low_confidence_threshold")?.setting_value;
    this.threshold = numeric(threshold, "confidence threshold");
    parsePredictionRules(settings.find((row) => row.setting_key ===
      "prediction.context_rules")?.setting_value);
    if (this.threshold < 0 || this.threshold > 100) {
      throw new Error("Confidence threshold is outside 0-100.");
    }
    if (!this.categories.length || !this.ingredients.length) {
      throw new Error("Replay catalogue is incomplete.");
    }
    for (const category of this.categories.filter((row) => row.is_active)) {
      if (!this.baselines.some((row) => row.bread_category_id === category.id) ||
          !this.recipes.some((row) => row.bread_category_id === category.id)) {
        throw new Error(`Missing simulation baseline or recipe for ${category.name}.`);
      }
      if (this.recipes.some((row) => row.bread_category_id === category.id &&
        !this.ingredients.some((item) => item.id === row.ingredient_id &&
          item.is_active))) {
        throw new Error(`Inactive or missing recipe ingredient for ${category.name}.`);
      }
    }
  }

  async start(mode: "CONTINUE" | "FULL_RERUN", backupSha256: string,
    range?: { from: string; through: string }): Promise<Row> {
    this.verifyMaySeed();
    const adminId = actor(this.profiles, "SYSTEM_ADMINISTRATOR");
    const response = await supabaseAdmin.rpc("start_historical_replay_job", {
      p_actor_user_id: adminId, p_mode: mode,
      p_backup_sha256: backupSha256,
      ...(range ? { p_from: range.from, p_through: range.through } : {}),
    });
    if (response.error || !response.data) {
      throw new Error(`Cannot start replay job: ${response.error?.message}`);
    }
    const { data, error } = await supabaseAdmin.from("historical_replay_jobs")
      .select("*").eq("id", response.data.id).single();
    if (error || !data) throw new Error("Cannot read replay job snapshot.");
    this.job = data;
    this.threshold = numeric(data.confidence_threshold_snapshot,
      "snapshotted confidence threshold");
    if (mode === "FULL_RERUN" && !data.reset_completed_at) {
      const reset = await supabaseAdmin.rpc("reset_canonical_replay_range", {
        p_actor_user_id: adminId, p_run_key: data.run_key,
      });
      if (reset.error) throw new Error(`Full-rerun reset failed: ${reset.error.message}`);
      await this.load();
    }
    return this.job;
  }

  private async refreshModels(): Promise<void> {
    this.models = await all("ml_model_versions");
  }

  private async trainWeek(date: string, category: Row): Promise<void> {
    const observations = this.selected(category.id, date);
    if (observations.length < 30) return;
    const existing = this.models.filter((row) => row.bread_category_id === category.id &&
      row.historical_source_reference === this.job.run_key &&
      row.historical_planning_date === date);
    if (existing.length === 2) {
      for (const row of existing) {
        const key = String(row.artifact_key);
        if (!key.startsWith(`experiments/${this.job.run_key}/${category.id}/`) ||
            createHash("sha256").update(await readFile(resolve(artifactRoot, key)))
              .digest("hex") !== row.artifact_sha256) {
          throw new Error("Saved weekly model artifact failed validation.");
        }
      }
      return;
    }
    if (existing.length !== 0) throw new Error("Incomplete weekly candidate pair.");
    const holdoutCount = Math.ceil(observations.length * 0.2);
    const holdoutStart = observations[observations.length - holdoutCount]!.salesDate;
    const previous = this.selectedModel(category.id, date);
    const previousNext = previous ? new Date(`${previous.training_end}T00:00:00Z`) : null;
    if (previousNext) previousNext.setUTCDate(previousNext.getUTCDate() + 1);
    const commonStart = [holdoutStart,
      ...(previous ? [previous.holdout_start,
        previousNext!.toISOString().slice(0, 10)] : [])].sort().at(-1)!;
    if (!observations.some((item) => item.salesDate >= commonStart)) {
      throw new Error("No later common holdout for weekly comparison.");
    }
    const rfId = deterministicUuid(`${this.job.run_key}:${date}:${category.id}:RF`);
    const lrId = deterministicUuid(`${this.job.run_key}:${date}:${category.id}:LR`);
    if (this.models.some((row) => row.id === rfId || row.id === lrId)) {
      throw new Error("Deterministic model ID conflicts with another row.");
    }
    // An interrupted attempt may have written files before the atomic DB save.
    // These two unsaved identities are the only artifact paths we clear.
    for (const id of [rfId, lrId]) {
      await rm(resolve(artifactRoot, "models", category.id, `${id}.joblib`),
        { force: true });
      await rm(resolve(artifactRoot, "experiments", this.job.run_key,
        category.id, `${id}.joblib`), { force: true });
    }
    const trained = await this.ml.trainCandidates({ contractVersion: 1,
      breadCategoryId: category.id, rfModelVersionId: rfId,
      lrModelVersionId: lrId, holdoutStart, observations });
    await moveArtifacts(this.job.run_key, category.id, trained.candidates);
    const evaluated = await this.ml.evaluateModels({ contractVersion: 1,
      breadCategoryId: category.id, holdoutStart: commonStart, observations,
      models: [
        { role: "CANDIDATE_RF", modelVersionId: rfId,
          modelType: "RANDOM_FOREST", artifactKey: trained.candidates[0]!.artifactKey },
        { role: "BASELINE_LR", modelVersionId: lrId,
          modelType: "LINEAR_REGRESSION", artifactKey: trained.candidates[1]!.artifactKey },
        ...(previous ? [{ role: "CURRENT_ACTIVE_RF" as const,
          modelVersionId: previous.id, modelType: "RANDOM_FOREST" as const,
          artifactKey: previous.artifact_key }] : []),
      ] });
    const response = await supabaseAdmin.rpc("save_canonical_replay_training", {
      p_actor_user_id: actor(this.profiles, "SYSTEM_ADMINISTRATOR"),
      p_run_key: this.job.run_key, p_planning_date: date,
      p_category_id: category.id, p_training: trained,
      p_evaluation: evaluated,
    });
    if (response.error) throw new Error(`Weekly model save failed: ${response.error.message}`);
    await this.refreshModels();
    process.stdout.write(`${date} ${category.name}: demand MAE ${
      response.data.candidateMae}, ${response.data.accepted ?
      "selected" : "previous retained"}.\n`);
  }

  private async predictionPayload(date: string, forecast: string):
    Promise<Row[]> {
    const rules = parsePredictionRules(this.job.prediction_rules_snapshot);
    const events = this.holidays.filter((row) => row.event_date === date);
    const factors = predictionFactors(date, rules, forecast as any,
      events.length > 0);
    const payload: Row[] = [];
    for (const category of this.eligible(date)) {
      const observations = this.selected(category.id, date);
      const active = this.selectedModel(category.id, date);
      if (active) await this.assertModelReady(active, date);
      const input = buildPredictionCategoryInput({ observations,
        distinctDayCount: observations.length, rejected: [] }, {
        breadCategoryId: category.id, targetDate: date,
        configuredBaseQuantity: rules.baseQuantities[category.id] ??
          COLD_START_FALLBACK_UNITS,
        factors, confidenceThreshold: this.threshold,
        activeModel: active ? { modelVersionId: active.id,
          breadCategoryId: category.id, modelType: "RANDOM_FOREST",
          lifecycleStatus: "ACTIVE", artifactKey: active.artifact_key } : null,
      });
      const predicted = await this.ml.predictCategory(input);
      const mean = observations.length ? historicalMean(observations.map(
        (item) => item.unitsSold + (item.lostSales ?? 0))) : null;
      payload.push({ breadCategoryId: category.id,
        predictedUnitsSold: predicted.predictedUnitsSold,
        predictionMode: predicted.predictionMode,
        confidence: predicted.confidence,
        modelVersionId: predicted.modelVersionId,
        calendarEventIds: events.map((item) => item.id),
        contextSnapshot: { contractVersion: 1, factors,
          confidenceThreshold: this.threshold,
          weatherSource: "SYNTHETIC_HISTORICAL_FORECAST",
          weatherCondition: forecast,
          calendarSource: "CACHED_KL_PUBLIC_HOLIDAYS",
          calendarEventIds: events.map((item) => item.id),
          selectedHistoryDayCount: observations.length,
          historicalMeanBaseline: mean,
          reason: predicted.reason, lowConfidence: predicted.lowConfidence,
          confidenceLabel: predicted.confidenceLabel,
          ...(predicted.predictionMode === "COLD_START" ? {
            baseDemand: predicted.baseDemand,
            baseSource: predicted.baseSource } : {}),
          historicalReplay: { runKey: this.job.run_key,
            forecastCondition: forecast,
            weatherMethod: "DETERMINISTIC_SYNTHETIC_HISTORICAL",
            forecastErrorRule: "A deterministic 15% of days rotate condition",
            noHistoricalWeatherApi: true } },
      });
    }
    return payload;
  }

  private async ensureStock(date: string): Promise<void> {
    const predictions = await supabaseAdmin.from("daily_predictions")
      .select("bread_category_id,predicted_units_sold").eq("target_date", date);
    if (predictions.error || !predictions.data ||
        predictions.data.length !== this.eligible(date).length) {
      throw new Error("Complete saved predictions required before restocking.");
    }
    const required = new Map<string, number>();
    for (const prediction of predictions.data) {
      for (const recipe of this.recipes.filter((row) =>
        row.bread_category_id === prediction.bread_category_id)) {
        required.set(recipe.ingredient_id,
          (required.get(recipe.ingredient_id) ?? 0) +
          numeric(recipe.grams_per_unit, "recipe grams") *
          prediction.predicted_units_sold);
      }
    }
    const batches = await all("inventory_batches",
      "id,ingredient_id,received_date,expiry_date,remaining_quantity_grams,status,direct_receipt_key");
    for (const [ingredientId, grams] of required) {
      const available = batches.filter((row) => row.ingredient_id ===
        ingredientId && row.status === "ACTIVE" &&
        row.received_date <= date && row.expiry_date >= date)
        .reduce((sum, row) => sum + numeric(row.remaining_quantity_grams,
          "batch balance"), 0);
      const missing = Math.max(0,
        Math.ceil((grams - available - 0.000001) * 1000) / 1000);
      if (missing <= 0) continue;
      const receiptKey = deterministicUuid(`${this.job.run_key}:${date}:${ingredientId}:restock`);
      if (batches.some((row) => row.direct_receipt_key === receiptKey)) {
        throw new Error(`Existing dated restock is insufficient for ${ingredientId}.`);
      }
      const cost = this.job.ingredient_cost_snapshot?.[ingredientId];
      if (cost === undefined) throw new Error(`Missing demo cost for ${ingredientId}.`);
      const response = await supabaseAdmin.rpc("receive_canonical_replay_batch", {
        p_actor_user_id: actor(this.profiles, "BAKERY_MANAGER"),
        p_run_key: this.job.run_key, p_replay_date: date,
        p_ingredient_id: ingredientId, p_quantity_grams: missing,
        p_unit_cost: numeric(cost, "demo unit cost"),
        p_receipt_key: receiptKey,
      });
      if (response.error) throw new Error(`Dated restock failed: ${response.error.message}`);
    }
  }

  private async refreshDay(date: string): Promise<void> {
    const [predictions, results, sales] = await Promise.all([
      supabaseAdmin.from("daily_predictions")
        .select("id,target_date,bread_category_id,context_snapshot")
        .eq("target_date", date),
      supabaseAdmin.from("daily_results")
        .select("id,result_date,bread_category_id,prediction_id,units_sold,lost_sales,simulation_method,simulation_snapshot")
        .eq("result_date", date),
      supabaseAdmin.from("daily_sales_records")
        .select("id,bread_category_id,sales_date,units_sold,data_origin,is_validated,source_daily_result_id,external_source_reference")
        .eq("sales_date", date),
    ]);
    if (predictions.error || results.error || sales.error ||
        !predictions.data || !results.data || !sales.data) {
      throw new Error(`Committed ${date} but reload failed; resume safely.`);
    }
    this.predictions = this.predictions.filter((row) => row.target_date !== date)
      .concat(predictions.data);
    this.results = this.results.filter((row) => row.result_date !== date)
      .concat(results.data);
    const byResult = new Map(results.data.map((row) => [row.id, row]));
    this.sales = this.sales.filter((row) => row.salesDate !== date).concat(
      sales.data.map((row) => {
        const result = byResult.get(row.source_daily_result_id);
        return { id: row.id, breadCategoryId: row.bread_category_id,
          salesDate: row.sales_date, unitsSold: row.units_sold,
          dataOrigin: row.data_origin, isValidated: row.is_validated,
          sourceDailyResultId: row.source_daily_result_id,
          externalSourceReference: row.external_source_reference,
          lostSales: result ? result.lost_sales : null };
      }));
  }

  async execute(): Promise<void> {
    if (!this.job.run_key) throw new Error("Start the replay job first.");
    const managerId = actor(this.profiles, "BAKERY_MANAGER");
    let missingSeen = false;
    for (const date of replayDates(this.job.first_date, this.job.cutoff_date)) {
      const expected = this.eligible(date).length;
      if (!expected) continue;
      const count = this.results.filter((row) => row.result_date === date).length;
      if (count > expected || (missingSeen && count === expected)) {
        throw new Error("A completed day follows a gap or has extra results; " +
          "use full rerun after reviewing the scope.");
      }
      if (count < expected) missingSeen = true;
    }
    for (const date of replayDates(this.job.first_date, this.job.cutoff_date)) {
      const categories = this.eligible(date);
      if (!categories.length) continue;
      const forecast = forecastWeather(weatherSeed, date);
      const actual = simulationWeather(weatherSeed, date, forecast);
      const store = new CanonicalReplayDbStore({ actorUserId: managerId,
        predictionPayload: (target) => this.predictionPayload(target, forecast),
        ensureStock: (target) => this.ensureStock(target),
        forecastCondition: () => forecast,
        simulationCondition: () => actual,
      });
      const before = await store.counts(date, this.job.run_key);
      if (before.results === categories.length) continue;
      if (new Date(`${date}T00:00:00Z`).getUTCDay() === 1 &&
          before.predictions === 0) {
        for (const category of categories) await this.trainWeek(date, category);
      }
      await new CanonicalReplayDailyWriter(store).run(date,
        this.job.run_key, categories.length);
      await this.refreshDay(date);
      process.stdout.write(`Completed ${date}: ${categories.length} categories.\n`);
    }
    const completed = await supabaseAdmin.rpc("finish_canonical_replay_job", {
      p_actor_user_id: actor(this.profiles, "SYSTEM_ADMINISTRATOR"),
      p_run_key: this.job.run_key,
    });
    if (completed.error) {
      throw new Error("Replay days completed but job close failed; inspect then resume.");
    }
  }
}
