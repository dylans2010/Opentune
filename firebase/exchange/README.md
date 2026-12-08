# Auth0 → Firebase token exchange (Vercel)

Listenify keeps its Firebase project on the free **Spark** plan, so the
Auth0 → Firebase bridge cannot run as a Cloud Function. This small Vercel
project verifies the Auth0 ID token and mints a Firebase **custom token** with
a service account. Firebase only holds the resulting session so Firestore and
Realtime Database rules can identify the caller; no Firebase sign-in provider
handles identity.

## Endpoint

```
POST https://opentune-auth0-exchange.vercel.app/api/exchange
Content-Type: application/json

{ "idToken": "<Auth0 ID token>" }
```

Success:

```json
{ "customToken": "…", "uid": "auth0_…" }
```

Errors use `{ "error": { "code": "unauthenticated", "message": "…" } }` with
`400`, `401`, `405`, `429` or `5xx` status codes.

`GET /api/health` returns `{ "ok": true }` for uptime checks.

## Environment variables

| Name | Description |
| --- | --- |
| `AUTH0_DOMAIN` | Tenant domain, e.g. `dev-evk2iinwihcpe7nf.us.auth0.com` |
| `AUTH0_CLIENT_ID` | Native application client id |
| `FIREBASE_SERVICE_ACCOUNT` | Base64-encoded service account JSON (or raw JSON) |

The service account needs the Firebase Admin SDK role (the
`firebase-adminsdk-*` account created with the project is sufficient).

## Deploy

```sh
cd firebase/exchange
npm install
vercel link --project opentune-auth0-exchange
vercel env add AUTH0_DOMAIN production --value "<domain>"
vercel env add AUTH0_CLIENT_ID production --value "<client id>"
vercel env add FIREBASE_SERVICE_ACCOUNT production --value "<base64 json>" --sensitive
vercel --prod
```

The app reads `ExchangeURL` from `Auth0.plist`; it falls back to the
production URL above.
