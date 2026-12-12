import SwiftUI

// MARK: - Artwork engine
//
// Holds the resolved artwork configuration and publishes it to the views that
// render artwork backdrops (NowPlayingBackdrop, player, gallery). Also bridges
// the two existing UserDefaults-driven artwork toggles so they stay consistent
// with the active profile.

@MainActor
@Observable
final class SKArtworkEngine {
    static let shared = SKArtworkEngine()

    private(set) var current = SKArtworkStyle()
    private var lastApplied: SKArtworkStyle?

    private init() {}

    func apply(_ style: SKArtworkStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style

        // Bridge into existing artwork pipeline toggles.
        let d = UserDefaults.standard
        switch style.presentation {
        case .animated, .fullscreen:
            d.set(true, forKey: "player.animatedBackground")
            d.set(true, forKey: "appearance.artworkColors")
        case .blurred, .mesh, .static:
            d.set(style.presentation != .static, forKey: "player.animatedBackground")
            d.set(true, forKey: "appearance.artworkColors")
        }
    }

    /// Effective dim amount layered onto the backdrop's own scrim.
    var extraDimming: Double { current.backgroundDimming * 0.4 }

    var saturationAmount: Double { max(0, current.saturation) }
    var brightnessAmount: Double { current.brightness }
    var contrastAmount: Double { max(0.1, current.contrast) }

    /// Custom background gradient, when configured (top → bottom).
    var customBackground: (Color, Color)? {
        guard let top = current.customBackgroundHex else { return nil }
        return (SKColorParser.color(from: top),
                SKColorParser.color(from: current.customBackgroundHex2 ?? top))
    }
}
