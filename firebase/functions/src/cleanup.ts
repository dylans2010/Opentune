import { FieldValue, Timestamp } from "firebase-admin/firestore";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import { onSchedule } from "firebase-functions/v2/scheduler";
import {
  authAdmin,
  db,
  requireAuth,
  rtdb,
  storageAdmin,
} from "./common";

const SESSION_MAX_IDLE_MS = 24 * 60 * 60 * 1000; // 24 hours

export const cleanupExpiredSessions = onSchedule("every 1 hours", async () => {
  const nowMs = Date.now();
  const database = rtdb();
  const firestore = db();

  // 1. Clean up expired or stale RTDB listening sessions.
  const sessionsSnap = await database.ref("sessions").get();
  if (sessionsSnap.exists()) {
    const removals: Record<string, null> = {};
    sessionsSnap.forEach((child) => {
      const key = child.key;
      if (!key) return;
      const meta = child.child("metadata").val() as
        | { expiresAt?: number; createdAt?: number }
        | null;
      const playbackUpdatedAt = child.child("playback/updatedAt").val() as
        | number
        | null;
      const lastActivity = playbackUpdatedAt ?? meta?.createdAt ?? 0;
      const isExpired =
        (typeof meta?.expiresAt === "number" && meta.expiresAt <= nowMs) ||
        nowMs - lastActivity > SESSION_MAX_IDLE_MS;

      if (isExpired) {
        removals[key] = null;
      }
    });
    if (Object.keys(removals).length > 0) {
      await database.ref("sessions").update(removals);
    }
  }

  // 2. Clean up expired or stale RTDB discovery sessions.
  const discoverySnap = await database.ref("discoverySessions").get();
  if (discoverySnap.exists()) {
    const removals: Record<string, null> = {};
    discoverySnap.forEach((child) => {
      const key = child.key;
      if (!key) return;
      const meta = child.child("metadata").val() as
        | { expiresAt?: number; createdAt?: number }
        | null;
      const createdAt = meta?.createdAt ?? 0;
      const isExpired =
        (typeof meta?.expiresAt === "number" && meta.expiresAt <= nowMs) ||
        nowMs - createdAt > SESSION_MAX_IDLE_MS;

      if (isExpired) {
        removals[key] = null;
      }
    });
    if (Object.keys(removals).length > 0) {
      await database.ref("discoverySessions").update(removals);
    }
  }

  // 3. Mark expired pending Firestore invitations as expired (bounded batch).
  const expiredInvitations = await firestore
    .collection("invitations")
    .where("status", "==", "pending")
    .where("expiresAt", "<=", Timestamp.fromMillis(nowMs))
    .limit(400)
    .get();

  if (!expiredInvitations.empty) {
    const batch = firestore.batch();
    for (const doc of expiredInvitations.docs) {
      batch.update(doc.ref, { status: "expired" });
    }
    await batch.commit();
  }
});

interface DeleteUserAccountDataInput {
  confirm: boolean;
}

async function deleteSubcollection(
  parentRef: FirebaseFirestore.DocumentReference,
  subcollectionName: string
): Promise<void> {
  const firestore = db();
  let snap = await parentRef.collection(subcollectionName).limit(400).get();
  while (!snap.empty) {
    const batch = firestore.batch();
    for (const doc of snap.docs) {
      batch.delete(doc.ref);
    }
    await batch.commit();
    snap = await parentRef.collection(subcollectionName).limit(400).get();
  }
}

export const deleteUserAccountData = onCall<DeleteUserAccountDataInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireAuth(request);
    if (request.data?.confirm !== true) {
      throw new HttpsError(
        "invalid-argument",
        "Account deletion requires { confirm: true }."
      );
    }

    const firestore = db();
    const database = rtdb();
    const userRef = firestore.collection("users").doc(uid);

    // 1. Release reserved username if any.
    const userSnap = await userRef.get();
    const usernameLower = userSnap.exists
      ? (userSnap.get("usernameLower") as string | undefined)
      : undefined;
    if (usernameLower) {
      const usernameRef = firestore.collection("usernames").doc(usernameLower);
      const usernameSnap = await usernameRef.get();
      if (usernameSnap.exists && usernameSnap.get("uid") === uid) {
        await usernameRef.delete();
      }
    }

    // 2. Delete friendships containing uid.
    const friendshipsSnap = await firestore
      .collection("friendships")
      .where("memberIDs", "array-contains", uid)
      .get();
    if (!friendshipsSnap.empty) {
      const batch = firestore.batch();
      for (const doc of friendshipsSnap.docs) {
        batch.delete(doc.ref);
      }
      await batch.commit();
    }

    // 3. Delete sent and received friend requests.
    const [sentReqs, receivedReqs] = await Promise.all([
      firestore.collection("friendRequests").where("fromUserID", "==", uid).get(),
      firestore.collection("friendRequests").where("toUserID", "==", uid).get(),
    ]);
    if (!sentReqs.empty || !receivedReqs.empty) {
      const batch = firestore.batch();
      for (const doc of [...sentReqs.docs, ...receivedReqs.docs]) {
        batch.delete(doc.ref);
      }
      await batch.commit();
    }

    // 4. Remove memberships from playlists, rooms, and conversations.
    const [playlistsSnap, roomsSnap, conversationsSnap] = await Promise.all([
      firestore.collection("playlists").where("memberIDs", "array-contains", uid).get(),
      firestore.collection("rooms").where("memberIDs", "array-contains", uid).get(),
      firestore
        .collection("conversations")
        .where("memberIDs", "array-contains", uid)
        .get(),
    ]);

    const membershipBatch = firestore.batch();
    for (const doc of playlistsSnap.docs) {
      membershipBatch.delete(doc.ref.collection("members").doc(uid));
      membershipBatch.update(doc.ref, {
        memberIDs: FieldValue.arrayRemove(uid),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    for (const doc of roomsSnap.docs) {
      membershipBatch.delete(doc.ref.collection("members").doc(uid));
      membershipBatch.update(doc.ref, {
        memberIDs: FieldValue.arrayRemove(uid),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    for (const doc of conversationsSnap.docs) {
      membershipBatch.update(doc.ref, {
        memberIDs: FieldValue.arrayRemove(uid),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    await membershipBatch.commit();

    // 5. Delete blocks, notifications, and user profile subcollections.
    const blocksParentRef = firestore.collection("blocks").doc(uid);
    const notificationsParentRef = firestore.collection("notifications").doc(uid);

    await Promise.all([
      deleteSubcollection(blocksParentRef, "users"),
      deleteSubcollection(notificationsParentRef, "items"),
      deleteSubcollection(userRef, "fcmTokens"),
      deleteSubcollection(userRef, "settings"),
    ]);

    await Promise.all([
      blocksParentRef.delete().catch(() => undefined),
      notificationsParentRef.delete().catch(() => undefined),
      userRef.delete().catch(() => undefined),
      firestore.collection("moderationRateLimits").doc(uid).delete().catch(() => undefined),
    ]);

    // 6. Clean up RTDB presence and listening status.
    await Promise.all([
      database.ref(`presence/${uid}`).remove().catch(() => undefined),
      database.ref(`listeningStatus/${uid}`).remove().catch(() => undefined),
    ]);

    // 7. Delete user avatar files in Cloud Storage.
    await storageAdmin()
      .bucket()
      .deleteFiles({ prefix: `avatars/${uid}/` })
      .catch(() => undefined);

    // 8. Delete the Firebase Auth user record last.
    await authAdmin().deleteUser(uid);

    return { deleted: true, uid };
  }
);
