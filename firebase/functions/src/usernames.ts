import { FieldValue } from "firebase-admin/firestore";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import { db, requireNonAnonymousAuth, requireNonEmptyString } from "./common";

const USERNAME_PATTERN = /^[a-z0-9._]{3,24}$/;

const RESERVED_USERNAMES = new Set([
  "admin",
  "administrator",
  "api",
  "bot",
  "dj",
  "everyone",
  "help",
  "here",
  "me",
  "mod",
  "moderator",
  "null",
  "official",
  "openshare",
  "opensocial",
  "opensocialkit",
  "opentune",
  "privacy",
  "root",
  "security",
  "staff",
  "support",
  "system",
  "terms",
  "undefined",
  "you",
]);

export function normalizeUsername(raw: string): string {
  const normalized = raw.trim().toLowerCase();
  if (!USERNAME_PATTERN.test(normalized)) {
    throw new HttpsError(
      "invalid-argument",
      "Username must be 3-24 characters and contain only a-z, 0-9, '.', or '_'."
    );
  }
  if (
    normalized.startsWith(".") ||
    normalized.endsWith(".") ||
    normalized.includes("..")
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Username cannot start or end with '.' or contain consecutive periods."
    );
  }
  if (RESERVED_USERNAMES.has(normalized)) {
    throw new HttpsError(
      "invalid-argument",
      "That username is reserved and cannot be claimed."
    );
  }
  return normalized;
}

interface ReserveUsernameRequest {
  username: string;
}

export const reserveUsername = onCall<ReserveUsernameRequest>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const rawUsername = requireNonEmptyString(request.data?.username, "username", 32);
    const normalized = normalizeUsername(rawUsername);

    const firestore = db();
    const userRef = firestore.collection("users").doc(uid);
    const newUsernameRef = firestore.collection("usernames").doc(normalized);

    await firestore.runTransaction(async (tx) => {
      const [userSnap, targetSnap] = await Promise.all([
        tx.get(userRef),
        tx.get(newUsernameRef),
      ]);

      const currentUsername = userSnap.exists
        ? (userSnap.get("usernameLower") as string | undefined)
        : undefined;

      if (currentUsername === normalized) {
        return;
      }

      if (targetSnap.exists && targetSnap.get("uid") !== uid) {
        throw new HttpsError("already-exists", "Username is already taken.");
      }

      if (currentUsername && currentUsername !== normalized) {
        const oldUsernameRef = firestore.collection("usernames").doc(currentUsername);
        const oldSnap = await tx.get(oldUsernameRef);
        if (oldSnap.exists && oldSnap.get("uid") === uid) {
          tx.delete(oldUsernameRef);
        }
      }

      tx.set(newUsernameRef, {
        uid,
        username: normalized,
        createdAt: FieldValue.serverTimestamp(),
      });

      tx.set(
        userRef,
        {
          username: normalized,
          usernameLower: normalized,
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
    });

    return { username: normalized };
  }
);

export const releaseUsername = onCall(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const firestore = db();
    const userRef = firestore.collection("users").doc(uid);

    const released = await firestore.runTransaction(async (tx) => {
      const userSnap = await tx.get(userRef);
      const currentUsername = userSnap.exists
        ? (userSnap.get("usernameLower") as string | undefined)
        : undefined;

      if (!currentUsername) {
        return null;
      }

      const usernameRef = firestore.collection("usernames").doc(currentUsername);
      const usernameSnap = await tx.get(usernameRef);
      if (usernameSnap.exists && usernameSnap.get("uid") === uid) {
        tx.delete(usernameRef);
      }

      tx.set(
        userRef,
        {
          username: FieldValue.delete(),
          usernameLower: FieldValue.delete(),
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      return currentUsername;
    });

    return { released };
  }
);
