import SwiftUI

// MARK: - Player engine
//
// Holds the resolved Now Playing configuration. PlayerView consults it for
// artwork presentation and control styling; the layout preset maps onto
// concrete adjustments of the existing arrangement (never reorders the
// mandated header / artwork / title / dock structure).

@MainActor
@Observable
final class SKPlayerEngine {
    static let shared = SKPlayerEngine()

    private(set) var current = SKPlayerStyle()
    private var lastApplied: SKPlayerStyle?

    private init() {}

    func apply(_ style: SKPlayerStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style
    }

    // MARK: Derived values consumed by PlayerView

    var artworkCornerRadius: CGFloat? {
        current.artwork.cornerRadius.map { CGFloat($0) }
    }

    var artworkAspectRatio: CGFloat { current.artwork.aspect.ratio }

    func artworkScale(isPlaying: Bool) -> CGFloat {
        (isPlaying ? current.artwork.playingScale : current.artwork.pausedScale)
            * current.artwork.sizeScale
    }

    var artworkShadowRadius: CGFloat {
        current.artwork.shadow.enabled ? current.artwork.shadow.radius : 0
    }

    var artworkShadowColor: Color { current.artwork.shadow.color }
    var artworkBorder: SKBorderSpec { current.artwork.border }
    var isVinylPresentation: Bool { current.artwork.vinyl || current.layout == .vinyl }

    var controlSizeScale: CGFloat { current.controls.sizeScale }
    var controlSpacingScale: CGFloat { current.controls.spacingScale }
    var controlSymbolWeight: Font.Weight { current.controls.symbolWeight.weight }
    var controlButtonStyle: SKControlButtonStyle { current.controls.buttonStyle }
    var sliderThicknessScale: CGFloat { current.controls.sliderThickness }
    var showHeaderSource: Bool { current.controls.showHeaderSource }
    var showLikeButton: Bool { current.controls.showLikeButton }
    var showLyricsButton: Bool { current.controls.showLyricsButton }
    var showQueueButton: Bool { current.controls.showQueueButton }
    var showOutputButton: Bool { current.controls.showOutputButton }
    var showDJChip: Bool { current.controls.showDJChip }

    /// Whether the lyric preview line under the artwork should appear.
    var showsLyricPreview: Bool {
        current.layout != .minimal && current.layout != .artworkFocus
    }

    /// Whether the bottom dock row should compress (compact layouts).
    var compactDock: Bool {
        current.layout == .compact || current.layout == .minimal
    }

    /// Preset → bundled parameter adjustments.
    static func presetAdjustments(_ preset: SKPlayerLayoutPreset, into style: inout SKPlayerStyle) {
        style.layout = preset
        switch preset {
        case .default:
            style.artwork = SKPlayerArtworkConfig()
            style.controls = SKPlayerControlsConfig()
        case .classic:
            style.artwork.sizeScale = 0.92
            style.artwork.cornerRadius = 4
            style.controls.sizeScale = 1.0
        case .compact:
            style.artwork.sizeScale = 0.8
            style.controls.sizeScale = 0.9
            style.controls.spacingScale = 0.8
        case .immersive, .cinematic:
            style.artwork.sizeScale = 1.08
            style.artwork.cornerRadius = 18
            style.artwork.shadow = SKShadowSpec(enabled: true, radius: 26, y: 14, opacity: 0.45)
        case .minimal:
            style.artwork.sizeScale = 0.85
            style.controls.showDJChip = false
        case .artworkFocus:
            style.artwork.sizeScale = 1.12
            style.artwork.cornerRadius = 12
        case .lyricsFocus:
            style.artwork.sizeScale = 0.7
        case .vinyl:
            style.artwork.vinyl = true
            style.artwork.rotation = true
            style.artwork.cornerRadius = 999
        case .retro:
            style.artwork.cornerRadius = 2
            style.artwork.border = SKBorderSpec(enabled: true, hex: "#FFFFFF", width: 1.5, opacity: 0.7)
        case .glass:
            style.controls.buttonStyle = .glass
            style.artwork.cornerRadius = 20
        case .landscape, .splitView:
            style.artwork.sizeScale = 0.9
            style.controls.spacingScale = 0.9
        case .fullBleed:
            style.artwork.sizeScale = 1.15
            style.artwork.cornerRadius = 0
            style.artwork.shadow = SKShadowSpec(enabled: false)
        case .studio:
            style.controls.progressStyle = .waveform
            style.artwork.cornerRadius = 6
        }
    }
}
