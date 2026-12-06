import * as crypto from "crypto";
import { FieldValue, Timestamp } from "firebase-admin/firestore";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import {
  db,
  requireAuth,
  requireNonAnonymousAuth,
  requireNonEmptyString,
  rtdb,
} from "./common";

type InvitationTargetType = "playlist" | "room" | "session" | "discoverySession";

interface CreateInvitationInput {
  targetType: InvitationTargetType;
  targetID: string;
  toUserID?: string;
  role?: string;
  maxUses?: number;
  expiresInHours?: number;
}

interface RedeemInvitationInput {
  token: string;
}

interface RevokeInvitationInput {
  invitationID: string;
}

function hashToken(token: string): string {
  return crypto.createHash("sha256").update(token).digest("hex");
}

function isTargetType(value: unknown): value is InvitationTargetType {
  return (
    value === "playlist" ||
    value === "room" ||
    value === "session" ||
    value === "discoverySession"
  );
}

export const createInvitation = onCall<CreateInvitationInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const targetType = request.data?.targetType;
    if (!isTargetType(targetType)) {
      throw new HttpsError(
        "invalid-argument",
        "targetType must be 'playlist', 'room', 'session', or 'discoverySession'."
      );
    }

    const targetID = requireNonEmptyString(request.data?.targetID, "targetID", 128);
    const toUserID =
      request.data?.toUserID !== undefined && request.data.toUserID !== ""
        ? requireNonEmptyString(request.data.toUserID, "toUserID", 128)
        : null;

    const maxUsesRaw = request.data?.maxUses ?? 1;
    const maxUses =
      typeof maxUsesRaw === "number" && Number.isInteger(maxUsesRaw)
        ? Math.min(Math.max(maxUsesRaw, 1), 100)
        : 1;

    const expiresInHoursRaw = request.data?.expiresInHours ?? 72;
    const expiresInHours =
      typeof expiresInHoursRaw === "number" && Number.isFinite(expiresInHoursRaw)
        ? Math.min(Math.max(expiresInHoursRaw, 1), 720)
        : 72;

    const defaultRole =
      targetType === "playlist"
        ? "editor"
        : targetType === "room"
          ? "member"
          : "participant";
    const role =
      typeof request.data?.role === "string" && request.data.role.trim().length > 0
        ? request.data.role.trim().slice(0, 32)
        : defaultRole;

    const firestore = db();
    const database = rtdb();

    // Verify caller has permission to invite to the target resource.
    if (targetType === "playlist") {
      const playlistSnap = await firestore.collection("playlists").doc(targetID).get();
      if (!playlistSnap.exists) {
        throw new HttpsError("not-found", "Playlist not found.");
      }
      const ownerID = playlistSnap.get("ownerID") as string | undefined;
      if (ownerID !== uid) {
        const memberSnap = await firestore
          .collection("playlists")
          .doc(targetID)
          .collection("members")
          .doc(uid)
          .get();
        const memberRole = memberSnap.get("role") as string | undefined;
        if (memberRole !== "owner" && memberRole !== "coOwner" && memberRole !== "admin") {
          throw new HttpsError(
            "permission-denied",
            "Only playlist owners or admins can create invitations."
          );
        }
      }
    } else if (targetType === "room") {
      const roomSnap = await firestore.collection("rooms").doc(targetID).get();
      if (!roomSnap.exists) {
        throw new HttpsError("not-found", "Room not found.");
      }
      const ownerID = roomSnap.get("ownerID") as string | undefined;
      if (ownerID !== uid) {
        const memberSnap = await firestore
          .collection("rooms")
          .doc(targetID)
          .collection("members")
          .doc(uid)
          .get();
        const memberRole = memberSnap.get("role") as string | undefined;
        if (memberRole !== "owner" && memberRole !== "moderator") {
          throw new HttpsError(
            "permission-denied",
            "Only room owners or moderators can create invitations."
          );
        }
      }
    } else if (targetType === "session") {
      const hostSnap = await database.ref(`sessions/${targetID}/metadata/hostID`).get();
      if (!hostSnap.exists()) {
        throw new HttpsError("not-found", "Listening session not found.");
      }
      if (hostSnap.val() !== uid) {
        const roleSnap = await database
          .ref(`sessions/${targetID}/participants/${uid}/role`)
          .get();
        if (roleSnap.val() !== "coHost") {
          throw new HttpsError(
            "permission-denied",
            "Only the session host or co-host can create invitations."
          );
        }
      }
    } else if (targetType === "discoverySession") {
      const hostSnap = await database
        .ref(`discoverySessions/${targetID}/metadata/hostID`)
        .get();
      if (!hostSnap.exists()) {
        throw new HttpsError("not-found", "Discovery session not found.");
      }
      if (hostSnap.val() !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the discovery session host can create invitations."
        );
      }
    }

    const token = crypto.randomBytes(24).toString("base64url");
    const tokenHash = hashToken(token);
    const expiresAtDate = new Date(Date.now() + expiresInHours * 60 * 60 * 1000);
    const expiresAt = Timestamp.fromDate(expiresAtDate);

    const invitationRef = firestore.collection("invitations").doc();
    await invitationRef.set({
      targetType,
      targetID,
      fromUserID: uid,
      toUserID,
      role,
      tokenHash,
      status: "pending",
      uses: 0,
      maxUses,
      expiresAt,
      createdAt: FieldValue.serverTimestamp(),
    });

    return {
      invitationID: invitationRef.id,
      token,
      expiresAt: expiresAtDate.toISOString(),
    };
  }
);

export const redeemInvitation = onCall<RedeemInvitationInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireAuth(request);
    const token = requireNonEmptyString(request.data?.token, "token", 256);
    const tokenHash = hashToken(token);

    const firestore = db();
    const matchQuery = await firestore
      .collection("invitations")
      .where("tokenHash", "==", tokenHash)
      .limit(1)
      .get();

    if (matchQuery.empty) {
      throw new HttpsError("not-found", "Invitation token is invalid.");
    }

    const invitationRef = matchQuery.docs[0].ref;
    const isAnonymous = request.auth?.token?.firebase?.sign_in_provider === "anonymous";

    const redeemed = await firestore.runTransaction(async (tx) => {
      const invSnap = await tx.get(invitationRef);
      if (!invSnap.exists) {
        throw new HttpsError("not-found", "Invitation not found.");
      }

      const data = invSnap.data()!;
      const targetType = data.targetType as InvitationTargetType;
      const targetID = data.targetID as string;
      const toUserID = (data.toUserID as string | null | undefined) ?? null;
      const role = (data.role as string | undefined) ?? "member";
      const status = data.status as string;
      const uses = (data.uses as number | undefined) ?? 0;
      const maxUses = (data.maxUses as number | undefined) ?? 1;
      const expiresAt = data.expiresAt as Timestamp | undefined;

      if (isAnonymous && (targetType === "playlist" || targetType === "room")) {
        throw new HttpsError(
          "permission-denied",
          "Anonymous accounts cannot join playlists or rooms."
        );
      }

      if (status !== "pending") {
        throw new HttpsError(
          "failed-precondition",
          `Invitation is no longer active (${status}).`
        );
      }

      if (expiresAt && expiresAt.toMillis() <= Date.now()) {
        tx.update(invitationRef, { status: "expired" });
        throw new HttpsError("deadline-exceeded", "Invitation has expired.");
      }

      if (uses >= maxUses) {
        tx.update(invitationRef, { status: "redeemed" });
        throw new HttpsError(
          "failed-precondition",
          "Invitation has reached its maximum uses."
        );
      }

      if (toUserID && toUserID !== uid) {
        throw new HttpsError(
          "permission-denied",
          "This invitation is restricted to another user."
        );
      }

      // For rooms, ensure user is not banned.
      if (targetType === "room") {
        const banSnap = await tx.get(
          firestore.collection("rooms").doc(targetID).collection("bans").doc(uid)
        );
        if (banSnap.exists) {
          throw new HttpsError(
            "permission-denied",
            "You are banned from this room."
          );
        }

        const roomRef = firestore.collection("rooms").doc(targetID);
        const memberRef = roomRef.collection("members").doc(uid);
        tx.set(
          memberRef,
          {
            userID: uid,
            role,
            joinedAt: FieldValue.serverTimestamp(),
            invitedBy: data.fromUserID,
          },
          { merge: true }
        );
        tx.update(roomRef, {
          memberIDs: FieldValue.arrayUnion(uid),
          updatedAt: FieldValue.serverTimestamp(),
        });
      } else if (targetType === "playlist") {
        const playlistRef = firestore.collection("playlists").doc(targetID);
        const memberRef = playlistRef.collection("members").doc(uid);
        tx.set(
          memberRef,
          {
            userID: uid,
            role,
            joinedAt: FieldValue.serverTimestamp(),
            invitedBy: data.fromUserID,
          },
          { merge: true }
        );
        tx.update(playlistRef, {
          memberIDs: FieldValue.arrayUnion(uid),
          updatedAt: FieldValue.serverTimestamp(),
        });
      }

      const nextUses = uses + 1;
      tx.update(invitationRef, {
        uses: nextUses,
        status: nextUses >= maxUses ? "redeemed" : "pending",
        lastRedeemedBy: uid,
        lastRedeemedAt: FieldValue.serverTimestamp(),
      });

      return { targetType, targetID, role };
    });

    // Grant RTDB presence/participant access for real-time targets.
    const database = rtdb();
    const now = Date.now();
    if (redeemed.targetType === "room") {
      await database.ref(`activeRooms/${redeemed.targetID}/members/${uid}`).set({
        online: true,
        lastSeen: now,
      });
    } else if (redeemed.targetType === "session") {
      await database.ref(`sessions/${redeemed.targetID}/participants/${uid}`).set({
        role: redeemed.role === "coHost" ? "coHost" : "participant",
        joinedAt: now,
        lastHeartbeat: now,
      });
    } else if (redeemed.targetType === "discoverySession") {
      await database
        .ref(`discoverySessions/${redeemed.targetID}/participants/${uid}`)
        .set({
          joinedAt: now,
          lastSeen: now,
        });
    }

    return {
      invitationID: invitationRef.id,
      targetType: redeemed.targetType,
      targetID: redeemed.targetID,
      role: redeemed.role,
    };
  }
);

export const revokeInvitation = onCall<RevokeInvitationInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const invitationID = requireNonEmptyString(
      request.data?.invitationID,
      "invitationID",
      128
    );

    const firestore = db();
    const invRef = firestore.collection("invitations").doc(invitationID);
    const invSnap = await invRef.get();
    if (!invSnap.exists) {
      throw new HttpsError("not-found", "Invitation not found.");
    }

    const data = invSnap.data()!;
    let authorized = data.fromUserID === uid;

    if (!authorized && data.targetType === "playlist") {
      const playlistSnap = await firestore
        .collection("playlists")
        .doc(data.targetID)
        .get();
      authorized = playlistSnap.get("ownerID") === uid;
    } else if (!authorized && data.targetType === "room") {
      const roomSnap = await firestore.collection("rooms").doc(data.targetID).get();
      authorized = roomSnap.get("ownerID") === uid;
    }

    if (!authorized) {
      throw new HttpsError(
        "permission-denied",
        "You do not have permission to revoke this invitation."
      );
    }

    await invRef.update({
      status: "revoked",
      revokedBy: uid,
      revokedAt: FieldValue.serverTimestamp(),
    });

    return { invitationID, status: "revoked" };
  }
);
