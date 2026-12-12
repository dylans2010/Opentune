import SwiftUI

/// Single boundary every production surface uses before touching experimental
/// StyleKit runtime objects. Reading this type never initializes StyleKit.
enum StyleKitRuntimeGate {
    static var isEnabled: Bool {
        FeatureFlags.isEnabled(FeatureFlags.stylesConfig)
    }
}

struct StyleKitNavigationRegistration: ViewModifier {
    func body(content: Content) -> some View {
        if StyleKitRuntimeGate.isEnabled {
            content.navigationDestination(for: SKDestination.self) { destination in
                SKDestinationView(destination: destination)
            }
        } else {
            content
        }
    }
}

extension View {
    /// Registers experimental StyleKit routes only while the feature is on.
    func styleKitNavigationRegistration() -> some View {
        modifier(StyleKitNavigationRegistration())
    }
}

/// Production-default views of style values. When the experimental feature is
/// off these return independent stock values without evaluating any StyleKit
/// singleton; when it is on they read the live engines.
@MainActor
enum ProductionStyleValues {
    private static let stockPlayer = SKPlayerStyle()
    private static let stockArtwork = SKArtworkStyle()
    private static let stockLayout = SKLayoutStyle()

    static var player: SKPlayerStyle {
        StyleKitRuntimeGate.isEnabled ? SKPlayerEngine.shared.current : stockPlayer
    }

    static func artworkScale(isPlaying: Bool) -> CGFloat {
        guard StyleKitRuntimeGate.isEnabled else {
            return (isPlaying ? stockPlayer.artwork.playingScale : stockPlayer.artwork.pausedScale)
                * stockPlayer.artwork.sizeScale
        }
        return SKPlayerEngine.shared.artworkScale(isPlaying: isPlaying)
    }

    static var artworkCornerRadius: CGFloat? {
        player.artwork.cornerRadius.map { CGFloat($0) }
    }

    static var artworkAspectRatio: CGFloat { player.artwork.aspect.ratio }
    static var artworkBorder: SKBorderSpec { player.artwork.border }

    static var artworkShadowColor: Color { player.artwork.shadow.color }
    static var artworkShadowRadius: CGFloat {
        player.artwork.shadow.enabled ? player.artwork.shadow.radius : 0
    }
    static var artworkShadowY: CGFloat { player.artwork.shadow.y }

    static var controlSizeScale: CGFloat { player.controls.sizeScale }
    static var controlSymbolWeight: Font.Weight { player.controls.symbolWeight.weight }
    static var showHeaderSource: Bool { player.controls.showHeaderSource }

    static var showsLyricPreview: Bool {
        player.layout != .minimal && player.layout != .artworkFocus
    }

    static var artwork: SKArtworkStyle {
        guard StyleKitRuntimeGate.isEnabled else {
            var neutral = stockArtwork
            // The experimental default adds dimming; production keeps the
            // backdrop's own calibrated scrim when StyleKit is off.
            neutral.backgroundDimming = 0
            return neutral
        }
        return SKArtworkEngine.shared.current
    }

    static var artworkExtraDimming: Double {
        StyleKitRuntimeGate.isEnabled ? SKArtworkEngine.shared.extraDimming : 0
    }

    static var customArtworkBackground: (Color, Color)? {
        guard StyleKitRuntimeGate.isEnabled else { return nil }
        return SKArtworkEngine.shared.customBackground
    }

    static var orderedHomeSections: [SKHomeSection] {
        guard StyleKitRuntimeGate.isEnabled else { return stockLayout.homeSectionOrder }
        return SKLayoutEngine.shared.orderedHomeSections
    }

    static var visualEffectsQualityBudget: Double {
        guard StyleKitRuntimeGate.isEnabled else { return 1 }
        return SKPerformanceEngine.shared.qualityBudget
    }
}
