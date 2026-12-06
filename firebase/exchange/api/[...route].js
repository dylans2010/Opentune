// OpenTunes account, device, synchronization, intelligence and playback API.
//
// This single Vercel function implements the routes the native clients call.
// Every account-scoped route derives ownership from the verified session; no
// request may name another account.

const zlib = require("node:zlib");
const { auth: firebaseAuth, admin, db, rtdb, storage } = require("./_lib/admin");
const {
  ApiError,
  bearerToken,
  deviceHeader,
  handle,
  idempotencyKey,
  rateLimit,
  readJson,
  requireMethod,
  send,
} = require("./_lib/http");
const { normalizeAuth0Sub, verifyAuth0IDToken } = require("./_lib/auth0");
const {
  createSession,
  requireAccount,
  requireAuthorizedDevice,
  requireDevice,
} = require("./_lib/auth");
const {
  accountProfileJSON,
  deleteAccountData,
  ensureFirebaseProfile,
  linkVerifiedIdentity,
  resolveOrCreateAccount,
  updateAccountContact,
} = require("./_lib/accounts");
const {
  deviceJSON,
  markSynced,
  registerDevice,
  revokeDevice,
  revokeSessions,
} = require("./_lib/devices");
const {
  clampInt,
  decodeBase64Json,
  epoch,
  iso,
  isValidDeviceID,
  isValidSessionID,
  newSessionID,
  safeName,
  sha256,
} = require("./_lib/util");

const ACCOUNT_RECORD_CATEGORIES = [
  "settings",
  "library",
  "playlist",
  "playlistFolder",
  "listeningEvents",
  "intelligenceSnapshot",
  "musicMemory",
  "downloadRegistry",
  "lyricsPreferences",
  "openShareActivity",
  "playbackSession",
];

const REMOTE_COMMANDS = new Set([
  "play", "pause", "resume", "next", "previous", "seek",
  "setShuffle", "setRepeat", "addToQueue", "removeFromQueue",
  "reorderQueue", "clearQueue", "playSong", "playAlbum",
  "playPlaylist", "startDJ", "transferPlayback", "setVolume",
]);

const RECORD_ID_PATTERN = /^[A-Za-z0-9._:-]{1,200}$/;
const MAX_OPERATIONS = 50;
const MAX_EVENTS = 200;

function routeSegments(req) {
  // A plain Vercel function only matches one path segment, so nested routes
  // arrive through the splat rewrite in vercel.json. That rewrite preserves
  // the original URL, which is the most reliable source of the full path.
  const path = String(req.url || "").split("?")[0];
  const fromPath = path.split("/").filter(Boolean).filter((segment) => segment !== "api");
  if (fromPath.length > 0 && !fromPath.some((segment) => segment.includes("["))) {
    return fromPath;
  }
  const fromQuery = req.query && req.query.route;
  if (Array.isArray(fromQuery)) return fromQuery.map(String);
  if (typeof fromQuery === "string" && fromQuery.length > 0) {
    return fromQuery.split("/").filter(Boolean);
  }
  return fromPath;
}

function stateRef(accountID) {
  return db().doc(`accounts/${accountID}/syncState/current`);
}

function recordDocID(category, recordID) {
  return `${category}__${recordID}`;
}

function assertRecord(category, recordID) {
  if (!ACCOUNT_RECORD_CATEGORIES.includes(category)) {
    throw new ApiError(422, "unknown-category", "That data category is not synchronized.");
  }
  if (!RECORD_ID_PATTERN.test(recordID)) {
    throw new ApiError(422, "invalid-record-id", "That record identifier is not valid.");
  }
}

function assertDeviceID(value) {
  if (!isValidDeviceID(value)) {
    throw new ApiError(422, "invalid-device", "That device identifier is not valid.");
  }
}

async function readState(accountID) {
  const snapshot = await stateRef(accountID).get();
  const data = snapshot.exists ? snapshot.data() : {};
  return {
    sequence: Number(data.sequence) || 0,
    revision: Number(data.revision) || 0,
    updatedAt: data.updatedAt ? data.updatedAt : null,
  };
}

async function readDeviceDoc(accountID, deviceID) {
  const snapshot = await db().doc(`accounts/${accountID}/devices/${deviceID}`).get();
  return snapshot.exists ? snapshot.data() : null;
}

function payloadFields(base64) {
  if (!base64) return { payloadBase64: null, payloadJSON: null };
  const { data, json } = decodeBase64Json(base64, 900 * 1024);
  if (!data) {
    throw new ApiError(422, "payload-too-large", "That record is too large to synchronize.");
  }
  return {
    payloadBase64: base64,
    payloadJSON: json || null,
  };
}

function changeJSON(sequence, data) {
  return {
    sequence,
    category: data.category,
    recordID: data.recordID,
    action: data.action === "delete" ? "delete" : "upsert",
    revision: Number(data.revision) || 0,
    payload: data.payloadBase64 || null,
    updatedAt: iso(data.updatedAt || Date.now()),
    deviceID: data.deviceID || null,
  };
}

// MARK: - Sync

async function pushOperations(accountID, deviceID, operations, origin) {
  if (!Array.isArray(operations) || operations.length === 0) {
    throw new ApiError(422, "empty-batch", "There is nothing to synchronize.");
  }
  if (operations.length > MAX_OPERATIONS) {
    throw new ApiError(422, "batch-too-large", `Send at most ${MAX_OPERATIONS} changes at a time.`);
  }

  const now = new Date();
  const accepted = [];
  const rejected = [];
  const valid = [];
  for (const operation of operations) {
    try {
      if (!operation || typeof operation.id !== "string" || operation.id.length === 0 || operation.id.length > 100) {
        throw new ApiError(422, "invalid-operation", "A change is missing its identifier.");
      }
      assertRecord(operation.category, operation.recordID);
      valid.push(operation);
    } catch (error) {
      rejected.push({
        id: typeof operation?.id === "string" ? operation.id : "",
        code: error instanceof ApiError ? error.code : "invalid-operation",
        message: error instanceof ApiError ? error.message : "That change was rejected.",
      });
    }
  }
  if (valid.length === 0) {
    const state = await readState(accountID);
    return { accepted, rejected, serverRevision: state.revision };
  }

  // One atomic transaction: all reads first (state, operation dedupe records,
  // current records), then all writes. A retried batch therefore applies each
  // operation exactly once even if two devices race.
  const result = await db().runTransaction(async (tx) => {
    const stateSnapshot = await tx.get(stateRef(accountID));
    let sequence = stateSnapshot.exists ? Number(stateSnapshot.get("sequence")) || 0 : 0;
    let revision = stateSnapshot.exists ? Number(stateSnapshot.get("revision")) || 0 : 0;

    const reads = [];
    for (const operation of valid) {
      const opRef = db().doc(`accounts/${accountID}/syncOperations/${operation.id}`);
      const recordRef = db().doc(
        `accounts/${accountID}/records/${recordDocID(operation.category, operation.recordID)}`
      );
      reads.push({
        operation,
        opRef,
        recordRef,
        opSnapshot: await tx.get(opRef),
        recordSnapshot: await tx.get(recordRef),
      });
    }

    const pending = [];
    const acceptedInside = [];
    for (const read of reads) {
      if (read.opSnapshot.exists) {
        acceptedInside.push({
          id: read.operation.id,
          revision: Number(read.opSnapshot.get("revision")) || revision,
        });
        continue;
      }
      pending.push(read);
    }

    for (const read of pending) {
      const { operation, opRef, recordRef } = read;
      const action = operation.action === "delete" ? "delete" : "upsert";
      sequence += 1;
      revision += 1;
      let fields = { payloadBase64: null, payloadJSON: null };
      if (action !== "delete") {
        try {
          fields = payloadFields(operation.payload);
        } catch {
          rejected.push({
            id: operation.id,
            code: "payload-too-large",
            message: "That record is too large to synchronize.",
          });
          sequence -= 1;
          revision -= 1;
          continue;
        }
      }
      const datetime = operation.clientTimestamp ? new Date(operation.clientTimestamp) : now;
      tx.set(recordRef, {
        category: operation.category,
        recordID: operation.recordID,
        action,
        revision,
        sequence,
        updatedAt: now,
        origin: origin || "sync",
        deviceID,
        clientTimestamp: Number.isNaN(datetime.getTime()) ? now : datetime,
        ...fields,
      });
      tx.set(db().doc(`accounts/${accountID}/changes/${sequence}`), {
        sequence,
        category: operation.category,
        recordID: operation.recordID,
        action,
        revision,
        updatedAt: now,
        deviceID,
        ...fields,
      });
      tx.set(opRef, {
        operationID: operation.id,
        revision,
        sequence,
        at: now,
      });
      acceptedInside.push({ id: operation.id, revision });
    }

    tx.set(stateRef(accountID), { sequence, revision, updatedAt: now }, { merge: true });
    return { acceptedInside, revision };
  });

  accepted.push(...result.acceptedInside);
  await markSynced(accountID, deviceID);
  return { accepted, rejected, serverRevision: result.revision };
}

async function listChanges(accountID, cursor, limit) {
  const state = await readState(accountID);
  const from = Math.max(0, Number.parseInt(cursor, 10) || 0);
  const pageSize = clampInt(limit, 1, 500, 200);

  const snapshot = await db()
    .collection(`accounts/${accountID}/changes`)
    .where("sequence", ">", from)
    .orderBy("sequence", "asc")
    .limit(pageSize)
    .get();

  const changes = snapshot.docs.map((doc) => changeJSON(Number(doc.get("sequence")), doc.data()));
  const lastSequence = changes.length > 0 ? changes[changes.length - 1].sequence : from;
  return {
    changes,
    nextCursor: String(lastSequence),
    hasMore: changes.length === pageSize,
    serverRevision: state.revision,
  };
}

// MARK: - Routes

async function handleBootstrap(req, res) {
  requireMethod(req, "POST");
  rateLimit(`bootstrap:${req.socket?.remoteAddress || "unknown"}`, 30, 60_000);
  const body = await readJson(req);
  const payload = await verifyAuth0IDToken(body.auth0IDToken);
  assertDeviceID(body.deviceID);

  const deviceID = body.deviceID;
  const firebaseUID = normalizeAuth0Sub(payload.sub);
  const resolved = await resolveOrCreateAccount({
    sub: payload.sub,
    email: payload.email,
    emailVerified: payload.email_verified === true,
    displayName: payload.name || payload.nickname,
    firebaseUID,
  });
  const { accountID, account } = resolved;
  await ensureFirebaseProfile({
    firebaseUID,
    displayName: payload.name || payload.nickname,
    email: payload.email,
  }).catch(() => {});
  await updateAccountContact(accountID, {
    email: payload.email,
    emailVerified: payload.email_verified === true,
    displayName: payload.name || payload.nickname,
  });

  const existing = await readDeviceDoc(accountID, deviceID);
  if (
    existing &&
    (existing.revocationState === "revoked" || existing.sessionState === "revoked")
  ) {
    const authTime = Number(payload.auth_time || payload.iat || 0);
    const fresh = authTime > 0 && epoch() - authTime <= 300;
    if (!fresh) {
      throw new ApiError(
        403,
        "session-revoked",
        "This device was signed out on another device. Sign in again to restore access."
      );
    }
  }

  const device = await registerDevice(accountID, deviceID, body, {
    reactivate: Boolean(existing && existing.revocationState === "revoked"),
  });
  const session = await createSession(accountID, deviceID);

  let firebaseCustomToken = null;
  try {
    firebaseCustomToken = await firebaseAuth().createCustomToken(firebaseUID, {
      openTunesUserID: accountID,
    });
  } catch {
    firebaseCustomToken = null;
  }

  const refreshedAccount = (await db().doc(`accounts/${accountID}`).get()).data();
  send(res, 200, {
    account: accountProfileJSON(accountID, refreshedAccount || account),
    device,
    sessionID: session.sessionID,
    sessionExpiresAt: iso(session.expiresAt),
    firebaseCustomToken,
  });
}

async function handleProfile(req, res) {
  requireMethod(req, "GET");
  const { accountID, account } = await requireAuthorizedDevice(req);
  const identities = await db().collection(`accounts/${accountID}/identities`).get();
  send(res, 200, {
    account: accountProfileJSON(accountID, account),
    identities: identities.docs.map((doc) => ({
      provider: doc.get("provider") || "auth0",
      subject: doc.get("subject"),
      emailAtLink: doc.get("emailAtLink") || null,
      linkedAt: iso(doc.get("linkedAt") || Date.now()),
    })),
  });
}

async function handleAccountSnapshot(req, res) {
  requireMethod(req, "POST");
  const { accountID } = await requireAuthorizedDevice(req);
  const body = await readJson(req);
  assertRecord(body.category, body.recordID || "");
  const snapshot = await db()
    .doc(`accounts/${accountID}/records/${recordDocID(body.category, body.recordID)}`)
    .get();
  if (!snapshot.exists) {
    send(res, 200, { document: null });
    return;
  }
  const data = snapshot.data();
  if (data.action === "delete") {
    send(res, 200, { document: null });
    return;
  }
  send(res, 200, { document: data.payloadJSON || null, revision: data.revision || 0 });
}

async function handleRestore(req, res) {
  requireMethod(req, "POST");
  const { accountID } = await requireAuthorizedDevice(req);
  const categories = [];
  let totalRecords = 0;
  for (const category of ACCOUNT_RECORD_CATEGORIES) {
    const snapshot = await db()
      .collection(`accounts/${accountID}/records`)
      .where("category", "==", category)
      .count()
      .get();
    const count = snapshot.data().count;
    totalRecords += count;
    categories.push({ category, recordCount: count });
  }
  const state = await readState(accountID);
  send(res, 200, {
    categories,
    totalRecords,
    serverRevision: state.revision,
  });
}

async function handleMigrate(req, res) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const body = await readJson(req);
  const operations = Array.isArray(body.operations) ? body.operations : [];
  const receipt = await pushOperations(accountID, deviceID, operations, "migration");
  send(res, 200, receipt);
}

async function handleLink(req, res) {
  requireMethod(req, "POST");
  const { accountID, account } = await requireAuthorizedDevice(req);
  const body = await readJson(req);
  const payload = await verifyAuth0IDToken(body.auth0IDToken);
  if (payload.email_verified !== true) {
    throw new ApiError(422, "email-unverified", "Verify the email address on both identities before linking.");
  }
  let result;
  try {
    result = await linkVerifiedIdentity(accountID, account, payload);
  } catch (error) {
    if (error && error.message === "identity-linked-elsewhere") {
      throw new ApiError(409, "identity-in-use", "That identity already belongs to another OpenTunes account.");
    }
    throw error;
  }
  if (!result.linked) {
    throw new ApiError(422, "link-rejected", result.reason || "The identity could not be linked.");
  }
  send(res, 200, { linked: true });
}

async function handleDeleteAccount(req, res) {
  requireMethod(req, "DELETE");
  const { accountID } = await requireAuthorizedDevice(req);
  const body = await readJson(req);
  if (body.confirm !== "DELETE") {
    throw new ApiError(422, "confirmation-required", 'Send { "confirm": "DELETE" } to delete the account.');
  }
  await deleteAccountData(accountID);
  send(res, 200, { deleted: true });
}

async function handleFirebaseToken(req, res) {
  requireMethod(req, "POST");
  rateLimit(`token:${req.socket?.remoteAddress || "unknown"}`, 60, 60_000);
  const body = await readJson(req);
  const payload = await verifyAuth0IDToken(body.auth0IDToken);
  const firebaseUID = normalizeAuth0Sub(payload.sub);
  const { accountID } = await resolveOrCreateAccount({
    sub: payload.sub,
    email: payload.email,
    emailVerified: payload.email_verified === true,
    displayName: payload.name || payload.nickname,
    firebaseUID,
  });
  await ensureFirebaseProfile({
    firebaseUID,
    displayName: payload.name || payload.nickname,
    email: payload.email,
  }).catch(() => {});
  const customToken = await firebaseAuth().createCustomToken(firebaseUID, {
    openTunesUserID: accountID,
  });
  send(res, 200, { customToken, uid: firebaseUID, openTunesUserID: accountID });
}

async function handleSessionRefresh(req, res) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const session = await createSession(accountID, deviceID);
  send(res, 200, { sessionID: session.sessionID, sessionExpiresAt: iso(session.expiresAt) });
}

async function handleSessionRevoke(req, res) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const body = await readJson(req);
  if (body.sessionID && isValidSessionID(body.sessionID)) {
    await db().doc(`accounts/${accountID}/sessions/${body.sessionID}`).update({
      state: "revoked",
      revokedAt: new Date(),
    });
  } else {
    await revokeSessions(accountID, deviceID);
  }
  send(res, 200, { revoked: true });
}

async function handleDevices(req, res) {
  // Listing is account data, not device data: an authenticated owner can always see the
  // devices on their account, even before this installation has registered itself. A device
  // that was revoked elsewhere is still refused, so revocation stays enforced.
  const { accountID } = await requireAccount(req);
  const deviceID = deviceHeader(req);
  if (!isValidDeviceID(deviceID)) {
    throw new ApiError(403, "device-required", "This request must name the signed-in device.");
  }
  if (req.method === "GET") {
    const self = await readDeviceDoc(accountID, deviceID);
    if (self && (self.revocationState === "revoked" || self.sessionState === "revoked")) {
      throw new ApiError(403, "session-revoked", "This device was signed out on another device. Sign in again to continue.");
    }
    const snapshot = await db().collection(`accounts/${accountID}/devices`).get();
    const devices = snapshot.docs.map((doc) =>
      deviceJSON(accountID, doc.id, doc.data(), deviceID)
    );
    send(res, 200, { devices });
    return;
  }
  throw new ApiError(405, "method-not-allowed", "That method is not supported here.");
}

async function handleDeviceRegister(req, res) {
  requireMethod(req, "POST");
  // A signed-in installation has no device document until it registers, so this route
  // proves account ownership from the verified session plus the device header instead of
  // requiring an existing registration. Requiring one made first registration impossible
  // and left new devices missing from Manage Devices.
  const { accountID } = await requireAccount(req);
  const deviceID = deviceHeader(req);
  if (!isValidDeviceID(deviceID)) {
    throw new ApiError(403, "device-required", "This request must name the signed-in device.");
  }
  const body = await readJson(req);
  if (body.deviceID && body.deviceID !== deviceID) {
    throw new ApiError(403, "device-mismatch", "A device may only register itself.");
  }
  const existing = await readDeviceDoc(accountID, deviceID);
  if (existing && existing.revocationState === "revoked") {
    throw new ApiError(403, "session-revoked", "This device was signed out. Sign in again to continue.");
  }
  const device = await registerDevice(accountID, deviceID, body);
  send(res, 200, { device });
}

async function handleDeviceByID(req, res, id) {
  assertDeviceID(id);
  const { accountID, deviceID } = await requireAuthorizedDevice(req);

  if (req.method === "GET") {
    const data = await readDeviceDoc(accountID, id);
    if (!data) throw new ApiError(404, "device-not-found", "That device is not registered.");
    send(res, 200, { device: deviceJSON(accountID, id, data, deviceID) });
    return;
  }

  if (req.method === "PATCH") {
    const body = await readJson(req);
    const name = safeName(body.name, 64);
    if (!name) throw new ApiError(422, "invalid-name", "Device names must be 1–64 characters.");
    const ref = db().doc(`accounts/${accountID}/devices/${id}`);
    const snapshot = await ref.get();
    if (!snapshot.exists) throw new ApiError(404, "device-not-found", "That device is not registered.");
    await ref.update({ customName: name, updatedAt: new Date() });
    const updated = await ref.get();
    send(res, 200, { device: deviceJSON(accountID, id, updated.data(), deviceID) });
    return;
  }

  if (req.method === "DELETE") {
    const ref = db().doc(`accounts/${accountID}/devices/${id}`);
    const snapshot = await ref.get();
    if (!snapshot.exists) throw new ApiError(404, "device-not-found", "That device is not registered.");
    await revokeSessions(accountID, id);
    await ref.delete();
    send(res, 200, { removed: id });
    return;
  }

  throw new ApiError(405, "method-not-allowed", "That method is not supported here.");
}

async function handleDeviceRevoke(req, res, id) {
  requireMethod(req, "POST");
  assertDeviceID(id);
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  if (id === deviceID) {
    throw new ApiError(422, "cannot-revoke-self", "Sign out this device instead of revoking it remotely.");
  }
  const data = await readDeviceDoc(accountID, id);
  if (!data) throw new ApiError(404, "device-not-found", "That device is not registered.");
  await revokeDevice(accountID, id);
  send(res, 200, { revoked: id });
}

async function handleRevokeOthers(req, res) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const snapshot = await db().collection(`accounts/${accountID}/devices`).get();
  const revoked = [];
  for (const doc of snapshot.docs) {
    if (doc.id === deviceID) continue;
    if (doc.get("sessionState") === "revoked") continue;
    await revokeDevice(accountID, doc.id);
    revoked.push(doc.id);
  }
  send(res, 200, { revoked });
}

async function handleSyncChanges(req, res) {
  requireMethod(req, "GET");
  const { accountID } = await requireAuthorizedDevice(req);
  const query = req.query || {};
  const page = await listChanges(accountID, query.cursor, query.limit);
  send(res, 200, page);
}

async function handleSyncBatch(req, res) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const body = await readJson(req);
  const receipt = await pushOperations(accountID, deviceID, body.operations, "sync");
  send(res, 200, receipt);
}

async function handleSyncStatus(req, res) {
  requireMethod(req, "GET");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const state = await readState(accountID);
  const device = await readDeviceDoc(accountID, deviceID);
  const since = device && device.lastSyncedAt ? device.lastSyncedAt : new Date(0);
  const snapshot = await db()
    .collection(`accounts/${accountID}/changes`)
    .where("updatedAt", ">", since)
    .count()
    .get();
  send(res, 200, {
    serverRevision: state.revision,
    pendingDeviceOperations: snapshot.data().count,
    lastServerWriteAt: state.updatedAt ? iso(state.updatedAt) : null,
  });
}

async function handleIntelligenceEvents(req, res) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const body = await readJson(req);
  const events = Array.isArray(body.events) ? body.events.slice(0, MAX_EVENTS) : [];
  if (events.length === 0) {
    throw new ApiError(422, "empty-events", "No listening events were supplied.");
  }

  const acceptedIDs = [];
  const duplicateIDs = [];
  const prepared = [];
  for (const event of events) {
    if (!event || typeof event.id !== "string" || event.id.length === 0 || event.id.length > 100) {
      continue;
    }
    if (typeof event.type !== "string" || event.type.length > 60) continue;
    const ref = db().doc(`accounts/${accountID}/processedEvents/${event.id}`);
    const snapshot = await ref.get();
    if (snapshot.exists) {
      duplicateIDs.push(event.id);
      continue;
    }
    prepared.push({ event, ref });
    acceptedIDs.push(event.id);
  }

  const batch = db().batch();
  let checkpoint = null;
  const occurred = [];
  for (const { event, ref } of prepared) {
    const date = new Date(event.occurredAt || Date.now());
    const validDate = Number.isNaN(date.getTime()) ? new Date() : date;
    occurred.push(validDate.getTime());
    batch.set(ref, {
      eventID: event.id,
      type: event.type,
      occurrence: validDate,
      deviceID,
      processedAt: new Date(),
    });
    batch.set(db().doc(`accounts/${accountID}/listeningEvents/${event.id}`), {
      eventID: event.id,
      type: event.type,
      occurrence: validDate,
      deviceID: typeof event.deviceID === "string" ? event.deviceID : deviceID,
      payloadBase64: typeof event.payload === "string" ? event.payload : null,
      ingestedAt: new Date(),
    });
  }
  if (prepared.length > 0) {
    await batch.commit();
    const latest = occurred.length > 0 ? new Date(Math.max(...occurred)) : new Date();
    checkpoint = iso(latest);
    await db().doc(`accounts/${accountID}/intelligenceState/checkpoint`).set(
      {
        lastEventAt: latest,
        lastEventID: prepared[prepared.length - 1].event.id,
        updatedAt: new Date(),
      },
      { merge: true }
    );
  }

  send(res, 200, { acceptedIDs, duplicateIDs, checkpoint });
}

function snapshotJSON(accountID, data) {
  return {
    accountID,
    system: data.system,
    schemaVersion: Number(data.schemaVersion) || 1,
    algorithmVersion: data.algorithmVersion || "1",
    modelVersion: data.modelVersion || "1",
    revision: Number(data.revision) || 0,
    createdAt: iso(data.createdAt || Date.now()),
    checksum: data.checksum,
    encoding: data.encoding || "zlib",
    compatibility: Array.isArray(data.compatibility) ? data.compatibility : [],
    payload: "",
  };
}

async function handleIntelligenceSnapshot(req, res) {
  const { accountID } = await requireAuthorizedDevice(req);
  const query = req.query || {};

  if (req.method === "GET") {
    const system = safeName(query.system, 60);
    if (!system) throw new ApiError(422, "invalid-system", "Name an intelligence system.");
    const revision = await readState(accountID);
    const snapshot = await db().doc(`accounts/${accountID}/intelligenceSnapshots/${system}`).get();
    if (!snapshot.exists) {
      send(res, 200, { snapshot: null, serverRevision: revision.revision });
      return;
    }
    const data = snapshot.data();
    send(res, 200, {
      snapshot: snapshotJSON(accountID, data),
      payloadBase64: data.payloadBase64 || null,
      serverRevision: revision.revision,
    });
    return;
  }

  requireMethod(req, "POST");

  if (query.action === "uploadURL") {
    const body = await readJson(req);
    const system = safeName(body.system, 60);
    const revision = Number(body.revision) || 0;
    if (!system || revision <= 0) {
      throw new ApiError(422, "invalid-upload", "Name the system and revision for the upload.");
    }
    const objectPath = `accounts/${accountID}/intelligence/${system}/${revision}.zlib`;
    const file = storage().file(objectPath);
    const [uploadURL] = await file.getSignedUrl({
      action: "write",
      expires: Date.now() + 10 * 60 * 1000,
      contentType: "application/zlib",
    });
    send(res, 200, { uploadURL, objectPath });
    return;
  }

  const body = await readJson(req);
  const system = safeName(body.system, 60);
  if (!system) throw new ApiError(422, "invalid-system", "Name an intelligence system.");
  const revision = Number(body.revision) || 0;
  if (revision <= 0) throw new ApiError(422, "invalid-revision", "Snapshots need a positive revision.");
  if (typeof body.checksum !== "string" || !/^[0-9a-f]{64}$/i.test(body.checksum)) {
    throw new ApiError(422, "invalid-checksum", "Snapshots need a SHA-256 checksum.");
  }

  let payloadBase64 = typeof body.payloadBase64 === "string" ? body.payloadBase64 : "";
  if (body.objectPath) {
    const expected = `accounts/${accountID}/intelligence/${system}/${revision}.zlib`;
    if (body.objectPath !== expected) {
      throw new ApiError(403, "invalid-object-path", "That upload path does not belong to this snapshot.");
    }
    const [data] = await storage().file(expected).download();
    payloadBase64 = data.toString("base64");
  }
  if (!payloadBase64) {
    throw new ApiError(422, "missing-payload", "The snapshot payload is missing.");
  }

  const snapshotRef = db().doc(`accounts/${accountID}/intelligenceSnapshots/${system}`);
  await db().runTransaction(async (tx) => {
    const existing = await tx.get(snapshotRef);
    if (existing.exists && Number(existing.get("revision")) >= revision) {
      throw new ApiError(409, "stale-snapshot", "A newer intelligence snapshot is already stored.");
    }
    tx.set(snapshotRef, {
      system,
      schemaVersion: Number(body.schemaVersion) || 1,
      algorithmVersion: safeName(body.algorithmVersion, 40) || "1",
      modelVersion: safeName(body.modelVersion, 40) || "1",
      revision,
      checksum: body.checksum.toLowerCase(),
      encoding: body.encoding === "zlib" ? "zlib" : "zlib",
      compatibility: Array.isArray(body.compatibility) ? body.compatibility.slice(0, 8) : [],
      payloadBase64,
      objectPath: body.objectPath || null,
      createdAt: new Date(),
    });
  });

  send(res, 200, { revision });
}

async function handleIntelligenceRecompute(req, res) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const events = await db()
    .collection(`accounts/${accountID}/listeningEvents`)
    .orderBy("occurrence", "desc")
    .limit(2000)
    .get();

  const songPlays = new Map();
  const artistPlays = new Map();
  const skipCounts = new Map();
  const completionCounts = new Map();
  let lastEventAt = null;

  for (const doc of events.docs) {
    const data = doc.data();
    const decoded = decodeBase64Json(data.payloadBase64 || "", 900 * 1024).json;
    const songID = decoded && typeof decoded.songID === "string" ? decoded.songID : null;
    const artistID = decoded && typeof decoded.artistID === "string" ? decoded.artistID : null;
    if (data.occurrence) {
      const time = data.occurrence.toDate ? data.occurrence.toDate() : new Date(data.occurrence);
      if (!lastEventAt || time > lastEventAt) lastEventAt = time;
    }
    if (data.type === "songStarted") {
      if (songID) songPlays.set(songID, (songPlays.get(songID) || 0) + 1);
      if (artistID) artistPlays.set(artistID, (artistPlays.get(artistID) || 0) + 1);
    } else if (data.type === "songSkipped" && songID) {
      skipCounts.set(songID, (skipCounts.get(songID) || 0) + 1);
    } else if (data.type === "songCompleted" && songID) {
      completionCounts.set(songID, (completionCounts.get(songID) || 0) + 1);
    }
  }

  const maxPlays = Math.max(1, ...artistPlays.values());
  const artistAffinities = {};
  for (const [artistID, count] of artistPlays) {
    artistAffinities[artistID] = {
      score: Math.max(-1, Math.min(1, Math.log1p(count) / Math.log1p(maxPlays))),
      observations: count,
      updatedAt: iso(lastEventAt || Date.now()),
    };
  }

  const profile = {
    schemaVersion: 1,
    accountID,
    revision: 0,
    updatedAt: iso(lastEventAt || Date.now()),
    artistAffinities,
    songPlays: Object.fromEntries(songPlays),
    skipCounts: Object.fromEntries(skipCounts),
    completionCounts: Object.fromEntries(completionCounts),
    sourceDeviceID: deviceID,
  };
  const raw = Buffer.from(JSON.stringify(profile), "utf8");
  const checksum = sha256(raw);
  const compressed = zlib.deflateSync(raw);

  const snapshotRef = db().doc(`accounts/${accountID}/intelligenceSnapshots/recommendationKit`);
  const revision = await db().runTransaction(async (tx) => {
    const existing = await tx.get(snapshotRef);
    const next = (existing.exists ? Number(existing.get("revision")) || 0 : 0) + 1;
    tx.set(snapshotRef, {
      system: "recommendationKit",
      schemaVersion: 1,
      algorithmVersion: "cloud-aggregate-1",
      modelVersion: "1",
      revision: next,
      checksum,
      encoding: "zlib",
      compatibility: ["ios", "macos"],
      payloadBase64: compressed.toString("base64"),
      objectPath: null,
      createdAt: new Date(),
    });
    return next;
  });

  send(res, 200, {
    revision,
    eventCount: events.size,
    artistCount: artistPlays.size,
    songCount: songPlays.size,
  });
}

async function handlePlaybackCommand(req, res) {
  const { accountID, deviceID } = await requireAuthorizedDevice(req);

  if (req.method === "PATCH") {
    const body = await readJson(req);
    const commandID = safeName(body.commandID, 100);
    const allowed = new Set(["acknowledged", "failed", "rejected"]);
    if (!commandID || !allowed.has(body.state)) {
      throw new ApiError(422, "invalid-acknowledgment", "A command id and final state are required.");
    }
    const commandSnapshot = await db()
      .doc(`accounts/${accountID}/playbackCommands/${commandID}`)
      .get();
    if (!commandSnapshot.exists) {
      throw new ApiError(404, "command-not-found", "That command no longer exists.");
    }
    if (commandSnapshot.get("targetDeviceID") !== deviceID) {
      throw new ApiError(403, "wrong-device", "Only the target device may acknowledge a command.");
    }
    await rtdb().ref(`commandAcknowledgments/${accountID}/${commandID}`).set({
      commandID,
      state: body.state,
      deviceID,
      acknowledgedAt: Date.now(),
      detail: safeName(body.detail, 200) || null,
    });
    send(res, 200, { commandID, state: body.state, detail: null });
    return;
  }

  requireMethod(req, "POST");
  const body = await readJson(req);
  const command = body.command;
  if (!command || typeof command !== "object") {
    throw new ApiError(422, "missing-command", "A playback command is required.");
  }
  if (!REMOTE_COMMANDS.has(command.type)) {
    throw new ApiError(422, "unsupported-command", "That command is not supported.");
  }
  assertDeviceID(command.targetDeviceID);
  const target = await readDeviceDoc(accountID, command.targetDeviceID);
  if (!target || target.revocationState === "revoked" || target.sessionState === "revoked") {
    throw new ApiError(403, "target-unavailable", "That device is not available for playback.");
  }
  if (command.sourceDeviceID !== deviceID) {
    throw new ApiError(403, "source-mismatch", "A command must name the sending device.");
  }
  const createdAt = new Date(command.createdAt || Date.now());
  const expiresAt = new Date(command.expiresAt || createdAt.getTime() + 30_000);
  if (Number.isNaN(expiresAt.getTime()) || expiresAt.getTime() <= Date.now()) {
    throw new ApiError(410, "command-expired", "That command expired before it could be sent.");
  }
  const commandID = safeName(command.id, 100);
  if (!commandID) throw new ApiError(422, "invalid-command-id", "The command needs an identifier.");

  const commandRef = rtdb().ref(
    `remoteCommands/${accountID}/${command.targetDeviceID}/${commandID}`
  );
  const existing = await commandRef.once("value");
  if (existing.exists()) {
    throw new ApiError(409, "command-replayed", "That command was already delivered.");
  }

  const normalized = {
    id: commandID,
    accountID,
    sourceDeviceID: deviceID,
    targetDeviceID: command.targetDeviceID,
    sessionID: command.sessionID,
    type: command.type,
    parameters: command.parameters || {},
    createdAt: createdAt.getTime(),
    expiresAt: expiresAt.getTime(),
    expectedRevision: Number(command.expectedRevision) || null,
    state: "delivered",
  };

  await db().doc(`accounts/${accountID}/playbackCommands/${commandID}`).set({
    ...normalized,
    deliveredAt: new Date(),
  });
  await commandRef.set(normalized);
  send(res, 200, {
    commandID,
    state: "delivered",
    detail: null,
  });
}

async function handlePlaybackHandoff(req, res) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const body = await readJson(req);
  const session = body.handoff || body.session;
  if (!session || typeof session !== "object") {
    throw new ApiError(422, "missing-handoff", "A handoff session is required.");
  }
  assertDeviceID(session.originDeviceID);
  assertDeviceID(session.destinationDeviceID);
  if (session.originDeviceID !== deviceID) {
    throw new ApiError(403, "origin-mismatch", "A handoff must start on this device.");
  }
  const destination = await readDeviceDoc(accountID, session.destinationDeviceID);
  if (!destination || destination.revocationState === "revoked" || destination.sessionState === "revoked") {
    throw new ApiError(403, "destination-unavailable", "The other device cannot receive playback.");
  }
  const capabilities = Array.isArray(destination.capabilities) ? destination.capabilities : [];
  if (!capabilities.includes("handoff")) {
    throw new ApiError(409, "handoff-unsupported", "The other device does not support playback handoff.");
  }

  const handoffID = safeName(session.id, 100) || `${Date.now()}`;
  const payload = {
    id: handoffID,
    accountID,
    originDeviceID: deviceID,
    destinationDeviceID: session.destinationDeviceID,
    sessionID: session.sessionID,
    track: session.track || null,
    positionSeconds: Number(session.positionSeconds) || 0,
    queue: Array.isArray(session.queue) ? session.queue.slice(0, 500) : [],
    shuffleEnabled: Boolean(session.shuffleEnabled),
    repeatMode: session.repeatMode || "off",
    state: "requested",
    requestedAt: Date.now(),
  };
  await rtdb().ref(`handoffs/${accountID}/${handoffID}`).set(payload);
  await db().doc(`accounts/${accountID}/handoffs/${handoffID}`).set({
    ...payload,
    requestedAt: new Date(),
  });
  send(res, 200, { handoffID, state: "requested" });
}

async function handleBackups(req, res) {
  const { accountID } = await requireAuthorizedDevice(req);

  if (req.method === "GET") {
    const snapshot = await db()
      .collection(`accounts/${accountID}/backups`)
      .orderBy("createdAt", "desc")
      .limit(20)
      .get();
    const backups = snapshot.docs.map((doc) => ({
      backupID: doc.id,
      createdAt: iso(doc.get("createdAt") || Date.now()),
      recordCount: Number(doc.get("recordCount")) || 0,
      checksum: doc.get("checksum") || null,
      byteCount: Number(doc.get("byteCount")) || 0,
    }));
    send(res, 200, { backups });
    return;
  }

  requireMethod(req, "POST");
  const recordsSnapshot = await db().collection(`accounts/${accountID}/records`).get();
  const records = recordsSnapshot.docs.map((doc) => {
    const data = doc.data();
    return {
      category: data.category,
      recordID: data.recordID,
      action: data.action,
      payloadBase64: data.payloadBase64 || null,
      revision: data.revision || 0,
    };
  });
  const document = {
    version: 1,
    accountID,
    createdAt: iso(Date.now()),
    records,
  };
  const raw = Buffer.from(JSON.stringify(document), "utf8");
  const checksum = sha256(raw);
  const backupID = `bkp_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`;
  const objectPath = `accounts/${accountID}/backups/${backupID}.json`;
  await storage().file(objectPath).save(raw, {
    contentType: "application/json",
    resumable: false,
  });
  await db().doc(`accounts/${accountID}/backups/${backupID}`).set({
    backupID,
    createdAt: new Date(),
    recordCount: records.length,
    checksum,
    byteCount: raw.length,
    objectPath,
  });
  send(res, 200, {
    backupID,
    createdAt: iso(Date.now()),
    recordCount: records.length,
    checksum,
    byteCount: raw.length,
  });
}

async function handleBackupRestore(req, res, backupID) {
  requireMethod(req, "POST");
  const { accountID, deviceID } = await requireAuthorizedDevice(req);
  const manifest = await db().doc(`accounts/${accountID}/backups/${backupID}`).get();
  if (!manifest.exists) {
    throw new ApiError(404, "backup-not-found", "That backup does not exist.");
  }
  const objectPath = manifest.get("objectPath");
  const [data] = await storage().file(objectPath).download();
  if (sha256(data) !== manifest.get("checksum")) {
    throw new ApiError(409, "backup-corrupt", "The backup failed its integrity check.");
  }
  let document;
  try {
    document = JSON.parse(data.toString("utf8"));
  } catch {
    throw new ApiError(409, "backup-corrupt", "The backup could not be read.");
  }
  if (document.accountID !== accountID) {
    throw new ApiError(403, "backup-owner", "That backup belongs to another account.");
  }

  const operations = (document.records || [])
    .filter((record) => RECORD_ID_PATTERN.test(record.recordID || ""))
    .slice(0, MAX_OPERATIONS)
    .map((record) => ({
      id: `restore-${backupID}-${record.category}-${record.recordID}`.slice(0, 100),
      category: record.category,
      recordID: record.recordID,
      action: record.action === "delete" ? "delete" : "upsert",
      payload: record.payloadBase64 || null,
      clientTimestamp: new Date().toISOString(),
    }));
  const receipt = await pushOperations(accountID, deviceID, operations, "restore");
  send(res, 200, {
    restored: receipt.accepted.length,
    skipped: receipt.rejected.length + Math.max(0, (document.records || []).length - operations.length),
    serverRevision: receipt.serverRevision,
  });
}

// MARK: - Dispatch

module.exports = handle(async (req, res) => {
  const segments = routeSegments(req);
  const [root, second, third, fourth] = segments;

  if (!root) {
    send(res, 200, { ok: true, service: "opentune-account-api" });
    return;
  }

  if (root === "account") {
    if (second === "bootstrap") return handleBootstrap(req, res);
    if (second === "profile") return handleProfile(req, res);
    if (second === "snapshot") return handleAccountSnapshot(req, res);
    if (second === "restore") return handleRestore(req, res);
    if (second === "migrate") return handleMigrate(req, res);
    if (second === "link") return handleLink(req, res);
    if (!second) return handleDeleteAccount(req, res);
  }

  if (root === "auth") {
    if (second === "firebase-token") return handleFirebaseToken(req, res);
    if (second === "session" && third === "refresh") return handleSessionRefresh(req, res);
    if (second === "session" && third === "revoke") return handleSessionRevoke(req, res);
  }

  if (root === "devices") {
    if (!second) return handleDevices(req, res);
    if (second === "register") return handleDeviceRegister(req, res);
    if (second === "revoke-others") return handleRevokeOthers(req, res);
    if (third === "revoke" && fourth === undefined) return handleDeviceRevoke(req, res, second);
    if (second && !third) return handleDeviceByID(req, res, second);
  }

  if (root === "sync") {
    if (second === "changes") return handleSyncChanges(req, res);
    if (second === "batch") return handleSyncBatch(req, res);
    if (second === "status") return handleSyncStatus(req, res);
  }

  if (root === "intelligence") {
    if (second === "events") return handleIntelligenceEvents(req, res);
    if (second === "snapshot") return handleIntelligenceSnapshot(req, res);
    if (second === "recompute") return handleIntelligenceRecompute(req, res);
  }

  if (root === "playback") {
    if (second === "command") return handlePlaybackCommand(req, res);
    if (second === "handoff") return handlePlaybackHandoff(req, res);
  }

  if (root === "backups") {
    if (!second) return handleBackups(req, res);
    if (second && !third && req.method === "POST") return handleBackupRestore(req, res, second);
  }

  throw new ApiError(404, "not-found", "That OpenTunes cloud route does not exist.");
});

module.exports.pushOperations = pushOperations;
module.exports.listChanges = listChanges;
module.exports.ACCOUNT_RECORD_CATEGORIES = ACCOUNT_RECORD_CATEGORIES;
module.exports.routeSegments = routeSegments;
