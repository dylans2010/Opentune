# PaidKit security

## Trust boundaries

- The native app and Admin Console hold only the Supabase publishable key.
  Service-role keys and all secrets stay in Supabase Edge Function secrets.
- User endpoints verify Auth0 ID tokens (JWKS, issuer, audience) server-side and
  use the immutable Auth0 `sub` as the account ID.
- Admin endpoints verify a Supabase Auth session and an explicit row in
  `pk_private.pk_admin_roles`. Roles: `viewer`, `support`, `admin`, `owner`.
- Database tables that hold licensing, entitlements, audit and provider data
  live in `pk_private` with RLS enabled and no privileges for `public`, `anon`
  or `authenticated`.

## Secrets and redaction

- Activation keys are stored only as HMAC-SHA256 digests keyed by
  `PK_KEY_PEPPER`; plaintext keys are shown once at generation and never stored.
- Offline entitlement snapshots are signed with Ed25519. The app embeds only the
  public key and verifies signatures locally.
- Patreon OAuth tokens are encrypted at rest with AES-GCM. The key is derived
  with HKDF-SHA256 from `PATREON_CLIENT_SECRET` plus a fixed context. Tokens are
  never returned to the app, Admin Console, browser, URLs or logs.
- Patreon environment values are reported to the Admin Console only as present
  or missing.
- Admin responses include linked Patreon users only, never all Patreon members.

## Patreon-specific controls

- Scopes are limited to `identity identity.memberships`.
- OAuth state is 32 random bytes, stored only as a SHA-256 hash, bound to the
  signed-in account, expires in 10 minutes and is consumed atomically once.
- The exact redirect URI is configured server-side and must match Patreon.
- Webhooks verify `X-Patreon-Signature` = HMAC-MD5(secret, exact raw body) with
  a constant-time compare before parsing JSON, with a 512 KB body limit.
- Webhook events deduplicate by `X-Patreon-Delivery` or a body fingerprint.
- Webhook data never grants access; membership is re-fetched from the Patreon
  API. Unlinked users and campaign mismatches are ignored.
- Links are one-to-one on both account ID and Patreon user ID. Transfers need an
  explicit disconnect by the current account.

## Versioned API (`pk-api/v1`)

- `PRODUCTION_GENERATION_KEY` is stored only as an HMAC-SHA-256 verifier in
  `pk_private.pk_api_credentials`, keyed by the separate `PK_GENERATION_PEPPER`.
  One active version per name/environment is enforced by index and transaction.
  Create/rotate/revoke require owner role plus a fresh `X-PK-Step-Up-Token`.
- Service routes verify the credential on every request in constant time; no
  positive cache. Revocation blocks future generation but keeps issued keys valid.
- Browser CORS exists only on `POST/OPTIONS /me/fulfillment/claim` for exact
  configured origins; `X-PK-Generation-Key` is never allowed in browser headers.
- `/me/keys/redeem` requires an installed Ed25519 device key and signed challenge,
  enforces plan device limits and rejects silent different-key replacement.
- Key revocation cascades to device bindings, license entitlements and leases.
- All API errors use generic invalid-key messages to avoid enumeration; admin
  mutations write audit records and use durable idempotency.
- Full audit, open findings and tests: `SecurityAudit.md`, `SecurityTests.md`,
  `API-Docs.md`.

## Manual checks not yet performed

- Live OAuth, webhook and token refresh against Patreon.
- Device build and end-to-end tests.
- Remote deployment of the Patreon migration and functions (needs approval).
- Applying `20261230060000_paidkit_api_protection.sql` and running database
  RLS/transaction/concurrency tests in an isolated Supabase environment.
- Deploying `pk-api` and verifying live auth, CORS, device caps and replacement.

## Checklist before production

1. Patreon migration and functions deployed with `verify_jwt` disabled.
2. All four Patreon secrets set; no secret values in git.
3. RLS verified: anon/authenticated cannot read any `pk_private` object.
4. Webhook signature verified with a recorded real delivery.
5. One-to-one linking checked with two test accounts.
6. Admin save preview and audit row checked.
7. Native device test for connect, cancel, refresh, disconnect and error states.
