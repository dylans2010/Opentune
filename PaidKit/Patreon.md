# Patreon membership integration

Patreon handles purchases, billing, renewals, payment methods and cancellation.
PaidKit verifies Patreon membership, maps entitled tiers to Listenify plans and
applies a normal provider-sourced entitlement. Activation keys and admin grants
are separate rows and are never changed by Patreon.

## Scope and exclusions

- Listenify does not show Patreon prices, checkout or renewal controls unless
  the distribution build explicitly allows the external management link.
- An unlinked or unknown Patreon user gets no entitlement.
- Webhook payload data never grants access by itself. Every webhook runs a
  fresh Patreon API check.
- One Listenify account maps to one Patreon user and one Patreon user maps to
  one Listenify account. There is no automatic transfer between accounts.

## Server configuration

### 1. Secrets (server-side only)

Set exactly these four secrets with `supabase secrets set`:

| Variable | Meaning |
|---|---|
| `PATREON_CLIENT_ID` | Patreon OAuth client ID |
| `PATREON_CLIENT_SECRET` | Patreon OAuth client secret; also derives the AES-GCM token key |
| `PATREON_REDIRECT_URI` | Exact callback URL: `https://<PROJECT_REF>.supabase.co/functions/v1/pk-patreon-callback` |
| `PATREON_WEBHOOK_SECRET` | Secret used to verify `X-Patreon-Signature` (HMAC-MD5 of the raw body) |

Placeholders for these live in `.env.example`. Never put them in the native app,
Admin Console, git or logs. The token encryption key is derived with HKDF-SHA256
from `PATREON_CLIENT_SECRET`; there is no extra environment variable.

### 2. Patreon app settings

- Scopes: `identity identity.memberships` only.
- Redirect URI: the exact `PATREON_REDIRECT_URI` value.
- Webhook URL: `https://<PROJECT_REF>.supabase.co/functions/v1/pk-patreon-webhook`.
- Webhook events: only `members:pledge:create`, `members:pledge:update` and
  `members:pledge:delete`.

The exact signature algorithm and API response shape are implemented from the
Patreon API v2 documentation as known at build time. This work was blocked from
live verification and must be checked against current official Patreon docs
and a real sandbox before production use. See "Blocked live checks" below.

### 3. Campaign and tier mappings

Campaign ID, creator URL and tier mappings are **not** environment variables.
An administrator sets them in **Admin Console → Patreon**:

1. Enter the Patreon campaign ID and HTTPS creator page URL.
2. Add one row for each Patreon tier ID with the target Listenify plan,
   precedence and enabled flag.
3. Click **Preview Impact**. The preview uses the last verified membership
   snapshot and shows how many members would verify, change plan or lose the
   Patreon plan.
4. Confirm and save. The change is audited.

Resolution rules:

- Only `active_patron` with an entitled **enabled** mapped tier verifies.
- Lowest precedence wins. Ties use plan ID, then tier ID.
- No mapping, empty tiers or untiered patron status returns `unknown_tier`.
- Membership state is never inferred from price or tier title.

### 4. Deploy steps (require developer approval)

Do **not** run these until the developer approves remote changes:

```bash
cd PaidKit
supabase link --project-ref <PROJECT_REF>
supabase db push --remote
for fn in pk-patreon-link pk-patreon-callback pk-patreon-webhook pk-admin-patreon; do
  supabase functions deploy "$fn" --no-verify-jwt
done
```

`--no-verify-jwt` is required because these functions verify Auth0 ID tokens,
the single-use OAuth state, or the Patreon webhook signature themselves.

## Data model

Migration `20261230020000_paidkit_patreon.sql` adds private tables and RPCs:

- `pk_patreon_links`: one row per linked account and Patreon user, with unique
  constraints on both IDs.
- `pk_patreon_tokens`: AES-GCM encrypted OAuth token blob keyed by link ID.
- `pk_patreon_oauth_states`: SHA-256 hash of each state, bound to a Listenify
  account, expires after 10 minutes and is single-use.
- `pk_patreon_tier_mappings`: campaign, tier ID, plan ID, precedence, enabled.
- `pk_patreon_memberships`: last verified provider membership state.
- `pk_patreon_webhook_events`: durable dedupe and processing status.
- RPCs `pk_apply_patreon_entitlement` and `pk_revoke_patreon_entitlement`.

Entitlements use source `patreon`, with a partial unique index allowing one
active Patreon grant per account. The `expires_at` value is the last verified
time plus `offline_validity_hours` (default 168 hours), bounded to 1–720 hours.

## OAuth flow

1. App calls `pk-patreon-link` with `{action:"connect"}` and a signed-in Auth0
   token. The server creates an opaque 32-byte state, stores only its SHA-256
   hash, and returns the Patreon authorize URL.
2. The app opens the URL with `ASWebAuthenticationSession` using the `listenify`
   callback scheme and an ephemeral browser session.
3. Patreon redirects to `pk-patreon-callback`. The callback consumes the state
   atomically, exchanges the code server-side, fetches identity and memberships,
   enforces one-to-one linking, stores encrypted tokens and reconciles.
4. The callback redirects to `listenify://patreon/complete?status=...&reason=...`.
   Only a short status and reason are in the URL; tokens are never in a URL.
5. The app handles the callback, refreshes entitlements and shows the verified
   state.

The app also routes `listenify://patreon/complete` through `onOpenURL` in
`OpenTuneApp.swift`.

## Webhook flow

`pk-patreon-webhook`:

1. Rejects bodies over 512 KB before reading.
2. Verifies `X-Patreon-Signature` with HMAC-MD5 over the exact raw bytes and a
   constant-time compare before parsing any JSON.
3. Accepts only the three documented membership events; other event types are
   acknowledged and ignored.
4. Deduplicates by `X-Patreon-Delivery` or a body fingerprint. Duplicates are
   acknowledged without work.
5. Rejects campaign mismatches and unknown/unlinked Patreon users with an
   `ignored` record and no entitlement.
6. Re-fetches the linked user's membership from the Patreon API so out-of-order
   deliveries converge on current provider state.
7. Retries transient failures up to 3 times in-request, then records
   `exhausted`. An administrator can reconcile from the Admin Console.

## Provider failure behavior

- API/network failure while refreshing: keep the existing Patreon entitlement
  until it expires; mark the membership `error` and keep the link connected.
- Revoked or expired OAuth token: mark `reauthorization_required`; keep the
  existing entitlement until it expires; the app shows **Reconnect Patreon**.
- Confirmed non-active, free, declined, cancelled, removed membership or unknown
  tier: revoke only the `patreon` entitlement. Activation keys and admin grants
  stay active.
- Successful upgrade or downgrade: revoked old Patreon row and a new row are
  written atomically in `pk_apply_patreon_entitlement`.

## Native app

- `PKManagePlanView` includes `PKPatreonSectionView` for signed-in users.
- Actions: **Connect Patreon** / **Reconnect Patreon**, **Refresh Membership**,
  **Disconnect Patreon**, and **Manage Membership**.
- **Manage Membership** is hidden by default. It appears only when the build's
  Info.plist key `PKPATREONMANAGEMENTENABLED` is `true` **and** the saved
  creator URL is a valid HTTPS Patreon creator page. Default is `false` in
  `project.yml` and `Info.plist`.
- Disconnect asks for confirmation and explicitly unlinks the account.
- Explicit states: loading, authorizing, cancelled, expired/invalid state,
  pending verification, verified, unknown tier, free/no membership, cancelled,
  declined, stale, error, reauthorization required and network failure.

## Admin Console

The **Patreon** tab shows:

- Configuration health and environment variable presence (never values).
- Campaign and creator URL, tier mapping editor with validation.
- Impact preview and confirmation before saving.
- Connection, membership and webhook health; recent webhook deliveries.
- Linked memberships only (not all Patreon members), with search, paging and
  per-account **Reconcile**.
- Every config save and reconciliation writes an audit log row. Only `admin`
  and `owner` roles can save configuration; `support` and above can reconcile.

## Tests

Sanitized fixture tests are in `PaidKit/supabase/functions/tests/patreon_test.ts`:

```bash
cd PaidKit/supabase/functions
deno check _shared/patreon_pure.ts _shared/patreon.ts \
  pk-patreon-link/index.ts pk-patreon-callback/index.ts \
  pk-patreon-webhook/index.ts pk-admin-patreon/index.ts
deno test --allow-env tests/paidkit_test.ts tests/patreon_test.ts
```

They cover MD5/HMAC-MD5 vectors, raw-body signature checks, OAuth state and
token encryption, config validation, authorize URL scopes, identity parsing,
tier precedence, non-active membership rejection, pagination host checks and
webhook dedupe keys. There are no tests against the live Patreon API.

## Blocked live checks

These items are **not verified** because credentials and remote changes need
developer approval:

- Apply the Patreon migration and deploy the four functions to Supabase.
- Set the four Patreon secrets.
- Configure a real Patreon app, campaign, tiers and webhook.
- Run a real OAuth link, webhook delivery and reconcile test.
- Confirm the current official Patreon signature header format, token response
  fields and identity pagination shape against live docs.
- Verify the native UI in Xcode on a device (simulator build only when run).
