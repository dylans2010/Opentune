-- PaidKit — Patreon plan/tier seed (non-secret, additive).
-- Records the verified monthly USD base prices and saved Patreon tier IDs from
-- the creator dashboard on the existing plan metadata. It does not create
-- entitlements, overwrite existing metadata keys, or verify the campaign ID.
-- Annual amounts are unverified targets and Patreon authorization stays off.

with seed(id, tier_id, monthly_cents, annual_target_cents) as (
    values
        ('free', null::text, 0, 0),
        ('plus', '30437450', 199, 1910),
        ('pro', '30437452', 399, 3830),
        ('premium', '30437456', 599, 5750),
        ('unlimited', '30437458', 899, 8630),
        ('one', '30437459', 1199, 11510)
)
update public.pk_plans p
set metadata = p.metadata || jsonb_build_object(
        'currency', 'USD',
        'patreon', jsonb_build_object(
            'tier_id', s.tier_id,
            'tier_id_source', 'creator_dashboard_edit_link',
            'campaign_id_api_verified', false
        ),
        'pricing', jsonb_build_object(
            'monthly_usd_cents', s.monthly_cents,
            'annual_target_usd_cents', s.annual_target_cents,
            'annual_pricing_verified', false
        )
    ),
    updated_at = now()
from seed s
where p.id = s.id;

-- Store the observed public creator page in Patreon configuration, but keep
-- campaign_id empty until the API v2 campaign relationship is verified.
update pk_private.pk_configuration
set value = jsonb_set(value, '{creator_url}', to_jsonb('https://www.patreon.com/c/buy_listenify'::text), true),
    updated_at = now()
where key = 'patreon_config'
  and coalesce(value ->> 'creator_url', '') = '';

-- Explicit tier mappings are intentionally not inserted here: the candidate
-- campaign ID 17414593 is not yet an API-verified campaign resource ID.
-- Authorization remains disabled until that verification is complete.
