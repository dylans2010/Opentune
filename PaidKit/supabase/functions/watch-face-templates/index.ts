import { preflight, json, errorResponse, CORS_HEADERS } from "../_shared/paidkit.ts";
import { serviceClient, requireAdmin, audit, readJson, clientIp, rateLimit } from "../_shared/server.ts";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

// WatchFaceKit native template distribution.
//
// Public read-only routes:
//   GET /v1/catalog?channel=production
//   GET /v1/templates/:id/v:version/download
//   GET /v1/templates/:id/v:version/preview
//
// Admin-only routes (Supabase Auth session + pk_admin_roles role >= admin):
//   POST /v1/admin/templates   { action: "list" | "upload-url" | "register" |
//                                "publish" | "deprecate" | "disable" | "revoke" |
//                                "mark-physical" | "preview-url", ... }
//
// No service-role key ever leaves this function. Only published/deprecated
// templates are visible to users. Integrity verification (SHA-256 + size) is
// recorded separately from physical-device validation, which an administrator
// must record explicitly after testing on real hardware.

const FUNCTION_SLUG = "/watch-face-templates";
const BUCKET = "watch-face-templates";
const MAX_TEMPLATE_BYTES = 20 * 1024 * 1024;
const MAX_PREVIEW_BYTES = 5 * 1024 * 1024;

const TEMPLATE_ID_RE = /^[A-Za-z0-9._-]{2,96}$/;
const FILE_NAME_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,95}\.watchface$/;
const PREVIEW_NAME_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,95}\.(png|jpg|jpeg)$/;
const SHA_RE = /^[0-9a-f]{64}$/;
const WATCHOS_RE = /^\d+\.\d+(\.\d+)?$/;
const CHANNEL_RE = /^[a-z0-9_-]{1,32}$/;
const PRESET_RE = /^com\.listenify\.face\.[a-z0-9]{2,40}$/;

const FACE_FAMILIES = new Set(["modular", "photos", "analog", "digital", "other"]);
const FAMILY_DIRS: Record<string, string> = {
  modular: "modular",
  photos: "photos",
  analog: "analog",
  digital: "other",
  other: "other",
};
const COMPLICATION_FAMILIES = new Set(["accessoryCircular", "accessoryRectangular", "accessoryInline", "accessoryCorner"]);
const WATCH_MODELS = new Set([
  "series4", "series5", "se1", "series6", "series7", "se2", "series8", "ultra1", "series9", "ultra2",
]);
const CUSTOMIZATION_OPTIONS = new Set([
  "primaryColor", "secondaryColor", "accentColor", "backgroundColor", "artworkSelection", "artworkCropping",
  "artworkPosition", "imageBrightness", "imageContrast", "blurIntensity", "gradientAppearance",
  "backgroundOverlays", "typographyPresets", "clockPositioning", "clockStyles", "complicationVisibility",
  "complicationPlacement", "dynamicArtwork",
]);
const CUSTOMIZATION_SUPPORT = new Set([
  "nativeConfiguration", "templateVariant", "manualWatchApp", "listenifyOnly", "unsupported",
]);

function routePath(url: URL): string {
  let path = url.pathname;
  const index = path.indexOf(FUNCTION_SLUG);
  if (index >= 0) path = path.slice(index + FUNCTION_SLUG.length);
  path = path.replace(/\/+$/, "");
  return path === "" ? "/" : path;
}

async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function safeStoragePath(raw: unknown, prefix: "native/" | "previews/"): string | null {
  if (typeof raw !== "string") return null;
  const value = raw.trim();
  if (value.length < 8 || value.length > 240) return null;
  if (!value.startsWith(prefix)) return null;
  if (value.includes("..") || value.includes("//") || value.startsWith("/") || value.endsWith("/")) return null;
  if (!/^[A-Za-z0-9._/-]+$/.test(value)) return null;
  return value;
}

function rowToDescriptor(row: Record<string, unknown>): Record<string, unknown> | null {
  const presetIds = Array.isArray(row.preset_ids) ? (row.preset_ids as string[]).filter((id) => PRESET_RE.test(id)) : [];
  if (presetIds.length === 0) return null;
  if (typeof row.sha256 !== "string" || !SHA_RE.test(row.sha256)) return null;
  if (typeof row.storage_path !== "string" || !row.storage_path.startsWith("native/")) return null;
  const size = Number(row.file_size_bytes ?? 0);
  if (!Number.isFinite(size) || size <= 0 || size > MAX_TEMPLATE_BYTES) return null;
  return {
    id: row.id,
    presetID: presetIds[0],
    displayName: row.display_name,
    fileName: row.file_name,
    fileSizeBytes: size,
    origin: "downloaded",
    validatedAt: row.updated_at ?? new Date(0).toISOString(),
    presetIDs: presetIds,
    faceFamily: row.face_family,
    resourceVersion: Number(row.version),
    minimumWatchOSVersion: row.minimum_watchos_version ?? "9.0",
    supportedModels: Array.isArray(row.supported_models) ? row.supported_models : null,
    supportedComplicationFamilies: Array.isArray(row.supported_complication_families) ? row.supported_complication_families : [],
    distributionSource: "remote",
    sha256: row.sha256,
    previewAssetName: row.preview_asset_name ?? null,
    customizationCapabilities: Array.isArray(row.customization_capabilities) ? row.customization_capabilities : [],
    validationStatus: "unvalidated",
    restrictions: isPlainObject(row.restrictions) ? row.restrictions : {
      requiresAppStoreDistribution: false,
      requiresPhysicalDeviceValidation: true,
      notes: [],
    },
    releaseStatus: row.release_status,
    releaseChannel: row.release_channel,
  };
}

async function catalogResponse(client: SupabaseClient, url: URL, req: Request): Promise<Response> {
  const channel = (url.searchParams.get("channel") ?? "production").trim();
  if (!CHANNEL_RE.test(channel)) return errorResponse("INVALID_REQUEST", "Invalid release channel.", 400);
  const limited = await rateLimit(client, "watch-face-templates-catalog", clientIp(req), 120, 60);
  if (!limited) return errorResponse("RATE_LIMITED", "Too many template catalog requests. Try again shortly.", 429);

  const { data, error } = await client
    .schema("pk_private")
    .from("watch_face_templates")
    .select("*")
    .in("release_status", ["published", "deprecated"])
    .eq("release_channel", channel)
    .order("id", { ascending: true })
    .order("version", { ascending: false });
  if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load the watch face template catalog.", 503);

  const templates = (data ?? [])
    .map((row) => rowToDescriptor(row as Record<string, unknown>))
    .filter((item): item is Record<string, unknown> => item !== null);

  return json({
    ok: true,
    schemaVersion: 1,
    channel,
    generatedAt: new Date().toISOString(),
    templates,
  });
}

async function downloadResponse(client: SupabaseClient, id: string, version: number, wantPreview: boolean, req: Request): Promise<Response> {
  if (!TEMPLATE_ID_RE.test(id) || !Number.isInteger(version) || version <= 0) {
    return errorResponse("INVALID_REQUEST", "Invalid template identifier or version.", 400);
  }
  const limited = await rateLimit(client, "watch-face-templates-download", req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "unknown", wantPreview ? 180 : 90, 60);
  if (!limited) return errorResponse("RATE_LIMITED", "Too many template downloads. Try again shortly.", 429);

  const { data, error } = await client
    .schema("pk_private")
    .from("watch_face_templates")
    .select("*")
    .eq("id", id)
    .eq("version", version)
    .maybeSingle();
  if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load the template.", 503);
  if (!data || !["published", "deprecated"].includes(String(data.release_status))) {
    return errorResponse("TEMPLATE_NOT_FOUND", "This watch face template is not available.", 404);
  }

  if (wantPreview) {
    if (!data.preview_storage_path) {
      return errorResponse("PREVIEW_NOT_FOUND", "This template has no preview image.", 404);
    }
    const { data: blob, error: previewError } = await client.storage.from(BUCKET).download(String(data.preview_storage_path));
    if (previewError || !blob) return errorResponse("PREVIEW_NOT_FOUND", "This template has no preview image.", 404);
    const bytes = new Uint8Array(await blob.arrayBuffer());
    if (bytes.byteLength === 0 || bytes.byteLength > MAX_PREVIEW_BYTES) {
      return errorResponse("PREVIEW_NOT_FOUND", "This template has no preview image.", 404);
    }
    const lower = String(data.preview_storage_path).toLowerCase();
    const contentType = lower.endsWith(".png") ? "image/png" : "image/jpeg";
    return new Response(bytes, {
      status: 200,
      headers: { ...CORS_HEADERS, "Content-Type": contentType, "Cache-Control": "public, max-age=300" },
    });
  }

  const { data: blob, error: storageError } = await client.storage.from(BUCKET).download(String(data.storage_path));
  if (storageError || !blob) {
    return errorResponse("TEMPLATE_NOT_FOUND", "The template file is not available.", 404);
  }
  const bytes = new Uint8Array(await blob.arrayBuffer());
  if (bytes.byteLength === 0 || bytes.byteLength > MAX_TEMPLATE_BYTES) {
    return errorResponse("TEMPLATE_INTEGRITY_ERROR", "The stored template failed its integrity check.", 503);
  }
  const checksum = await sha256Hex(bytes);
  if (checksum !== String(data.sha256)) {
    return errorResponse("TEMPLATE_INTEGRITY_ERROR", "The stored template failed its integrity check.", 503);
  }
  const fileName = String(data.file_name ?? "Listenify.watchface").replace(/["\r\n]/g, "");
  return new Response(bytes, {
    status: 200,
    headers: {
      ...CORS_HEADERS,
      "Content-Type": "application/octet-stream",
      "Content-Length": String(bytes.byteLength),
      "Content-Disposition": `attachment; filename="${fileName}"`,
      "Cache-Control": "public, max-age=300",
      "ETag": `"${checksum}"`,
    },
  });
}

function parseComplicationFamilies(raw: unknown): string[] | null {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw)) return null;
  const out: string[] = [];
  for (const item of raw) {
    if (typeof item !== "string" || !COMPLICATION_FAMILIES.has(item)) return null;
    if (!out.includes(item)) out.push(item);
  }
  return out;
}

function parseSupportedModels(raw: unknown): { ok: true; value: string[] | null } | { ok: false } {
  if (raw === undefined || raw === null) return { ok: true, value: null };
  if (!Array.isArray(raw)) return { ok: false };
  const out: string[] = [];
  for (const item of raw) {
    if (typeof item !== "string" || !WATCH_MODELS.has(item)) return { ok: false };
    if (!out.includes(item)) out.push(item);
  }
  return { ok: true, value: out.length > 0 ? out : null };
}

function parseCustomizationCapabilities(raw: unknown): Record<string, unknown>[] | null {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw) || raw.length > 30) return null;
  const out: Record<string, unknown>[] = [];
  for (const item of raw) {
    if (!isPlainObject(item)) return null;
    const option = String(item.option ?? "");
    const support = String(item.support ?? "");
    if (!CUSTOMIZATION_OPTIONS.has(option) || !CUSTOMIZATION_SUPPORT.has(support)) return null;
    const detail = typeof item.detail === "string" ? item.detail.trim().slice(0, 300) : undefined;
    out.push(detail ? { option, support, detail } : { option, support });
  }
  return out;
}

function parseRestrictions(raw: unknown): Record<string, unknown> {
  const input = isPlainObject(raw) ? raw : {};
  const notes = Array.isArray(input.notes)
    ? input.notes.filter((n): n is string => typeof n === "string").slice(0, 10).map((n) => n.trim().slice(0, 500)).filter((n) => n.length > 0)
    : [];
  return {
    requiresAppStoreDistribution: input.requiresAppStoreDistribution === true,
    requiresPhysicalDeviceValidation: input.requiresPhysicalDeviceValidation !== false,
    notes,
  };
}

async function adminRoute(req: Request, client: SupabaseClient): Promise<Response> {
  const admin = await requireAdmin(req, "admin");
  if (admin instanceof Response) return admin;
  const body = await readJson(req);
  const action = typeof body.action === "string" ? body.action : "";

  if (action === "list") {
    const { data, error } = await client
      .schema("pk_private")
      .from("watch_face_templates")
      .select("*")
      .order("id", { ascending: true })
      .order("version", { ascending: false });
    if (error) return errorResponse("BACKEND_UNAVAILABLE", "Could not load watch face templates.", 503);
    return json({ ok: true, templates: data ?? [] });
  }

  if (action === "upload-url") {
    const id = String(body.templateId ?? "").trim();
    const version = Number(body.version);
    const kind = body.kind === "preview" ? "preview" : "template";
    const family = String(body.faceFamily ?? "other");
    const fileName = String(body.fileName ?? "").trim();
    if (!TEMPLATE_ID_RE.test(id) || !Number.isInteger(version) || version <= 0 || version > 100000) {
      return errorResponse("INVALID_REQUEST", "Provide a valid template id and version.", 400);
    }
    if (!FACE_FAMILIES.has(family)) return errorResponse("INVALID_REQUEST", "Unknown face family.", 400);
    const safeName = kind === "preview"
      ? (PREVIEW_NAME_RE.test(fileName) ? fileName : null)
      : (FILE_NAME_RE.test(fileName) ? fileName : null);
    if (!safeName) {
      return errorResponse(
        "INVALID_REQUEST",
        kind === "preview" ? "Preview file must be a .png, .jpg or .jpeg image." : "Template file must be a .watchface file.",
        400,
      );
    }
    const path = kind === "preview"
      ? `previews/${FAMILY_DIRS[family]}/${id}/v${version}/${safeName}`
      : `native/${FAMILY_DIRS[family]}/${id}/v${version}/${safeName}`;
    const { data, error } = await client.storage.from(BUCKET).createSignedUploadUrl(path, { upsert: true });
    if (error || !data) return errorResponse("BACKEND_UNAVAILABLE", "Could not prepare the upload.", 503);
    await audit(client, admin, "watch_face_template.upload_url", "watch_face_template", `${id}@${version}`, { kind, path });
    return json({ ok: true, bucket: BUCKET, path, token: data.token, signed_url: data.signedUrl });
  }

  if (action === "register") {
    const id = String(body.templateId ?? "").trim();
    const version = Number(body.version);
    const displayName = String(body.displayName ?? "").trim().slice(0, 120);
    const faceFamily = String(body.faceFamily ?? "");
    const fileName = String(body.fileName ?? "").trim();
    const fileSizeBytes = Number(body.fileSizeBytes);
    const sha256 = String(body.sha256 ?? "").trim().toLowerCase();
    const minimumWatchOS = String(body.minimumWatchOSVersion ?? "9.0").trim();
    const releaseChannel = String(body.releaseChannel ?? "production").trim();
    const storagePath = safeStoragePath(body.storagePath, "native/");
    const previewPathRaw = body.previewStoragePath;
    const previewStoragePath = previewPathRaw === undefined || previewPathRaw === null || previewPathRaw === ""
      ? null
      : safeStoragePath(previewPathRaw, "previews/");
    const previewAssetNameRaw = body.previewAssetName;
    const previewAssetName = previewAssetNameRaw === undefined || previewAssetNameRaw === null || previewAssetNameRaw === ""
      ? null
      : String(previewAssetNameRaw).trim();

    if (!TEMPLATE_ID_RE.test(id)) return errorResponse("INVALID_REQUEST", "Template id must be 2–96 letters, digits, dots, dashes or underscores.", 400);
    if (!Number.isInteger(version) || version <= 0 || version > 100000) return errorResponse("INVALID_REQUEST", "Version must be a positive whole number.", 400);
    if (!displayName) return errorResponse("INVALID_REQUEST", "Display name is required.", 400);
    if (!FACE_FAMILIES.has(faceFamily)) return errorResponse("INVALID_REQUEST", "Unknown face family.", 400);
    if (!FILE_NAME_RE.test(fileName)) return errorResponse("INVALID_REQUEST", "File name must be a safe .watchface name.", 400);
    if (!Number.isInteger(fileSizeBytes) || fileSizeBytes <= 0 || fileSizeBytes > MAX_TEMPLATE_BYTES) {
      return errorResponse("INVALID_REQUEST", "File size is out of range.", 400);
    }
    if (!SHA_RE.test(sha256)) return errorResponse("INVALID_REQUEST", "SHA-256 must be 64 lower-case hex characters.", 400);
    if (!WATCHOS_RE.test(minimumWatchOS)) return errorResponse("INVALID_REQUEST", "Minimum watchOS version is not valid.", 400);
    if (!CHANNEL_RE.test(releaseChannel)) return errorResponse("INVALID_REQUEST", "Invalid release channel.", 400);
    if (!storagePath) return errorResponse("INVALID_REQUEST", "Storage path is not valid.", 400);
    if (previewPathRaw !== undefined && previewPathRaw !== null && previewPathRaw !== "" && !previewStoragePath) {
      return errorResponse("INVALID_REQUEST", "Preview storage path is not valid.", 400);
    }
    if (previewAssetName && !/^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$/.test(previewAssetName)) {
      return errorResponse("INVALID_REQUEST", "Preview asset name is not valid.", 400);
    }
    const presetIdsRaw = Array.isArray(body.presetIds) ? body.presetIds : [];
    const presetIds: string[] = [];
    for (const item of presetIdsRaw) {
      if (typeof item !== "string" || !PRESET_RE.test(item)) {
        return errorResponse("INVALID_REQUEST", "Preset ids must be Listenify preset identifiers (com.listenify.face.*).", 400);
      }
      if (!presetIds.includes(item)) presetIds.push(item);
    }
    if (presetIds.length === 0 || presetIds.length > 25) {
      return errorResponse("INVALID_REQUEST", "Assign at least one Listenify preset.", 400);
    }
    const models = parseSupportedModels(body.supportedModels);
    if (!models.ok) return errorResponse("INVALID_REQUEST", "supportedModels contains an unknown Apple Watch model.", 400);
    const complications = parseComplicationFamilies(body.supportedComplicationFamilies);
    if (complications === null) return errorResponse("INVALID_REQUEST", "supportedComplicationFamilies contains an unknown family.", 400);
    const capabilities = parseCustomizationCapabilities(body.customizationCapabilities);
    if (capabilities === null) return errorResponse("INVALID_REQUEST", "customizationCapabilities is not valid.", 400);
    const restrictions = parseRestrictions(body.restrictions);

    const { data: existing, error: existingError } = await client
      .schema("pk_private")
      .from("watch_face_templates")
      .select("*")
      .eq("id", id)
      .eq("version", version)
      .maybeSingle();
    if (existingError) return errorResponse("BACKEND_UNAVAILABLE", "Could not check existing template versions.", 503);
    if (existing && existing.release_status === "published" && existing.sha256 !== sha256) {
      return errorResponse("VERSION_IMMUTABLE", "Published template versions cannot be replaced. Register a new version instead.", 409);
    }
    if (existing && existing.release_status === "revoked") {
      return errorResponse("VERSION_REVOKED", "Revoked template versions cannot be restored. Register a new version instead.", 409);
    }
    if (existing && String(existing.storage_path) !== storagePath && existing.release_status === "published") {
      return errorResponse("VERSION_IMMUTABLE", "Published template files cannot be replaced.", 409);
    }

    // Integrity verification: the uploaded bytes must match the checksum and
    // size being registered. This does NOT validate the face on hardware.
    const { data: blob, error: storageError } = await client.storage.from(BUCKET).download(storagePath);
    if (storageError || !blob) return errorResponse("UPLOAD_MISSING", "Upload the template file before registering it.", 400);
    const bytes = new Uint8Array(await blob.arrayBuffer());
    if (bytes.byteLength !== fileSizeBytes) {
      return errorResponse("INTEGRITY_MISMATCH", "The uploaded file size does not match the registered size.", 400);
    }
    if (await sha256Hex(bytes) !== sha256) {
      return errorResponse("INTEGRITY_MISMATCH", "The uploaded file checksum does not match the registered SHA-256.", 400);
    }
    if (previewStoragePath) {
      const { data: previewBlob, error: previewError } = await client.storage.from(BUCKET).download(previewStoragePath);
      if (previewError || !previewBlob) {
        return errorResponse("UPLOAD_MISSING", "Upload the preview image before registering it.", 400);
      }
      const previewBytes = new Uint8Array(await previewBlob.arrayBuffer());
      if (previewBytes.byteLength === 0 || previewBytes.byteLength > MAX_PREVIEW_BYTES) {
        return errorResponse("INVALID_REQUEST", "The uploaded preview image is empty or too large.", 400);
      }
    }

    const now = new Date().toISOString();
    const sameFile = Boolean(existing && existing.sha256 === sha256);
    const row = {
      id,
      version,
      display_name: displayName,
      preset_ids: presetIds,
      face_family: faceFamily,
      file_name: fileName,
      file_size_bytes: fileSizeBytes,
      sha256,
      minimum_watchos_version: minimumWatchOS,
      supported_models: models.value,
      supported_complication_families: complications,
      preview_asset_name: previewAssetName,
      customization_capabilities: capabilities,
      restrictions,
      release_status: existing?.release_status ?? "draft",
      release_channel: releaseChannel,
      storage_bucket: BUCKET,
      storage_path: storagePath,
      preview_storage_path: previewStoragePath,
      mime_type: "application/vnd.apple.watchface",
      integrity_verified_at: now,
      physical_validated_at: sameFile ? (existing?.physical_validated_at ?? null) : null,
      physical_validation_notes: sameFile ? (existing?.physical_validation_notes ?? null) : null,
      created_by: existing?.created_by ?? admin.userId,
      updated_by: admin.userId,
      updated_at: now,
      published_at: existing?.published_at ?? null,
    };
    const { data: saved, error: saveError } = await client
      .schema("pk_private")
      .from("watch_face_templates")
      .upsert(row, { onConflict: "id,version" })
      .select("*")
      .maybeSingle();
    if (saveError || !saved) return errorResponse("BACKEND_UNAVAILABLE", "Could not register the template.", 503);
    await audit(client, admin, "watch_face_template.registered", "watch_face_template", `${id}@${version}`, {
      sha256,
      file_size_bytes: fileSizeBytes,
      release_status: saved.release_status,
    });
    return json({ ok: true, template: saved });
  }

  const id = String(body.templateId ?? "").trim();
  const version = Number(body.version);
  if (!TEMPLATE_ID_RE.test(id) || !Number.isInteger(version) || version <= 0) {
    return errorResponse("INVALID_REQUEST", "Provide a valid template id and version.", 400);
  }

  if (action === "preview-url") {
    const { data } = await client
      .schema("pk_private")
      .from("watch_face_templates")
      .select("preview_storage_path")
      .eq("id", id)
      .eq("version", version)
      .maybeSingle();
    if (!data?.preview_storage_path) return errorResponse("NOT_FOUND", "This template has no preview image.", 404);
    const { data: signed, error } = await client.storage.from(BUCKET).createSignedUrl(String(data.preview_storage_path), 300);
    if (error || !signed?.signedUrl) return errorResponse("BACKEND_UNAVAILABLE", "Could not open the preview image.", 503);
    return json({ ok: true, url: signed.signedUrl });
  }

  const { data: existing, error: readError } = await client
    .schema("pk_private")
    .from("watch_face_templates")
    .select("*")
    .eq("id", id)
    .eq("version", version)
    .maybeSingle();
  if (readError) return errorResponse("BACKEND_UNAVAILABLE", "Could not load the template.", 503);
  if (!existing) return errorResponse("NOT_FOUND", "Template version not found.", 404);

  const now = new Date().toISOString();

  if (action === "publish") {
    if (!existing.integrity_verified_at) {
      return errorResponse("INTEGRITY_REQUIRED", "Register and verify the template file before publishing.", 409);
    }
    // Re-verify stored bytes so a damaged or replaced object cannot be published.
    const { data: blob, error: storageError } = await client.storage.from(BUCKET).download(String(existing.storage_path));
    if (storageError || !blob) return errorResponse("UPLOAD_MISSING", "The stored template file is missing.", 409);
    const bytes = new Uint8Array(await blob.arrayBuffer());
    if (bytes.byteLength !== Number(existing.file_size_bytes) || await sha256Hex(bytes) !== String(existing.sha256)) {
      return errorResponse("INTEGRITY_MISMATCH", "The stored template file no longer matches its registered checksum. Register it again.", 409);
    }
    const { data: updated, error } = await client
      .schema("pk_private")
      .from("watch_face_templates")
      .update({ release_status: "published", published_at: now, updated_by: admin.userId, updated_at: now })
      .eq("id", id)
      .eq("version", version)
      .select("*")
      .maybeSingle();
    if (error || !updated) return errorResponse("BACKEND_UNAVAILABLE", "Could not publish the template.", 503);
    await audit(client, admin, "watch_face_template.published", "watch_face_template", `${id}@${version}`, { sha256: existing.sha256 });
    return json({ ok: true, template: updated });
  }

  if (action === "deprecate" || action === "disable" || action === "revoke") {
    if (action === "deprecate" && existing.release_status !== "published") {
      return errorResponse("INVALID_STATE", "Only published templates can be deprecated.", 409);
    }
    const nextStatus = action === "revoke" ? "revoked" : action === "disable" ? "draft" : "deprecated";
    const { data: updated, error } = await client
      .schema("pk_private")
      .from("watch_face_templates")
      .update({ release_status: nextStatus, updated_by: admin.userId, updated_at: now })
      .eq("id", id)
      .eq("version", version)
      .select("*")
      .maybeSingle();
    if (error || !updated) return errorResponse("BACKEND_UNAVAILABLE", "Could not update the template status.", 503);
    await audit(client, admin, `watch_face_template.${action}`, "watch_face_template", `${id}@${version}`, {
      previous_status: existing.release_status,
      release_status: nextStatus,
    });
    return json({ ok: true, template: updated });
  }

  if (action === "mark-physical") {
    const validated = body.validated === true;
    const notes = typeof body.notes === "string" ? body.notes.trim().slice(0, 2000) : "";
    const { data: updated, error } = await client
      .schema("pk_private")
      .from("watch_face_templates")
      .update({
        physical_validated_at: validated ? now : null,
        physical_validation_notes: validated ? (notes || "Checked on physical Apple Watch.") : null,
        updated_by: admin.userId,
        updated_at: now,
      })
      .eq("id", id)
      .eq("version", version)
      .select("*")
      .maybeSingle();
    if (error || !updated) return errorResponse("BACKEND_UNAVAILABLE", "Could not update physical validation.", 503);
    await audit(client, admin, "watch_face_template.physical_validation", "watch_face_template", `${id}@${version}`, {
      validated,
      notes: validated ? notes : null,
    });
    return json({ ok: true, template: updated });
  }

  return errorResponse("INVALID_REQUEST", "Unknown action.", 400);
}

Deno.serve(async (req) => {
  const pre = preflight(req);
  if (pre) return pre;
  try {
    const url = new URL(req.url);
    const path = routePath(url);
    const client = serviceClient();

    if (path === "/v1/catalog") {
      if (req.method !== "GET") return errorResponse("METHOD_NOT_ALLOWED", "Use GET for the catalog.", 405);
      return await catalogResponse(client, url, req);
    }

    const templateMatch = path.match(/^\/v1\/templates\/([A-Za-z0-9._-]{2,96})\/v(\d{1,6})\/(download|preview)$/);
    if (templateMatch) {
      if (req.method !== "GET") return errorResponse("METHOD_NOT_ALLOWED", "Use GET to download templates.", 405);
      return await downloadResponse(client, templateMatch[1], Number(templateMatch[2]), templateMatch[3] === "preview", req);
    }

    if (path === "/v1/admin/templates") {
      if (req.method !== "POST") return errorResponse("METHOD_NOT_ALLOWED", "Use POST for admin template actions.", 405);
      return await adminRoute(req, client);
    }

    return errorResponse("NOT_FOUND", "Unknown template endpoint.", 404);
  } catch {
    return errorResponse("BACKEND_UNAVAILABLE", "Could not process the watch face template request.", 503);
  }
});
