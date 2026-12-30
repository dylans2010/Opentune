# Listenify — Patreon Setup and Integration Handoff

## 1. Verified configuration

**Dashboard inspection:** December 29, 2026. The five paid tiers were created and saved successfully and rechecked in the authenticated Listenify creator dashboard. Each showed the agreed USD monthly amount, the approved description and zero members at the time of inspection. No creator-page publication action, backend changes, live purchase, or webhook registration was performed.

| Setting | Value | Verification |
|---|---|---|
| Creator name | Listenify | Creator dashboard |
| Creator handle | `buy_listenify` | Creator dashboard URL |
| Creator page | https://www.patreon.com/c/buy_listenify | Observed link |
| Membership dashboard | https://www.patreon.com/c/buy_listenify/membership | Observed dashboard |
| Membership preview | https://www.patreon.com/17414593/join | Observed Preview link |
| Campaign ID candidate | `17414593` | Numeric identifier in preview URL; API campaign ID not independently verified |
| Currency | USD | Saved tier editor/dashboard |
| Supabase project name | `ListenifyPro` | Developer-specified; project reference must be resolved |
| PaidKit feature flag | `com.Listenify.PaidPlans.isEnabled` | Developer-specified |
| Administrative application | Management (native macOS) | Developer-specified |

**Important:** Verify the campaign ID through an authorized documented API v2 identity response with its campaign relationship before enabling membership authorization. A creator's join URL is not itself proof of the API resource type. Do not assume this campaign ID or substitute a user ID. No developer credentials were retrieved or created. The developer portal's webhook page displayed no registered webhooks.

## 2. Exact tier mapping

The paid tier IDs below are taken from the actual Edit links in the saved membership dashboard. Keep them as strings, not inferred numeric sequences. In particular, Listenify One is **30437459**.

| Listenify plan | Internal ID | Patreon tier ID | Verified monthly USD | Annual target USD | Edit link |
|---|---|---|---:|---:|---|
| Listenify Free | `free` | None | Free | Free | Internal only |
| Listenify Plus | `plus` | `30437450` | $1.99 | $19.10 | https://www.patreon.com/membership/30437450 |
| Listenify Pro | `pro` | `30437452` | $3.99 | $38.30 | https://www.patreon.com/membership/30437452 |
| Listenify Premium | `premium` | `30437456` | $5.99 | $57.50 | https://www.patreon.com/membership/30437456 |
| Listenify Unlimited | `unlimited` | `30437458` | $8.99 | $86.30 | https://www.patreon.com/membership/30437458 |
| Listenify One | `one` | `30437459` | $11.99 | $115.10 | https://www.patreon.com/membership/30437459 |

Annual prices are proposed targets calculated from a 20% annual discount, not saved Patreon prices. Verify eligibility and actual final checkout pricing; do not advertise annual purchase availability yet. Patreon showed a $3 iOS purchase preview for the $1.99 Plus tier; other iOS amounts were not verified. Approved monthly prices are base USD web/Android prices, not a guarantee of all storefront charges, taxes, conversions or fees.

### Machine-readable mapping seed (non-secret)

```json
{
  "provider": "patreon",
  "creatorHandle": "buy_listenify",
  "creatorUrl": "https://www.patreon.com/c/buy_listenify",
  "membershipPreviewUrl": "https://www.patreon.com/17414593/join",
  "campaignIdCandidate": "17414593",
  "campaignIdApiVerified": false,
  "currency": "USD",
  "annualPricingVerified": false,
  "plans": [
    {"planId":"free","tierId":null,"monthlyCents":0,"annualTargetCents":0},
    {"planId":"plus","tierId":"30437450","monthlyCents":199,"annualTargetCents":1910},
    {"planId":"pro","tierId":"30437452","monthlyCents":399,"annualTargetCents":3830},
    {"planId":"premium","tierId":"30437456","monthlyCents":599,"annualTargetCents":5750},
    {"planId":"unlimited","tierId":"30437458","monthlyCents":899,"annualTargetCents":8630},
    {"planId":"one","tierId":"30437459","monthlyCents":1199,"annualTargetCents":11510}
  ]
}
```

Adapt this seed to the existing schema; do not overwrite existing records or use it as proof of an individual entitlement.

## 3. Features and approved descriptions

The following paid tier descriptions and benefits were saved on Patreon. These are the agreed offerings, not a verification of implementation status in the Listenify codebase. Audit the actual feature registry before launch. Use explicit backend feature mappings instead of automatically inheriting capabilities from plan names.

| Plan | Brief description | Features / benefits |
|---|---|---|
| Free | The essential Listenify experience. | Standard playback, playlists, library, lyrics, discovery, basic customization and standard device support as already implemented. No paid Patreon tier. |
| Plus | Enjoy ad-free listening and additional personalization options. | Ad-free listening; additional themes; additional app icons. |
| Pro | Unlock advanced customization and intelligent music discovery. | All Plus benefits; Advanced StyleKit; premium player transitions; advanced Smart Shuffle; advanced Song to Note; advanced player layouts. |
| Premium | Experience enhanced audio, intelligent listening and personalization. | All Pro benefits; advanced AX DJ; advanced Sing; advanced Audio Experience; advanced Rewind statistics; advanced personalization. |
| Unlimited | Unlock extended cloud capabilities and advanced listening experiences. | All Premium benefits; extended cloud storage; advanced cloud backups; advanced device synchronization. |
| One | Experience the most complete Listenify membership. | All Unlimited benefits; exclusive themes and app icons; exclusive player transitions; early access to eligible features; priority support. |

Every paid description also contains the following activation guidance: Access is activated in Listenify by redeeming your activation key with your Listenify account.

## 4. Integration boundaries

- Patreon remains the membership purchase destination. Preserve the existing activation key purchasing and distribution workflow. Do not implement a new checkout or assume a membership purchase automatically delivers a code.
- PaidKit handles account-required key redemption and entitlement access using the existing server-authoritative mechanism. Any existing account-linking or membership verification feature remains separate from key activation; do not redesign it.
- Management is the native SwiftUI administrative frontend for existing code generation, revocation, plan management, and Patreon integration controls. Inspect the existing TypeScript console as the functional source. Management agents must treat OpenTune as strictly read-only and write exclusively within Management. Backend changes require separate approval.
- Supabase ListenifyPro remains the authoritative backend. Do not create a duplicate project, schema, or entitlement system.
- Preserve independently granted entitlements, existing authentication, permanent account IDs, feature flag behavior, and cross-device synchronization.
- No payment handling or privileged secrets belong in PaidKit or Management.

## 5. Phase 1 — Database and backend setup first

**This is the current task for the developer's authorized backend coding agent.** Work on the existing ListenifyPro Supabase project and authorized OpenTune backend source only. The document author will not access or modify Supabase. Complete the database and endpoint implementation before any Patreon registration, then update the handoff form in Section 5C of this very file and return it to Dylan. Do not create a separate handoff document.

### Database and security requirements

1. Read the existing AGENTS.md, PaidKit implementation, TypeScript administration contracts, migrations, Edge Functions and Supabase configuration. Resolve the real project reference for ListenifyPro; verify the linked target before writing. Never create a duplicate project or entitlement system.
2. Audit, reuse and extend existing tables and migrations as needed for the plan catalog, activation keys, authenticated key redemption, account entitlements, Patreon tier mappings, membership associations and lifecycle state, webhook event deduplication, integration configuration and administrative audit records. Preserve current schema and data where possible. Seed or reconcile the plan identifiers, verified monthly prices and tier IDs from Section 2 without overwriting independently granted access. Leave campaign and API verification pending.
3. Enforce row-level security, server-side administrative authorization and account ownership. Keep privileged operations and credentials server-only. Ensure redemption is atomic, concurrency-safe and resistant to guessing and replay; retain existing secure key storage, expiration and revocation policies. Never allow clients to grant themselves entitlements.
4. Implement or reuse documented Patreon API v2 integration boundaries. Keep Patreon the sole purchase destination and preserve existing key distribution and redemption. Do not create a checkout or assume Patreon automatically delivers keys.
5. Implement or reuse the OAuth callback and webhook receiver described below. Deploy only to the verified, authorized project/environment. Validate callback state, one-time use, exact redirect binding and safe account association. Verify webhook signatures on the original raw payload using the documented algorithm and constant-time comparison; handle duplicate events, retries and membership lifecycle updates safely. Reject unauthorized or unconfigured requests without granting access or leaking information.
6. Test migrations, RLS, authorization, redemption concurrency and independent grants, callback state handling, invalid/missing webhook signatures, event replay and disabled integration behavior. Use fixtures or an approved test environment; report any tests that require real credentials and remain blocked.
7. Update applicable backend/OpenTune AGENTS.md with non-secret configuration references and tests, only within the authorized workspace. The Management-only agent must still treat OpenTune as read-only.

Do not register a Patreon OAuth client or webhook in Phase 1. Do not create or edit tiers, change prices, publish the creator page, charge users or modify real memberships. Do not insert dummy credentials into Supabase or enable Patreon-dependent entitlements before verification. If deployment or access is blocked, report the actual blocker rather than inventing URLs or completion status.

### Proposed endpoint names

Use existing compatible functions if present; otherwise the proposed endpoint names are:

| Purpose | Placeholder URI |
|---|---|
| OAuth callback | `https://<PROJECT_REF>.supabase.co/functions/v1/pk-patreon-auth-callback` |
| Webhook receiver | `https://<PROJECT_REF>.supabase.co/functions/v1/pk-patreon-webhook` |

Resolve the actual API base URL, project reference and function names from the authorized environment. Replace these placeholders and populate Section 5C with the exact deployed HTTPS URLs. Both endpoints must be ready to receive the intended Patreon requests without relying on a Listenify user JWT at the provider-facing boundary; scope public access narrowly and enforce OAuth state or webhook signature checks in the receiver itself. Do not weaken authentication on other functions. Missing credentials must result in safe rejection, not successful activation.

### Supabase CLI workflow

On the developer's Mac, discover the installed CLI syntax and target:

```bash
supabase --version
supabase projects list
supabase secrets set --help
supabase secrets list --help
```

Confirm the right project reference and authorization before migrations or deployment. Use the existing migration/deployment workflow and report the commands actually used, without credentials.

## 5A. Phase 2 — Patreon registration (after Phase 1 handoff)

Dylan will send the completed copy of this document back to the Patreon-side assistant. That assistant will handle Patreon-side registration using the actual deployed URLs, subject to authorization and any required manual steps. The backend coding agent must not register anything on Patreon during Phase 1.

### Verified developer portal observations

The authenticated Listenify Patreon creator account was inspected. At that time the Clients & API Keys page displayed a Create Client button with no existing OAuth clients listed. The My Webhooks page displayed no registered webhooks. The Create Client dialog was inspected without submission. Patreon requires an actual redirect URI before client creation. No OAuth credentials or webhook signing secret have been issued for this integration. Recheck the portal for duplicates before registration.

### OAuth client registration fields

Portal: https://www.patreon.com/portal/registration/register-clients

| Field | Required? | Intended value or action |
|---|---|---|
| App Name | Yes | Listenify (proposed; reuse an appropriate existing client if found) |
| Description | Yes | Connect Listenify membership access to Patreon and verify eligible membership benefits. |
| App Category | Yes | Member Benefits |
| Author or Company Name | No | Developer-approved name, if desired |
| Company Domain | No | Actual verified domain, if available |
| Icon URL | No | Actual valid square app icon URL, if available |
| Privacy Policy URL | No in observed form | Verified published policy, if available; review requirements before launch |
| Terms of Service URL | No in observed form | Verified published terms, if available |
| Redirect URIs | Yes | Exact deployed HTTPS OAuth callback from Section 5C |
| Client API Version | Fixed | 2 |

The proposed settings above have not been submitted. Use only necessary documented user OAuth scopes. The existing initial scope proposal is `identity identity.memberships`; filter to Listenify's campaign and discard unrelated membership data. Do not request email, postal addresses or campaign-wide member access for ordinary user authorization. Confirm the actual required scopes in Phase 1 and report them for registration.

Webhook portal: https://www.patreon.com/portal/registration/register-webhooks

Register the exact deployed webhook receiver URL after it is ready. Use only the minimum supported membership-related triggers needed by the implemented workflow; the backend agent must report their exact documented names in Section 5C. Creator-side permissions may differ from ordinary user OAuth scopes. Do not expand access without a documented reason and approval. Do not publish the creator page or change memberships or billing settings.

## 5B. Phase 3 — Secure credential provisioning and final integration

Only the following four Patreon environment variables are designated for the initial design:

```dotenv
PATREON_CLIENT_ID=<PATREON_OAUTH_CLIENT_ID>
PATREON_CLIENT_SECRET=<PATREON_OAUTH_CLIENT_SECRET>
PATREON_REDIRECT_URI=https://<PROJECT_REF>.supabase.co/functions/v1/pk-patreon-auth-callback
PATREON_WEBHOOK_SECRET=<PATREON_WEBHOOK_SIGNING_SECRET>
```

| Secret name | Origin | Storage |
|---|---|---|
| `PATREON_CLIENT_ID` | Registered OAuth client | ListenifyPro Edge Function Secrets |
| `PATREON_CLIENT_SECRET` | Registered OAuth client | ListenifyPro Edge Function Secrets |
| `PATREON_REDIRECT_URI` | Exact verified callback registered with Patreon | ListenifyPro Edge Function Secrets |
| `PATREON_WEBHOOK_SECRET` | Registered Patreon webhook signing secret | ListenifyPro Edge Function Secrets |

Once registration is complete and the developer has securely supplied the values, the authorized backend agent must provision all four variables directly in ListenifyPro Edge Function Secrets. Never insert real secrets into this Markdown file, AGENTS.md, source code, native apps, Info.plist, browser JavaScript, logs, screenshots, public repositories or chat. Keep only placeholders, non-secret URLs and configured/unconfigured status in documentation. Do not add persistent creator tokens, a separate webhook URL secret or additional privileged scopes without a documented essential reason and explicit approval.

Use the Supabase dashboard or the supported CLI with an ignored private local environment file, only after credentials are available:

```bash
supabase secrets set --env-file /path/to/private/patreon.env
supabase secrets list
```

Verify only configured names/status, not secret contents. Avoid exposing values in shell history or command arguments. Verify the linked target before writing, and use the installed CLI help if syntax varies.

Confirm the campaign ID through the documented API v2 creator-authorized identity request with its campaign relationship (for example, `GET /api/oauth2/v2/identity?include=campaign`). An existing creator token may alternatively be used for a one-time authorized campaign lookup if available. Independently verify the exact tier mappings. The candidate `17414593` is not yet a verified API campaign resource ID. Keep the campaign ID, public creator URL and explicit tier mapping in existing Supabase administrative configuration, not in additional required environment variables. If API verification is blocked, leave authorization disabled and report the reason.

Complete end-to-end verification of membership state and key redemption with authorized test accounts. Follow Sections 6 and 7 for later PaidKit and Management integration. Do not publish the creator page or change real user memberships without separate approval.

## 5C. Phase 1 return form — backend agent must complete this section

**Return this updated PatreonSetup.md to Dylan after completing Phase 1.** Replace pending fields with actual verified values or explicit blockers. Do not include secrets, passwords, tokens, activation keys or private customer data. Do not start Phase 2 yourself.

### Project and deployed endpoints

| Required field | Agent response |
|---|---|
| Supabase project name | ListenifyPro (verified with `supabase projects list`; linked project name `ListenifyPro`) |
| Actual project reference | `hgsnppteyotryzcslzvt` |
| Actual project API base URL | `https://hgsnppteyotryzcslzvt.supabase.co` |
| Environment and deployment target | Production, linked project ListenifyPro (East US / North Virginia) |
| Exact deployed OAuth callback / redirect URI | `https://hgsnppteyotryzcslzvt.supabase.co/functions/v1/pk-patreon-callback` |
| Exact deployed webhook receiver URL | `https://hgsnppteyotryzcslzvt.supabase.co/functions/v1/pk-patreon-webhook` |
| OAuth callback readiness and missing-credential behavior | Deployed and ACTIVE (`verify_jwt: false`). No `PATREON_CLIENT_ID`/`PATREON_CLIENT_SECRET`/`PATREON_REDIRECT_URI` are set. Without state it redirects to `listenify://patreon/complete?status=error&reason=missing_state`; a fake or expired state redirects with `invalid_state`/`state_expired`; no account is linked. State is 32 random bytes, stored only as SHA-256 hash, bound to the signed-in Listenify account, single-use and expires after 10 minutes. A missing secret/config causes a safe error redirect with no token in the URL. |
| Webhook receiver readiness and missing-credential behavior | Deployed and ACTIVE (`verify_jwt: false`). `PATREON_WEBHOOK_SECRET` is not set. Requests return HTTP 503 `BACKEND_UNAVAILABLE` and insert no event row. With the secret set, the receiver verifies `X-Patreon-Signature` with HMAC-MD5 over the exact raw body (constant-time compare, 512 KB limit) before parsing, deduplicates events, and re-fetches membership from the Patreon API. |

Implementation note: the existing compatible function `pk-patreon-callback` was used instead of renaming to the proposed `pk-patreon-auth-callback`. Both provider-facing endpoints have `verify_jwt: false`; user/admin functions keep their own Auth0, Supabase admin-role, or state/signature checks.

### Information needed for Patreon registration

| Required field | Agent response |
|---|---|
| App name | Listenify (confirm) |
| App description | Connect Listenify membership access to Patreon and verify eligible membership benefits. (confirm) |
| App category | Member Benefits (confirm) |
| OAuth API version | 2 |
| Exact required documented OAuth scopes and justification | `identity` — read the linked Patreon user's own ID to bind one Patreon user to one Listenify account. `identity.memberships` — read that linked user's membership records for the configured campaign, including `patron_status` and `currently_entitled_tiers`, to evaluate eligible tiers. The backend filters memberships to the configured campaign and discards unrelated campaigns. No email, postal address, or campaign-wide member access is requested. |
| Exact required documented webhook trigger names and justification | `members:pledge:create` (membership created), `members:pledge:update` (membership status/tier/plan change), `members:pledge:delete` (membership removed). All three trigger a fresh API membership fetch; the payload never grants access by itself. Other event types are acknowledged and ignored. |
| Privacy policy URL (if available) | Pending — no verified published policy URL was supplied or found. |
| Terms of service URL (if available) | Pending — no verified published terms URL was supplied or found. |
| Other necessary registration or permission requirements | Register redirect URI exactly as above. Recheck the Clients & API Keys and My Webhooks pages for duplicates before creating anything (none were registered when inspected December 29, 2026). Campaign ID candidate `17414593` is not yet API-verified; no creator OAuth token is available for the `GET /api/oauth2/v2/identity?include=campaign` check. Keep the creator page unpublished and do not change tiers, prices, memberships, or billing settings. |

### Secret readiness (status only)

| Required secret | Configured / pending / blocked |
|---|---|
| `PATREON_CLIENT_ID` | Pending Patreon registration |
| `PATREON_CLIENT_SECRET` | Pending Patreon registration |
| `PATREON_REDIRECT_URI` | Pending Phase 3 provisioning; value to set is the exact deployed callback above |
| `PATREON_WEBHOOK_SECRET` | Pending Patreon registration |

`supabase secrets list` shows no `PATREON_*` names. Existing secrets remain `AUTH0_ISSUER`, `AUTH0_AUDIENCE`, `PK_KEY_PEPPER`, `PK_SIGNING_PRIVATE_KEY` plus platform-provided Supabase secrets.

### Implementation and verification report

- Existing or new migration filenames and applied migration status: Previously applied `20261230000000_paidkit_schema.sql` and `20261230010000_paidkit_stripe.sql` were left unchanged. Newly applied to ListenifyPro on 2026-12-30: `20261230020000_paidkit_patreon.sql` and `20261230030000_paidkit_patreon_plan_seed.sql`. Verified in `supabase_migrations.schema_migrations`.
- Database tables/operations reused or changed: Extended existing `pk_user_entitlements` source check with `patreon` and added a partial unique index for one active Patreon grant per account. Added `pk_patreon_links`, `pk_patreon_tokens`, `pk_patreon_oauth_states`, `pk_patreon_tier_mappings`, `pk_patreon_memberships`, `pk_patreon_webhook_events`, and RPCs `pk_apply_patreon_entitlement` / `pk_revoke_patreon_entitlement`. Existing `pk_configuration` key `patreon_config` now has `campaign_id: ""` and `creator_url: "https://www.patreon.com/c/buy_listenify"`. All private tables have RLS enabled and no anon/authenticated grants. `pk_private` was added to the project API exposed schemas so Edge Functions can call it as service_role; anon/authenticated still have no schema or table privileges.
- Edge Function names and deployment status: `pk-patreon-link`, `pk-patreon-callback`, `pk-patreon-webhook`, `pk-admin-patreon` are all ACTIVE (version 1, deployed 2026-12-30 04:09 UTC) with `verify_jwt: false`. The previous 10 PaidKit functions remain ACTIVE and were not redeployed.
- Plan seed and tier mapping status: Plan metadata was seeded additively for all six existing plans (existing IDs, feature mappings and entitlements untouched): free `0`/no tier; plus `199` cents/tier `30437450`; pro `399`/`30437452`; premium `599`/`30437456`; unlimited `899`/`30437458`; one `1199`/`30437459`. Annual target cents (`1910`, `3830`, `5750`, `8630`, `11510`) are stored with `annual_pricing_verified: false`. Tier IDs are stored with `campaign_id_api_verified: false`. `pk_patreon_tier_mappings` is intentionally empty until the campaign is API-verified; Patreon authorization is disabled. Audit note: existing plan descriptions and feature mappings do not fully match the approved Patreon benefit text (for example, Plus currently maps `rewind`, `smart_shuffle`, `song_to_note`; Pro currently includes `sing`; approved benefits mention ad-free, themes, icons, cloud storage/backups/device sync and priority support that have no backend feature IDs yet). This needs a developer decision before launch.
- API campaign verification status: Pending / blocked. Candidate `17414593` is not stored as `campaign_id` and is not marked verified. Verification requires a creator-authorized API v2 identity/campaign request (`GET /api/oauth2/v2/identity?include=campaign`) or an approved creator token, neither of which is available in Phase 1.
- RLS, account redemption, administrative authorization and key/entitlement security checks: All 6 new tables have RLS true and no SELECT for anon/authenticated. REST check with anon key on `Accept-Profile: pk_private` returns 401 `permission denied for schema pk_private`; anon can read public plans and cannot update them (401 permission denied). Rolled-back DB test: Patreon apply returned `activated`, same plan `renewed`, plan change `changed`; exactly one active Patreon row; an independent `admin_grant` stayed active; revoking Patreon left the admin grant active. Key test: same idempotency key returned `idempotent: true`; a second distinct redemption of a single-use key raised `KEY_ALREADY_REDEEMED`; a 4-worker concurrent test produced 1 success and 3 `KEY_ALREADY_REDEEMED`. All test rows (keys, redemptions, entitlements, events) were deleted and verified zero; no test entitlements or keys remain. Endpoint auth checks: `pk-patreon-link` without or with an invalid bearer returns 401; `pk-admin-patreon` without admin session returns 401.
- Callback and webhook security tests, results and deferred credential-dependent tests: Fixture tests pass 21/21 (`paidkit_test.ts` 6/6, `patreon_test.ts` 15/15), covering MD5/HMAC-MD5 known vectors, raw-body signature matching, wrong secret/signature rejection, OAuth state uniqueness/hash, AES-GCM token encryption, config validation, exact scopes, identity parsing and campaign filtering, tier precedence, non-active membership rejection, pagination host restriction and dedupe keys. Deployed safe-rejection checks passed: callback missing state → 302 `missing_state`; fake state → `invalid_state`; webhook without secret → 503 with no event row. Deferred and blocked: real Patreon signature delivery, full OAuth callback with a real code, token refresh, live membership reconcile, and real webhook replay tests all require Patreon registration and credentials.
- AGENTS.md locations updated: Root `AGENTS.md` PaidKit section. Non-secret docs updated: `PaidKit/Patreon.md`, `PaidKit/README.md`.
- Outstanding blockers, required developer approvals or manual actions: Phase 2 Patreon OAuth client and webhook registration using the exact URLs above; Phase 3 secure provisioning of the four secrets and creator-authorized verification of campaign `17414593`; create and enable tier mapping rows only after campaign verification; verify actual annual pricing eligibility and storefront amounts before advertising them; resolve plan description/feature mismatch; supply privacy policy and terms URLs if available; approval before publishing the creator page; live end-to-end tests after credentials exist. Note: the project API exposed-schema list was changed to `public,graphql_public,pk_private` to make service-role PostgREST calls from the Edge Functions work; access stays locked down as verified above.
- Phase 1 readiness for Patreon registration: Ready for Phase 2 registration with the exact callback and webhook URLs above. Patreon membership authorization remains intentionally disabled until campaign verification and credential provisioning complete; no secrets were inserted.

## 6. PaidKit agent checklist (later integration)

- Inspect OpenTune's current implementation, authorization rules and AGENTS.md before making authorized app changes.
- Retain the exact feature flag and PK prefixes.
- Preserve PKActivatePlanView.swift and existing account-required redemption, validation, expiration, revocation and membership management.
- Consume authoritative plan and feature metadata; use stable internal IDs. If membership verification already exists, check the documented API v2 identity/membership response, campaign identity and entitled tier IDs; never unlock solely from a price, redirect, login, screenshot or unverified webhook.
- Preserve all independent grants; remove only the affected source according to the existing backend policy.
- Display verified pricing and membership state; leave annual options unavailable until confirmed. Respect applicable distribution/storefront restrictions for external purchasing links.
- Use secure backend requests and existing signed/bounded offline entitlement policies.
- If already supported, handle webhook replay/deduplication, retries and verified membership reconciliation through existing backend operations. Validate the provider's documented signature on the original request (currently HMAC-MD5 in Patreon API docs), perform constant-time comparison and never trust unverified payloads. Do not invent undocumented endpoints.
- Update OpenTune AGENTS.md only while specifically authorized to work on OpenTune, not during Management-only migration.

## 7. Management agent checklist (later integration)

- OpenTune and its existing TypeScript console are read-only context. Audit all existing administrative screens and API contracts.
- Implement parity in native SwiftUI, including key generation, listing, export where supported, revocation, plan/entitlement management and existing Patreon configuration.
- Use the mapping above as a reference and display actual backend configuration. Unknown or mismatched IDs must be flagged, not silently accepted.
- Use existing backend authentication and administrative authorization. Never retrieve Patreon secrets or privileged Supabase credentials. Show configured/unconfigured status only if an authorized endpoint provides it.
- Do not redevelop billing or activation workflows. Do not implement unsupported direct Patreon tier management; link to official Creator Studio if already authorized by the console behavior.
- Do not write to the OpenTune repository or alter production backend infrastructure in the Management task. Report blocked server-only operations rather than moving secret-handling to Swift.
- Update Management's own AGENTS.md and parity audit with this reference, actual verified contract details and blockers.

## 8. Pre-launch verification

- [x] Five paid membership tiers saved at the agreed monthly USD base prices.
- [x] Exact saved tier IDs and approved descriptions recorded.
- [x] Creator page and preview URL observed.
- [x] Phase 1: complete database migrations, secure endpoints and tests; return the completed Section 5C in this file.
- [x] Phase 2: register Patreon OAuth client and webhook using returned verified URLs. (Verified in Patreon developer portal; all three membership event switches on.)
- [ ] Phase 3: securely configure the four Edge Function Secrets and verify campaign ID and API tier mappings. (Four secrets configured on ListenifyPro on 2026-12-30; campaign ID and tier mappings are still blocked by missing creator-authorized API verification, so authorization remains disabled. Portal Send Test events carried campaign `11410294`, which differs from candidate `17414593`; do not configure until verified.)
- [ ] Confirm verified webhook delivery and membership lifecycle behavior. (Patreon portal Send Test returned HTTP 200 for create/update/delete on 2026-12-30; receiver recorded all three as ignored/unlinked_user with no link, membership or entitlement; identified synthetic rows deleted. Real-member delivery and lifecycle behavior remain unverified.)
- [ ] Test authenticated activation key redemption and independent grants.
- [ ] Verify actual feature availability before offering the described benefits.
- [ ] Verify Management parity and secure administrative operations using fixtures or approved test environment.
- [ ] Verify annual membership eligibility and actual annual offering before enabling annual purchase UI.
- [ ] Obtain separate approval for creator page publication and production deployment.

## 9. Official references

- Observed dashboard: https://www.patreon.com/c/buy_listenify/membership
- Patreon API v2: https://docs.patreon.com/
- Patreon clients: https://www.patreon.com/portal/registration/register-clients
- Patreon webhooks: https://www.patreon.com/portal/registration/register-webhooks
- Patreon annual memberships: https://support.patreon.com/hc/en-us/articles/360041721372
- Supabase Edge Function Secrets: https://supabase.com/docs/guides/functions/secrets
- Supabase CLI: https://supabase.com/docs/reference/cli/introduction
- Supabase RLS: https://supabase.com/docs/guides/database/postgres/row-level-security
- Apple review guidelines: https://developer.apple.com/app-store/review/guidelines/

This handoff records observed dashboard facts and explicitly separates unverified API configuration from completed work. It contains no private credentials.
