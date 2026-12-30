# PaidKit Security Audit — 2026-12-30

Scope: `PaidKit/supabase/functions/pk-api`, `_shared/api.ts`, `_shared/api_pure.ts`,
migration `20261230060000_paidkit_api_protection.sql`, existing `pk-*` functions and
`API-Docs.md`. No production system, customer row or real secret was accessed or
changed. This is an incremental source audit, not a claim that the system is fully secure.

## Fixed in this change

| ID | Severity | Finding | Fix / evidence |
|---|---|---|---|
| API-01 | High | Legacy redemption has no device slot or proof enforcement. | New `/me/keys/redeem` requires a registered installation key and Ed25519 signed challenge; `pk_activate_device_key` enforces plan `max_devices`, per-key active bindings and account-device uniqueness. Legacy `pk-redeem-key` remains for installed clients and is a documented transition risk. |
| API-02 | High | No private credential registry for `PRODUCTION_GENERATION_KEY`. | `pk_api_credentials` stores only an HMAC-SHA-256 verifier (pepper `PK_GENERATION_PEPPER`), no plaintext. Partial unique index allows one active version. Constant-time verify on every service call; no positive cache. |
| API-03 | High | Concurrent credential create/rotate could create two active secrets. | `pk_rotate_api_credential` locks per name+environment with `pg_advisory_xact_lock`, revokes old version and inserts `version + 1` in one transaction. Create fails with `CREDENTIAL_ACTIVE_EXISTS`. |
| API-04 | High | Different-key activation could stack plans or cancel silently. | `pk_activate_device_key` rejects a different active license key with `REPLACEMENT_REQUIRED` and rejects lower plans with `LOWER_PLAN_NOT_ALLOWED`. Replacement needs a bound short-lived token, device proof and one atomic RPC (`pk_replace_selected_activation`). Old key and bindings are revoked; retries are idempotent. |
| API-05 | High | Browser CORS on new routes could leak admin/service access. | Router only adds exact-origin CORS to `POST/OPTIONS /me/fulfillment/claim`; `X-PK-Generation-Key` is never allowed. `finalize` strips wildcard CORS from inner helper responses. No global CORS middleware. |
| API-06 | Medium | Credential management could be called by ordinary admin sessions. | Requires `owner` role plus `X-PK-Step-Up-Token` for the same admin user with `iat` age <= 600 s. Missing/stale returns `STEP_UP_REQUIRED`. |
| API-07 | Medium | Revoked keys/entitlements/devices could remain usable. | `pk_revoke_key_cascade` atomically revokes key, active device bindings, license entitlements and active playback leases. Device removal revokes that device's leases. |
| API-08 | Medium | Admin key issuance/revocation had no durable idempotency or cascade. | Admin mutations use `pk_api_idempotency`; revoke/replace call cascade RPC and write audit. Bulk revoke is bounded to 100. |
| API-09 | Medium | Account restrictions and device proof failures had no audit surface. | `pk_security_events` records wrong-account key attempts, proof failures, device identity conflicts, removals and fulfillment failures; admin list/restrict/restore/session revoke routes added. |

## Open findings / risks (not fixed here)

| ID | Severity | Finding | Needed action |
|---|---|---|---|
| OPEN-01 | High | Legacy `pk-redeem-key` still activates without device proof or slot cap. | Installed clients depend on it. Plan a coordinated migration to `/me/keys/redeem`, then restrict the legacy route after approved rollout. |
| OPEN-02 | High | Database migration RPCs, RLS and concurrency are not executed here (Docker/Postgres unavailable). | Run migration and transactional/RLS tests in an isolated Supabase environment before production approval. |
| OPEN-03 | High | Management app and website repositories are not in this workspace. | Implement the documented UI/BFF flows and test them in their own repos. |
| OPEN-04 | High | Native Swift PaidKit still uses the old single-key flow; no device proof/replacement alert/device slot UI is implemented here. | Separate Swift client work; backend rejects unproven new-surface calls. |
| OPEN-05 | Medium | No live Patreon membership, webhook, OAuth or real multi-device test was run. | Approved isolated test member and staging/production verification. |
| OPEN-06 | Medium | `PK_SIGNING_PRIVATE_KEY` snapshot signing fallback returns no snapshot if missing; existing behavior preserved. | Verify secret presence and rotation plan operationally. |
| OPEN-07 | Medium | Password/TOTP step-up depends on the existing Supabase Auth session; no dedicated MFA claim check beyond fresh verified token. | Add MFA requirement in Supabase Auth configuration if required by policy. |
| OPEN-08 | Low | Production credential secret passes through the admin HTTP response once. | HTTPS/no-store is set; operators must copy once and never log responses. Review proxy logging before launch. |

## Security invariants

- Account identity for users is the verified Auth0 `sub`; for admins it is the
  verified Supabase Auth user ID with a `pk_admin_roles` row.
- Body IDs are references only; ownership is always resolved from the session.
- `pk_private` has RLS enabled and no `anon`/`authenticated` grants.
- Activation keys and generation credentials are stored only as keyed digests.
- Revoked keys are tombstones and are never revived; replacement creates a new key.
- Revoking `PRODUCTION_GENERATION_KEY` does not revoke issued activation keys.
- No production paid flag (`com.Listenify.PaidPlans.isEnabled`) is changed by this work.

## Deployment status (2026-12-30)

The migration and `pk-api` function are deployed to ListenifyPro production, and
`PK_GENERATION_PEPPER` is set. Live `/health`, `/plans`, unauthenticated admin
401, missing generation credential 401, and claim/admin CORS checks passed.
`PRODUCTION_GENERATION_KEY` is not created yet.

## Production decision

**NO-GO for enabling Paid Plans until**: database RLS/concurrency tests pass in an
isolated environment; legacy route migration is approved; Management/website/native
client changes are implemented and tested; live provider tests are approved and
completed.
