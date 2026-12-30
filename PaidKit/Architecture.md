# PaidKit Architecture

## Layers

```
SwiftUI Views (PK*View.swift)
        |
   PKManager  (@MainActor @Observable, singleton PKManager.shared)
   |-- PKAccountResolver      Auth0 subject (permanent account ID) + fresh ID token
   |-- PKPlanRepository / PKPlanManager / PKPlanCatalog
   |-- PKEntitlementManager   resolution of server state and offline snapshots
   |     |-- PKEntitlementResolver / PKEntitlementValidator
   |     |-- PKOfflineManager (Ed25519 verification)
   |-- PKActivationManager    validation, idempotency, single in-flight redemption
   |-- PKSyncManager          Realtime broadcast subscription + reconnect
   |-- PKExpirationManager    local expiry schedule
   |-- PKRevocationManager    revoked entitlement tracking
   |-- PKFeatureAccessManager hasAccess(to:)
   |-- PKCacheManager / PKKeychainManager
   `-- PKBackendClient        HTTPS to Supabase Edge Functions (anon key + Auth0 JWT)
```

All files live in `OpenTune/OpenTune/PaidKit/`, compiled directly into the iOS
app target (no separate Swift package). Every new file, type, manager, model,
service, protocol and UI component uses the `PK` prefix. The system name is
`PaidKit`.

## Responsibilities

| Component | Responsibility |
|---|---|
| `PKManager` | Observable membership state, orchestration, `redeem`, `refreshEntitlements`, `hasAccess`, lifecycle hooks |
| `PKConfiguration` | Supabase URL + publishable (anon) key, trusted snapshot public key; reads Info.plist with safe fallback |
| `PKConstants` | Feature flag identifier, function names, Keychain service, keychain keys |
| `PKError` / `PKActivationError` | Structured errors mapped from HTTP and backend codes |
| `PKLogger` | `os.Logger` with fixed vocabulary; never logs keys or tokens |
| `PKBackendClient` | Actor; sends apikey + optional Bearer token; maps status codes to `PKError` |
| `PKAccountResolver` | Reads the immutable Auth0 `sub` and obtains a fresh ID token through `OpenAuthManager.freshIDToken()` |
| `PKPlan` / `PKPlanCatalog` / `PKPlanDuration` / `PKPlanStatus` | Plan model, catalog helpers, duration, membership status |
| `PKPlanRepository` | Fetch + Keychain cache for public plans |
| `PKPlanManager` | Active catalog, paid plan ordering, lookup |
| `PKActivationValidator` | Normalizes case/whitespace/dashes; rejects malformed input before network |
| `PKActivationRequest` / `PKActivationResponse` / `PKActivationState` | Request with idempotency key, server response, UI state |
| `PKActivationManager` | One activation at a time; maps errors; never logs plaintext keys |
| `PKEntitlement` / `PKEntitlementStateResponse` / `PKCurrentMembership` | Server models, additive decoding |
| `PKEntitlementManager` | Applies verified snapshots to Keychain, resolves offline membership |
| `PKEntitlementResolver` | Pure resolution of state/offline payload into plan, features, status |
| `PKEntitlementValidator` | Account ownership and active-state checks |
| `PKFeature` | Dynamic feature identifier plus registered future paid features |
| `PKFeatureAccessManager` | Combines global feature flags, entitlement, expiry and revocation |
| `PKSyncManager` | Supabase Realtime broadcast (`entitlement_changed`) with reconnect and heartbeat |
| `PKCacheManager` | Keychain cache for catalog and per-account state/snapshot |
| `PKKeychainManager` | `WhenUnlockedThisDeviceOnly`, non-synchronizable Keychain access |
| `PKOfflineManager` | Verifies Ed25519 snapshot signature, account, expiry and offline window |
| `PKExpirationManager` | Schedules local transitions when a membership expires |
| `PKRevocationManager` | Tracks revoked entitlements; prevents access after refresh |

## Lifecycle

- **Launch**: `OpenTuneApp` configures `PKManager.shared` with `authManager`
  providers and calls `start()`. `start()` is cheap: it reads the cached catalog,
  observes feature flag changes, and refreshes only if the feature flag is on and
  an account is signed in.
- **Sign-in / account switch**: `.onChange(of: authManager.currentUser?.id)` calls
  `accountDidChange(accountID:)`. The previous account's Keychain cache is cleared.
  The new account's verified offline snapshot is applied first, then a server
  refresh runs.
- **Foreground**: `PKManager.handleForeground()` refreshes after the 15-second
  debounce and checks whether the account changed.
- **Realtime**: `PKSyncManager` joins topic `realtime:pk-entitlements` and listens
  for `entitlement_changed`. Edge functions broadcast after redemption and
  revocation (best-effort). Foreground and manual refresh work without Realtime.
- **Sign-out**: `handleSignOut()` clears memory state and the account's Keychain
  entries. It never calls a revocation endpoint.
- **Feature flag off**: network and Realtime stop. Cached entitlements and UI
  state are preserved. `redeem` returns `.paidPlansUnavailable`.

## Naming rule

All new Swift files, types, managers, models, services, protocols and UI
components tied to paid plans use `PK` and live in this folder. Do not add a
separate Swift package for PaidKit.
