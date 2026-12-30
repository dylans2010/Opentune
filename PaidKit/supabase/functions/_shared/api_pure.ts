// Pure helpers for the versioned pk-api router. No database or network access.

export const API_VERSION = "v1";
export const API_PREFIX = "/pk-api/v1";
export const PRODUCTION_CREDENTIAL_NAME = "PRODUCTION_GENERATION_KEY";
export const CLAIM_PATH = "/me/fulfillment/claim";

export interface ApiErrorBody {
  ok: false;
  error: { code: string; message: string; request_id?: string; details?: Record<string, unknown> };
}

export function errorBody(code: string, message: string, requestId?: string, details?: Record<string, unknown>): ApiErrorBody {
  return { ok: false, error: { code, message, ...(requestId ? { request_id: requestId } : {}), ...(details ? { details } : {}) } };
}

/** Extract the API-relative path from the function URL pathname. */
export function apiRelativePath(pathname: string): string {
  let path = pathname.replace(/\/+$/, "");
  const markers = ["/functions/v1/pk-api", "/pk-api"];
  for (const marker of markers) {
    const index = path.indexOf(marker);
    if (index >= 0) {
      path = path.slice(index + marker.length);
      break;
    }
  }
  const v = path.match(/^\/v(\d+)(\/.*)?$/);
  if (v) path = v[2] ?? "";
  if (!path.startsWith("/")) path = `/${path}`;
  return path === "/" ? "/" : path;
}

export function routeSegments(path: string): string[] {
  return path.split("/").filter(Boolean).map((part) => decodeURIComponent(part));
}

function b64url(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function hex(bytes: Uint8Array): string {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** Generate a high-entropy generation credential. The plaintext is returned once. */
export function generateGenerationSecret(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return `pkgen_${b64url(bytes)}`;
}

/** Non-secret credential identifier, safe to store and display. */
export function generateCredentialKeyId(): string {
  const bytes = new Uint8Array(12);
  crypto.getRandomValues(bytes);
  return `pkcred_${hex(bytes)}`;
}

/** HMAC-SHA-256 verifier for a server-only API credential. */
export async function credentialVerifier(pepper: string, secret: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", enc.encode(pepper), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(secret));
  return hex(new Uint8Array(sig));
}

export function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/** Exact-origin allowlist for the optional direct browser claim route. */
export function claimCorsHeaders(origin: string | null, allowedOrigins: string[]): Record<string, string> {
  const headers: Record<string, string> = {
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-idempotency-key, x-request-id",
    "Access-Control-Max-Age": "600",
    "Vary": "Origin",
  };
  if (origin && allowedOrigins.includes(origin)) headers["Access-Control-Allow-Origin"] = origin;
  return headers;
}

export function parseAllowedOrigins(value: string | undefined): string[] {
  if (!value) return [];
  return value.split(",").map((origin) => origin.trim().replace(/\/+$/, "")).filter(Boolean);
}

export function isStepUpFresh(issuedAtSeconds: unknown, nowMs = Date.now(), maxAgeSeconds = 600): boolean {
  if (typeof issuedAtSeconds !== "number" || !Number.isFinite(issuedAtSeconds)) return false;
  const age = Math.floor(nowMs / 1000) - issuedAtSeconds;
  return age >= 0 && age <= maxAgeSeconds;
}

/** Decode a JWT payload without verifying it (caller must verify the token first). */
export function jwtIssuedAt(token: string): number | null {
  try {
    const part = token.split(".")[1];
    if (!part) return null;
    const pad = part.length % 4 === 0 ? "" : "=".repeat(4 - (part.length % 4));
    const json = JSON.parse(atob(part.replace(/-/g, "+").replace(/_/g, "/") + pad)) as Record<string, unknown>;
    return typeof json.iat === "number" ? json.iat : null;
  } catch {
    return null;
  }
}

export function sanitizeText(value: unknown, maxLength: number): string | null {
  if (typeof value !== "string") return null;
  let cleaned = "";
  for (const ch of value) {
    const code = ch.charCodeAt(0);
    cleaned += code < 32 || code === 127 ? " " : ch;
  }
  const text = cleaned.trim().slice(0, maxLength);
  return text || null;
}

export function parsePagination(body: Record<string, unknown>): { limit: number; offset: number } {
  const rawLimit = Number(body.limit ?? 50);
  const rawOffset = Number(body.offset ?? 0);
  const limit = Number.isFinite(rawLimit) ? Math.min(200, Math.max(1, Math.trunc(rawLimit))) : 50;
  const offset = Number.isFinite(rawOffset) ? Math.max(0, Math.trunc(rawOffset)) : 0;
  return { limit, offset };
}

/** Base64 (or PEM/base64url) SPKI public key to bytes, for Ed25519 proof checks. */
export function parsePublicKeyBytes(value: string): Uint8Array<ArrayBuffer> {
  const trimmed = value.trim();
  let b64 = trimmed;
  if (trimmed.startsWith("-----")) b64 = trimmed.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  else b64 = trimmed.replace(/\s+/g, "").replace(/-/g, "+").replace(/_/g, "/");
  const pad = b64.length % 4 === 0 ? "" : "=".repeat(4 - (b64.length % 4));
  const bin = atob(b64 + pad);
  const out = new Uint8Array(new ArrayBuffer(bin.length));
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export const PLAN_RANK: Record<string, number> = {
  free: 0,
  plus: 1,
  pro: 2,
  premium: 3,
  unlimited: 4,
  one: 5,
};

export function planRank(planId: string): number {
  return PLAN_RANK[planId] ?? 0;
}
