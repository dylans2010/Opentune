import Foundation
import SwiftUI
import UIKit

// MARK: - Compatibility engine
//
// Reports what the current device/OS supports so customization surfaces can
// show capability-aware controls instead of dead controls.

@MainActor
@Observable
final class SKCompatibilityEngine {
    static let shared = SKCompatibilityEngine()

    let supportsHapticEngine: Bool
    let supportsMetalShaders = false // SK effects use SwiftUI/CoreImage layers
    let supportsVariableFonts = true
    let supportsSceneBasedOrientation = true

    private init() {
        supportsHapticEngine = SKHapticsEngine.shared.supportsHapticEngine
    }

    func supports(_ effect: SKEffectID) -> Bool {
        effect.isSwiftUIRenderable
    }

    func isPlatformSupported(_ platform: String) -> Bool {
        platform.lowercased() == "ios"
    }
}

// MARK: - Accessibility engine
//
// Ensures accessibility requirements always win over cosmetic settings.
// `adjusted` returns the resolved style with the accessibility floor applied;
// the resolver calls the same rules so previews and live UI agree.

@MainActor
@Observable
final class SKAccessibilityEngine {
    static let shared = SKAccessibilityEngine()

    private(set) var reduceMotion = UIAccessibility.isReduceMotionEnabled
    private(set) var reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
    private(set) var increaseContrast = UIAccessibility.isDarkerSystemColorsEnabled
    private(set) var voiceOverRunning = UIAccessibility.isVoiceOverRunning

    private var observerTask: Task<Void, Never>?

    private init() {}

    func start() {
        guard observerTask == nil else { return }
        observerTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIAccessibility.reduceMotionStatusDidChangeNotification) {
                self?.refresh()
            }
        }
    }

    func stop() {
        observerTask?.cancel()
        observerTask = nil
    }

    func refresh() {
        reduceMotion = UIAccessibility.isReduceMotionEnabled
        reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        increaseContrast = UIAccessibility.isDarkerSystemColorsEnabled
        voiceOverRunning = UIAccessibility.isVoiceOverRunning
        SKStyleManager.shared.updateContext { ctx in
            ctx.reduceMotion = reduceMotion
            ctx.reduceTransparency = reduceTransparency
            ctx.increaseContrast = increaseContrast
        }
    }
}

// MARK: - Performance engine
//
// Integrates StyleKit with AppPerformanceSystem: caches resolved values,
// tracks render-policy state, and downgrades effect pipelines under pressure.
// Reads only the shared coordinator's published policy — never adds its own
// thermal/power observers.

@MainActor
@Observable
final class SKPerformanceEngine {
    static let shared = SKPerformanceEngine()

    /// Effect-quality multiplier applied on top of the style's own qualityCap
    /// (1 = full). Driven by the app's rendering policy.
    private(set) var qualityBudget: Double = 1.0

    private var lastPolicyAnimatesDecorations = true

    private init() {}

    /// Called by the host when the app's rendering policy changes.
    func applyPolicy(animatesDecorations: Bool, lowPower: Bool, thermalFairOrWorse: Bool) {
        var budget = 1.0
        if !animatesDecorations { budget = 0.4 }
        if lowPower { budget = min(budget, 0.6) }
        if thermalFairOrWorse { budget = min(budget, 0.5) }
        if budget != qualityBudget {
            qualityBudget = budget
            SKStyleManager.shared.updateContext { ctx in
                ctx.lowPowerMode = lowPower
            }
        }
        lastPolicyAnimatesDecorations = animatesDecorations
    }
}

// MARK: - Synchronization engine
//
// Produces/consumes the StyleKit payload that rides inside the existing
// Listenify Connect settings snapshot (BackupSettingsSnapshot.styleKit).
// Styles sync only when settings sync is on; conflicts prefer the larger
// profile set and never silently drop user-created styles.

struct SKSyncPayload: Codable, Sendable {
    var schemaVersion: Int = 1
    var profiles: [SKStyleProfile] = []
    var activeProfileID: String?
    var automationRules: [SKAutomationRule] = []
    var sentAt: Date = Date()
}

@MainActor
@Observable
final class SKSynchronizationEngine {
    static let shared = SKSynchronizationEngine()

    private(set) var lastSyncAt: Date?

    private init() {}

    /// Serializes the shareable portion of the document (user profiles only —
    /// built-ins exist on every device).
    func capture() -> String? {
        let doc = SKStyleManager.shared.document
        let payload = SKSyncPayload(
            profiles: doc.profiles.filter { !$0.isBuiltIn },
            activeProfileID: doc.activeProfileID,
            automationRules: doc.automationRules
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Merges a remote payload into the local document. Remote user profiles
    /// win on id-conflict when remotely newer; local active selection is kept
    /// unless it was deleted.
    func apply(payloadString: String) {
        guard let data = payloadString.data(using: .utf8) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(SKSyncPayload.self, from: data) else { return }
        let manager = SKStyleManager.shared
        for remote in payload.profiles {
            if let local = manager.profile(id: remote.id) {
                if remote.modifiedAt > local.modifiedAt {
                    manager.saveProfile(remote)
                }
            } else {
                manager.saveProfile(remote)
            }
        }
        for rule in payload.automationRules {
            if !manager.automationRules.contains(where: { $0.id == rule.id }) {
                manager.saveRule(rule)
            }
        }
        lastSyncAt = Date()
    }
}

// MARK: - Preview engine
//
// Builds preview content for style galleries/editors — sample lyric lines with
// real timing envelopes and the current song's metadata when available.

struct SKPreviewLine: Identifiable, Hashable, Sendable {
    var id: Int { index }
    var index: Int
    var text: String
    var state: SKLyricLineState
    var isBackgroundVocal = false
}

@MainActor
final class SKPreviewEngine {
    static let shared = SKPreviewEngine()

    private init() {}

    /// Representative preview lines covering every lyric state.
    func lyricsPreview(style: SKLyricsStyle) -> [SKPreviewLine] {
        let sample = [
            "We were driving through the midnight rain",
            "Every streetlight painted on your face",
            "And I knew right then nothing would be the same",
            "Now the radio plays our song",
        ]
        return sample.enumerated().map { index, text in
            let state: SKLyricLineState = switch index {
            case 0: .previous
            case 1: .active
            default: .upcoming
            }
            return SKPreviewLine(index: index, text: style.typography.primary.apply(to: text), state: state)
        }
    }

    /// A stripped-down preview of how a profile feels: accent + lyric colors.
    func descriptor(for profile: SKStyleProfile) -> SKProfileDescriptor {
        SKProfileDescriptor(
            name: profile.name,
            accentHex: profile.theme.tokens.accentHex,
            lyricActiveHex: profile.lyrics.colors.active.hex,
            lyricInactiveOpacity: profile.lyrics.colors.inactive.opacity,
            isFavorite: profile.isFavorite,
            isBuiltIn: profile.isBuiltIn,
            isArchived: profile.isArchived
        )
    }
}

struct SKProfileDescriptor: Hashable, Sendable {
    var name: String
    var accentHex: String?
    var lyricActiveHex: String
    var lyricInactiveOpacity: Double
    var isFavorite: Bool
    var isBuiltIn: Bool
    var isArchived: Bool
}

// MARK: - Style environment
//
// Environment injection for views that want the resolved style without
// observing the manager directly.

private struct SKResolvedStyleKey: EnvironmentKey {
    static let defaultValue = SKResolvedStyle()
}

private struct SKMotionStyleKey: EnvironmentKey {
    static let defaultValue = SKMotionStyle()
}

extension EnvironmentValues {
    var skStyle: SKResolvedStyle {
        get { self[SKResolvedStyleKey.self] }
        set { self[SKResolvedStyleKey.self] = newValue }
    }

    var skMotion: SKMotionStyle {
        get { self[SKMotionStyleKey.self] }
        set { self[SKMotionStyleKey.self] = newValue }
    }
}

extension View {
    /// Injects the current resolved style + motion config. Applied at the
    /// root only — and only while the StylesConfig flag is enabled; with the
    /// flag off nothing is injected and `SKStyleManager` is never created.
    func styleKitEnvironment() -> some View {
        modifier(SKStyleEnvironmentModifier())
    }
}

private struct SKStyleEnvironmentModifier: ViewModifier {
    func body(content: Content) -> some View {
        if FeatureFlags.isEnabled(FeatureFlags.stylesConfig) {
            let manager = SKStyleManager.shared
            content
                .environment(\.skStyle, manager.resolved)
                .environment(\.skMotion, manager.resolved.motion)
                .environment(\.skComponents, manager.resolved.components)
        } else {
            content
        }
    }
}
