# OpenSocialKit Performance & Cost Guidelines (100% Free Spark Plan)

OpenTune Social is architected to run **100% on the FREE Firebase Spark Plan** combined with the **Auth0 Free Tier**, with **zero Blaze billing required** (no Cloud Functions, no Cloud Storage).

## Free-Tier Stack & Spark Plan Quotas

| Service | Plan | Free-Tier Allowance |
| --- | --- | --- |
| **Firebase Authentication** | Spark (Free) | Email/Password bridge + Anonymous sign-in (generous free MAU quota) |
| **Cloud Firestore** | Spark (Free) | 1 GiB storage, 50,000 reads/day, 20,000 writes/day, 20,000 deletes/day, 10 GiB/month egress |
| **Firebase Realtime Database** | Spark (Free) | 1 GB stored, 10 GB/month downloaded, 100 simultaneous connections |
| **Auth0** | Free Tier | Primary OIDC identity provider for iOS & macOS native apps |

## Firestore vs. Realtime Database Split

- **High-frequency / ephemeral writes** (presence heartbeats, typing indicators, live playback sync, queue votes, emoji reactions) live exclusively in **RTDB**, avoiding Firestore's daily document write limits.
- **Durable / queryable entities** (profiles, usernames, friendships, conversations, playlists, rooms, invitations, in-app notifications) live in **Firestore**, indexed specifically for the app's exact queries (`firestore.indexes.json`).

## Staying Comfortably Inside Spark Plan Limits

1. **Bounded queries**: All list views (`conversations`, `friendRequests`, `notifications`, `rooms`, `invitations`, `playlists`) should use `.limit(25..50)` with cursor pagination (`startAfter`) to keep daily Firestore reads minimal.
2. **Coarse heartbeats & `onDisconnect()`**: Clients register RTDB `onDisconnect()` handlers for `presence/{uid}` and `activeRooms/{roomID}/members/{uid}` and keep heartbeat intervals >= 30 seconds.
3. **Throttled typing indicators**: Debounce `typingStatus` updates client-side (e.g., emit at most once every 3 seconds and clear on send or after 5 seconds of inactivity).
4. **Playback sync**: Write `sessions/{sessionID}/playback` only on state transitions (play, pause, seek, track change) — never per-second playhead ticks. Clients interpolate playhead position locally using `updatedAt` and playback rate.
5. **External artwork URLs**: Store lightweight HTTPS artwork/avatar URLs in Firestore documents rather than uploading binaries to Cloud Storage (which is not required on Spark).

## Client-Side Hygiene (No Cloud Functions Needed)

- **Presence & room cleanup**: Rely on RTDB `onDisconnect().remove()` / `onDisconnect().set(...)` so disconnected clients clean up after themselves automatically without any server-side cron job.
- **Expired sessions & invitations**: Clients filter out sessions/invitations whose `expiresAt` timestamp has passed and lazily clean up their own expired records on next open.

## Optional Free-Tier Server-Side Scaling (Future)

If you ever want server-side functionality later—such as **APNs/FCM push notification relays**, **Auth0-to-Firebase Custom Token exchange**, or scheduled cleanup—without paying for Firebase Blaze, use an external free-tier serverless platform:

- **Cloudflare Workers Free Tier**: 100,000 requests/day free, global edge latency, built-in Cron Triggers.
- **Vercel Hobby Free Tier**: Free serverless API routes for lightweight relays and token exchange.
