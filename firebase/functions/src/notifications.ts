import { FieldValue } from "firebase-admin/firestore";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { db, messagingAdmin } from "./common";

interface NotificationPayload {
  recipientID: string;
  category: "messages" | "friendRequests" | "invitations";
  type: string;
  title: string;
  body: string;
  data: Record<string, string>;
  conversationID?: string;
}

async function dispatchNotification(payload: NotificationPayload): Promise<void> {
  const firestore = db();
  const userRef = firestore.collection("users").doc(payload.recipientID);
  const userSnap = await userRef.get();

  const prefs = (userSnap.get("notificationPreferences") ?? {}) as Record<
    string,
    unknown
  >;
  const mutedConversations = (userSnap.get("mutedConversations") ?? []) as string[];

  const isGlobalMuted = prefs.muteAll === true;
  const isCategoryMuted = prefs[payload.category] === false;
  const isConversationMuted =
    payload.conversationID !== undefined &&
    Array.isArray(mutedConversations) &&
    mutedConversations.includes(payload.conversationID);

  // Always record the in-app notification item so the inbox stays consistent.
  await firestore
    .collection("notifications")
    .doc(payload.recipientID)
    .collection("items")
    .add({
      type: payload.type,
      title: payload.title,
      body: payload.body,
      data: payload.data,
      isRead: false,
      muted: isGlobalMuted || isCategoryMuted || isConversationMuted,
      createdAt: FieldValue.serverTimestamp(),
    });

  if (isGlobalMuted || isCategoryMuted || isConversationMuted) {
    return;
  }

  // Respect quiet-mode/privacy preference that hides message previews on lock screen.
  const hidePreview = prefs.hideMessagePreview === true;
  const pushBody =
    payload.category === "messages" && hidePreview
      ? "New message"
      : payload.body;

  const tokensSnap = await userRef.collection("fcmTokens").get();
  if (tokensSnap.empty) {
    return;
  }

  const tokens = tokensSnap.docs
    .map((doc) => ({ id: doc.id, token: (doc.get("token") as string | undefined) ?? doc.id }))
    .filter((entry) => entry.token.length > 0);

  if (tokens.length === 0) {
    return;
  }

  const response = await messagingAdmin().sendEachForMulticast({
    tokens: tokens.map((t) => t.token),
    notification: {
      title: payload.title,
      body: pushBody,
    },
    data: payload.data,
    apns: {
      payload: {
        aps: {
          sound: "default",
        },
      },
    },
  });

  // Clean up invalid / unregistered FCM tokens.
  const staleDeletes: Promise<unknown>[] = [];
  response.responses.forEach((res, index) => {
    if (!res.success && res.error) {
      const code = res.error.code;
      if (
        code === "messaging/registration-token-not-registered" ||
        code === "messaging/invalid-registration-token"
      ) {
        staleDeletes.push(
          userRef.collection("fcmTokens").doc(tokens[index].id).delete()
        );
      }
    }
  });

  if (staleDeletes.length > 0) {
    await Promise.allSettled(staleDeletes);
  }
}

export const onMessageCreated = onDocumentCreated(
  "conversations/{conversationID}/messages/{messageID}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) {
      return;
    }

    const { conversationID, messageID } = event.params;
    const message = snapshot.data();
    const senderID = message.senderID as string | undefined;
    if (!senderID) {
      return;
    }

    const firestore = db();
    const [convSnap, senderSnap] = await Promise.all([
      firestore.collection("conversations").doc(conversationID).get(),
      firestore.collection("users").doc(senderID).get(),
    ]);

    if (!convSnap.exists) {
      return;
    }

    const memberIDs = (convSnap.get("memberIDs") ?? []) as string[];
    const senderName =
      (senderSnap.get("displayName") as string | undefined) ??
      (senderSnap.get("username") as string | undefined) ??
      "Someone";

    const rawText = typeof message.text === "string" ? message.text.trim() : "";
    const body =
      rawText.length > 0
        ? rawText.slice(0, 140)
        : message.sharedTrackID
          ? "Shared a track"
          : message.attachmentURL
            ? "Sent an attachment"
            : "Sent a message";

    const recipients = memberIDs.filter((id) => id !== senderID);
    await Promise.allSettled(
      recipients.map((recipientID) =>
        dispatchNotification({
          recipientID,
          category: "messages",
          type: "message",
          title: senderName,
          body,
          conversationID,
          data: {
            type: "message",
            conversationID,
            messageID,
            senderID,
          },
        })
      )
    );
  }
);

export const onFriendRequestCreated = onDocumentCreated(
  "friendRequests/{requestID}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) {
      return;
    }

    const { requestID } = event.params;
    const data = snapshot.data();
    const fromUserID = data.fromUserID as string | undefined;
    const toUserID = data.toUserID as string | undefined;
    if (!fromUserID || !toUserID) {
      return;
    }

    const senderSnap = await db().collection("users").doc(fromUserID).get();
    const senderName =
      (senderSnap.get("displayName") as string | undefined) ??
      (senderSnap.get("username") as string | undefined) ??
      "Someone";

    await dispatchNotification({
      recipientID: toUserID,
      category: "friendRequests",
      type: "friendRequest",
      title: "New Friend Request",
      body: `${senderName} wants to connect on OpenTune.`,
      data: {
        type: "friendRequest",
        requestID,
        fromUserID,
      },
    });
  }
);

export const onInvitationCreated = onDocumentCreated(
  "invitations/{invitationID}",
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) {
      return;
    }

    const { invitationID } = event.params;
    const data = snapshot.data();
    const toUserID = data.toUserID as string | null | undefined;
    const fromUserID = data.fromUserID as string | undefined;
    const targetType = (data.targetType as string | undefined) ?? "room";
    const targetID = (data.targetID as string | undefined) ?? "";

    if (!toUserID || !fromUserID) {
      return;
    }

    const senderSnap = await db().collection("users").doc(fromUserID).get();
    const senderName =
      (senderSnap.get("displayName") as string | undefined) ??
      (senderSnap.get("username") as string | undefined) ??
      "Someone";

    const label =
      targetType === "playlist"
        ? "a playlist"
        : targetType === "room"
          ? "a listening room"
          : targetType === "discoverySession"
            ? "a discovery session"
            : "a listening session";

    await dispatchNotification({
      recipientID: toUserID,
      category: "invitations",
      type: "invitation",
      title: "New Invitation",
      body: `${senderName} invited you to ${label}.`,
      data: {
        type: "invitation",
        invitationID,
        targetType,
        targetID,
        fromUserID,
      },
    });
  }
);
