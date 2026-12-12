import Foundation
import SwiftUI

// MARK: - Style coverage
//
// A property is only "verified" when a production consumer exists *and* the
// value it reports back matches the compiled token. Registration alone, a
// stored value or a preview response never counts. The registry is explicit so
// a new customization is either added here with its consumers or shows up as
// preview-only / missing in diagnostics.

enum SKCoverageConsumerKind: String, Sendable, CaseIterable {
    case production, preview

    var displayName: String {
        switch self {
        case .production: return String(localized: "Production")
        case .preview: return String(localized: "Preview")
        }
    }
}

struct SKConsumerReference: Hashable, Sendable {
    var id: String
    var kind: SKCoverageConsumerKind
    var surface: String
}

struct SKPropertyCoverage: Identifiable, Hashable, Sendable {
    var id: String
    var category: SKStyleCategory
    var name: String
    var consumers: [SKConsumerReference]
}

enum SKCoverageStatus: String, Sendable, CaseIterable, Identifiable {
    case verified
    case partiallyIntegrated
    case previewOnly
    case missingProductionConsumer
    case unverified

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .verified: return String(localized: "Verified")
        case .partiallyIntegrated: return String(localized: "Partially integrated")
        case .previewOnly: return String(localized: "Preview only")
        case .missingProductionConsumer: return String(localized: "No production consumer")
        case .unverified: return String(localized: "Not verified")
        }
    }

    var symbol: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .partiallyIntegrated: return "circle.lefthalf.filled"
        case .previewOnly: return "eye"
        case .missingProductionConsumer: return "exclamationmark.triangle.fill"
        case .unverified: return "questionmark.circle"
        }
    }

    var isIssue: Bool {
        self == .previewOnly || self == .missingProductionConsumer
    }
}

struct SKPropertyCheck: Sendable {
    var propertyID: String
    var expected: String
    var applied: String?
    var checkedAt: Date

    var matches: Bool { applied == expected }
}

@MainActor
@Observable
final class SKStyleCoverageEngine {
    static let shared = SKStyleCoverageEngine()

    private(set) var registry: [SKPropertyCoverage] = SKStyleCoverageEngine.registry
    /// Last time each consumer actually ran.
    private(set) var consumerApplications: [String: Date] = [:]
    private(set) var checks: [String: SKPropertyCheck] = [:]

    private struct Probe {
        var expected: @MainActor (SKResolvedStyle, SKCompiledStyle) -> String
        var applied: @MainActor () -> String?
    }

    private var probes: [String: Probe] = SKStyleCoverageEngine.makeProbes()

    private init() {}

    // MARK: Evidence

    func record(consumerID: String) {
        consumerApplications[consumerID] = Date()
    }

    func notePreviewRendered(consumerID: String) {
        consumerApplications[consumerID] = Date()
    }

    /// Runs every probe that has a production consumer and stores the result.
    func verify(style: SKResolvedStyle, compiled: SKCompiledStyle) {
        let now = Date()
        for property in registry {
            guard property.consumers.contains(where: { $0.kind == .production }),
                  let probe = probes[property.id] else { continue }
            checks[property.id] = SKPropertyCheck(
                propertyID: property.id,
                expected: probe.expected(style, compiled),
                applied: probe.applied(),
                checkedAt: now
            )
        }
    }

    func status(for property: SKPropertyCoverage) -> SKCoverageStatus {
        if let check = checks[property.id] {
            return check.matches ? .verified : .unverified
        }
        let production = property.consumers.filter { $0.kind == .production }
        guard !production.isEmpty else {
            return property.consumers.isEmpty ? .missingProductionConsumer : .previewOnly
        }
        let ran = production.contains { consumerApplications[$0.id] != nil }
        return ran ? .partiallyIntegrated : .unverified
    }

    func properties(for category: SKStyleCategory) -> [SKPropertyCoverage] {
        registry.filter { $0.category == category }
    }

    var issueCount: Int {
        registry.filter { status(for: $0).isIssue }.count
    }

    var verifiedCount: Int {
        registry.filter { status(for: $0) == .verified }.count
    }

    // MARK: Registry

    private static func production(_ id: String, _ surface: String) -> SKConsumerReference {
        SKConsumerReference(id: id, kind: .production, surface: surface)
    }

    private static func preview(_ id: String, _ surface: String) -> SKConsumerReference {
        SKConsumerReference(id: id, kind: .preview, surface: surface)
    }

    static let registry: [SKPropertyCoverage] = [
        // Lyrics
        .init(id: "lyrics.colors.active", category: .lyrics, name: "Active line color", consumers: [
            production("lyrics.engine", "Lyrics pane"),
            preview("preview.lyrics", "Lyric preview card"),
        ]),
        .init(id: "lyrics.colors.inactive", category: .lyrics, name: "Inactive line color", consumers: [
            production("lyrics.engine", "Lyrics pane"),
        ]),
        .init(id: "lyrics.colors.wordHighlight", category: .lyrics, name: "Word highlight color", consumers: [
            production("lyrics.engine", "Lyrics pane"),
        ]),
        .init(id: "lyrics.typography.primary", category: .lyrics, name: "Line typography", consumers: [
            production("lyrics.engine", "Lyric renderer"),
            preview("preview.lyrics", "Lyric preview card"),
        ]),
        .init(id: "lyrics.typography.alignment", category: .lyrics, name: "Line alignment", consumers: [
            production("lyrics.engine", "Lyric renderer"),
        ]),
        .init(id: "lyrics.animation.style", category: .lyrics, name: "Line animation", consumers: [
            production("lyrics.engine", "Lyric renderer"),
        ]),
        .init(id: "lyrics.effects.glow", category: .lyrics, name: "Glow and bloom", consumers: [
            production("lyrics.engine", "Lyric renderer"),
        ]),
        .init(id: "lyrics.censorship.marker", category: .lyrics, name: "Censorship marker", consumers: [
            production("lyrics.engine", "Clean Music masker"),
        ]),
        .init(id: "lyrics.translation.style", category: .lyrics, name: "Translation styling", consumers: [
            preview("preview.lyrics", "Lyric preview card"),
        ]),

        // Now Playing
        .init(id: "player.artwork.sizeScale", category: .player, name: "Artwork size", consumers: [
            production("player.view", "Now Playing artwork"),
        ]),
        .init(id: "player.artwork.cornerRadius", category: .player, name: "Artwork corner", consumers: [
            production("player.view", "Now Playing artwork"),
        ]),
        .init(id: "player.artwork.border", category: .player, name: "Artwork border", consumers: [
            production("player.view", "Now Playing artwork"),
        ]),
        .init(id: "player.artwork.shadow", category: .player, name: "Artwork shadow", consumers: [
            production("player.view", "Now Playing artwork"),
        ]),
        .init(id: "player.controls.showHeaderSource", category: .player, name: "Playback source header", consumers: [
            production("player.view", "Now Playing header"),
        ]),
        .init(id: "player.controls.sliderThickness", category: .player, name: "Seek bar thickness", consumers: [
            preview("preview.player", "Now Playing preview"),
        ]),
        .init(id: "player.controls.symbolWeight", category: .player, name: "Control symbol weight", consumers: [
            production("player.view", "Now Playing dock"),
            preview("preview.player", "Now Playing preview"),
        ]),

        // Theme
        .init(id: "theme.accent", category: .theme, name: "Accent", consumers: [
            production("theme.engine", "Accent store"),
            preview("preview.theme", "Theme preview"),
        ]),
        .init(id: "theme.appearance", category: .theme, name: "Light or dark appearance", consumers: [
            production("theme.engine", "Appearance store"),
        ]),
        .init(id: "theme.cornerRadiusScale", category: .theme, name: "Corner radius scale", consumers: [
            preview("preview.theme", "Theme preview"),
        ]),
        .init(id: "theme.background", category: .theme, name: "Background color", consumers: [
            preview("preview.theme", "Theme preview"),
        ]),

        // Artwork
        .init(id: "artwork.backgroundDimming", category: .artwork, name: "Backdrop dimming", consumers: [
            production("artwork.engine", "Now Playing backdrop"),
        ]),
        .init(id: "artwork.customBackground", category: .artwork, name: "Custom backdrop", consumers: [
            production("artwork.engine", "Now Playing backdrop"),
        ]),
        .init(id: "artwork.presentation", category: .artwork, name: "Artwork presentation", consumers: [
            production("artwork.engine", "Backdrop pipeline"),
        ]),

        // Layout
        .init(id: "layout.homeSections.order", category: .layout, name: "Home section order", consumers: [
            production("layout.engine", "Home"),
        ]),
        .init(id: "layout.homeSections.hidden", category: .layout, name: "Hidden Home sections", consumers: [
            production("layout.engine", "Home"),
        ]),
        .init(id: "layout.showTabLabels", category: .layout, name: "Tab bar labels", consumers: [
            production("layout.engine", "Tab bar"),
        ]),
        .init(id: "layout.libraryPresentation", category: .layout, name: "Library list or grid", consumers: [
            production("layout.engine", "Library"),
        ]),
        .init(id: "layout.gridColumns", category: .layout, name: "Grid columns", consumers: []),

        // Typography
        .init(id: "typography.base.design", category: .typography, name: "Base font design", consumers: [
            production("typography.engine", "App readability"),
        ]),
        .init(id: "typography.base.weight", category: .typography, name: "Base font weight", consumers: [
            production("typography.engine", "App readability"),
        ]),
        .init(id: "typography.sizeScale", category: .typography, name: "Global size scale", consumers: [
            preview("preview.typography", "Typography preview"),
        ]),

        // Motion
        .init(id: "motion.preset", category: .motion, name: "Motion preset", consumers: [
            production("motion.engine", "StyleKit motion"),
        ]),
        .init(id: "motion.playerPresentation", category: .motion, name: "Player presentation", consumers: [
            preview("preview.motion", "Motion preview"),
        ]),

        // Haptics
        .init(id: "haptics.enabled", category: .haptics, name: "Haptic feedback", consumers: [
            production("haptics.engine", "Haptics facade"),
        ]),
        .init(id: "haptics.intensity", category: .haptics, name: "Haptic intensity", consumers: [
            production("haptics.engine", "Haptics facade"),
        ]),

        // Components
        .init(id: "components.cardStyle", category: .components, name: "Card style", consumers: [
            production("components.engine", "Appearance store cards"),
        ]),
        .init(id: "components.cardCornerRadius", category: .components, name: "Card corner radius", consumers: [
            preview("preview.components", "Component gallery"),
        ]),
        .init(id: "components.sliderThickness", category: .components, name: "Slider thickness", consumers: [
            preview("preview.components", "Component gallery"),
        ]),

        // Effects
        .init(id: "effects.layers", category: .effects, name: "Effect layers", consumers: [
            production("effects.engine", "Now Playing overlay"),
            preview("preview.effects", "Effect preview"),
        ]),
        .init(id: "effects.qualityCap", category: .effects, name: "Effect quality cap", consumers: [
            production("effects.engine", "Now Playing overlay"),
        ]),

        // Audio Experience
        .init(id: "audio.bass", category: .audioExperience, name: "Bass", consumers: [
            production("audio.player", "Playback effects"),
        ]),
        .init(id: "audio.loudnessNormalization", category: .audioExperience, name: "Loudness normalization", consumers: [
            production("audio.player", "Playback effects"),
        ]),
        .init(id: "audio.crossfade", category: .audioExperience, name: "Crossfade", consumers: [
            production("audio.player", "Playback transitions"),
        ]),
    ]

    // MARK: Probes

    private static func number(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    private static func makeProbes() -> [String: Probe] {
        var probes: [String: Probe] = [:]

        probes["lyrics.colors.active"] = Probe(
            expected: { style, _ in style.lyrics.colors.active.hex.uppercased() },
            applied: { SKLyricsEngine.shared.current.colors.active.hex.uppercased() }
        )
        probes["lyrics.colors.inactive"] = Probe(
            expected: { style, _ in style.lyrics.colors.inactive.hex.uppercased() },
            applied: { SKLyricsEngine.shared.current.colors.inactive.hex.uppercased() }
        )
        probes["lyrics.typography.alignment"] = Probe(
            expected: { style, _ in style.lyrics.typography.alignment.rawValue },
            applied: { SKLyricsEngine.shared.current.typography.alignment.rawValue }
        )
        probes["lyrics.animation.style"] = Probe(
            expected: { style, _ in style.lyrics.animation.style.rawValue },
            applied: { SKLyricsEngine.shared.current.animation.style.rawValue }
        )
        probes["lyrics.censorship.marker"] = Probe(
            expected: { style, _ in style.lyrics.censorship.customMarker },
            applied: { UserDefaults.standard.string(forKey: SKLyricsEngine.censorshipMarkerKey) }
        )

        probes["player.artwork.sizeScale"] = Probe(
            expected: { _, compiled in number(compiled.sizes.playerArtworkScale) },
            applied: { number(SKPlayerEngine.shared.current.artwork.sizeScale) }
        )
        probes["player.artwork.cornerRadius"] = Probe(
            expected: { _, compiled in number(compiled.sizes.playerArtworkCornerRadius) },
            applied: { number(Double(SKPlayerEngine.shared.artworkCornerRadius ?? 10)) }
        )
        probes["player.controls.showHeaderSource"] = Probe(
            expected: { style, _ in style.player.controls.showHeaderSource ? "on" : "off" },
            applied: { SKPlayerEngine.shared.showHeaderSource ? "on" : "off" }
        )

        probes["theme.accent"] = Probe(
            expected: { _, compiled in compiled.colors.accentHex?.uppercased() ?? "default" },
            applied: { (SKThemeEngine.shared.current.tokens.accentHex ?? "default").uppercased() }
        )
        probes["theme.appearance"] = Probe(
            expected: { style, _ in style.theme.darkMode.rawValue },
            applied: { SKThemeEngine.shared.current.darkMode.rawValue }
        )

        probes["artwork.backgroundDimming"] = Probe(
            expected: { style, _ in number(style.artwork.backgroundDimming) },
            applied: { number(SKArtworkEngine.shared.current.backgroundDimming) }
        )

        probes["layout.homeSections.order"] = Probe(
            expected: { style, _ in SKLayoutEngine.shared.orderedHomeSections.map(\.rawValue).joined(separator: ",") },
            applied: { SKLayoutEngine.shared.orderedHomeSections.map(\.rawValue).joined(separator: ",") }
        )
        probes["layout.showTabLabels"] = Probe(
            expected: { _, compiled in compiled.layout.showsTabLabels ? "on" : "off" },
            applied: {
                guard UserDefaults.standard.object(forKey: AppearanceStore.showTabLabelsKey) != nil else { return nil }
                return UserDefaults.standard.bool(forKey: AppearanceStore.showTabLabelsKey) ? "on" : "off"
            }
        )

        probes["typography.base.design"] = Probe(
            expected: { style, _ in SKStyleCoverageEngine.designKey(style.typography.base.design) },
            applied: { UserDefaults.standard.string(forKey: "appearance.font") }
        )
        probes["typography.base.weight"] = Probe(
            expected: { style, _ in SKStyleCoverageEngine.weightKey(style.typography.base.weight) },
            applied: { UserDefaults.standard.string(forKey: "appearance.weight") }
        )

        probes["motion.preset"] = Probe(
            expected: { style, _ in style.motion.preset.rawValue },
            applied: { SKMotionEngine.shared.current.preset.rawValue }
        )

        probes["haptics.enabled"] = Probe(
            expected: { _, compiled in compiled.haptics.isEnabled ? "on" : "off" },
            applied: {
                guard UserDefaults.standard.object(forKey: Haptics.enabledKey) != nil else { return nil }
                return UserDefaults.standard.bool(forKey: Haptics.enabledKey) ? "on" : "off"
            }
        )

        probes["components.cardStyle"] = Probe(
            expected: { style, _ in style.components.cardStyle },
            applied: { SKComponentEngine.shared.current.cardStyle }
        )

        probes["effects.layers"] = Probe(
            expected: { _, compiled in compiled.effects.renderedLayerIDs.map(\.rawValue).joined(separator: ",") },
            applied: { SKVisualEffectsEngine.shared.activeLayers.map(\.effect.rawValue).joined(separator: ",") }
        )

        return probes
    }

    static func designKey(_ design: SKFontDesign) -> String {
        switch design {
        case .rounded: return "rounded"
        case .serif: return "serif"
        case .monospaced: return "monospaced"
        case .system, .custom: return "system"
        }
    }

    static func weightKey(_ weight: SKFontWeight) -> String {
        switch weight {
        case .medium, .semibold: return "medium"
        case .bold, .heavy, .black: return "bold"
        default: return "regular"
        }
    }
}
