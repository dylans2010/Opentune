-- PaidKit — Stripe checkout, subscriptions and license-key fulfilment.
-- Additive only: existing license and entitlement rows keep working unchanged.

alter table pk_private.pk_license_keys
    add column if not exists stripe_customer_id text,
    add column if not exists stripe_subscription_id text,
    add column if not exists stripe_checkout_session_id text,
    add column if not exists stripe_payment_intent_id text,
    add column if not exists stripe_price_id text,
    add column if not exists key_ciphertext text;

create unique index if not exists pk_license_keys_stripe_session_idx
    on pk_private.pk_license_keys (stripe_checkout_session_id)
    where stripe_checkout_session_id is not null;
create index if not exists pk_license_keys_stripe_subscription_idx
    on pk_private.pk_license_keys (stripe_subscription_id)
    where stripe_subscription_id is not null;
create index if not exists pk_license_keys_stripe_customer_idx
    on pk_private.pk_license_keys (stripe_customer_id)
    where stripe_customer_id is not null;

-- Stripe webhook events already processed (idempotency).
create table if not exists pk_private.pk_stripe_events (
    id text primary key,
    type text not null,
    stripe_created_at timestamptz,
    processed_at timestamptz not null default now(),
    payload jsonb not null default '{}'::jsonb
);

-- Stripe customers created by Checkout, keyed by email for the billing portal.
create table if not exists pk_private.pk_stripe_customers (
    stripe_customer_id text primary key,
    email text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists pk_stripe_customers_email_idx
    on pk_private.pk_stripe_customers (lower(email));

revoke all on pk_private.pk_stripe_events, pk_private.pk_stripe_customers from public, anon, authenticated;
grant all on pk_private.pk_stripe_events, pk_private.pk_stripe_customers to service_role;

-- ---------------------------------------------------------------------------
-- Subscription renewal: extend unredeemed keys or active entitlements.
-- ---------------------------------------------------------------------------

create or replace function pk_private.pk_apply_stripe_renewal(
    p_subscription_id text,
    p_days integer,
    p_now timestamptz default now()
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    r record;
    v_keys integer := 0;
    v_entitlements integer := 0;
    v_expires timestamptz;
begin
    if p_subscription_id is null or btrim(p_subscription_id) = '' then
        return jsonb_build_object('keys', 0, 'entitlements', 0);
    end if;
    if p_days is null or p_days <= 0 then
        raise exception 'INVALID_RENEWAL_DAYS' using errcode = 'P0001';
    end if;

    -- Keys that were issued but not redeemed yet get extra days.
    update pk_private.pk_license_keys
    set duration_days = coalesce(duration_days, 0) + p_days,
        metadata = metadata || jsonb_build_object('stripe_renewed_at', p_now)
    where stripe_subscription_id = p_subscription_id
      and redemption_count = 0
      and status = 'available'
      and not is_lifetime;
    get diagnostics v_keys = row_count;

    -- Redeemed keys extend the active entitlement for the redeeming account.
    for r in
        select e.id, e.account_id, e.expires_at, e.is_lifetime
        from pk_private.pk_user_entitlements e
        join pk_private.pk_license_keys k on k.id = e.license_key_id
        where k.stripe_subscription_id = p_subscription_id
          and e.revoked_at is null
          and (e.is_lifetime or e.expires_at > p_now)
    loop
        if not r.is_lifetime then
            v_expires := greatest(coalesce(r.expires_at, p_now), p_now) + make_interval(days => p_days);
            update pk_private.pk_user_entitlements
            set expires_at = v_expires,
                metadata = metadata || jsonb_build_object('stripe_renewed_at', p_now)
            where id = r.id;
            insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
            values (
                r.account_id,
                r.id,
                'stripe_renewed',
                jsonb_build_object('subscription_id', p_subscription_id, 'days', p_days, 'expires_at', v_expires),
                'stripe'
            );
            v_entitlements := v_entitlements + 1;
        end if;
    end loop;

    return jsonb_build_object('keys', v_keys, 'entitlements', v_entitlements);
end;
$$;

revoke all on function pk_private.pk_apply_stripe_renewal(text, integer, timestamptz) from public, anon, authenticated;
grant execute on function pk_private.pk_apply_stripe_renewal(text, integer, timestamptz) to service_role;

-- ---------------------------------------------------------------------------
-- Subscription ended: revoke unredeemed keys and active entitlements.
-- ---------------------------------------------------------------------------

create or replace function pk_private.pk_revoke_stripe_subscription(
    p_subscription_id text,
    p_now timestamptz default now()
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    r record;
    v_keys integer := 0;
    v_entitlements integer := 0;
begin
    if p_subscription_id is null or btrim(p_subscription_id) = '' then
        return jsonb_build_object('keys', 0, 'entitlements', 0);
    end if;

    update pk_private.pk_license_keys
    set status = 'revoked',
        revoked_at = p_now,
        revocation_reason = 'stripe_subscription_ended',
        metadata = metadata || jsonb_build_object('stripe_subscription_ended_at', p_now)
    where stripe_subscription_id = p_subscription_id
      and status in ('available', 'redeemed');
    get diagnostics v_keys = row_count;

    for r in
        select e.id, e.account_id
        from pk_private.pk_user_entitlements e
        join pk_private.pk_license_keys k on k.id = e.license_key_id
        where k.stripe_subscription_id = p_subscription_id
          and e.revoked_at is null
          and (e.is_lifetime or e.expires_at > p_now)
    loop
        update pk_private.pk_user_entitlements
        set revoked_at = p_now,
            revocation_reason = 'stripe_subscription_ended'
        where id = r.id;
        insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
        values (
            r.account_id,
            r.id,
            'revoked',
            jsonb_build_object('reason', 'stripe_subscription_ended', 'subscription_id', p_subscription_id),
            'stripe'
        );
        v_entitlements := v_entitlements + 1;
    end loop;

    return jsonb_build_object('keys', v_keys, 'entitlements', v_entitlements);
end;
$$;

revoke all on function pk_private.pk_revoke_stripe_subscription(text, timestamptz) from public, anon, authenticated;
grant execute on function pk_private.pk_revoke_stripe_subscription(text, timestamptz) to service_role;
