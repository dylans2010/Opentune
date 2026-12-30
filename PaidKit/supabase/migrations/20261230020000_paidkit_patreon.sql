-- PaidKit — Patreon membership linking, tier mapping and webhook ingestion.
-- Additive only. Patreon handles billing and renewals; this schema stores the
-- verified provider state and maps entitled tiers to internal plans.

create table if not exists pk_private.pk_patreon_links (
    id uuid primary key default gen_random_uuid(),
    account_id text not null unique,
    patreon_user_id text not null unique,
    campaign_id text not null,
    scopes text[] not null default '{}',
    connection_status text not null default 'connected'
        check (connection_status in ('connected', 'reauthorization_required', 'disconnected')),
    linked_at timestamptz not null default now(),
    last_verified_at timestamptz,
    last_verification_status text,
    last_verification_error text,
    updated_at timestamptz not null default now(),
    metadata jsonb not null default '{}'::jsonb
);

create table if not exists pk_private.pk_patreon_tokens (
    link_id uuid primary key references pk_private.pk_patreon_links(id) on delete cascade,
    encrypted_blob text not null,
    token_expires_at timestamptz,
    updated_at timestamptz not null default now()
);

create table if not exists pk_private.pk_patreon_oauth_states (
    state_hash text primary key,
    account_id text not null,
    expires_at timestamptz not null,
    used_at timestamptz,
    created_at timestamptz not null default now(),
    metadata jsonb not null default '{}'::jsonb
);

create index if not exists pk_patreon_oauth_states_expiry_idx
    on pk_private.pk_patreon_oauth_states (expires_at);

create table if not exists pk_private.pk_patreon_tier_mappings (
    id uuid primary key default gen_random_uuid(),
    campaign_id text not null,
    tier_id text not null,
    plan_id text not null references public.pk_plans(id),
    precedence integer not null default 100,
    is_enabled boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    updated_by uuid references auth.users(id),
    unique (campaign_id, tier_id)
);

create index if not exists pk_patreon_tier_mappings_campaign_idx
    on pk_private.pk_patreon_tier_mappings (campaign_id, is_enabled, precedence);

create table if not exists pk_private.pk_patreon_memberships (
    id uuid primary key default gen_random_uuid(),
    link_id uuid not null unique references pk_private.pk_patreon_links(id) on delete cascade,
    account_id text not null,
    patreon_user_id text not null,
    campaign_id text not null,
    patreon_member_id text,
    patron_status text,
    last_charge_status text,
    last_charge_date timestamptz,
    next_charge_date timestamptz,
    will_pay_amount_cents bigint,
    currently_entitled_amount_cents bigint,
    entitled_tier_ids text[] not null default '{}',
    mapped_plan_id text references public.pk_plans(id),
    verification_status text not null default 'pending'
        check (verification_status in (
            'pending', 'verified', 'no_membership', 'free_member', 'cancelled',
            'declined', 'unknown_tier', 'reauthorization_required', 'error'
        )),
    verification_error text,
    verified_at timestamptz,
    updated_at timestamptz not null default now(),
    metadata jsonb not null default '{}'::jsonb
);

create index if not exists pk_patreon_memberships_account_idx
    on pk_private.pk_patreon_memberships (account_id);
create index if not exists pk_patreon_memberships_verified_idx
    on pk_private.pk_patreon_memberships (verified_at desc);

create table if not exists pk_private.pk_patreon_webhook_events (
    id bigserial primary key,
    dedupe_key text not null unique,
    delivery_id text,
    event_type text not null,
    campaign_id text,
    patreon_user_id text,
    processing_status text not null default 'pending'
        check (processing_status in ('pending', 'processed', 'ignored', 'failed', 'exhausted')),
    attempts integer not null default 0,
    last_error_code text,
    received_at timestamptz not null default now(),
    processed_at timestamptz,
    metadata jsonb not null default '{}'::jsonb
);

create index if not exists pk_patreon_webhook_events_received_idx
    on pk_private.pk_patreon_webhook_events (received_at desc);

-- Allow provider-sourced entitlements and keep one active Patreon grant per
-- account. Activation keys and admin grants remain independent rows.
alter table pk_private.pk_user_entitlements
    drop constraint if exists pk_user_entitlements_source_check;
alter table pk_private.pk_user_entitlements
    add constraint pk_user_entitlements_source_check
    check (source in ('license', 'admin_grant', 'promotion', 'migration', 'patreon'));

create unique index if not exists pk_entitlements_one_active_patreon_idx
    on pk_private.pk_user_entitlements (account_id)
    where source = 'patreon' and revoked_at is null;

-- Patreon configuration lives in the existing pk_configuration table.
insert into pk_private.pk_configuration (key, value) values
    ('patreon_config', '{"campaign_id":"","creator_url":""}'::jsonb)
on conflict (key) do nothing;

-- RLS and grants: private schema, service role only.
do $$
declare t record;
begin
    for t in select tablename from pg_tables where schemaname = 'pk_private' loop
        execute format('alter table pk_private.%I enable row level security', t.tablename);
    end loop;
end $$;

revoke all on all tables in schema pk_private from public, anon, authenticated;
grant all on all tables in schema pk_private to service_role;
grant usage, select on all sequences in schema pk_private to service_role;

-- ---------------------------------------------------------------------------
-- Provider entitlement reconciliation RPCs
-- ---------------------------------------------------------------------------

create or replace function pk_private.pk_apply_patreon_entitlement(
    p_account_id text,
    p_plan_id text,
    p_patreon_user_id text,
    p_member_id text,
    p_campaign_id text,
    p_expires_at timestamptz,
    p_metadata jsonb default '{}'::jsonb
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_link pk_private.pk_patreon_links%rowtype;
    v_plan public.pk_plans%rowtype;
    v_existing pk_private.pk_user_entitlements%rowtype;
    v_new pk_private.pk_user_entitlements%rowtype;
    v_now timestamptz := now();
    v_action text;
    v_meta jsonb;
begin
    select * into v_link from pk_private.pk_patreon_links
    where account_id = p_account_id and patreon_user_id = p_patreon_user_id
    for update;
    if not found then
        raise exception 'PATREON_NOT_LINKED' using errcode = 'P0100';
    end if;
    if p_expires_at is null then
        raise exception 'INVALID_EXPIRY' using errcode = 'P0101';
    end if;

    select * into v_plan from public.pk_plans where id = p_plan_id;
    if not found or not v_plan.is_enabled then
        raise exception 'PLAN_UNAVAILABLE' using errcode = 'P0102';
    end if;

    v_meta := coalesce(p_metadata, '{}'::jsonb) || jsonb_build_object(
        'provider', 'patreon',
        'patreon_user_id', p_patreon_user_id,
        'patreon_member_id', p_member_id,
        'campaign_id', p_campaign_id
    );

    select * into v_existing from pk_private.pk_user_entitlements
    where account_id = p_account_id and source = 'patreon' and revoked_at is null
    order by activated_at desc
    limit 1
    for update;

    if found then
        if v_existing.plan_id = p_plan_id then
            update pk_private.pk_user_entitlements
            set expires_at = p_expires_at, metadata = v_meta
            where id = v_existing.id
            returning * into v_new;
            insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
            values (p_account_id, v_new.id, 'renewed',
                    jsonb_build_object('plan_id', p_plan_id, 'source', 'patreon', 'campaign_id', p_campaign_id),
                    'patreon');
            v_action := 'renewed';
        else
            update pk_private.pk_user_entitlements
            set revoked_at = v_now, revocation_reason = 'patreon_plan_changed'
            where id = v_existing.id;
            insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
            values (p_account_id, v_existing.id, 'revoked',
                    jsonb_build_object('reason', 'patreon_plan_changed', 'plan_id', v_existing.plan_id),
                    'patreon');
            insert into pk_private.pk_user_entitlements
                (account_id, plan_id, source, activated_at, expires_at, is_lifetime, metadata)
            values (p_account_id, p_plan_id, 'patreon', v_now, p_expires_at, false, v_meta)
            returning * into v_new;
            insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
            values (p_account_id, v_new.id, 'activated',
                    jsonb_build_object('plan_id', p_plan_id, 'source', 'patreon', 'campaign_id', p_campaign_id),
                    'patreon');
            v_action := 'changed';
        end if;
    else
        insert into pk_private.pk_user_entitlements
            (account_id, plan_id, source, activated_at, expires_at, is_lifetime, metadata)
        values (p_account_id, p_plan_id, 'patreon', v_now, p_expires_at, false, v_meta)
        returning * into v_new;
        insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
        values (p_account_id, v_new.id, 'activated',
                jsonb_build_object('plan_id', p_plan_id, 'source', 'patreon', 'campaign_id', p_campaign_id),
                'patreon');
        v_action := 'activated';
    end if;

    return jsonb_build_object('action', v_action, 'entitlement', to_jsonb(v_new));
end;
$$;

create or replace function pk_private.pk_revoke_patreon_entitlement(
    p_account_id text,
    p_reason text default 'patreon_membership_ended'
) returns integer
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_row pk_private.pk_user_entitlements%rowtype;
    v_count integer := 0;
    v_now timestamptz := now();
begin
    for v_row in
        select * from pk_private.pk_user_entitlements
        where account_id = p_account_id and source = 'patreon' and revoked_at is null
        for update
    loop
        update pk_private.pk_user_entitlements
        set revoked_at = v_now, revocation_reason = p_reason
        where id = v_row.id;
        insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
        values (p_account_id, v_row.id, 'revoked',
                jsonb_build_object('reason', p_reason, 'plan_id', v_row.plan_id, 'source', 'patreon'),
                'patreon');
        v_count := v_count + 1;
    end loop;
    return v_count;
end;
$$;

revoke all on function pk_private.pk_apply_patreon_entitlement(text, text, text, text, text, timestamptz, jsonb) from public, anon, authenticated;
grant execute on function pk_private.pk_apply_patreon_entitlement(text, text, text, text, text, timestamptz, jsonb) to service_role;
revoke all on function pk_private.pk_revoke_patreon_entitlement(text, text) from public, anon, authenticated;
grant execute on function pk_private.pk_revoke_patreon_entitlement(text, text) to service_role;
