import SwiftUI

// MARK: - Built-in lyric styles
//
// Each preset is a complete, genuinely distinct rendering configuration —
// typography, per-state colors, layout, animation and effects all differ.

struct SKLyricPreset: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let style: SKLyricsStyle
}

enum SKLyricsPresets {
    static let all: [SKLyricPreset] = [
        Self.`default`, poster, neon, highlighter, subtitles, novel, karaoke, minimal,
        retro, cinematic, glass, typewriter, monochrome, gradient, floating,
        spatial, outline, glitch, dream, classic, editorial, softFocus, aurora,
        pulse, concert, spotlight, ink, chromatic, ambient, immersive, studio
    ]

    static func preset(id: String) -> SKLyricPreset? {
        all.first { $0.id == id }
    }

    // MARK: Helpers

    private static func style(
        _ id: String,
        alignment: SKHorizontalAlignment = .leading,
        weight: SKFontWeight = .semibold,
        design: SKFontDesign = .system,
        activeHex: String = "#FFFFFF",
        inactiveOpacity: Double = 0.55,
        animation: SKLyricAnimationStyle = .smoothReveal,
        configure: (inout SKLyricsStyle) -> Void = { _ in }
    ) -> SKLyricsStyle {
        var s = SKLyricsStyle()
        s.presetID = id
        s.typography.alignment = alignment
        s.typography.primary.weight = weight
        s.typography.primary.design = design
        s.colors.active.hex = activeHex
        s.colors.inactive.opacity = inactiveOpacity
        s.animation.style = animation
        configure(&s)
        return s
    }

    // MARK: Presets

    static let `default` = SKLyricPreset(
        id: "default", displayName: String(localized: "Default"),
        style: style("default", inactiveOpacity: 0.42, animation: .wordHighlight) { s in
            // Modern karaoke baseline: soft-edge word sweep, gentle rise,
            // restrained bloom — timed against the vocal, not the line.
            s.animation.duration = 0.38
            s.animation.easing = .smooth
            s.animation.intensity = 0.55
            s.animation.movementDistance = 5
            s.effects.bloom = SKEffectParams(enabled: true, intensity: 0.18)
        }
    )

    static let poster = SKLyricPreset(
        id: "poster", displayName: String(localized: "Poster"),
        style: style("poster", alignment: .center, weight: .heavy) { s in
            s.typography.primary.sizeScale = 1.28
            s.typography.primary.capitalization = .uppercase
            s.typography.primary.tracking = 2
            s.colors.active = SKColorSpec(kind: .gradient, hex: "#FF5A65", hex2: "#FFA25A", gradientAngle: 30)
            s.colors.inactive.opacity = 0.3
            s.animation.style = .scale
            s.effects.spotlight = SKEffectParams(enabled: true, intensity: 0.4)
        }
    )

    static let neon = SKLyricPreset(
        id: "neon", displayName: String(localized: "Neon"),
        style: style("neon", alignment: .center, weight: .bold, activeHex: "#4EF3FF", inactiveOpacity: 0.35, animation: .glowPulse) { s in
            s.colors.active = SKColorSpec(kind: .gradient, hex: "#4EF3FF", hex2: "#B96BFF")
            s.effects.neonGlow = SKEffectParams(enabled: true, intensity: 0.85)
            s.colors.textShadow = SKShadowSpec(enabled: true, hex: "#4EF3FF", radius: 14, x: 0, y: 0, opacity: 0.8)
            s.layout.edgeFading = true
            s.animation.intensity = 0.8
        }
    )

    static let highlighter = SKLyricPreset(
        id: "highlighter", displayName: String(localized: "Highlighter"),
        style: style("highlighter", weight: .bold, activeHex: "#111111", inactiveOpacity: 0.4, animation: .wordHighlight) { s in
            s.colors.highlightBackground = SKColorSpec(hex: "#FFE94A", opacity: 0.85)
            s.effects.highlightCapsule = SKEffectParams(enabled: true, intensity: 0.9)
            s.colors.wordHighlight.hex = "#111111"
            s.colors.inactive.hex = "#FFFFFF"
        }
    )

    static let subtitles = SKLyricPreset(
        id: "subtitles", displayName: String(localized: "Subtitles"),
        style: style("subtitles", alignment: .center, weight: .medium, activeHex: "#FFFFFF", animation: .fade) { s in
            s.layout.presentation = .subtitle
            s.layout.verticalPosition = .bottom
            s.typography.primary.sizeScale = 0.62
            s.colors.highlightBackground = SKColorSpec(hex: "#000000", opacity: 0.55)
            s.effects.highlightCapsule = SKEffectParams(enabled: true, intensity: 0.6)
            s.colors.textShadow = SKShadowSpec(enabled: true, hex: "#000000", radius: 2, x: 0, y: 1, opacity: 0.9)
            s.animation.duration = 0.15
            s.animation.movementDistance = 0
        }
    )

    static let novel = SKLyricPreset(
        id: "novel", displayName: String(localized: "Novel"),
        style: style("novel", weight: .regular, design: .serif, activeHex: "#F5EBD8", inactiveOpacity: 0.5, animation: .fade) { s in
            s.typography.primary.italic = true
            s.typography.primary.lineSpacing = 1.45
            s.typography.primary.tracking = 0.5
            s.colors.active.hex = "#F5EBD8"
            s.animation.duration = 0.6
        }
    )

    static let karaoke = SKLyricPreset(
        id: "karaoke", displayName: String(localized: "Karaoke"),
        style: style("karaoke", alignment: .center, weight: .bold, activeHex: "#FFFFFF", animation: .karaoke) { s in
            s.colors.wordHighlight = SKColorSpec(kind: .gradient, hex: "#FFD23F", hex2: "#FF7A59")
            s.colors.inactive.opacity = 0.45
            s.animation.intensity = 0.9
            s.effects.highlightCapsule = SKEffectParams(enabled: false)
        }
    )

    static let minimal = SKLyricPreset(
        id: "minimal", displayName: String(localized: "Minimal"),
        style: style("minimal", weight: .regular, activeHex: "#FFFFFF", inactiveOpacity: 0.35, animation: .fade) { s in
            s.typography.primary.sizeScale = 0.8
            s.layout.presentation = .compact
            s.layout.edgeFading = false
            s.animation.duration = 0.2
            s.animation.movementDistance = 0
        }
    )

    static let retro = SKLyricPreset(
        id: "retro", displayName: String(localized: "Retro"),
        style: style("retro", alignment: .center, weight: .bold, design: .monospaced, activeHex: "#7CFFB2", animation: .typewriter) { s in
            s.typography.primary.tracking = 1
            s.effects.scanlines()
            s.colors.textShadow = SKShadowSpec(enabled: true, hex: "#7CFFB2", radius: 6, x: 0, y: 0, opacity: 0.5)
        }
    )

    static let cinematic = SKLyricPreset(
        id: "cinematic", displayName: String(localized: "Cinematic"),
        style: style("cinematic", alignment: .center, weight: .medium, design: .serif, activeHex: "#FFFFFF", inactiveOpacity: 0.3, animation: .cinematic) { s in
            s.typography.primary.sizeScale = 1.1
            s.typography.primary.tracking = 1.5
            s.layout.presentation = .fullscreen
            s.layout.edgeFading = true
            s.animation.duration = 0.8
            s.animation.movementDistance = 26
            s.effects.spotlight = SKEffectParams(enabled: true, intensity: 0.5)
        }
    )

    static let glass = SKLyricPreset(
        id: "glass", displayName: String(localized: "Glass"),
        style: style("glass", alignment: .center, weight: .semibold, activeHex: "#FFFFFF", inactiveOpacity: 0.4, animation: .spring) { s in
            s.effects.glassBackground = SKEffectParams(enabled: true, intensity: 0.7)
            s.effects.highlightCapsule = SKEffectParams(enabled: true, intensity: 0.5)
            s.layout.edgeFading = true
        }
    )

    static let typewriter = SKLyricPreset(
        id: "typewriter", displayName: String(localized: "Typewriter"),
        style: style("typewriter", weight: .medium, design: .monospaced, activeHex: "#F2F2F2", animation: .typewriter) { s in
            s.typography.primary.lineSpacing = 1.3
            s.animation.speed = 1.1
        }
    )

    static let monochrome = SKLyricPreset(
        id: "monochrome", displayName: String(localized: "Monochrome"),
        style: style("monochrome", weight: .medium, activeHex: "#EDEDED", inactiveOpacity: 0.3, animation: .smoothReveal) { s in
            s.colors.previous.opacity = 0.2
            s.colors.upcoming.opacity = 0.35
            s.colors.translation = SKColorSpec(hex: "#BBBBBB", opacity: 0.6)
        }
    )

    static let gradient = SKLyricPreset(
        id: "gradient", displayName: String(localized: "Gradient"),
        style: style("gradient", weight: .bold, activeHex: "#FF5A65", animation: .gradientProgression) { s in
            s.colors.active = SKColorSpec(kind: .gradient, hex: "#FF5A65", hex2: "#7C6BFF", gradientAngle: 0)
            s.colors.wordHighlight = SKColorSpec(kind: .gradient, hex: "#FF5A65", hex2: "#7C6BFF")
            s.effects.animatedGradient = SKEffectParams(enabled: true, intensity: 0.7)
        }
    )

    static let floating = SKLyricPreset(
        id: "floating", displayName: String(localized: "Floating"),
        style: style("floating", alignment: .center, weight: .semibold, activeHex: "#FFFFFF", inactiveOpacity: 0.3, animation: .floating) { s in
            s.animation.movementDistance = 30
            s.animation.intensity = 0.85
            s.layout.inactiveBlur = 0.4
        }
    )

    static let spatial = SKLyricPreset(
        id: "spatial", displayName: String(localized: "Spatial"),
        style: style("spatial", weight: .bold, activeHex: "#FFFFFF", inactiveOpacity: 0.25, animation: .scale) { s in
            s.typography.inactiveSizeScale = 0.72
            s.typography.previousSizeScale = 0.72
            s.typography.upcomingSizeScale = 0.72
            s.layout.inactiveBlur = 0.6
            s.animation.duration = 0.5
            s.effects.spotlight = SKEffectParams(enabled: true, intensity: 0.35)
        }
    )

    static let outline = SKLyricPreset(
        id: "outline", displayName: String(localized: "Outline"),
        style: style("outline", weight: .heavy, activeHex: "#FFFFFF", animation: .wordHighlight) { s in
            s.effects.outline = SKEffectParams(enabled: true, intensity: 0.8)
            s.colors.outline = SKColorSpec(hex: "#FFFFFF", opacity: 0.9)
            s.colors.active = SKColorSpec(hex: "#0A0A0A")
            s.colors.wordHighlight = SKColorSpec(hex: "#FF5A65")
        }
    )

    static let glitch = SKLyricPreset(
        id: "glitch", displayName: String(localized: "Glitch"),
        style: style("glitch", weight: .bold, design: .monospaced, activeHex: "#FFFFFF", animation: .elastic) { s in
            s.effects.chromaticAberration = SKEffectParams(enabled: true, intensity: 0.7)
            s.effects.waveDistortion = SKEffectParams(enabled: true, intensity: 0.3)
            s.colors.textShadow = SKShadowSpec(enabled: true, hex: "#FF2E88", radius: 0, x: -2, y: 0, opacity: 0.8)
            s.animation.speed = 1.4
        }
    )

    static let dream = SKLyricPreset(
        id: "dream", displayName: String(localized: "Dream"),
        style: style("dream", alignment: .center, weight: .regular, activeHex: "#E8DFFF", inactiveOpacity: 0.35, animation: .blurTransition) { s in
            s.colors.active = SKColorSpec(kind: .gradient, hex: "#E8DFFF", hex2: "#B9C8FF")
            s.effects.bloom = SKEffectParams(enabled: true, intensity: 0.5)
            s.layout.inactiveBlur = 0.5
            s.animation.duration = 0.7
        }
    )

    static let classic = SKLyricPreset(
        id: "classic", displayName: String(localized: "Classic"),
        style: style("classic", weight: .semibold, design: .serif, activeHex: "#FFFFFF", animation: .smoothReveal) { s in
            s.typography.primary.lineSpacing = 1.25
        }
    )

    static let editorial = SKLyricPreset(
        id: "editorial", displayName: String(localized: "Editorial"),
        style: style("editorial", weight: .regular, design: .serif, activeHex: "#FFFFFF", inactiveOpacity: 0.45, animation: .fade) { s in
            s.typography.primary.sizeScale = 0.9
            s.typography.primary.lineSpacing = 1.5
            s.typography.alignment = .leading
            s.typography.indentation = 12
            s.typography.translation.design = .serif
            s.typography.translation.italic = true
        }
    )

    static let softFocus = SKLyricPreset(
        id: "softFocus", displayName: String(localized: "Soft Focus"),
        style: style("softFocus", alignment: .center, weight: .medium, activeHex: "#FFFFFF", inactiveOpacity: 0.3, animation: .blurTransition) { s in
            s.layout.inactiveBlur = 0.7
            s.effects.bloom = SKEffectParams(enabled: true, intensity: 0.35)
            s.animation.duration = 0.55
        }
    )

    static let aurora = SKLyricPreset(
        id: "aurora", displayName: String(localized: "Aurora"),
        style: style("aurora", alignment: .center, weight: .semibold, activeHex: "#9AF2E3", animation: .gradientProgression) { s in
            s.colors.active = SKColorSpec(kind: .gradient, hex: "#9AF2E3", hex2: "#B68CFF", gradientAngle: 25)
            s.colors.wordHighlight = SKColorSpec(kind: .gradient, hex: "#9AF2E3", hex2: "#B68CFF")
            s.effects.animatedGradient = SKEffectParams(enabled: true, intensity: 0.8)
            s.effects.neonGlow = SKEffectParams(enabled: true, intensity: 0.3)
        }
    )

    static let pulse = SKLyricPreset(
        id: "pulse", displayName: String(localized: "Pulse"),
        style: style("pulse", alignment: .center, weight: .heavy, activeHex: "#FFFFFF", animation: .beatReactive) { s in
            s.colors.beatReactive = true
            s.animation.style = .beatReactive
            s.animation.intensity = 0.9
            s.effects.glowPulse()
        }
    )

    static let concert = SKLyricPreset(
        id: "concert", displayName: String(localized: "Concert"),
        style: style("concert", alignment: .center, weight: .black, activeHex: "#FFFFFF", animation: .cinematic) { s in
            s.typography.primary.sizeScale = 1.35
            s.typography.primary.capitalization = .uppercase
            s.effects.spotlight = SKEffectParams(enabled: true, intensity: 0.9)
            s.effects.lightRays()
            s.colors.textShadow = SKShadowSpec(enabled: true, hex: "#000000", radius: 10, x: 0, y: 4, opacity: 0.6)
        }
    )

    static let spotlight = SKLyricPreset(
        id: "spotlight", displayName: String(localized: "Spotlight"),
        style: style("spotlight", alignment: .center, weight: .bold, activeHex: "#FFF6D8", inactiveOpacity: 0.18, animation: .spotlight) { s in
            s.effects.spotlight = SKEffectParams(enabled: true, intensity: 0.85)
            s.layout.inactiveBlur = 0.5
            s.layout.edgeFading = true
        }
    )

    static let ink = SKLyricPreset(
        id: "ink", displayName: String(localized: "Ink"),
        style: style("ink", weight: .medium, design: .serif, activeHex: "#1B1B1B", animation: .fade) { s in
            s.colors.highlightBackground = SKColorSpec(hex: "#F5F0E6", opacity: 0.85)
            s.effects.highlightCapsule = SKEffectParams(enabled: true, intensity: 0.8)
            s.colors.inactive = SKColorSpec(hex: "#1B1B1B", opacity: 0.35)
            s.colors.active = SKColorSpec(hex: "#1B1B1B")
            s.typography.primary.italic = false
            s.animation.movementDistance = 4
        }
    )

    static let chromatic = SKLyricPreset(
        id: "chromatic", displayName: String(localized: "Chromatic"),
        style: style("chromatic", weight: .bold, activeHex: "#FFFFFF", animation: .slide) { s in
            s.colors.colorCycling = true
            s.effects.chromaticAberration = SKEffectParams(enabled: true, intensity: 0.4)
            s.effects.animatedGradient = SKEffectParams(enabled: true, intensity: 0.5)
        }
    )

    static let ambient = SKLyricPreset(
        id: "ambient", displayName: String(localized: "Ambient"),
        style: style("ambient", alignment: .center, weight: .light, activeHex: "#D8D8E8", inactiveOpacity: 0.28, animation: .floating) { s in
            s.typography.primary.tracking = 3
            s.typography.primary.lineSpacing = 1.6
            s.animation.duration = 0.9
            s.animation.movementDistance = 20
            s.effects.bloom = SKEffectParams(enabled: true, intensity: 0.3)
        }
    )

    static let immersive = SKLyricPreset(
        id: "immersive", displayName: String(localized: "Immersive"),
        style: style("immersive", alignment: .center, weight: .bold, activeHex: "#FFFFFF", animation: .cinematic) { s in
            s.layout.presentation = .fullscreen
            s.typography.primary.sizeScale = 1.2
            s.layout.edgeFading = true
            s.effects.spotlight = SKEffectParams(enabled: true, intensity: 0.4)
            s.effects.glassBackground = SKEffectParams(enabled: false)
            s.animation.duration = 0.7
        }
    )

    static let studio = SKLyricPreset(
        id: "studio", displayName: String(localized: "Studio"),
        style: style("studio", weight: .medium, design: .monospaced, activeHex: "#FFD23F", animation: .wordHighlight) { s in
            s.typography.primary.sizeScale = 0.75
            s.colors.active = SKColorSpec(hex: "#FFD23F")
            s.colors.inactive = SKColorSpec(hex: "#FFFFFF", opacity: 0.4)
            s.layout.presentation = .compact
        }
    )
}

// MARK: - Small helpers used above

private extension SKLyricsEffects {
    mutating func scanlines() {
        texture = SKEffectParams(enabled: true, intensity: 0.35)
    }

    mutating func glowPulse() {
        neonGlow = SKEffectParams(enabled: true, intensity: 0.6)
    }

    mutating func lightRays() {
        spotlight = SKEffectParams(enabled: true, intensity: 0.9)
    }
}
