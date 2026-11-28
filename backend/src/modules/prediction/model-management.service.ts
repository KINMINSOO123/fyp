import { randomUUID } from "node:crypto";
import { AppError } from "../../shared/AppError.js";
import type { FastApiMlClient } from "./fast-api-ml.client.js";
import type { EvaluationInputDto } from "./model-evaluation.dto.js";
import type { ModelListFilters, ModelManagementRepo, ModelStatus, ModelType, StoredModelVersion, TrainingCategory } from "./model-management.repo.js";
import type { PredictionHistoryService } from "./prediction-history.service.js";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type ModelRepo = Pick<ModelManagementRepo,
  "assertStorageReady" | "listActiveModelCandidates" | "listBrowseCategories" | "listTrainingCategories" | "listModelReviews" | "findModelReviewById" |
  "getBakeryTimezone" | "isActiveCategory" | "findModelById" |
  "findBaseline" | "findActive" | "findEvaluationById" | "findComparableEvaluation" |
  "hasValidEvaluation" | "createCandidates" | "recordEvaluations" |
  "activateCandidate" | "restorePreviousModel">;
type HistoryReader = Pick<PredictionHistoryService, "loadSelected">;
type MlAdapter = Pick<FastApiMlClient,
  "trainCandidates" | "evaluateModels" | "validateModelArtifact">;

function bakeryDate(now: Date, timezone: string): string {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: timezone, year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(now);
  const read = (type: string) => parts.find((part) => part.type === type)?.value;
  return `${read("year")}-${read("month")}-${read("day")}`;
}

function validDate(value: unknown): value is string {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T00:00:00.000Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().slice(0, 10) === value;
}

function nextDate(date: string): string {
  return new Date(Date.parse(`${date}T00:00:00.000Z`) + 86_400_000)
    .toISOString().slice(0, 10);
}

// Convert a bakery-local midnight to UTC. `created_at` is a registration
// timestamp, not the historical training-data end date.
export function bakeryMidnightUtc(date: string, timezone: string): string {
  const target = Date.parse(`${date}T00:00:00.000Z`);
  const formatter = new Intl.DateTimeFormat("en-GB", {
    timeZone: timezone, year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  });
  let instant = target;
  for (let attempt = 0; attempt < 3; attempt++) {
    const parts = formatter.formatToParts(new Date(instant));
    const part = (type: string) => Number(parts.find((item) => item.type === type)?.value);
    const displayed = Date.UTC(part("year"), part("month") - 1, part("day"),
      part("hour"), part("minute"), part("second"));
    instant += target - displayed;
  }
  return new Date(instant).toISOString();
}

export class ModelManagementService {
  constructor(
    private readonly providedRepo?: ModelRepo,
    private readonly providedHistory?: HistoryReader,
    private readonly providedMl?: MlAdapter,
    private readonly now: () => Date = () => new Date(),
  ) {}

  private async repo(): Promise<ModelRepo> {
    return this.providedRepo ?? new (
      await import("./model-management.repo.js")
    ).ModelManagementRepo();
  }

  private async history(): Promise<HistoryReader> {
    return this.providedHistory ?? new (
      await import("./prediction-history.service.js")
    ).PredictionHistoryService();
  }

  async listBrowseCategories() {
    return (await this.repo()).listBrowseCategories();
  }

  async activeModelSummary() {
    const repo = await this.repo();
    await repo.assertStorageReady();
    const timezone = await repo.getBakeryTimezone();
    const targetDate = nextDate(bakeryDate(this.now(), timezone));
    const candidates = await repo.listActiveModelCandidates();
    const ids = new Set<string>();
    for (const model of candidates) {
      if (ids.has(model.breadCategoryId)) {
        throw new Error("Duplicate active Random Forest models for a category.");
      }
      ids.add(model.breadCategoryId);
    }
    const verifiable = candidates.filter((model) =>
      model.artifactSha256 && model.artifactKey && model.trainingEnd &&
      model.featureVersion === 2 &&
      model.targetDefinition === "DEMAND_SOLD_PLUS_LOST_V2" &&
      model.trainingEnd < targetDate);
    if (verifiable.length === 0) {
      return { activeModelCount: 0, usableCategoryIds: [] as string[] };
    }
    const history = await this.history();
    const ml = await this.ml();
    const usable = await Promise.all(verifiable.map(async (model) => {
      const [selected, artifact] = await Promise.all([
        history.loadSelected(model.breadCategoryId, targetDate),
        ml.validateModelArtifact({
          contractVersion: 1,
          modelVersionId: model.id,
          breadCategoryId: model.breadCategoryId,
          lifecycleStatus: "ACTIVE",
          artifactKey: model.artifactKey,
          artifactSha256: model.artifactSha256!,
        }),
      ]);
      return selected.distinctDayCount >= 30 && artifact.valid &&
        artifact.featureVersion === 2 &&
        artifact.trainingEnd === model.trainingEnd
        ? model.breadCategoryId : null;
    }));
    const usableCategoryIds = usable.filter((id): id is string => id !== null);
    return { activeModelCount: usableCategoryIds.length, usableCategoryIds };
  }

  private async ml(): Promise<MlAdapter> {
    return this.providedMl ?? (
      await import("./fast-api-ml.client.js")
    ).FastApiMlClient.fromEnvironment();
  }

  private async assertValidArtifact(model: StoredModelVersion): Promise<void> {
    if (!model.artifactSha256 ||
        (model.lifecycleStatus !== "CANDIDATE" &&
         model.lifecycleStatus !== "INACTIVE")) {
      throw new AppError(409, "MODEL_ARTIFACT_INVALID",
        "The selected model artifact cannot be verified.");
    }
    const artifact = await (await this.ml()).validateModelArtifact({
      contractVersion: 1,
      modelVersionId: model.id,
      breadCategoryId: model.breadCategoryId,
      lifecycleStatus: model.lifecycleStatus,
      artifactKey: model.artifactKey,
      artifactSha256: model.artifactSha256,
    });
    if (!artifact.valid || artifact.trainingEnd !== model.trainingEnd ||
        artifact.featureVersion !== model.featureVersion) {
      throw new AppError(409, "MODEL_ARTIFACT_INVALID",
        "The selected model artifact is missing or invalid.");
    }
  }

  async listTrainingCategories(): Promise<TrainingCategory[]> {
    const repo = await this.repo();
    const today = bakeryDate(this.now(), await repo.getBakeryTimezone());
    const categories = await repo.listTrainingCategories();
    const historyReader = await this.history();
    let storageReady = true;
    try {
      await repo.assertStorageReady();
    } catch {
      storageReady = false;
    }
    return Promise.all(categories.map(async (category) => {
      const history = await historyReader.loadSelected(category.id, today);
      const observations = history.observations;
      const holdoutCount = history.distinctDayCount >= 30
        ? Math.ceil(history.distinctDayCount * 0.2) : 0;
      const fit = holdoutCount > 0
        ? observations.slice(0, -holdoutCount) : [];
      const holdout = holdoutCount > 0
        ? observations.slice(-holdoutCount) : [];
      const countOrigins = (items: typeof observations) => ({
        ACTUAL_TRANSACTION: items.filter((row) =>
          row.dataOrigin === "ACTUAL_TRANSACTION").length,
        IMPORTED_HISTORICAL: items.filter((row) =>
          row.dataOrigin === "IMPORTED_HISTORICAL").length,
        SIMULATION_GENERATED: items.filter((row) =>
          row.dataOrigin === "SIMULATION_GENERATED").length,
      });
      return {
        ...category,
        eligibleHistoryDays: history.distinctDayCount,
        trainingEligible: storageReady && history.distinctDayCount >= 30 && fit.length > 0 && holdout.length > 0,
        trainingBlocker: !storageReady ? "Model storage is unavailable."
          : history.distinctDayCount >= 30 && (!fit.length || !holdout.length)
            ? "Training requires separate fitting and evaluation data." : null,
        historyStart: observations[0]?.salesDate ?? null,
        historyEnd: observations.at(-1)?.salesDate ?? null,
        fitStart: fit[0]?.salesDate ?? null,
        fitEnd: fit.at(-1)?.salesDate ?? null,
        fitObservationCount: fit.length,
        holdoutStart: holdout[0]?.salesDate ?? null,
        holdoutEnd: holdout.at(-1)?.salesDate ?? null,
        holdoutObservationCount: holdout.length,
        originCounts: countOrigins(observations),
      };
    }));
  }

  async listModels(input: unknown) {
    if (typeof input !== "object" || input === null || Array.isArray(input)) {
      throw new AppError(400, "VALIDATION_ERROR", "Invalid model-list filters.");
    }
    const query = input as Record<string, unknown>;
    if (Object.keys(query).some((key) =>
      !["breadCategoryId", "page", "pageSize", "lifecycleStatus", "modelType",
        "version", "dateFrom", "dateTo"].includes(key))) {
      throw new AppError(400, "VALIDATION_ERROR", "Unknown model-list filter.");
    }
    const categoryId = query.breadCategoryId;
    if (categoryId !== undefined &&
        (typeof categoryId !== "string" || !uuidPattern.test(categoryId))) {
      throw new AppError(400, "VALIDATION_ERROR",
        "A valid breadCategoryId is required.");
    }
    const parsePositive = (value: unknown, fallback: number): number => {
      if (value === undefined) return fallback;
      if (typeof value !== "string" || !/^[1-9]\d*$/.test(value)) {
        throw new AppError(400, "VALIDATION_ERROR", "Invalid model-list page.");
      }
      const parsed = Number(value);
      if (!Number.isSafeInteger(parsed)) {
        throw new AppError(400, "VALIDATION_ERROR", "Invalid model-list page.");
      }
      return parsed;
    };
    const page = parsePositive(query.page, 1);
    const pageSize = parsePositive(query.pageSize, 20);
    if (pageSize > 50 || (page - 1) * pageSize > 2_147_483_647) {
      throw new AppError(400, "VALIDATION_ERROR",
        "Model-list pageSize must be at most 50 and page must be in range.");
    }
    const statusValues = ["CANDIDATE", "ACTIVE", "INACTIVE", "REJECTED"];
    const typeValues = ["RANDOM_FOREST", "LINEAR_REGRESSION"];
    if (query.lifecycleStatus !== undefined && !statusValues.includes(query.lifecycleStatus as string) ||
        query.modelType !== undefined && !typeValues.includes(query.modelType as string)) {
      throw new AppError(400, "VALIDATION_ERROR", "Invalid model-list filter value.");
    }
    let version: number | null = null;
    if (query.version !== undefined) {
      if (typeof query.version !== "string" || !/^[1-9]\d*$/.test(query.version) ||
          !Number.isSafeInteger(Number(query.version))) {
        throw new AppError(400, "VALIDATION_ERROR", "A valid version number is required.");
      }
      version = Number(query.version);
    }
    if (query.dateFrom !== undefined && !validDate(query.dateFrom) ||
        query.dateTo !== undefined && !validDate(query.dateTo) ||
        typeof query.dateFrom === "string" && typeof query.dateTo === "string" &&
          query.dateFrom > query.dateTo) {
      throw new AppError(400, "VALIDATION_ERROR", "Invalid model-list date range.");
    }
    const repo = await this.repo();
    await repo.assertStorageReady();
    const timezone = await repo.getBakeryTimezone();
    const filters: ModelListFilters = {
      categoryId: typeof categoryId === "string" ? categoryId : null,
      status: (query.lifecycleStatus as ModelStatus | undefined) ?? null,
      modelType: (query.modelType as ModelType | undefined) ?? null,
      version,
      registeredFromUtc: timezone && typeof query.dateFrom === "string"
        ? bakeryMidnightUtc(query.dateFrom, timezone) : null,
      registeredUntilUtc: timezone && typeof query.dateTo === "string"
        ? bakeryMidnightUtc(nextDate(query.dateTo), timezone) : null,
    };
    const { items, total } = await repo.listModelReviews(
      filters,
      (page - 1) * pageSize, pageSize,
    );
    const displayTime = new Intl.DateTimeFormat("en-GB", {
      timeZone: timezone, day: "2-digit", month: "short", year: "numeric",
      hour: "2-digit", minute: "2-digit", hourCycle: "h23",
    });
    return { items: items.map((item) => ({ ...item,
      registeredBakeryDateTime: `${displayTime.format(new Date(item.createdAt))} (${timezone})`,
    })), page, pageSize, total };
  }

  async getModelDetails(modelVersionId: string) {
    if (!uuidPattern.test(modelVersionId)) {
      throw new AppError(400, "VALIDATION_ERROR", "A valid model version ID is required.");
    }
    const repo = await this.repo();
    await repo.assertStorageReady();
    const model = await repo.findModelReviewById(modelVersionId);
    if (!model) {
      throw new AppError(404, "MODEL_NOT_FOUND", "The model version was not found.");
    }
    return model;
  }

  async trainCandidates(actorUserId: string, input: unknown) {
    if (typeof input !== "object" || input === null || Array.isArray(input) ||
        Object.keys(input).length !== 1 || !("breadCategoryId" in input) ||
        typeof input.breadCategoryId !== "string" ||
        !uuidPattern.test(input.breadCategoryId)) {
      throw new AppError(400, "VALIDATION_ERROR",
        "Only a valid breadCategoryId is accepted.");
    }
    const categoryId = input.breadCategoryId;
    const repo = await this.repo();
    await repo.assertStorageReady();
    if (!await repo.isActiveCategory(categoryId)) {
      throw new AppError(404, "ACTIVE_CATEGORY_NOT_FOUND",
        "An active bread category is required.");
    }
    const today = bakeryDate(this.now(), await repo.getBakeryTimezone());
    const history = await (await this.history()).loadSelected(categoryId, today);
    if (history.distinctDayCount < 30) {
      throw new AppError(409, "INSUFFICIENT_HISTORY",
        `At least 30 validated sales days are required; ${history.distinctDayCount} are available.`);
    }
    const holdoutCount = Math.ceil(history.distinctDayCount * 0.2);
    const holdoutStart = history.observations[
      history.distinctDayCount - holdoutCount
    ]?.salesDate;
    if (!holdoutStart) throw new Error("Unable to choose a later holdout.");
    const result = await (await this.ml()).trainCandidates({
      contractVersion: 1,
      breadCategoryId: categoryId,
      rfModelVersionId: randomUUID(),
      lrModelVersionId: randomUUID(),
      holdoutStart,
      observations: history.observations,
    });
    const candidates = await repo.createCandidates(actorUserId, categoryId, result);
    return {
      breadCategoryId: categoryId,
      selectedDayCount: history.distinctDayCount,
      holdoutStart,
      historicalContextDefaultCount: result.historicalContextDefaultCount,
      trainingOrigins: result.trainingOrigins,
      holdoutOrigins: result.holdoutOrigins,
      candidates,
    };
  }

  async evaluateCandidate(actorUserId: string, candidateId: string) {
    if (!uuidPattern.test(candidateId)) {
      throw new AppError(400, "VALIDATION_ERROR", "A valid model version ID is required.");
    }
    const repo = await this.repo();
    await repo.assertStorageReady();
    const candidate = await repo.findModelById(candidateId);
    if (!candidate) {
      throw new AppError(404, "MODEL_NOT_FOUND", "The candidate model was not found.");
    }
    if (candidate.modelType !== "RANDOM_FOREST" ||
        candidate.lifecycleStatus !== "CANDIDATE" ||
        candidate.targetDefinition !== "DEMAND_SOLD_PLUS_LOST_V2" ||
        candidate.featureVersion !== 2 ||
        !candidate.trainingGroupId || !candidate.holdoutStart ||
        !candidate.trainingFingerprint) {
      throw new AppError(409, "MODEL_NOT_EVALUABLE",
        "A retained Random Forest candidate with holdout metadata is required.");
    }
    const baseline = await repo.findBaseline(candidate.trainingGroupId);
    if (!baseline || baseline.lifecycleStatus !== "CANDIDATE" ||
        baseline.targetDefinition !== "DEMAND_SOLD_PLUS_LOST_V2" ||
        baseline.featureVersion !== 2 ||
        baseline.breadCategoryId !== candidate.breadCategoryId ||
        baseline.trainingFingerprint !== candidate.trainingFingerprint) {
      throw new AppError(409, "BASELINE_NOT_EVALUABLE",
        "The matching Linear Regression candidate is unavailable.");
    }
    const active = await repo.findActive(candidate.breadCategoryId);
    if (active && active.modelType !== "RANDOM_FOREST") {
      throw new AppError(409, "ACTIVE_MODEL_INVALID",
        "The current active model is not a Random Forest.");
    }
    const today = bakeryDate(this.now(), await repo.getBakeryTimezone());
    const history = await (await this.history()).loadSelected(
      candidate.breadCategoryId, today,
    );
    if (active && !active.holdoutStart) {
      throw new AppError(409, "ACTIVE_MODEL_NOT_COMPARABLE",
        "The current model lacks a retained holdout boundary.");
    }
    const commonEarliestDate = [
      candidate.holdoutStart,
      ...(active ? [active.holdoutStart!, active.trainingEnd] : []),
    ].sort().at(-1)!;
    const holdoutStart = history.observations.find((item) =>
      item.salesDate >= commonEarliestDate &&
      (!active || item.salesDate > active.trainingEnd),
    )?.salesDate;
    if (!holdoutStart) {
      throw new AppError(409, "COMPARABLE_HOLDOUT_UNAVAILABLE",
        "No later sales day is available for both models' evaluation.");
    }
    const request: EvaluationInputDto = {
      contractVersion: 1,
      breadCategoryId: candidate.breadCategoryId,
      holdoutStart,
      observations: history.observations,
      models: [
        { role: "CANDIDATE_RF", modelVersionId: candidate.id,
          modelType: "RANDOM_FOREST", artifactKey: candidate.artifactKey },
        { role: "BASELINE_LR", modelVersionId: baseline.id,
          modelType: "LINEAR_REGRESSION", artifactKey: baseline.artifactKey },
      ],
    };
    if (active) request.models.push({
      role: "CURRENT_ACTIVE_RF", modelVersionId: active.id,
      modelType: "RANDOM_FOREST", artifactKey: active.artifactKey,
    });
    const result = await (await this.ml()).evaluateModels(request);
    const persisted = await repo.recordEvaluations(
      actorUserId, candidate, baseline, active?.id ?? null, result,
    );
    return {
      breadCategoryId: candidate.breadCategoryId,
      candidateModelVersionId: candidate.id,
      holdoutStart: result.holdoutStart,
      holdoutEnd: result.holdoutEnd,
      holdoutFingerprint: result.holdoutFingerprint,
      evaluationLabel: result.evaluationLabel,
      dataOrigins: result.dataOrigins,
      results: result.results.map((item) => ({
        ...item,
        evaluationId: persisted.find((row) => row.modelVersionId === item.modelVersionId)?.id,
      })),
    };
  }

  async activateCandidate(
    actorUserId: string,
    candidateId: string,
    input: unknown,
  ) {
    if (!uuidPattern.test(candidateId)) {
      throw new AppError(400, "VALIDATION_ERROR", "A valid model version ID is required.");
    }
    if (typeof input !== "object" || input === null || Array.isArray(input) ||
        Object.keys(input).length !== 2 ||
        !("confirm" in input) || input.confirm !== true ||
        !("evaluationId" in input) ||
        typeof input.evaluationId !== "string" ||
        !uuidPattern.test(input.evaluationId)) {
      throw new AppError(400, "VALIDATION_ERROR",
        "Explicit confirmation and a candidate evaluation ID are required.");
    }
    const repo = await this.repo();
    await repo.assertStorageReady();
    const candidate = await repo.findModelById(candidateId);
    if (!candidate) {
      throw new AppError(404, "MODEL_NOT_FOUND", "The candidate model was not found.");
    }
    if (candidate.modelOrigin === "HISTORICAL_SIMULATION") {
      throw new AppError(409, "HISTORICAL_MODEL_NOT_ACTIVATABLE",
        "A historical simulation model cannot be activated for current operations.");
    }
    if (candidate.lifecycleStatus !== "CANDIDATE" ||
        candidate.modelType !== "RANDOM_FOREST" ||
        candidate.targetDefinition !== "DEMAND_SOLD_PLUS_LOST_V2" ||
        candidate.featureVersion !== 2 ||
        !candidate.artifactSha256 || !candidate.holdoutStart) {
      throw new AppError(409, "MODEL_NOT_ACTIVATABLE",
        "A retained Random Forest candidate is required.");
    }
    const candidateEvaluation = await repo.findEvaluationById(input.evaluationId);
    if (!candidateEvaluation || candidateEvaluation.modelVersionId !== candidateId ||
        candidateEvaluation.targetDefinition !== "DEMAND_SOLD_PLUS_LOST_V2" ||
        !Number.isFinite(candidateEvaluation.mae)) {
      throw new AppError(409, "CANDIDATE_EVALUATION_MISSING",
        "A valid evaluation of this candidate is required.");
    }
    const active = await repo.findActive(candidate.breadCategoryId);
    const activeEvaluation = active
      ? await repo.findComparableEvaluation(active.id, candidateEvaluation.holdoutFingerprint)
      : null;
    if (active && (!activeEvaluation ||
        activeEvaluation.targetDefinition !== "DEMAND_SOLD_PLUS_LOST_V2" ||
        !Number.isFinite(activeEvaluation.mae))) {
      throw new AppError(409, "ACTIVE_EVALUATION_MISSING",
        "Evaluate the current model on the same holdout first.");
    }
    if (activeEvaluation && candidateEvaluation.mae > activeEvaluation.mae) {
      throw new AppError(409, "MODEL_MAE_WORSE",
        "Candidate MAE exceeds the current model MAE on the same holdout.");
    }
    await this.assertValidArtifact(candidate);
    return repo.activateCandidate(
      actorUserId,
      candidate.id,
      candidateEvaluation.id,
      active?.id ?? null,
      activeEvaluation?.id ?? null,
      candidate.artifactSha256,
    );
  }

  async restorePreviousModel(
    actorUserId: string,
    previousModelId: string,
    input: unknown,
  ) {
    if (!uuidPattern.test(previousModelId)) {
      throw new AppError(400, "VALIDATION_ERROR", "A valid model version ID is required.");
    }
    if (typeof input !== "object" || input === null || Array.isArray(input) ||
        Object.keys(input).length !== 1 ||
        !("confirm" in input) || input.confirm !== true) {
      throw new AppError(400, "VALIDATION_ERROR",
        "Explicit restoration confirmation is required.");
    }
    const repo = await this.repo();
    await repo.assertStorageReady();
    const previous = await repo.findModelById(previousModelId);
    if (!previous) {
      throw new AppError(404, "MODEL_NOT_FOUND", "The previous model was not found.");
    }
    if (previous.modelOrigin === "HISTORICAL_SIMULATION") {
      throw new AppError(409, "HISTORICAL_MODEL_NOT_RESTORABLE",
        "A historical simulation model cannot be restored for current operations.");
    }
    if (previous.lifecycleStatus !== "INACTIVE" ||
        previous.modelType !== "RANDOM_FOREST" ||
        previous.targetDefinition !== "DEMAND_SOLD_PLUS_LOST_V2" ||
        previous.featureVersion !== 2 ||
        !previous.artifactSha256 || !previous.holdoutStart) {
      throw new AppError(409, "MODEL_NOT_RESTORABLE",
        "A retained, previously active Random Forest model is required.");
    }
    const active = await repo.findActive(previous.breadCategoryId);
    if (!active || active.id === previous.id ||
        active.modelType !== "RANDOM_FOREST") {
      throw new AppError(409, "ACTIVE_MODEL_NOT_FOUND",
        "A different current Random Forest model is required for restoration.");
    }
    if (!await repo.hasValidEvaluation(previous.id, previous.trainingEnd)) {
      throw new AppError(409, "MODEL_EVALUATION_MISSING",
        "The previous model has no valid retained evaluation.");
    }
    await this.assertValidArtifact(previous);
    return repo.restorePreviousModel(
      actorUserId, previous.id, active.id, previous.artifactSha256,
    );
  }
}
