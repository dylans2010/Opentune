import * as crypto from "node:crypto";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import { authAdmin, requireNonEmptyString } from "./common";

interface ExchangeAuth0TokenRequest {
  idToken: string;
}

interface ExchangeAuth0TokenResponse {
  customToken: string;
  uid: string;
}

interface JwtHeader {
  alg?: unknown;
  kid?: unknown;
  typ?: unknown;
}

interface Auth0IdTokenPayload {
  sub?: unknown;
  iss?: unknown;
  aud?: unknown;
  azp?: unknown;
  exp?: unknown;
  nbf?: unknown;
  iat?: unknown;
  email?: unknown;
  email_verified?: unknown;
  name?: unknown;
  nickname?: unknown;
  picture?: unknown;
}

interface JwkEntry {
  kid?: string;
  kty?: string;
  use?: string;
  alg?: string;
  n?: string;
  e?: string;
  [key: string]: unknown;
}

interface JwksResponse {
  keys?: JwkEntry[];
}

interface CachedJwks {
  keys: JwkEntry[];
  fetchedAtMs: number;
}

const JWKS_CACHE_TTL_MS = 60 * 60 * 1000; // 1 hour
const CLOCK_SKEW_SECONDS = 60;
const jwksCache = new Map<string, CachedJwks>();

function normalizeDomain(raw: string): string {
  const trimmed = raw
    .trim()
    .replace(/^https?:\/\//i, "")
    .replace(/\/+$/, "");

  if (
    trimmed.length === 0 ||
    /[\s/@]/.test(trimmed) ||
    !trimmed.includes(".")
  ) {
    throw new HttpsError(
      "failed-precondition",
      "Auth0 domain environment variable is invalid."
    );
  }
  return trimmed;
}

function getAuth0Config(): { domain: string; clientId: string } {
  const rawDomain = process.env.AUTH0_DOMAIN?.trim() ?? "";
  const clientId = process.env.AUTH0_CLIENT_ID?.trim() ?? "";

  if (rawDomain.length === 0 || clientId.length === 0) {
    throw new HttpsError(
      "failed-precondition",
      "Auth0 domain/client ID environment variables are not configured on Cloud Functions."
    );
  }

  return {
    domain: normalizeDomain(rawDomain),
    clientId,
  };
}

function decodeBase64UrlJson<T>(segment: string, label: string): T {
  try {
    const json = Buffer.from(segment, "base64url").toString("utf8");
    return JSON.parse(json) as T;
  } catch {
    throw new HttpsError("unauthenticated", `Malformed Auth0 ID token ${label}.`);
  }
}

async function fetchJwks(domain: string, forceRefresh = false): Promise<JwkEntry[]> {
  const now = Date.now();
  const cached = jwksCache.get(domain);
  if (!forceRefresh && cached && now - cached.fetchedAtMs < JWKS_CACHE_TTL_MS) {
    return cached.keys;
  }

  const jwksUrl = `https://${domain}/.well-known/jwks.json`;
  let response: Response;
  try {
    response = await fetch(jwksUrl, {
      method: "GET",
      headers: { Accept: "application/json" },
    });
  } catch {
    throw new HttpsError(
      "unavailable",
      "Failed to fetch Auth0 signing keys."
    );
  }

  if (!response.ok) {
    throw new HttpsError(
      "unavailable",
      `Failed to fetch Auth0 signing keys (HTTP ${response.status}).`
    );
  }

  const body = (await response.json()) as JwksResponse;
  if (!Array.isArray(body.keys) || body.keys.length === 0) {
    throw new HttpsError(
      "unavailable",
      "Auth0 JWKS endpoint returned no signing keys."
    );
  }

  jwksCache.set(domain, { keys: body.keys, fetchedAtMs: now });
  return body.keys;
}

async function findSigningKey(domain: string, kid: string): Promise<JwkEntry> {
  const keys = await fetchJwks(domain, false);
  const match = keys.find((k) => k.kid === kid && k.kty === "RSA");
  if (match) {
    return match;
  }

  // Refresh once in case Auth0 rotated signing keys.
  const refreshedKeys = await fetchJwks(domain, true);
  const refreshedMatch = refreshedKeys.find((k) => k.kid === kid && k.kty === "RSA");
  if (!refreshedMatch) {
    throw new HttpsError(
      "unauthenticated",
      "Auth0 ID token signing key was not found."
    );
  }
  return refreshedMatch;
}

async function verifyAuth0IdToken(
  idToken: string,
  domain: string,
  clientId: string
): Promise<Auth0IdTokenPayload> {
  const parts = idToken.split(".");
  if (parts.length !== 3 || parts.some((p) => p.length === 0)) {
    throw new HttpsError("unauthenticated", "Malformed Auth0 ID token.");
  }

  const [headerSegment, payloadSegment, signatureSegment] = parts;
  const header = decodeBase64UrlJson<JwtHeader>(headerSegment, "header");
  const payload = decodeBase64UrlJson<Auth0IdTokenPayload>(payloadSegment, "payload");

  if (header.alg !== "RS256") {
    throw new HttpsError(
      "unauthenticated",
      "Unsupported Auth0 ID token signing algorithm."
    );
  }

  if (typeof header.kid !== "string" || header.kid.length === 0) {
    throw new HttpsError(
      "unauthenticated",
      "Auth0 ID token is missing key identifier (kid)."
    );
  }

  const expectedIssuer = `https://${domain}/`;
  if (payload.iss !== expectedIssuer) {
    throw new HttpsError("unauthenticated", "Auth0 ID token issuer mismatch.");
  }

  const audienceValid =
    payload.aud === clientId ||
    (Array.isArray(payload.aud) &&
      payload.aud.includes(clientId) &&
      (payload.aud.length === 1 || payload.azp === clientId));

  if (!audienceValid) {
    throw new HttpsError("unauthenticated", "Auth0 ID token audience mismatch.");
  }

  const nowSeconds = Math.floor(Date.now() / 1000);
  if (typeof payload.exp !== "number" || !Number.isFinite(payload.exp)) {
    throw new HttpsError("unauthenticated", "Auth0 ID token is missing expiration.");
  }
  if (nowSeconds - CLOCK_SKEW_SECONDS >= payload.exp) {
    throw new HttpsError("unauthenticated", "Auth0 ID token has expired.");
  }

  if (
    typeof payload.nbf === "number" &&
    Number.isFinite(payload.nbf) &&
    nowSeconds + CLOCK_SKEW_SECONDS < payload.nbf
  ) {
    throw new HttpsError("unauthenticated", "Auth0 ID token is not yet valid.");
  }

  if (typeof payload.sub !== "string" || payload.sub.trim().length === 0) {
    throw new HttpsError("unauthenticated", "Auth0 ID token is missing subject.");
  }

  const jwk = await findSigningKey(domain, header.kid);
  let publicKey: crypto.KeyObject;
  try {
    publicKey = crypto.createPublicKey({ key: jwk, format: "jwk" });
  } catch {
    throw new HttpsError("unauthenticated", "Invalid Auth0 signing key format.");
  }

  const signingInput = Buffer.from(`${headerSegment}.${payloadSegment}`, "utf8");
  const signature = Buffer.from(signatureSegment, "base64url");
  const isValid = crypto.verify("RSA-SHA256", signingInput, publicKey, signature);
  if (!isValid) {
    throw new HttpsError("unauthenticated", "Invalid Auth0 ID token signature.");
  }

  return payload;
}

function normalizeAuth0Sub(sub: string): string {
  const normalized = sub.trim().replace(/\|/g, "_").slice(0, 128);
  if (normalized.length === 0) {
    throw new HttpsError("unauthenticated", "Invalid Auth0 user identifier.");
  }
  return normalized;
}

function optionalNonEmptyString(value: unknown): string | undefined {
  if (typeof value !== "string") {
    return undefined;
  }
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

function optionalHttpUrl(value: unknown): string | undefined {
  const str = optionalNonEmptyString(value);
  if (!str) {
    return undefined;
  }
  try {
    const parsed = new URL(str);
    if (parsed.protocol === "https:" || parsed.protocol === "http:") {
      return str;
    }
  } catch {
    // Ignore malformed URLs from identity provider profile fields.
  }
  return undefined;
}

async function syncFirebaseAuthUser(
  uid: string,
  profile: {
    email?: string;
    emailVerified?: boolean;
    displayName?: string;
    photoURL?: string;
  }
): Promise<void> {
  const auth = authAdmin();

  try {
    const existing = await auth.getUser(uid);
    const updates: {
      email?: string;
      emailVerified?: boolean;
      displayName?: string;
      photoURL?: string;
    } = {};

    if (profile.email && existing.email !== profile.email) {
      updates.email = profile.email;
    }
    if (
      typeof profile.emailVerified === "boolean" &&
      existing.emailVerified !== profile.emailVerified
    ) {
      updates.emailVerified = profile.emailVerified;
    }
    if (profile.displayName && existing.displayName !== profile.displayName) {
      updates.displayName = profile.displayName;
    }
    if (profile.photoURL && existing.photoURL !== profile.photoURL) {
      updates.photoURL = profile.photoURL;
    }

    if (Object.keys(updates).length > 0) {
      try {
        await auth.updateUser(uid, updates);
      } catch (err: unknown) {
        const code = (err as { code?: string })?.code;
        if (code === "auth/email-already-exists" && updates.email) {
          delete updates.email;
          delete updates.emailVerified;
          if (Object.keys(updates).length > 0) {
            await auth.updateUser(uid, updates);
          }
        } else {
          throw err;
        }
      }
    }
  } catch (err: unknown) {
    const code = (err as { code?: string })?.code;
    if (code !== "auth/user-not-found") {
      throw err;
    }

    const createPayload: {
      uid: string;
      email?: string;
      emailVerified?: boolean;
      displayName?: string;
      photoURL?: string;
    } = { uid };

    if (profile.email) {
      createPayload.email = profile.email;
    }
    if (typeof profile.emailVerified === "boolean") {
      createPayload.emailVerified = profile.emailVerified;
    }
    if (profile.displayName) {
      createPayload.displayName = profile.displayName;
    }
    if (profile.photoURL) {
      createPayload.photoURL = profile.photoURL;
    }

    try {
      await auth.createUser(createPayload);
    } catch (createErr: unknown) {
      const createCode = (createErr as { code?: string })?.code;
      if (createCode === "auth/email-already-exists" && createPayload.email) {
        delete createPayload.email;
        delete createPayload.emailVerified;
        await auth.createUser(createPayload);
      } else {
        throw createErr;
      }
    }
  }
}

export const exchangeAuth0Token = onCall<
  ExchangeAuth0TokenRequest,
  Promise<ExchangeAuth0TokenResponse>
>({ enforceAppCheck: false }, async (request) => {
  const idToken = requireNonEmptyString(request.data?.idToken, "idToken", 16384);
  const { domain, clientId } = getAuth0Config();

  const payload = await verifyAuth0IdToken(idToken, domain, clientId);
  const uid = normalizeAuth0Sub(payload.sub as string);

  const email = optionalNonEmptyString(payload.email);
  const emailVerified =
    typeof payload.email_verified === "boolean" ? payload.email_verified : undefined;
  const name =
    optionalNonEmptyString(payload.name) ?? optionalNonEmptyString(payload.nickname);
  const picture = optionalHttpUrl(payload.picture);

  await syncFirebaseAuthUser(uid, {
    email,
    emailVerified,
    displayName: name,
    photoURL: picture,
  });

  const claims: Record<string, unknown> = {
    authProvider: "auth0",
  };
  if (email !== undefined) {
    claims.email = email;
  }
  if (emailVerified !== undefined) {
    claims.emailVerified = emailVerified;
  }
  if (name !== undefined) {
    claims.name = name;
  }
  if (picture !== undefined) {
    claims.picture = picture;
  }

  const customToken = await authAdmin().createCustomToken(uid, claims);
  return { customToken, uid };
});
