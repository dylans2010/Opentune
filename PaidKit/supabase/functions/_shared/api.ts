// Shared helpers for the versioned PaidKit API (pk-api). Server-side only.

import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  CLAIM_PATH, PRODUCTION_CREDENTIAL_NAME, claimCorsHeaders, constantTimeEqual, credentialVerifier,
  errorBody, generateCredentialKeyId, generateGenerationSecret, jwtIssuedAt, parseAllowedOrigins,
  parsePublicKeyBytes, parsePagination, sanitizeText, isStepUpFresh,
} from "./api_pure.ts";
import {
  DEFAULT_KEY_FORMAT, formatKey, hmacDigest, maskKey, validateKeyFormat,
  type KeyFormat,
} from "./paidkit.ts";
import {
  audit, clientIp, getConfig, rateLimit, readJson, requireAdmin, serviceClient,
  verifyAuth0User, type AdminIdentity, type Auth0Identity,
} from "./server.ts";

export const DEFAULT_KEY_PEPPER_ENV = "PK_KEY_PEPPER";
export const GENERATION_PEPPER_ENV = "PK_GENERATION_PEPPER";
export const WEBSITE_ORIGIN_ENV = "PK_WEBSITE_ORIGIN";

export function requestId(req: Request): string {
  return (req.headers.get("x-request-id") ?? "").trim().slice(0, 64) || crypto.randomUUID();
}

export function wantsClaimCors(path: string): boolean {
  return path === CLAIM_PATH;
}

export function allowedOrigins(): string[] {
  const configured = parseAllowedOrigins(Deno.env.get(WEBSITE_ORIGIN_ENV));
  // Production secure portal origin plus the public GitHub Pages entry point.
  const defaults = ["https://dylans2010.github.io", "https://listenify.app"];
  return configured.length > 0 ? configured : defaults;
}

export function corsHeadersFor(path: string, req: Request): Record<string, string> {
  if (!wantsClaimCors(path)) return {};
  return claimCorsHeaders(req.headers.get("origin"), allowedOrigins());
}

export function apiJson(
  body: unknown,
  status: number,
  path: string,
  req: Request,
  rid = requestId(req),
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeadersFor(path, req),
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Request-Id": rid,
      ...extraHeaders,
    },
  });
}

export function apiError(
  code: string,
  message: string,
  status: number,
  path: string,
  req: Request,
  rid = requestId(req),
  details?: Record<string, unknown>,
): Response {
  return apiJson(errorBody(code, message, rid, details), status, path, req, rid);
}

export function apiPreflight(path: string, req: Request): Response | null {
  if (req.method !== "OPTIONS") return null;
  if (!wantsClaimCors(path)) {
    return new Response(null, { status: 204, headers: { "Cache-Control": "no-store" } });
  }
  const headers = corsHeadersFor(path, req);
  return new Response(null, { status: 204, headers: { ...headers, "Cache-Control": "no-store" } });
}

export function limitApi(
  client: SupabaseClient,
  bucket: string,
  identifier: string,
  limit: number,
  windowSeconds: number,
): Promise<boolean> {
  return rateLimit(client, bucket, identifier, limit, windowSeconds);
}

export function readApiBody(req: Request): Promise<Record<string, unknown>> {
  const length = Number(req.headers.get("content-length") ?? "0");
  if (Number.isFinite(length) && length > 1_000_000) return Promise.resolve({});
  return readJson(req);
}

export function requireUser(req: Request): Promise<Auth0Identity | Response> {
  return verifyAuth0User(req);
}

export interface CredentialManagerIdentity extends AdminIdentity {
  stepUpIssuedAt: number;
}

/**
 * Credential-management permission: owner role plus a recent step-up token.
 * The step-up token is a fresh Supabase Auth access token for the same user in
 * X-PK-Step-Up-Token (for example after re-entering the administrator password).
 */
export async function requireCredentialManager(req: Request): Promise<CredentialManagerIdentity | Response> {
  const admin = await requireAdmin(req, "owner");
  if (admin instanceof Response) return admin;
  const stepUpToken = (req.headers.get("x-pk-step-up-token") ?? "").trim();
  if (!stepUpToken) {
    return apiError(
      "STEP_UP_REQUIRED",
      "Confirm your administrator identity again to manage production credentials.",
      403,
      "",
      req,
    );
  }
  const client = serviceClient();
  const { data, error } = await client.auth.getUser(stepUpToken);
  if (error || !data.user || data.user.id !== admin.userId) {
    return apiError("STEP_UP_REQUIRED", "The confirmation session is not valid for this administrator.", 403, "", req);
  }
  const iat = jwtIssuedAt(stepUpToken);
  if (!isStepUpFresh(iat)) {
    return apiError("STEP_UP_REQUIRED", "The confirmation session is too old. Confirm your identity again.", 403, "", req);
  }
  return { ...admin, stepUpIssuedAt: iat as number };
}

export async function writeAudit(
  client: SupabaseClient,
  admin: AdminIdentity | null,
  action: string,
  targetType: string | null,
  targetId: string | null,
  details: Record<string, unknown>,
): Promise<void> {
  await audit(client, admin, action, targetType, targetId, details);
}

export async function recordSecurityEvent(
  client: SupabaseClient,
  event: {
    accountId?: string | null;
    eventType: string;
    severity?: "info" | "low" | "medium" | "high" | "critical";
    deviceId?: string | null;
    licenseKeyId?: string | null;
    actor?: string | null;
    details?: Record<string, unknown>;
  },
): Promise<void> {
  try {
    await client.schema("pk_private").from("pk_security_events").insert({
      account_id: event.accountId ?? null,
      event_type: event.eventType,
      severity: event.severity ?? "info",
      device_id: event.deviceId ?? null,
      license_key_id: event.licenseKeyId ?? null,
      actor: event.actor ?? null,
      details: event.details ?? {},
    });
  } catch {
    // Security logging is best-effort and must never leak business data.
  }
}

export interface VerifiedGenerationCredential {
  credentialId: string;
  keyId: string;
  version: number;
}

/**
 * Verify X-PK-Generation-Key against the active private credential record.
 * Revocation is checked on every call; there is no positive cache.
 */
export async function verifyGenerationCredential(
  client: SupabaseClient,
  req: Request,
): Promise<VerifiedGenerationCredential | Response> {
  const secret = (req.headers.get("x-pk-generation-key") ?? "").trim();
  if (!secret) return apiError("GENERATION_CREDENTIAL_REQUIRED", "Missing server generation credential.", 401, "", req);
  const pepper = Deno.env.get(GENERATION_PEPPER_ENV);
  if (!pepper) return apiError("BACKEND_UNAVAILABLE", "Generation credential verification is not configured.", 503, "", req);
  const { data } = await client.schema("pk_private").from("pk_api_credentials")
    .select("id, key_id, version, secret_verifier, status, environment")
    .eq("name", PRODUCTION_CREDENTIAL_NAME)
    .eq("environment", "production")
    .eq("status", "active")
    .maybeSingle();
  if (!data?.secret_verifier) {
    return apiError("GENERATION_CREDENTIAL_REVOKED", "The generation credential is not active.", 401, "", req);
  }
  const expected = String(data.secret_verifier);
  const actual = await credentialVerifier(pepper, secret);
  if (!constantTimeEqual(expected, actual)) {
    return apiError("GENERATION_CREDENTIAL_INVALID", "The generation credential is not valid.", 401, "", req);
  }
  await client.schema("pk_private").from("pk_api_credentials")
    .update({ last_used_at: new Date().toISOString() })
    .eq("id", data.id);
  return { credentialId: String(data.id), keyId: String(data.key_id), version: Number(data.version) };
}

export function requestHash(value: unknown): string {
  const text = JSON.stringify(value ?? {});
  let hash = 2166136261;
  for (let i = 0; i < text.length; i++) {
    hash ^= text.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  return (hash >>> 0).toString(16).padStart(8, "0") + text.length.toString(16);
}

export interface IdempotencyResult {
  replay: Response | null;
  complete: (response: Response, body: unknown) => Promise<void>;
}

/** Durable idempotency for mutating API routes. */
export async function idempotency(
  client: SupabaseClient,
  scope: string,
  actorKey: string,
  req: Request,
  body: Record<string, unknown>,
  path: string,
): Promise<IdempotencyResult> {
  const key = (req.headers.get("x-idempotency-key") ?? "").trim().slice(0, 128) ||
    (typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim().slice(0, 128) : "");
  const noop: IdempotencyResult = { replay: null, complete: async () => {} };
  if (!key) return noop;
  const hash = requestHash(body);
  const { data: existing } = await client.schema("pk_private").from("pk_api_idempotency")
    .select("request_hash, status, status_code, response")
    .eq("scope", scope).eq("actor_key", actorKey).eq("idempotency_key", key).maybeSingle();
  if (existing) {
    if (existing.request_hash !== hash) {
      return {
        replay: apiError("IDEMPOTENCY_CONFLICT", "This idempotency key was used with a different request.", 409, path, req),
        complete: async () => {},
      };
    }
    if (existing.status === "completed") {
      const bodyOut = existing.response ?? { ok: true };
      return {
        replay: apiJson(bodyOut, Number(existing.status_code ?? 200), path, req),
        complete: async () => {},
      };
    }
    return {
      replay: apiError("REQUEST_IN_PROGRESS", "This request is still being processed. Retry shortly.", 409, path, req),
      complete: async () => {},
    };
  }
  const { error } = await client.schema("pk_private").from("pk_api_idempotency").insert({
    scope, actor_key: actorKey, idempotency_key: key, request_hash: hash, status: "in_progress",
  });
  if (error) {
    return {
      replay: apiError("REQUEST_IN_PROGRESS", "This request is already being processed. Retry shortly.", 409, path, req),
      complete: async () => {},
    };
  }
  return {
    replay: null,
    complete: async (response: Response, responseBody: unknown) => {
      let parsed: unknown = responseBody;
      try { parsed = await response.clone().json(); } catch { /* non-JSON */ }
      await client.schema("pk_private").from("pk_api_idempotency")
        .update({ status: "completed", status_code: response.status, response: parsed })
        .eq("scope", scope).eq("actor_key", actorKey).eq("idempotency_key", key);
    },
  };
}

export interface IssuedKey {
  id: string;
  key: string;
  masked_key: string;
}

/** Shared authoritative activation-key issuance used by admin/claim routes. */
export async function issueKeys(
  client: SupabaseClient,
  admin: AdminIdentity | null,
  options: {
    planId: string;
    quantity: number;
    format?: Partial<KeyFormat>;
    redeemBy?: string | null;
    durationDays?: number | null;
    lifetime?: boolean;
    maxRedemptions?: number;
    assignedAccount?: string | null;
    notes?: string | null;
    batchName?: string;
    allowRepeatAccount?: boolean;
    creationSource?: string;
    metadata?: Record<string, unknown>;
  },
): Promise<{ batchId: string; keys: IssuedKey[] }> {
  const pepper = Deno.env.get(DEFAULT_KEY_PEPPER_ENV);
  if (!pepper) throw new Error("KEY_GENERATION_NOT_CONFIGURED");
  const planId = options.planId;
  const quantity = options.quantity;
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > 500) throw new Error("INVALID_QUANTITY");
  const { data: plan } = await client.from("pk_plans").select("id, max_devices").eq("id", planId).maybeSingle();
  if (!plan) throw new Error("UNKNOWN_PLAN");

  const defaults = await getConfig<Partial<KeyFormat>>(client, "key_format_defaults", DEFAULT_KEY_FORMAT);
  const rawFormat = options.format ?? {};
  const format: KeyFormat = {
    prefix: String(rawFormat.prefix ?? defaults.prefix ?? DEFAULT_KEY_FORMAT.prefix).toUpperCase(),
    segmentLength: Number(rawFormat.segmentLength ?? defaults.segmentLength ?? DEFAULT_KEY_FORMAT.segmentLength),
    segmentCount: Number(rawFormat.segmentCount ?? defaults.segmentCount ?? DEFAULT_KEY_FORMAT.segmentCount),
    charset: String(rawFormat.charset ?? defaults.charset ?? DEFAULT_KEY_FORMAT.charset),
    minEntropyBits: Number(rawFormat.minEntropyBits ?? defaults.minEntropyBits ?? 80),
  };
  const formatProblem = validateKeyFormat(format);
  if (formatProblem) throw new Error(formatProblem);

  const batchName = options.batchName?.trim().slice(0, 160) || `Batch ${new Date().toISOString().slice(0, 10)}`;
  const { data: batch, error: batchError } = await client.schema("pk_private").from("pk_license_batches")
    .insert({
      name: batchName, plan_id: planId, prefix: format.prefix, segment_length: format.segmentLength,
      segment_count: format.segmentCount, charset: format.charset, quantity, created_by: admin?.userId ?? null,
      metadata: { generated: quantity },
    }).select("id").single();
  if (batchError || !batch) throw new Error("BACKEND_UNAVAILABLE");
  const batchId = String(batch.id);

  const plaintext: string[] = [];
  const seen = new Set<string>();
  const rows: Record<string, unknown>[] = [];
  let attempts = 0;
  const maxRedemptions = Math.max(
    Number(plan.max_devices ?? 1),
    Number.isInteger(options.maxRedemptions) ? Number(options.maxRedemptions) : 1,
  );
  while (rows.length < quantity && attempts < quantity * 4) {
    attempts += 1;
    const key = formatKey(format, planId);
    const digest = await hmacDigest(pepper, key);
    if (seen.has(digest)) continue;
    seen.add(digest);
    plaintext.push(key);
    rows.push({
      key_digest: digest, masked_key: maskKey(key), plan_id: planId, batch_id: batchId,
      redeem_by: options.redeemBy ?? null, duration_days: options.durationDays ?? null,
      is_lifetime: options.lifetime === true, max_redemptions: maxRedemptions,
      allow_repeat_account: options.allowRepeatAccount === true,
      assigned_account: options.assignedAccount ?? null, notes: options.notes ?? null,
      creation_source: options.creationSource ?? "admin",
      metadata: { batch_name: batchName, ...(options.metadata ?? {}) },
    });
  }
  if (rows.length < quantity) {
    await client.schema("pk_private").from("pk_license_batches").delete().eq("id", batchId);
    throw new Error("BACKEND_UNAVAILABLE");
  }
  for (let i = 0; i < rows.length; i += 200) {
    const chunk = rows.slice(i, i + 200);
    const { error } = await client.schema("pk_private").from("pk_license_keys").insert(chunk);
    if (error) {
      await client.schema("pk_private").from("pk_license_keys").delete().eq("batch_id", batchId);
      await client.schema("pk_private").from("pk_license_batches").delete().eq("id", batchId);
      throw new Error("BACKEND_UNAVAILABLE");
    }
  }
  const { data: stored, error: readError } = await client.schema("pk_private").from("pk_license_keys")
    .select("id, masked_key").eq("batch_id", batchId).order("created_at", { ascending: true });
  if (readError || !stored || stored.length !== plaintext.length) throw new Error("BACKEND_UNAVAILABLE");
  return {
    batchId,
    keys: stored.map((row, index) => ({ id: String(row.id), key: plaintext[index], masked_key: String(row.masked_key) })),
  };
}

/** Verify an Ed25519 device proof over a challenge nonce. */
export async function verifyDeviceSignature(
  publicKey: string,
  nonce: string,
  signatureBase64: string,
): Promise<boolean> {
  try {
    const keyBytes = parsePublicKeyBytes(publicKey);
    const key = await crypto.subtle.importKey("spki", keyBytes, { name: "Ed25519" }, false, ["verify"]);
    const sig = parsePublicKeyBytes(signatureBase64);
    const encoded = new TextEncoder().encode(nonce);
    const data = new Uint8Array(new ArrayBuffer(encoded.length));
    data.set(encoded);
    return await crypto.subtle.verify("Ed25519", key, sig, data);
  } catch {
    return false;
  }
}

export interface DeviceProofInput {
  deviceId: string;
  challengeId: string;
  signature: string;
}

export async function verifyDeviceProof(
  client: SupabaseClient,
  accountId: string,
  input: DeviceProofInput,
  purpose: "redeem" | "replace" | "remove",
): Promise<boolean> {
  const { data: challenge } = await client.schema("pk_private").from("pk_device_challenges")
    .select("id, account_id, device_id, purpose, nonce, expires_at, consumed_at")
    .eq("id", input.challengeId).maybeSingle();
  if (!challenge || challenge.consumed_at) return false;
  if (challenge.account_id !== accountId || challenge.device_id !== input.deviceId) return false;
  if (challenge.purpose !== purpose) return false;
  if (Date.parse(String(challenge.expires_at)) <= Date.now()) return false;
  const { data: registration } = await client.schema("pk_private").from("pk_device_registrations")
    .select("installation_public_key, status").eq("device_id", input.deviceId).eq("account_id", accountId).maybeSingle();
  if (!registration || registration.status !== "active") return false;
  return verifyDeviceSignature(String(registration.installation_public_key), String(challenge.nonce), input.signature);
}

export async function consumeDeviceChallenge(
  client: SupabaseClient,
  input: { challengeId: string; accountId: string; deviceId: string; purpose: "redeem" | "replace" | "remove" },
): Promise<boolean> {
  const { data, error } = await client.schema("pk_private").rpc("pk_consume_device_challenge", {
    p_challenge_id: input.challengeId,
    p_account_id: input.accountId,
    p_device_id: input.deviceId,
    p_purpose: input.purpose,
    p_now: new Date().toISOString(),
  });
  return !error && data === true;
}

export { generateCredentialKeyId, generateGenerationSecret, clientIp, getConfig, sanitizeText, parsePagination, serviceClient };
