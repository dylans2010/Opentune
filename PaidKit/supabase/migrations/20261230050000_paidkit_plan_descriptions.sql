-- PaidKit — align public plan descriptions with the approved Patreon contract.
-- Existing IDs, prices, features and entitlements are unchanged.

update public.pk_plans
set short_description = 'Enjoy ad-free listening and more personalization.',
    description = 'Listenify Plus removes ads and adds additional themes and app icons.',
    updated_at = now()
where id = 'plus';

update public.pk_plans
set short_description = 'Advanced customization and intelligent discovery.',
    description = 'Listenify Pro includes all Plus benefits plus Advanced StyleKit, premium player transitions, advanced Smart Shuffle, advanced Song to Note and advanced player layouts.',
    updated_at = now()
where id = 'pro';

update public.pk_plans
set short_description = 'Advanced audio and intelligence tools.',
    description = 'Listenify Premium includes all Pro benefits plus advanced AX DJ, advanced Sing, advanced Audio Experience, advanced Rewind statistics and advanced personalization.',
    updated_at = now()
where id = 'premium';

update public.pk_plans
set short_description = 'Cloud storage, backups and device sync.',
    description = 'Listenify Unlimited includes all Premium benefits plus extended cloud storage, advanced cloud backups and advanced device synchronization.',
    updated_at = now()
where id = 'unlimited';

update public.pk_plans
set short_description = 'Everything Listenify offers.',
    description = 'Listenify One includes all Unlimited benefits plus exclusive themes, icons and player transitions, early access to eligible features and priority support.',
    updated_at = now()
where id = 'one';
