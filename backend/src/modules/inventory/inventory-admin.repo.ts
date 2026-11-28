import { supabaseAdmin } from "../../config/supabase.js";
import { AppError } from "../../shared/AppError.js";
import { randomUUID } from "node:crypto";

import { breadCategoryPhotoBucket } from "./category-photo.js";

export class InventoryAdminRepo {
  async deleteUnusedIngredient(actorUserId: string, ingredientId: string) {
    const { data, error } = await supabaseAdmin.rpc("delete_unused_ingredient",
      { p_actor_user_id: actorUserId, p_ingredient_id: ingredientId });
    if (error?.code === "42501") throw new AppError(403, "FORBIDDEN", error.message);
    if (error?.code === "P0002") throw new AppError(404, "INGREDIENT_NOT_FOUND", error.message);
    if (error?.code === "23503") throw new AppError(409, "INGREDIENT_HAS_DEPENDENCIES",
      "This ingredient has related records and cannot be deleted.");
    if (error?.code === "PGRST202") throw new AppError(503, "INVENTORY_SCHEMA_NOT_READY",
      "Ingredient deletion is not available until the inventory migration is applied.");
    if (error || !data) throw new Error("Unable to delete the ingredient.");
    return data;
  }
  async categoryLifecycleStatus(categoryId: string) {
    const { data, error } = await supabaseAdmin.rpc("category_lifecycle_status",
      { p_category_id: categoryId });
    if (error?.code === "P0002") throw new AppError(404, "CATEGORY_NOT_FOUND", error.message);
    if (error?.code === "PGRST202") throw new AppError(503, "CATEGORY_LIFECYCLE_NOT_READY",
      "Apply the category lifecycle migration.");
    if (error || !data || typeof data !== "object" || Array.isArray(data)) {
      throw new Error("Unable to inspect category dependencies.");
    }
    return data as Record<string, number>;
  }

  async deleteUnusedCategory(actorUserId: string, categoryId: string) {
    const { data, error } = await supabaseAdmin.rpc("delete_unused_category_with_audit",
      { p_actor_user_id: actorUserId, p_category_id: categoryId });
    if (error?.code === "42501") throw new AppError(403, "FORBIDDEN", error.message);
    if (error?.code === "P0002") throw new AppError(404, "CATEGORY_NOT_FOUND", error.message);
    if (error?.code === "P0001" || error?.code === "23503") {
      throw new AppError(409, "CATEGORY_HAS_DEPENDENCIES",
        "This category has dependent records. Deactivate it to preserve history.");
    }
    if (error?.code === "PGRST202") throw new AppError(503, "CATEGORY_LIFECYCLE_NOT_READY",
      "Apply the category lifecycle migration.");
    if (error || !data || typeof data !== "object" || Array.isArray(data)) {
      throw new Error("Unable to delete the unused category.");
    }
    return data;
  }
  async listCategories() {
    const { data, error } = await supabaseAdmin.from("bread_categories")
      .select("id, name, description, display_order, shelf_life_hours, selling_price, is_active, photo_path")
      .order("display_order", { ascending: true });
    if (error || !data) throw new Error("Unable to load bread categories.");
    const paths = data.flatMap((row) => row.photo_path ? [row.photo_path as string] : []);
    const urls = paths.length
      ? await supabaseAdmin.storage.from(breadCategoryPhotoBucket).createSignedUrls(paths, 3600).catch(() => null)
      : null;
    const photoUrls = new Map(urls?.data?.map((item) => [item.path, item.signedUrl]));
    return data.map((row) => ({ id: row.id, name: row.name,
      description: row.description, displayOrder: row.display_order,
      shelfLifeHours: row.shelf_life_hours,
      sellingPrice: Number(row.selling_price), isActive: row.is_active,
      hasPhoto: Boolean(row.photo_path), photoUrl: photoUrls.get(row.photo_path) ?? null }));
  }

  async listIngredients() {
    const [ingredients, inventory] = await Promise.all([
      supabaseAdmin.from("ingredients")
        .select("id, name, unit, unit_cost, reorder_threshold, is_active")
        .order("name", { ascending: true }),
      supabaseAdmin.from("inventory").select("ingredient_id, quantity_grams"),
    ]);
    if (ingredients.error || !ingredients.data || inventory.error || !inventory.data) {
      throw new Error("Unable to load ingredients and inventory.");
    }
    const stock = new Map(inventory.data.map((row) =>
      [row.ingredient_id, Number(row.quantity_grams)]));
    return ingredients.data.map((row) => ({ id: row.id, name: row.name,
      unit: row.unit, referenceUnitCost: Number(row.unit_cost),
      reorderThresholdGrams: Number(row.reorder_threshold),
      isActive: row.is_active, snapshotQuantityGrams: stock.get(row.id) ?? 0 }));
  }

  async listRecipes(categoryId: string) {
    const { data, error } = await supabaseAdmin.from("recipes")
      .select("ingredient_id, grams_per_unit")
      .eq("bread_category_id", categoryId)
      .order("ingredient_id", { ascending: true });
    if (error || !data) throw new Error("Unable to load the category recipe.");
    return data.map((row) => ({ ingredientId: row.ingredient_id,
      gramsPerUnit: Number(row.grams_per_unit) }));
  }

  async listBatches(ingredientId: string | null, page: number, reference?: string) {
    let query = supabaseAdmin.from("inventory_batches")
      .select("id, ingredient_id, received_date, expiry_date, initial_quantity_grams, remaining_quantity_grams, unit_cost, source, status", { count: "exact" });
    if (ingredientId) query = query.eq("ingredient_id", ingredientId);
    if (reference?.length === 8) {
      query = query.gte("id", `${reference}-0000-0000-0000-000000000000`)
        .lte("id", `${reference}-ffff-ffff-ffff-ffffffffffff`);
    } else if (reference) {
      query = query.eq("id", reference);
    }
    const { data, count, error } = await query
      .order("received_date", { ascending: false })
      .order("id", { ascending: false }).range((page - 1) * 50, page * 50 - 1);
    if (error || !data || count === null) throw new Error("Unable to load inventory batches.");
    return { items: data.map((row) => ({ id: row.id,
      ingredientId: row.ingredient_id, receivedDate: row.received_date,
      expiryDate: row.expiry_date,
      initialQuantityGrams: Number(row.initial_quantity_grams),
      remainingQuantityGrams: Number(row.remaining_quantity_grams),
      unitCostSnapshot: Number(row.unit_cost), source: row.source,
      status: row.status })), page, pageSize: 50, total: count };
  }

  async mutate(actorUserId: string, action: string, payload: Record<string, unknown>) {
    const { requestId, photoJpeg, ...categoryPayload } = payload;
    const photoChange = photoJpeg !== undefined &&
      (action === "CREATE_CATEGORY" || action === "UPDATE_CATEGORY");
    const storage = supabaseAdmin.storage.from(breadCategoryPhotoBucket);
    let photoPath: string | null = null;
    if (photoChange && typeof photoJpeg === "string") {
      photoPath = `categories/${randomUUID()}.jpg`;
      const { error } = await storage.upload(photoPath, Buffer.from(photoJpeg, "base64"),
        { contentType: "image/jpeg", cacheControl: "3600", upsert: false });
      if (error) throw new AppError(503, "CATEGORY_PHOTO_UPLOAD_FAILED",
        "Could not upload the photo. Try again.");
    }
    const { data, error } = await supabaseAdmin.rpc(
      photoChange ? "save_bread_category_photo" :
        action === "CREATE_CATEGORY" ? "create_category_with_simulation_base" :
        action === "RECEIVE_BATCHES" ? "receive_inventory_batches_with_audit" :
        "apply_inventory_admin_change_with_audit", {
      p_actor_user_id: actorUserId,
      ...(action === "RECEIVE_BATCHES" ? {} : { p_action: action }),
      p_payload: photoChange || action === "CREATE_CATEGORY" ? categoryPayload : payload,
      ...(photoChange || action === "CREATE_CATEGORY" ? { p_request_id: requestId ?? null } : {}),
      ...(photoChange ? { p_photo_path: photoPath } : {}),
    });
    if (error) {
      // A PostgreSQL rejection rolls back the category update. A transport
      // failure can leave the committed outcome unknown, so keep the photo.
      if (photoPath && /^(?:22|23|42)[0-9A-Z]{3}$|^P000[12]$|^PGRST202$/.test(error.code ?? "")) {
        await storage.remove([photoPath]).catch(() => null);
      }
      if (error.code === "42501") throw new AppError(403, "FORBIDDEN",
        action === "RECEIVE_BATCHES" ? "Bakery Manager permission is required." :
          "Administrator permission is required.");
      if (error.code === "P0002") throw new AppError(404, "INVENTORY_ITEM_NOT_FOUND", error.message);
      if (error.code === "23505" && error.message.includes("bread_categories_display_order_key")) {
        throw new AppError(409, "CATEGORY_POSITION_CONFLICT",
          "This position is already in use. Choose a different position.");
      }
      if (error.code === "P0001" || error.code === "22023" ||
          error.code === "22P02" || error.code === "22007" ||
          error.code === "23502" || error.code === "23505" || error.code === "23514" ||
          error.code === "23503") {
        throw new AppError(409, "INVENTORY_CONFLICT", error.message);
      }
      if (error.code === "PGRST202") throw new AppError(503, "INVENTORY_SCHEMA_NOT_READY",
        "The inventory-administration migration is not available.");
      throw new Error("Unable to save the inventory change.");
    }
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      throw new Error("Inventory mutation returned an invalid result.");
    }
    const { obsoletePhotoPath, ...saved } = data as Record<string, unknown>;
    if (typeof obsoletePhotoPath === "string" && obsoletePhotoPath !== photoPath) {
      await storage.remove([obsoletePhotoPath]).catch(() => null);
    } else if (typeof obsoletePhotoPath === "string" && action === "CREATE_CATEGORY") {
      // Replayed creation request, so this newly uploaded path was never used.
      await storage.remove([obsoletePhotoPath]).catch(() => null);
    }
    return saved;
  }
}
