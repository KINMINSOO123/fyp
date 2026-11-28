import { supabaseAdmin } from "../../config/supabase.js";
import type { UserProfile } from "./profile.model.js";
import { randomUUID } from "node:crypto";
import { AppError } from "../../shared/AppError.js";
import { profilePhotoBucket, signProfilePhotos } from "./profile-photo.js";

export class ProfileRepo {
  async getPhoto(userId: string): Promise<{ photoUrl: string | null; hasPhoto: boolean }> {
    const { data } = await supabaseAdmin.from("user_profiles")
      .select("photo_path").eq("user_id", userId).maybeSingle();
    const path = data?.photo_path;
    return { hasPhoto: typeof path === "string",
      photoUrl: typeof path === "string" ? (await signProfilePhotos([path])).get(path) ?? null : null };
  }

  async updatePhoto(userId: string, fullName: string, jpeg: string | null): Promise<UserProfile> {
    const failure = () => new AppError(503, "PROFILE_PHOTO_SAVE_FAILED",
      "Couldn’t save your photo. Try again.");
    const { data: existing, error: lookupError } = await supabaseAdmin.from("user_profiles")
      .select("photo_path").eq("user_id", userId).eq("account_status", "ACTIVE").maybeSingle();
    if (lookupError || !existing) throw failure();
    const previous = existing.photo_path as string | null;
    const storage = supabaseAdmin.storage.from(profilePhotoBucket);
    const next = jpeg === null ? null : `profiles/${userId}/${randomUUID()}.jpg`;
    if (next && jpeg !== null) {
      const { error } = await storage.upload(next, Buffer.from(jpeg, "base64"),
        { contentType: "image/jpeg", upsert: false });
      if (error) throw failure();
    }
    const update = supabaseAdmin.from("user_profiles")
      .update({ full_name: fullName, photo_path: next })
      .eq("user_id", userId).eq("account_status", "ACTIVE");
    const { data, error } = await (previous === null
      ? update.is("photo_path", null) : update.eq("photo_path", previous))
      .select("user_id, full_name, role, account_status").maybeSingle();
    if (error || !data) {
      // A transport failure might follow a commit. Leave that upload intact.
      if (next && (!error || /^(22|23|42)[0-9A-Z]{3}$/.test(error.code))) {
        await storage.remove([next]).catch(() => null);
      }
      throw failure();
    }
    if (previous) await storage.remove([previous]).catch(() => null);
    return { userId: data.user_id, fullName: data.full_name,
      role: data.role, accountStatus: data.account_status };
  }

  validateRoleAndAccountStatus(role: string, accountStatus: string): void {
    if (
      role !== "BAKERY_MANAGER" &&
      role !== "SYSTEM_ADMINISTRATOR"
    ) {
      throw new Error("Invalid stored user role.");
    }

    if (
      accountStatus !== "ACTIVE" &&
      accountStatus !== "INACTIVE"
    ) {
      throw new Error("Invalid stored account status.");
    }
  }

  async findByUserId(userId: string): Promise<UserProfile | null> {
    const { data, error } = await supabaseAdmin
      .from("user_profiles")
      .select("user_id, full_name, role, account_status")
      .eq("user_id", userId)
      .maybeSingle();

    if (error) {
      throw new Error("Unable to load user profile.");
    }

    if (!data) {
      return null;
    }

    const role = data.role;
    const accountStatus = data.account_status;

    this.validateRoleAndAccountStatus(role, accountStatus);

    return {
      userId: data.user_id,
      fullName: data.full_name,
      role,
      accountStatus,
    };
  }
  
  async updateFullName(userId: string, fullName: string): Promise<UserProfile | null> {
    const { data, error } = await supabaseAdmin
    .from("user_profiles")
    .update({
      full_name: fullName,
    })
    .eq("user_id", userId)
    .select("user_id, full_name, role, account_status")
    .maybeSingle();

    if (error) {
      throw new Error("Unable to update user profile.");
    }

    if (!data) {
      return null;
    }

    const role = data.role;
    const accountStatus = data.account_status;

    this.validateRoleAndAccountStatus(role, accountStatus);

    return {
      userId: data.user_id,
      fullName: data.full_name,
      role: data.role,
      accountStatus: data.account_status,
    };
  }
}

