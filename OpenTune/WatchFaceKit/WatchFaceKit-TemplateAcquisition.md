# WatchFaceKit Template Acquisition

Concrete developer checklist for the initial Listenify native watch face collection.

Listenify never creates, edits, unpacks or fabricates `.watchface` files. Every template must be a genuine export from Apple's Watch app sharing interface, configured on a real Apple Watch, with the complication setup described below. The registration tool refuses to add entries for missing files and never marks anything validated.

Current state (2027-01-01): **0 of 5 templates exist**. `OpenTune/WatchFaceKit/Resources/TemplateManifests/bundled-templates.json` is empty and `template-catalog.json` lists the 5 planned templates as `draft` / `missingResource`. Native installation is blocked until the files below are exported and tested.

## Prerequisites

- Mac with Xcode 16 or later and the Listenify repo.
- iPhone with a Listenify build installed (development build for Apple-complication-only templates; TestFlight or App Store build to test Listenify-complication templates).
- Paired Apple Watch SE (2nd generation) on watchOS 9 or later (watchOS 10+ for the modular, analog and digital templates). Other models may be used for extra coverage.
- Apple Watch and iPhone signed into the same Apple Account.
- For remote distribution: Supabase project access, Supabase CLI, and an admin account for the Listenify Management macOS app.

## Exporting a face from Apple's Watch app

1. Install Listenify on the iPhone and Apple Watch, open it once on each device, and enable the feature flag so the complications are registered and publish a widget snapshot.
2. On the Apple Watch (or the Watch app on iPhone), create or edit a face of the required family, choose a configuration that looks like the Listenify preset, and add the required complications.
3. Listenify complications appear as **Listenify** widgets in the complication picker (the static widget is "Now Playing"; watchOS 10+ also offers the configurable widget with all 29 kinds). Note which kind is placed in each slot.
4. Share the face from Apple's Watch app face sharing interface (share button on the face in the Watch app on iPhone, or share from the watch). Send the exported `.watchface` file to the Mac (AirDrop or Save to Files).
5. Do not rename the contents, unzip, inspect or edit the package. Only name the file as listed below and place it in the listed folder.

If a Listenify complication does not appear in the complication picker, the build type or extension registration is the cause (see "Complication distribution requirements"); do not substitute a made-up identifier. Use the Apple-complications-only templates for development-build testing.

## Required templates

All paths are under `OpenTune/WatchFaceKit/Resources/NativeTemplates/`. Preview images are optional and go in `OpenTune/WatchFaceKit/Resources/TemplatePreviews/` with the listed name (`.png`, `.jpg` or `.jpeg`).

| # | Template id | File (folder) | Face family | Listenify presets covered | Min watchOS | Distribution requirement | Preview name |
|---|---|---|---|---|---|---|---|
| 1 | `com.listenify.template.modular` | `modular/Listenify-Modular.watchface` | Modular | modular, rewind, dj, workout, offline, focus | 10.0 | TestFlight/App Store (uses Listenify complications) | `Listenify-Modular-preview` |
| 2 | `com.listenify.template.modular-minimal` | `modular/Listenify-Modular-Minimal.watchface` | Modular | minimal, midnight, mono, classic | 9.0 | None (Apple complications only) | `Listenify-Modular-Minimal-preview` |
| 3 | `com.listenify.template.photos` | `photos/Listenify-Photos.watchface` | Photos | artwork, vinyl, artist, album, playlist | 9.0 | None (Apple complications only) | `Listenify-Photos-preview` |
| 4 | `com.listenify.template.analog` | `analog/Listenify-Analog.watchface` | Analog (California/Contour) | analog, signature, studio, ambient, gradient, neon, spectrum | 10.0 | TestFlight/App Store (uses Listenify complications) | `Listenify-Analog-preview` |
| 5 | `com.listenify.template.digital` | `other/Listenify-Digital.watchface` | Digital | favorites, radio, discovery | 10.0 | TestFlight/App Store (uses Listenify complications) | `Listenify-Digital-preview` |

All 25 presets are covered by these five templates; a preset can have multiple variants later by adding catalog entries and files.

### 1. Listenify Modular — `Listenify-Modular.watchface`

- Family: Modular (rectangular clock + modular complication slots).
- Slots/complications to configure: at least one circular slot (e.g. **Now Playing** or **Favorite Song**), the large rectangular slot (e.g. **Now Playing** or **Listening Time**), and the inline slot (e.g. **Playback Status**). Use the Listenify complications; record which kind is in each slot for the physical test checklist.
- Color/typography: pick a clean dark background with a blue accent to match the preset description; these native settings are fixed at export and cannot be changed by Listenify.
- Requires a TestFlight/App Store build of Listenify so the Listenify complications are accepted in the exported face. Minimum watchOS 10.0 per catalog.

### 2. Listenify Modular Minimal — `Listenify-Modular-Minimal.watchface`

- Family: Modular with a minimal layout.
- Slots/complications: leave the complication slots empty (or use only Apple's own complications such as Clock/Date). This is the safest first template for development builds and watchOS 9.
- Export with a development build of Listenify installed so Apple includes no Listenify complication references. This template intentionally tests the installation pipeline before Listenify complications are introduced.

### 3. Listenify Photos — `Listenify-Photos.watchface`

- Family: Photos (or Photos with a simple clock style).
- Slots/complications: only Apple's own complications or none. Do not reference Listenify complications in this template; artwork is supplied per user through the Listenify photo workflow ("Create a Photos Face from This Design" exports a watch-size JPEG, then the user saves it and picks it in Apple's Watch app). The `.watchface` file cannot embed the user's artwork.
- Minimum watchOS 9.0.

### 4. Listenify Analog — `Listenify-Analog.watchface`

- Family: Analog, e.g. California or Contour with a warm serif look.
- Slots/complications: a circular slot (e.g. **Listening Time**), a corner slot (e.g. **Open Player** or **Daily Listening Activity**), and an inline slot (e.g. **Current Song**), using Listenify complications.
- Requires TestFlight/App Store build. Minimum watchOS 10.0.

### 5. Listenify Digital — `Listenify-Digital.watchface`

- Family: Digital (e.g. Modular/Modular Duo or another digital face with inline and circular slots).
- Slots/complications: the inline slot (e.g. **Playback Status**) and one circular slot (e.g. **Favorites** or **Top Artist**), using Listenify complications.
- Requires TestFlight/App Store build. Minimum watchOS 10.0.

## Registering files locally

From the repository root:

```bash
# Check what is present/missing without writing
python3 OpenTune/tools/register_watchface_templates.py --dry-run

# Compute SHA-256 + size and write bundled-templates.json (present files only)
python3 OpenTune/tools/register_watchface_templates.py

# Confirm the manifest matches disk (add --strict to fail while files are missing)
python3 OpenTune/tools/register_watchface_templates.py --check
python3 OpenTune/tools/register_watchface_templates.py --check --strict
```

What the tool does:

- Matches each catalog entry to `NativeTemplates/<family-folder>/<fileName>` (flat `NativeTemplates/<fileName>` also accepted).
- Computes the app-compatible fingerprint (single file SHA-256, or deterministic directory digest for directory packages), rejects symlinks, empty files and files over 20 MB.
- Writes `TemplateManifests/bundled-templates.json` with **only present files** (`sha256` and `fileSizeBytes` filled, `validationStatus: "unvalidated"`, `releaseStatus: "published"`). Runtime validation still re-checks each bundled file before offering installation.
- Lists missing templates explicitly and never marks them validated or available.
- Optional preview images placed in `TemplatePreviews/` are detected and reported if missing.

After registration: `cd OpenTune && xcodegen generate`, build the `OpenTune` scheme, and run the physical-device test workflow in `WatchFaceKit-NativeInstallationFix.md` section 10.

## Distributing templates through the backend

1. Deploy the backend once (developer machine with Supabase CLI credentials):

   ```bash
   supabase db push
   supabase functions deploy watch-face-templates
   ```

   The migration creates `pk_private.watch_face_templates` and the private `watch-face-templates` storage bucket. `config.jsonc` sets `verify_jwt: false` for the function; admin routes still require an admin Supabase Auth session checked against `pk_admin_roles`. Never put the service-role key in the iOS, watchOS or Management app.

2. Open the Listenify Management macOS app and select **Watch Face Templates** (admin account required).
3. In **Register a Native Template**, choose the genuine `.watchface` file (and optional preview image), then enter:
   - template id (e.g. `com.listenify.template.modular`), version (`1`), display name, face family;
   - associated Listenify presets (e.g. `com.listenify.face.modular`), minimum watchOS version;
   - file name (must match the uploaded file's safe name), optional preview asset name;
   - supported models/complication families/customization capabilities and distribution restrictions as needed.
4. Click **Upload, Verify & Register**. The app computes SHA-256 locally, uploads the file to a signed URL, and the server downloads the stored object and rejects size or checksum mismatches. Registration is integrity verification only — it does not prove compatibility with any Apple Watch model.
5. Publish the version. Published versions are immutable; to change a file, register a new version.
6. After the physical-device test succeeds, use the physical-validation action and record notes (device model, watchOS version, build type). This is a separate manual record and does not guarantee every model.
7. To retire a version: **Deprecate** (keeps existing local copies usable while new resolutions prefer published versions), **Disable** (returns to draft, removed from the catalog), or **Revoke** (never offered or installed again). Then replace with a new published version.

App-side download URLs are built only from the trusted `PKSUPABASEURL` in `Info.plist`; the Edge Function catalog is read-only and serves only published content. The client verifies SHA-256 and size before an atomic store under `TemplateCache/`, so corrupted or interrupted downloads never become installable and cached copies work offline.

## Attribution, licensing and versioning

- Export only faces you configured for Listenify; do not redistribute third-party face packages or artwork you do not have rights to. Photos templates must not embed third-party album artwork — users supply images through the photo workflow.
- Keep template versions immutable after publishing. Bump `resourceVersion` in the catalog/management form for a new export, and update minimum watchOS, preset mapping or restrictions when the face configuration changes.
- Do not hardcode complication identifiers or bypass distribution checks. If a Listenify complication cannot be placed in an exported face, use the Apple-complications-only templates (`modular-minimal`, `photos`) and document the limitation.

## Verification checklist per template

- [ ] Exported through Apple's Watch app sharing interface; file unmodified.
- [ ] Placed at the listed path with the listed file name.
- [ ] Registration tool reports the file and writes its SHA-256/size into `bundled-templates.json`.
- [ ] App builds; template resolves and validates; installation screen shows ready.
- [ ] Explicit Add to Apple Watch triggers Apple's confirmation and the face appears on the physical Apple Watch.
- [ ] Listenify complications render and deep links work (where the template uses them).
- [ ] Native contents match what the installation screen advertises.
- [ ] Result recorded in Management (physical validation notes) before calling the template production-ready.
