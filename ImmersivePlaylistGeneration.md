# Immersive Playlist Generation (MIE)

This document describes the Create a Playlist experience in `GeneratePlaylistView`:
prompt screen, keyboard treatment, Metal artwork mosaic, rainbow lighting, artwork cache,
playback-independent state flow, diagnostics and accessibility.

> **Reference-material status.** `Animation.MP4` and `Keyboard.jpg` were named in the brief but
> were not present in the workspace (`/Users/dylan/Opentune`) or in the chat attachments. The
> implementation was built from the written phase description only. No frame-by-frame or
> side-by-side visual comparison with the references was possible. See "Unverified" at the end.

## 1. Files

| File | Responsibility |
| --- | --- |
| `Views/GeneratePlaylistView.swift` | Owns prompt, filters, generation pipeline, results, saving, sheets. Switches between prompt, immersive processing and results screens. |
| `Views/GeneratePlaylist/MIERainbowColorEngine.swift` | Full-spectrum colour model, smooth stop interpolation, SwiftUI gradients. |
| `Views/GeneratePlaylist/MIEArtworkInfrastructure.swift` | Persistent artwork index, tiered cache orchestration, variant generation, colour analysis, discovery and selection. |
| `Views/GeneratePlaylist/MIEArtworkMosaicRenderer.swift` | Metal/MTKView mosaic engine, per-tile animation, lighting, bloom, CoreMotion parallax, diagnostics. |
| `Views/GeneratePlaylist/MIEImmersiveGenerationView.swift` | Prompt screen, glowing input, keyboard coordinator, rainbow background, persistent processing capsule, DEBUG diagnostics sheet. |

Supporting hooks: `GlobalCacheManager` clears and purges the MIE cache alongside the existing
artwork cache; `RootView` registers discoverable library artwork at launch and after library
changes (debounced).

## 2. Generation state and integration

`GeneratePlaylistView` keeps the existing `MusicIntelligenceService` pipeline, constraints,
filters, kit supplement, track-length filter, refinements, undo, locks, feedback, saving, and
`onUse`. The UI state is driven by actual pipeline events, not by the animation clock.

- **Editing prompt:** `MIEPlaylistPromptView` (title, subtitle, glowing capsule input, native
  keyboard, optional ideas, recent sessions).
- **Submitting / processing:** `generating == true` shows `MIEImmersiveGenerationView`. The
  submitted description is copied to `submittedPrompt`; the keyboard is dismissed; the prompt
  capsule moves to the bottom and remains visible with a cancel control. `MIEStage` updates flow
  into the capsule's status line. No spinner, progress bar or percentage is shown.
- **Completing:** when the engine returns, `result` is set, `revealTransition` becomes true and
  `MIEImmersiveGenerationView` stays mounted for 560 ms (240 ms with Reduce Motion). The engine
  receives the validated playlist songs and resolves the mosaic toward their artwork. Then the
  immersive view fades into `resultsScreen`, which keeps the existing result UI.
- **Failure:** `generating` and `revealTransition` clear, the error alert shows, and the prompt
  screen returns with the description/filters still in state.
- **Cancel:** cancels generation and any reveal task, clears transient preview state, and returns
  to the editable prompt. The typed prompt is preserved.
- Generation is never delayed for visual effect. The reveal window only follows a finished result.

`MIEImmersiveGenerationView` has no authority over completion: it reacts to `resultSongs` and
`isRevealing`, which the parent sets only from the generation pipeline.

## 3. Artwork caching

### Existing infrastructure reused

- `ArtworkCache` (`Cache/GlobalCacheManager.swift`) remains the fetcher and existing disk cache
  for download dedupe, in-flight coalescing, background prefetch policy and palette memory.
- `OpenTuneCacheLocations.directory(for: .artwork)` locates storage under
  `Caches/OpenTune/Artwork/MIEArtwork/`.

### Tiers

1. **GPU texture atlas (slot cache):** 1024 × 1024 RGBA8 atlas with 64 slots of 128 × 128.
   Only active/upcoming artwork receives a slot. Uploads are limited to three slots per frame.
   Slots are reused only when not drawn in the previous frame and not protected result artwork.
2. **Decoded memory cache:** `NSCache<NSString, UIImage>` inside `MIEArtworkCacheManager`
   (120 items, 64 MB cost limit). Purged through `GlobalCacheManager.releaseDecodedMedia()` and
   `clear(_:)`.
3. **Persistent disk variants:** square JPEGs at 64 and 128 px for tiles/previews and 256 px on
   demand for foreground/result use. Mosaic tiles read the 128 px variant; if missing they load
   through `ArtworkCache` using the existing row bucket (160 px), and foreground uses the card
   bucket (480 px). No full-resolution downloads are added.
4. **Persistent metadata index:** `index.json` in the same folder. Each `MIEArtworkRecord`
   stores key, song IDs, album ID, provider, source URL, variant file names, dimensions, content
   hash, state (`indexed`, `downloading`, `ready`, `failed`), extracted colours, last access,
   last validation and last failure. Records remain when files are evicted; the index is the
   complete catalogue of discoverable artwork.

### Discovery and preparation

`MIEArtworkDiscoveryService` merges recent, liked, history, playlists, downloads and the full
library, deduplicated by song ID. `MIEArtworkKey` deduplicates shared album artwork by the
rewritten thumbnail URL, falling back to album or song ID.

`MIEArtworkCacheManager.register(songs:)` syncs metadata into the index and, when entries
change, starts `prepareMissing(limit:)` at utility priority. `prepareMissing`:

- is cancelled on task cancellation;
- yields when `BackgroundWorkCoordinator.shouldAllowAutomaticPrefetch()` is false (Low Power,
  thermal pressure, memory pressure);
- skips when debug offline mode is on;
- processes pending entries serially through `ArtworkCache` (dedupe/in-flight safe);
- writes each variant atomically and updates the record (`ready` or `failed` with timestamp).

Failed entries are retried after ten minutes. Metadata sync does not rescan downloads.

### Storage management and offline

- `MIEArtworkCacheConfiguration.default`: 180 MB disk budget, memory limits, serial preparation.
- `trimToBudgetIfNeeded()` evicts least-recently-used JPEG variants until under budget, then
  reconciles missing file references in the index. Metadata stays complete.
- `clearAll()` removes disk files, memory items and resets the index. It is called on demand and
  from `GlobalCacheManager` when artwork or disposable caches are cleared.
- `reconcileMissingFiles()` repairs references after manual deletion or corruption detection.
- Offline: no network retry is attempted while offline mode is set; cached artwork keeps
  rendering. Tiles without a ready bitmap render a procedural rainbow card instead of a broken
  placeholder, so an empty or partial cache still produces a full, animated mosaic.

## 4. Artwork selection

`MIEArtworkSelectionEngine.candidates(prompt:seedSongs:previewSongs:resultSongs:)` is a pure
selector. It never changes generation constraints and its output is visual only.

- Seed pool: recent → liked → history → playlist songs → downloads → full library (capped at
  240 for the mosaic; full list goes to the cache index).
- Prompt tokens boost matching artists, titles, albums and genres among seeds.
- As the engine emits preview candidates, previews interleave with recent/library anchors.
- When validated result songs exist, they come first and the mosaic resolves toward their
  artwork during the reveal window.
- Candidate loading is capped at 60 keys; the grid repeats keys when the library is small.

## 5. Rendering pipeline

`MIEArtworkMosaicEngine` is an `MTKViewDelegate`; `MIEArtworkMosaicView` is the SwiftUI wrapper.
Shaders are compiled once when the engine is created (source in `MIEShaderSource`); no shader
compilation, image decoding, or disk reads happen inside the frame callback. Image decode and
bitmap conversion run off the main thread.

Frame passes:

1. **Scene pass** (`rgba16Float` HDR target):
   - fullscreen ambient background: near-black blue base, large radial glow behind the mosaic,
     drifting haze, rainbow-tinted fill and vignette;
   - instanced rounded-rectangle tiles from one atlas texture, with per-instance centre, size,
     rotation, corner radius, alpha, brightness, blur radius, crossfade mix and two atlas slots;
   - instanced additive light sprites sampling strongly blurred artwork from the atlas, moving
     across and beyond the mosaic edges.
2. **Bloom pass** at quarter resolution: threshold/downsample → horizontal Gaussian → vertical
   Gaussian.
3. **Composite pass** to the `bgra8Unorm` drawable: scene + bloom, filmic tone curve, saturation
   lift, vignette and fine dithering.

All instance data uses `float4` fields so Swift and MSL layouts match. Tile animation state
lives on the CPU per tile and is uploaded as one instance buffer; there is no per-tile view or
render engine.

### Animation behaviour

- **Materialization:** each tile has its own delay, scatter offset, rotation, scale, blur and
  brightness ramp; it does not animate as a flattened image.
- **Mosaic:** 5 columns × 7 rows by default (configurable), square rounded tiles, compact centred
  silhouette (about 58% screen width / 52% screen height, above the prompt capsule).
- **Independent transitions:** staggered per-tile replacement crossfades with brightness/scale
  pulse; occasional foreground elevation moves a tile outside the mosaic with larger scale,
  blur, brightness and slight rotation, swaps its artwork mid-float and reintegrates.
- **Lighting:** eight artwork-derived additive sprites orbit/weave around the mosaic with
  rainbow tint and varying radius; they move past the mosaic boundary.
- **Reveal:** swaps and floats stop; tiles crossfade toward validated playlist artwork; ambient
  brightness lowers; bloom fades in the parent transition.
- **Reduce Motion / constrained rendering:** floats are disabled, drift/parallax drop to a small
  fraction, lights are fewer and slower, bloom is skipped, and frame rate is capped at 30.

## 6. Rainbow colour engine

`MIERainbowColorEngine` defines nine stops (red, orange, yellow, green, cyan, blue, indigo,
violet, magenta) with sub-maximum saturation and brightness. `phase(at:)` completes a pass in
64 seconds; colours are interpolated between neighbouring HSV stops using a smoothstep-eased
mix, and phase offsets drive different parts of the scene. The same phase feeds SwiftUI glows
and the Metal uniforms, so the input glow, intelligence symbol, ambient background, lighting
and bloom drift together. Prompt surfaces use higher intensity; loading surfaces use lower
intensity with a dark base. The engine never reads `AppTheme`/`AccentStore`.

## 7. Keyboard and input

- The input uses the native system keyboard. No private keyboard APIs, hierarchy edits or
  custom key views are used, so autocorrection, predictions, dictation, emoji, hardware
  keyboards, selection and VoiceOver remain system behaviour.
- `MIEPromptKeyboardCoordinator` observes public keyboard frame notifications and publishes
  visibility/height for layout and glow intensity.
- `MIEPromptBackgroundView` ignores the keyboard safe area and places rainbow illumination at
  the screen bottom so it shows through the translucent dark system keyboard; the foreground
  layout respects the keyboard safe area so the capsule sits just above it.
- `MIEPlaylistPromptInputView` is a capsule with dark translucent material, animated rainbow
  outer glow and border, a rainbow intelligence symbol, exact placeholder
  **"Describe Playlist…"**, native `TextField`, dictation button and submit control.
  Reduce Transparency replaces materials with solid dark fills.
- Platform limitation: public APIs cannot style individual system keys or force a specific
  predictive row appearance. The screenshot's key styling is therefore approximated by the
  dark keyboard appearance plus background illumination, not reproduced key-by-key.

## 8. Motion and depth

`MIEMotionDepthController` reads Core Motion gravity (arbitrary-Z vertical reference) and
exposes a small clamped tilt. The engine applies it to tile parallax (depth-weighted by row),
foreground tiles and light sprites, and to the background glow centre. It is disabled with
Reduce Motion, and reduced under constrained rendering.

## 9. Performance

- GPU texture atlas, instanced draws, shared HDR scene target, quarter-resolution bloom.
- Atlas uploads capped per frame; bitmap conversion off the main thread; bounded memory cache.
- Rendering stops when the view is dismantled (results shown, cancelled, failed, dismissed).
- Frame rate follows the display's maximum (up to 120 Hz) and drops to 30 under constrained
  rendering (`RenderingPolicy`: low power, thermal serious/critical, memory pressure,
  decorative animation disabled).
- Prompt/background timelines pause when `renderingPolicy.animatesDecorations` is false.
- Playback, lyrics, audio and other Listenify features are untouched; the mosaic uses its own
  Metal command queue and never blocks the audio path.

## 10. Accessibility

- Prompt title is a header; input has label "Describe playlist" and identifier
  `generate-playlist-prompt`; dictation and submit controls have labels/identifiers.
- Processing capsule exposes "Generating playlist for …" and the current stage; stage changes
  are announced once through VoiceOver when VoiceOver is running (artwork changes are not
  announced).
- Mosaic is decorative and hidden from accessibility.
- Cancel button is always reachable during processing.
- Reduce Motion, Reduce Transparency, Dynamic Type (native text styles), dark appearance, and
  safe areas are respected.

## 11. DEBUG diagnostics

Long-press-free: a small bug button appears at the top trailing edge of the processing view in
DEBUG builds only. It opens a sheet with:

- live animation state, generation lifecycle, tile count, FPS, frame time, quality, rainbow
  phase, density;
- indexed and cached artwork counts, disk usage, memory/GPU counts, hit rate, downloads,
  failures, active downloads;
- preview complete animation (restart), empty-cache preview, offline artwork mode (toggles
  cache network access), disable bloom, disable motion, density presets 4×5 / 5×7 / 6×8;
- rebuild artwork cache, clear artwork cache, simulate generation failure.

Diagnostics controls are compiled out of release builds.

## 12. Reference comparison (from the written brief)

| Brief phase | Implementation |
| --- | --- |
| A — Prompt | Rainbow blended background regions, "Create a Playlist", "WITH JUST A DESCRIPTION", glowing capsule with "Describe Playlist…" above the native keyboard. |
| B — Submission | Keyboard dismissed, submitted capsule moves to the bottom, title/subtitle and prompt background are replaced by the dark immersive view; description is retained. |
| C — Ambient preparation | Near-black background with soft blue/rainbow radial glow behind the future mosaic; prompt capsule stays visible; no spinner. |
| D — Artwork materialization | Staggered per-tile scatter, blur, brightness, scale and alpha converging to the grid; procedural rainbow cards fill gaps when no bitmap is ready. |
| E — Mosaic | 5 × 7 square rounded tiles, compact centred, independently animated. |
| F — Independent transitions | Per-tile staggered crossfades, brightness/scale pulses, occasional foreground floats outside the mosaic. |
| G — Light and bloom | Eight blurred artwork-sampled additive lights moving around/beyond the grid plus quarter-res HDR bloom. |
| H — Result reveal | Generation engine finish stops swaps/floats, resolves tiles toward validated playlist artwork for ~560 ms, then fades into the existing result UI. |

## 13. Unverified and known limitations

- **Reference video and keyboard screenshot were not available.** Visual fidelity to
  `Animation.MP4` and `Keyboard.jpg` is unverified. Layout values (mosaic size, tile count,
  capsule spacing, glow strength) are engineering estimates from the written brief and may need
  tuning after viewing the references on a device.
- **Device visual/performance testing was not completed inside this session** beyond build,
  device install, Metal shader compilation and a separate offscreen Metal harness render of the
  same shaders/passes. Real playback smoothness, thermal behaviour, memory use with a large
  library, and actual artwork appearance on the paired iPhone remain unverified.
- Native keyboard keys cannot be restyled with public APIs; exact screenshot key styling is not
  reproduced. The predictive row is the system one.
- Background library preparation is opportunistic and bounded per foreground session; iOS may
  pause it. A very large library may take several sessions to fill the disk cache completely.
  The metadata index is written in full on sync, independent of downloads.
- Automatic launch sync uses the same `BackgroundWorkCoordinator` policy as existing artwork
  prefetch; manual cache inspection is available in DEBUG diagnostics.
