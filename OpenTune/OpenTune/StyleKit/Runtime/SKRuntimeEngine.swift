import Foundation
import SwiftUI
import UIKit

// MARK: - Runtime engine
//
// The authoritative application layer for a resolved style. It compiles the
// style into tokens, finds the categories that really changed, pushes only
// those categories to their registered production consumers, and records what
// was applied. Navigation, playback, sheets and the queue are untouched: only
// the consumers for dirty categories run.

enum SKInvalidationReason: String, Sendable, CaseIterable, Identifiable {
    case launch, profile, category, context, artwork, automation,
         importStyle, reset, undo, recovery, manual

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .launch: return String(localized: "Launch")
        case .profile: return String(localized: "Style switch")
        case .category: return String(localized: "Category edit")
        case .context: return String(localized: "Context change")
        case .artwork: return String(localized: "Artwork color")
        case .automation: return String(localized: "Automation")
        case .importStyle: return String(localized: "Import")
        case .reset: return String(localized: "Reset")
        case .undo: return String(localized: "Undo")
        case .recovery: return String(localized: "Recovery")
        case .manual: return String(localized: "Manual reapply")
        }
    }
}

struct SKRuntimeInvalidation: Hashable, Sendable {
    var reason: SKInvalidationReason
    var categories: Set<SKStyleCategory>
    var date: Date
}

/// What resolution was based on. Kept in the snapshot so diagnostics and the
/// inspector can explain the current values without re-reading the document.
struct SKRuntimeConfiguration: Hashable, Sendable {
    var activeProfileID: String?
    var profileName: String
    var adaptiveEnabled: Bool
    var automationEnabled: Bool
    var manualOverrideUntil: Date?
    var documentHash: UInt64

    static let empty = SKRuntimeConfiguration(
        activeProfileID: nil,
        profileName: "",
        adaptiveEnabled: true,
        automationEnabled: true,
        manualOverrideUntil: nil,
        documentHash: 0
    )
}

/// The state the app is currently rendering.
struct SKRuntimeSnapshot: Sendable {
    var revision = 0
    var profileName = ""
    var style = SKResolvedStyle()
    var compiled = SKCompiledStyle.initial
    var invalidated: Set<SKStyleCategory> = Set(SKStyleCategory.allCases)
    var appliedConsumerIDs: [String] = []
    var appliedAt = Date(timeIntervalSince1970: 0)
    var usedRecovery = false

    var isFresh: Bool { revision > 0 }
}

/// One production surface that consumes a category.
struct SKRuntimeConsumer {
    var id: String
    var category: SKStyleCategory
    var surface: String
    var apply: @MainActor (SKRuntimeSnapshot) -> Void
}

/// Rebuild triggers: editing one category also needs its dependants applied.
struct SKRuntimeDependencyGraph: Hashable, Sendable {
    var edges: [SKStyleCategory: Set<SKStyleCategory>] = [:]

    static let shared = SKRuntimeDependencyGraph(edges: [
        .theme: [.components, .layout],
        .typography: [.lyrics, .components],
        .motion: [.effects, .player],
        .layout: [.components],
        .components: [.player],
        .artwork: [.player],
    ])

    func expand(_ categories: Set<SKStyleCategory>) -> Set<SKStyleCategory> {
        var result = categories
        var queue = Array(categories)
        while let next = queue.popLast() {
            for dependent in edges[next] ?? [] where !result.contains(dependent) {
                result.insert(dependent)
                queue.append(dependent)
            }
        }
        return result
    }
}

struct SKRuntimeTransaction {
    let reason: SKInvalidationReason
    let startedAt = Date()
    private(set) var categories: Set<SKStyleCategory> = []

    init(reason: SKInvalidationReason) {
        self.reason = reason
    }

    mutating func invalidate(_ category: SKStyleCategory) {
        categories.insert(category)
    }

    mutating func invalidateAll() {
        categories = Set(SKStyleCategory.allCases)
    }
}

// MARK: - Capabilities

struct SKRuntimeCapability: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var isSupported: Bool
    var detail: String
}

@MainActor
@Observable
final class SKRuntimeCapabilityRegistry {
    private(set) var all: [SKRuntimeCapability] = []

    func refresh() {
        all = [
            SKRuntimeCapability(
                id: "haptics.engine",
                title: "Custom haptic sequences",
                isSupported: SKHapticsEngine.shared.supportsHapticEngine,
                detail: SKHapticsEngine.shared.supportsHapticEngine
                    ? String(localized: "This device plays custom haptic patterns.")
                    : String(localized: "This device has no haptic engine; preset feedback only.")
            ),
            SKRuntimeCapability(
                id: "effects.metal",
                title: "Metal shader effects",
                isSupported: SKCompatibilityEngine.shared.supportsMetalShaders,
                detail: SKCompatibilityEngine.shared.supportsMetalShaders
                    ? String(localized: "Shader layers render on the GPU.")
                    : String(localized: "Shader layers are not available; StyleKit uses SwiftUI layers only.")
            ),
            SKRuntimeCapability(
                id: "materials.transparency",
                title: "Translucent materials",
                isSupported: !UIAccessibility.isReduceTransparencyEnabled,
                detail: UIAccessibility.isReduceTransparencyEnabled
                    ? String(localized: "Reduce Transparency is on, so surfaces are opaque.")
                    : String(localized: "Translucent materials are drawn as configured.")
            ),
            SKRuntimeCapability(
                id: "motion.decorative",
                title: "Decorative motion",
                isSupported: !UIAccessibility.isReduceMotionEnabled,
                detail: UIAccessibility.isReduceMotionEnabled
                    ? String(localized: "Reduce Motion is on, so decorative motion is off.")
                    : String(localized: "Decorative motion follows the style's motion setting.")
            ),
        ]
    }

    func capability(_ id: String) -> SKRuntimeCapability? {
        all.first { $0.id == id }
    }
}

// MARK: - Engine

@MainActor
@Observable
final class SKRuntimeEngine {
    static let shared = SKRuntimeEngine()

    private(set) var snapshot = SKRuntimeSnapshot()
    private(set) var configuration = SKRuntimeConfiguration.empty
    private(set) var lastInvalidation: SKRuntimeInvalidation?
    private(set) var lastApplyDuration: TimeInterval = 0
    private(set) var recoveryCount = 0

    let capabilities = SKRuntimeCapabilityRegistry()
    let dependencies = SKRuntimeDependencyGraph.shared

    private var consumers: [SKRuntimeConsumer] = []
    private var observers: [UUID: @MainActor (SKRuntimeSnapshot) -> Void] = [:]
    private var lastCategoryHashes: [SKStyleCategory: UInt64] = [:]
    private var artworkColor: Color?
    private var bootstrapped = false

    private init() {}

    // MARK: Registration

    func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        capabilities.refresh()

        register(SKRuntimeConsumer(id: "lyrics.engine", category: .lyrics,
                                   surface: "Lyrics pane and lyric renderer") { [weak self] snapshot in
            SKLyricsEngine.shared.apply(snapshot.style.lyrics, artworkColor: self?.artworkColor)
        })
        register(SKRuntimeConsumer(id: "theme.engine", category: .theme,
                                   surface: "Accent and appearance") { snapshot in
            SKThemeEngine.shared.apply(snapshot.style.theme)
        })
        register(SKRuntimeConsumer(id: "artwork.engine", category: .artwork,
                                   surface: "Now Playing backdrop") { snapshot in
            SKArtworkEngine.shared.apply(snapshot.style.artwork)
        })
        register(SKRuntimeConsumer(id: "layout.engine", category: .layout,
                                   surface: "Home, Library and tab bar") { snapshot in
            SKLayoutEngine.shared.apply(snapshot.style.layout)
        })
        register(SKRuntimeConsumer(id: "typography.engine", category: .typography,
                                   surface: "App typography") { snapshot in
            SKTypographyEngine.shared.apply(snapshot.style.typography)
        })
        register(SKRuntimeConsumer(id: "motion.engine", category: .motion,
                                   surface: "StyleKit motion") { snapshot in
            SKMotionEngine.shared.apply(snapshot.style.motion)
        })
        register(SKRuntimeConsumer(id: "haptics.engine", category: .haptics,
                                   surface: "Haptics facade") { snapshot in
            SKHapticsEngine.shared.apply(snapshot.style.haptics)
        })
        register(SKRuntimeConsumer(id: "components.engine", category: .components,
                                   surface: "Cards and controls") { snapshot in
            SKComponentEngine.shared.apply(snapshot.style.components)
        })
        register(SKRuntimeConsumer(id: "effects.engine", category: .effects,
                                   surface: "Effect overlays") { snapshot in
            SKVisualEffectsEngine.shared.apply(snapshot.style.effects)
        })
    }

    func register(_ consumer: SKRuntimeConsumer) {
        consumers.removeAll { $0.id == consumer.id }
        consumers.append(consumer)
    }

    func removeConsumer(id: String) {
        consumers.removeAll { $0.id == id }
    }

    var registeredSurfaces: [String] {
        consumers.map { "\($0.id): \($0.surface)" }
    }

    // MARK: Observation

    @discardableResult
    func observe(_ handler: @escaping @MainActor (SKRuntimeSnapshot) -> Void) -> UUID {
        let id = UUID()
        observers[id] = handler
        if snapshot.isFresh { handler(snapshot) }
        return id
    }

    func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    // MARK: Apply

    /// Applies a resolved style. Only categories whose compiled values changed
    /// (plus their dependants) reach a consumer. `audio` is the host bridge to
    /// the live player, so the engine never keeps its own player reference.
    func apply(
        style: SKResolvedStyle,
        context: SKStyleContext,
        configuration: SKRuntimeConfiguration,
        reason: SKInvalidationReason,
        artworkColor: Color?,
        audio: @MainActor (SKAudioExperienceStyle) -> Void
    ) {
        bootstrap()
        self.artworkColor = artworkColor
        let started = Date()
        let compiled = SKStyleCompiler.compile(style, context: context)
        SKDesignTokenEngine.shared.update(compiled)

        var dirty: Set<SKStyleCategory>
        if !snapshot.isFresh || reason == .launch || reason == .recovery {
            dirty = Set(SKStyleCategory.allCases)
        } else {
            dirty = Set(SKStyleCategory.allCases.filter { lastCategoryHashes[$0] != compiled.categoryHashes[$0] })
            dirty = dependencies.expand(dirty)
        }

        guard !dirty.isEmpty else {
            lastInvalidation = SKRuntimeInvalidation(reason: reason, categories: [], date: Date())
            lastApplyDuration = Date().timeIntervalSince(started)
            return
        }

        var pending = snapshot
        pending.style = style
        pending.compiled = compiled
        pending.profileName = configuration.profileName
        pending.invalidated = dirty

        var applied: [String] = []
        for consumer in consumers where dirty.contains(consumer.category) {
            consumer.apply(pending)
            applied.append(consumer.id)
            SKStyleCoverageEngine.shared.record(consumerID: consumer.id)
        }
        if dirty.contains(.audioExperience) {
            audio(style.audioExperience)
            applied.append("audio.player")
            SKStyleCoverageEngine.shared.record(consumerID: "audio.player")
        }

        var next = pending
        next.revision = snapshot.revision + 1
        next.appliedConsumerIDs = applied
        next.appliedAt = Date()
        snapshot = next
        self.configuration = configuration
        lastCategoryHashes = compiled.categoryHashes
        lastInvalidation = SKRuntimeInvalidation(reason: reason, categories: dirty, date: next.appliedAt)
        lastApplyDuration = Date().timeIntervalSince(started)

        SKStyleCoverageEngine.shared.verify(style: style, compiled: compiled)
        for handler in observers.values { handler(next) }
    }

    func noteRecovery() {
        recoveryCount += 1
    }
}

// MARK: - Recovery

/// Rolls the app back to the last known good document when a style cannot be
/// applied. The store already prefers last-known-good on load; this is the
/// in-session path used by diagnostics and the emergency reset.
@MainActor
@Observable
final class SKRuntimeRecoveryManager {
    static let shared = SKRuntimeRecoveryManager()

    private(set) var lastRecoveryAt: Date?
    private(set) var attempts = 0

    private init() {}

    @discardableResult
    func recoverFromLastKnownGood() -> Bool {
        attempts += 1
        guard SKStyleManager.shared.restoreLastKnownGood() else { return false }
        lastRecoveryAt = Date()
        SKRuntimeEngine.shared.noteRecovery()
        return true
    }
}
