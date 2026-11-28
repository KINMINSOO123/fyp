import { supabaseAdmin } from "../../config/supabase.js";

export const profilePhotoBucket = "profile-photos";

export async function signProfilePhotos(paths: string[]): Promise<Map<string, string>> {
  if (paths.length === 0) return new Map();
  try {
    const { data } = await supabaseAdmin.storage.from(profilePhotoBucket)
      .createSignedUrls(paths, 3600);
    return new Map((data ?? []).flatMap(({ path, signedUrl }) =>
      path && signedUrl ? [[path, signedUrl] as const] : []));
  } catch {
    return new Map();
  }
}
