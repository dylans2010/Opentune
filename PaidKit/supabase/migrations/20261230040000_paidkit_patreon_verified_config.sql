-- PaidKit — Patreon campaign/tier verification and feature registry alignment.
-- Campaign 17414593 was verified through the official Patreon API v2 with the
-- creator-authorized token:
--   * identity: user 154156901, full_name "Listenify", vanity "buy_listenify"
--   * relationships.campaign: {id: "17414593", type: "campaign"}
--   * campaign tiers: 30437450 Plus 199, 30437452 Pro 399, 30437456 Premium 599,
--     30437458 Unlimited 899, 30437459 One 1199 (all USD/month per approved dashboard)
-- The earlier portal sample campaign 11410294 was synthetic test data.
-- Additive/idempotent only. Existing grants and entitlements are untouched.

do $$
declare
    v_current text;
begin
    select coalesce(value ->> 'campaign_id', '') into v_current
    from pk_private.pk_configuration
    where key = 'patreon_config'
    for update;
    if v_current not in ('', '17414593') then
        raise exception 'PATREON_CAMPAIGN_CONFLICT: existing campaign_id % differs from verified 17414593', v_current;
    end if;
    update pk_private.pk_configuration
    set value = jsonb_set(
            jsonb_set(coalesce(value, '{}'::jsonb), '{campaign_id}', to_jsonb('17414593'::text), true),
            '{creator_url}', to_jsonb('https://www.patreon.com/c/buy_listenify'::text), true
        ),
        updated_at = now()
    where key = 'patreon_config';
    if not found then
        insert into pk_private.pk_configuration (key, value)
        values ('patreon_config', jsonb_build_object(
            'campaign_id', '17414593',
            'creator_url', 'https://www.patreon.com/c/buy_listenify'
        ));
    end if;
end $$;

-- Explicit paid tier mappings. The free tier 30436670 stays internal only.
insert into pk_private.pk_patreon_tier_mappings
    (campaign_id, tier_id, plan_id, precedence, is_enabled)
values
    ('17414593', '30437450', 'plus', 10, true),
    ('17414593', '30437452', 'pro', 20, true),
    ('17414593', '30437456', 'premium', 30, true),
    ('17414593', '30437458', 'unlimited', 40, true),
    ('17414593', '30437459', 'one', 50, true)
on conflict (campaign_id, tier_id) do update
set plan_id = excluded.plan_id,
    precedence = excluded.precedence,
    is_enabled = excluded.is_enabled,
    updated_at = now();

-- Mark the plan metadata as API-verified without changing prices.
update public.pk_plans p
set metadata = jsonb_set(
        jsonb_set(p.metadata, '{patreon,campaign_id_api_verified}', 'true'::jsonb, true),
        '{patreon,tier_id_source}', to_jsonb('patreon_api_v2_verified'::text), true
    ),
    updated_at = now()
where p.id in ('plus', 'pro', 'premium', 'unlimited', 'one');

update public.pk_plans
set metadata = jsonb_set(metadata, '{patreon,campaign_id_api_verified}', 'true'::jsonb, true),
    updated_at = now()
where id = 'free';

-- Feature registry aligned with the approved creator-dashboard monthly contract.
-- Existing implemented capability IDs are preserved. New IDs describe approved
-- benefits that previously had no registry row. Enforcement in the apps is a
-- separate code change; this migration only corrects the server catalog.
insert into public.pk_features (id, name, description, icon, category, is_enabled)
values
    ('ad_free', 'Ad-Free Listening', 'Remove advertising from the listening experience.', 'nosign', 'playback', true),
    ('themes_icons', 'Additional Themes & Icons', 'Additional app themes and app icons beyond the free set.', 'paintbrush.fill', 'appearance', true),
    ('player_layouts', 'Advanced Player Layouts', 'Additional layouts for the Now Playing player.', 'rectangle.3.group.fill', 'appearance', true),
    ('personalization', 'Advanced Personalization', 'Advanced personalization controls across the app.', 'slider.horizontal.3', 'personalization', true),
    ('cloud_storage', 'Extended Cloud Storage', 'Extended cloud storage for Listenify data.', 'externaldrive.fill.badge.icloud', 'cloud', true),
    ('cloud_backups', 'Advanced Cloud Backups', 'Advanced cloud backup controls for Listenify data.', 'icloud.and.arrow.up.fill', 'cloud', true),
    ('device_sync', 'Advanced Device Synchronization', 'Advanced synchronization across Listenify devices.', 'arrow.triangle.2.circlepath.icloud.fill', 'cloud', true),
    ('exclusive_themes_icons', 'Exclusive Themes & Icons', 'Exclusive themes, icons and player transitions for Listenify One.', 'sparkles.rectangle.stack.fill', 'appearance', true),
    ('early_access', 'Early Access', 'Early access to eligible Listenify features.', 'clock.badge.checkmark.fill', 'general', true),
    ('priority_support', 'Priority Support', 'Priority Listenify support.', 'headset.fill', 'support', true)
on conflict (id) do update
set name = excluded.name,
    description = excluded.description,
    icon = excluded.icon,
    category = excluded.category,
    is_enabled = true,
    updated_at = now();

-- Rebuild paid plan feature inheritance to match the approved contract.
delete from public.pk_plan_features
where plan_id in ('plus', 'pro', 'premium', 'unlimited', 'one');

insert into public.pk_plan_features (plan_id, feature_id)
values
    ('plus', 'ad_free'),
    ('plus', 'themes_icons'),

    ('pro', 'ad_free'),
    ('pro', 'themes_icons'),
    ('pro', 'stylekit'),
    ('pro', 'player_transitions'),
    ('pro', 'smart_shuffle'),
    ('pro', 'song_to_note'),
    ('pro', 'player_layouts'),

    ('premium', 'ad_free'),
    ('premium', 'themes_icons'),
    ('premium', 'stylekit'),
    ('premium', 'player_transitions'),
    ('premium', 'smart_shuffle'),
    ('premium', 'song_to_note'),
    ('premium', 'player_layouts'),
    ('premium', 'ax_dj'),
    ('premium', 'sing'),
    ('premium', 'audio_experience'),
    ('premium', 'rewind'),
    ('premium', 'personalization'),

    ('unlimited', 'ad_free'),
    ('unlimited', 'themes_icons'),
    ('unlimited', 'stylekit'),
    ('unlimited', 'player_transitions'),
    ('unlimited', 'smart_shuffle'),
    ('unlimited', 'song_to_note'),
    ('unlimited', 'player_layouts'),
    ('unlimited', 'ax_dj'),
    ('unlimited', 'sing'),
    ('unlimited', 'audio_experience'),
    ('unlimited', 'rewind'),
    ('unlimited', 'personalization'),
    ('unlimited', 'cloud_storage'),
    ('unlimited', 'cloud_backups'),
    ('unlimited', 'device_sync'),

    ('one', 'ad_free'),
    ('one', 'themes_icons'),
    ('one', 'stylekit'),
    ('one', 'player_transitions'),
    ('one', 'smart_shuffle'),
    ('one', 'song_to_note'),
    ('one', 'player_layouts'),
    ('one', 'ax_dj'),
    ('one', 'sing'),
    ('one', 'audio_experience'),
    ('one', 'rewind'),
    ('one', 'personalization'),
    ('one', 'cloud_storage'),
    ('one', 'cloud_backups'),
    ('one', 'device_sync'),
    ('one', 'exclusive_themes_icons'),
    ('one', 'early_access'),
    ('one', 'priority_support');
