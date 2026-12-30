# PaidKit — Listenify Paid Plans

PaidKit is the paid plan and activation key infrastructure for Listenify. It
contains:

- **Backend** (`supabase/`): PostgreSQL schema, atomic redemption RPC and 14
  Supabase Edge Functions (10 activation-key/admin functions plus 4 Patreon
  functions).
- **Native app layer** (`OpenTune/OpenTune/PaidKit/`): SwiftUI views, entitlement
  management, offline snapshot verification, Keychain cache and feature access.
- **Admin Console** (`admin/`): private TypeScript web console, "Listenify Admin —
  Paid Plans".
- **Native Management app** (`Management/`): Swift 6 SwiftUI macOS app (also
  available under **Your Plan → Protection Management** in the iOS app) for the
  versioned Management API covering live **Feature Flags**
  (`global_feature_flags` FeatureFlags.plist), device limits, credential registry,
  idempotency, device registrations/proof challenges/bindings, fulfillments,
  replacement challenges, security events, restrictions, playback sessions, jobs
  and atomic RPCs.
- **Documentation** (this folder).

## Scope

This release implements activation keys, memberships, entitlements, expiration,
revocation, cross-device sync and Patreon membership verification. Patreon
handles Patreon billing and renewals. Listenify does **not** show Patreon prices,
checkout or purchase UI. See [Patreon.md](Patreon.md) and
[FutureSubscriptions.md](FutureSubscriptions.md).

> **Phase 3 campaign verified:** the Patreon migrations
> (`20261230020000_paidkit_patreon.sql`, `20261230030000_paidkit_patreon_plan_seed.sql`,
> `20261230040000_paidkit_patreon_verified_config.sql`,
> `20261230050000_paidkit_plan_descriptions.sql`) and the four Patreon functions
> (`pk-patreon-link`, `pk-patreon-callback`, `pk-patreon-webhook`,
> `pk-admin-patreon`) are deployed to ListenifyPro (`hgsnppteyotryzcslzvt`).
> All four `PATREON_*` secrets are set. Creator-authorized Patreon API v2
> verification confirmed campaign `17414593` (Listenify / `buy_listenify`) and
> all five paid tiers; campaign ID, tier mappings and API-verified metadata are
> stored. Replacement `PATREON_CLIENT_ID` / `PATREON_CLIENT_SECRET` were
> provisioned on 2026-12-30; `PATREON_WEBHOOK_SECRET` is unchanged. Do not reuse
> the earlier exposed credentials. Plan feature mappings and descriptions now follow the approved
> benefits. Patreon portal Send Test returned HTTP 200 for all three membership
> events; the receiver ignored them as unlinked users and created no
> entitlement. Live OAuth, real membership delivery and app-side feature
> enforcement are still unverified. See [Patreon.md](Patreon.md) and
> `PatreonSetup.md` Section 5C.

## Supabase project

- Project name: `ListenifyPro`
- Project reference: `hgsnppteyotryzcslzvt`

Project references are discovered, never assumed from the project name:

```bash
supabase --version
supabase projects list
```

Use the `REFERENCE ID` column for the row whose `NAME` is `ListenifyPro`.

## Feature flag

`com.Listenify.PaidPlans.isEnabled` (bundled in
`OpenTune/CloudShared/FeatureFlagsList.plist`; currently **off** pending
release approval, can be turned on in the Feature Flags inspector or remotely).

When off: Settings hides "Your Plan", activation requests are blocked, and
cached entitlements are preserved without revocation.

> **Versioned API deployed:** `pk-api` version 1 and migration
> `20261230060000_paidkit_api_protection.sql` are live on ListenifyPro since
> 2026-12-30. `PK_GENERATION_PEPPER` is set. `PRODUCTION_GENERATION_KEY` is not
> created yet. See [../API-Docs.md](../API-Docs.md) for the deployed contract.

## Quick start

### 1. Backend

```bash
cd PaidKit
supabase init                      # only if supabase/config.jsonc does not exist
supabase link --project-ref <PROJECT_REF>
supabase secrets set --env-file .env   # fill .env from .env.example first
supabase db push --remote
for fn in pk-get-plans pk-get-entitlements pk-redeem-key pk-generate-keys \
  pk-revoke-key pk-revoke-entitlement pk-admin-manage-plans \
  pk-admin-manage-features pk-admin-license-management pk-admin-audit \
  pk-patreon-link pk-patreon-callback pk-patreon-webhook pk-admin-patreon \
  pk-api; do
  supabase functions deploy "$fn" --no-verify-jwt
done
```

Patreon also needs its four secrets from `.env.example` and the Patreon app
settings described in [Patreon.md](Patreon.md).

> The Edge Functions call the `pk_private` schema through PostgREST as the
> service role. The schema is listed in API exposed schemas, but `anon` and
> `authenticated` have no schema or table grants and RLS stays enabled.

`--no-verify-jwt` is required because `pk-redeem-key` and
`pk-get-entitlements` verify **Auth0** user tokens themselves, while admin
functions verify **Supabase Auth** tokens plus `pk_private.pk_admin_roles`.

### 2. Admin Console

```bash
cd PaidKit/admin
cp .env.example .env.local   # fill with Supabase URL + publishable/anon key
npm install
npm run dev                  # http://127.0.0.1:5173
```

Create the first administrator by adding an Auth0-free Supabase Auth user and a
row in `pk_private.pk_admin_roles`. See [AdminConsole.md](AdminConsole.md).

### 2b. Native Swift Management app

```bash
cd PaidKit/Management
swift build
swift run ListenifyManagement
```

The macOS SwiftUI app signs in with a Supabase Auth administrator account and
stores only that session in the system Keychain. It talks to `/pk-api/v1/admin`
with native `URLSession`. It never stores a service-role key or a production
generation secret. Owner credential actions ask for the administrator password
again for the step-up token and show a new secret once. **Feature Flags** loads
`FeatureFlags.plist` from `pk_private.pk_configuration` key
`global_feature_flags` and lets admins edit every flag and configuration entry;
apps poll `GET /feature-flags` in `pk-api` instead of GitHub.

Before launch, create the administrator in Supabase Auth and add its role row:

```sql
insert into pk_private.pk_admin_roles (user_id, role)
select id, 'owner' from auth.users where email = 'admin@example.com'
on conflict (user_id) do update set role = excluded.role;
```

### 3. Native app

Build the `OpenTune` scheme as usual. The feature flag is on by default.
Open **Settings → Your Plan** to view plans, activate a key or manage the
membership. Protection Management (including **Feature Flags**) is at the bottom
of that screen. Apps poll `/feature-flags`, which reads the live plist from
`pk_private.pk_configuration` key `global_feature_flags`.

## Generate a test key and redeem it

1. Sign in to the Admin Console as an administrator.
2. Open **Generate Keys**, choose a plan (for example `plus`), quantity `1`, and
   click **Generate Keys**.
3. Copy the plaintext key immediately — it is shown once.
4. Run Listenify on a device, sign in with a Listenify account, open
   **Settings → Your Plan → Activate a Plan**, paste the key and tap
   **Activate Plan**.
5. The success screen shows the plan returned by the server, including dates,
   capabilities and masked key reference.

## Documentation index

| File | Contents |
|---|---|
| [Architecture.md](Architecture.md) | Swift modules, responsibilities and data flow |
| [Database.md](Database.md) | Tables, RLS, RPC and migration conventions |
| [Security.md](Security.md) | Threat model, secrets, redaction, audit |
| [ActivationKeys.md](ActivationKeys.md) | Key format, entropy, digest, generation, lifecycle |
| [Entitlements.md](Entitlements.md) | Membership policy, offline snapshots, verification |
| [FeatureIntegration.md](FeatureIntegration.md) | `PKManager.hasAccess(to:)` and adding features |
| [AdminConsole.md](AdminConsole.md) | Console setup, admin bootstrap, day-to-day operations |
| [Patreon.md](Patreon.md) | Patreon OAuth, webhooks, tier mapping, limits and blocked checks |
| [FutureSubscriptions.md](FutureSubscriptions.md) | Payment provider boundary and exclusions |
| [../API-Docs.md](../API-Docs.md) | Versioned `pk-api/v1` contract, Website API vs Management App API, API key management |
| [../openapi.yaml](../openapi.yaml) | OpenAPI 3.1 specification for `pk-api/v1` |
| [../SecurityAudit.md](../SecurityAudit.md) | Source security audit and open findings |
| [../SecurityTests.md](../SecurityTests.md) | Test evidence and blocked verification matrix |

## Verification commands

```bash
# Edge function pure-logic tests (sanitized fixtures)
cd PaidKit/supabase/functions && \
  deno test --allow-env tests/paidkit_test.ts tests/patreon_test.ts tests/api_test.ts

# Admin Console typecheck + production build
cd PaidKit/admin && npm run build

# Native app (simulator, no signing)
cd OpenTune && xcodegen generate && \
  xcodebuild -project OpenTune.xcodeproj -scheme OpenTune \
    -destination 'generic/platform=iOS Simulator' build \
    CODE_SIGNING_ALLOWED=NO ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO
```

See [Security.md](Security.md) for the security checklist and the manual
integration test procedure.
