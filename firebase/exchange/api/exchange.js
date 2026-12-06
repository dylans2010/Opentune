// Auth0 -> Firebase custom token exchange.
//
// Cloud Functions require the Blaze plan, so this equivalent endpoint runs on
// Vercel's free tier and mints the Firebase custom token with a service account.
// It verifies the Auth0 ID token itself (RS256 via the tenant JWKS) before
// trusting any claim; no Firebase sign-in provider is involved.
//
// Required environment variables:
//   AUTH0_DOMAIN            e.g. dev-evk2iinwihcpe7nf.us.auth0.com
//   AUTH0_CLIENT_ID         the native application client id
//   FIREBASE_SERVICE_ACCOUNT base64-encoded service account JSON (or raw JSON)

const crypto = require("node:crypto");
const admin = require("firebase-admin");

const JWKS_CACHE_TTL_MS = 60 * 60 * 1000;
const CLOCK_SKEW_SECONDS = 60;
const MAX_TOKEN_LENGTH = 16384;

let jwksCache = { domain: null, keys: null, fetchedAtMs: 0 };

function send(res, status, body) {
  res.statusCode = status;
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.setHeader("Cache-Control", "no-store");
  res.end(JSON.stringify(body));
}

function fail(res, status, code, message) {
  send(res, status, { error: { code, message } });
}

function normalizeDomain(raw) {
  const trimmed = String(raw || "")
    .trim()
    .replace(/^https?:\/\//i, "")
    .replace(/\/+$/, "");
  if (trimmed.length === 0 || /[\s/@]/.test(trimmed) || !trimmed.includes(".")) {
    throw new Error("AUTH0_DOMAIN is invalid.");
  }
  return trimmed;
}

function getAuth0Config() {
  const domain = normalizeDomain(process.env.AUTH0_DOMAIN);
  const clientId = String(process.env.AUTH0_CLIENT_ID || "").trim();
  if (clientId.length === 0) {
    throw new Error("AUTH0_CLIENT_ID is not configured.");
  }
  return { domain, clientId };
}

function serviceAccount() {
  const raw = String(process.env.FIREBASE_SERVICE_ACCOUNT || "").trim();
  if (raw.length === 0) {
    throw new Error("FIREBASE_SERVICE_ACCOUNT is not configured.");
  }
  const json = raw.startsWith("{")
    ? raw
    : Buffer.from(raw, "base64").toString("utf8");
  return JSON.parse(json);
}

function ensureAdmin() {
  if (admin.apps.length > 0) {
    return admin.app();
  }
  return admin.initializeApp({
    credential: admin.credential.cert(serviceAccount()),
    projectId: "opentune-social-app",
  });
}

function decodeBase64UrlJson(segment, label) {
  try {
    return JSON.parse(Buffer.from(segment, "base64url").toString("utf8"));
  } catch {
    throw new HttpError(401, "unauthenticated", `Malformed Auth0 ID token ${label}.`);
  }
}

class HttpError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

async function fetchJwks(domain, forceRefresh) {
  const now = Date.now();
  if (
    !forceRefresh &&
    jwksCache.domain === domain &&
    jwksCache.keys &&
    now - jwksCache.fetchedAtMs < JWKS_CACHE_TTL_MS
  ) {
    return jwksCache.keys;
  }

  let response;
  try {
    response = await fetch(`https://${domain}/.well-known/jwks.json`, {
      headers: { Accept: "application/json" },
    });
  } catch {
    throw new HttpError(503, "unavailable", "Failed to fetch Auth0 signing keys.");
  }

  if (!response.ok) {
    throw new HttpError(
      503,
      "unavailable",
      `Failed to fetch Auth0 signing keys (HTTP ${response.status}).`
    );
  }

  const body = await response.json();
  if (!Array.isArray(body.keys) || body.keys.length === 0) {
    throw new HttpError(503, "unavailable", "Auth0 JWKS endpoint returned no signing keys.");
  }

  jwksCache = { domain, keys: body.keys, fetchedAtMs: now };
  return body.keys;
}

async function findSigningKey(domain, kid) {
  const keys = await fetchJwks(domain, false);
  const match = keys.find((key) => key.kid === kid && key.kty === "RSA");
  if (match) {
    return match;
  }
  const refreshed = await fetchJwks(domain, true);
  const refreshedMatch = refreshed.find((key) => key.kid === kid && key.kty === "RSA");
  if (!refreshedMatch) {
    throw new HttpError(401, "unauthenticated", "Auth0 ID token signing key was not found.");
  }
  return refreshedMatch;
}

async function verifyAuth0IdToken(idToken, domain, clientId) {
  const parts = idToken.split(".");
  if (parts.length !== 3 || parts.some((part) => part.length === 0)) {
    throw new HttpError(401, "unauthenticated", "Malformed Auth0 ID token.");
  }

  const [headerSegment, payloadSegment, signatureSegment] = parts;
  const header = decodeBase64UrlJson(headerSegment, "header");
  const payload = decodeBase64UrlJson(payloadSegment, "payload");

  if (header.alg !== "RS256") {
    throw new HttpError(401, "unauthenticated", "Unsupported Auth0 ID token signing algorithm.");
  }
  if (typeof header.kid !== "string" || header.kid.length === 0) {
    throw new HttpError(401, "unauthenticated", "Auth0 ID token is missing key identifier (kid).");
  }

  if (payload.iss !== `https://${domain}/`) {
    throw new HttpError(401, "unauthenticated", "Auth0 ID token issuer mismatch.");
  }

  const audienceValid =
    payload.aud === clientId ||
    (Array.isArray(payload.aud) &&
      payload.aud.includes(clientId) &&
      (payload.aud.length === 1 || payload.azp === clientId));
  if (!audienceValid) {
    throw new HttpError(401, "unauthenticated", "Auth0 ID token audience mismatch.");
  }

  const nowSeconds = Math.floor(Date.now() / 1000);
  if (typeof payload.exp !== "number" || !Number.isFinite(payload.exp)) {
    throw new HttpError(401, "unauthenticated", "Auth0 ID token is missing expiration.");
  }
  if (nowSeconds - CLOCK_SKEW_SECONDS >= payload.exp) {
    throw new HttpError(401, "unauthenticated", "Auth0 ID token has expired.");
  }
  if (
    typeof payload.nbf === "number" &&
    Number.isFinite(payload.nbf) &&
    nowSeconds + CLOCK_SKEW_SECONDS < payload.nbf
  ) {
    throw new HttpError(401, "unauthenticated", "Auth0 ID token is not yet valid.");
  }
  if (typeof payload.sub !== "string" || payload.sub.trim().length === 0) {
    throw new HttpError(401, "unauthenticated", "Auth0 ID token is missing subject.");
  }

  const jwk = await findSigningKey(domain, header.kid);
  let publicKey;
  try {
    publicKey = crypto.createPublicKey({ key: jwk, format: "jwk" });
  } catch {
    throw new HttpError(401, "unauthenticated", "Invalid Auth0 signing key format.");
  }

  const signingInput = Buffer.from(`${headerSegment}.${payloadSegment}`, "utf8");
  const signature = Buffer.from(signatureSegment, "base64url");
  if (!crypto.verify("RSA-SHA256", signingInput, publicKey, signature)) {
    throw new HttpError(401, "unauthenticated", "Invalid Auth0 ID token signature.");
  }

  return payload;
}

function normalizeAuth0Sub(sub) {
  const normalized = sub.trim().replace(/\|/g, "_").slice(0, 128);
  if (normalized.length === 0) {
    throw new HttpError(401, "unauthenticated", "Invalid Auth0 user identifier.");
  }
  return normalized;
}

function optionalNonEmptyString(value) {
  if (typeof value !== "string") {
    return undefined;
  }
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

function optionalHttpUrl(value) {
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
    // Ignore malformed profile URLs.
  }
  return undefined;
}

async function syncUser(uid, profile) {
  const auth = ensureAdmin().auth();
  const updates = {};
  if (profile.email) updates.email = profile.email;
  if (typeof profile.emailVerified === "boolean") updates.emailVerified = profile.emailVerified;
  if (profile.displayName) updates.displayName = profile.displayName;
  if (profile.photoURL) updates.photoURL = profile.photoURL;

  try {
    const existing = await auth.getUser(uid);
    const changed = {};
    for (const [key, value] of Object.entries(updates)) {
      if (existing[key] !== value) changed[key] = value;
    }
    if (Object.keys(changed).length > 0) {
      try {
        await auth.updateUser(uid, changed);
      } catch (error) {
        if (error && error.code === "auth/email-already-exists" && changed.email) {
          delete changed.email;
          delete changed.emailVerified;
          if (Object.keys(changed).length > 0) await auth.updateUser(uid, changed);
        } else {
          throw error;
        }
      }
    }
  } catch (error) {
    if (!error || error.code !== "auth/user-not-found") {
      throw error;
    }
    const payload = { uid, ...updates };
    try {
      await auth.createUser(payload);
    } catch (createError) {
      if (createError && createError.code === "auth/email-already-exists" && payload.email) {
        delete payload.email;
        delete payload.emailVerified;
        await auth.createUser(payload);
      } else {
        throw createError;
      }
    }
  }
}

module.exports = async function handler(req, res) {
  if (req.method === "OPTIONS") {
    res.statusCode = 204;
    res.end();
    return;
  }
  if (req.method !== "POST") {
    fail(res, 405, "method-not-allowed", "Use POST.");
    return;
  }

  try {
    const body = typeof req.body === "string" ? JSON.parse(req.body) : req.body || {};
    const idToken = optionalNonEmptyString(body.idToken);
    if (!idToken || idToken.length > MAX_TOKEN_LENGTH) {
      throw new HttpError(400, "invalid-argument", "idToken is required.");
    }

    const { domain, clientId } = getAuth0Config();
    const payload = await verifyAuth0IdToken(idToken, domain, clientId);
    const uid = normalizeAuth0Sub(payload.sub);

    const email = optionalNonEmptyString(payload.email);
    const emailVerified =
      typeof payload.email_verified === "boolean" ? payload.email_verified : undefined;
    const displayName =
      optionalNonEmptyString(payload.name) ?? optionalNonEmptyString(payload.nickname);
    const photoURL = optionalHttpUrl(payload.picture);

    await syncUser(uid, { email, emailVerified, displayName, photoURL });

    const claims = { authProvider: "auth0" };
    if (email !== undefined) claims.email = email;
    if (emailVerified !== undefined) claims.emailVerified = emailVerified;
    if (displayName !== undefined) claims.name = displayName;
    if (photoURL !== undefined) claims.picture = photoURL;

    const customToken = await ensureAdmin().auth().createCustomToken(uid, claims);
    send(res, 200, { customToken, uid });
  } catch (error) {
    if (error instanceof HttpError) {
      fail(res, error.status, error.code, error.message);
      return;
    }
    console.error("auth0 exchange failed:", error);
    fail(res, 500, "internal", "The token exchange failed. Please try again.");
  }
};
