# Admin Console

Private TypeScript console in `PaidKit/admin` ("Listenify Admin — Paid Plans").
It uses the Supabase publishable key and a Supabase Auth session. No service
role key or secret is stored in the browser.

## Setup

```bash
cd PaidKit/admin
cp .env.example .env.local
# Set VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY (publishable/anon only)
npm install
npm run dev
```

## First administrator

1. Create a Supabase Auth user for the administrator (email + password).
2. Insert a role row manually, for example in the SQL editor:

```sql
insert into pk_private.pk_admin_roles (user_id, role)
select id, 'owner' from auth.users where email = 'admin@example.com'
on conflict (user_id) do update set role = excluded.role;
```

There is no default password and no self-service admin signup. Roles are
`viewer`, `support`, `admin` and `owner`.

## Pages

- **Dashboard** — key and membership totals, recent redemptions and activity.
- **Plans** — create/edit plans, enable/disable/archive, manage features.
- **Generate Keys** — create activation-key batches (plaintext shown once).
- **Licenses** — list/filter keys, inspect details, disable/enable, notes.
- **Accounts** — search an account, view entitlements, redemptions and events,
  grant or correct entitlements (admin/owner only).
- **Patreon** — Patreon configuration, tier mappings, impact preview and
  durable confirmation, health and webhook status, linked memberships and
  per-account reconcile.
- **Audit** — administrator audit log and membership events.

## Roles

- `viewer`: read-only views, including Patreon overview and preview.
- `support`: also reconcile Patreon memberships and manage some license actions.
- `admin` / `owner`: change Patreon configuration and tier mappings, generate
  and revoke keys, grant and correct entitlements.

Every privileged action writes to `pk_private.pk_admin_audit_logs`.

## Patreon operations

See [Patreon.md](Patreon.md). Never enter secrets in the console. The console
shows only whether each Patreon environment variable is present. Campaign ID,
creator URL and tier mappings are edited on the Patreon tab; saving requires an
impact preview and confirmation and records an audit entry. Existing
entitlements change only when a membership is reconciled by webhook, refresh or
the per-account Reconcile button.
