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
    /// Fallback style — matches `LyricStyleDocument.factoryStyleId` so
    /// resetting or losing a style lands on the modern factory default.
    public static let defaultStyleId = LyricStyleDocument.factoryStyleId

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

        .init(id: "velvet", name: "Velvet", subtitle: "Soft refined contrast", style: make(id: "velvet") {
            $0.textSize = 0.98
            $0.glow = 0.32
            $0.letterWave = 0.18
            $0.blur = 0.35
            $0.smoothness = 0.9
            $0.wordLift = 2.5
            $0.unsungBrightness = 0.36
            $0.fadeWithDistance = 0.5
            $0.cascade = 0.25
            $0.lineSpacing = 1.12
            $0.typography = LyricTypography(design: .serif, activeWeight: .semibold, inactiveWeight: .regular, tracking: 0.1, activeScale: 1.04)
            $0.animation = LyricAnimation(style: .smoothReveal, speed: 0.82, intensity: 0.45, damping: 0.9)
            $0.background = LyricBackground(kind: .gradient, hex: "#160D18", hex2: "#2A152A", hex3: "#09070D", dim: 0.2, vignette: 0.2)
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#F4D7E8")
            $0.effects = LyricEffects(bloom: 0.24, softFocus: 0.18)
        }),
        .init(id: "prism", name: "Prism", subtitle: "Controlled spectral highlights", style: make(id: "prism") {
            $0.glow = 0.42
            $0.fillSoftness = 0.44
            $0.wordLift = 3.5
            $0.unsungBrightness = 0.34
            $0.typography.activeWeight = .bold
            $0.typography.activeScale = 1.06
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#59D9FF", hex2: "#FF5CE1", angle: 25)
            $0.animation = LyricAnimation(style: .prism, speed: 0.86, intensity: 0.68)
            $0.background = LyricBackground(kind: .black, dim: 0.18, vignette: 0.28)
            $0.effects = LyricEffects(bloom: 0.28, chromatic: 0.34)
        }),
        .init(id: "liquid", name: "Liquid", subtitle: "Fluid color movement", style: make(id: "liquid") {
            $0.glow = 0.55
            $0.letterWave = 0.28
            $0.fillSoftness = 0.72
            $0.smoothness = 0.95
            $0.wordLift = 4
            $0.cascade = 0.55
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#2DE1FC", hex2: "#A06CD5", angle: 135)
            $0.animation = LyricAnimation(style: .float, speed: 0.78, intensity: 0.62)
            $0.background = LyricBackground(kind: .animatedGradient, hex: "#06121E", hex2: "#123B4F", hex3: "#261544", dim: 0.24, animationSpeed: 0.55)
            $0.effects = LyricEffects(bloom: 0.32, softFocus: 0.22)
        }),
        .init(id: "midnight", name: "Midnight", subtitle: "Dark atmospheric lyrics", style: make(id: "midnight") {
            $0.textSize = 1.0
            $0.glow = 0.38
            $0.blur = 0.5
            $0.smoothness = 0.8
            $0.unsungBrightness = 0.28
            $0.fadeWithDistance = 0.9
            $0.typography = LyricTypography(design: .serif, activeWeight: .semibold, inactiveWeight: .regular, tracking: 0.7)
            $0.colors.active = LyricColorSpec(kind: .solid, hex: "#DCE7FF")
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#AFC7FF")
            $0.animation = LyricAnimation(style: .cinematic, speed: 0.76, intensity: 0.55)
            $0.background = LyricBackground(kind: .black, dim: 0.08, vignette: 0.45)
            $0.effects = LyricEffects(bloom: 0.22, softFocus: 0.45)
        }),
        .init(id: "paper", name: "Paper", subtitle: "Reading-oriented print style", style: make(id: "paper") {
            $0.textSize = 0.9
            $0.glow = 0
            $0.letterWave = 0
            $0.blur = 0
            $0.wordLift = 0
            $0.unsungBrightness = 0.55
            $0.otherLineSizes = 1
            $0.fadeWithDistance = 0.15
            $0.lineSpacing = 1.32
            $0.typography = LyricTypography(design: .serif, activeWeight: .semibold, inactiveWeight: .regular, tracking: 0.25, activeScale: 1.0)
            $0.colors.active = LyricColorSpec(kind: .solid, hex: "#2D241A")
            $0.colors.previous = LyricColorSpec(kind: .solid, hex: "#6C5F4D")
            $0.colors.upcoming = LyricColorSpec(kind: .solid, hex: "#514737")
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#9C4A20")
            $0.animation = LyricAnimation(style: .fade, intensity: 0.22)
            $0.layout = LyricLayout(mode: .reading, horizontalPadding: 20)
            $0.background = LyricBackground(kind: .solid, hex: "#F1E8D6", dim: 0, vignette: 0.08, grain: 0.12)
        }),
        .init(id: "terminal", name: "Terminal", subtitle: "Monospaced retro readout", style: make(id: "terminal") {
            $0.textSize = 0.86
            $0.glow = 0.34
            $0.letterWave = 0
            $0.smoothness = 0.2
            $0.fillSoftness = 0.1
            $0.wordLift = 0
            $0.unsungBrightness = 0.38
            $0.cascade = 0.35
            $0.typography = LyricTypography(design: .monospaced, activeWeight: .semibold, inactiveWeight: .regular, tracking: 0.5)
            $0.colors.active = LyricColorSpec(kind: .solid, hex: "#B8FFB8")
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#38FF74")
            $0.animation = LyricAnimation(style: .typewriter, intensity: 0.5)
            $0.background = LyricBackground(kind: .black, dim: 0.05, vignette: 0.15)
            $0.effects = LyricEffects(chromatic: 0.1, scanlines: 0.16)
        }),
        .init(id: "holographic", name: "Holographic", subtitle: "Layered color separation", style: make(id: "holographic") {
            $0.glow = 0.62
            $0.fillSoftness = 0.48
            $0.wordLift = 4
            $0.unsungBrightness = 0.34
            $0.typography.activeWeight = .bold
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#9DF7FF", hex2: "#FF9DE2", angle: 60)
            $0.animation = LyricAnimation(style: .smoothReveal, intensity: 0.68)
            $0.background = LyricBackground(kind: .black, dim: 0.15, vignette: 0.24)
            $0.effects = LyricEffects(bloom: 0.42, chromatic: 0.86)
        }),
        .init(id: "echo", name: "Echo", subtitle: "Soft trailing emphasis", style: make(id: "echo") {
            $0.glow = 0.48
            $0.letterWave = 0.55
            $0.blur = 0.45
            $0.smoothness = 0.8
            $0.wordLift = 5
            $0.cascade = 0.95
            $0.fadeWithDistance = 0.75
            $0.animation = LyricAnimation(style: .blurTransition, speed: 0.82, intensity: 0.7)
            $0.textStates.previousLine = LyricLineStateVisual(opacity: 0.48, blur: 2.2, offsetY: -4)
            $0.textStates.distantUpcomingLine = LyricLineStateVisual(opacity: 0.52, blur: 1.6, offsetY: 4)
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#FFFFFF", hex2: "#86A8FF", angle: 0)
            $0.background = LyricBackground(kind: .gradient, hex: "#070812", hex2: "#111A30", hex3: "#050509", dim: 0.18)
            $0.effects = LyricEffects(chromatic: 0.28, softFocus: 0.36)
        }),
        .init(id: "focus", name: "Focus", subtitle: "Only the active line", style: make(id: "focus") {
            $0.textSize = 1.08
            $0.glow = 0.25
            $0.letterWave = 0.12
            $0.wordLift = 2
            $0.unsungBrightness = 0.42
            $0.fadeWithDistance = 1.2
            $0.lineSpacing = 1.05
            $0.typography.activeWeight = .bold
            $0.animation = LyricAnimation(style: .spotlight, intensity: 0.62)
            $0.textStates.previousLine = LyricLineStateVisual(opacity: 0.5, blur: 1.5)
            $0.textStates.nextLine = LyricLineStateVisual(opacity: 0.62, blur: 0.8)
            $0.textStates.distantUpcomingLine = LyricLineStateVisual(opacity: 0.38, blur: 2.5)
            $0.layout = LyricLayout(mode: .focus, edgeFade: 0.5)
            $0.background = LyricBackground(kind: .black, dim: 0.12, vignette: 0.35)
        }),
        .init(id: "horizon", name: "Horizon", subtitle: "Vertical gradient composition", style: make(id: "horizon") {
            $0.textSize = 1.02
            $0.glow = 0.36
            $0.fillSoftness = 0.5
            $0.unsungBrightness = 0.35
            $0.lineSpacing = 1.18
            $0.typography = LyricTypography(design: .rounded, activeWeight: .bold, inactiveWeight: .medium, tracking: 0.2)
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#FFB56B", hex2: "#7C8CFF", angle: 90)
            $0.animation = LyricAnimation(style: .gradientProgression, speed: 0.85, intensity: 0.56)
            $0.layout = LyricLayout(mode: .centered, horizontalPadding: 24)
            $0.background = LyricBackground(kind: .gradient, hex: "#100A22", hex2: "#1D2548", hex3: "#03040A", dim: 0.18, vignette: 0.25)
        }),
        .init(id: "luminous", name: "Luminous", subtitle: "Crisp illuminated type", style: make(id: "luminous") {
            $0.glow = 0.82
            $0.glowSpread = 24
            $0.fillSoftness = 0.32
            $0.wordLift = 3
            $0.unsungBrightness = 0.38
            $0.typography.activeWeight = .heavy
            $0.typography.activeScale = 1.05
            $0.colors.active = LyricColorSpec(kind: .solid, hex: "#FFFFFF")
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#DDFBFF")
            $0.animation = LyricAnimation(style: .glowPulse, speed: 0.9, intensity: 0.58)
            $0.background = LyricBackground(kind: .black, dim: 0.16)
            $0.effects = LyricEffects(bloom: 0.72)
        }),
        .init(id: "frost", name: "Frost", subtitle: "Cool translucent treatment", style: make(id: "frost") {
            $0.textSize = 0.98
            $0.glow = 0.28
            $0.blur = 0.5
            $0.smoothness = 0.85
            $0.unsungBrightness = 0.4
            $0.typography = LyricTypography(design: .rounded, activeWeight: .semibold, inactiveWeight: .medium, tracking: 0.3)
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#C7F3FF")
            $0.colors.capsule = LyricColorSpec(kind: .solid, hex: "#D8F7FF", opacity: 0.12)
            $0.animation = LyricAnimation(style: .smoothReveal, speed: 0.82, intensity: 0.46)
            $0.background = LyricBackground(kind: .gradient, hex: "#07131D", hex2: "#102B3C", hex3: "#03080E", dim: 0.22)
            $0.effects = LyricEffects(highlightCapsule: true, bloom: 0.18, softFocus: 0.5)
        }),
        .init(id: "ember", name: "Ember", subtitle: "Warm atmospheric glow", style: make(id: "ember") {
            $0.textSize = 1.04
            $0.glow = 0.66
            $0.glowSpread = 22
            $0.letterWave = 0.25
            $0.wordLift = 4
            $0.unsungBrightness = 0.34
            $0.typography.activeWeight = .bold
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#FFD166", hex2: "#EF476F", angle: 20)
            $0.animation = LyricAnimation(style: .glowPulse, speed: 0.72, intensity: 0.66)
            $0.background = LyricBackground(kind: .animatedGradient, hex: "#160807", hex2: "#3A130F", hex3: "#090405", dim: 0.2, vignette: 0.28, animationSpeed: 0.42)
            $0.effects = LyricEffects(bloom: 0.48, particles: 0.18)
        }),
        .init(id: "eclipse", name: "Eclipse", subtitle: "Dramatic restrained contrast", style: make(id: "eclipse") {
            $0.textSize = 1.12
            $0.glow = 0.18
            $0.blur = 0.7
            $0.unsungBrightness = 0.24
            $0.otherLineSizes = 0.82
            $0.fadeWithDistance = 1.15
            $0.typography = LyricTypography(activeWeight: .black, inactiveWeight: .medium, tracking: -0.5, activeScale: 1.1)
            $0.animation = LyricAnimation(style: .spotlight, speed: 0.78, intensity: 0.82)
            $0.layout = LyricLayout(mode: .centered, horizontalPadding: 20)
            $0.background = LyricBackground(kind: .black, dim: 0.06, vignette: 0.5)
            $0.effects = LyricEffects(shadow: LyricShadowSpec(enabled: true, hex: "#000000", radius: 12, x: 0, y: 5, opacity: 0.55))
        }),
        .init(id: "spectrum", name: "Spectrum", subtitle: "Rhythmic color fallback", style: make(id: "spectrum") {
            $0.glow = 0.5
            $0.letterWave = 0.65
            $0.fillSoftness = 0.5
            $0.wordLift = 5
            $0.cascade = 0.7
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#00F5D4", hex2: "#9B5DE5", angle: 45)
            $0.animation = LyricAnimation(style: .wave, speed: 0.9, intensity: 0.74)
            $0.background = LyricBackground(kind: .black, dim: 0.18)
            $0.effects = LyricEffects(bloom: 0.3, chromatic: 0.42)
        }),
        .init(id: "mosaic", name: "Mosaic", subtitle: "Structured geometric highlights", style: make(id: "mosaic") {
            $0.glow = 0.22
            $0.fillSoftness = 0.08
            $0.wordLift = 2
            $0.unsungBrightness = 0.42
            $0.typography = LyricTypography(design: .rounded, activeWeight: .heavy, inactiveWeight: .semibold, tracking: 0.8, capitalization: .uppercase)
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#FFFFFF")
            $0.colors.capsule = LyricColorSpec(kind: .gradient, hex: "#FF6B6B", hex2: "#4ECDC4", angle: 0, opacity: 0.18)
            $0.animation = LyricAnimation(style: .sequentialReveal, intensity: 0.55)
            $0.layout = LyricLayout(mode: .centered, horizontalPadding: 22)
            $0.effects = LyricEffects(highlightCapsule: true, outlineWidth: 0.8)
        }),
        .init(id: "poetry", name: "Poetry", subtitle: "Spacious editorial verse", style: make(id: "poetry") {
            $0.textSize = 0.92
            $0.glow = 0.08
            $0.letterWave = 0
            $0.blur = 0.15
            $0.unsungBrightness = 0.48
            $0.otherLineSizes = 1
            $0.fadeWithDistance = 0.22
            $0.lineSpacing = 1.45
            $0.typography = LyricTypography(design: .serif, activeWeight: .medium, inactiveWeight: .regular, italic: true, tracking: 0.4)
            $0.animation = LyricAnimation(style: .fade, speed: 0.72, intensity: 0.3)
            $0.layout = LyricLayout(mode: .reading, horizontalPadding: 30, scrollAnchor: 0.46)
            $0.background = LyricBackground(kind: .gradient, hex: "#11100F", hex2: "#211D19", hex3: "#070707", dim: 0.12, grain: 0.08)
        }),
        .init(id: "whisper", name: "Whisper", subtitle: "Gentle restrained emphasis", style: make(id: "whisper") {
            $0.textSize = 0.88
            $0.glow = 0.16
            $0.letterWave = 0.12
            $0.blur = 0.3
            $0.smoothness = 0.95
            $0.wordLift = 1
            $0.unsungBrightness = 0.3
            $0.fadeWithDistance = 0.55
            $0.cascade = 0.18
            $0.typography = LyricTypography(activeWeight: .medium, inactiveWeight: .regular, tracking: 0.35)
            $0.animation = LyricAnimation(style: .float, speed: 0.62, intensity: 0.28, damping: 0.92)
            $0.background = LyricBackground(kind: .gradient, hex: "#0B0C12", hex2: "#171923", hex3: "#050609", dim: 0.2, vignette: 0.2)
            $0.effects = LyricEffects(softFocus: 0.28)
        }),
        .init(id: "monument", name: "Monument", subtitle: "Oversized architectural type", style: make(id: "monument") {
            $0.textSize = 1.42
            $0.glow = 0.16
            $0.letterWave = 0
            $0.wordLift = 1
            $0.unsungBrightness = 0.5
            $0.otherLineSizes = 0.78
            $0.fadeWithDistance = 0.8
            $0.lineSpacing = 0.92
            $0.typography = LyricTypography(activeWeight: .black, inactiveWeight: .heavy, tracking: -1.2, activeScale: 1.08, capitalization: .uppercase)
            $0.animation = LyricAnimation(style: .scale, speed: 0.74, intensity: 0.72)
            $0.textStates.previousLine = LyricLineStateVisual(opacity: 0.45, scale: 0.88)
            $0.textStates.nextLine = LyricLineStateVisual(opacity: 0.7, scale: 0.92)
            $0.textStates.distantUpcomingLine = LyricLineStateVisual(opacity: 0.42, scale: 0.88)
            $0.textStates.words.activeScale = 1.08
            $0.textStates.words.completedScale = 0.98
            $0.layout = LyricLayout(mode: .compact, horizontalPadding: 12)
            $0.background = LyricBackground(kind: .black, dim: 0.1, vignette: 0.32)
            $0.effects = LyricEffects(outlineWidth: 1.2)
        }),
        .init(id: "ripple", name: "Ripple", subtitle: "Wave-like word motion", style: make(id: "ripple") {
            $0.textSize = 1.04
            $0.glow = 0.44
            $0.letterWave = 0.55
            $0.fillSoftness = 0.42
            $0.wordLift = 5
            $0.cascade = 0.65
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#73E2FF", hex2: "#A78BFA", angle: 15)
            $0.animation = LyricAnimation(style: .ripple, speed: 0.92, intensity: 0.78, damping: 0.7)
            $0.background = LyricBackground(kind: .animatedGradient, hex: "#06111D", hex2: "#10233A", hex3: "#03070E", dim: 0.18, animationSpeed: 0.35)
        }),
        .init(id: "flip", name: "Flip", subtitle: "Dimensional line turnover", style: make(id: "flip") {
            $0.textSize = 1.08
            $0.glow = 0.28
            $0.letterWave = 0.22
            $0.wordLift = 3
            $0.unsungBrightness = 0.4
            $0.typography.activeWeight = .heavy
            $0.animation = LyricAnimation(style: .flip, speed: 0.88, intensity: 0.76, damping: 0.68)
            $0.textStates.previousLine = LyricLineStateVisual(opacity: 0.48, scale: 0.92, blur: 1.2)
            $0.textStates.distantUpcomingLine = LyricLineStateVisual(opacity: 0.52, scale: 0.9, blur: 1.5)
            $0.background = LyricBackground(kind: .black, dim: 0.14, vignette: 0.3)
        }),
        .init(id: "laser", name: "Laser", subtitle: "Precise high-energy sweep", style: make(id: "laser") {
            $0.glow = 0.9
            $0.glowSpread = 18
            $0.fillSoftness = 0.05
            $0.wordLift = 2
            $0.unsungBrightness = 0.3
            $0.typography = LyricTypography(design: .monospaced, activeWeight: .bold, inactiveWeight: .medium, tracking: 0.8, capitalization: .uppercase)
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#00FFD1", hex2: "#FF2BD6", angle: 0)
            $0.animation = LyricAnimation(style: .laserSweep, speed: 1.12, intensity: 0.9)
            $0.background = LyricBackground(kind: .black, dim: 0.08, vignette: 0.34)
            $0.effects = LyricEffects(chromatic: 0.28, scanlines: 0.18)
        }),
        .init(id: "magnetic", name: "Magnetic", subtitle: "Snapping sung-word emphasis", style: make(id: "magnetic") {
            $0.textSize = 1.05
            $0.glow = 0.38
            $0.fillSoftness = 0.18
            $0.wordLift = 6
            $0.unsungBrightness = 0.36
            $0.typography.activeWeight = .black
            $0.animation = LyricAnimation(style: .magnetic, speed: 1.02, intensity: 0.82, damping: 0.58)
            $0.textStates.words.activeScale = 1.11
            $0.textStates.words.completedScale = 0.95
            $0.background = LyricBackground(kind: .gradient, hex: "#100D18", hex2: "#1B1530", hex3: "#06050A", dim: 0.16)
        }),
        .init(id: "orbit", name: "Orbit", subtitle: "Curved floating emphasis", style: make(id: "orbit") {
            $0.textSize = 1.02
            $0.glow = 0.4
            $0.letterWave = 0.36
            $0.wordLift = 6
            $0.cascade = 0.72
            $0.animation = LyricAnimation(style: .orbit, speed: 0.78, intensity: 0.64, damping: 0.76)
            $0.typography = LyricTypography(design: .rounded, activeWeight: .bold, inactiveWeight: .medium, tracking: 0.2)
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#FFD6A5", hex2: "#9BF6FF", angle: 75)
            $0.background = LyricBackground(kind: .mesh, hex: "#07101D", hex2: "#1E1B3A", hex3: "#05070D", dim: 0.2)
        }),
        .init(id: "neon-pulse", name: "Neon Pulse", subtitle: "Pulsing electric glow", style: make(id: "neon-pulse") {
            $0.glow = 1
            $0.glowSpread = 30
            $0.fillSoftness = 0.28
            $0.wordLift = 3
            $0.unsungBrightness = 0.32
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#39FF14", hex2: "#00E5FF", angle: 0)
            $0.animation = LyricAnimation(style: .neonPulse, speed: 1.08, intensity: 0.88)
            $0.background = LyricBackground(kind: .black, dim: 0.1, vignette: 0.38)
            $0.effects = LyricEffects(bloom: 0.8, chromatic: 0.22)
        }),
        .init(id: "cascade", name: "Cascade", subtitle: "Sequential wordfall reveal", style: make(id: "cascade") {
            $0.textSize = 1.06
            $0.glow = 0.36
            $0.letterWave = 0.62
            $0.fillSoftness = 0.2
            $0.wordLift = 5
            $0.cascade = 1.0
            $0.typography.activeWeight = .bold
            $0.colors.sungWord = LyricColorSpec(kind: .gradient, hex: "#FACC15", hex2: "#FB7185", angle: 25)
            $0.animation = LyricAnimation(style: .cascadeWords, speed: 0.96, intensity: 0.78, damping: 0.68)
            $0.textStates.words.activeScale = 1.09
            $0.textStates.words.upcomingOpacity = 0.68
            $0.background = LyricBackground(kind: .gradient, hex: "#130A07", hex2: "#28130D", hex3: "#060303", dim: 0.18)
        }),
        .init(id: "rhythm", name: "Rhythm", subtitle: "Timing-driven emphasis", style: make(id: "rhythm") {
            $0.textSize = 1.06
            $0.glow = 0.45
            $0.letterWave = 0.8
            $0.fillSoftness = 0.25
            $0.wordLift = 7
            $0.unsungBrightness = 0.34
            $0.cascade = 0.75
            $0.typography.activeWeight = .heavy
            $0.colors.sungWord = LyricColorSpec(kind: .solid, hex: "#7CFF6B")
            $0.animation = LyricAnimation(style: .karaoke, speed: 1.05, intensity: 0.88, damping: 0.72)
            $0.textStates.words.activeScale = 1.12
            $0.textStates.words.completedScale = 0.96
            $0.textStates.words.upcomingOpacity = 0.72
            $0.background = LyricBackground(kind: .black, dim: 0.16)
            $0.effects = LyricEffects(bloom: 0.22)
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
