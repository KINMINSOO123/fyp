import { AppError } from "../../shared/AppError.js";

function isCategoryThumbnail(jpeg: Buffer): boolean {
  if (jpeg.length < 16 || jpeg[0] !== 255 || jpeg[1] !== 216 ||
      jpeg[jpeg.length - 2] !== 255 || jpeg[jpeg.length - 1] !== 217) return false;
  for (let offset = 2; offset + 4 <= jpeg.length;) {
    if (jpeg[offset] !== 255) return false;
    const marker = jpeg[offset + 1];
    if (marker === 0xda || marker === 0xd9) return false;
    const size = jpeg.readUInt16BE(offset + 2);
    if (size < 2 || offset + 2 + size > jpeg.length) return false;
    if (marker === 0xc0 || marker === 0xc1 || marker === 0xc2) {
      if (size < 11) return false;
      const height = jpeg.readUInt16BE(offset + 5);
      const width = jpeg.readUInt16BE(offset + 7);
      return width > 0 && width === height && width <= 512;
    }
    offset += 2 + size;
  }
  return false;
}

export const breadCategoryPhotoBucket = "bread-category-images";

export function validateCategoryPhoto(value: unknown): string {
  const jpeg = typeof value === "string" && value.length <= 81920
    ? Buffer.from(value, "base64") : null;
  if (!jpeg || jpeg.toString("base64") !== value || !isCategoryThumbnail(jpeg)) {
    throw new AppError(400, "INVALID_CATEGORY_PHOTO",
      "Choose a valid bread photo and try again.");
  }
  return value as string;
}
