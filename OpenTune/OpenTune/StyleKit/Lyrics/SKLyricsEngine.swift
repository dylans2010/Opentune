import Foundation
import OpenTuneCore
import SwiftUI

// MARK: - Lyrics engine
//
// Bridges the resolved SKLyricsStyle into the existing lyrics pipeline:
//   • LyricCustomizationStore — the karaoke renderer's knobs (kept in sync so
//     all existing timing/caching/word-fill behavior is preserved).
//   • CleanMusic mask markers — the censorship *decision* stays in
//     CleanMusicEngine; StyleKit only chooses the replacement glyph.
//   • `current` — SK-only properties (colors, gradients, capsules, outline…)
//     that `LyricsPane` and StyleKit previews read on top of the karaoke knobs.

@MainActor
@Observable
final class SKLyricsEngine {
    static let shared = SKLyricsEngine()

    nonisolated static let censorshipAppearanceKey = "stylekit.lyrics.censorship.appearance"
    nonisolated static let censorshipMarkerKey = "stylekit.lyrics.censorship.marker"

    private(set) var current = SKLyricsStyle()
    /// Artwork-derived accent for `artworkAdaptive` color specs.
    private(set) var artworkColor: Color?

    private var lastApplied: SKLyricsStyle?

    private init() {}

    func apply(_ style: SKLyricsStyle, artworkColor: Color?) {
        guard style != lastApplied || artworkColor != self.artworkColor else { return }
        lastApplied = style
        current = style
        self.artworkColor = artworkColor

        // Bridge into the existing karaoke customization store.
        var mapped = LyricCustomizationStore.shared.value
        mapped.textSize = style.typography.activeSizeScale
        mapped.glow = glowAmount(style)
        mapped.letterWave = style.animation.style == .wave ? max(0.1, style.animation.intensity) : 0
        mapped.blur = style.layout.inactiveBlur
        mapped.smoothness = smoothness(style)
        mapped.glowSpread = glowSpread(style)
        mapped.fillSoftness = 0.55
        mapped.wordLift = style.animation.movementDistance
        mapped.unsungBrightness = unsungBrightness(style)
        mapped.otherLineSizes = style.typography.inactiveSizeScale
        mapped.fadeWithDistance = fadeWithDistance(style)
        mapped.cascade = min(1, style.animation.delay / 0.8)
        mapped.lineSpacing = style.typography.primary.lineSpacing
        mapped.backgroundSize = backgroundSize(style)
        mapped.backgroundBrightness = backgroundBrightness(style)
        mapped.alignment = lyricAlignment(style.typography.alignment)
        mapped.preset = .default
        LyricCustomizationStore.shared.update { $0 = mapped }

        // Censorship appearance — CleanMusicEngine decides what is masked,
        // StyleKit chooses the glyph.
        let d = UserDefaults.standard
        d.set(style.censorship.appearance.rawValue, forKey: Self.censorshipAppearanceKey)
        d.set(style.censorship.customMarker, forKey: Self.censorshipMarkerKey)
    }

    // MARK: Mapping helpers

    private func glowAmount(_ s: SKLyricsStyle) -> Double {
        [s.effects.neonGlow, s.effects.bloom].filter(\.enabled).map(\.intensity).max() ?? 0
    }

    private func glowSpread(_ s: SKLyricsStyle) -> Double {
        glowAmount(s) * 22
    }

    private func smoothness(_ s: SKLyricsStyle) -> Double {
        switch s.animation.style {
        case .fade, .blurTransition: return 0.9
        case .typewriter, .characterReveal: return 0.15
        default: return min(1, s.animation.duration / 0.8)
        }
    }

    private func unsungBrightness(_ s: SKLyricsStyle) -> Double {
        min(0.9, s.colors.inactive.opacity)
    }

    private func fadeWithDistance(_ s: SKLyricsStyle) -> Double {
        max(0, 1 - s.colors.inactive.opacity)
    }

    private func backgroundSize(_ s: SKLyricsStyle) -> Double {
        s.effects.spotlight.enabled ? 0.5 + s.effects.spotlight.intensity : 0.7
    }

    private func backgroundBrightness(_ s: SKLyricsStyle) -> Double {
        s.effects.spotlight.enabled ? s.effects.spotlight.intensity * 1.2 : 0.8
    }

    private func lyricAlignment(_ a: SKHorizontalAlignment) -> LyricTextAlignment {
        switch a {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    // MARK: Resolved colors (used by LyricsPane + previews)

    func color(for state: SKLyricLineState) -> Color {
        current.colorSpec(for: state).resolved(artwork: artworkColor)
    }

    /// Whether the primary lyric typography differs from the stock system
    /// styling; when false, LyricsPane keeps its built-in fonts.
    var hasCustomTypography: Bool {
        current.typography.primary != SKTextStyle()
    }

    /// Whether any StyleKit-only coloring is active; when false, LyricsPane
    /// keeps its stock white rendering untouched.
    var hasCustomColoring: Bool {
        current.colors.active.hex != "#FFFFFF" || current.colors.active.kind != .solid
            || current.colors.highlightBackground.opacity > 0.2
            || current.colors.active.opacity < 1
            || current.colors.wordHighlight.hex != "#FFFFFF"
            || current.colors.colorCycling
    }
}

private extension SKLyricsEffects {
    /// Glow-pulse and neon share the glow channel in the karaoke renderer.
    var anyGlow: SKEffectParams {
        if neonGlow.enabled { return neonGlow }
        return SKEffectParams(enabled: false)
    }
}
