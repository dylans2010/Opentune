// Auth0 ID token verification shared by the exchange endpoint and the account
// API. RS256 only, verified against the tenant JWKS; issuer, audience,
// expiration and not-before are all checked.

const CLOCK_SKEW_SECONDS = 60;
const JWKS_CACHE_TTL_MS = 60 * 60 * 1000;
const MAX_TOKEN_LENGTH = 16384;

const jwksCache = new Map();

class Auth0Error extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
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

function decodeBase64UrlJson(segment, label) {
  try {
    return JSON.parse(Buffer.from(segment, "base64url").toString("utf8"));
  } catch {
    throw new Auth0Error(401, `Malformed Auth0 ID token ${label}.`);
  }
}

async function fetchJwks(domain, forceRefresh) {
  const now = Date.now();
  const cached = jwksCache.get(domain);
  if (!forceRefresh && cached && now - cached.fetchedAtMs < JWKS_CACHE_TTL_MS) {
    return cached.keys;
  }
  let response;
  try {
    response = await fetch(`https://${domain}/.well-known/jwks.json`, {
      headers: { Accept: "application/json" },
    });
  } catch {
    throw new Auth0Error(503, "Failed to fetch Auth0 signing keys.");
  }
  if (!response.ok) {
    throw new Auth0Error(503, `Failed to fetch Auth0 signing keys (HTTP ${response.status}).`);
  }
  const body = await response.json();
  if (!Array.isArray(body.keys) || body.keys.length === 0) {
    throw new Auth0Error(503, "Auth0 JWKS endpoint returned no signing keys.");
  }
  jwksCache.set(domain, { keys: body.keys, fetchedAtMs: now });
  return body.keys;
}

async function findSigningKey(domain, kid) {
  const keys = await fetchJwks(domain, false);
  const match = keys.find((key) => key.kid === kid && key.kty === "RSA");
  if (match) return match;
  const refreshed = await fetchJwks(domain, true);
  const refreshedMatch = refreshed.find((key) => key.kid === kid && key.kty === "RSA");
  if (!refreshedMatch) {
    throw new Auth0Error(401, "Auth0 ID token signing key was not found.");
  }
  return refreshedMatch;
}

function verifySignature(idToken, key, headerSegment, payloadSegment, signatureSegment, domain) {
  const verifier = require("node:crypto").createVerify("RSA-SHA256");
  verifier.update(`${headerSegment}.${payloadSegment}`);
  const publicKey = require("node:crypto").createPublicKey({
    key: { kty: key.kty, n: key.n, e: key.e },
    format: "jwk",
  });
  const valid = verifier.verify(publicKey, Buffer.from(signatureSegment, "base64url"));
  if (!valid) {
    throw new Auth0Error(401, "Auth0 ID token signature is invalid.");
  }
  void domain;
}

/**
 * Verifies an Auth0 ID token and returns its payload.
 * Throws Auth0Error with a safe message on any failure.
 */
async function verifyAuth0IDToken(idToken) {
  if (typeof idToken !== "string" || idToken.length === 0 || idToken.length > MAX_TOKEN_LENGTH) {
    throw new Auth0Error(401, "Auth0 ID token is missing or malformed.");
  }
  const { domain, clientId } = getAuth0Config();
  const parts = idToken.split(".");
  if (parts.length !== 3 || parts.some((part) => part.length === 0)) {
    throw new Auth0Error(401, "Malformed Auth0 ID token.");
  }
  const [headerSegment, payloadSegment, signatureSegment] = parts;
  const header = decodeBase64UrlJson(headerSegment, "header");
  const payload = decodeBase64UrlJson(payloadSegment, "payload");

  if (header.alg !== "RS256") {
    throw new Auth0Error(401, "Unsupported Auth0 ID token signing algorithm.");
  }
  if (typeof header.kid !== "string" || header.kid.length === 0) {
    throw new Auth0Error(401, "Auth0 ID token is missing key identifier (kid).");
  }
  if (payload.iss !== `https://${domain}/`) {
    throw new Auth0Error(401, "Auth0 ID token issuer mismatch.");
  }
  const audienceValid =
    payload.aud === clientId ||
    (Array.isArray(payload.aud) &&
      payload.aud.includes(clientId) &&
      (payload.aud.length === 1 || payload.azp === clientId));
  if (!audienceValid) {
    throw new Auth0Error(401, "Auth0 ID token audience mismatch.");
  }
  const nowSeconds = Math.floor(Date.now() / 1000);
  if (typeof payload.exp !== "number" || !Number.isFinite(payload.exp)) {
    throw new Auth0Error(401, "Auth0 ID token is missing expiration.");
  }
  if (nowSeconds - CLOCK_SKEW_SECONDS >= payload.exp) {
    throw new Auth0Error(401, "Auth0 ID token has expired.");
  }
  if (typeof payload.nbf === "number" && Number.isFinite(payload.nbf)) {
    if (payload.nbf > nowSeconds + CLOCK_SKEW_SECONDS) {
      throw new Auth0Error(401, "Auth0 ID token is not valid yet.");
    }
  }
  if (typeof payload.sub !== "string" || payload.sub.length === 0 || payload.sub.length > 255) {
    throw new Auth0Error(401, "Auth0 ID token has no subject.");
  }

  const key = await findSigningKey(domain, header.kid);
  verifySignature(idToken, key, headerSegment, payloadSegment, signatureSegment, domain);
  return payload;
}

// Firebase Auth UIDs cannot contain '|', so the exchange endpoint has always
// mapped the Auth0 subject to a stable Firebase UID. Both the token exchange
// and the account API must use exactly this function.
function normalizeAuth0Sub(sub) {
  const normalized = String(sub || "").trim().replace(/\|/g, "_").slice(0, 128);
  if (normalized.length === 0) {
    throw new Auth0Error(401, "Auth0 ID token has no usable subject.");
  }
  return normalized;
}

module.exports = { Auth0Error, getAuth0Config, normalizeAuth0Sub, verifyAuth0IDToken };
