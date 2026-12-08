# OpenSocialKit Security & Privacy Model

## Defense-in-Depth Principles

1. **Deny-by-default everywhere**: Firestore, Realtime Database, and Cloud Storage rules all deny access unless an explicit rule grants it.
2. **Server-enforced critical mutations**: Username reservation, friend acceptance, blocking, invitation token redemption, ownership transfer, room banning, moderation rate-limiting, and account deletion run in **Cloud Functions** with atomic transactions.
3. **No audio hosting**: Listenify is a metadata/catalog player. `storage.rules` explicitly rejects all `audio/*` MIME types across every path and restricts uploads strictly to `image/*` with per-surface size caps (5 MB avatars, 8 MB playlist/room artwork, 10 MB conversation attachments).
4. **Anonymous account isolation**: Anonymous users cannot claim usernames, create playlists or rooms, upload shared artwork/attachments, or send friend requests.

## Privacy Controls

- **Listening status visibility**: `listeningStatus/{uid}` supports `everyone`, `friendsOnly`, `selectedFriends`, and `nobody`. For `friendsOnly` and `selectedFriends`, RTDB rules require `allowedReaders/{auth.uid} === true`.
- **Blocking**: Calling `blockUser` atomically records the block, deletes any existing friendship, cancels pending friend requests in both directions, and revokes RTDB `listeningStatus` `allowedReaders` access in both directions.
- **Conversation & typing isolation**: Only `conversations/{id}.memberIDs` can read/write messages; RTDB `typingStatus/{conversationID}/{uid}` reads require `auth.uid == $uid` or server-managed `allowedReaders/{conversationID}/{auth.uid} == true`.
- **Notification privacy**: `notifications.ts` respects `notificationPreferences.muteAll`, per-category toggles (`messages`, `friendRequests`, `invitations`), `mutedConversations`, and `hideMessagePreview` (replacing push body text with `"New message"` on lock screens).

## Real-Time Integrity

- **Monotonic playback revisions**: `sessions/{sessionID}/playback` rejects writes whose `revision` is less than the currently stored `revision`, preventing stale clients from rewinding shared playback state.
- **Role escalation prevention**: RTDB rules prevent session participants from self-promoting to `host` or `coHost`.
- **Opaque invitation tokens**: `createInvitation` generates 192-bit `crypto.randomBytes(24)` tokens and stores only the SHA-256 `tokenHash` in Firestore, preventing token leakage if invitation metadata is read.

## Account Deletion (GDPR / App Store Compliance)

`deleteUserAccountData` (requiring `{ confirm: true }`) cascades deletion across:
- `users/{uid}` and subcollections (`fcmTokens`, `settings`)
- `usernames/{usernameLower}`
- `friendships` and `friendRequests`
- `playlists`, `rooms`, and `conversations` memberships
- `blocks/{uid}`, `notifications/{uid}`, `moderationRateLimits/{uid}`
- RTDB `presence/{uid}` and `listeningStatus/{uid}`
- Cloud Storage `avatars/{uid}/*`
- Firebase Auth user record
