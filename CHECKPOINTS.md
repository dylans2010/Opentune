
## RecommendationKit fix pass (2026-12-04)

Fixes implement `RecommendationKit/Documentation/` register (`Findings.md`): 84 U-issues / 147 FIND entries.

- Learning: origin-gated completion, reliable-skip counting, inverted `blend` plasticity, true half-life
  decay, separated confidence/magnitude, bounded count cliffs, implicit negatives, sampled negatives,
  transition/pattern decay.
- Persistence: per-scope `profiles/<scope>/learning.json` with scope validation + migration of the legacy
  file, stored+verified checksum, bounded quarantine with migration hook, fresh-snapshot model save,
  merged save (no lost updates), feedback state in the snapshot (restored on `start()`).
- Delete: `deleteAllLearning()` now purges active models and registry, so a later flush cannot resurrect them.
- Training/registry: one pass per trigger, in-actor guard, pipeline-version compatibility check against the
  pipeline constant, correct bias gradient, NaN steps leave weights untouched, diagnostics only count real passes.
- Ranking/scoring: policy applied once (`minimumConfidence`, exploration quota, novelty from signals), one
  diversity pass with order-determining scores and a relevance floor, kernel failure reported, concurrent
  retrieval with stable order, observation-based cold start, real release ordering, verified explanations.
- Feedback: O(1) dedup, exported/restored state, served recommendations noted so anti-repetition fires.
- Cache: key covers limit/exclusions/policy; empty bundles not cached; `catalogDidChange()` invalidates.
- App integration: Quick Picks merges Kit results with the engine's own (legacy fallback), opening a Kit card
  records `.selected`, player completion/skip records `.completed`/`.skipped`/`.skippedEarly`, session id and
  origin are threaded, real model version on feedback, background flush persists the profile, catalog changes
  invalidate the cache, and `isExplicit` is carried and filterable by policy.
- Build repair (pre-existing): `OpenShareSDK`'s dangling test target removed; the orphaned widget snapshot
  publisher / live-activity controller (their extension was deleted earlier) removed with their call sites,
  and the widget target dropped from `project.yml`.
- Verification: `swift test --package-path OpenTune/RecommendationKit` PASS (55 tests / 3 suites);
  app **BUILD SUCCEEDED** (arm64 simulator, no signing).
- Remaining: 853 LOC of compiled-but-unwired subsystems and the other 21 consumers stay on the legacy stack
  (migration is per surface); iOS UI was not run.

## RecommendationKit fix pass (2026-12-04)

Fixes implement the `RecommendationKit` audit register (Findings.md): 84 U-issues / 147 FIND entries.

- Learning: origin-gated completion, reliable-skip counting, inverted `blend` plasticity, true half-life
  decay, separated confidence/magnitude, bounded count cliffs, implicit negatives, sampled negatives,
  transition/pattern decay.
- Persistence: per-scope `profiles/<scope>/learning.json` with scope validation + legacy migration,
  stored+verified checksum, bounded quarantine with a migration hook, fresh-snapshot model save,
  merged save (no lost updates), feedback state in the snapshot and restored on `start()`.
- Delete: `deleteAllLearning()` purges active models and the registry, so a later flush cannot resurrect them.
- Training/registry: one pass per trigger with an in-actor guard, pipeline-version compatibility against the
  pipeline constant, correct bias gradient, NaN steps leave weights untouched, diagnostics count real passes.
- Ranking/scoring: policy applied once (`minimumConfidence`, exploration quota, novelty from signals), one
  diversity pass with order-determining scores and a relevance floor, kernel failure reported, concurrent
  retrieval with stable order, observation-based cold start, real release ordering, verified explanations.
- Feedback: O(1) dedup, exported/restored state, served recommendations noted so anti-repetition fires.
- Cache: key covers limit/exclusions/policy; empty bundles are not cached; `catalogDidChange()` invalidates.
- App integration: Quick Picks merges Kit results with the engine's own cards (legacy fallback), opening a
  Kit card records `.selected`, player completion/skip records `.completed`/`.skipped`/`.skippedEarly`, session
  id and origin are threaded, the real model version is attached, background flush persists the profile,
  catalog changes invalidate the cache, and `isExplicit` is carried and filterable by policy.
- Build repair (pre-existing): `OpenShareSDK`'s dangling test target removed; the orphaned widget snapshot
  publisher / live-activity controller (their extension was deleted earlier) removed with their call sites, and
  the widget target dropped from `project.yml`.
- Verification: `swift test --package-path OpenTune/RecommendationKit` PASS (55 tests / 3 suites); app
  **BUILD SUCCEEDED** (arm64 simulator, no signing).
- Remaining: 853 LOC of compiled-but-unwired subsystems and the other 21 consumers stay on the legacy stack
  (migration is per surface); the iOS UI was not run.
