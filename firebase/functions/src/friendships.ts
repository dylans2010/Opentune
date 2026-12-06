import { FieldValue } from "firebase-admin/firestore";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import {
  canonicalPairId,
  db,
  requireNonAnonymousAuth,
  requireNonEmptyString,
  rtdb,
} from "./common";

type FriendRequestAction = "accept" | "decline" | "cancel";

interface RespondFriendRequestInput {
  requestID: string;
  action: FriendRequestAction;
}

interface BlockUserInput {
  targetUserID: string;
  reason?: string;
}

export const respondFriendRequest = onCall<RespondFriendRequestInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const requestID = requireNonEmptyString(request.data?.requestID, "requestID", 128);
    const action = request.data?.action;

    if (action !== "accept" && action !== "decline" && action !== "cancel") {
      throw new HttpsError(
        "invalid-argument",
        "action must be 'accept', 'decline', or 'cancel'."
      );
    }

    const firestore = db();
    const requestRef = firestore.collection("friendRequests").doc(requestID);

    const result = await firestore.runTransaction(async (tx) => {
      const reqSnap = await tx.get(requestRef);
      if (!reqSnap.exists) {
        throw new HttpsError("not-found", "Friend request not found.");
      }

      const data = reqSnap.data()!;
      const fromUserID = data.fromUserID as string;
      const toUserID = data.toUserID as string;
      const status = data.status as string;

      if (status !== "pending") {
        throw new HttpsError(
          "failed-precondition",
          `Friend request is already ${status}.`
        );
      }

      if (action === "cancel") {
        if (fromUserID !== uid) {
          throw new HttpsError(
            "permission-denied",
            "Only the sender can cancel a friend request."
          );
        }
        tx.update(requestRef, {
          status: "cancelled",
          respondedAt: FieldValue.serverTimestamp(),
        });
        return { status: "cancelled", friendshipID: null as string | null, fromUserID, toUserID };
      }

      if (toUserID !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the recipient can accept or decline a friend request."
        );
      }

      if (action === "decline") {
        tx.update(requestRef, {
          status: "declined",
          respondedAt: FieldValue.serverTimestamp(),
        });
        return { status: "declined", friendshipID: null as string | null, fromUserID, toUserID };
      }

      // Accept path: verify neither user has blocked the other.
      const blockFromRef = firestore
        .collection("blocks")
        .doc(fromUserID)
        .collection("users")
        .doc(toUserID);
      const blockToRef = firestore
        .collection("blocks")
        .doc(toUserID)
        .collection("users")
        .doc(fromUserID);

      const [blockFromSnap, blockToSnap] = await Promise.all([
        tx.get(blockFromRef),
        tx.get(blockToRef),
      ]);

      if (blockFromSnap.exists || blockToSnap.exists) {
        throw new HttpsError(
          "failed-precondition",
          "Cannot create friendship while a block exists between users."
        );
      }

      const friendshipID = canonicalPairId(fromUserID, toUserID);
      const friendshipRef = firestore.collection("friendships").doc(friendshipID);
      const memberIDs = [fromUserID, toUserID].sort();

      tx.update(requestRef, {
        status: "accepted",
        respondedAt: FieldValue.serverTimestamp(),
      });

      tx.set(
        friendshipRef,
        {
          memberIDs,
          initiatedBy: fromUserID,
          createdAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      return { status: "accepted", friendshipID, fromUserID, toUserID };
    });

    // If accepted, mirror friendship allowance for friendsOnly listening status if configured.
    if (result.status === "accepted") {
      const database = rtdb();
      await Promise.all([
        database
          .ref(`listeningStatus/${result.fromUserID}/allowedReaders/${result.toUserID}`)
          .set(true)
          .catch(() => undefined),
        database
          .ref(`listeningStatus/${result.toUserID}/allowedReaders/${result.fromUserID}`)
          .set(true)
          .catch(() => undefined),
      ]);
    }

    return {
      requestID,
      status: result.status,
      friendshipID: result.friendshipID,
    };
  }
);

export const blockUser = onCall<BlockUserInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const targetUserID = requireNonEmptyString(
      request.data?.targetUserID,
      "targetUserID",
      128
    );

    if (targetUserID === uid) {
      throw new HttpsError("invalid-argument", "You cannot block yourself.");
    }

    const reason =
      typeof request.data?.reason === "string"
        ? request.data.reason.trim().slice(0, 256)
        : undefined;

    const firestore = db();
    const pairID = canonicalPairId(uid, targetUserID);

    // Find any pending friend requests between the two users in either direction.
    const [outgoingPending, incomingPending] = await Promise.all([
      firestore
        .collection("friendRequests")
        .where("fromUserID", "==", uid)
        .where("toUserID", "==", targetUserID)
        .where("status", "==", "pending")
        .get(),
      firestore
        .collection("friendRequests")
        .where("fromUserID", "==", targetUserID)
        .where("toUserID", "==", uid)
        .where("status", "==", "pending")
        .get(),
    ]);

    const batch = firestore.batch();

    const blockDocRef = firestore
      .collection("blocks")
      .doc(uid)
      .collection("users")
      .doc(targetUserID);

    batch.set(blockDocRef, {
      blockerID: uid,
      blockedUserID: targetUserID,
      ...(reason ? { reason } : {}),
      createdAt: FieldValue.serverTimestamp(),
    });

    // Remove friendship if present.
    batch.delete(firestore.collection("friendships").doc(pairID));

    // Cancel all pending friend requests in both directions.
    for (const doc of [...outgoingPending.docs, ...incomingPending.docs]) {
      batch.update(doc.ref, {
        status: "cancelled",
        cancelledReason: "blocked",
        respondedAt: FieldValue.serverTimestamp(),
      });
    }

    await batch.commit();

    // Revoke listening-status reader permissions in RTDB in both directions.
    const database = rtdb();
    await Promise.all([
      database
        .ref(`listeningStatus/${uid}/allowedReaders/${targetUserID}`)
        .remove()
        .catch(() => undefined),
      database
        .ref(`listeningStatus/${targetUserID}/allowedReaders/${uid}`)
        .remove()
        .catch(() => undefined),
    ]);

    return { blockedUserID: targetUserID, blocked: true };
  }
);
