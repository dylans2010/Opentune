import Foundation

// MARK: - Style resolver
//
// Deterministically merges: inheritance → category overrides (mix-and-match) →
// per-content bindings → automation rules → accessibility floor. Pure — no
// side effects.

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
        let inheritance = SKStyleInheritanceEngine.resolve(
            profiles: document.profiles,
            inheritances: document.inheritances
        )
        let profiles = inheritance.profiles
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

    // MARK: Trace

    /// Names each contributor for every category. Uses the same profile set and
    /// the same rule selection as `resolve`, so the explanation matches the
    /// applied values.
    static func trace(
        document: SKStoreDocument,
        context: SKStyleContext,
        manualOverride: Bool = false
    ) -> SKResolutionTrace {
        var trace = SKResolutionTrace()
        let inheritance = SKStyleInheritanceEngine.resolve(
            profiles: document.profiles,
            inheritances: document.inheritances
        )
        let profiles = inheritance.profiles
        guard let activeID = document.activeProfileID,
              let base = profiles[activeID] else {
            trace.activeProfileName = String(localized: "Default")
            trace.notes.append(String(localized: "No active style; defaults are in use."))
            return trace
        }
        trace.activeProfileName = base.name

        if let inheritanceRecord = document.inheritances[activeID] {
            let categories = inheritanceRecord.inheritedCategories.map(\.displayName).joined(separator: ", ")
            trace.notes.append(String(localized: "Inherits \(categories) from \(profiles[inheritanceRecord.baseProfileID]?.name ?? inheritanceRecord.baseProfileID)."))
        }
        if inheritance.cycles.contains(activeID) {
            trace.notes.append(String(localized: "This style's inheritance loops; its own values are used."))
        }

        let matching = document.automationRules
            .filter { $0.targetProfileID != nil && $0.matches(context) }
            .sorted { $0.priority > $1.priority }
        let winningRule = (manualOverride || !document.settings.automationEnabled) ? nil : matching.first
        trace.winningRuleName = winningRule?.name
        if manualOverride {
            trace.notes.append(String(localized: "A manual override is active; automation is paused."))
        } else if !document.settings.automationEnabled {
            trace.notes.append(String(localized: "Automation is off in settings."))
        }

        let boundStyleName = document.settings.adaptiveEnabled
            ? boundProfileName(document: document, context: context, profiles: profiles)
            : nil

        for category in SKStyleCategory.allCases {
            var steps: [String] = []
            var sourceName = base.name
            steps.append(String(localized: "Base style: \(base.name)"))

            if inheritance.chains[activeID]?.isEmpty == false {
                steps.append(String(localized: "Inheritance chain: \(inheritance.chains[activeID]!.joined(separator: " → "))"))
            }

            if let overrideID = document.categoryOverrides.sources[category],
               let override = profiles[overrideID] {
                sourceName = override.name
                steps.append(String(localized: "Category source: \(override.name)"))
            }

            if let boundStyleName, category == .lyrics {
                sourceName = boundStyleName
                steps.append(String(localized: "Per-content style: \(boundStyleName)"))
            }

            if let winningRule,
               let targetID = winningRule.targetProfileID,
               let target = profiles[targetID],
               winningRule.categories.isEmpty || winningRule.categories.contains(category) {
                sourceName = target.name
                steps.append(String(localized: "Automation rule: \(winningRule.name) (priority \(winningRule.priority))"))
            }

            switch category {
            case .motion, .artwork, .effects:
                if context.reduceMotion {
                    steps.append(String(localized: "Accessibility floor: Reduce Motion"))
                }
                if context.lowPowerMode {
                    steps.append(String(localized: "Accessibility floor: Low Power Mode"))
                }
            case .theme:
                if context.increaseContrast {
                    steps.append(String(localized: "Accessibility floor: Increase Contrast"))
                }
            default:
                break
            }

            trace.sourceProfileNames[category] = sourceName
            trace.steps[category] = steps
        }

        if context.reduceTransparency {
            trace.notes.append(String(localized: "Reduce Transparency is on, so translucent surfaces are opaque."))
        }
        return trace
    }

    private static func boundProfileName(
        document: SKStoreDocument,
        context: SKStyleContext,
        profiles: [String: SKStyleProfile]
    ) -> String? {
        if let songID = context.songID,
           let bound = boundProfile(document: document, scope: .song, category: .lyrics, contentID: songID, profiles: profiles) {
            return bound.name
        }
        if let artist = context.artist,
           let bound = boundProfile(document: document, scope: .artist, category: .lyrics, contentID: artist, profiles: profiles) {
            return bound.name
        }
        if let album = context.album,
           let bound = boundProfile(document: document, scope: .album, category: .lyrics, contentID: album, profiles: profiles) {
            return bound.name
        }
        if let playlist = context.playlistID,
           let bound = boundProfile(document: document, scope: .playlist, category: .lyrics, contentID: playlist, profiles: profiles) {
            return bound.name
        }
        return nil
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

struct SKResolutionTrace: Sendable {
    var activeProfileName: String = ""
    var winningRuleName: String?
    var sourceProfileNames: [SKStyleCategory: String] = [:]
    var steps: [SKStyleCategory: [String]] = [:]
    var notes: [String] = []
}
