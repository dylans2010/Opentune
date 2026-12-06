// Device registration and presentation helpers.

const { admin, db } = require("./admin");
const { iso, safeName } = require("./util");

function dateOf(value) {
  if (!value) return null;
  if (typeof value.toDate === "function") return value.toDate();
  if (value instanceof Date) return value;
  const parsed = new Date(value);
  return Number.isNaN(parsed.getTime()) ? null : parsed;
}

function deviceJSON(accountID, deviceID, data, currentDeviceID) {
  const capabilities = Array.isArray(data.capabilities) ? data.capabilities : [];
  return {
    id: deviceID,
    openTunesUserID: accountID,
    displayName: data.displayName || "OpenTunes Device",
    customName: data.customName || null,
    platform: data.platform || "unknown",
    model: data.model || "unknown",
    osVersion: data.osVersion || "unknown",
    appVersion: data.appVersion || "unknown",
    registeredAt: iso(dateOf(data.registeredAt) || Date.now()),
    lastAuthenticatedAt: iso(dateOf(data.lastAuthenticatedAt) || Date.now()),
    lastActivityAt: dateOf(data.lastActivityAt) ? iso(data.lastActivityAt) : null,
    lastSyncedAt: dateOf(data.lastSyncedAt) ? iso(data.lastSyncedAt) : null,
    sessionState: data.sessionState === "revoked" ? "revoked" : "active",
    revocationState: data.revocationState === "revoked" ? "revoked" : "active",
    capabilities,
    isCurrentDevice: deviceID === currentDeviceID,
  };
}

function deviceWritePayload(body) {
  return {
    displayName: safeName(body.displayName, 80) || "OpenTunes Device",
    platform: safeName(body.platform, 32) || "unknown",
    model: safeName(body.model, 80) || "unknown",
    osVersion: safeName(body.osVersion, 60) || "unknown",
    appVersion: safeName(body.appVersion, 60) || "unknown",
    capabilities: Array.isArray(body.capabilities)
      ? body.capabilities.filter((value) => typeof value === "string").slice(0, 16)
      : [],
  };
}

async function registerDevice(accountID, deviceID, body, { reactivate = false } = {}) {
  const ref = db().doc(`accounts/${accountID}/devices/${deviceID}`);
  const snapshot = await ref.get();
  const now = new Date();
  const payload = deviceWritePayload(body);

  if (!snapshot.exists) {
    await ref.set({
      ...payload,
      deviceID,
      openTunesUserID: accountID,
      registeredAt: now,
      lastAuthenticatedAt: now,
      lastActivityAt: now,
      sessionState: "active",
      revocationState: "active",
      schemaVersion: 1,
    });
  } else {
    const update = {
      ...payload,
      lastAuthenticatedAt: now,
      lastActivityAt: now,
    };
    if (reactivate) {
      update.sessionState = "active";
      update.revocationState = "active";
    }
    await ref.update(update);
    // Sessions for a reactivated device are fresh.
    if (reactivate) {
      await revokeSessions(accountID, deviceID).catch(() => {});
    }
  }
  const updated = await ref.get();
  return deviceJSON(accountID, deviceID, updated.data(), deviceID);
}

async function revokeSessions(accountID, deviceID) {
  const snapshot = await db()
    .collection(`accounts/${accountID}/sessions`)
    .where("deviceID", "==", deviceID)
    .where("state", "==", "active")
    .get();
  const batch = db().batch();
  snapshot.forEach((doc) => batch.update(doc.ref, { state: "revoked", revokedAt: new Date() }));
  await batch.commit();
}

async function revokeDevice(accountID, deviceID) {
  await db().doc(`accounts/${accountID}/devices/${deviceID}`).update({
    sessionState: "revoked",
    revocationState: "revoked",
    revokedAt: new Date(),
  });
  await revokeSessions(accountID, deviceID);
}

async function markSynced(accountID, deviceID) {
  try {
    await db().doc(`accounts/${accountID}/devices/${deviceID}`).update({
      lastSyncedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  } catch {
    // best effort
  }
}

module.exports = {
  deviceJSON,
  markSynced,
  registerDevice,
  revokeDevice,
  revokeSessions,
};
