# Listenify PaidKit API — Integration Guide (`pk-api/v1`)

This is the integration contract for the versioned PaidKit HTTP API implemented in
`PaidKit/supabase/functions/pk-api/index.ts` with additive migration
`PaidKit/supabase/migrations/20261230060000_paidkit_api_protection.sql`.

> **Deployment status:** **deployed to ListenifyPro production on 2026-12-30**
> (`pk-api` active, migrations `20261230060000` and `20261230070000` applied,
> `PK_GENERATION_PEPPER` secret set). The tier catalog migration adds the approved
> device-policy copy and metadata and keeps caps `free:0, plus:1, pro:1,
> premium:2, unlimited:5, one:10`. The live `/plans` response now also includes a
> `device_policy` object with `max_active_redeemed_devices`, unit
> `activated_personal_devices`, key-redemption requirement and display text. Live checks passed: `/health` 200, `/plans` 200 (6 plans with
> device limits), unauthenticated `/admin/overview` 401, missing credential
> `/service/generation-credential/status` 401, claim CORS exact-origin preflight
> 204 with allowed origin and no allow-origin header for a denied origin, admin
> preflight has no CORS headers. `PRODUCTION_GENERATION_KEY` has **not** been
> created yet; create it from Management (owner + step-up) when ready.

- **Base URL:** `https://hgsnppteyotryzcslzvt.supabase.co/functions/v1/pk-api/v1`
- **Project:** ListenifyPro (`hgsnppteyotryzcslzvt`)
- **Contract version:** `v1`
- **Content type:** `application/json; charset=utf-8`
- **Response caching:** every API response is `Cache-Control: no-store`
- **OpenAPI:** [`openapi.yaml`](openapi.yaml)
- **Existing functions:** `pk-patreon-link`, `pk-patreon-callback`, `pk-patreon-webhook`,
  `pk-admin-patreon`, `pk-generate-keys`, `pk-redeem-key`, `pk-get-entitlements`,
  `pk-get-plans`, `pk-revoke-key`, `pk-revoke-entitlement`, `pk-admin-*` stay in
  place. They remain the compatibility surface for installed clients.

## 1. API categories: Management app vs Website API

Every route belongs to exactly one consumer category.

| Category | Consumer | Authentication | Base section |
|---|---|---|---|
| **Website API** | Listenify website server (BFF) and `/purchase-code` portal | Auth0 user access token; server-only `PRODUCTION_GENERATION_KEY` where noted | [Section 3](#3-website-api) |
| **Management App API** | Native macOS Management app and authorized console | Supabase Auth admin session + `pk_private.pk_admin_roles`; credential routes also need owner + step-up token | [Section 4](#4-management-app-api) |
| **Native / Customer API** | Listenify iPhone, iPad, Mac, independent Watch/TV clients | Auth0 user token + signed device proof | [Section 5](#5-native--customer-api) |
| **Public API** | Website or clients reading the catalog | None | [Section 2](#2-public-api) |
| **Service API** | Website server, trusted fulfillment jobs | `X-PK-Generation-Key` (server-only) + verified user token for fulfillment | [Section 6](#6-service-api) |

Rules:

- Website browser code never receives `PRODUCTION_GENERATION_KEY`, `PK_KEY_PEPPER`,
  `PK_GENERATION_PEPPER`, any `PATREON_*` secret, or the Supabase service-role key.
- Management never stores `PRODUCTION_GENERATION_KEY` in the app, Keychain,
  preferences, logs or clipboard history. It only displays a newly created secret
  once for explicit secure provisioning into the website's secret storage.
- New browser CORS exists **only** for `POST /me/fulfillment/claim` (and its
  `OPTIONS` preflight). All other Website calls must go through same-origin BFF
  routes. No other route returns `Access-Control-Allow-Origin`.

## 2. Public API

| Method | Path | Description |
|---|---|---|
| GET | `/health` | Minimal availability and contract version. No internals. |
| GET | `/plans` | Enabled public plans with feature lists and `max_devices`. |
| GET | `/plans/:planId` | One enabled public plan. |
| GET | `/feature-flags` | Live `FeatureFlags.plist` XML in `pk_configuration` key `global_feature_flags`. |

`max_devices` is the paid device limit: Free `0` (no paid key required),
Plus `1`, Pro `1`, Premium `2`, Unlimited `5`, One `10`. Each plan also returns
`device_policy` with `max_active_redeemed_devices` (`null` for Free), `unit`
`activated_personal_devices`, `requires_key_redemption`, and localized-ready
`display` text (for example `2 activated devices` or `No paid key required`).
These are simultaneous active redeemed personal device bindings, not playback
sessions or lifetime redemptions.

The native iOS and macOS apps fetch feature flags from `/feature-flags` instead
of GitHub. The value is stored in `pk_private.pk_configuration` under
`global_feature_flags`; Management app admins edit every flag and configuration
entry through `GET/POST /admin/feature-flags`. The server validates the plist
before saving, checks `base_updated_at` for conflicts, and writes an audit log.

## 3. Website API

The website owns `/purchase-code` and must talk through same-origin server routes
(BFF). The BFF validates the normal website session, checks CSRF for cookie
mutations, then calls `pk-api` with the user's Auth0 access token. Never proxy an
arbitrary upstream URL, account ID or plan ID from the browser.

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/me/membership/refresh` | User token | Re-verify the linked Patreon membership. |
| POST | `/me/patreon/link` | User token | Return the Patreon authorize URL for an account that is not linked yet. |
| POST | `/me/patreon/unlink` | User token | Disconnect Patreon; removes only the Patreon grant, keeps independent grants. |
| GET | `/me/membership` | User token | Safe membership and verification state. |
| GET | `/me/fulfillment` | User token | Eligibility, issued key metadata and device activation status. |
| POST | `/me/fulfillment/claim` | User token (+ optional direct CORS) | Issue one account-bound activation key after verified paid Patreon membership. One-time plaintext display. |
| POST | `/me/keys/redeem` | User token + device proof | Activate this browser session only if it runs a protected client; a normal browser visit does **not** consume a paid device slot. |
| POST | `/service/fulfillment/generate` | `X-PK-Generation-Key` + user token | Server-to-server generation after the website has verified the purchaser. |

Claim rules:

- Claim is the **only** customer-facing auto-issuance path. The server derives the
  plan from the verified Patreon membership. A request cannot choose plan, duration,
  capacity or purchaser.
- One issued key family per verified membership. A second claim returns
  `already_issued: true` with no plaintext, because the full key is not stored.
  Use replacement/recovery if the code is lost.
- Claim itself does not cancel or replace an active activation. A lower plan is
  rejected while a higher plan is active.
- The direct browser claim route allows exact origins from `PK_WEBSITE_ORIGIN`
  (default `https://dylans2010.github.io,https://listenify.app`). It allows only
  `authorization, apikey, content-type, x-idempotency-key, x-request-id`.
  `X-PK-Generation-Key` is **never** an allowed browser header.
- Preferred BFF request:

```http
POST /functions/v1/pk-api/v1/me/fulfillment/claim
Authorization: Bearer <user-auth0-token>
apikey: <supabase-publishable-key>
Content-Type: application/json
Idempotency-Key: <uuid>

{}
```

- Preferred BFF server generation:

```http
POST /functions/v1/pk-api/v1/service/fulfillment/generate
Authorization: Bearer <user-auth0-token>
apikey: <supabase-publishable-key>
X-PK-Generation-Key: <PRODUCTION_GENERATION_KEY from server secret manager>
Content-Type: application/json
Idempotency-Key: <uuid>

{}
```

The account always comes from the verified user token, never from JSON body fields.
`/service/fulfillment/generate` has no lifetime/monthly business quota; repeated
legitimate requests are allowed within distributed rate limits and idempotency.
It returns `409 MEMBERSHIP_NOT_ELIGIBLE` for synthetic, unlinked, foreign-campaign,
declined, pending or absent memberships.

## 4. Management App API

Authentication: Supabase Auth admin session in `Authorization: Bearer <admin-token>`
plus an explicit row in `pk_private.pk_admin_roles`. Roles are `viewer`, `support`,
`admin`, `owner`. Admin routes do not use browser CORS.

### 4.1 Endpoint map

| Method | Path | Minimum role | Purpose |
|---|---|---|---|
| GET | `/admin/overview` | viewer | Real counts: keys, active devices, active memberships, signed-in `actor_role`. |
| GET | `/admin/device-limits` | viewer | Plan device limits, effective policy, active binding counts and related TTL policy. |
| GET | `/admin/credentials` | owner | Production credential metadata and version history (never secret/verifier). |
| GET | `/admin/idempotency` | viewer | Paginated idempotency metadata (`scope`, `status` filters; response bodies omitted). |
| GET | `/admin/devices` | viewer | Device registrations, proof challenge metadata (no nonce) and bindings (`account_id`, `status` filters). |
| GET | `/admin/keys` | viewer | Paginated/filterable masked key list (`status`, `plan_id`, `search`). |
| POST | `/admin/keys` | admin | Create one manual activation key (plaintext once). |
| POST | `/admin/keys/batch` | admin | Create a bounded batch (default max 500, configurable via `max_batch_quantity`). |
| GET | `/admin/keys/:keyId` | viewer | Key details + device activation inspector. |
| POST | `/admin/keys/:keyId/revoke` | admin | Revoke the current key and all its device bindings, leases and entitlements. |
| POST | `/admin/keys/:keyId/replace` | admin | Create a replacement key and revoke the old key. |
| POST | `/admin/keys/bulk-revoke` | admin | Revoke up to 100 reviewed keys, per-item result. |
| GET | `/admin/keys/:keyId/redemptions` | viewer | Activation history. |
| GET | `/admin/keys/:keyId/devices` | viewer | Active/removed/revoked device bindings. |
| GET | `/admin/members` | viewer | Search accounts by account ID. |
| GET | `/admin/members/:accountId` | viewer | Entitlements, devices, Patreon link summary. |
| GET | `/admin/members/:accountId/entitlements` | viewer | Effective access and grant sources. |
| GET | `/admin/members/:accountId/devices` | viewer | Device history. |
| POST | `/admin/members/:accountId/devices/:deviceId/remove` | support | Remove one device binding with reason and audit. |
| GET | `/admin/fulfillments` | viewer | Paginated fulfillment status. |
| GET | `/admin/fulfillments/:id` | viewer | Source, key reference and active bindings. |
| POST | `/admin/fulfillments/:id/reconcile` | admin | Re-verify membership, repair approved state. |
| POST | `/admin/fulfillments/:id/retry` | admin | Retry safe issuance; never re-shows a raw key. |
| GET | `/admin/patreon/status` | viewer | Nonsecret configuration and health. |
| GET | `/admin/patreon/tiers` | viewer | Mappings and plan device limits. |
| GET | `/admin/patreon/events` | viewer | Sanitized webhook metadata. |
| POST | `/admin/patreon/events/:id/reconcile` | admin | Reconcile an actual event against provider state. |
| GET | `/admin/security/events` | viewer | Security event list (`severity`, `account_id` filters). |
| POST | `/admin/security/events/:id/review` | admin | Set review status (`reviewed`, `dismissed` or `open`) with audit. |
| GET | `/admin/security/restrictions` | viewer | Account restriction list (`account_id`, `status` filters). |
| GET | `/admin/security/sessions` | viewer | Playback lease list without token hashes (`account_id`, `status` filters). |
| GET | `/admin/replacement-challenges` | viewer | Replacement challenge metadata without token hashes (`account_id` filter). |
| GET | `/admin/jobs` | viewer | Paginated admin job list (`status` filter). |
| POST | `/admin/security/sessions/:id/revoke` | support | Revoke a playback lease. |
| POST | `/admin/security/accounts/:id/restrict` | admin | Apply a scoped manual review restriction. |
| POST | `/admin/security/accounts/:id/restore` | admin | Restore a restricted account. |
| GET | `/admin/audit` | viewer | Append-only admin audit history. |
| GET | `/admin/policies` | viewer | Read-only plans and policy values. |
| GET | `/admin/diagnostics` | viewer | Redacted API version, credential configured flag, failed counts. |
| GET | `/admin/jobs/:jobId` | viewer | Batch job result metadata. |
| GET | `/admin/generation-credentials/production` | owner | Production credential metadata (never secret/verifier). |
| POST | `/admin/generation-credentials/production/create` | owner + step-up | Create the initial `PRODUCTION_GENERATION_KEY`. |
| POST | `/admin/generation-credentials/production/rotate` | owner + step-up | Rotate to a new version; old version is revoked atomically. |
| POST | `/admin/generation-credentials/production/revoke` | owner + step-up | Revoke the current production credential. |

### 4.2 API Key section — Management app implementation

This section covers both kinds of keys. The Management app must implement the
actions below with real backend calls; no local mock or client-side status change.

#### A. Activation keys (customer plan keys)

Backend support is implemented in `pk-api` and the migration:

| Action in Management | Endpoint | Notes for the Management app |
|---|---|---|
| **Create one key** | `POST /admin/keys` | Choose plan, optional assigned account, duration or lifetime, redemption deadline, notes. Plaintext is returned once. Show a one-time reveal sheet. |
| **Create more keys** | `POST /admin/keys/batch` | Same fields plus quantity (server max batch from `max_batch_quantity`, never unlimited). Response includes `job_id`, `batch_id` and per-key plaintext once. Confirm quantity and plan before sending. |
| **List / inspect current key** | `GET /admin/keys`, `GET /admin/keys/:keyId` | Only masked keys are available after creation. Show status, plan, assigned account, device limit, active device bindings and revocation reason. |
| **Revoke current key** | `POST /admin/keys/:keyId/revoke` | Destructive. Require typed/explicit confirmation and a reason. Backend revokes the key, all active device bindings, licenses and playback leases, broadcasts entitlement change, and writes audit `key.revoked`. Show the returned counts. |
| **Rotate / replace current key** | `POST /admin/keys/:keyId/replace` | Creates a new key for the same plan/account, revokes the old key atomically, links old↔new references, returns the new plaintext once. Confirm clearly: old code stops working; users must redeem the new key on each device. |
| **Bulk revoke** | `POST /admin/keys/bulk-revoke` | Max 100 reviewed key IDs. Show per-item outcome; partial results are valid and must be shown. |
| **Inspect device activations** | `GET /admin/keys/:keyId/devices`, `GET /admin/members/:accountId/devices` | Show active/removed/revoked, platform, display name, activation/last-verified timestamps, sanitized removal reason. |
| **Remove a device** | `POST /admin/members/:accountId/devices/:deviceId/remove` | Requires `reason`; frees one slot but does not grant a refund or change billing. |
| **View history/audit** | `GET /admin/keys/:keyId/redemptions`, `GET /admin/audit` | Never stores or shows raw keys. |

Authorization rules in the app:

- `viewer` can only read. Hide or disable every create/revoke/replace/remove button
  for viewer; the server still rejects the mutation with `403 ADMIN_FORBIDDEN`.
- `support` can remove devices/reconcile/revoke sessions; only `admin`/`owner` can
  create, replace or revoke activation keys and restore/restrict accounts.
- Always clear one-time plaintext keys from view state when the sheet closes, on
  account switch, and after a single explicit copy action. Do not auto-copy, save
  in UserDefaults, analytics, crash logs or screenshots.

#### B. `PRODUCTION_GENERATION_KEY` (server-only generation credential)

Backend support is fully implemented:

- Private registry table: `pk_private.pk_api_credentials` (name
  `PRODUCTION_GENERATION_KEY`, environment `production`). It stores a key ID,
  version, HMAC-SHA-256 verifier with `PK_GENERATION_PEPPER`, scopes
  `fulfillment:generate`, status, timestamps and actor. Plaintext is never stored.
- One active version is enforced by a partial unique index. Create/rotate/revoke
  RPCs lock per name+environment, so concurrent rotations cannot create two active
  credentials.
- Create fails with `409 CREDENTIAL_ACTIVE_EXISTS` if a version is already active.
  Lost responses are reconciled by `GET`; the secret is never re-shown, and a
  deliberate rotate is the recovery path.
- Rotate atomically revokes the old version and inserts `version + 1`, linked by
  `rotated_from`.
- Revoke blocks future `/service/*` generation but does **not** invalidate already
  issued activation keys, device bindings or memberships.
- Service checks read the active row on every request (no positive cache), verify
  in constant time and update `last_used_at`.

Management app steps to implement:

1. **Read status** — `GET /admin/generation-credentials/production`.
   Show configured/not configured, key ID, version, created time, last used time
   and revoked history. Never call or display a secret here.
2. **Step-up token** — before create/rotate/revoke, ask the operator to confirm
   their administrator identity again (password/TOTP through the existing
   Supabase Auth flow). Use the fresh Supabase access token as
   `X-PK-Step-Up-Token` **and** as the normal `Authorization: Bearer` token.
   The server requires `owner` role and `iat` age ≤ 600 seconds. A stale or missing
   token returns `403 STEP_UP_REQUIRED`; re-authenticate and retry.
3. **Create** — `POST /admin/generation-credentials/production/create` with
   `{ "reason": "initial provisioning" }`, headers `Authorization`,
   `X-PK-Step-Up-Token`, `Idempotency-Key`. Show a destructive/high-risk
   confirmation that names the environment (`production`) and scope
   (`fulfillment:generate`). On success, show the returned `secret` **once** in a
   secure reveal sheet with a Copy button. Do not auto-copy or persist it.
   Explain that the operator must paste it into the website server secret manager
   as `PRODUCTION_GENERATION_KEY`.
4. **Rotate** — `POST /admin/generation-credentials/production/rotate` with reason.
   Confirmation copy must state that the website server secret must be replaced
   immediately; the previous version stops working at cutover. Show new secret
   once only.
5. **Revoke** — `POST /admin/generation-credentials/production/revoke` with a
   required reason and explicit confirmation. Copy must state that future website
   generation stops, while existing activation keys/devices stay valid. Never
   offer an "undo" or auto-recreate.
6. **Error handling** — handle `STEP_UP_REQUIRED`, `ADMIN_FORBIDDEN`,
   `CREDENTIAL_ACTIVE_EXISTS`, `CREDENTIAL_NOT_FOUND`, `CREDENTIAL_NOT_CONFIGURED`
   (`PK_GENERATION_PEPPER` missing → `503 BACKEND_UNAVAILABLE`) and
   `IDEMPOTENCY_CONFLICT`. Never retry a destructive request with a new
   idempotency key after a lost response; reload metadata (`GET`) first.

Example create/rotate request:

```http
POST /functions/v1/pk-api/v1/admin/generation-credentials/production/rotate
Authorization: Bearer <admin-supabase-access-token>
X-PK-Step-Up-Token: <fresh-admin-supabase-access-token>
apikey: <supabase-publishable-key>
Idempotency-Key: <uuid>
Content-Type: application/json

{ "reason": "scheduled rotation" }
```

Example one-time response (placeholder only):

```json
{
  "ok": true,
  "credential": {
    "id": "uuid",
    "name": "PRODUCTION_GENERATION_KEY",
    "key_id": "pkcred_...",
    "version": 2,
    "status": "active",
    "environment": "production",
    "scopes": ["fulfillment:generate"]
  },
  "secret": "pkgen_<placeholder>",
  "warning": "Copy this secret once into the website server secret manager. It is never shown again. Do not store it in the Management app."
}
```

#### C. API key implementation checklist for the Management app

- [ ] Add an **API Keys** area with two tabs/sections: **Activation Keys** and
      **Production Credential**.
- [ ] Activation Keys: list/filter, create single, create batch, inspect detail,
      replace/rotate key, revoke current key, bulk revoke with confirmation.
- [ ] Production Credential: status card, create (when none active), rotate,
      revoke; owner + fresh step-up token only; one-time secret reveal sheet.
- [ ] Never store `PRODUCTION_GENERATION_KEY` or any activation-key plaintext
      after its one-time sheet closes.
- [ ] Show server error codes/messages; never fake success from a local state
      change.
- [ ] Add reason fields to destructive actions and show audit result.

## 5. Native / Customer API

Native clients use the Auth0 user token in `Authorization: Bearer` and must send
device proof for activation/removal. A browser sign-in alone does not consume a
paid device slot.

### Device proof flow

1. `POST /me/devices/register`

```json
{
  "deviceId": "<stable installation id>",
  "deviceName": "Dylan's iPhone",
  "platform": "ios",
  "installationPublicKey": "<base64 SPKI Ed25519 public key>",
  "purpose": "redeem"
}
```

The response contains `challenge.id`, `challenge.nonce` and `challenge.expires_at`
(5 minutes). Sign the UTF-8 nonce bytes with the installation's Ed25519 private
key (kept in Keychain, non-exportable where supported). For replacement, call
register again with `"purpose": "replace"`; for removal use `"purpose": "remove"`.

2. `POST /me/keys/redeem`

```json
{
  "key": "LSTN-PLUS-XXXX-XXXX-XXXX-XXXX",
  "deviceId": "<same id>",
  "deviceName": "Dylan's iPhone",
  "platform": "ios",
  "proof": { "challengeId": "<uuid>", "signature": "<base64 Ed25519 signature>" }
}
```

- `200 ok: true` activates the current device, creates or reuses the account's
  entitlement for that key, enforces plan `max_devices`, and returns
  `device_limit`, `devices_used`, masked key and current state.
- Same device + same key is idempotent and consumes no new slot.
- Wrong account → `403 ACCOUNT_RESTRICTED` (existence not leaked).
- Full plan → `409 DEVICE_LIMIT_REACHED`; remove a device first.
- Different key while another key is active → `409 REPLACEMENT_REQUIRED` with a
  `preview` and short-lived `confirmation_token` (bound to account, device, new key
  digest, old key/entitlement and expiry). Show the native confirmation alert.
  Resubmit with `confirmation_token` and a `purpose: "replace"` device proof.
  A lower plan while a higher plan is active → `409 LOWER_PLAN_NOT_ALLOWED`.
  Lost-response retries use the same `Idempotency-Key` and return the original
  safe result (`idempotent: true`).

Other customer routes:

| Method | Path | Purpose |
|---|---|---|
| GET | `/me` | Account summary and Patreon connection state. |
| GET | `/me/entitlements` | Entitlement state, active devices, plan `device_limit`. |
| GET | `/me/membership` | Verified Patreon state. |
| POST | `/me/membership/refresh` | Bounded membership re-verification. |
| POST | `/me/patreon/link` | Patreon OAuth authorize URL. |
| POST | `/me/patreon/unlink` | Unlink; preserves independent grants. |
| GET | `/me/fulfillment` | Eligibility and fulfillment history. |
| POST | `/me/fulfillment/claim` | One-time account-bound key claim. |
| GET | `/me/keys`, `/me/keys/:keyId` | Own masked key metadata and active devices. |
| GET | `/me/devices` | Own active/history device bindings. |
| POST | `/me/devices/register` | Register installation key and get proof challenge. |
| POST | `/me/devices/:bindingId/remove` | Remove own device with `proof` (purpose `remove`). |
| GET | `/me/protection` | Restriction/session status and recovery hint. |
| POST | `/me/sessions/acquire` | Acquire bounded playback lease for an active device. |
| POST | `/me/sessions/:id/refresh` | Refresh owned active lease. |
| POST | `/me/sessions/:id/release` | Release owned lease (idempotent). |

Session acquire requires an active paid entitlement and an active device binding
for that `deviceId`. Lease TTL comes from `playback_lease_ttl_seconds` (default 300 s).

## 6. Service API

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/service/generation-credential/status` | `X-PK-Generation-Key` | Nonsecret credential validity check (key ID/version only). |
| POST | `/service/fulfillment/generate` | `X-PK-Generation-Key` + Auth0 user token | Verified fulfillment generation. |

Headers:

```http
X-PK-Generation-Key: <PRODUCTION_GENERATION_KEY from server secret manager>
Authorization: Bearer <purchaser-auth0-token>
apikey: <supabase-publishable-key>
Idempotency-Key: <uuid>
```

- No browser CORS on service routes.
- Distributed limits: generation credential 30/min; IP 120/min. No lifetime or
  monthly business quota. A legitimate eligible purchase still generates after a
  rate window resets.
- The credential cannot act as an admin token, choose another account, bypass
  membership, choose an arbitrary plan or create usable keys for the same purchase
  twice.

## 7. Error format and common codes

```json
{
  "ok": false,
  "error": {
    "code": "DEVICE_LIMIT_REACHED",
    "message": "This plan already uses all its device slots. Remove a device first.",
    "request_id": "uuid"
  }
}
```

| HTTP | Code examples | Meaning |
|---|---|---|
| 400 | `INVALID_REQUEST`, `INVALID_KEY_FORMAT` | Malformed request or key format. |
| 401 | `AUTHENTICATION_REQUIRED`, `GENERATION_CREDENTIAL_INVALID`, `GENERATION_CREDENTIAL_REVOKED`, `SESSION_INVALID` | Missing/invalid user token or generation credential. |
| 403 | `ADMIN_FORBIDDEN`, `STEP_UP_REQUIRED`, `ACCOUNT_RESTRICTED`, `DEVICE_PROOF_REQUIRED`, `DEVICE_PROOF_REJECTED`, `ACTIVATION_REQUIRED`, `ENTITLEMENT_REQUIRED` | Authenticated but not allowed for this actor/device. |
| 404 | `INVALID_KEY`, `NOT_FOUND` | Record not found; invalid keys use a generic message. |
| 409 | `DEVICE_LIMIT_REACHED`, `REPLACEMENT_REQUIRED`, `LOWER_PLAN_NOT_ALLOWED`, `STALE_CONFIRMATION`, `MEMBERSHIP_NOT_ELIGIBLE`, `CREDENTIAL_ACTIVE_EXISTS`, `IDEMPOTENCY_CONFLICT`, `REQUEST_IN_PROGRESS` | State conflict that needs a different action or a fresh preview. |
| 410 | `KEY_REVOKED`, `KEY_DISABLED`, `KEY_EXPIRED` | Key no longer usable. |
| 429 | `RATE_LIMITED` | Short-term limit; wait and retry. |
| 503 | `BACKEND_UNAVAILABLE` | Configuration or dependency is unavailable. |

Mutating routes support `Idempotency-Key` (or `idempotencyKey` in body) with
durable rows in `pk_private.pk_api_idempotency`. Reusing a key with a different
body returns `IDEMPOTENCY_CONFLICT`.

## 8. Environment variables (names only, placeholders)

| Name | Where | Purpose |
|---|---|---|
| `PK_GENERATION_PEPPER` | Supabase Edge Function secrets | HMAC pepper for the `PRODUCTION_GENERATION_KEY` verifier. Required for credential create/rotate and service generation. |
| `PK_KEY_PEPPER` | Supabase Edge Function secrets | Existing activation-key digest pepper. Do not rotate without a migration plan. |
| `PK_WEBSITE_ORIGIN` | Supabase Edge Function secrets | Optional comma-separated exact origins for direct claim CORS. Defaults to production portal origins. |
| `AUTH0_ISSUER`, `AUTH0_AUDIENCE` | Existing secrets | Verify Auth0 user tokens. |
| `PK_SIGNING_PRIVATE_KEY` | Existing secret | Ed25519 offline snapshot signing. |
| `PATREON_*` | Existing secrets | Existing Patreon OAuth/webhook integration. |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` | Provided by Supabase | Runtime configuration; never copied to browser/Management/Swift. |

Never put a real secret in this file, git, docs, logs or test fixtures.

## 9. Database additions (migration `20261230060000_paidkit_api_protection.sql`)

- `public.pk_plans.max_devices` (Free 0, Plus/Pro 1, Premium 2, Unlimited 5, One 10).
- `pk_private.pk_api_credentials`: `PRODUCTION_GENERATION_KEY` registry with HMAC
  verifier, one active version per name/environment.
- `pk_private.pk_api_idempotency`: durable request idempotency.
- `pk_private.pk_device_registrations`, `pk_device_challenges`,
  `pk_device_bindings`: trusted installation key, nonce proof and device slots.
- `pk_private.pk_fulfillments`: one verified fulfillment family per account/source.
- `pk_private.pk_replacement_challenges`: short-lived, bound replacement preview token.
- `pk_private.pk_security_events`, `pk_account_restrictions`,
  `pk_playback_sessions`, `pk_admin_jobs`.
- Atomic RPCs: `pk_rotate_api_credential`, `pk_revoke_api_credential`,
  `pk_consume_device_challenge`, `pk_activate_device_key`,
  `pk_remove_device_binding`, `pk_revoke_key_cascade`,
  `pk_replace_selected_activation`.
- All new tables live in `pk_private`, have RLS enabled with no `anon`/`authenticated`
  policies or grants, and are service-role only.

## 10. Deployment and verification

1. Review the migration and apply it to an isolated environment first. Production
   migration/deployment requires explicit developer approval.
2. Set `PK_GENERATION_PEPPER` and `PK_WEBSITE_ORIGIN` secrets (placeholders only
   in `.env.example`).
3. `cd PaidKit && supabase functions deploy pk-api --no-verify-jwt` (done).
4. Verify `GET /functions/v1/pk-api/v1/health` and the route/CORS checks (done).
5. Create `PRODUCTION_GENERATION_KEY` once from Management (owner + step-up),
   copy it into the website server secret manager, then verify
   `GET /service/generation-credential/status`.
6. Keep `com.Listenify.PaidPlans.isEnabled` off until launch approval.

Source verification commands:

```bash
cd PaidKit/supabase/functions && \
  deno check pk-api/index.ts && \
  deno test --allow-env tests/paidkit_test.ts tests/patreon_test.ts tests/api_test.ts
```

Current source test result: **29 passed, 0 failed** (Deno unit tests for pure
logic: keys, credentials, CORS, step-up, pagination, Patreon helpers). The
production migration applied successfully and live health/auth/CORS checks
passed. Database transactional/RLS/concurrency tests were not run locally because
Docker is not available in this workspace; run them against an approved isolated
environment before enabling Paid Plans. See `SecurityAudit.md` and
`SecurityTests.md` for the exact status and blockers.

## 11. Blocked / not verified in this workspace

- Production deployment, migration push and `PK_GENERATION_PEPPER` provisioning:
  **done on 2026-12-30**. `PRODUCTION_GENERATION_KEY` creation/rotation/revoke live
  checks still need an owner admin session with step-up.
- Management app and website repositories are separate and not present here;
  their UI/client code is **not changed**. This file supplies the exact contracts
  and implementation notes.
- Native Swift app changes for device proof, replacement alert, device slots and
  Management credential UI are separate client work; the backend rejects old
  unproven activation routes on the new `/me` surface while legacy `pk-*` routes
  remain compatible for installed clients.
- Live Patreon OAuth, real membership events and real device multi-slot tests:
  require an approved isolated test member and are not run.
