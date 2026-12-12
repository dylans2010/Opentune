import Foundation

// MARK: - Built-in lyric style library
//
// Each entry is a complete, production-ready `LyricCustomization`. The ids
// are stable — they are persisted as `LyricCustomization.activeStyleId`, in
// favorites/recents and in adaptive rules.

public struct LyricStyleDefinition: Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let style: LyricCustomization

    public init(id: String, name: String, subtitle: String, style: LyricCustomization) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.style = style
    }
}

public enum LyricStyleLibrary {
    public static let defaultStyleId = "default"

    public static let builtIns: [LyricStyleDefinition] = [
        .init(id: "default", name: "Default", subtitle: "Listenify's standard lyrics", style: make(id: "default")),
        .init(id: "subtle", name: "Subtle", subtitle: "Quiet and understated", style: make(id: "subtle") {
            $0.textSize = 0.92
            $0.glow = 0.2
            $0.letterWave = 0.15
            $0.blur = 0.25
            $0.smoothness = 0.75
            $0.glowSpread = 8
            $0.fillSoftness = 0.18
            $0.wordLift = 1.5
            $0.unsungBrightness = 0.32
            $0.otherLineSizes = 0.92
            $0.fadeWithDistance = 0.65
            $0.cascade = 0.2
            $0.lineSpacing = 0.95
            $0.backgroundSize = 0.6
            $0.backgroundBrightness = 0.3
        }),
        .init(id: "bold", name: "Bold", subtitle: "Big and loud", style: make(id: "bold") {
            $0.textSize = 1.12
            $0.glow = 0.9
            $0.letterWave = 0.9
            $0.blur = 0.65
            $0.smoothness = 0.35
            $0.glowSpread = 22
            $0.fillSoftness = 0.45
            $0.wordLift = 7
            $0.unsungBrightness = 0.46
            $0.otherLineSizes = 1.0
            $0.fadeWithDistance = 0.35
            $0.cascade = 0.8
            $0.lineSpacing = 1.1
            $0.backgroundSize = 1.05
            $0.backgroundBrightness = 0.9
        }),
        .init(id: "classic", name: "Classic", subtitle: "Traditional synced lyrics", style: make(id: "classic") {
            $0.glow = 0.25
            $0.letterWave = 0.1
            $0.wordLift = 2
            $0.unsungBrightness = 0.45
            $0.fadeWithDistance = 0.4
            $0.cascade = 0.3
            $0.backgroundSize = 0.5
            $0.backgroundBrightness = 0.4
            $0.animation = LyricAnimation(style: .fade, intensity: 0.4)
            $0.typography.activeWeight = .semibold
        }),
        .init(id: "poster", name: "Poster", subtitle: "Large bold typography", style: make(id: "poster") {
            $0.textSize = 1.3
            $0.glow = 0.4
            $0.unsungBrightness = 0.5
            $0.otherLineSizes = 0.9
            $0.lineSpacing = 1.2
            $0.animation = LyricAnimation(style: .scale, intensity: 0.7)
            $0.typography.activeWeight = .black
            $0.typography.inactiveWeight = .bold
            $0.typography.activeScale = 1.08
        }),
        .init(id: "neon", name: "Neon", subtitle: "Glowing active lyrics", style: make(id: "neon") {
            $0.glow = 1.0
            $0.glowSpread = 26
            $0.fillSoftness = 0.5
            $0.unsungBrightness = 0.42
            $0.animation = LyricAnimation(style: .glowPulse, intensity: 0.85)
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#7DF9FF")
            $0.colors.capsule = LyricColorSpec(kind: .solid, hex: "#7DF9FF", opacity: 0.10)
            $0.effects.bloom = 0.6
        }),
        .init(id: "highlighter", name: "Highlighter", subtitle: "Marked-up words and lines", style: make(id: "highlighter") {
            $0.glow = 0.15
            $0.fillSoftness = 0.12
            $0.unsungBrightness = 0.5
            $0.animation = LyricAnimation(style: .spotlight, intensity: 0.5)
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#FFE600")
            $0.colors.capsule = LyricColorSpec(kind: .solid, hex: "#FFE600", opacity: 0.22)
            $0.effects.highlightCapsule = true
        }),
        .init(id: "subtitles", name: "Subtitles", subtitle: "Compact subtitle presentation", style: make(id: "subtitles") {
            $0.textSize = 0.82
            $0.glow = 0.1
            $0.letterWave = 0.05
            $0.wordLift = 1
            $0.unsungBrightness = 0.6
            $0.otherLineSizes = 0.9
            $0.fadeWithDistance = 0.8
            $0.lineSpacing = 0.85
            $0.backgroundSize = 0.4
            $0.backgroundBrightness = 0.2
            $0.animation = LyricAnimation(style: .fade, intensity: 0.3)
            $0.layout = LyricLayout(mode: .subtitle, scrollAnchor: 0.72)
            $0.typography.activeWeight = .semibold
            $0.typography.inactiveWeight = .medium
        }),
        .init(id: "novel", name: "Novel", subtitle: "Editorial reading typography", style: make(id: "novel") {
            $0.textSize = 0.9
            $0.glow = 0.05
            $0.letterWave = 0
            $0.blur = 0
            $0.wordLift = 0
            $0.unsungBrightness = 0.55
            $0.otherLineSizes = 1.0
            $0.fadeWithDistance = 0.25
            $0.cascade = 0.15
            $0.lineSpacing = 1.25
            $0.backgroundSize = 0.3
            $0.backgroundBrightness = 0.2
            $0.animation = LyricAnimation(style: .fade, intensity: 0.25)
            $0.typography = LyricTypography(design: .serif, activeWeight: .medium, inactiveWeight: .regular, tracking: 0.2)
            $0.layout = LyricLayout(mode: .reading)
        }),
        .init(id: "karaoke", name: "Karaoke", subtitle: "Progressive word highlighting", style: make(id: "karaoke") {
            $0.letterWave = 0.75
            $0.fillSoftness = 0.25
            $0.wordLift = 5
            $0.unsungBrightness = 0.35
            $0.animation = LyricAnimation(style: .karaoke, intensity: 0.7)
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#6EEB83")
        }),
        .init(id: "minimal", name: "Minimal", subtitle: "Clean type, almost no effects", style: make(id: "minimal") {
            $0.glow = 0.0
            $0.letterWave = 0
            $0.blur = 0.1
            $0.wordLift = 0
            $0.glowSpread = 0
            $0.unsungBrightness = 0.4
            $0.fadeWithDistance = 0.5
            $0.cascade = 0
            $0.backgroundSize = 0.3
            $0.backgroundBrightness = 0.15
            $0.animation = LyricAnimation(style: .none, intensity: 0.2)
        }),
        .init(id: "cinematic", name: "Cinematic", subtitle: "Dramatic transitions", style: make(id: "cinematic") {
            $0.textSize = 1.08
            $0.blur = 0.8
            $0.smoothness = 0.85
            $0.wordLift = 6
            $0.unsungBrightness = 0.32
            $0.fadeWithDistance = 0.7
            $0.cascade = 0.9
            $0.animation = LyricAnimation(style: .cinematic, intensity: 0.75)
            $0.typography.activeWeight = .heavy
            $0.typography.tracking = 0.5
        }),
        .init(id: "glass", name: "Glass", subtitle: "Translucent lyric surfaces", style: make(id: "glass") {
            $0.glow = 0.3
            $0.unsungBrightness = 0.45
            $0.fadeWithDistance = 0.45
            $0.animation = LyricAnimation(style: .smoothReveal, intensity: 0.5)
            $0.colors.capsule = LyricColorSpec(kind: .solid, hex: "#FFFFFF", opacity: 0.12)
            $0.effects = LyricEffects(highlightCapsule: true, bloom: 0.3)
        }),
        .init(id: "typewriter", name: "Typewriter", subtitle: "Character by character", style: make(id: "typewriter") {
            $0.letterWave = 0
            $0.smoothness = 0.15
            $0.fillSoftness = 0.1
            $0.wordLift = 0
            $0.unsungBrightness = 0.28
            $0.cascade = 0.4
            $0.animation = LyricAnimation(style: .typewriter, intensity: 0.6)
            $0.typography = LyricTypography(design: .monospaced, activeWeight: .semibold, tracking: 0)
        }),
        .init(id: "monochrome", name: "Monochrome", subtitle: "Neutral single tone", style: make(id: "monochrome") {
            $0.glow = 0.1
            $0.letterWave = 0.1
            $0.unsungBrightness = 0.4
            $0.colors.active = LyricColorSpec(kind: .solid, hex: "#EDEDED")
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#EDEDED")
            $0.animation = LyricAnimation(style: .fade, intensity: 0.3)
        }),
        .init(id: "gradient", name: "Gradient", subtitle: "Multicolor text progression", style: make(id: "gradient") {
            $0.glow = 0.4
            $0.fillSoftness = 0.5
            $0.unsungBrightness = 0.4
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#FF8A5C", hex2: "#8A5CFF")
            $0.animation = LyricAnimation(style: .gradientProgression, intensity: 0.7)
        }),
        .init(id: "floating", name: "Floating", subtitle: "Gentle drifting motion", style: make(id: "floating") {
            $0.letterWave = 0.4
            $0.smoothness = 0.85
            $0.wordLift = 8
            $0.cascade = 0.6
            $0.animation = LyricAnimation(style: .float, intensity: 0.55)
        }),
        .init(id: "spatial", name: "Spatial", subtitle: "Layered visual depth", style: make(id: "spatial") {
            $0.blur = 0.9
            $0.wordLift = 6
            $0.otherLineSizes = 0.82
            $0.fadeWithDistance = 0.9
            $0.animation = LyricAnimation(style: .scale, intensity: 0.8)
            $0.typography.activeScale = 1.12
            $0.effects.softFocus = 0.7
        }),
        .init(id: "outline", name: "Outline", subtitle: "Stroked typography", style: make(id: "outline") {
            $0.glow = 0.2
            $0.unsungBrightness = 0.45
            $0.animation = LyricAnimation(style: .smoothReveal, intensity: 0.5)
            $0.effects.outlineWidth = 2.2
        }),
        .init(id: "glitch", name: "Glitch", subtitle: "Controlled digital distortion", style: make(id: "glitch") {
            $0.letterWave = 0.6
            $0.fillSoftness = 0.08
            $0.wordLift = 3
            $0.cascade = 0.85
            $0.animation = LyricAnimation(style: .bounce, intensity: 0.9)
            $0.effects = LyricEffects(chromatic: 0.7, scanlines: 0.12)
        }),
        .init(id: "dream", name: "Dream", subtitle: "Soft atmospheric glow", style: make(id: "dream") {
            $0.glow = 0.85
            $0.blur = 0.55
            $0.smoothness = 0.9
            $0.glowSpread = 24
            $0.fillSoftness = 0.6
            $0.unsungBrightness = 0.36
            $0.cascade = 0.5
            $0.animation = LyricAnimation(style: .blurTransition, intensity: 0.6)
            $0.effects = LyricEffects(bloom: 0.8, softFocus: 0.4)
        }),
        .init(id: "retro", name: "Retro", subtitle: "Vintage-inspired type", style: make(id: "retro") {
            $0.glow = 0.35
            $0.letterWave = 0.3
            $0.wordLift = 2
            $0.unsungBrightness = 0.48
            $0.typography = LyricTypography(design: .serif, activeWeight: .black, tracking: 1.5, capitalization: .uppercase)
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#FFB347")
            $0.animation = LyricAnimation(style: .smoothReveal, intensity: 0.5)
            $0.effects.scanlines = 0.08
        }),
        .init(id: "editorial", name: "Editorial", subtitle: "Magazine-inspired layout", style: make(id: "editorial") {
            $0.textSize = 0.95
            $0.glow = 0.1
            $0.unsungBrightness = 0.5
            $0.fadeWithDistance = 0.3
            $0.cascade = 0.2
            $0.lineSpacing = 1.15
            $0.typography = LyricTypography(design: .serif, activeWeight: .bold, inactiveWeight: .regular, tracking: 0.4)
            $0.layout = LyricLayout(mode: .standard, horizontalPadding: 18)
            $0.animation = LyricAnimation(style: .slide, intensity: 0.5)
        }),
        .init(id: "spotlight", name: "Spotlight", subtitle: "Everything but the sung line fades", style: make(id: "spotlight") {
            $0.blur = 0.75
            $0.unsungBrightness = 0.3
            $0.otherLineSizes = 0.85
            $0.fadeWithDistance = 1.1
            $0.backgroundSize = 1.2
            $0.backgroundBrightness = 0.9
            $0.layout = LyricLayout(mode: .focus)
            $0.animation = LyricAnimation(style: .spotlight, intensity: 0.8)
        }),
        .init(id: "aurora", name: "Aurora", subtitle: "Animated color gradients", style: make(id: "aurora") {
            $0.glow = 0.5
            $0.fillSoftness = 0.55
            $0.unsungBrightness = 0.42
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#43E97B", hex2: "#38F9D7")
            $0.animation = LyricAnimation(style: .gradientProgression, intensity: 0.8)
        }),
        .init(id: "pulse", name: "Pulse", subtitle: "Emphasis that breathes", style: make(id: "pulse") {
            $0.glow = 0.7
            $0.letterWave = 0.5
            $0.fillSoftness = 0.4
            $0.wordLift = 6
            $0.animation = LyricAnimation(style: .glowPulse, intensity: 0.9)
        }),
        .init(id: "concert", name: "Concert", subtitle: "Large performance lyrics", style: make(id: "concert") {
            $0.textSize = 1.22
            $0.glow = 0.8
            $0.wordLift = 7
            $0.unsungBrightness = 0.5
            $0.otherLineSizes = 0.85
            $0.fadeWithDistance = 0.6
            $0.lineSpacing = 1.25
            $0.typography.activeWeight = .heavy
            $0.typography.inactiveWeight = .bold
            $0.animation = LyricAnimation(style: .spring, intensity: 0.8)
        }),
        .init(id: "ink", name: "Ink", subtitle: "High-contrast editorial", style: make(id: "ink") {
            $0.glow = 0.0
            $0.letterWave = 0
            $0.blur = 0.2
            $0.unsungBrightness = 0.5
            $0.otherLineSizes = 1.0
            $0.fadeWithDistance = 0.2
            $0.typography = LyricTypography(design: .serif, activeWeight: .black, inactiveWeight: .medium)
            $0.animation = LyricAnimation(style: .fade, intensity: 0.35)
            $0.effects.outlineWidth = 0.8
        }),
        .init(id: "chromatic", name: "Chromatic", subtitle: "Controlled color separation", style: make(id: "chromatic") {
            $0.glow = 0.3
            $0.fillSoftness = 0.35
            $0.unsungBrightness = 0.44
            $0.animation = LyricAnimation(style: .smoothReveal, intensity: 0.6)
            $0.effects.chromatic = 0.55
        }),
        .init(id: "ambient", name: "Ambient", subtitle: "Subtle atmospheric calm", style: make(id: "ambient") {
            $0.glow = 0.4
            $0.letterWave = 0.2
            $0.blur = 0.6
            $0.smoothness = 0.9
            $0.unsungBrightness = 0.3
            $0.fadeWithDistance = 0.85
            $0.cascade = 0.4
            $0.backgroundSize = 1.1
            $0.backgroundBrightness = 0.5
            $0.animation = LyricAnimation(style: .float, intensity: 0.4)
            $0.effects = LyricEffects(particles: 0.35, softFocus: 0.5)
        }),
        .init(id: "duet", name: "Duet", subtitle: "Alternating vocal alignment", style: make(id: "duet") {
            $0.glow = 0.4
            $0.wordLift = 4
            $0.unsungBrightness = 0.46
            $0.colors.vocal = LyricColorSpec(kind: .solid, hex: "#9EC5FF", opacity: 0.85)
            $0.layout = LyricLayout(mode: .duet, alternateVocalAlignment: true)
            $0.animation = LyricAnimation(style: .spring, intensity: 0.55)
        }),
        .init(id: "studio", name: "Studio", subtitle: "Balanced advanced preset", style: make(id: "studio") {
            $0.textSize = 1.05
            $0.glow = 0.5
            $0.letterWave = 0.35
            $0.blur = 0.4
            $0.smoothness = 0.6
            $0.glowSpread = 16
            $0.fillSoftness = 0.4
            $0.wordLift = 4.5
            $0.unsungBrightness = 0.4
            $0.otherLineSizes = 0.93
            $0.fadeWithDistance = 0.55
            $0.cascade = 0.45
            $0.lineSpacing = 1.05
            $0.backgroundSize = 0.85
            $0.backgroundBrightness = 0.55
            $0.typography = LyricTypography(design: .rounded, tracking: 0)
            $0.animation = LyricAnimation(style: .spring, intensity: 0.6)
            $0.effects.bloom = 0.25
        }),
    ]

    public static func definition(for id: String) -> LyricStyleDefinition? {
        builtIns.first { $0.id == id }
    }

    public static func name(for id: String) -> String {
        definition(for: id)?.name ?? "Custom"
    }

    private static func make(
        id: String,
        configure: (inout LyricCustomization) -> Void = { _ in }
    ) -> LyricCustomization {
        var style = LyricCustomization(
            activeStyleId: id,
            preset: LyricStylePreset(rawValue: id) ?? .default
        )
        configure(&style)
        style.sanitize()
        return style
    }
}
