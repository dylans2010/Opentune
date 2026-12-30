-- PaidKit — paid plans, activation keys and entitlements.
-- Public schema exposes only plan catalog metadata. All licensing,
-- entitlement, administrative and configuration tables live in pk_private,
-- which is not exposed through PostgREST.

create extension if not exists pgcrypto;

create schema if not exists pk_private;
revoke all on schema pk_private from public;
revoke all on schema pk_private from anon, authenticated;
grant usage on schema pk_private to service_role;

-- ---------------------------------------------------------------------------
-- Public catalog tables
-- ---------------------------------------------------------------------------

create table if not exists public.pk_plans (
    id text primary key check (id ~ '^[a-z0-9_\-]{2,64}$'),
    name text not null,
    short_description text not null default '',
    description text not null default '',
    icon text not null default 'star.fill',
    accent_color text not null default '#8B5CF6' check (accent_color ~ '^#[0-9A-Fa-f]{6}$'),
    secondary_color text not null default '#1C1C1E' check (secondary_color ~ '^#[0-9A-Fa-f]{6}$'),
    is_enabled boolean not null default true,
    is_public boolean not null default true,
    display_priority integer not null default 100,
    duration_days integer check (duration_days is null or duration_days > 0),
    is_lifetime boolean not null default false,
    is_free boolean not null default false,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.pk_features (
    id text primary key check (id ~ '^[a-z0-9_\-]{2,64}$'),
    name text not null,
    description text not null default '',
    icon text not null default 'sparkles',
    category text not null default 'general',
    is_enabled boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.pk_plan_features (
    plan_id text not null references public.pk_plans(id) on delete cascade,
    feature_id text not null references public.pk_features(id) on delete cascade,
    config jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    primary key (plan_id, feature_id)
);

alter table public.pk_plans enable row level security;
alter table public.pk_features enable row level security;
alter table public.pk_plan_features enable row level security;

drop policy if exists "pk_plans_public_read" on public.pk_plans;
create policy "pk_plans_public_read"
    on public.pk_plans for select
    to anon, authenticated
    using (is_public and is_enabled);

drop policy if exists "pk_features_public_read" on public.pk_features;
create policy "pk_features_public_read"
    on public.pk_features for select
    to anon, authenticated
    using (is_enabled);

drop policy if exists "pk_plan_features_public_read" on public.pk_plan_features;
create policy "pk_plan_features_public_read"
    on public.pk_plan_features for select
    to anon, authenticated
    using (
        exists (
            select 1 from public.pk_plans p
            where p.id = pk_plan_features.plan_id and p.is_public and p.is_enabled
        )
    );

revoke insert, update, delete, truncate on public.pk_plans, public.pk_features, public.pk_plan_features from anon, authenticated;
grant select on public.pk_plans, public.pk_features, public.pk_plan_features to anon, authenticated;
grant all on public.pk_plans, public.pk_features, public.pk_plan_features to service_role;

-- ---------------------------------------------------------------------------
-- Private tables
-- ---------------------------------------------------------------------------

create table if not exists pk_private.pk_license_batches (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    plan_id text not null references public.pk_plans(id),
    prefix text not null,
    segment_length integer not null check (segment_length between 4 and 12),
    segment_count integer not null check (segment_count between 2 and 8),
    charset text not null,
    quantity integer not null check (quantity between 1 and 10000),
    metadata jsonb not null default '{}'::jsonb,
    created_by uuid references auth.users(id),
    created_at timestamptz not null default now()
);

create table if not exists pk_private.pk_license_keys (
    id uuid primary key default gen_random_uuid(),
    key_digest text not null unique,
    masked_key text not null,
    plan_id text not null references public.pk_plans(id),
    batch_id uuid references pk_private.pk_license_batches(id) on delete set null,
    created_at timestamptz not null default now(),
    redeem_by timestamptz,
    duration_days integer check (duration_days is null or duration_days > 0),
    is_lifetime boolean not null default false,
    max_redemptions integer not null default 1 check (max_redemptions >= 1),
    redemption_count integer not null default 0 check (redemption_count >= 0),
    allow_repeat_account boolean not null default false,
    status text not null default 'available'
        check (status in ('available', 'redeemed', 'expired', 'disabled', 'revoked')),
    assigned_account text,
    notes text,
    creation_source text not null default 'admin',
    revoked_at timestamptz,
    revoked_by uuid references auth.users(id),
    revocation_reason text,
    disabled_at timestamptz,
    metadata jsonb not null default '{}'::jsonb,
    constraint pk_license_redemption_capacity check (redemption_count <= max_redemptions)
);

create index if not exists pk_license_keys_plan_idx on pk_private.pk_license_keys (plan_id);
create index if not exists pk_license_keys_status_idx on pk_private.pk_license_keys (status);
create index if not exists pk_license_keys_account_idx on pk_private.pk_license_keys (assigned_account);
create index if not exists pk_license_keys_batch_idx on pk_private.pk_license_keys (batch_id);
create index if not exists pk_license_keys_redeem_by_idx on pk_private.pk_license_keys (redeem_by);

create table if not exists pk_private.pk_user_entitlements (
    id uuid primary key default gen_random_uuid(),
    account_id text not null,
    plan_id text not null references public.pk_plans(id),
    source text not null default 'license' check (source in ('license', 'admin_grant', 'promotion', 'migration')),
    license_key_id uuid references pk_private.pk_license_keys(id) on delete set null,
    redemption_id uuid,
    activated_at timestamptz not null default now(),
    expires_at timestamptz,
    is_lifetime boolean not null default false,
    revoked_at timestamptz,
    revoked_by uuid references auth.users(id),
    revocation_reason text,
    created_by uuid references auth.users(id),
    metadata jsonb not null default '{}'::jsonb,
    constraint pk_entitlement_expiry_valid check (is_lifetime or expires_at is not null),
    constraint pk_entitlement_lifetime_expiry check (not is_lifetime or expires_at is null)
);

create index if not exists pk_entitlements_account_idx on pk_private.pk_user_entitlements (account_id);
create index if not exists pk_entitlements_account_active_idx
    on pk_private.pk_user_entitlements (account_id, revoked_at, expires_at);

create table if not exists pk_private.pk_redemptions (
    id uuid primary key default gen_random_uuid(),
    license_key_id uuid not null references pk_private.pk_license_keys(id) on delete restrict,
    account_id text not null,
    plan_id text not null references public.pk_plans(id),
    entitlement_id uuid references pk_private.pk_user_entitlements(id) on delete set null,
    idempotency_key text,
    masked_key text not null,
    redeemed_at timestamptz not null default now(),
    metadata jsonb not null default '{}'::jsonb
);

create index if not exists pk_redemptions_account_idx on pk_private.pk_redemptions (account_id);
create index if not exists pk_redemptions_key_idx on pk_private.pk_redemptions (license_key_id);
create unique index if not exists pk_redemptions_idempotency_idx
    on pk_private.pk_redemptions (account_id, idempotency_key)
    where idempotency_key is not null;

create table if not exists pk_private.pk_entitlement_events (
    id bigserial primary key,
    account_id text not null,
    entitlement_id uuid references pk_private.pk_user_entitlements(id) on delete set null,
    event_type text not null,
    payload jsonb not null default '{}'::jsonb,
    actor text,
    created_at timestamptz not null default now()
);

create index if not exists pk_entitlement_events_account_idx
    on pk_private.pk_entitlement_events (account_id, created_at desc);

create table if not exists pk_private.pk_admin_roles (
    user_id uuid primary key references auth.users(id) on delete cascade,
    role text not null default 'admin' check (role in ('owner', 'admin', 'support', 'viewer')),
    granted_by uuid references auth.users(id),
    granted_at timestamptz not null default now(),
    notes text
);

create table if not exists pk_private.pk_admin_audit_logs (
    id bigserial primary key,
    admin_user_id uuid references auth.users(id) on delete set null,
    admin_email text,
    action text not null,
    target_type text,
    target_id text,
    details jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);

create index if not exists pk_admin_audit_logs_created_idx
    on pk_private.pk_admin_audit_logs (created_at desc);

create table if not exists pk_private.pk_configuration (
    key text primary key,
    value jsonb not null,
    updated_at timestamptz not null default now(),
    updated_by uuid references auth.users(id)
);

create table if not exists pk_private.pk_rate_limits (
    bucket text not null,
    identifier text not null,
    window_start timestamptz not null,
    count integer not null default 0,
    primary key (bucket, identifier, window_start)
);

revoke all on all tables in schema pk_private from public, anon, authenticated;
grant all on all tables in schema pk_private to service_role;
grant usage, select on all sequences in schema pk_private to service_role;
alter default privileges in schema pk_private revoke all on tables from public, anon, authenticated;
alter default privileges in schema pk_private grant all on tables to service_role;

-- RLS is enabled on every private table. With no policies for anon or
-- authenticated, all direct access is denied; service_role bypasses RLS.
do $$
declare t record;
begin
    for t in select tablename from pg_tables where schemaname = 'pk_private' loop
        execute format('alter table pk_private.%I enable row level security', t.tablename);
    end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Seed: features and plan catalog
-- ---------------------------------------------------------------------------

insert into public.pk_features (id, name, description, icon, category) values
    ('stylekit', 'Advanced StyleKit', 'Advanced customization profiles, bindings and style tooling.', 'paintpalette.fill', 'appearance'),
    ('audio_experience', 'Audio Experience', 'Personalized audio profiles and enhanced listening analysis.', 'waveform.badge.plus', 'audio'),
    ('ax_dj', 'AX DJ', 'AI-guided DJ sessions with adaptive transitions.', 'music.mic', 'intelligence'),
    ('sing', 'Sing', 'Vocal separation and sing-along controls.', 'music.microphone', 'playback'),
    ('rewind', 'Rewind', 'Replay moments and rediscover listening highlights.', 'arrow.counterclockwise.circle.fill', 'intelligence'),
    ('smart_shuffle', 'Smart Shuffle', 'Intelligent shuffle ordering based on your listening.', 'shuffle', 'playback'),
    ('song_to_note', 'Song to Note', 'Turn songs into structured notes.', 'note.text', 'intelligence'),
    ('player_transitions', 'Player Transitions', 'Custom animations for the Now Playing player.', 'film.stack', 'appearance')
on conflict (id) do nothing;

insert into public.pk_plans
    (id, name, short_description, description, icon, accent_color, secondary_color, is_enabled, is_public, display_priority, duration_days, is_lifetime, is_free)
values
    ('free', 'Listenify Free', 'The core Listenify experience.', 'Listenify Free is the default membership for accounts without an active paid entitlement.', 'music.note', '#8E8E93', '#1C1C1E', true, true, 0, null, true, true),
    ('plus', 'Listenify Plus', 'More control over your playback.', 'Listenify Plus adds advanced shuffle, rewind and song notes to your account.', 'plus.circle.fill', '#0A84FF', '#0B1F3A', true, true, 10, 30, false, false),
    ('pro', 'Listenify Pro', 'Deeper customization and creation tools.', 'Listenify Pro includes StyleKit, Sing and Player Transitions in addition to Plus capabilities.', 'sparkles', '#BF5AF2', '#24123A', true, true, 20, 30, false, false),
    ('premium', 'Listenify Premium', 'The full audio and intelligence toolkit.', 'Listenify Premium adds the Audio Experience engine and AX DJ on top of Pro capabilities.', 'crown.fill', '#FF9F0A', '#3A260A', true, true, 30, 30, false, false),
    ('unlimited', 'Listenify Unlimited', 'Every Listenify capability.', 'Listenify Unlimited includes every available capability with no feature limits.', 'infinity', '#30D158', '#0D2E17', true, true, 40, 365, false, false),
    ('one', 'Listenify One', 'One plan for everything.', 'Listenify One grants the complete capability set under a single membership.', '1.circle.fill', '#FF375F', '#3A0E19', true, true, 50, 365, false, false)
on conflict (id) do nothing;

insert into public.pk_plan_features (plan_id, feature_id)
select p.id, f.id
from public.pk_plans p
cross join public.pk_features f
where
    (p.id = 'plus' and f.id in ('rewind', 'smart_shuffle', 'song_to_note'))
    or (p.id = 'pro' and f.id in ('rewind', 'smart_shuffle', 'song_to_note', 'stylekit', 'sing', 'player_transitions'))
    or (p.id = 'premium' and f.id in ('rewind', 'smart_shuffle', 'song_to_note', 'stylekit', 'sing', 'player_transitions', 'audio_experience', 'ax_dj'))
    or (p.id in ('unlimited', 'one'))
on conflict (plan_id, feature_id) do nothing;

insert into pk_private.pk_configuration (key, value) values
    ('existing_membership_policy', '"extend"'::jsonb),
    ('allow_duplicate_redemption_per_account', 'false'::jsonb),
    ('offline_validity_hours', '168'::jsonb),
    ('default_duration_days', '30'::jsonb),
    ('key_format_defaults', '{"prefix":"LSTN","segment_length":4,"segment_count":4,"charset":"ABCDEFGHJKLMNPQRSTUVWXYZ23456789","min_entropy_bits":80}'::jsonb)
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- Rate limiting helper
-- ---------------------------------------------------------------------------

create or replace function pk_private.pk_check_rate_limit(
    p_bucket text,
    p_identifier text,
    p_limit integer,
    p_window_seconds integer
) returns boolean
language plpgsql
security definer
set search_path = pk_private, public
as $$
declare
    v_window timestamptz;
    v_count integer;
begin
    v_window := to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
    insert into pk_private.pk_rate_limits (bucket, identifier, window_start, count)
    values (p_bucket, p_identifier, v_window, 1)
    on conflict (bucket, identifier, window_start)
    do update set count = pk_private.pk_rate_limits.count + 1
    returning count into v_count;
    delete from pk_private.pk_rate_limits
    where bucket = p_bucket and window_start < now() - interval '1 day';
    return v_count <= p_limit;
end;
$$;

revoke all on function pk_private.pk_check_rate_limit(text, text, integer, integer) from public, anon, authenticated;
grant execute on function pk_private.pk_check_rate_limit(text, text, integer, integer) to service_role;

-- ---------------------------------------------------------------------------
-- Atomic redemption
-- ---------------------------------------------------------------------------

create or replace function pk_private.pk_redeem_key(
    p_account_id text,
    p_key_digest text,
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
    v_key pk_private.pk_license_keys%rowtype;
    v_plan public.pk_plans%rowtype;
    v_entitlement pk_private.pk_user_entitlements%rowtype;
    v_existing pk_private.pk_user_entitlements%rowtype;
    v_policy text;
    v_allow_duplicate boolean;
    v_default_days integer;
    v_days integer;
    v_lifetime boolean;
    v_base timestamptz;
    v_expires timestamptz;
    v_redemption_id uuid;
    v_existing_redemption pk_private.pk_redemptions%rowtype;
    v_features jsonb;
    v_result jsonb;
    v_already boolean;
begin
    p_account_id := btrim(coalesce(p_account_id, ''));
    if p_account_id = '' then
        raise exception 'AUTHENTICATION_REQUIRED' using errcode = 'P0001';
    end if;

    if p_idempotency_key is not null and btrim(p_idempotency_key) <> '' then
        select * into v_existing_redemption
        from pk_private.pk_redemptions
        where account_id = p_account_id and idempotency_key = p_idempotency_key;
        if found then
            select * into v_entitlement from pk_private.pk_user_entitlements where id = v_existing_redemption.entitlement_id;
            select * into v_plan from public.pk_plans where id = v_existing_redemption.plan_id;
            select coalesce(jsonb_agg(jsonb_build_object(
                        'id', f.id, 'name', f.name, 'description', f.description,
                        'icon', f.icon, 'category', f.category, 'is_enabled', f.is_enabled,
                        'config', pf.config) order by f.id), '[]'::jsonb)
            into v_features
            from public.pk_plan_features pf
            join public.pk_features f on f.id = pf.feature_id
            where pf.plan_id = v_plan.id and f.is_enabled;
            return jsonb_build_object(
                'idempotent', true,
                'entitlement', to_jsonb(v_entitlement),
                'plan', to_jsonb(v_plan),
                'features', v_features,
                'redemption_id', v_existing_redemption.id,
                'masked_key', v_existing_redemption.masked_key,
                'redeemed_at', v_existing_redemption.redeemed_at
            );
        end if;
    end if;

    select * into v_key
    from pk_private.pk_license_keys
    where key_digest = p_key_digest
    for update;

    if not found then
        raise exception 'INVALID_KEY' using errcode = 'P0002';
    end if;
    if v_key.status = 'revoked' then
        raise exception 'KEY_REVOKED' using errcode = 'P0003';
    end if;
    if v_key.status = 'disabled' then
        raise exception 'KEY_DISABLED' using errcode = 'P0004';
    end if;
    if v_key.redeem_by is not null and v_key.redeem_by < p_now then
        update pk_private.pk_license_keys
        set status = case when status = 'available' then 'expired' else status end
        where id = v_key.id;
        raise exception 'KEY_EXPIRED' using errcode = 'P0005';
    end if;
    if v_key.assigned_account is not null and v_key.assigned_account <> p_account_id then
        raise exception 'ACCOUNT_RESTRICTED' using errcode = 'P0006';
    end if;
    if v_key.redemption_count >= v_key.max_redemptions then
        if v_key.max_redemptions = 1 and v_key.redemption_count = 1 then
            raise exception 'KEY_ALREADY_REDEEMED' using errcode = 'P0007';
        end if;
        raise exception 'REDEMPTION_LIMIT_REACHED' using errcode = 'P0008';
    end if;

    select coalesce((value #>> '{}')::boolean, false) into v_allow_duplicate
    from pk_private.pk_configuration where key = 'allow_duplicate_redemption_per_account';
    v_allow_duplicate := coalesce(v_allow_duplicate, false) or v_key.allow_repeat_account;

    if not v_allow_duplicate then
        select exists (
            select 1 from pk_private.pk_redemptions
            where license_key_id = v_key.id and account_id = p_account_id
        ) into v_already;
        if v_already then
            raise exception 'KEY_ALREADY_REDEEMED' using errcode = 'P0007';
        end if;
    end if;

    select * into v_plan from public.pk_plans where id = v_key.plan_id;
    if not found or not v_plan.is_enabled then
        raise exception 'PLAN_UNAVAILABLE' using errcode = 'P0009';
    end if;

    select coalesce((value #>> '{}')::text, 'extend') into v_policy
    from pk_private.pk_configuration where key = 'existing_membership_policy';
    v_policy := coalesce(v_policy, 'extend');
    select coalesce((value #>> '{}')::integer, 30) into v_default_days
    from pk_private.pk_configuration where key = 'default_duration_days';
    v_default_days := coalesce(v_default_days, 30);

    v_days := coalesce(v_key.duration_days, v_plan.duration_days, v_default_days);
    v_lifetime := v_key.is_lifetime or v_plan.is_lifetime;

    select * into v_existing
    from pk_private.pk_user_entitlements
    where account_id = p_account_id
      and revoked_at is null
      and (is_lifetime or expires_at > p_now)
    order by is_lifetime desc, expires_at desc nulls first
    limit 1;

    if found and v_policy = 'reject' then
        raise exception 'CONFLICTING_MEMBERSHIP' using errcode = 'P0010';
    end if;
    if found and v_policy = 'replace' then
        update pk_private.pk_user_entitlements
        set revoked_at = p_now, revocation_reason = 'replaced_by_new_membership'
        where id = v_existing.id;
        insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
        values (p_account_id, v_existing.id, 'revoked', jsonb_build_object('reason', 'replaced_by_new_membership'), p_account_id);
    end if;

    if v_lifetime then
        v_expires := null;
    else
        v_base := p_now;
        if v_policy = 'extend' and v_existing.id is not null and not v_existing.is_lifetime and v_existing.expires_at is not null then
            v_base := greatest(p_now, v_existing.expires_at);
        end if;
        v_expires := v_base + make_interval(days => v_days);
    end if;

    insert into pk_private.pk_user_entitlements
        (account_id, plan_id, source, license_key_id, activated_at, expires_at, is_lifetime, metadata)
    values
        (p_account_id, v_plan.id, 'license', v_key.id, p_now, v_expires, v_lifetime,
         jsonb_build_object('masked_key', p_masked_key, 'policy', v_policy))
    returning * into v_entitlement;

    insert into pk_private.pk_redemptions
        (license_key_id, account_id, plan_id, entitlement_id, idempotency_key, masked_key, redeemed_at)
    values
        (v_key.id, p_account_id, v_plan.id, v_entitlement.id,
         nullif(btrim(coalesce(p_idempotency_key, '')), ''), coalesce(p_masked_key, v_key.masked_key), p_now)
    returning id into v_redemption_id;

    update pk_private.pk_license_keys
    set redemption_count = redemption_count + 1,
        status = case
            when status in ('revoked', 'disabled') then status
            when redemption_count + 1 >= max_redemptions then 'redeemed'
            else 'available'
        end
    where id = v_key.id;

    insert into pk_private.pk_entitlement_events (account_id, entitlement_id, event_type, payload, actor)
    values (p_account_id, v_entitlement.id, 'activated',
            jsonb_build_object('plan_id', v_plan.id, 'masked_key', coalesce(p_masked_key, v_key.masked_key),
                               'redemption_id', v_redemption_id, 'request_id', p_request_id),
            p_account_id);

    select coalesce(jsonb_agg(jsonb_build_object(
                'id', f.id, 'name', f.name, 'description', f.description,
                'icon', f.icon, 'category', f.category, 'is_enabled', f.is_enabled,
                'config', pf.config) order by f.id), '[]'::jsonb)
    into v_features
    from public.pk_plan_features pf
    join public.pk_features f on f.id = pf.feature_id
    where pf.plan_id = v_plan.id and f.is_enabled;

    v_result := jsonb_build_object(
        'idempotent', false,
        'entitlement', to_jsonb(v_entitlement),
        'plan', to_jsonb(v_plan),
        'features', v_features,
        'redemption_id', v_redemption_id,
        'masked_key', coalesce(p_masked_key, v_key.masked_key),
        'redeemed_at', p_now
    );
    return v_result;
end;
$$;

revoke all on function pk_private.pk_redeem_key(text, text, text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function pk_private.pk_redeem_key(text, text, text, text, timestamptz, text) to service_role;
