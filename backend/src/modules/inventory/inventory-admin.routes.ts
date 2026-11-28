import { Router } from "express";
import { InventoryAdminController } from "./inventory-admin.controller.js";
import { requireRole } from "../../middleware/requireRole.js";
import { AppError } from "../../shared/AppError.js";

export function createInventoryRouter(controller = new InventoryAdminController()) {
const router = Router();

router.get("/categories", controller.listCategories);
router.post("/categories", requireRole("SYSTEM_ADMINISTRATOR"), controller.createCategory);
router.patch("/categories/:categoryId", requireRole("SYSTEM_ADMINISTRATOR"), controller.updateCategory);
router.get("/categories/:categoryId/lifecycle", requireRole("SYSTEM_ADMINISTRATOR"), controller.categoryLifecycleStatus);
router.delete("/categories/:categoryId", requireRole("SYSTEM_ADMINISTRATOR"), controller.deleteUnusedCategory);
router.get("/categories/:categoryId/recipe", controller.listRecipes);
router.put("/categories/:categoryId/recipe", requireRole("SYSTEM_ADMINISTRATOR"), controller.replaceRecipe);
router.get("/ingredients", controller.listIngredients);
router.get("/ingredients/:ingredientId/recipes", requireRole("BAKERY_MANAGER", "SYSTEM_ADMINISTRATOR"), async (req, res) => {
  const ingredientId = req.params.ingredientId;
  if (typeof ingredientId !== "string" ||
      !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(ingredientId)) {
    throw new AppError(400, "VALIDATION_ERROR", "Invalid ingredient ID.");
  }
  const { supabaseAdmin } = await import("../../config/supabase.js");
  const { data, error } = await supabaseAdmin.from("bread_categories")
    .select("id, name, recipes!inner()")
    .eq("is_active", true)
    .eq("recipes.ingredient_id", ingredientId)
    .order("display_order").order("id");
  if (error) throw new AppError(503, "RECIPES_UNAVAILABLE", "Recipes could not load.");
  res.json({ data });
});
router.post("/ingredients", requireRole("SYSTEM_ADMINISTRATOR"), controller.createIngredient);
router.patch("/ingredients/:ingredientId", requireRole("SYSTEM_ADMINISTRATOR"), controller.updateIngredient);
router.delete("/ingredients/:ingredientId", requireRole("SYSTEM_ADMINISTRATOR"), async (req, res) => {
  const ingredientId = req.params.ingredientId;
  if (typeof ingredientId !== "string" ||
      !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(ingredientId)) {
    throw new AppError(400, "VALIDATION_ERROR", "Invalid ingredient ID.");
  }
  if (!req.auth) throw new AppError(401, "UNAUTHENTICATED", "Please sign in to continue.");
  const { InventoryAdminRepo } = await import("./inventory-admin.repo.js");
  res.json({ data: await new InventoryAdminRepo().deleteUnusedIngredient(req.auth.userId, ingredientId) });
});
router.get("/batches", controller.listBatches);
router.get("/stock-expiry", requireRole("BAKERY_MANAGER", "SYSTEM_ADMINISTRATOR"), async (req, res) => {
  const { ingredientId, page } = req.query;
  const pageNumber = page === undefined ? 1 : Number(page);
  if ((ingredientId !== undefined && (typeof ingredientId !== "string" ||
      !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(ingredientId))) ||
      (page !== undefined && typeof page !== "string") ||
      !Number.isInteger(pageNumber) || pageNumber < 1 || pageNumber > 10000) {
    throw new AppError(400, "VALIDATION_ERROR", "Invalid stock expiry filters.");
  }
  const { supabaseAdmin } = await import("../../config/supabase.js");
  const { data, error } = await supabaseAdmin.rpc("read_stock_expiry", {
    p_ingredient_id: ingredientId ?? null, p_page: pageNumber,
  });
  if (error || !data) {
    throw new AppError(503, "STOCK_EXPIRY_UNAVAILABLE", "Stock summary could not load.");
  }
  res.json({ data });
});
router.post("/batches", requireRole("BAKERY_MANAGER"), controller.receiveBatch);
router.post("/batches/bulk", requireRole("BAKERY_MANAGER"), controller.receiveBatches);
router.patch("/batches/:batchId/stock", requireRole("BAKERY_MANAGER"), controller.adjustBatch);

return router;
}

export default createInventoryRouter();
