// Request authentication and account/device/session authorization.

const { admin, auth, db } = require("./admin");
const { ApiError, bearerToken, deviceHeader } = require("./http");
const { isValidDeviceID, isValidOpenTunesUserID } = require("./util");

async function requireFirebaseUser(req) {
  const token = bearerToken(req);
  if (!token) {
    throw new ApiError(401, "unauthenticated", "Sign in to your OpenTunes account to continue.");
  }
  try {
    const decoded = await auth().verifyIdToken(token);
    if (!decoded || typeof decoded.uid !== "string" || decoded.uid.length === 0) {
      throw new Error("missing uid");
    }
    return decoded;
  } catch {
    throw new ApiError(401, "unauthenticated", "Your sign-in expired. Please sign in again.");
  }
}

/** Resolves the permanent account from the verified Firebase UID mapping. */
async function accountForFirebaseUID(firebaseUID) {
  const mapping = await db().doc(`firebaseUIDs/${firebaseUID}`).get();
  if (!mapping.exists) return null;
  const accountID = mapping.get("accountID");
  if (!isValidOpenTunesUserID(accountID)) return null;
  const snapshot = await db().doc(`accounts/${accountID}`).get();
  if (!snapshot.exists) return null;
  return { accountID, account: snapshot.data() };
}

async function requireAccount(req) {
  const user = await requireFirebaseUser(req);
  const resolved = await accountForFirebaseUID(user.uid);
  if (!resolved) {
    throw new ApiError(403, "account-not-provisioned", "Open OpenTunes once to finish setting up your account.");
  }
  return { ...resolved, firebaseUID: user.uid };
}

async function requireDevice(req, accountID) {
  const header = deviceHeader(req);
  if (!isValidDeviceID(header)) {
    throw new ApiError(403, "device-required", "This request must name the signed-in device.");
  }
  const snapshot = await db().doc(`accounts/${accountID}/devices/${header}`).get();
  if (!snapshot.exists) {
    throw new ApiError(403, "device-unknown", "This device is not registered to your account.");
  }
  const data = snapshot.data();
  if (data.revocationState === "revoked" || data.sessionState === "revoked") {
    throw new ApiError(403, "session-revoked", "This device was signed out on another device. Sign in again to continue.");
  }
  return { deviceID: header, device: data };
}

/** Full guard for account-scoped data routes. */
async function requireAuthorizedDevice(req) {
  const { accountID, account, firebaseUID } = await requireAccount(req);
  const { deviceID, device } = await requireDevice(req, accountID);
  await touchDevice(accountID, deviceID, device);
  return { accountID, account, firebaseUID, deviceID, device };
}

// Device activity is throttled: at most one write every five minutes, so a
// long sync session does not turn into a write per request.
async function touchDevice(accountID, deviceID, device) {
  const last = device && device.lastActivityAt;
  const lastMs = last && typeof last.toDate === "function" ? last.toDate().getTime() : 0;
  if (lastMs && Date.now() - lastMs < 5 * 60 * 1000) return;
  try {
    await db().doc(`accounts/${accountID}/devices/${deviceID}`).update({
      lastActivityAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  } catch {
    // Activity timestamps are best-effort and must not fail a request.
  }
}

async function createSession(accountID, deviceID) {
  const { newSessionID } = require("./util");
  const sessionID = newSessionID();
  const now = new Date();
  const expiresAt = new Date(now.getTime() + 30 * 24 * 60 * 60 * 1000);
  await db().doc(`accounts/${accountID}/sessions/${sessionID}`).set({
    sessionID,
    deviceID,
    state: "active",
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    lastRefreshedAt: admin.firestore.FieldValue.serverTimestamp(),
    expiresAt,
  });
  return { sessionID, expiresAt: expiresAt.toISOString() };
}

module.exports = {
  accountForFirebaseUID,
  createSession,
  requireAccount,
  requireAuthorizedDevice,
  requireDevice,
  requireFirebaseUser,
  touchDevice,
};
