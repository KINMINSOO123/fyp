import { supabaseAdmin } from "../../config/supabase.js";
import { AppError } from "../../shared/AppError.js";
import { createHash, randomUUID } from "node:crypto";
import { breadCategoryPhotoBucket } from "../inventory/category-photo.js";

export class AiReviewRepo {
  async catalogue() {
    const [categories, ingredients] = await Promise.all([
      supabaseAdmin.from("bread_categories").select("id,name,display_order"),
      supabaseAdmin.from("ingredients").select("id,name,is_active,unit")
        .order("name", { ascending: true }),
    ]);
    if (categories.error || !categories.data || ingredients.error || !ingredients.data)
      throw new AppError(503, "AI_CONTEXT_UNAVAILABLE", "Inventory catalogue is unavailable.");
    return { categories: categories.data.map((row) => ({ id: row.id, name: row.name,
      displayOrder: row.display_order })),
    ingredients: ingredients.data.map((row) => ({ id: row.id, name: row.name,
      isActive: row.is_active, unit: row.unit })) };
  }
  async create(actor: string, requestId: string, payload: Record<string, unknown>, photoJpeg?: string) {
    const storage = supabaseAdmin.storage.from(breadCategoryPhotoBucket);
    const photoPath = photoJpeg === undefined ? null : `categories/${randomUUID()}.jpg`;
    if (photoPath && photoJpeg !== undefined) {
      const bytes = Buffer.from(photoJpeg, "base64");
      const { error } = await storage.upload(photoPath, bytes,
        { contentType: "image/jpeg", cacheControl: "3600", upsert: false });
      if (error) throw new AppError(503, "CATEGORY_PHOTO_UPLOAD_FAILED",
        "Could not upload the photo. Try saving again.");
      // Bind the image contents to the idempotency key without storing them in SQL.
      payload = { ...payload, photoSha256: createHash("sha256").update(bytes).digest("hex") };
    }
    const { data, error } = await supabaseAdmin.rpc(photoPath
      ? "create_reviewed_ai_bread_with_photo"
      : "create_reviewed_ai_bread_with_simulation_base", {
      p_actor_user_id: actor, p_request_id: requestId, p_payload: payload,
      ...(photoPath ? { p_photo_path: photoPath } : {}),
    });
    if (error) {
      // A transport failure may follow a commit. Keep the image in that case
      // so a successful category can still display it when the save is retried.
      if (photoPath && /^(?:22|23|42)[0-9A-Z]{3}$|^P000[12]$|^PGRST202$/.test(error.code ?? "")) {
        await storage.remove([photoPath]).catch(() => null);
      }
      if (error.code === "42501") throw new AppError(403, "FORBIDDEN", "Administrator permission is required.");
      if (error.code === "PGRST202") throw new AppError(503, "AI_REVIEW_SCHEMA_NOT_READY",
        "The reviewed-bread database migration is required before saving this draft.");
      if (["22023", "23505", "23514", "23503", "P0001"].includes(error.code))
        throw new AppError(409, "AI_REVIEW_CONFLICT", error.message);
      throw new AppError(503, "AI_REVIEW_UNAVAILABLE", "Unable to save the reviewed bread.");
    }
    if (photoPath && data?.reusedRequest === true) {
      await storage.remove([photoPath]).catch(() => null);
    }
    return data;
  }
}
