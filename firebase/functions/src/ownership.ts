import { FieldValue } from "firebase-admin/firestore";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import { db, requireNonAnonymousAuth, requireNonEmptyString } from "./common";

interface TransferPlaylistOwnershipInput {
  playlistID: string;
  newOwnerID: string;
}

interface TransferRoomOwnershipInput {
  roomID: string;
  newOwnerID: string;
}

export const transferPlaylistOwnership = onCall<TransferPlaylistOwnershipInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const playlistID = requireNonEmptyString(
      request.data?.playlistID,
      "playlistID",
      128
    );
    const newOwnerID = requireNonEmptyString(
      request.data?.newOwnerID,
      "newOwnerID",
      128
    );

    if (newOwnerID === uid) {
      throw new HttpsError(
        "invalid-argument",
        "newOwnerID must be a different user."
      );
    }

    const firestore = db();
    const playlistRef = firestore.collection("playlists").doc(playlistID);
    const oldOwnerMemberRef = playlistRef.collection("members").doc(uid);
    const newOwnerMemberRef = playlistRef.collection("members").doc(newOwnerID);

    await firestore.runTransaction(async (tx) => {
      const [playlistSnap, newOwnerMemberSnap] = await Promise.all([
        tx.get(playlistRef),
        tx.get(newOwnerMemberRef),
      ]);

      if (!playlistSnap.exists) {
        throw new HttpsError("not-found", "Playlist not found.");
      }

      if (playlistSnap.get("ownerID") !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the current playlist owner can transfer ownership."
        );
      }

      if (!newOwnerMemberSnap.exists) {
        throw new HttpsError(
          "failed-precondition",
          "The new owner must already be a member of the playlist."
        );
      }

      tx.update(playlistRef, {
        ownerID: newOwnerID,
        memberIDs: FieldValue.arrayUnion(uid, newOwnerID),
        updatedAt: FieldValue.serverTimestamp(),
      });

      tx.set(
        newOwnerMemberRef,
        {
          userID: newOwnerID,
          role: "owner",
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      tx.set(
        oldOwnerMemberRef,
        {
          userID: uid,
          role: "editor",
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
    });

    return { playlistID, previousOwnerID: uid, newOwnerID };
  }
);

export const transferRoomOwnership = onCall<TransferRoomOwnershipInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const roomID = requireNonEmptyString(request.data?.roomID, "roomID", 128);
    const newOwnerID = requireNonEmptyString(
      request.data?.newOwnerID,
      "newOwnerID",
      128
    );

    if (newOwnerID === uid) {
      throw new HttpsError(
        "invalid-argument",
        "newOwnerID must be a different user."
      );
    }

    const firestore = db();
    const roomRef = firestore.collection("rooms").doc(roomID);
    const oldOwnerMemberRef = roomRef.collection("members").doc(uid);
    const newOwnerMemberRef = roomRef.collection("members").doc(newOwnerID);
    const newOwnerBanRef = roomRef.collection("bans").doc(newOwnerID);

    await firestore.runTransaction(async (tx) => {
      const [roomSnap, newOwnerMemberSnap, newOwnerBanSnap] = await Promise.all([
        tx.get(roomRef),
        tx.get(newOwnerMemberRef),
        tx.get(newOwnerBanRef),
      ]);

      if (!roomSnap.exists) {
        throw new HttpsError("not-found", "Room not found.");
      }

      if (roomSnap.get("ownerID") !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the current room owner can transfer ownership."
        );
      }

      if (newOwnerBanSnap.exists) {
        throw new HttpsError(
          "failed-precondition",
          "Cannot transfer ownership to a banned user."
        );
      }

      if (!newOwnerMemberSnap.exists) {
        throw new HttpsError(
          "failed-precondition",
          "The new owner must already be a member of the room."
        );
      }

      tx.update(roomRef, {
        ownerID: newOwnerID,
        memberIDs: FieldValue.arrayUnion(uid, newOwnerID),
        updatedAt: FieldValue.serverTimestamp(),
      });

      tx.set(
        newOwnerMemberRef,
        {
          userID: newOwnerID,
          role: "owner",
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      tx.set(
        oldOwnerMemberRef,
        {
          userID: uid,
          role: "moderator",
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
    });

    return { roomID, previousOwnerID: uid, newOwnerID };
  }
);
