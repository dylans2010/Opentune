# Future subscriptions

This release supports activation keys and Patreon membership verification. It
does not include StoreKit, Stripe checkout, direct card payment UI or in-app
purchase flows. A Stripe migration and helper file exist in the repository from
another workstream; they are left untouched and are not part of this Patreon
integration.

## Provider boundary

Payment providers own checkout, billing, invoices, refunds and renewals. PaidKit
owns verified membership state, plan mapping, entitlements, entitlement history
and native/Admin UI.

When adding a provider:

1. Keep provider tokens encrypted server-side.
2. Verify webhooks on the exact raw body with constant-time comparison and
   durable deduplication.
3. Re-fetch provider state before changing an entitlement.
4. Never infer a plan from price, product title or client data.
5. Keep each provider's grants separate from activation keys and admin grants.
6. Add sanitized fixture tests and document anything not tested live.

## Unresolved before publishing prices or purchase UI

- Confirm distribution rules for showing or selling plans outside the store.
- Confirm Patreon creator page link display is approved for the distribution.
- Verify current Patreon pricing and tier IDs from the real campaign; do not
  publish unverified Patreon amounts.
