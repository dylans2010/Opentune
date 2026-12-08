# Listenify iOS / Swift Integration Guide

This guide outlines how Listenify's **OpenSocialKit** Swift module connects to the Firebase backend.

## Required Firebase Apple SDK Products

Add via Swift Package Manager (`firebase-ios-sdk`) to the Listenify target:

- `FirebaseAuth`
- `FirebaseFirestore`
- `FirebaseDatabase`
- `FirebaseStorage`
- `FirebaseFunctions`
- `FirebaseMessaging`

## Local Emulator Wiring (Debug Builds)

When running against `firebase emulators:start`, point each SDK at localhost before issuing any requests:

```swift
#if DEBUG
if ProcessInfo.processInfo.environment["OPENSOCIAL_USE_EMULATORS"] == "1" {
    Auth.auth().useEmulator(withHost: "127.0.0.1", port: 9099)
    Functions.functions().useEmulator(withHost: "127.0.0.1", port: 5001)

    let settings = Firestore.firestore().settings
    settings.host = "127.0.0.1:8080"
    settings.isSSLEnabled = false
    Firestore.firestore().settings = settings

    Database.database().useEmulator(withHost: "127.0.0.1", port: 9000)
    Storage.storage().useEmulator(withHost: "127.0.0.1", port: 9199)
}
#endif
```

## Callable Cloud Functions Reference

| Function | Input Payload | Return Payload |
| --- | --- | --- |
| `reserveUsername` | `{ "username": "dylan.music" }` | `{ "username": "dylan.music" }` |
| `releaseUsername` | `{}` | `{ "released": "dylan.music" \| null }` |
| `respondFriendRequest` | `{ "requestID": "...", "action": "accept" \| "decline" \| "cancel" }` | `{ "requestID": "...", "status": "...", "friendshipID": "..." \| null }` |
| `blockUser` | `{ "targetUserID": "...", "reason": "..."? }` | `{ "blockedUserID": "...", "blocked": true }` |
| `createInvitation` | `{ "targetType": "playlist" \| "room" \| "session" \| "discoverySession", "targetID": "...", "toUserID": "..."?, "role": "..."?, "maxUses": 1?, "expiresInHours": 72? }` | `{ "invitationID": "...", "token": "...", "expiresAt": "ISO8601" }` |
| `redeemInvitation` | `{ "token": "..." }` | `{ "invitationID": "...", "targetType": "...", "targetID": "...", "role": "..." }` |
| `revokeInvitation` | `{ "invitationID": "..." }` | `{ "invitationID": "...", "status": "revoked" }` |
| `transferPlaylistOwnership` | `{ "playlistID": "...", "newOwnerID": "..." }` | `{ "playlistID": "...", "previousOwnerID": "...", "newOwnerID": "..." }` |
| `transferRoomOwnership` | `{ "roomID": "...", "newOwnerID": "..." }` | `{ "roomID": "...", "previousOwnerID": "...", "newOwnerID": "..." }` |
| `submitModerationReport` | `{ "targetType": "user" \| "room" \| "playlist" \| "message" \| "session", "targetID": "...", "reason": "...", "details": "..."? }` | `{ "reportID": "...", "status": "open" }` |
| `banRoomMember` | `{ "roomID": "...", "targetUserID": "...", "reason": "..."? }` | `{ "roomID": "...", "bannedUserID": "...", "banned": true }` |
| `deleteUserAccountData` | `{ "confirm": true }` | `{ "deleted": true, "uid": "..." }` |

## Push Notifications (FCM)

1. On APNs registration, store the FCM token at `users/{uid}/fcmTokens/{deviceID}` with `{ "token": fcmToken, "platform": "ios", "updatedAt": FieldValue.serverTimestamp() }`.
2. Notification preferences live on `users/{uid}.notificationPreferences`:
   - `muteAll: Bool`
   - `messages: Bool`
   - `friendRequests: Bool`
   - `invitations: Bool`
   - `hideMessagePreview: Bool`
3. Per-conversation muting is stored in `users/{uid}.mutedConversations: [String]`.

## Real-Time Playback Sync Pattern

- Always increment `playback.revision` monotonically when publishing a play, pause, seek, or track change to `sessions/{sessionID}/playback`.
- Compute local playback position as `positionSeconds + (now - updatedAt) / 1000` when `isPlaying == true`, avoiding per-second RTDB writes.
