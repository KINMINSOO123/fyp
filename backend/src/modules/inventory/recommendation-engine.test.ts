import assert from "node:assert/strict";
import { test } from "node:test";
import { RecommendationEngine, type PlanningInput, type PlanningDecision } from "./recommendation-engine.js";

const date = "2026-11-05";
const input: PlanningInput = {
  targetDate: date,
  categories: [
    { id: "a", name: "A", displayOrder: 1 },
    { id: "b", name: "B", displayOrder: 2 },
    { id: "c", name: "C", displayOrder: 3 },
  ],
  predictions: ["a", "b", "c"].map((id) => ({
    id: `p-${id}`, targetDate: date, breadCategoryId: id,
    predictedUnitsSold: id === "a" ? 6 : id === "b" ? 4 : 2,
    predictionMode: "COLD_START" as const, confidence: null, lowConfidence: true,
  })),
  ingredients: ["flour", "butter", "yeast"].map((id) =>
    ({ id, name: id, isActive: true })),
  recipes: [
    { breadCategoryId: "a", ingredientId: "flour", gramsPerUnit: 100 },
    { breadCategoryId: "a", ingredientId: "butter", gramsPerUnit: 20 },
    { breadCategoryId: "a", ingredientId: "yeast", gramsPerUnit: 2 },
    { breadCategoryId: "b", ingredientId: "flour", gramsPerUnit: 100 },
    { breadCategoryId: "b", ingredientId: "butter", gramsPerUnit: 50 },
    { breadCategoryId: "b", ingredientId: "yeast", gramsPerUnit: 1 },
    { breadCategoryId: "c", ingredientId: "flour", gramsPerUnit: 100 },
    { breadCategoryId: "c", ingredientId: "butter", gramsPerUnit: 10 },
    { breadCategoryId: "c", ingredientId: "yeast", gramsPerUnit: 1 },
  ],
  batches: [
    { ingredientId: "flour", receivedDate: date, expiryDate: "2026-11-20", remainingGrams: 1000, status: "ACTIVE" },
    { ingredientId: "butter", receivedDate: date, expiryDate: "2026-11-20", remainingGrams: 300, status: "ACTIVE" },
    { ingredientId: "yeast", receivedDate: date, expiryDate: "2026-11-20", remainingGrams: 30, status: "ACTIVE" },
  ],
  decisions: [{ id: "d-c", predictionId: "p-c", breadCategoryId: "c",
    finalSelectedQty: 2, recommendedProduction: 2, maxProducible: 10,
    selectedOption: "ACCEPT_RECOMMENDATION", decisionReason: null, processed: false }],
};

test("shared flour maximum can stay unchanged when confirmation replaces a provisional recommendation", () => {
  const engine = new RecommendationEngine();
  const two: PlanningInput = {
    ...input,
    categories: input.categories.slice(0, 2),
    predictions: input.predictions.slice(0, 2),
    recipes: input.recipes.filter((row) => row.breadCategoryId !== "c" &&
      row.ingredientId !== "yeast"),
    ingredients: input.ingredients.filter((row) => row.id !== "yeast"),
    batches: input.batches.filter((row) => row.ingredientId !== "yeast"),
    decisions: [],
  };
  const before = engine.build(two);
  const bBefore = before.entries.find((row) => row.breadCategoryId === "b")!;
  // A's 6-unit recommendation provisionally reserves 600 g flour and 120 g butter.
  // B sees 400 g flour (4 units) and 180 g butter (3 units): butter limits it to 3.
  assert.equal(bBefore.maxProducible, 3);
  assert.equal(bBefore.recommendedProduction, 3);
  const confirmedA = { id: "d-a", predictionId: "p-a", breadCategoryId: "a",
    finalSelectedQty: 6, recommendedProduction: 6, maxProducible: 10,
    selectedOption: "ACCEPT_RECOMMENDATION", decisionReason: null,
    processed: false };
  const after = engine.build({ ...two, decisions: [confirmedA] });
  assert.equal(after.entries.find((row) => row.breadCategoryId === "b")?.maxProducible, 3);
  assert.equal(after.entries.find((row) => row.breadCategoryId === "a")?.maxProducible, 10);
  const moreFlour = engine.build({ ...two, decisions: [confirmedA],
    batches: two.batches.map((batch) => batch.ingredientId === "flour"
      ? { ...batch, remainingGrams: 1100 } : batch) });
  assert.equal(moreFlour.entries.find((row) => row.breadCategoryId === "b")?.maxProducible, 3);
  // A smaller confirmation frees stock, but B is still limited by butter.
  const smaller = engine.build({ ...two, decisions: [{ ...confirmedA,
    finalSelectedQty: 4 }] });
  assert.equal(smaller.entries.find((row) => row.breadCategoryId === "b")?.maxProducible, 4);
});

test("T-INV-AUTO-09 [FR-INV-07, FR-INV-10]: larger override leaves a unique-ingredient maximum unchanged", () => {
  // Isolate the actual 17 Nov Mexican Coffee Bun / Chicken Floss Bun limit.
  // Flour is the valid stock after the other six saved commitments; floss has none.
  const scenario: PlanningInput = {
    targetDate: "2026-11-17",
    categories: [
      { id: "coffee", name: "Mexican Coffee Bun", displayOrder: 7 },
      { id: "floss", name: "Chicken Floss Bun", displayOrder: 8 },
    ],
    predictions: [
      { id: "p-coffee", targetDate: "2026-11-17", breadCategoryId: "coffee",
        predictedUnitsSold: 59, predictionMode: "COLD_START", confidence: null,
        lowConfidence: true },
      { id: "p-floss", targetDate: "2026-11-17", breadCategoryId: "floss",
        predictedUnitsSold: 43, predictionMode: "COLD_START", confidence: null,
        lowConfidence: true },
    ],
    ingredients: ["flour", "floss"].map((id) =>
      ({ id, name: id, isActive: true })),
    recipes: [
      { breadCategoryId: "coffee", ingredientId: "flour", gramsPerUnit: 50 },
      { breadCategoryId: "floss", ingredientId: "flour", gramsPerUnit: 50 },
      { breadCategoryId: "floss", ingredientId: "floss", gramsPerUnit: 20 },
    ],
    batches: [
      { ingredientId: "flour", receivedDate: "2026-11-16",
        expiryDate: "2026-12-16", remainingGrams: 103550, status: "ACTIVE" },
      { ingredientId: "floss", receivedDate: "2026-11-16",
        expiryDate: "2026-12-16", remainingGrams: 10860, status: "ACTIVE" },
    ],
    decisions: [],
  };
  const engine = new RecommendationEngine();
  const before = engine.build(scenario).entries.find((row) =>
    row.breadCategoryId === "floss");
  assert.equal(before?.maxProducible, 543);
  const decision: PlanningDecision = { id: "d-coffee", predictionId: "p-coffee",
    breadCategoryId: "coffee", finalSelectedQty: 65,
    recommendedProduction: 59, maxProducible: 1000,
    selectedOption: "MANUAL_OVERRIDE", decisionReason: "Manager adjustment",
    processed: false };
  const after = engine.build({ ...scenario, decisions: [decision] }).entries.find((row) =>
    row.breadCategoryId === "floss");
  assert.equal(after?.maxProducible, 543);
  assert.equal(Math.floor((103550 - 59 * 50) / 50), 2012);
  assert.equal(Math.floor((103550 - 65 * 50) / 50), 2006);
  assert.equal(Math.floor(10860 / 20), 543);
  const revised = engine.build({ ...scenario, decisions: [{ ...decision,
    finalSelectedQty: 60 }] }).entries.find((row) => row.breadCategoryId === "floss");
  assert.equal(revised?.maxProducible, 543);
});

test("T-INV-AUTO-01 [FR-INV-07, FR-INV-08]: shared stock reserves commitments and sequential recommendations", () => {
  const plan = new RecommendationEngine().build(input);
  assert.equal(plan.status, "READY");
  assert.equal(plan.entries.find((item) => item.breadCategoryId === "a")?.recommendedProduction, 6);
  assert.equal(plan.entries.find((item) => item.breadCategoryId === "b")?.recommendedProduction, 2);
  assert.equal(plan.remainingPlanningBalance.find((item) => item.ingredientId === "flour")?.grams, 0);
});

test("T-INV-AUTO-02 [FR-INV-07, FR-INV-10]: revision excludes old quantity and checks other commitments", () => {
  const engine = new RecommendationEngine();
  assert.equal(engine.maxAfterCommitments(input, "c", "p-c"), 10);
  const revised = engine.build(input, "p-c");
  assert.equal(revised.entries.find((item) => item.breadCategoryId === "c")?.state, "UNCONFIRMED");
  assert.equal(revised.entries.find((item) => item.breadCategoryId === "c")?.recommendedProduction, 1);
});

test("T-INV-AUTO-03 [FR-INV-07, FR-INV-12]: processed decisions are not reserved twice", () => {
  const plan = new RecommendationEngine().build({ ...input,
    decisions: input.decisions.map((item) => ({ ...item, processed: true })) });
  assert.equal(plan.outstandingCommitments.length, 0);
  assert.equal(plan.entries.find((item) => item.breadCategoryId === "c")?.state, "PROCESSED");
});

test("T-INV-AUTO-04 [FR-INV-07]: expired, inactive and future batches do not support production", () => {
  const plan = new RecommendationEngine().build({ ...input,
    batches: input.batches.map((row) => row.ingredientId === "flour"
      ? { ...row, expiryDate: "2026-11-04" } : row),
  });
  assert.equal(plan.status, "COMMITMENT_SHORTAGE");
  assert.equal(plan.shortages.find((row) => row.ingredientId === "flour")?.shortageGrams, 200);
  assert.equal(plan.entries.find((item) => item.breadCategoryId === "a")?.recommendedProduction, null);
});
