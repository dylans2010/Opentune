import { FieldValue, Timestamp } from "firebase-admin/firestore";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import {
  db,
  requireNonAnonymousAuth,
  requireNonEmptyString,
  rtdb,
} from "./common";

const ALLOWED_TARGET_TYPES = new Set([
  "user",
  "room",
  "playlist",
  "message",
  "session",
]);

const ALLOWED_REASONS = new Set([
  "spam",
  "harassment",
  "hate_speech",
  "impersonation",
  "inappropriate_content",
  "copyright",
  "other",
]);

const MAX_REPORTS_PER_WINDOW = 5;
const RATE_LIMIT_WINDOW_MS = 60 * 60 * 1000; // 1 hour

interface SubmitModerationReportInput {
  targetType: string;
  targetID: string;
  reason: string;
  details?: string;
}

interface BanRoomMemberInput {
  roomID: string;
  targetUserID: string;
  reason?: string;
}

export const submitModerationReport = onCall<SubmitModerationReportInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const targetType = requireNonEmptyString(
      request.data?.targetType,
      "targetType",
      32
    );
    const targetID = requireNonEmptyString(
      request.data?.targetID,
      "targetID",
      256
    );
    const reason = requireNonEmptyString(request.data?.reason, "reason", 64);

    if (!ALLOWED_TARGET_TYPES.has(targetType)) {
      throw new HttpsError("invalid-argument", "Unsupported report targetType.");
    }
    if (!ALLOWED_REASONS.has(reason)) {
      throw new HttpsError("invalid-argument", "Unsupported report reason.");
    }
    if (targetType === "user" && targetID === uid) {
      throw new HttpsError("invalid-argument", "You cannot report yourself.");
    }

    const details =
      typeof request.data?.details === "string"
        ? request.data.details.trim().slice(0, 1000)
        : "";

    const firestore = db();
    const rateLimitRef = firestore.collection("moderationRateLimits").doc(uid);
    const reportRef = firestore.collection("moderationReports").doc();
    const nowMs = Date.now();

    await firestore.runTransaction(async (tx) => {
      const rateSnap = await tx.get(rateLimitRef);
      let recentTimestamps: number[] = [];

      if (rateSnap.exists) {
        const stored = rateSnap.get("timestamps") as number[] | undefined;
        if (Array.isArray(stored)) {
          recentTimestamps = stored.filter(
            (ts) => typeof ts === "number" && nowMs - ts < RATE_LIMIT_WINDOW_MS
          );
        }
      }

      if (recentTimestamps.length >= MAX_REPORTS_PER_WINDOW) {
        throw new HttpsError(
          "resource-exhausted",
          "Too many moderation reports submitted recently. Please try again later."
        );
      }

      recentTimestamps.push(nowMs);
      tx.set(
        rateLimitRef,
        {
          timestamps: recentTimestamps,
          updatedAt: Timestamp.fromMillis(nowMs),
        },
        { merge: true }
      );

      tx.set(reportRef, {
        reporterID: uid,
        targetType,
        targetID,
        reason,
        details,
        status: "open",
        createdAt: FieldValue.serverTimestamp(),
      });
    });

    return { reportID: reportRef.id, status: "open" };
  }
);

export const banRoomMember = onCall<BanRoomMemberInput>(
  { enforceAppCheck: false },
  async (request) => {
    const uid = requireNonAnonymousAuth(request);
    const roomID = requireNonEmptyString(request.data?.roomID, "roomID", 128);
    const targetUserID = requireNonEmptyString(
      request.data?.targetUserID,
      "targetUserID",
      128
    );

    if (targetUserID === uid) {
      throw new HttpsError("invalid-argument", "You cannot ban yourself.");
    }

    const reason =
      typeof request.data?.reason === "string"
        ? request.data.reason.trim().slice(0, 500)
        : "";

    const firestore = db();
    const roomRef = firestore.collection("rooms").doc(roomID);
    const callerMemberRef = roomRef.collection("members").doc(uid);
    const targetMemberRef = roomRef.collection("members").doc(targetUserID);
    const banRef = roomRef.collection("bans").doc(targetUserID);

    await firestore.runTransaction(async (tx) => {
      const [roomSnap, callerMemberSnap, targetMemberSnap] = await Promise.all([
        tx.get(roomRef),
        tx.get(callerMemberRef),
        tx.get(targetMemberRef),
      ]);

      if (!roomSnap.exists) {
        throw new HttpsError("not-found", "Room not found.");
      }

      const ownerID = roomSnap.get("ownerID") as string;
      const callerRole = callerMemberSnap.exists
        ? (callerMemberSnap.get("role") as string | undefined)
        : undefined;

      const isOwner = ownerID === uid;
      const isModerator = callerRole === "moderator";

      if (!isOwner && !isModerator) {
        throw new HttpsError(
          "permission-denied",
          "Only room owners or moderators can ban members."
        );
      }

      if (targetUserID === ownerID) {
        throw new HttpsError(
          "permission-denied",
          "The room owner cannot be banned."
        );
      }

      const targetRole = targetMemberSnap.exists
        ? (targetMemberSnap.get("role") as string | undefined)
        : undefined;
      if (!isOwner && targetRole === "moderator") {
        throw new HttpsError(
          "permission-denied",
          "Only the room owner can ban a moderator."
        );
      }

      tx.set(banRef, {
        userID: targetUserID,
        bannedBy: uid,
        reason,
        createdAt: FieldValue.serverTimestamp(),
      });

      tx.delete(targetMemberRef);
      tx.update(roomRef, {
        memberIDs: FieldValue.arrayRemove(targetUserID),
        updatedAt: FieldValue.serverTimestamp(),
      });
    });

    // Remove banned user from RTDB activeRooms presence and activity.
    const database = rtdb();
    await Promise.all([
      database
        .ref(`activeRooms/${roomID}/members/${targetUserID}`)
        .remove()
        .catch(() => undefined),
      database
        .ref(`activeRooms/${roomID}/activity/${targetUserID}`)
        .remove()
        .catch(() => undefined),
    ]);

    return { roomID, bannedUserID: targetUserID, banned: true };
  }
);
