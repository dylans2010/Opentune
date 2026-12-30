-- PaidKit — Tiers.md catalog follow-up: authoritative device policy and
-- approved device-benefit copy for the existing plan IDs only.
-- Additive and idempotent: prices, Patreon tier mappings, feature mappings,
-- plan identity and all unrelated metadata are preserved.

do $$
declare
    v_paid_count integer;
begin
    select count(*) into v_paid_count
    from public.pk_plans
    where id in ('plus', 'pro', 'premium', 'unlimited', 'one');
    if v_paid_count <> 5 then
        raise exception 'Expected exactly the five existing paid plans (plus, pro, premium, unlimited, one); found %', v_paid_count;
    end if;
    if not exists (select 1 from public.pk_plans where id = 'free') then
        raise exception 'Expected existing free plan row';
    end if;
end $$;

update public.pk_plans
set max_devices = v.max_devices,
    description = case
        when position(v.device_line in description) > 0 then description
        else rtrim(description) || ' ' || v.device_line
    end,
    metadata = metadata || jsonb_build_object(
        'device_policy', jsonb_build_object(
            'max_active_redeemed_devices', v.max_devices,
            'unit', 'activated_personal_devices',
            'requires_key_redemption', true,
            'overflow_behavior', 'remove_existing_device'
        )
    ),
    updated_at = now()
from (values
    ('plus', 1, 'Activate your membership on one personal device.'),
    ('pro', 1, 'Activate your membership on one personal device.'),
    ('premium', 2, 'Activate your Listenify membership on up to 2 personal devices.'),
    ('unlimited', 5, 'Activate your Listenify membership on up to 5 personal devices.'),
    ('one', 10, 'Activate your Listenify membership on up to 10 personal devices.')
) as v(id, max_devices, device_line)
where public.pk_plans.id = v.id;

update public.pk_plans
set max_devices = 0,
    metadata = metadata || jsonb_build_object(
        'device_policy', jsonb_build_object(
            'max_active_redeemed_devices', null,
            'unit', 'activated_personal_devices',
            'requires_key_redemption', false,
            'display', 'No paid key required'
        )
    ),
    updated_at = now()
where id = 'free';

-- Verify the authoritative caps and keep Patreon identifiers/prices intact.
do $$
declare
    v_record record;
begin
    for v_record in
        select * from (values
            ('free', 0, null::text, null::bigint),
            ('plus', 1, '30437450', 199::bigint),
            ('pro', 1, '30437452', 399::bigint),
            ('premium', 2, '30437456', 599::bigint),
            ('unlimited', 5, '30437458', 899::bigint),
            ('one', 10, '30437459', 1199::bigint)
        ) as e(id, expected_devices, expected_tier, expected_price)
    loop
        if not exists (
            select 1 from public.pk_plans p
            where p.id = v_record.id
              and p.max_devices = v_record.expected_devices
              and (v_record.expected_tier is null or p.metadata #>> '{patreon,tier_id}' = v_record.expected_tier)
              and (v_record.expected_price is null or (p.metadata #>> '{pricing,monthly_usd_cents}')::bigint = v_record.expected_price)
        ) then
            raise exception 'Plan policy verification failed for %', v_record.id;
        end if;
    end loop;
end $$;
