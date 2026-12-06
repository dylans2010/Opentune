# OpenSocialKit Firebase Configuration (100% Free Spark Plan)

This document describes the Firebase project setup, emulator configuration, and local development prerequisites for OpenTune's **OpenSocialKit** backend (`firebase/`).

> **Zero Billing Required:** OpenTune Social runs **100% on the FREE Firebase Spark Plan** paired with the **Auth0 Free Tier**. No Blaze pay-as-you-go upgrade, no Cloud Functions, and no Cloud Storage bucket are required.

## Prerequisites

- **Node.js 22 LTS** (for running security rules unit tests)
- **Firebase CLI** (`npm install -g firebase-tools` or `npx firebase-tools`)
- **Java 17+** (required by the Firestore and Realtime Database emulators)

## Enabled Firebase Services (Spark Plan — Free)

1. **Firebase Authentication** (Spark Free Tier)
   - Enabled sign-in method: **Email/Password** (used by the client-side Auth0-to-Firebase bridge) and **Anonymous** (optional, restricted to read-only public views and live listening session participation).
2. **Cloud Firestore** (Native mode — Spark Free Tier)
   - Rules: `firebase/firestore.rules`
   - Composite indexes: `firebase/firestore.indexes.json`
   - Stores durable social entities: user profiles, usernames, friendships, friend requests, conversations, playlists, rooms, invitations, and in-app notifications.
3. **Firebase Realtime Database (RTDB)** (Spark Free Tier)
   - Rules: `firebase/database.rules.json`
   - Used for low-latency presence, listening status, live sessions, active rooms, discovery sessions, and typing indicators.

> **Not Required:** Cloud Functions for Firebase and Cloud Storage are **not** enabled or deployed by `firebase.json`, keeping the project strictly on the free Spark Plan.

## Auth0 Free Tier + Firebase Email/Password Bridge Setup

OpenTune uses **Auth0 (Free Tier)** as its primary identity provider and bridges authenticated Auth0 users directly into **Firebase Authentication** using the **Email/Password** provider—requiring **zero** Cloud Functions or Blaze billing.

### 1. Auth0 Dashboard (Native Application)

1. In the Auth0 Dashboard (Free Tier), create a **Native** application for OpenTune (or configure separate iOS/macOS Native apps if desired).
2. Add the Allowed Callback URLs and Allowed Logout URLs for both the iOS (`com.opentune.ios`) and macOS (`com.opentune.mac`) bundle identifiers:

   ```text
   # Allowed Callback URLs
   com.opentune.ios://<YOUR_AUTH0_DOMAIN>/ios/com.opentune.ios/callback,
   com.opentune.mac://<YOUR_AUTH0_DOMAIN>/macos/com.opentune.mac/callback

   # Allowed Logout URLs
   com.opentune.ios://<YOUR_AUTH0_DOMAIN>/ios/com.opentune.ios/callback,
   com.opentune.mac://<YOUR_AUTH0_DOMAIN>/macos/com.opentune.mac/callback
   ```

3. Ensure **OIDC Conformant** and **RS256** ID token signing are enabled under **Application Settings → Advanced Settings → OAuth**.

### 2. Firebase Console (Enable Email/Password Auth)

1. Open the Firebase Console → **Authentication → Sign-in method**.
2. Enable **Email/Password** (Spark Plan — free).
3. (Optional) Enable **Anonymous** if you want guest read-only access to public live listening sessions.

### 3. Apple Client Configuration (`Auth0.plist` & `GoogleService-Info.plist`)

Add an `Auth0.plist` file to each Apple app target (`com.opentune.ios` and `com.opentune.mac`) with your tenant domain and Native App Client ID (never commit production secrets):

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>ClientId</key>
  <string>YOUR_AUTH0_CLIENT_ID</string>
  <key>Domain</key>
  <string>YOUR_AUTH0_DOMAIN</string>
</dict>
</plist>
```

Place your Firebase project's `GoogleService-Info.plist` in the app target as well.

## Optional Free-Tier Server-Side Extensions (Future)

Because OpenTune Social runs completely client-side against Spark Plan Firestore, RTDB, and Firebase Auth, you do not need any backend server today. If you ever want server-side capabilities later—such as **push notification relays** (APNs/FCM) or **Firebase Custom Token exchange** for Auth0—you can add them **without upgrading Firebase to Blaze** by deploying a lightweight endpoint on an external free tier:

- **Cloudflare Workers Free Tier** (100,000 requests/day free): Verify Auth0 RS256 JWTs against `https://<YOUR_AUTH0_DOMAIN>/.well-known/jwks.json` using Web Crypto, mint Firebase Custom Tokens, or relay APNs/FCM push notifications.
- **Vercel Hobby Free Tier**: Host serverless API routes for Auth0-to-Firebase Custom Token exchange or webhook-driven push notification relays.

## Project Alias Setup

Create or update `firebase/.firebaserc` (do not commit private production secrets):

```json
{
  "projects": {
    "default": "<your-dev-project-id>",
    "staging": "<your-staging-project-id>",
    "prod": "<your-prod-project-id>"
  }
}
```

## Local Emulator Suite

Ports configured in `firebase/firebase.json` (`singleProjectMode: true`):

| Service | Port |
| --- | --- |
| Auth Emulator | `9099` |
| Firestore Emulator | `8080` |
| Realtime Database Emulator | `9000` |
| Emulator UI | `4000` |

Start the suite locally:

```bash
cd firebase
firebase emulators:start
```

## Running Security Rules Tests

```bash
cd firebase/tests
npm install
cd ..
firebase emulators:exec --only firestore,database "npm --prefix tests test"
```
