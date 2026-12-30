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

**Deployed status (Phase 1, ListenifyPro `hgsnppteyotryzcslzvt`):**

- Applied migrations: `20261230020000_paidkit_patreon.sql` and
  `20261230030000_paidkit_patreon_plan_seed.sql`.
- Deployed functions (all `verify_jwt: false`): `pk-patreon-link`,
  `pk-patreon-callback`, `pk-patreon-webhook`, `pk-admin-patreon`.
- Exact callback / redirect URI:
  `https://hgsnppteyotryzcslzvt.supabase.co/functions/v1/pk-patreon-callback`.
- Exact webhook URL:
  `https://hgsnppteyotryzcslzvt.supabase.co/functions/v1/pk-patreon-webhook`.
- `pk_private` is in the API exposed schemas so the Edge Functions can reach it
  with the service role. `anon` and `authenticated` have no schema or table
  grants, and RLS is enabled on every private table.
- Phase 3: all four `PATREON_*` secrets are configured on ListenifyPro since
  2026-12-30. Values are never recorded here. The redirect URI matches the
  deployed callback URL exactly. On 2026-12-30 the replacement
  `PATREON_CLIENT_ID` and `PATREON_CLIENT_SECRET` were provisioned after the
  earlier chat handoff; the previously exposed client pair must not be reused.
  `PATREON_WEBHOOK_SECRET` was not in that handoff and stays unchanged until
  Patreon-side replacement is approved. Old client retirement is not verified.
- Creator-authorized Patreon API v2 verification (2026-12-30) confirmed the
  creator identity user `154156901` (Listenify, vanity `buy_listenify`) owns
  campaign `17414593`, and the five paid tiers match the approved IDs and
  prices. `patreon_config.campaign_id` is `17414593`; `pk_patreon_tier_mappings`
  holds the five paid mappings; plan metadata is marked API-verified. The
  portal Send Test campaign `11410294` was synthetic sample data.
- Migration `20261230040000_paidkit_patreon_verified_config.sql` stores the
  verified config and aligns `pk_features` / `pk_plan_features` with the
  approved tier benefits. Migration `20261230050000_paidkit_plan_descriptions.sql`
  aligns plan descriptions. App-side enforcement via `hasAccess(to:)` and
  per-capability gating remains pending.
- Plan metadata records the saved tier IDs and verified monthly USD base
  prices. Annual target amounts are marked unverified. No entitlements were
  created by the seed.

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

### 4. Deploy steps (already run for Phase 1)

The following were used for the approved Phase 1 deployment. Re-run only after a
new code or migration change:

```bash
cd PaidKit
supabase link --project-ref hgsnppteyotryzcslzvt
supabase db push --remote --yes
for fn in pk-patreon-link pk-patreon-callback pk-patreon-webhook pk-admin-patreon; do
  supabase functions deploy "$fn" --no-verify-jwt --yes
done
```

`--no-verify-jwt` is required because these functions verify Auth0 ID tokens,
the single-use OAuth state, or the Patreon webhook signature themselves.

If a fresh Supabase project is ever created, add `pk_private` to the API
exposed schemas (Management API PostgREST `db_schema` or Dashboard API
Settings). Without it, service-role calls from Edge Functions fail with a
schema-cache error. Keep anon/authenticated grants revoked and RLS enabled.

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

## Phase 1 database verification (2026-12-30)

- Migrations applied: `20261230020000_paidkit_patreon.sql`,
  `20261230030000_paidkit_patreon_plan_seed.sql` (previous schema and Stripe
  migrations untouched).
- Plan seed: plus `199` / tier `30437450`, pro `399` / `30437452`, premium
  `599` / `30437456`, unlimited `899` / `30437458`, one `1199` / `30437459`
  (USD monthly cents); free `0` with no tier. Annual targets stored as
  unverified.
- RLS/ACL: all 6 new tables have RLS enabled; anon/auth have no USAGE on
  `pk_private` and no SELECT on any Patreon table. Anon can read public plans
  and cannot update them (401 permission denied).
- Transactional DB test (rolled back): Patreon apply → `activated`, same plan →
  `renewed`, plan change → `changed`; one active Patreon row; admin grant
  stayed active; revoking Patreon left the admin grant active.
- Redemption: same idempotency key returns `idempotent: true`; a second
  distinct redemption of a single-use key fails `KEY_ALREADY_REDEEMED`; a real
  4-worker concurrent redemption produced 1 success and 3 rejections. All test
  rows were deleted and no test entitlements or keys remain.
- Endpoint checks without Patreon secrets: callback without state → 302
  `missing_state`; fake state → `invalid_state`; webhook → 503 and no event row;
  link without or with invalid Auth0 token → 401; admin function without admin
  session → 401.
- Patreon secrets present: 0.

## Phase 3 activation status (2026-12-30)

- **Secrets configured:** `PATREON_CLIENT_ID`, `PATREON_CLIENT_SECRET`,
  `PATREON_REDIRECT_URI`, `PATREON_WEBHOOK_SECRET` are present in ListenifyPro
  Edge Function Secrets. Only names were checked; values were loaded from the
  private handoff through an owner-only temporary file that was deleted.
- **Campaign verification blocked:** candidate `17414593` is not stored as
  `campaign_id` and is not marked verified. No creator-authorized access token
  was supplied, so `GET /api/oauth2/v2/identity?include=campaign` (or an
  equivalent creator campaign lookup) could not be run. `pk-patreon-link`
  connect returns 503 `PATREON_NOT_CONFIGURED` until `campaign_id` is set.
  A further warning: the three Patreon portal Send Test deliveries for
  2026-12-30 carried campaign relationship `11410294`, not `17414593`. Do not
  configure either value until the creator-authorized API lookup confirms the
  campaign ownership.
- **Tier mappings:** none. `pk_patreon_tier_mappings` has 0 rows; Patreon
  authorization remains disabled. No Patreon tier, price or membership was
  changed.
- **Webhook receiver controlled tests:** without a signature the deployed
  receiver returns 401 `INVALID_SIGNATURE`; with a valid HMAC-MD5 signature and
  an unsupported event it returns 200 `ignored: unsupported_event`; with a
  valid signature for a supported pledge event for an unlinked Patreon user it
  returns 200 `ignored: unlinked_user` and grants nothing. The synthetic test
  event row was deleted.
- **Patreon portal Send Test deliveries (Phase 3.1):** Patreon portal Send Test
  returned HTTP 200 for `members:pledge:create`, `members:pledge:update` and
  `members:pledge:delete`. The receiver recorded all three as `ignored` with
  `last_error_code: unlinked_user`, 0 attempts, patreon user `108692085` and
  campaign `11410294`. No link, membership or Patreon entitlement was created
  (all counts 0). These three identified synthetic event rows were deleted;
  `pk_patreon_webhook_events` has 0 rows. No pause or resume action was taken in
  Patreon. Real-member delivery, retries and queue state remain unverified.
- **OAuth live test blocked:** the callback still returns a safe error redirect
  for missing or invalid state. A real authorization code exchange, token
  refresh, account link and one-to-one conflict test require a signed-in
  Listenify account and Patreon user authorization; none was run.
- **Campaign filter fix:** `parseIdentityMemberships` now rejects a membership
  when its campaign relationship is missing or differs from the verified
  campaign ID. A regression test was added and the four Patreon functions were
  redeployed (version 3).
- **Phase 3.1 security re-check:** RLS is enabled on all six Patreon private
  tables. `anon` and `authenticated` have no `pk_private` schema usage, no
  table grants in `pk_private` and no private RPC execute grants. Deno check
  and 21 tests pass. No migration or function code changed in Phase 3.1.
- **Feature reconciliation:** `pk_features` has 8 features (`stylekit`,
  `player_transitions`, `smart_shuffle`, `song_to_note`, `ax_dj`, `sing`,
  `audio_experience`, `rewind`). Current plan mappings: Plus has `rewind`,
  `smart_shuffle`, `song_to_note`; Pro has those plus `sing`, `stylekit`,
  `player_transitions`; Premium, Unlimited and One all have all 8. Approved
  Patreon benefits differ: Plus is ad-free, themes and icons (not in
  `pk_features`); Pro adds advanced StyleKit, player transitions, advanced
  Smart Shuffle, advanced Song to Note and advanced player layouts (layouts
  missing); Premium adds AX DJ, Sing, Audio Experience, Rewind statistics and
  personalization; Unlimited adds cloud storage, backups and device sync
  (missing); One adds exclusive themes/icons/transitions, early access and
  priority support (missing). The native `PKFeature` registry has the same 8
  identifiers but no actual feature gate calls use `hasAccess(to:)` yet. No
  plan feature mappings or plan descriptions were changed; this needs a
  developer decision before launch.
- **Feature flag:** `com.Listenify.PaidPlans.isEnabled` is set to `false` in
  `OpenTune/CloudShared/FeatureFlagsList.plist` pending release approval.
  Server-side Patreon authorization also remains disabled by the empty
  `campaign_id` and empty tier mappings.
- **Management:** no native SwiftUI macOS Management application source is
  present in this workspace; only the TypeScript `PaidKit/admin` console and
  the OpenTune macOS target exist. No Management app was created or modified.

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

These items are **not verified** because live Patreon authorization is still
blocked or incomplete:

- Verify the actual campaign (candidate `17414593`; portal test events showed
  `11410294`) through the Patreon API v2 campaign relationship with a
  creator-authorized token.
- Add and enable tier mapping rows after campaign verification.
- Resume the registered webhook in Patreon and verify actual authenticated
  delivery and retry behavior.
- Run a real OAuth link, token exchange, refresh, reconcile and account
  conflict test with a signed-in Listenify account and Patreon user.
- Confirm the current official Patreon signature header format, token response
  fields and identity pagination shape against live docs (docs fetch was
  unavailable during Phase 3).
- Reconcile plan features with the approved Patreon benefits and wire paid
  feature gates in the native app.
- View the native and Admin UI on a running app (build passed; UI not viewed).
- Implement or inspect the separate native SwiftUI macOS Management app (not
  present in this workspace).
