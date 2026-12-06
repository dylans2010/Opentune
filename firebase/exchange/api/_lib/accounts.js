// Permanent account identity resolution.
//
// The `OpenTunesUserID` is generated here, on the trusted backend, exactly once
// per Auth0 subject. Concurrent first sign-ins race inside a Firestore
// transaction, so two devices can never create two accounts.

const { admin, auth, db } = require("./admin");
const { iso, newOpenTunesUserID, normalizedEmail, safeName } = require("./util");

function accountProfileJSON(accountID, data) {
  return {
    openTunesUserID: accountID,
    auth0SubjectID: data.auth0SubjectID,
    firebaseUID: data.firebaseUID,
    email: data.email || null,
    emailVerified: Boolean(data.emailVerified),
    displayName: data.displayName || null,
    createdAt: iso(data.createdAt || Date.now()),
  };
}

/// Creates the public social profile document (`users/{firebaseUID}`) the first time an
/// account is resolved, so social features and the Firebase diagnostic never depend on the
/// app's onboarding form having run. An existing profile is never overwritten.
async function ensureFirebaseProfile({ firebaseUID, displayName, email }) {
  if (typeof firebaseUID !== "string" || firebaseUID.length === 0) return false;
  const ref = db().doc(`users/${firebaseUID}`);
  const snapshot = await ref.get();
  if (snapshot.exists) return false;

  const fallback = String(email || "").split("@")[0];
  const name = (safeName(displayName, 80) || safeName(fallback, 80) || "OpenTunes Listener");
  const now = admin.firestore.FieldValue.serverTimestamp();
  await ref.set({
    id: firebaseUID,
    displayName: name,
    profileVisibility: "friendsOnly",
    listeningVisibility: "friendsOnly",
    messagingPreference: "friendsOnly",
    friendshipPreference: "everyone",
    accountStatus: "active",
    createdAt: now,
    updatedAt: now,
    schemaVersion: 1,
  });
  return true;
}

async function accountByID(accountID) {
  const snapshot = await db().doc(`accounts/${accountID}`).get();
  return snapshot.exists ? snapshot.data() : null;
}

/**
 * Resolves the account for a verified Auth0 identity, creating it atomically
 * on first use. Returns `{ accountID, account, created }`.
 */
async function resolveOrCreateAccount({ sub, email, emailVerified, displayName, firebaseUID }) {
  const subjectRef = db().doc(`auth0Subjects/${sub}`);
  const created = { value: false };

  const accountID = await db().runTransaction(async (tx) => {
    const subjectSnapshot = await tx.get(subjectRef);
    if (subjectSnapshot.exists) {
      const existingID = subjectSnapshot.get("accountID");
      const accountSnapshot = await tx.get(db().doc(`accounts/${existingID}`));
      if (!accountSnapshot.exists) {
        throw new Error("account-mapping-without-account");
      }
      return existingID;
    }

    const newID = newOpenTunesUserID();
    const now = new Date();
    const normalized = normalizedEmail(email);

    tx.set(db().doc(`accounts/${newID}`), {
      openTunesUserID: newID,
      auth0SubjectID: sub,
      firebaseUID,
      email: normalized || null,
      emailVerified: Boolean(emailVerified),
      displayName: safeName(displayName, 120) || null,
      createdAt: now,
      updatedAt: now,
      schemaVersion: 1,
    });
    tx.set(subjectRef, {
      accountID: newID,
      subject: sub,
      createdAt: now,
    });
    tx.set(db().doc(`firebaseUIDs/${firebaseUID}`), {
      accountID: newID,
      firebaseUID,
      createdAt: now,
    });
    tx.set(db().doc(`accounts/${newID}/identities/${sub.replace(/\//g, "_")}`), {
      provider: "auth0",
      subject: sub,
      emailAtLink: normalized || null,
      linkedAt: now,
    });
    tx.set(db().doc(`accounts/${newID}/syncState/current`), {
      sequence: 0,
      revision: 0,
      updatedAt: now,
    });
    created.value = true;
    return newID;
  });

  const account = await accountByID(accountID);
  if (!account) throw new Error("account-missing-after-create");
  return { accountID, account, created: created.value };
}

/** Refreshes contact fields without letting them change the account key. */
async function updateAccountContact(accountID, { email, emailVerified, displayName }) {
  const normalized = normalizedEmail(email);
  const update = {
    updatedAt: new Date(),
    emailVerified: Boolean(emailVerified),
  };
  if (normalized) update.email = normalized;
  if (displayName) update.displayName = safeName(displayName, 120);
  await db().doc(`accounts/${accountID}`).update(update);
}

/**
 * Links a second verified Auth0 identity to an existing account.
 * Requires both tokens to be verified and the emails to match.
 */
async function linkVerifiedIdentity(accountID, currentAccount, payload) {
  const secondSub = payload.sub;
  const secondEmail = normalizedEmail(payload.email);
  const accountEmail = normalizedEmail(currentAccount.email);

  if (!payload.email_verified || !secondEmail) {
    return { linked: false, reason: "The second identity has no verified email address." };
  }
  if (!accountEmail || secondEmail !== accountEmail) {
    return { linked: false, reason: "Both identities must share a verified email address." };
  }
  if (secondSub === currentAccount.auth0SubjectID) {
    return { linked: false, reason: "That identity is already this account." };
  }

  const subjectRef = db().doc(`auth0Subjects/${secondSub}`);
  let linked = false;
  await db().runTransaction(async (tx) => {
    const existing = await tx.get(subjectRef);
    if (existing.exists) {
      if (existing.get("accountID") !== accountID) {
        throw new Error("identity-linked-elsewhere");
      }
      linked = true;
      return;
    }
    const now = new Date();
    tx.set(subjectRef, { accountID, subject: secondSub, createdAt: now });
    tx.set(db().doc(`accounts/${accountID}/identities/${secondSub.replace(/\//g, "_")}`), {
      provider: "auth0",
      subject: secondSub,
      emailAtLink: secondEmail,
      linkedAt: now,
    });
    linked = true;
  });
  return { linked, reason: linked ? null : "The identity could not be linked." };
}

async function deleteAccountData(accountID) {
  const account = await accountByID(accountID);
  const firebaseUID = account && account.firebaseUID;
  const subject = account && account.auth0SubjectID;

  await db().recursiveDelete(db().doc(`accounts/${accountID}`)).catch(() => {});
  if (subject) {
    await db().doc(`auth0Subjects/${subject}`).delete().catch(() => {});
  }
  if (firebaseUID) {
    await db().doc(`firebaseUIDs/${firebaseUID}`).delete().catch(() => {});
    await auth().deleteUser(firebaseUID).catch(() => {});
  }
}

module.exports = {
  accountByID,
  accountProfileJSON,
  deleteAccountData,
  ensureFirebaseProfile,
  linkVerifiedIdentity,
  resolveOrCreateAccount,
  updateAccountContact,
};
