# Activation keys

## Format

Default format: `LSTN[-PLAN]-XXXX-XXXX-XXXX-XXXX` using uppercase letters and
digits from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789`. The plan token in the key is
cosmetic; the server uses the stored `plan_id` in `pk_private.pk_license_keys`.

Admins can choose prefix, segment length, segment count, character set, batch
quantity, plan, duration (or lifetime), redemption limit, assigned account and
optional expiration (`redeem_by`). Entropy must be between 80 and 160 bits.

## Storage and verification

- Keys are normalized (uppercase, canonical dashes, no whitespace).
- The server computes HMAC-SHA256 over the normalized key without separators,
  using `PK_KEY_PEPPER`, and looks up only the digest.
- Plaintext keys are never stored. A masked reference (`LSTN-PLUS-••••-MNOP`) is
  kept for display.
- The native app sends the key over HTTPS to `pk-redeem-key` with an Auth0 ID
  token and idempotency key.

## Redemption

`pk_redeem-key` calls the atomic `pk_redeem_key` RPC. It rejects invalid,
revoked, disabled, expired or fully redeemed keys, account-restricted keys and
conflicting memberships. A successful redemption activates an entitlement with
source `license`, records the redemption and membership event, broadcasts an
entitlement change and returns the fresh entitlement state.

## Lifecycle

- **Generate** (`pk-generate-keys`): requires admin or owner role. Plaintext
  keys are returned once in the response.
- **Disable/Enable** (`pk-admin-license-management`): viewer cannot change keys.
- **Revoke** (`pk-revoke-key`): requires admin; revoking a key does not
  automatically revoke existing entitlements unless the admin also revokes the
  related entitlement.
- **Revoke entitlement** (`pk-revoke-entitlement`): separate action with audit.

Patreon memberships never modify activation-key rows. Patreon grants use the
separate `patreon` source.
