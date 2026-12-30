-- PaidKit — versioned API, account protection, device binding and API credentials.
-- Additive only: legacy key and entitlement rows stay valid.

alter table public.pk_plans
    add column if not exists max_devices integer not null default 1
    check (max_devices >= 0 and max_devices <= 100);

update public.pk_plans set max_devices = case id
    when 'free' then 0
    when 'plus' then 1
    when 'pro' then 1
    when 'premium' then 2
    when 'unlimited' then 5
    when 'one' then 10
    else max_devices
end;

alter table pk_private.pk_license_keys
    add column if not exists device_limit integer check (device_limit is null or device_limit >= 0),
    add column if not exists replaced_by_key_id uuid references pk_private.pk_license_keys(id),
    add column if not exists replacement_of_key_id uuid references pk_private.pk_license_keys(id);

-- ---------------------------------------------------------------------------
-- Production generation credential registry (PRODUCTION_GENERATION_KEY)
-- ---------------------------------------------------------------------------

create table if not exists pk_private.pk_api_credentials (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    key_id text not null unique,
    version integer not null check (version >= 1),
    secret_verifier text not null,
    verifier_algorithm text not null default 'hmac-sha256',
    pepper_id text not null default 'v1',
    scopes text[] not null default '{}',
    environment text not null default 'production' check (environment in ('production', 'staging', 'local')),
    status text not null default 'active' check (status in ('active', 'revoked')),
    created_at timestamptz not null default now(),
    created_by uuid references auth.users(id),
    rotated_from uuid references pk_private.pk_api_credentials(id),
    revoked_at timestamptz,
    revoked_by uuid references auth.users(id),
    revoked_reason text,
    last_used_at timestamptz,
    metadata jsonb not null default '{}'::jsonb,
    unique (name, environment, version)
);

create unique index if not exists pk_api_credentials_one_active_idx
    on pk_private.pk_api_credentials (name, environment)
    where status = 'active';

create table if not exists pk_private.pk_api_idempotency (
    scope text not null,
    actor_key text not null,
    idempotency_key text not null,
    request_hash text not null,
    status text not null default 'in_progress' check (status in ('in_progress', 'completed')),
    status_code integer,
    response jsonb,
    created_at timestamptz not null default now(),
    expires_at timestamptz not null default now() + interval '24 hours',
    primary key (scope, actor_key, idempotency_key)
);

create index if not exists pk_api_idempotency_expiry_idx
    on pk_private.pk_api_idempotency (expires_at);

-- ---------------------------------------------------------------------------
-- Trusted device registration, proof challenges and bindings
-- ---------------------------------------------------------------------------

create table if not exists pk_private.pk_device_registrations (
    device_id text primary key,
    account_id text not null,
    platform text not null default 'unknown',
    device_name text,
    installation_public_key text not null,
    status text not null default 'active' check (status in ('active', 'revoked')),
    registered_at timestamptz not null default now(),
    last_seen_at timestamptz not null default now(),
    metadata jsonb not null default '{}'::jsonb
);

create index if not exists pk_device_registrations_account_idx
    on pk_private.pk_device_registrations (account_id);

create table if not exists pk_private.pk_device_challenges (
    id uuid primary key default gen_random_uuid(),
    account_id text not null,
    device_id text not null references pk_private.pk_device_registrations(device_id) on delete cascade,
    purpose text not null default 'redeem' check (purpose in ('redeem', 'replace', 'remove')),
    nonce text not null,
    expires_at timestamptz not null,
    consumed_at timestamptz,
    created_at timestamptz not null default now()
);

create index if not exists pk_device_challenges_device_idx
    on pk_private.pk_device_challenges (device_id, account_id, expires_at desc);

create table if not exists pk_private.pk_device_bindings (
    id uuid primary key default gen_random_uuid(),
    account_id text not null,
    license_key_id uuid not null references pk_private.pk_license_keys(id) on delete restrict,
    entitlement_id uuid references pk_private.pk_user_entitlements(id) on delete set null,
    device_id text not null,
    device_name text,
    platform text not null default 'unknown',
    status text not null default 'active' check (status in ('active', 'removed', 'revoked', 'replaced')),
    activated_at timestamptz not null default now(),
    last_verified_at timestamptz not null default now(),
    removed_at timestamptz,
    removed_by uuid references auth.users(id),
    removal_reason text,
    metadata jsonb not null default '{}'::jsonb
);

create unique index if not exists pk_device_bindings_key_device_active_idx
    on pk_private.pk_device_bindings (license_key_id, device_id)
    where status = 'active';
create unique index if not exists pk_device_bindings_account_device_active_idx
    on pk_private.pk_device_bindings (account_id, device_id)
    where status = 'active';
create index if not exists pk_device_bindings_account_idx
    on pk_private.pk_device_bindings (account_id, status);
create index if not exists pk_device_bindings_key_idx
    on pk_private.pk_device_bindings (license_key_id, status);

create table if not exists pk_private.pk_fulfillments (
    id uuid primary key default gen_random_uuid(),
    account_id text not null,
    source text not null default 'patreon' check (source in ('patreon')),
    source_ref text not null,
    plan_id text not null references public.pk_plans(id),
    status text not null default 'eligible' check (status in ('eligible', 'issued', 'superseded', 'revoked', 'failed')),
    license_key_id uuid references pk_private.pk_license_keys(id) on delete set null,
    issued_at timestamptz,
    idempotency_key text,
    last_error_code text,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (account_id, source, source_ref)
);

create index if not exists pk_fulfillments_account_idx
    on pk_private.pk_fulfillments (account_id, created_at desc);

create table if not exists pk_private.pk_replacement_challenges (
    id uuid primary key default gen_random_uuid(),
    account_id text not null,
    device_id text not null,
    new_key_digest text not null,
    old_key_id uuid not null references pk_private.pk_license_keys(id) on delete restrict,
    old_entitlement_id uuid references pk_private.pk_user_entitlements(id) on delete set null,
    old_version integer not null default 1,
    token_hash text not null unique,
    expires_at timestamptz not null,
    consumed_at timestamptz,
    created_at timestamptz not null default now()
);

create index if not exists pk_replacement_challenges_account_idx
    on pk_private.pk_replacement_challenges (account_id, expires_at desc);

create table if not exists pk_private.pk_security_events (
    id bigserial primary key,
    account_id text,
    event_type text not null,
    severity text not null default 'info' check (severity in ('info', 'low', 'medium', 'high', 'critical')),
    device_id text,
    license_key_id uuid references pk_private.pk_license_keys(id) on delete set null,
    actor text,
    details jsonb not null default '{}'::jsonb,
    review_status text not null default 'open' check (review_status in ('open', 'reviewed', 'dismissed')),
    policy_version text not null default '2026-12-30',
    created_at timestamptz not null default now()
);

create index if not exists pk_security_events_created_idx
    on pk_private.pk_security_events (created_at desc);
create index if not exists pk_security_events_account_idx
    on pk_private.pk_security_events (account_id, created_at desc);

create table if not exists pk_private.pk_account_restrictions (
    id uuid primary key default gen_random_uuid(),
    account_id text not null,
    restriction_type text not null default 'manual_review',
    reason text not null,
    status text not null default 'active' check (status in ('active', 'restored')),
    created_by uuid references auth.users(id),
    created_at timestamptz not null default now(),
    restored_by uuid references auth.users(id),
    restored_at timestamptz,
    restore_reason text
);

create unique index if not exists pk_account_restrictions_one_active_idx
    on pk_private.pk_account_restrictions (account_id)
    where status = 'active';

create table if not exists pk_private.pk_playback_sessions (
    id uuid primary key default gen_random_uuid(),
    account_id text not null,
    device_id text not null,
    entitlement_id uuid references pk_private.pk_user_entitlements(id) on delete set null,
    lease_token_hash text not null unique,
    status text not null default 'active' check (status in ('active', 'released', 'revoked', 'expired')),
    acquired_at timestamptz not null default now(),
    refreshed_at timestamptz not null default now(),
    expires_at timestamptz not null,
    released_at timestamptz,
    metadata jsonb not null default '{}'::jsonb
);

create index if not exists pk_playback_sessions_account_idx
    on pk_private.pk_playback_sessions (account_id, status, expires_at);

create table if not exists pk_private.pk_admin_jobs (
    id uuid primary key default gen_random_uuid(),
    actor_user_id uuid references auth.users(id) on delete set null,
    action text not null,
    status text not null default 'completed' check (status in ('pending', 'running', 'completed', 'partial', 'failed')),
    total integer not null default 0,
    completed integer not null default 0,
    results jsonb not null default '[]'::jsonb,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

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
alter default privileges in schema pk_private revoke all on tables from public, anon, authenticated;
alter default privileges in schema pk_private grant all on tables to service_role;

insert into pk_private.pk_configuration (key, value) values
    ('max_batch_quantity', '500'::jsonb),
    ('replacement_challenge_ttl_seconds', '120'::jsonb),
    ('playback_lease_ttl_seconds', '300'::jsonb)
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- Credential rotation / revocation (atomic, single active version)
-- ---------------------------------------------------------------------------

create or replace function pk_private.pk_rotate_api_credential(
    p_name text,
    p_key_id text,
    p_secret_verifier text,
    p_actor uuid,
    p_reason text default null,
    p_action text default 'rotate',
    p_environment text default 'production',
    p_pepper_id text default 'v1'
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_active pk_private.pk_api_credentials%rowtype;
    v_new pk_private.pk_api_credentials%rowtype;
    v_next integer;
begin
    if btrim(coalesce(p_name, '')) = '' then
        raise exception 'INVALID_REQUEST' using errcode = 'P0001';
    end if;
    if p_action not in ('create', 'rotate') then
        raise exception 'INVALID_REQUEST' using errcode = 'P0001';
    end if;
    perform pg_advisory_xact_lock(hashtext('pk_api_credential:' || p_name || ':' || p_environment));

    select * into v_active from pk_private.pk_api_credentials
    where name = p_name and environment = p_environment and status = 'active'
    for update;

    if p_action = 'create' and found then
        raise exception 'CREDENTIAL_ACTIVE_EXISTS' using errcode = 'P0020';
    end if;
    if p_action = 'rotate' and not found then
        raise exception 'CREDENTIAL_NOT_FOUND' using errcode = 'P0021';
    end if;

    if found then
        update pk_private.pk_api_credentials
        set status = 'revoked', revoked_at = now(), revoked_by = p_actor,
            revoked_reason = coalesce(nullif(btrim(coalesce(p_reason, '')), ''), 'rotated')
        where id = v_active.id;
        v_next := v_active.version + 1;
    else
        select coalesce(max(version), 0) + 1 into v_next
        from pk_private.pk_api_credentials
        where name = p_name and environment = p_environment;
    end if;

    insert into pk_private.pk_api_credentials
        (name, key_id, version, secret_verifier, pepper_id, scopes, environment, status,
         created_by, rotated_from)
    values
        (p_name, p_key_id, v_next, p_secret_verifier, p_pepper_id,
         array['fulfillment:generate'], p_environment, 'active', p_actor,
         case when found then v_active.id else null end)
    returning * into v_new;

    return jsonb_build_object(
        'id', v_new.id, 'name', v_new.name, 'key_id', v_new.key_id,
        'version', v_new.version, 'status', v_new.status,
        'environment', v_new.environment, 'scopes', v_new.scopes,
        'created_at', v_new.created_at, 'rotated_from', v_new.rotated_from
    );
end;
$$;

create or replace function pk_private.pk_revoke_api_credential(
    p_name text,
    p_actor uuid,
    p_reason text default 'revoked_by_operator',
    p_environment text default 'production'
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_active pk_private.pk_api_credentials%rowtype;
begin
    perform pg_advisory_xact_lock(hashtext('pk_api_credential:' || p_name || ':' || p_environment));
    select * into v_active from pk_private.pk_api_credentials
    where name = p_name and environment = p_environment and status = 'active'
    for update;
    if not found then
        raise exception 'CREDENTIAL_NOT_FOUND' using errcode = 'P0021';
    end if;
    update pk_private.pk_api_credentials
    set status = 'revoked', revoked_at = now(), revoked_by = p_actor,
        revoked_reason = coalesce(nullif(btrim(coalesce(p_reason, '')), ''), 'revoked_by_operator')
    where id = v_active.id;
    return jsonb_build_object(
        'id', v_active.id, 'name', v_active.name, 'key_id', v_active.key_id,
        'version', v_active.version, 'status', 'revoked',
        'environment', v_active.environment
    );
end;
$$;

-- ---------------------------------------------------------------------------
-- Device challenge consumption and device binding activation
-- ---------------------------------------------------------------------------

create or replace function pk_private.pk_consume_device_challenge(
    p_challenge_id uuid,
    p_account_id text,
    p_device_id text,
    p_purpose text default 'redeem',
    p_now timestamptz default now()
) returns boolean
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_row pk_private.pk_device_challenges%rowtype;
begin
    select * into v_row from pk_private.pk_device_challenges
    where id = p_challenge_id
    for update;
    if not found then return false; end if;
    if v_row.account_id <> p_account_id or v_row.device_id <> p_device_id then return false; end if;
    if v_row.purpose <> p_purpose then return false; end if;
    if v_row.consumed_at is not null or v_row.expires_at < p_now then return false; end if;
    update pk_private.pk_device_challenges set consumed_at = p_now where id = v_row.id;
    return true;
end;
$$;

create or replace function pk_private.pk_activate_device_key(
    p_account_id text,
    p_key_digest text,
    p_masked_key text,
    p_device_id text,
    p_device_name text,
    p_platform text,
    p_idempotency_key text,
    p_now timestamptz default now(),
    p_request_id text default null
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_key pk_private.pk_license_keys%rowtype;
    v_plan public.pk_plans%rowtype;
    v_entitlement pk_private.pk_user_entitlements%rowtype;
    v_existing pk_private.pk_user_entitlements%rowtype;
    v_binding pk_private.pk_device_bindings%rowtype;
    v_existing_redemption pk_private.pk_redemptions%rowtype;
    v_active_count integer;
    v_limit integer;
    v_policy text;
    v_default_days integer;
    v_days integer;
    v_lifetime boolean;
    v_expires timestamptz;
    v_features jsonb;
    v_registered boolean;
begin
    p_account_id := btrim(coalesce(p_account_id, ''));
    p_device_id := btrim(coalesce(p_device_id, ''));
    if p_account_id = '' then raise exception 'AUTHENTICATION_REQUIRED' using errcode = 'P0001'; end if;
    if p_device_id = '' then raise exception 'DEVICE_PROOF_REQUIRED' using errcode = 'P0001'; end if;

    select exists(
        select 1 from pk_private.pk_device_registrations
        where device_id = p_device_id and account_id = p_account_id and status = 'active'
    ) into v_registered;
    if not v_registered then raise exception 'DEVICE_PROOF_REQUIRED' using errcode = 'P0030'; end if;

    if p_idempotency_key is not null and btrim(p_idempotency_key) <> '' then
        select * into v_existing_redemption
        from pk_private.pk_redemptions
        where account_id = p_account_id and idempotency_key = p_idempotency_key;
        if found then
            select * into v_binding from pk_private.pk_device_bindings
            where id = (v_existing_redemption.metadata ->> 'device_binding_id')::uuid;
            select * into v_entitlement from pk_private.pk_user_entitlements where id = v_existing_redemption.entitlement_id;
            select * into v_plan from public.pk_plans where id = v_existing_redemption.plan_id;
            return jsonb_build_object(
                'idempotent', true, 'entitlement', to_jsonb(v_entitlement),
                'plan', to_jsonb(v_plan), 'binding', to_jsonb(v_binding),
                'masked_key', v_existing_redemption.masked_key,
                'redemption_id', v_existing_redemption.id
            );
        end if;
    end if;

    select * into v_key from pk_private.pk_license_keys
    where key_digest = p_key_digest for update;
    if not found then raise exception 'INVALID_KEY' using errcode = 'P0002'; end if;
    if v_key.status = 'revoked' then raise exception 'KEY_REVOKED' using errcode = 'P0003'; end if;
    if v_key.status = 'disabled' then raise exception 'KEY_DISABLED' using errcode = 'P0004'; end if;
    if v_key.redeem_by is not null and v_key.redeem_by < p_now then raise exception 'KEY_EXPIRED' using errcode = 'P0005'; end if;
    if v_key.assigned_account is not null and v_key.assigned_account <> p_account_id then
        raise exception 'ACCOUNT_RESTRICTED' using errcode = 'P0006';
    end if;

    select * into v_plan from public.pk_plans where id = v_key.plan_id;
    if not found or not v_plan.is_enabled then raise exception 'PLAN_UNAVAILABLE' using errcode = 'P0009'; end if;

    -- Same device on this key is idempotent and does not consume a new seat.
    select * into v_binding from pk_private.pk_device_bindings
    where license_key_id = v_key.id and device_id = p_device_id and status = 'active';
    if found then
        return jsonb_build_object(
            'idempotent', true, 'already_active', true,
            'entitlement', (select to_jsonb(e) from pk_private.pk_user_entitlements e where e.id = v_binding.entitlement_id),
            'plan', to_jsonb(v_plan), 'binding', to_jsonb(v_binding),
            'masked_key', coalesce(p_masked_key, v_key.masked_key)
        );
    end if;

    -- A different selected license key needs the explicit replacement flow.
    select * into v_existing from pk_private.pk_user_entitlements
    where account_id = p_account_id and source = 'license' and revoked_at is null
      and (is_lifetime or expires_at > p_now)
    order by activated_at desc limit 1 for update;
    if found and v_existing.license_key_id is not null and v_existing.license_key_id <> v_key.id then
        select * into v_plan from public.pk_plans where id = v_existing.plan_id;
        declare
            v_old_rank integer;
            v_new_rank integer;
        begin
            select display_priority into v_old_rank from public.pk_plans where id = v_existing.plan_id;
            select display_priority into v_new_rank from public.pk_plans where id = v_key.plan_id;
            if v_old_rank > v_new_rank then
                raise exception 'LOWER_PLAN_NOT_ALLOWED' using errcode = 'P0031';
            end if;
        end;
        raise exception 'REPLACEMENT_REQUIRED' using errcode = 'P0032';
    end if;

    v_limit := coalesce(v_key.device_limit, v_plan.max_devices, 1);
    select count(*) into v_active_count from pk_private.pk_device_bindings
    where license_key_id = v_key.id and status = 'active';
    if v_active_count >= v_limit then
        raise exception 'DEVICE_LIMIT_REACHED' using errcode = 'P0033';
    end if;

    select * into v_entitlement from pk_private.pk_user_entitlements
    where account_id = p_account_id and license_key_id = v_key.id and revoked_at is null
    order by activated_at desc limit 1 for update;

    if not found then
        select coalesce((value #>> '{}')::text, 'extend') into v_policy
        from pk_private.pk_configuration where key = 'existing_membership_policy';
        select coalesce((value #>> '{}')::integer, 30) into v_default_days
        from pk_private.pk_configuration where key = 'default_duration_days';
        v_days := coalesce(v_key.duration_days, v_plan.duration_days, v_default_days, 30);
        v_lifetime := v_key.is_lifetime or v_plan.is_lifetime;
        v_expires := case when v_lifetime then null else p_now + make_interval(days => v_days) end;
        insert into pk_private.pk_user_entitlements
            (account_id, plan_id, source, license_key_id, activated_at, expires_at, is_lifetime, metadata)
        values
            (p_account_id, v_plan.id, 'license', v_key.id, p_now, v_expires, v_lifetime,
             jsonb_build_object('masked_key', coalesce(p_masked_key, v_key.masked_key), 'policy', v_policy))
        returning * into v_entitlement;
        insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
        values (p_account_id, v_entitlement.id, 'activated',
                jsonb_build_object('plan_id', v_plan.id, 'masked_key', coalesce(p_masked_key, v_key.masked_key),
                                   'request_id', p_request_id), p_account_id);
    end if;

    insert into pk_private.pk_device_bindings
        (account_id, license_key_id, entitlement_id, device_id, device_name, platform, status, activated_at, last_verified_at)
    values
        (p_account_id, v_key.id, v_entitlement.id, p_device_id, nullif(btrim(coalesce(p_device_name, '')), ''),
         coalesce(nullif(btrim(coalesce(p_platform, '')), ''), 'unknown'), 'active', p_now, p_now)
    returning * into v_binding;

    insert into pk_private.pk_redemptions
        (license_key_id, account_id, plan_id, entitlement_id, idempotency_key, masked_key, redeemed_at, metadata)
    values
        (v_key.id, p_account_id, v_plan.id, v_entitlement.id,
         nullif(btrim(coalesce(p_idempotency_key, '')), ''),
         coalesce(p_masked_key, v_key.masked_key), p_now,
         jsonb_build_object('device_binding_id', v_binding.id, 'device_id', p_device_id))
    returning * into v_existing_redemption;

    update pk_private.pk_license_keys
    set redemption_count = redemption_count + 1,
        metadata = metadata || jsonb_build_object('last_activated_at', p_now, 'last_device_id', p_device_id)
    where id = v_key.id;

    insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
    values (p_account_id, v_entitlement.id, 'device_activated',
            jsonb_build_object('device_binding_id', v_binding.id, 'device_id', p_device_id,
                               'plan_id', v_plan.id, 'request_id', p_request_id), p_account_id);

    select coalesce(jsonb_agg(jsonb_build_object(
                'id', f.id, 'name', f.name, 'description', f.description,
                'icon', f.icon, 'category', f.category, 'is_enabled', f.is_enabled,
                'config', pf.config) order by f.id), '[]'::jsonb)
    into v_features
    from public.pk_plan_features pf join public.pk_features f on f.id = pf.feature_id
    where pf.plan_id = v_plan.id and f.is_enabled;

    return jsonb_build_object(
        'idempotent', false, 'entitlement', to_jsonb(v_entitlement), 'plan', to_jsonb(v_plan),
        'features', v_features, 'binding', to_jsonb(v_binding),
        'device_limit', v_limit, 'devices_used', v_active_count + 1,
        'redemption_id', v_existing_redemption.id,
        'masked_key', coalesce(p_masked_key, v_key.masked_key),
        'redeemed_at', p_now
    );
end;
$$;

create or replace function pk_private.pk_remove_device_binding(
    p_binding_id uuid,
    p_account_id text default null,
    p_reason text default 'removed_by_owner',
    p_actor text default null,
    p_actor_user_id uuid default null,
    p_now timestamptz default now()
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_binding pk_private.pk_device_bindings%rowtype;
    v_sessions integer := 0;
begin
    select * into v_binding from pk_private.pk_device_bindings where id = p_binding_id for update;
    if not found then raise exception 'NOT_FOUND' using errcode = 'P0002'; end if;
    if p_account_id is not null and v_binding.account_id <> p_account_id then
        raise exception 'NOT_FOUND' using errcode = 'P0002';
    end if;
    if v_binding.status <> 'active' then
        return jsonb_build_object('id', v_binding.id, 'status', v_binding.status, 'already', true);
    end if;
    update pk_private.pk_device_bindings
    set status = 'removed', removed_at = p_now, removed_by = p_actor_user_id,
        removal_reason = coalesce(nullif(btrim(coalesce(p_reason, '')), ''), 'removed_by_owner')
    where id = v_binding.id;
    update pk_private.pk_playback_sessions
    set status = 'revoked', released_at = p_now
    where account_id = v_binding.account_id and device_id = v_binding.device_id and status = 'active';
    get diagnostics v_sessions = row_count;
    insert into pk_private.pk_security_events (account_id, event_type, severity, device_id, license_key_id, actor, details)
    values (v_binding.account_id, 'device.removed', 'info', v_binding.device_id, v_binding.license_key_id,
            p_actor, jsonb_build_object('binding_id', v_binding.id, 'reason', p_reason));
    return jsonb_build_object('id', v_binding.id, 'status', 'removed', 'sessions_revoked', v_sessions);
end;
$$;

-- Revoke key + all active bindings + leases + license entitlements.
create or replace function pk_private.pk_revoke_key_cascade(
    p_key_id uuid,
    p_actor_user_id uuid default null,
    p_reason text default 'revoked_by_admin',
    p_now timestamptz default now()
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_key pk_private.pk_license_keys%rowtype;
    v_bindings integer := 0;
    v_entitlements integer := 0;
    v_sessions integer := 0;
begin
    select * into v_key from pk_private.pk_license_keys where id = p_key_id for update;
    if not found then raise exception 'NOT_FOUND' using errcode = 'P0002'; end if;

    update pk_private.pk_license_keys
    set status = 'revoked', revoked_at = coalesce(revoked_at, p_now),
        revoked_by = coalesce(revoked_by, p_actor_user_id),
        revocation_reason = coalesce(nullif(btrim(coalesce(p_reason, '')), ''), 'revoked_by_admin')
    where id = p_key_id;
    get diagnostics v_bindings = row_count;

    update pk_private.pk_device_bindings
    set status = 'revoked', removed_at = p_now, removal_reason = coalesce(p_reason, 'key_revoked')
    where license_key_id = p_key_id and status = 'active';
    get diagnostics v_bindings = row_count;

    update pk_private.pk_user_entitlements
    set revoked_at = p_now, revocation_reason = coalesce(p_reason, 'key_revoked'), revoked_by = p_actor_user_id
    where license_key_id = p_key_id and revoked_at is null;
    get diagnostics v_entitlements = row_count;

    update pk_private.pk_playback_sessions s
    set status = 'revoked', released_at = p_now
    where s.status = 'active'
      and exists (
          select 1 from pk_private.pk_device_bindings b
          where b.license_key_id = p_key_id
            and b.account_id = s.account_id
            and b.device_id = s.device_id
      );
    get diagnostics v_sessions = row_count;

    insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
    select e.account_id, e.id, 'revoked',
           jsonb_build_object('reason', p_reason, 'key_id', p_key_id, 'source', 'license'),
           'admin'
    from pk_private.pk_user_entitlements e
    where e.license_key_id = p_key_id and e.revoked_at = p_now;

    return jsonb_build_object('key_id', p_key_id, 'status', 'revoked',
                              'bindings_revoked', v_bindings, 'entitlements_revoked', v_entitlements,
                              'sessions_revoked', v_sessions);
end;
$$;

-- Explicit confirmed replacement: revoke old key/entitlement, then activate the
-- new key for the confirming device. Runs in one transaction.
create or replace function pk_private.pk_replace_selected_activation(
    p_account_id text,
    p_device_id text,
    p_old_key_id uuid,
    p_old_entitlement_id uuid,
    p_new_key_digest text,
    p_masked_key text,
    p_idempotency_key text,
    p_now timestamptz default now(),
    p_request_id text default null
) returns jsonb
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_old pk_private.pk_license_keys%rowtype;
    v_new pk_private.pk_license_keys%rowtype;
    v_redemption pk_private.pk_redemptions%rowtype;
    v_result jsonb;
begin
    -- Lost-response retry: return the original safe result before touching state.
    if p_idempotency_key is not null and btrim(p_idempotency_key) <> '' then
        select * into v_redemption from pk_private.pk_redemptions
        where account_id = p_account_id and idempotency_key = p_idempotency_key;
        if found then
            select * into v_new from pk_private.pk_license_keys where id = v_redemption.license_key_id;
            return jsonb_build_object(
                'idempotent', true,
                'entitlement', (select to_jsonb(e) from pk_private.pk_user_entitlements e where e.id = v_redemption.entitlement_id),
                'plan', (select to_jsonb(p) from public.pk_plans p where p.id = v_new.plan_id),
                'masked_key', v_redemption.masked_key, 'redemption_id', v_redemption.id, 'replacement', true
            );
        end if;
    end if;

    select * into v_old from pk_private.pk_license_keys where id = p_old_key_id for update;
    if not found or v_old.status = 'revoked' then
        raise exception 'STALE_CONFIRMATION' using errcode = 'P0040';
    end if;
    select * into v_new from pk_private.pk_license_keys where key_digest = p_new_key_digest for update;
    if not found then raise exception 'INVALID_KEY' using errcode = 'P0002'; end if;
    if v_new.id = v_old.id then raise exception 'INVALID_REQUEST' using errcode = 'P0001'; end if;

    update pk_private.pk_user_entitlements
    set revoked_at = p_now, revocation_reason = 'replaced_by_new_activation'
    where account_id = p_account_id and license_key_id = v_old.id and revoked_at is null;

    perform pk_private.pk_revoke_key_cascade(v_old.id, null, 'replaced_by_new_activation', p_now);
    update pk_private.pk_license_keys set replaced_by_key_id = v_new.id where id = v_old.id;
    update pk_private.pk_license_keys set replacement_of_key_id = v_old.id where id = v_new.id;

    v_result := pk_private.pk_activate_device_key(
        p_account_id, p_new_key_digest, p_masked_key, p_device_id, null, null,
        p_idempotency_key, p_now, p_request_id
    );
    return v_result || jsonb_build_object('replaced_key_id', v_old.id, 'replacement', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- Grants: service_role only
-- ---------------------------------------------------------------------------

revoke all on function pk_private.pk_rotate_api_credential(text, text, text, uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function pk_private.pk_rotate_api_credential(text, text, text, uuid, text, text, text, text) to service_role;
revoke all on function pk_private.pk_revoke_api_credential(text, uuid, text, text) from public, anon, authenticated;
grant execute on function pk_private.pk_revoke_api_credential(text, uuid, text, text) to service_role;
revoke all on function pk_private.pk_consume_device_challenge(uuid, text, text, text, timestamptz) from public, anon, authenticated;
grant execute on function pk_private.pk_consume_device_challenge(uuid, text, text, text, timestamptz) to service_role;
revoke all on function pk_private.pk_activate_device_key(text, text, text, text, text, text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function pk_private.pk_activate_device_key(text, text, text, text, text, text, text, timestamptz, text) to service_role;
revoke all on function pk_private.pk_remove_device_binding(uuid, text, text, text, uuid, timestamptz) from public, anon, authenticated;
grant execute on function pk_private.pk_remove_device_binding(uuid, text, text, text, uuid, timestamptz) to service_role;
revoke all on function pk_private.pk_revoke_key_cascade(uuid, uuid, text, timestamptz) from public, anon, authenticated;
grant execute on function pk_private.pk_revoke_key_cascade(uuid, uuid, text, timestamptz) to service_role;
revoke all on function pk_private.pk_replace_selected_activation(text, text, uuid, uuid, text, text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function pk_private.pk_replace_selected_activation(text, text, uuid, uuid, text, text, text, timestamptz, text) to service_role;
