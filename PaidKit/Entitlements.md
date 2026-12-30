# Entitlements

## Sources

`pk_private.pk_user_entitlements` supports these sources:

- `license` — activation key redemption
- `admin_grant` — complimentary or corrected grant
- `promotion` — promotional grant
- `migration` — imported legacy grant
- `patreon` — verified Patreon membership

Patreon has a partial unique index: at most one active (`revoked_at is null`)
Patreon entitlement per account. A plan change revokes the old Patreon row and
inserts the new one in one RPC.

## Active membership resolution

`buildEntitlementState` loads entitlements and keeps rows that are not revoked
and either lifetime or not expired. Lifetime wins; otherwise the latest expiry
wins. The winning row's plan and enabled features are returned to the app.

Each account can hold multiple entitlement sources. For example, an activation
key can keep access while a Patreon membership is pending or fails.

## Patreon reconciliation policy

- Verified: `active_patron` plus an entitled tier with an enabled mapping.
  Plan is the enabled mapping with the lowest precedence (ties: plan ID, tier
  ID). The entitlement expires at verification time plus
  `offline_validity_hours` (default 168, range 1–720).
- Non-active, free, declined, cancelled, removed membership or unknown tier:
  revoke only source `patreon`; keep other sources.
- Transient API or network failure: keep the existing Patreon grant until it
  expires; mark the membership `error` (or `reauthorization_required` when the
  OAuth grant is invalid).
- Disconnect: revoke source `patreon` immediately and delete the link, tokens
  and stored membership.

## Offline snapshots

The server signs a canonical snapshot with Ed25519. The app verifies the
signature with its embedded public key before storing it in Keychain. Offline
validity is capped by the entitlement expiry and `offline_validity_hours`.
Immediate remote revocation cannot be guaranteed while a device is offline.

## Feature access

`PKManager.shared.hasAccess(to:)` checks the feature flag, server/cached
entitlement validity and the plan's active feature IDs. Server authorization is
always authoritative; the client feature flag only hides or shows UI.
