// Pure Patreon logic shared by Edge Functions and Deno tests. No network,
// no database and no secrets at module scope.

export const PATREON_AUTHORIZE_URL = "https://www.patreon.com/oauth2/authorize";
export const PATREON_TOKEN_URL = "https://www.patreon.com/api/oauth2/token";
export const PATREON_API_BASE = "https://www.patreon.com/api/oauth2/v2";
export const PATREON_SCOPES = ["identity", "identity.memberships"] as const;
export const PATREON_WEBHOOK_EVENTS = [
  "members:pledge:create",
  "members:pledge:update",
  "members:pledge:delete",
] as const;

export interface PatreonEnvConfig {
  clientId: string;
  clientSecret: string;
  redirectUri: string;
  webhookSecret: string;
}

export function readPatreonEnv(get: (key: string) => string | undefined = (k) => Deno.env.get(k)): PatreonEnvConfig | null {
  const clientId = (get("PATREON_CLIENT_ID") ?? "").trim();
  const clientSecret = (get("PATREON_CLIENT_SECRET") ?? "").trim();
  const redirectUri = (get("PATREON_REDIRECT_URI") ?? "").trim();
  const webhookSecret = (get("PATREON_WEBHOOK_SECRET") ?? "").trim();
  if (!clientId || !clientSecret || !redirectUri || !webhookSecret) return null;
  return { clientId, clientSecret, redirectUri, webhookSecret };
}

export function patreonEnvPresence(get: (key: string) => string | undefined = (k) => Deno.env.get(k)): Record<string, boolean> {
  return {
    client_id: Boolean((get("PATREON_CLIENT_ID") ?? "").trim()),
    client_secret: Boolean((get("PATREON_CLIENT_SECRET") ?? "").trim()),
    redirect_uri: Boolean((get("PATREON_REDIRECT_URI") ?? "").trim()),
    webhook_secret: Boolean((get("PATREON_WEBHOOK_SECRET") ?? "").trim()),
  };
}

// ---------------------------------------------------------------------------
// MD5 + HMAC-MD5 (Patreon webhook signature is HMAC-MD5 of the raw body)
// ---------------------------------------------------------------------------

const MD5_S = [
  7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
  5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
  4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
  6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
];
const MD5_K = Array.from({ length: 64 }, (_, i) => Math.floor(Math.abs(Math.sin(i + 1)) * 0x100000000) >>> 0);

function md5Bytes(input: Uint8Array): Uint8Array {
  const originalBits = input.length * 8;
  const paddedLength = (((input.length + 8) >> 6) + 1) << 6;
  const data = new Uint8Array(paddedLength);
  data.set(input);
  data[input.length] = 0x80;
  const view = new DataView(data.buffer);
  view.setUint32(paddedLength - 8, originalBits >>> 0, true);
  view.setUint32(paddedLength - 4, Math.floor(originalBits / 0x100000000), true);

  let a0 = 0x67452301;
  let b0 = 0xefcdab89;
  let c0 = 0x98badcfe;
  let d0 = 0x10325476;
  const M = new Uint32Array(16);

  for (let offset = 0; offset < paddedLength; offset += 64) {
    for (let i = 0; i < 16; i++) M[i] = view.getUint32(offset + i * 4, true);
    let A = a0, B = b0, C = c0, D = d0;
    for (let i = 0; i < 64; i++) {
      let F = 0;
      let g = 0;
      if (i < 16) { F = (B & C) | (~B & D); g = i; }
      else if (i < 32) { F = (D & B) | (~D & C); g = (5 * i + 1) % 16; }
      else if (i < 48) { F = B ^ C ^ D; g = (3 * i + 5) % 16; }
      else { F = C ^ (B | ~D); g = (7 * i) % 16; }
      F = (F + A + MD5_K[i] + M[g]) >>> 0;
      A = D; D = C; C = B;
      B = (B + (((F << MD5_S[i]) | (F >>> (32 - MD5_S[i]))) >>> 0)) >>> 0;
    }
    a0 = (a0 + A) >>> 0;
    b0 = (b0 + B) >>> 0;
    c0 = (c0 + C) >>> 0;
    d0 = (d0 + D) >>> 0;
  }
  const out = new Uint8Array(16);
  const outView = new DataView(out.buffer);
  outView.setUint32(0, a0, true);
  outView.setUint32(4, b0, true);
  outView.setUint32(8, c0, true);
  outView.setUint32(12, d0, true);
  return out;
}

function toHex(bytes: Uint8Array): string {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function md5Hex(input: string | Uint8Array): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  return toHex(md5Bytes(bytes));
}

export function hmacMd5Hex(key: string | Uint8Array, message: string | Uint8Array): string {
  const enc = new TextEncoder();
  let keyBytes = typeof key === "string" ? enc.encode(key) : key;
  if (keyBytes.length > 64) keyBytes = md5Bytes(keyBytes);
  const block = new Uint8Array(64);
  block.set(keyBytes);
  const inner = new Uint8Array(64 + (typeof message === "string" ? enc.encode(message).length : message.length));
  const outer = new Uint8Array(64 + 16);
  const msgBytes = typeof message === "string" ? enc.encode(message) : message;
  for (let i = 0; i < 64; i++) {
    inner[i] = block[i] ^ 0x36;
    outer[i] = block[i] ^ 0x5c;
  }
  inner.set(msgBytes, 64);
  outer.set(md5Bytes(inner), 64);
  return toHex(md5Bytes(outer));
}

export function constantTimeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) diff |= ab[i] ^ bb[i];
  return diff === 0;
}

export function verifyPatreonWebhookSignature(secret: string, rawBody: Uint8Array, signatureHeader: string): boolean {
  if (!secret) return false;
  const normalized = signatureHeader.trim().toLowerCase().replace(/^md5=/, "");
  if (!/^[0-9a-f]{32}$/.test(normalized)) return false;
  return constantTimeEqual(normalized, hmacMd5Hex(secret, rawBody));
}

// ---------------------------------------------------------------------------
// OAuth state + token encryption
// ---------------------------------------------------------------------------

export function base64UrlEncodeBytes(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function base64UrlDecodeBytes(value: string): Uint8Array<ArrayBuffer> {
  const pad = value.length % 4 === 0 ? "" : "=".repeat(4 - (value.length % 4));
  const bin = atob(value.replace(/-/g, "+").replace(/_/g, "/") + pad);
  const out = new Uint8Array(new ArrayBuffer(bin.length));
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export function generateOpaqueState(byteLength = 32): string {
  const bytes = new Uint8Array(byteLength);
  crypto.getRandomValues(bytes);
  return base64UrlEncodeBytes(bytes);
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return toHex(new Uint8Array(digest));
}

export interface PatreonTokenBlob {
  access_token: string;
  refresh_token?: string;
  expires_at?: number; // unix seconds
  scopes?: string[];
  token_type?: string;
}

async function deriveTokenKey(clientSecret: string): Promise<CryptoKey> {
  const enc = new TextEncoder();
  const baseKey = await crypto.subtle.importKey("raw", enc.encode(clientSecret), "HKDF", false, ["deriveKey"]);
  return await crypto.subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt: enc.encode("listenify-patreon-token-v1"), info: enc.encode("pk-patreon-oauth-token") },
    baseKey,
    { name: "AES-GCM", length: 256 },
    false,
    ["encrypt", "decrypt"],
  );
}

export async function encryptTokenBlob(clientSecret: string, blob: PatreonTokenBlob): Promise<string> {
  const key = await deriveTokenKey(clientSecret);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const plaintext = new TextEncoder().encode(JSON.stringify(blob));
  const ciphertext = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, plaintext));
  return JSON.stringify({ v: 1, iv: base64UrlEncodeBytes(iv), ciphertext: base64UrlEncodeBytes(ciphertext) });
}

export async function decryptTokenBlob(clientSecret: string, encrypted: string): Promise<PatreonTokenBlob> {
  const parsed = JSON.parse(encrypted) as { v?: number; iv?: string; ciphertext?: string };
  if (parsed.v !== 1 || !parsed.iv || !parsed.ciphertext) throw new Error("INVALID_TOKEN_BLOB");
  const key = await deriveTokenKey(clientSecret);
  const plaintext = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: base64UrlDecodeBytes(parsed.iv) },
    key,
    base64UrlDecodeBytes(parsed.ciphertext),
  );
  return JSON.parse(new TextDecoder().decode(plaintext)) as PatreonTokenBlob;
}

// ---------------------------------------------------------------------------
// Configuration validation
// ---------------------------------------------------------------------------

export interface PatreonConfig {
  campaign_id: string;
  creator_url: string;
}

export interface PatreonTierMapping {
  tier_id: string;
  plan_id: string;
  precedence: number;
  is_enabled: boolean;
}

export function validateCreatorUrl(raw: string): string | null {
  if (!raw) return "Creator URL is required.";
  if (raw.length > 500) return "Creator URL is too long.";
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return "Creator URL is not a valid URL.";
  }
  if (url.protocol !== "https:") return "Creator URL must use HTTPS.";
  if (url.username || url.password) return "Creator URL must not contain credentials.";
  const host = url.hostname.toLowerCase();
  if (host !== "patreon.com" && host !== "www.patreon.com") {
    return "Creator URL must point to patreon.com.";
  }
  if (!url.pathname || url.pathname === "/") return "Creator URL must point to a creator page.";
  return null;
}

export function validatePatreonConfig(config: PatreonConfig, mappings: PatreonTierMapping[]): string | null {
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(config.campaign_id.trim())) {
    return "Campaign ID must be 1–64 letters, digits, - or _.";
  }
  const urlError = validateCreatorUrl(config.creator_url.trim());
  if (urlError) return urlError;
  const seen = new Set<string>();
  for (const mapping of mappings) {
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(mapping.tier_id.trim())) return "Each tier mapping needs a valid tier ID.";
    if (!/^[a-z0-9_\-]{2,64}$/.test(mapping.plan_id)) return "Each tier mapping needs a valid plan identifier.";
    if (!Number.isInteger(mapping.precedence) || mapping.precedence < 0 || mapping.precedence > 100000) {
      return "Tier precedence must be an integer between 0 and 100000.";
    }
    const key = mapping.tier_id.trim();
    if (seen.has(key)) return `Tier ${key} is mapped more than once.`;
    seen.add(key);
  }
  return null;
}

export function buildPatreonAuthorizeURL(config: {
  clientId: string;
  redirectUri: string;
  state: string;
}): string {
  const url = new URL(PATREON_AUTHORIZE_URL);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("client_id", config.clientId);
  url.searchParams.set("redirect_uri", config.redirectUri);
  url.searchParams.set("scope", PATREON_SCOPES.join(" "));
  url.searchParams.set("state", config.state);
  return url.toString();
}

// ---------------------------------------------------------------------------
// Membership data parsing and tier resolution
// ---------------------------------------------------------------------------

export interface PatreonMemberState {
  memberId: string;
  patronStatus: string | null;
  lastChargeStatus: string | null;
  lastChargeDate: string | null;
  nextChargeDate: string | null;
  willPayAmountCents: number | null;
  currentlyEntitledAmountCents: number | null;
  entitledTierIds: string[];
  campaignId: string | null;
}

export type PatreonVerificationStatus =
  | "verified"
  | "no_membership"
  | "free_member"
  | "cancelled"
  | "declined"
  | "unknown_tier";

export interface PatreonEvaluation {
  status: PatreonVerificationStatus;
  planId: string | null;
  entitledTierIds: string[];
  mappedTierIds: string[];
  member: PatreonMemberState | null;
}

/**
 * Parse a JSON:API identity document (single page) and return the relevant
 * member records for `campaignId`. Missing relationships are skipped safely.
 */
export function parseIdentityMemberships(
  document: Record<string, unknown>,
  userId: string,
  campaignId: string,
): PatreonMemberState[] {
  if (!campaignId) return [];
  const data = document.data as Record<string, unknown> | undefined;
  const included = Array.isArray(document.included) ? (document.included as Array<Record<string, unknown>>) : [];
  const byTypeAndId = new Map<string, Record<string, unknown>>();
  for (const item of included) {
    if (!item || typeof item !== "object") continue;
    const type = typeof item.type === "string" ? item.type : "";
    const id = typeof item.id === "string" ? item.id : "";
    if (type && id) byTypeAndId.set(`${type}:${id}`, item);
  }
  const membershipsRel = (data?.relationships as Record<string, unknown> | undefined)?.memberships as
    | { data?: Array<{ id?: string; type?: string }> }
    | undefined;
  const membershipRefs = Array.isArray(membershipsRel?.data) ? membershipsRel!.data! : [];
  const members: PatreonMemberState[] = [];
  for (const ref of membershipRefs) {
    const id = typeof ref?.id === "string" ? ref.id : "";
    if (!id) continue;
    const member = byTypeAndId.get(`member:${id}`) ?? byTypeAndId.get(`member:${id}`);
    if (!member) continue;
    const attrs = (member.attributes ?? {}) as Record<string, unknown>;
    const rels = (member.relationships ?? {}) as Record<string, unknown>;
    const userRef = (rels.user as { data?: { id?: string } } | undefined)?.data;
    if (userRef?.id && userRef.id !== userId) continue;
    const campaignRef = (rels.campaign as { data?: { id?: string } } | undefined)?.data;
    const memberCampaign = campaignRef?.id ?? null;
    // A membership without the verified campaign relationship is never trusted.
    if (memberCampaign !== campaignId) continue;
    const tiersRel = (rels.currently_entitled_tiers as { data?: Array<{ id?: string }> } | undefined)?.data;
    const tierIds = Array.isArray(tiersRel)
      ? tiersRel.map((t) => (typeof t?.id === "string" ? t.id : "")).filter(Boolean)
      : [];
    members.push({
      memberId: id,
      patronStatus: typeof attrs.patron_status === "string" ? attrs.patron_status : null,
      lastChargeStatus: typeof attrs.last_charge_status === "string" ? attrs.last_charge_status : null,
      lastChargeDate: typeof attrs.last_charge_date === "string" ? attrs.last_charge_date : null,
      nextChargeDate: typeof attrs.next_charge_date === "string" ? attrs.next_charge_date : null,
      willPayAmountCents: typeof attrs.will_pay_amount_cents === "number" ? attrs.will_pay_amount_cents : null,
      currentlyEntitledAmountCents: typeof attrs.currently_entitled_amount_cents === "number" ? attrs.currently_entitled_amount_cents : null,
      entitledTierIds: [...new Set(tierIds)].sort(),
      campaignId: memberCampaign,
    });
  }
  return members;
}

export function nextPageUrl(document: Record<string, unknown>): string | null {
  const links = document.links as Record<string, unknown> | undefined;
  const next = links?.next;
  if (typeof next !== "string" || !next) return null;
  try {
    const url = new URL(next);
    if (url.protocol !== "https:" || url.hostname !== "www.patreon.com") return null;
    if (!url.pathname.startsWith("/api/oauth2/v2/")) return null;
    return url.toString();
  } catch {
    return null;
  }
}

/** Deterministic tier → plan resolution using configured precedence. */
export function resolveMappedPlan(
  mappings: PatreonTierMapping[],
  campaignId: string,
  entitledTierIds: string[],
): { planId: string | null; mappedTierIds: string[] } {
  const entitled = new Set(entitledTierIds);
  const matches = mappings
    .filter((m) => m.is_enabled && entitled.has(m.tier_id))
    .sort((a, b) => (a.precedence - b.precedence) || a.plan_id.localeCompare(b.plan_id) || a.tier_id.localeCompare(b.tier_id));
  void campaignId;
  if (matches.length === 0) return { planId: null, mappedTierIds: [] };
  return { planId: matches[0].plan_id, mappedTierIds: matches.map((m) => m.tier_id) };
}

/**
 * Evaluate verified membership data against the configured tier mappings.
 * Only `active_patron` with a mapped entitled tier grants a plan.
 */
export function evaluatePatreonMembership(
  members: PatreonMemberState[],
  mappings: PatreonTierMapping[],
  campaignId: string,
): PatreonEvaluation {
  const active = members.filter((m) => m.patronStatus === "active_patron");
  if (active.length > 0) {
    const tierIds = [...new Set(active.flatMap((m) => m.entitledTierIds))].sort();
    const primary = active[0];
    const { planId, mappedTierIds } = resolveMappedPlan(
      mappings.filter((m) => m.is_enabled),
      campaignId,
      tierIds,
    );
    if (!planId) {
      return { status: "unknown_tier", planId: null, entitledTierIds: tierIds, mappedTierIds: [], member: primary };
    }
    return { status: "verified", planId, entitledTierIds: tierIds, mappedTierIds, member: primary };
  }
  const declined = members.find((m) => m.patronStatus === "declined_patron");
  if (declined) {
    return { status: "declined", planId: null, entitledTierIds: declined.entitledTierIds, mappedTierIds: [], member: declined };
  }
  const former = members.find((m) => m.patronStatus === "former_patron");
  if (former) {
    return { status: "cancelled", planId: null, entitledTierIds: former.entitledTierIds, mappedTierIds: [], member: former };
  }
  if (members.length > 0) {
    const first = members[0];
    return { status: "free_member", planId: null, entitledTierIds: first.entitledTierIds, mappedTierIds: [], member: first };
  }
  return { status: "no_membership", planId: null, entitledTierIds: [], mappedTierIds: [], member: null };
}

/** Extract campaign ID and linked user ID from a Patreon webhook payload. */
export function parseWebhookPayload(payload: Record<string, unknown>): {
  memberId: string | null;
  patreonUserId: string | null;
  campaignId: string | null;
} {
  const data = payload.data as Record<string, unknown> | undefined;
  const memberId = typeof data?.id === "string" ? data.id : null;
  const rels = (data?.relationships ?? {}) as Record<string, unknown>;
  const userRef = (rels.user as { data?: { id?: string; type?: string } } | undefined)?.data;
  const campaignRef = (rels.campaign as { data?: { id?: string; type?: string } } | undefined)?.data;
  const patreonUserId = typeof userRef?.id === "string" ? userRef.id : null;
  const campaignId = typeof campaignRef?.id === "string" ? campaignRef.id : null;
  return { memberId, patreonUserId, campaignId };
}

export function webhookDedupeKey(deliveryId: string | null, eventType: string, rawBody: Uint8Array): string {
  if (deliveryId && deliveryId.trim()) return `delivery:${deliveryId.trim()}`;
  return `fingerprint:${md5Hex(new Uint8Array([...new TextEncoder().encode(eventType), 0x7c, ...rawBody]))}`;
}
