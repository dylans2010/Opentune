# OpenSocialKit Database Architecture

OpenSocialKit splits persistence across **Cloud Firestore** (durable relational/document state, queries, and history) and **Firebase Realtime Database** (high-frequency ephemeral state, presence, and synchronized playback).

## Cloud Firestore Collections

| Path | Purpose | Key Fields |
| --- | --- | --- |
| `users/{uid}` | User profile, username, notification & privacy preferences | `displayName`, `username`, `usernameLower`, `notificationPreferences`, `mutedConversations`, `updatedAt` |
| `users/{uid}/fcmTokens/{tokenId}` | Device FCM registration tokens | `token`, `platform`, `updatedAt` |
| `usernames/{normalized}` | Atomic global username reservation map | `uid`, `username`, `createdAt` |
| `friendRequests/{requestID}` | Pending/resolved friend requests | `fromUserID`, `toUserID`, `status`, `createdAt`, `respondedAt` |
| `friendships/{uidA_uidB}` | Canonical sorted-pair friendships | `memberIDs`, `initiatedBy`, `createdAt`, `updatedAt` |
| `blocks/{uid}/users/{blockedUID}` | Per-user block list | `blockerID`, `blockedUserID`, `reason`, `createdAt` |
| `conversations/{conversationID}` | Direct and group chats | `memberIDs`, `updatedAt`, `lastMessage` |
| `conversations/{conversationID}/messages/{messageID}` | Chat messages & track shares | `senderID`, `text`, `sharedTrackID`, `attachmentURL`, `createdAt` |
| `playlists/{playlistID}` | Collaborative playlists | `ownerID`, `title`, `visibility`, `memberIDs`, `updatedAt` |
| `playlists/{playlistID}/members/{uid}` | Playlist RBAC (`owner`, `coOwner`, `editor`, `viewer`) | `userID`, `role`, `joinedAt` |
| `playlists/{playlistID}/tracks/{entryID}` | Shared playlist track metadata (IDs only, no audio) | `trackID`, `addedBy`, `position`, `addedAt` |
| `rooms/{roomID}` | Persistent listening rooms | `ownerID`, `title`, `visibility`, `moderationEnabled`, `memberIDs`, `updatedAt` |
| `rooms/{roomID}/members/{uid}` | Room RBAC (`owner`, `moderator`, `member`) | `userID`, `role`, `joinedAt` |
| `rooms/{roomID}/bans/{uid}` | Banned room users | `userID`, `bannedBy`, `reason`, `createdAt` |
| `invitations/{invitationID}` | Opaque-token invitations (`tokenHash` = SHA-256) | `targetType`, `targetID`, `fromUserID`, `toUserID`, `role`, `status`, `uses`, `maxUses`, `expiresAt` |
| `notifications/{uid}/items/{itemID}` | Per-user notification inbox | `type`, `title`, `body`, `data`, `isRead`, `muted`, `createdAt` |
| `moderationReports/{reportID}` | User-submitted abuse reports | `reporterID`, `targetType`, `targetID`, `reason`, `details`, `status`, `createdAt` |
| `moderationRateLimits/{uid}` | Sliding-window report rate limiter | `timestamps`, `updatedAt` |

### Composite Indexes (`firestore.indexes.json`)

- `conversations`: `memberIDs` (`ARRAY_CONTAINS`) + `updatedAt` (`DESC`)
- `friendRequests`: `toUserID` (`ASC`) + `status` (`ASC`) + `createdAt` (`DESC`)
- `friendRequests`: `fromUserID` (`ASC`) + `status` (`ASC`) + `createdAt` (`DESC`)
- `notifications/{userID}/items` (`items`): `isRead` (`ASC`) + `createdAt` (`DESC`)
- `rooms`: `visibility` (`ASC`) + `moderationEnabled` (`ASC`) + `updatedAt` (`DESC`)
- `invitations`: `toUserID` (`ASC`) + `status` (`ASC`) + `expiresAt` (`ASC`)
- `playlists`: `visibility` (`ASC`) + `updatedAt` (`DESC`)

## Firebase Realtime Database Tree

- `presence/{uid}`: `{ online, lastSeen, deviceId }` (supports `onDisconnect()`).
- `listeningStatus/{uid}`: `{ visibility, updatedAt, isPlaying, trackID, title, artist, album, artworkURL, durationSeconds, positionSeconds, allowedReaders: { [uid]: true } }`.
- `sessions/{sessionID}`:
  - `metadata`: `{ hostID, visibility, createdAt, expiresAt, allowCollaborativePlayback, allowParticipantQueue }`
  - `participants/{uid}`: `{ role, joinedAt, lastHeartbeat }`
  - `playback`: `{ revision, isPlaying, trackID, positionSeconds, updatedAt }` (monotonic `revision`)
  - `queue/{entryID}`: queued track metadata
  - `votes/{trackEntryID}/{uid}`: `-1` or `1`
  - `reactions/{reactionID}`: `{ senderID, emoji, createdAt }`
- `activeRooms/{roomID}`: `members/{uid}` (`online`, `lastSeen`) and `activity/{uid}` (`updatedAt`, status).
- `discoverySessions/{sessionID}`: `metadata`, `participants/{uid}`, `recommendations/{recID}`, `votes/{trackID}/{uid}`.
- `allowedReaders/{conversationID}/{uid}`: server-managed boolean map authorizing typing-status reads.
- `typingStatus/{conversationID}/{uid}`: `{ isTyping, updatedAt }`.
