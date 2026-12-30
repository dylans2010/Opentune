// PaidKit shared Edge Function helpers. Pure helpers are exported for unit tests.

export const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-idempotency-key, x-request-id",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

export function errorResponse(code: string, message: string, status = 400, extra: Record<string, unknown> = {}): Response {
  return json({ ok: false, error: { code, message, ...extra } }, status);
}

export function preflight(req: Request): Response | null {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  return null;
}

/** Normalize a user-submitted activation key: uppercase, canonical dashes, no whitespace. */
export function normalizeKey(raw: string): string {
  return raw
    .normalize("NFKC")
    .toUpperCase()
    .replace(/[\u2010-\u2015\u2212]/g, "-")
    .replace(/[\s]+/g, "-")
    .replace(/-+/g, "-")
    .replace(/^-|-$/g, "");
}

/** Canonical digest input: the normalized key without separators. */
export function digestInput(normalizedKey: string): string {
  return normalizedKey.replace(/-/g, "");
}

/** Unbiased cryptographically secure sampling from an alphabet. */
export function randomFromAlphabet(alphabet: string, length: number): string {
  if (alphabet.length < 2 || alphabet.length > 256) throw new Error("Invalid alphabet");
  const max = 256 - (256 % alphabet.length);
  const out: string[] = [];
  const buffer = new Uint8Array(length * 2 + 16);
  while (out.length < length) {
    crypto.getRandomValues(buffer);
    for (const byte of buffer) {
      if (out.length >= length) break;
      if (byte >= max) continue;
      out.push(alphabet[byte % alphabet.length]);
    }
  }
  return out.join("");
}

export interface KeyFormat {
  prefix: string;
  segmentLength: number;
  segmentCount: number;
  charset: string;
  minEntropyBits?: number;
}

export const DEFAULT_KEY_FORMAT: KeyFormat = {
  prefix: "LSTN",
  segmentLength: 4,
  segmentCount: 4,
  charset: "ABCDEFGHJKLMNPQRSTUVWXYZ23456789",
  minEntropyBits: 80,
};

export const MAX_KEY_FORMAT_ENTROPY = 160;

export function keyEntropyBits(format: Pick<KeyFormat, "segmentLength" | "segmentCount" | "charset">): number {
  return format.segmentLength * format.segmentCount * Math.log2(format.charset.length || 1);
}

export function validateKeyFormat(format: KeyFormat): string | null {
  if (!/^[A-Z0-9]{2,12}$/.test(format.prefix)) return "Prefix must be 2–12 uppercase letters or digits.";
  if (!Number.isInteger(format.segmentLength) || format.segmentLength < 4 || format.segmentLength > 12) {
    return "Segment length must be between 4 and 12.";
  }
  if (!Number.isInteger(format.segmentCount) || format.segmentCount < 2 || format.segmentCount > 8) {
    return "Segment count must be between 2 and 8.";
  }
  if (typeof format.charset !== "string" || format.charset.length < 16 || format.charset.length > 64) {
    return "Character set must contain 16–64 characters.";
  }
  const seen = new Set<string>();
  for (const ch of format.charset) {
    if (!/^[A-Z0-9]$/.test(ch)) return "Character set may only contain uppercase letters and digits.";
    if (seen.has(ch)) return "Character set must not repeat characters.";
    seen.add(ch);
  }
  const bits = keyEntropyBits(format);
  const minimum = format.minEntropyBits ?? 80;
  if (bits < minimum) return `Key entropy is ${bits.toFixed(1)} bits; at least ${minimum} bits are required.`;
  if (bits > MAX_KEY_FORMAT_ENTROPY) return `Key entropy exceeds the ${MAX_KEY_FORMAT_ENTROPY}-bit limit.`;
  return null;
}

export function formatKey(format: KeyFormat, planId?: string): string {
  const body: string[] = [];
  for (let i = 0; i < format.segmentCount; i++) {
    body.push(randomFromAlphabet(format.charset, format.segmentLength));
  }
  const prefix = format.prefix.toUpperCase();
  const planToken = planId ? planId.replace(/[^A-Za-z0-9]/g, "").toUpperCase().slice(0, 12) : "";
  // Key layout: PREFIX[-PLAN]-SEG-SEG-...
  const head = planToken ? `${prefix}-${planToken}` : prefix;
  return `${head}-${body.join("-")}`;
}

export function maskKey(key: string): string {
  const parts = key.split("-");
  const tail = parts[parts.length - 1] ?? "";
  const head = parts.slice(0, Math.max(1, parts.length > 2 ? 2 : 1)).join("-");
  return `${head}-••••-${tail.slice(-4)}`;
}

export async function hmacDigest(pepper: string, normalizedKey: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", enc.encode(pepper), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(digestInput(normalizeKey(normalizedKey))));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function base64UrlEncode(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function base64UrlDecode(value: string): Uint8Array<ArrayBuffer> {
  const pad = value.length % 4 === 0 ? "" : "=".repeat(4 - (value.length % 4));
  const bin = atob(value.replace(/-/g, "+").replace(/_/g, "/") + pad);
  const out = new Uint8Array(new ArrayBuffer(bin.length));
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function pemFromDer(der: Uint8Array, label: string): string {
  const b64 = btoa(String.fromCharCode(...der));
  const lines = b64.match(/.{1,64}/g) ?? [];
  return `-----BEGIN ${label}-----\n${lines.join("\n")}\n-----END ${label}-----`;
}

function derFromBase64(value: string): Uint8Array<ArrayBuffer> {
  const trimmed = value.trim();
  if (trimmed.startsWith("-----")) {
    const b64 = trimmed.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
    const bin = atob(b64);
    const out = new Uint8Array(new ArrayBuffer(bin.length));
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }
  return base64UrlDecode(trimmed.replace(/\s+/g, "").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, ""));
}

export interface SignedSnapshotInput {
  accountId: string;
  planId: string | null;
  planName: string;
  planIcon: string;
  planColor: string;
  features: string[];
  issuedAt: number;
  expiresAt: number | null;
  isLifetime: boolean;
  offlineValidUntil: number;
  version: number;
}

/** Canonical snapshot payload used for signing. Field order is fixed. */
export function snapshotPayload(input: SignedSnapshotInput): Record<string, unknown> {
  return {
    v: 1,
    account_id: input.accountId,
    plan_id: input.planId,
    plan_name: input.planName,
    plan_icon: input.planIcon,
    plan_color: input.planColor,
    features: input.features,
    issued_at: input.issuedAt,
    expires_at: input.expiresAt,
    is_lifetime: input.isLifetime,
    offline_valid_until: input.offlineValidUntil,
    version: input.version,
  };
}

export async function signSnapshot(input: SignedSnapshotInput, privateKeyPem: string): Promise<{ payload: string; signature: string }> {
  const payloadJson = JSON.stringify(snapshotPayload(input));
  const payloadBytes = new Uint8Array(new TextEncoder().encode(payloadJson));
  const der = derFromBase64(privateKeyPem);
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "Ed25519" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("Ed25519", key, payloadBytes);
  return { payload: base64UrlEncode(payloadBytes), signature: base64UrlEncode(new Uint8Array(sig)) };
}

export async function verifySnapshot(payload: string, signature: string, publicKeyDerB64: string): Promise<boolean> {
  try {
    const der = derFromBase64(publicKeyDerB64);
    const key = await crypto.subtle.importKey("spki", der, { name: "Ed25519" }, false, ["verify"]);
    return await crypto.subtle.verify("Ed25519", key, base64UrlDecode(signature), base64UrlDecode(payload));
  } catch {
    return false;
  }
}

export function randomIdempotencyKey(): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}
