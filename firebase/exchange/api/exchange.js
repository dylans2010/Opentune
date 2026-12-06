// Auth0 -> Firebase custom token exchange.
//
// Cloud Functions require the Blaze plan, so this equivalent endpoint runs on
// Vercel's free tier and mints the Firebase custom token with a service account.
// Token verification is shared with the account API (`_lib/auth0.js`); there is
// exactly one implementation of Auth0 validation in the backend.
//
// Required environment variables:
//   AUTH0_DOMAIN             e.g. dev-evk2iinwihcpe7nf.us.auth0.com
//   AUTH0_CLIENT_ID          the native application client id
//   FIREBASE_SERVICE_ACCOUNT base64-encoded service account JSON (or raw JSON)

const { ensureAdmin } = require("./_lib/admin");
const { normalizeAuth0Sub, verifyAuth0IDToken } = require("./_lib/auth0");
const { fail, send } = require("./_lib/http");

const MAX_TOKEN_LENGTH = 16384;

function optionalNonEmptyString(value) {
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

function optionalHttpUrl(value) {
  const str = optionalNonEmptyString(value);
  if (!str) return undefined;
  try {
    const parsed = new URL(str);
    if (parsed.protocol === "https:" || parsed.protocol === "http:") return str;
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
    if (!error || error.code !== "auth/user-not-found") throw error;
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
      fail(res, 400, "invalid-argument", "idToken is required.");
      return;
    }

    const payload = await verifyAuth0IDToken(idToken);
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
    if (error && typeof error.status === "number" && typeof error.message === "string") {
      fail(res, error.status, "unauthenticated", error.message);
      return;
    }
    console.error("auth0 exchange failed:", error && error.message);
    fail(res, 500, "internal", "The token exchange failed. Please try again.");
  }
};
