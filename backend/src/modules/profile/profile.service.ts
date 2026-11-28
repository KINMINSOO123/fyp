import { AppError } from "../../shared/AppError.js";
import type { ProfileRepo } from "./profile.repo.js";
import type { UserProfile } from "./profile.model.js";
import { validateCategoryPhoto } from "../inventory/category-photo.js";

export class ProfileService {
  constructor(
    private readonly profileRepo?: Pick<ProfileRepo, "updateFullName"> &
      Partial<Pick<ProfileRepo, "updatePhoto" | "getPhoto">>,
  ) {}

  async updateOwnProfile(
    userId: string,
    input: unknown,
  ): Promise<UserProfile> {
    if (
      typeof input !== "object" ||
      input === null ||
      Array.isArray(input)
    ) {
      throw new AppError(
        400,
        "VALIDATION_ERROR",
        "A valid profile object is required.",
      );
    }

    const body = input as Record<string, unknown>;
    const allowedFields = new Set(["fullName", "photoJpeg"]);

    const unsupportedField = Object.keys(body).find(
      (field) => !allowedFields.has(field),
    );

    if (unsupportedField) {
      throw new AppError(
        400,
        "PROFILE_FIELD_NOT_EDITABLE",
        `The field '${unsupportedField}' cannot be changed here.`,
      );
    }

    if (typeof body.fullName !== "string") {
      throw new AppError(
        400,
        "VALIDATION_ERROR",
        "Full name is required.",
      );
    }

    const fullName = body.fullName.trim();

    if (!fullName) {
      throw new AppError(
        400,
        "VALIDATION_ERROR",
        "Full name cannot be empty.",
      );
    }

    const profileRepo = this.profileRepo ?? new (
      await import("./profile.repo.js")
    ).ProfileRepo();
    const hasPhotoChange = Object.hasOwn(body, "photoJpeg");
    let updatedProfile;
    if (hasPhotoChange) {
      let jpeg: string | null = null;
      if (body.photoJpeg !== null) {
        try { jpeg = validateCategoryPhoto(body.photoJpeg); }
        catch {
          throw new AppError(400, "INVALID_PROFILE_PHOTO", "Choose a valid profile photo and try again.");
        }
      }
      if (!profileRepo.updatePhoto) throw new AppError(503, "PROFILE_PHOTO_SAVE_FAILED",
        "Couldn’t save your photo. Try again.");
      try {
        updatedProfile = await profileRepo.updatePhoto(userId, fullName, jpeg);
      } catch {
        throw new AppError(503, "PROFILE_PHOTO_SAVE_FAILED", "Couldn’t save your photo. Try again.");
      }
    } else {
      updatedProfile = await profileRepo.updateFullName(userId, fullName);
    }

    if (!updatedProfile) {
      throw new AppError(
        404,
        "PROFILE_NOT_FOUND",
        "The user profile no longer exists.",
      );
    }

    return updatedProfile;
  }

  async photo(userId: string) {
    const repo = this.profileRepo ?? new (await import("./profile.repo.js")).ProfileRepo();
    try {
      return await repo.getPhoto?.(userId) ?? { photoUrl: null, hasPhoto: false };
    } catch {
      return { photoUrl: null, hasPhoto: false };
    }
  }
}

