# PaidKit Database

Migrations live in `PaidKit/supabase/migrations/`. Apply with
`supabase db push --remote`. Never reset or drop an existing remote database.

## Schemas

- `public` — only the publicly readable plan catalog.
- `pk_private` — all sensitive licensing, entitlement, administrative and
  configuration tables. It is listed in the project API exposed schemas so
  Edge Functions can reach it as `service_role` through PostgREST, but `anon`
  and `authenticated` have no schema usage or table privileges and RLS stays on
  for every table. Direct anon/authenticated REST access returns 401
  permission denied.

## Public catalog

| Table | Purpose |
|---|---|
| `public.pk_plans` | Configurable plan catalog (`id`, display fields, icon, colors, enabled/public flags, priority, duration, lifetime, free flag, metadata, timestamps) |
| `public.pk_features` | Dynamic premium capabilities |
| `public.pk_plan_features` | Plan ↔ feature associations with per-feature config |

RLS is enabled on all three. Select policies allow `anon` and `authenticated` to
read only enabled public plans, enabled features and their associations. All
writes are denied to those roles; `service_role` manages them through Edge
Functions.

## Private tables (`pk_private`)

| Table | Purpose |
|---|---|
| `pk_license_keys` | Keyed digest, masked identifier, plan, status, limits, assigned account, batch, notes, revocation metadata |
| `pk_license_batches` | Bulk generation batches with key structure configuration |
| `pk_redemptions` | Redemption history with unique `(account_id, idempotency_key)` |
| `pk_user_entitlements` | Account-bound memberships (`expires_at` null = lifetime), source, revocation |
| `pk_entitlement_events` | Lifecycle events (`activated`, `revoked`, …) |
| `pk_admin_roles` | Supabase Auth user → `owner` / `admin` / `support` / `viewer` |
| `pk_admin_audit_logs` | Administrative actions, never contains plaintext keys or digests |
| `pk_configuration` | Server-side policy: `existing_membership_policy`, `offline_validity_hours`, `default_duration_days`, `key_format_defaults` |
| `pk_rate_limits` | Fixed-window counters for redemption and entitlement lookups |
| `pk_patreon_links` | One-to-one Listenify account ↔ Patreon user link, campaign and verification state |
| `pk_patreon_tokens` | AES-GCM encrypted OAuth token blob per link (never returned to clients) |
| `pk_patreon_oauth_states` | SHA-256 state hash, bound account, expiry and single-use timestamp |
| `pk_patreon_tier_mappings` | Campaign tier ID → Listenify plan with precedence and enabled flag |
| `pk_patreon_memberships` | Last verified Patreon membership state and mapped plan |
| `pk_patreon_webhook_events` | Durable webhook dedupe key, attempts and processing status |
| `pk_api_credentials` | Server-only API credential registry (`PRODUCTION_GENERATION_KEY`) storing only an HMAC verifier; one active version per name/environment |
| `pk_api_idempotency` | Durable idempotency rows for mutating API routes |
| `pk_device_registrations` | Trusted installation ID, account, platform and Ed25519 public key |
| `pk_device_challenges` | Short-lived nonce challenges for device proof |
| `pk_device_bindings` | Per-key active/removed/revoked paid device slots |
| `pk_fulfillments` | One verified fulfillment family per account/provider source |
| `pk_replacement_challenges` | Bound, short-lived token for explicit different-key replacement |
| `pk_security_events` | Sanitized security events and review status |
| `pk_account_restrictions` | Active/restored manual restrictions |
| `pk_playback_sessions` | Bounded independent playback leases |
| `pk_admin_jobs` | Admin batch job status and sanitized results |

Every private table has RLS enabled with no policies for `anon` or `authenticated`.
`service_role` bypasses RLS, and all access goes through Edge Functions.

## Key design rules

- `pk_license_keys.key_digest` is unique and stores only
  `HMAC-SHA256(PK_KEY_PEPPER, normalized_key_without_dashes)` in hex.
- Plaintext keys are never stored. Only `masked_key` (for example
  `LSTN-PLUS-••••-K7Q2`) is persisted and displayed.
- `redeem_by` is the deadline for redeeming a key; `duration_days` /
  `is_lifetime` controls the membership granted by the key. They are separate.
- Checks enforce `redemption_count >= 0`, `redemption_count <= max_redemptions`.
- `pk_user_entitlements` checks that lifetime rows have no expiry and non-lifetime
  rows always have one.

Patreon configuration lives in `pk_configuration` key `patreon_config`
(`campaign_id`, `creator_url`). Tier IDs and verified monthly USD base prices
are stored additively in `public.pk_plans.metadata` (`patreon`, `pricing`);
annual targets are marked unverified.

## Patreon RPCs

- `pk_private.pk_apply_patreon_entitlement(...)` — verifies the link exists and
the plan is enabled; renews, changes (revoke old + insert new) or activates a
single active `source = 'patreon'` entitlement and records an event.
- `pk_private.pk_revoke_patreon_entitlement(account_id, reason)` — revokes only
active `source = 'patreon'` rows; activation keys and admin grants are untouched.

A partial unique index allows only one active Patreon entitlement per account.
Migration `20261230030000_paidkit_patreon_plan_seed.sql` seeds plan metadata
without creating entitlements. Tier mapping rows and campaign ID stay pending
API campaign verification.

`public.pk_plans.max_devices` stores the paid device limit (Free 0, Plus/Pro 1,
Premium 2, Unlimited 5, One 10) from migration `20261230060000_paidkit_api_protection.sql`.
Migration `20261230070000_paidkit_tiers_catalog.sql` adds the approved device-policy
copy and `metadata.device_policy` to the existing plan rows only, while verifying
Patreon tier IDs and monthly prices stay unchanged.
That migration also adds the versioned API credential registry, device proof and
binding tables, fulfillments, replacement challenges, security events, playback
leases and atomic RPCs (`pk_rotate_api_credential`, `pk_revoke_api_credential`,
`pk_consume_device_challenge`, `pk_activate_device_key`, `pk_remove_device_binding`,
`pk_revoke_key_cascade`, `pk_replace_selected_activation`). See `API-Docs.md`.

## Atomic redemption RPC

`pk_private.pk_redeem_key(account_id, key_digest, masked_key, idempotency_key, now, request_id)`
runs as `security definer` with `search_path = pk_private, public`:

1. Return the existing result if `(account_id, idempotency_key)` was already used.
2. Lock the key row with `SELECT … FOR UPDATE` so concurrent single-use redemptions serialize.
3. Validate status (`revoked`, `disabled`), redemption deadline, assigned
   account, capacity and duplicate redemption by the same account.
4. Resolve the plan and check it is enabled.
5. Apply `existing_membership_policy` (`extend` default, `replace`, `reject`).
6. Insert the entitlement, redemption, increment the key counter and set status
   to `redeemed` when capacity is reached, in one transaction.
7. Record an `activated` entitlement event and return entitlement, plan and features.

## Adding a migration

1. Create `PaidKit/supabase/migrations/<timestamp>_<description>.sql`.
2. Change existing models additively (`add column if not exists`, additive JSON).
3. Keep RLS on every new table and revoke public/anon/authenticated privileges.
4. Update this document and `Security.md`.
5. Apply with `supabase db push --remote` and re-run security advisors.
