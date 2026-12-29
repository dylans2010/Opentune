import Combine
import Foundation

/// The exact feature flag for the Player Transitions Engine. Bundled plist
/// only; changes apply at runtime through `.featureFlagsDidChange`.
enum PTFeatureFlag {
    static let identifier = "com.listenify.PlayerTransitions.isEnabled"

    static var isEnabled: Bool {
        FeatureFlags.isEnabled(identifier)
    }
}

/// Supported customization options. Values decode additively so older saved
/// preferences keep loading after new options are added.
struct PTTransitionCustomization: Codable, Equatable, Sendable {
    var speed: Double = 1.0
    var springIntensity: Double = 0.55
    var motionIntensity: Double = 1.0
    var artworkMovement: Bool = true
    var backgroundAnimation: Bool = true
    var hapticFeedback: Bool = true
    var glassEffects: Bool = true
    var blurEffects: Bool = true

    static let `default` = PTTransitionCustomization()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case speed, springIntensity, motionIntensity, artworkMovement
        case backgroundAnimation, hapticFeedback, glassEffects, blurEffects
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1.0
        springIntensity = try c.decodeIfPresent(Double.self, forKey: .springIntensity) ?? 0.55
        motionIntensity = try c.decodeIfPresent(Double.self, forKey: .motionIntensity) ?? 1.0
        artworkMovement = try c.decodeIfPresent(Bool.self, forKey: .artworkMovement) ?? true
        backgroundAnimation = try c.decodeIfPresent(Bool.self, forKey: .backgroundAnimation) ?? true
        hapticFeedback = try c.decodeIfPresent(Bool.self, forKey: .hapticFeedback) ?? true
        glassEffects = try c.decodeIfPresent(Bool.self, forKey: .glassEffects) ?? true
        blurEffects = try c.decodeIfPresent(Bool.self, forKey: .blurEffects) ?? true
    }

    /// Keeps every value in a range the engine supports.
    var clamped: PTTransitionCustomization {
        var c = self
        c.speed = min(max(c.speed, 0.5), 1.5)
        c.springIntensity = min(max(c.springIntensity, 0), 1)
        c.motionIntensity = min(max(c.motionIntensity, 0), 1)
        return c
    }
}

/// Persisted selection: one style for both directions, or an independent
/// expansion/collapse pair in advanced mode. Unknown stored identifiers fall
/// back to Fluid.
@MainActor
final class PTTransitionPreferences: ObservableObject {
    static let shared = PTTransitionPreferences()

    static let styleKey = "playerTransitions.styleID"
    static let expandStyleKey = "playerTransitions.expandStyleID"
    static let collapseStyleKey = "playerTransitions.collapseStyleID"
    static let advancedPairKey = "playerTransitions.advancedPair"
    static let recentKey = "playerTransitions.recent"
    static let favoritesKey = "playerTransitions.favorites"
    static let customizationKey = "playerTransitions.customization"

    private static let maxRecent = 6

    private let defaults: UserDefaults

    @Published var style: PTTransitionStyle {
        didSet {
            guard style != oldValue else { return }
            defaults.set(style.rawValue, forKey: Self.styleKey)
            remember(style)
        }
    }

    @Published var expandStyle: PTTransitionStyle {
        didSet {
            guard expandStyle != oldValue else { return }
            defaults.set(expandStyle.rawValue, forKey: Self.expandStyleKey)
        }
    }

    @Published var collapseStyle: PTTransitionStyle {
        didSet {
            guard collapseStyle != oldValue else { return }
            defaults.set(collapseStyle.rawValue, forKey: Self.collapseStyleKey)
        }
    }

    @Published var advancedPair: Bool {
        didSet {
            guard advancedPair != oldValue else { return }
            defaults.set(advancedPair, forKey: Self.advancedPairKey)
        }
    }

    @Published private(set) var recentStyles: [PTTransitionStyle] {
        didSet {
            defaults.set(recentStyles.map(\.rawValue), forKey: Self.recentKey)
        }
    }

    @Published private(set) var favoriteStyles: Set<PTTransitionStyle> {
        didSet {
            defaults.set(favoriteStyles.map(\.rawValue).sorted(), forKey: Self.favoritesKey)
        }
    }

    @Published var customization: PTTransitionCustomization {
        didSet {
            guard customization != oldValue else { return }
            persistCustomization()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func style(_ key: String) -> PTTransitionStyle {
            guard let raw = defaults.string(forKey: key),
                  let parsed = PTTransitionStyle(rawValue: raw),
                  PTTransitionRegistry.isAvailable(parsed) else {
                return .fluid
            }
            return parsed
        }
        let savedStyle = style(Self.styleKey)
        self.style = savedStyle
        self.expandStyle = style(Self.expandStyleKey)
        self.collapseStyle = style(Self.collapseStyleKey)
        self.advancedPair = defaults.bool(forKey: Self.advancedPairKey)
        self.recentStyles = (defaults.stringArray(forKey: Self.recentKey) ?? [])
            .compactMap(PTTransitionStyle.init(rawValue:))
        self.favoriteStyles = Set((defaults.stringArray(forKey: Self.favoritesKey) ?? [])
            .compactMap(PTTransitionStyle.init(rawValue:)))
        if let data = defaults.data(forKey: Self.customizationKey),
           let saved = try? JSONDecoder().decode(PTTransitionCustomization.self, from: data) {
            self.customization = saved.clamped
        } else {
            self.customization = .default
        }
    }

    /// The style to use for a phase, with unavailable combinations resolved
    /// to a supported fallback.
    func effectiveStyle(for phase: PTTransitionPhase) -> PTTransitionStyle {
        let raw: PTTransitionStyle
        switch phase {
        case .expanding:
            raw = advancedPair ? expandStyle : style
        case .collapsing:
            raw = advancedPair ? collapseStyle : style
        case .expanded, .collapsed:
            raw = style
        }
        return PTTransitionRegistry.resolvedStyle(raw, customization: customization)
    }

    var currentStyleName: String {
        let pair = advancedPair && expandStyle != collapseStyle
        return pair ? "\(expandStyle.title) / \(collapseStyle.title)" : style.title
    }

    func select(_ newStyle: PTTransitionStyle, for phase: PTTransitionPhase? = nil) {
        guard let phase, advancedPair else {
            style = newStyle
            return
        }
        switch phase {
        case .expanding:
            expandStyle = newStyle
        case .collapsing:
            collapseStyle = newStyle
        case .expanded, .collapsed:
            style = newStyle
        }
    }

    func toggleFavorite(_ item: PTTransitionStyle) {
        if favoriteStyles.contains(item) {
            favoriteStyles.remove(item)
        } else {
            favoriteStyles.insert(item)
        }
    }

    func resetToDefault() {
        style = .defaultStyle
        expandStyle = .defaultStyle
        collapseStyle = .defaultStyle
        advancedPair = false
        customization = .default
        recentStyles = []
    }

    func duration(for base: Double) -> Double {
        base / min(max(customization.speed, 0.5), 1.5)
    }

    private func remember(_ item: PTTransitionStyle) {
        var next = recentStyles.filter { $0 != item }
        next.insert(item, at: 0)
        if next.count > Self.maxRecent { next = Array(next.prefix(Self.maxRecent)) }
        if next != recentStyles { recentStyles = next }
    }

    private func persistCustomization() {
        if let data = try? JSONEncoder().encode(customization.clamped) {
            defaults.set(data, forKey: Self.customizationKey)
        }
    }
}
