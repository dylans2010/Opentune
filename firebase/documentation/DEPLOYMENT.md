# OpenSocialKit Deployment Guide (100% Free Spark Plan)

Listenify Social is designed to deploy **100% on the FREE Firebase Spark Plan**—no credit card, no Blaze upgrade, no Cloud Functions, and no Cloud Storage required.

`firebase/firebase.json` configures **only** Spark-free targets:
- **Cloud Firestore** (`firestore.rules` + `firestore.indexes.json`)
- **Firebase Realtime Database** (`database.rules.json`)

## Pre-Deployment Checklist

1. Run the Spark-plan security rules unit test suite against the local Firestore and Realtime Database emulators:
   ```bash
   cd firebase
   firebase emulators:exec --only firestore,database "npm --prefix tests test"
   ```
2. Verify the active Firebase project alias:
   ```bash
   firebase use
   ```
3. Confirm in the Firebase Console that **Authentication (custom-token sessions; no sign-in provider)**, **Cloud Firestore**, and **Realtime Database** are initialized on your Spark Plan project. The Auth0 exchange endpoint is deployed separately (see `firebase/exchange/README.md`).

## Full Deployment (Spark Plan)

Deploy Firestore rules, Firestore composite indexes, and Realtime Database rules together:

```bash
cd firebase
firebase deploy
```

Because `functions` and `storage` are omitted from `firebase.json`, `firebase deploy` works directly on a **Spark Plan** project with zero billing prompts.

## Targeted Deployments

Deploy individual Spark-plan targets when iterating:

```bash
firebase deploy --only firestore:rules,firestore:indexes
firebase deploy --only database
```

## Optional Free-Tier Server-Side Deployments (Future)

If you later add optional server-side features (such as push notification relays or Auth0 Custom Token exchange), deploy them to a free external platform rather than Firebase Cloud Functions so Firebase remains on the Spark Plan:

- **Cloudflare Workers Free Tier**: `wrangler deploy` (100,000 requests/day free)
- **Vercel Hobby Free Tier**: `vercel deploy --prod` (free serverless functions)

## Rollback

- **Firestore & RTDB Rules**: Check out the previous known-good git commit and re-deploy:
  ```bash
  firebase deploy --only firestore:rules,database
  ```
- You can also inspect and restore previous rules releases directly in the Firebase Console under **Firestore → Rules** and **Realtime Database → Rules**.
