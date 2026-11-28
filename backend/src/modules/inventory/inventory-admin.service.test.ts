import assert from "node:assert/strict";
import { test } from "node:test";
import { AppError } from "../../shared/AppError.js";
import { InventoryAdminService } from "./inventory-admin.service.js";

const actor = "00000000-0000-4000-8000-000000000001";
const category = "00000000-0000-4000-8000-000000000002";
const ingredient = "00000000-0000-4000-8000-000000000003";

function service() {
  const calls: Array<{ actor: string; action: string; payload: Record<string, unknown> }> = [];
  const instance = new InventoryAdminService({
    async listCategories() { return []; },
    async listIngredients() { return []; },
    async listRecipes() { return []; },
    async listBatches() { return { items: [], page: 1, pageSize: 50, total: 0 }; },
    async categoryLifecycleStatus() { return {}; },
    async deleteUnusedCategory() { return {}; },
    async mutate(actorId, action, payload) {
      calls.push({ actor: actorId, action, payload });
      return { id: category, action };
    },
  });
  return { instance, calls };
}

test("T-INV-AUTO-09 [FR-INV-01, NFR-DAT-01]: category and ingredient mutations accept only exact validated fields", async () => {
  const { instance, calls } = service();
  await instance.saveCategory(actor, {
    requestId: actor, name: "Wholemeal", description: null, displayOrder: 1,
    shelfLifeHours: 24, sellingPrice: 5.5, isActive: false,
  });
  assert.equal(calls[0]?.action, "CREATE_CATEGORY");
  assert.equal(calls[0]?.actor, actor);
  await instance.saveIngredient(actor, {
    name: "Flour", unit: "KG", referenceUnitCost: 4.5,
    reorderThresholdGrams: 500, isActive: true,
  }, ingredient);
  assert.equal(calls[1]?.action, "UPDATE_INGREDIENT");
  assert.equal(calls[1]?.payload.id, ingredient);
  await assert.rejects(instance.saveCategory(actor, {
    name: "Wholemeal", description: null, displayOrder: 1,
    shelfLifeHours: 24, sellingPrice: 5.5, isActive: false,
    actorUserId: actor,
  }), (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
  assert.equal(calls.length, 2);
});

test("new category creation forwards one validated retry key", async () => {
  const { instance, calls } = service();
  const input = { requestId: actor, name: "Wholemeal", description: null,
    displayOrder: 1, shelfLifeHours: 24, sellingPrice: 5.5,
    isActive: false };
  await instance.saveCategory(actor, input);
  assert.equal(calls[0]?.payload.requestId, actor);
  const { requestId: _requestId, ...withoutRetryKey } = input;
  await assert.rejects(instance.saveCategory(actor, withoutRetryKey),
    (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
  await assert.rejects(instance.saveCategory(actor,
    { ...input, requestId: "bad" }),
  (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
});

test("category photos distinguish a replacement, removal, and an untouched field", async () => {
  const { instance, calls } = service();
  const input = { name: "Wholemeal", description: null, displayOrder: 1,
    shelfLifeHours: 24, sellingPrice: 5.5, isActive: false };
  const photoJpeg = Buffer.from([
    255, 216, 255, 192, 0, 11, 8, 2, 0, 2, 0, 1, 1, 17, 0, 255, 217,
  ]).toString("base64");
  await instance.saveCategory(actor, { ...input, requestId: actor, photoJpeg });
  await instance.saveCategory(actor, { ...input, photoJpeg: null }, category);
  await instance.saveCategory(actor, input, category);
  assert.equal(calls[0]?.payload.photoJpeg, photoJpeg);
  assert.equal(calls[1]?.payload.photoJpeg, null);
  assert.equal(Object.hasOwn(calls[2]!.payload, "photoJpeg"), false);
  await assert.rejects(instance.saveCategory(actor, { ...input, photoJpeg: "invalid" }, category),
    (error) => error instanceof AppError && error.code === "INVALID_CATEGORY_PHOTO");
  assert.equal(calls.length, 3);
});

test("T-INV-AUTO-10 [FR-INV-01, NFR-DAT-01]: recipe replacement rejects duplicates and nonpositive grams", async () => {
  const { instance, calls } = service();
  for (const items of [
    [{ ingredientId: ingredient, gramsPerUnit: 100 },
      { ingredientId: ingredient, gramsPerUnit: 50 }],
    [{ ingredientId: ingredient, gramsPerUnit: 0 }],
  ]) {
    await assert.rejects(instance.replaceRecipe(actor, category, { items }),
      (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
  }
  assert.equal(calls.length, 0);
  await instance.replaceRecipe(actor, category, {
    items: [{ ingredientId: ingredient, gramsPerUnit: 125.5 }],
  });
  assert.equal(calls[0]?.action, "REPLACE_RECIPE");
});

test("T-INV-AUTO-11 [FR-INV-02, FR-INV-03]: batch receipt and removal validate dates, quantity and reason", async () => {
  const { instance, calls } = service();
  const receipt = { ingredientId: ingredient, receivedDate: "2026-11-04",
    expiryDate: "2026-11-07", quantityGrams: 500.5,
    unitCostSnapshot: 8.25, source: "Supplier", receiptKey: actor };
  await instance.receiveBatch(actor, receipt);
  assert.equal(calls[0]?.action, "RECEIVE_BATCH");
  assert.equal(calls[0]?.payload.receiptKey, actor);
  await assert.rejects(instance.receiveBatch(actor, {
    ...receipt, receiptKey: undefined,
  }), (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
  await assert.rejects(instance.receiveBatch(actor, { ...receipt, expiryDate: "2026-11-03" }),
    (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
  await assert.rejects(instance.receiveBatch(actor, { ...receipt, quantityGrams: -1 }),
    (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
  await instance.adjustBatch(actor, ingredient, { removedGrams: 100,
    reason: "DISCARD", note: "Damaged packaging" });
  assert.equal(calls[1]?.action, "REMOVE_BATCH_STOCK");
  await assert.rejects(instance.adjustBatch(actor, ingredient, { removedGrams: 100,
    reason: "RESTOCK", note: "Wrong direction" }),
  (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
  assert.equal(calls.length, 2);
});

test("bulk receipts validate all rows before sending one atomic request", async () => {
  const { instance, calls } = service();
  const first = { ingredientId: ingredient, receivedDate: "2026-11-04",
    expiryDate: "2026-12-04", quantityGrams: 500,
    unitCostSnapshot: 8.25, source: "NSK", receiptKey: actor };
  const second = { ...first, quantityGrams: 75.5, source: null, receiptKey: category };
  await assert.rejects(instance.receiveBatches(actor, { rows: [first, first] }), /Batch 2:/);
  await assert.rejects(instance.receiveBatches(actor, {
    rows: [first, { ...second, quantityGrams: 0 }],
  }), /Batch 2:/);
  assert.equal(calls.length, 0);
  await instance.receiveBatches(actor, { rows: [first, second] });
  assert.deepEqual(calls, [{ actor, action: "RECEIVE_BATCHES",
    payload: { rows: [first, second] } }]);
});

test("T-RST-04 [FR-INV-02, EXT-RST-04]: linked receipt delegates once to atomic receipt path", async () => {
  const calls: unknown[] = [];
  const instance = new InventoryAdminService({
    async listCategories() { return []; },
    async listIngredients() { return []; },
    async listRecipes() { return []; },
    async listBatches() { return { items: [], page: 1, pageSize: 50, total: 0 }; },
    async categoryLifecycleStatus() { return {}; },
    async deleteUnusedCategory() { return {}; },
    async mutate() { throw new Error("Standalone stock increment must not run."); },
  }, { async receiveLinked(...args) {
    calls.push(args);
    return { id: category, restockRequestId: category,
      alreadyRecorded: false };
  } });
  const receipt = { ingredientId: ingredient, receivedDate: "2026-11-11",
    expiryDate: "2026-11-15", quantityGrams: 100,
    unitCostSnapshot: 8.25, source: "Supplier",
    restockRequestItemId: category, receiptKey: actor };
  await instance.receiveBatch(actor, receipt);
  assert.equal(calls.length, 1);
  await assert.rejects(instance.receiveBatch(actor, { ...receipt,
    receiptKey: "invalid" }),
  (error) => error instanceof AppError && error.code === "VALIDATION_ERROR");
  assert.equal(calls.length, 1);
});
