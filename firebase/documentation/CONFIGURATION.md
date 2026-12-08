# OpenSocialKit Firebase Configuration (100% Free Spark Plan)

This document describes the Firebase project setup, emulator configuration, and local development prerequisites for Listenify's **OpenSocialKit** backend (`firebase/`).

> **Zero Billing Required:** Listenify Social runs **100% on the FREE Firebase Spark Plan** paired with the **Auth0 Free Tier**. No Blaze pay-as-you-go upgrade and no Cloud Storage bucket are required. Auth0 owns account identity end to end; Firebase only holds a session minted from a **custom token** by a tiny external endpoint (`firebase/exchange`, hosted free on Vercel).

## Prerequisites

- **Node.js 22 LTS** (for running security rules unit tests)
- **Firebase CLI** (`npm install -g firebase-tools` or `npx firebase-tools`)
- **Java 17+** (required by the Firestore and Realtime Database emulators)

## Enabled Firebase Services (Spark Plan — Free)

1. **Firebase Authentication** (Spark Free Tier)
   - **No Firebase sign-in provider is used for identity.** After Auth0 completes Universal Login, the app sends the Auth0 ID token to the token-exchange endpoint, receives a Firebase **custom token**, and calls `signInWithCustomToken`. The resulting Firebase session exists only so Firestore/RTDB security rules can read `request.auth.uid`.
   - **Anonymous** auth may be enabled for guest read-only views, but it is never used for account identity.
2. **Cloud Firestore** (Native mode — Spark Free Tier)
   - Rules: `firebase/firestore.rules`
   - Composite indexes: `firebase/firestore.indexes.json`
   - Stores durable social entities: user profiles, usernames, friendships, friend requests, conversations, playlists, rooms, invitations, and in-app notifications.
3. **Firebase Realtime Database (RTDB)** (Spark Free Tier)
   - Rules: `firebase/database.rules.json`
   - Used for low-latency presence, listening status, live sessions, active rooms, discovery sessions, and typing indicators.

> **Not Required:** Cloud Functions for Firebase and Cloud Storage are **not** enabled or deployed by `firebase.json`, keeping the project strictly on the free Spark Plan.

## Auth0 Free Tier + Firebase Custom Token Bridge Setup

Listenify uses **Auth0 (Free Tier)** as its only identity provider. After Universal Login the app calls a small HTTPS endpoint that verifies the Auth0 ID token and mints a Firebase **custom token**. Firebase never authenticates the user through a sign-in provider — it only holds the session so security rules can identify the caller. This keeps the project on the free Spark plan.

### 1. Auth0 Dashboard (Native Application)

1. In the Auth0 Dashboard (Free Tier), create a **Native** application for Listenify (or configure separate iOS/macOS Native apps if desired).
2. Add the Allowed Callback URLs and Allowed Logout URLs for both the iOS (`com.opentune.ios`) and macOS (`com.opentune.mac`) bundle identifiers:

   ```text
   # Allowed Callback URLs
   com.opentune.ios://<YOUR_AUTH0_DOMAIN>/ios/com.opentune.ios/callback,
   com.opentune.mac://<YOUR_AUTH0_DOMAIN>/macos/com.opentune.mac/callback

   # Allowed Logout URLs
   com.opentune.ios://<YOUR_AUTH0_DOMAIN>/ios/com.opentune.ios/callback,
   com.opentune.mac://<YOUR_AUTH0_DOMAIN>/macos/com.opentune.mac/callback
   ```

   Auth0.swift derives the callback from the bundle identifier, so the scheme **must** be the bundle id (the app also registers `opentune` for deep links).

3. Ensure **OIDC Conformant** and **RS256** ID token signing are enabled under **Application Settings → Advanced Settings → OAuth**.

### 2. Firebase Console

1. Open the Firebase Console → **Authentication → Sign-in method**.
2. **Do not enable Email/Password, Google, Apple, or any other provider for identity.** The app signs in with custom tokens only.
3. (Optional) Enable **Anonymous** only if you want guest read-only access to public live listening sessions.

### 3. Token Exchange Endpoint (Vercel, free)

The exchange lives in `firebase/exchange/` and is deployed to
`https://opentune-auth0-exchange.vercel.app/api/exchange`. It verifies the Auth0
JWT against the tenant JWKS and mints the custom token with a Firebase service
account. See `firebase/exchange/README.md` for the environment variables and
deploy steps.

### 4. Apple Client Configuration (`Auth0.plist` & `GoogleService-Info.plist`)

Add an `Auth0.plist` file to each Apple app target (`com.opentune.ios` and `com.opentune.mac`) with your tenant domain, Native App Client ID, and the exchange URL (never commit production secrets):

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>ClientId</key>
  <string>YOUR_AUTH0_CLIENT_ID</string>
  <key>Domain</key>
  <string>YOUR_AUTH0_DOMAIN</string>
  <key>ExchangeURL</key>
  <string>https://opentune-auth0-exchange.vercel.app/api/exchange</string>
</dict>
</plist>
```

Place your Firebase project's `GoogleService-Info.plist` in the app target as well.

## Server-Side Endpoints (Free Tier)

Because Listenify Social runs against Spark Plan Firestore, RTDB, and Firebase Auth, the only server-side piece is the Auth0 token exchange:

- **Vercel Hobby Free Tier** (`firebase/exchange/`): verifies Auth0 RS256 JWTs and mints Firebase custom tokens. This is the deployed path used by both apps.
- **Cloudflare Workers Free Tier**: a drop-in alternative if you prefer Cloudflare; the verification logic is the same.

`firebase/functions/` still contains the equivalent `exchangeAuth0Token` callable for teams that later upgrade to Blaze, but the app does not call it.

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
