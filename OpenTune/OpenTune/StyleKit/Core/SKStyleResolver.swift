import Foundation

// MARK: - Style resolver
//
// Deterministically merges: category overrides (mix-and-match) → per-content
// bindings → automation rules → accessibility floor. Pure — no side effects.

enum SKStyleResolver {
    /// Resolves the effective style for a context.
    /// - Parameters:
    ///   - document: the persisted store document.
    ///   - context: current playback/environment snapshot.
    ///   - manualOverride: when true, automation rules are skipped (user pin).
    static func resolve(
        document: SKStoreDocument,
        context: SKStyleContext,
        manualOverride: Bool = false
    ) -> SKResolvedStyle {
        let profiles = Dictionary(uniqueKeysWithValues: document.profiles.map { ($0.id, $0) })
        guard let activeID = document.activeProfileID,
              let base = profiles[activeID] else {
            var fallback = SKResolvedStyle()
            fallback.sourceProfileName = String(localized: "Default")
            return fallback
        }

        var resolved = SKResolvedStyle()
        resolved.sourceProfileID = activeID
        resolved.sourceProfileName = base.name

        // 1. Per-category overrides — a category can come from a different profile.
        func source(for category: SKStyleCategory) -> SKStyleProfile {
            if let overrideID = document.categoryOverrides.sources[category],
               let profile = profiles[overrideID] {
                resolved.categorySources[category] = profile.name
                return profile
            }
            return base
        }

        resolved.lyrics = source(for: .lyrics).lyrics
        resolved.player = source(for: .player).player
        resolved.theme = source(for: .theme).theme
        resolved.artwork = source(for: .artwork).artwork
        resolved.layout = source(for: .layout).layout
        resolved.typography = source(for: .typography).typography
        resolved.motion = source(for: .motion).motion
        resolved.effects = source(for: .effects).effects
        resolved.haptics = source(for: .haptics).haptics
        resolved.components = source(for: .components).components
        resolved.audioExperience = source(for: .audioExperience).audioExperience

        // 2. Per-content bindings (song → artist → album → playlist, most
        //    specific wins) — applied to the lyrics category only, where
        //    per-content styling is meaningful.
        if document.settings.adaptiveEnabled {
            if let songID = context.songID,
               let bound = boundProfile(document: document, scope: .song, category: .lyrics, contentID: songID, profiles: profiles) {
                resolved.lyrics = bound.lyrics
                resolved.categorySources[.lyrics] = bound.name
            } else if let artist = context.artist,
                      let bound = boundProfile(document: document, scope: .artist, category: .lyrics, contentID: artist, profiles: profiles) {
                resolved.lyrics = bound.lyrics
                resolved.categorySources[.lyrics] = bound.name
            } else if let album = context.album,
                      let bound = boundProfile(document: document, scope: .album, category: .lyrics, contentID: album, profiles: profiles) {
                resolved.lyrics = bound.lyrics
                resolved.categorySources[.lyrics] = bound.name
            } else if let playlist = context.playlistID,
                      let bound = boundProfile(document: document, scope: .playlist, category: .lyrics, contentID: playlist, profiles: profiles) {
                resolved.lyrics = bound.lyrics
                resolved.categorySources[.lyrics] = bound.name
            }
        }

        // 3. Automation rules — highest priority matching rule supplies the
        //    categories it names (or the whole profile). Skipped while the user
        //    holds a manual override.
        if !manualOverride, document.settings.automationEnabled {
            let matching = document.automationRules
                .filter { $0.targetProfileID != nil }
                .filter { $0.matches(context) }
                .sorted { $0.priority > $1.priority }
            if let rule = matching.first,
               let targetID = rule.targetProfileID,
               let target = profiles[targetID] {
                apply(target: target, categories: rule.categories, to: &resolved)
            }
        }

        // 4. Accessibility floor — accessibility always wins over cosmetics.
        applyAccessibilityFloor(to: &resolved, context: context)

        return resolved
    }

    private static func boundProfile(
        document: SKStoreDocument,
        scope: SKBindingScope,
        category: SKStyleCategory,
        contentID: String,
        profiles: [String: SKStyleProfile]
    ) -> SKStyleProfile? {
        guard let id = document.bindings.profileID(scope: scope, category: category, contentID: contentID) else {
            return nil
        }
        return profiles[id]
    }

    private static func apply(target: SKStyleProfile, categories: [SKStyleCategory], to resolved: inout SKResolvedStyle) {
        let applyAll = categories.isEmpty
        func include(_ c: SKStyleCategory) -> Bool { applyAll || categories.contains(c) }
        if include(.lyrics) { resolved.lyrics = target.lyrics }
        if include(.player) { resolved.player = target.player }
        if include(.theme) { resolved.theme = target.theme }
        if include(.artwork) { resolved.artwork = target.artwork }
        if include(.layout) { resolved.layout = target.layout }
        if include(.typography) { resolved.typography = target.typography }
        if include(.motion) { resolved.motion = target.motion }
        if include(.effects) { resolved.effects = target.effects }
        if include(.haptics) { resolved.haptics = target.haptics }
        if include(.components) { resolved.components = target.components }
        if include(.audioExperience) { resolved.audioExperience = target.audioExperience }
    }

    private static func applyAccessibilityFloor(to resolved: inout SKResolvedStyle, context: SKStyleContext) {
        if context.reduceMotion {
            resolved.motion.reducedAnimationMode = true
            resolved.motion.disableOptionalAnimations = true
            resolved.motion.backgroundMotion = false
            resolved.artwork.parallax.enabled = false
            resolved.artwork.motionEffects.enabled = false
            resolved.effects.layers = resolved.effects.layers.filter {
                $0.effect != .particles && $0.effect != .ripple && $0.effect != .waveDistortion
            }
        }
        if context.increaseContrast {
            resolved.theme.tokens.transparency = 0
            resolved.artwork.adaptiveContrast = true
        }
        if context.lowPowerMode {
            resolved.effects.layers = resolved.effects.layers.filter { $0.effect != .particles }
            resolved.artwork.motionEffects.enabled = false
        }
        if context.thermalState >= 3 {
            resolved.effects.layers = []
            resolved.artwork.motionEffects.enabled = false
        }
    }
}
