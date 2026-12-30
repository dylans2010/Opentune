# PaidKit Database

Migrations live in `PaidKit/supabase/migrations/`. Apply with
`supabase db push --remote`. Never reset or drop an existing remote database.

## Schemas

- `public` — only the publicly readable plan catalog.
- `pk_private` — all sensitive licensing, entitlement, administrative and
  configuration tables. Not exposed through PostgREST; `anon` and
  `authenticated` have no schema usage or table privileges.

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
