# PaidKit Security and API Test Report — 2026-12-30

Environment: macOS workspace, Deno 2.9.8. Docker is not available (`NO_DOCKER`),
so no local Postgres/Supabase stack, migration run or RLS/concurrency test ran.

## Automated tests run

```bash
cd PaidKit/supabase/functions
deno check pk-api/index.ts
deno test --allow-env tests/paidkit_test.ts tests/patreon_test.ts tests/api_test.ts
deno lint pk-api/index.ts _shared/api.ts _shared/api_pure.ts tests/api_test.ts
```

Result: **29 passed, 0 failed**. Type check passed. Lint passed after fixes.

| Area | Test / evidence | Result |
|---|---|---|
| Existing key format, entropy, normalization, HMAC digest | `tests/paidkit_test.ts` | PASS |
| Existing Ed25519 snapshot signing/tamper rejection | `tests/paidkit_test.ts` | PASS |
| Existing Patreon OAuth, token encryption, webhook signature, tier mapping | `tests/patreon_test.ts` (15 tests) | PASS |
| Router path prefix `/pk-api/v1` parsing | `tests/api_test.ts` | PASS |
| Generation secret entropy/unique prefix/id | `tests/api_test.ts` | PASS |
| Credential verifier keyed HMAC-SHA256, constant-time compare | `tests/api_test.ts` | PASS |
| Claim CORS exact-origin, denied/missing origin, no generation header, no wildcard | `tests/api_test.ts` | PASS |
| Step-up freshness (fresh, stale, future, missing) | `tests/api_test.ts` | PASS |
| JWT `iat` decode helper | `tests/api_test.ts` | PASS |
| Input sanitization, pagination bounds, public-key parse | `tests/api_test.ts` | PASS |
| Plan rank order free < plus < pro < premium < unlimited < one | `tests/api_test.ts` | PASS |
| Type check of `pk-api` router and shared helpers | `deno check pk-api/index.ts` | PASS |
| Lint of new API sources and tests | `deno lint ...` | PASS |

## Not run / blocked

| Test ID | Layer | Required test | Status |
|---|---|---|---|
| DB-01 | SQL | Apply all migrations in order on isolated Postgres | BLOCKED (no Docker/Postgres in workspace) |
| DB-02 | SQL/RLS | `anon`/`authenticated` denied on every `pk_private` table/RPC | BLOCKED |
| DB-03 | SQL | Device caps 1/1/2/5/10; parallel last-slot race yields one binding | BLOCKED |
| DB-04 | SQL | Same key/device idempotent; remove frees slot; revoked device denied | BLOCKED |
| DB-05 | SQL | Replacement preview/commit atomic; stale token rejected; lost response idempotent | BLOCKED |
| DB-06 | SQL | Key revoke cascade revokes bindings, entitlements, leases; audit row | BLOCKED |
| DB-07 | SQL | Credential create/rotate concurrency yields one active version | BLOCKED |
| HTTP-01 | Contract | Route tests with real Supabase Edge runtime and synthetic accounts | BLOCKED (no local stack) |
| HTTP-02 | CORS | Allowed/denied/missing/null Origin and preflight on claim; no CORS on admin/service | Unit-level PASS; live BLOCKED |
| HTTP-03 | Auth | Non-admin denied admin routes; support denied admin mutations; owner + fresh step-up only for credential routes | BLOCKED (no local stack) |
| LIVE-01 | Provider | Real Patreon OAuth/link/membership/webhook/claim | BLOCKED (needs approved test member and deployment approval) |
| LIVE-02 | Client | Management app API-key UI, website `/purchase-code` BFF/claim | BLOCKED (separate repositories) |
| LIVE-03 | Native | Swift device proof, device slots, replacement confirmation alert, Management credential UI | BLOCKED (not implemented in this task) |

## Live production checks (2026-12-30)

- Migration `20261230060000` applied to ListenifyPro (`supabase migration list` shows Remote match).
- `pk-api` ACTIVE, version 1.
- `GET /health` → 200, `cache-control: no-store`.
- `GET /plans` → 200, 6 plans, device limits `free:0, plus:1, pro:1, premium:2, unlimited:5, one:10`.
- `GET /admin/overview` without token → 401.
- `GET /service/generation-credential/status` without credential → 401.
- Claim preflight with allowed origin → 204 with exact allow-origin; denied origin → no allow-origin; admin preflight → no CORS headers.
- `PK_GENERATION_PEPPER` set (value not shown). `PRODUCTION_GENERATION_KEY` not created yet.

## Production verification checklist (remaining)

1. Review migration and rollback impact; apply to isolated environment; run
   DB-01 through DB-07 and HTTP-01 through HTTP-03 with fictitious accounts.
2. Deploy `pk-api` with `verify_jwt: false` after handler-level auth checks pass.
3. Verify production `/health`, `/plans`, denied non-admin admin calls, denied
   cross-origin calls, and allowed exact-origin claim preflight.
4. Create `PRODUCTION_GENERATION_KEY` from Management as owner with fresh step-up;
   confirm secret is shown once; verify `/service/generation-credential/status`.
5. Rotate and revoke in isolated test environment; confirm old version rejected
   and existing activation keys unaffected.
6. Keep `com.Listenify.PaidPlans.isEnabled` off until release approval.
