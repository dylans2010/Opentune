-- WatchFaceKit native watch face template distribution.
--
-- Additive and non-destructive: adds a private catalog table and a private
-- Storage bucket. Existing PaidKit tables, auth, subscriptions and device data
-- are untouched. Only the service_role (used by the watch-face-templates Edge
-- Function) can read or write the table directly. The iOS/watchOS apps never
-- receive a service-role key: they read the published catalog through the
-- read-only Edge Function.

create table if not exists pk_private.watch_face_templates (
    id text not null,
    version integer not null check (version > 0 and version <= 100000),
    display_name text not null,
    preset_ids text[] not null default '{}',
    face_family text not null check (face_family in ('modular', 'photos', 'analog', 'digital', 'other')),
    file_name text not null,
    file_size_bytes bigint not null check (file_size_bytes > 0 and file_size_bytes <= 20971520),
    sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
    minimum_watchos_version text not null default '9.0',
    supported_models text[],
    supported_complication_families text[] not null default '{}',
    preview_asset_name text,
    customization_capabilities jsonb not null default '[]'::jsonb,
    restrictions jsonb not null default '{"requiresAppStoreDistribution": false, "requiresPhysicalDeviceValidation": true, "notes": []}'::jsonb,
    release_status text not null default 'draft' check (release_status in ('draft', 'published', 'deprecated', 'revoked')),
    release_channel text not null default 'production',
    storage_bucket text not null default 'watch-face-templates',
    storage_path text not null,
    preview_storage_path text,
    mime_type text not null default 'application/vnd.apple.watchface',
    -- Set when the server verified the stored bytes against sha256/size at
    -- registration or publish time. This is integrity verification only.
    integrity_verified_at timestamptz,
    -- Set only when an administrator explicitly records that the exported face
    -- was installed and checked on a physical Apple Watch. Uploading or
    -- registering a file never sets this.
    physical_validated_at timestamptz,
    physical_validation_notes text,
    created_by uuid,
    updated_by uuid,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    published_at timestamptz,
    primary key (id, version)
);

create index if not exists watch_face_templates_catalog_idx
    on pk_private.watch_face_templates (release_status, release_channel, id, version desc);

alter table pk_private.watch_face_templates enable row level security;

-- No RLS policies are created for anon or authenticated: direct client access
-- is denied. The Edge Function uses service_role, which bypasses RLS.
revoke all on table pk_private.watch_face_templates from anon, authenticated;
grant all on table pk_private.watch_face_templates to service_role;

-- Private Storage bucket. Read access goes through the Edge Function; admins
-- upload through short-lived signed upload URLs created by the Edge Function.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
    'watch-face-templates',
    'watch-face-templates',
    false,
    20971520,
    array['application/vnd.apple.watchface', 'application/octet-stream', 'image/png', 'image/jpeg']
)
on conflict (id) do nothing;
