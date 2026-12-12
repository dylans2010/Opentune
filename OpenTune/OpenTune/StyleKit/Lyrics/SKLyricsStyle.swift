import SwiftUI

// MARK: - Lyrics style configuration

enum SKLyricLineState: String, Codable, Sendable, CaseIterable, Identifiable {
    case active, inactive, previous, upcoming, backgroundVocal, translation, romanization

    var id: String { rawValue }
}

enum SKLyricsPresentation: String, Codable, Sendable, CaseIterable, Identifiable {
    case standard, fullscreen, compact, subtitle, singleLine

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .standard: return String(localized: "Standard")
        case .fullscreen: return String(localized: "Full Screen")
        case .compact: return String(localized: "Compact")
        case .subtitle: return String(localized: "Subtitle")
        case .singleLine: return String(localized: "Single Line")
        }
    }
}

enum SKLyricVerticalPosition: String, Codable, Sendable, CaseIterable, Identifiable {
    case top, center, bottom

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .top: return String(localized: "Top")
        case .center: return String(localized: "Center")
        case .bottom: return String(localized: "Bottom")
        }
    }
}

enum SKLyricAutoScroll: String, Codable, Sendable, CaseIterable, Identifiable {
    case smooth, instant, off

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .smooth: return String(localized: "Smooth")
        case .instant: return String(localized: "Instant")
        case .off: return String(localized: "Off")
        }
    }
}

enum SKLyricAnimationStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case smoothReveal, wordHighlight, syllableHighlight, characterReveal, karaoke,
         gradientProgression, typewriter, fade, scale, spring, bounce, floating,
         slide, blurTransition, glowPulse, wave, elastic, beatReactive, spotlight,
         cinematic, wordEmphasis

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .smoothReveal: return String(localized: "Smooth Reveal")
        case .wordHighlight: return String(localized: "Word by Word")
        case .syllableHighlight: return String(localized: "Syllable by Syllable")
        case .characterReveal: return String(localized: "Character Reveal")
        case .karaoke: return String(localized: "Karaoke")
        case .gradientProgression: return String(localized: "Gradient Progression")
        case .typewriter: return String(localized: "Typewriter")
        case .fade: return String(localized: "Fade")
        case .scale: return String(localized: "Scale")
        case .spring: return String(localized: "Spring")
        case .bounce: return String(localized: "Bounce")
        case .floating: return String(localized: "Floating")
        case .slide: return String(localized: "Slide")
        case .blurTransition: return String(localized: "Blur Transition")
        case .glowPulse: return String(localized: "Glow Pulse")
        case .wave: return String(localized: "Wave")
        case .elastic: return String(localized: "Elastic")
        case .beatReactive: return String(localized: "Beat Reactive")
        case .spotlight: return String(localized: "Spotlight")
        case .cinematic: return String(localized: "Cinematic")
        case .wordEmphasis: return String(localized: "Per-Word Emphasis")
        }
    }

    /// Whether the style depends on per-word timing. When a lyric source only
    /// provides line-level timing the animation engine falls back to the
    /// line-level reveal rather than fabricating word timing.
    var needsWordTiming: Bool {
        switch self {
        case .wordHighlight, .syllableHighlight, .karaoke, .wordEmphasis:
            return true
        default:
            return false
        }
    }
}

enum SKAnimationEasing: String, Codable, Sendable, CaseIterable, Identifiable {
    case linear, easeIn, easeOut, easeInOut, spring, smooth

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .linear: return String(localized: "Linear")
        case .easeIn: return String(localized: "Ease In")
        case .easeOut: return String(localized: "Ease Out")
        case .easeInOut: return String(localized: "Ease In Out")
        case .spring: return String(localized: "Spring")
        case .smooth: return String(localized: "Smooth")
        }
    }
}

enum SKTranslationPresentation: String, Codable, Sendable, CaseIterable, Identifiable {
    case bilingual, originalOnly, translationOnly, romanized

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .bilingual: return String(localized: "Original + Translation")
        case .originalOnly: return String(localized: "Original Only")
        case .translationOnly: return String(localized: "Translation Only")
        case .romanized: return String(localized: "Romanized")
        }
    }
}

enum SKAuxiliaryPlacement: String, Codable, Sendable, CaseIterable, Identifiable {
    case below, inline, replace

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .below: return String(localized: "Below Original")
        case .inline: return String(localized: "Inline")
        case .replace: return String(localized: "Replace Original")
        }
    }
}

enum SKCensorshipAppearance: String, Codable, Sendable, CaseIterable, Identifiable {
    case asterisks, bullets, dashes, blocks, hidden, blurred, custom

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .asterisks: return String(localized: "Asterisks")
        case .bullets: return String(localized: "Bullets")
        case .dashes: return String(localized: "Dashes")
        case .blocks: return String(localized: "Blocks")
        case .hidden: return String(localized: "Hidden")
        case .blurred: return String(localized: "Blurred")
        case .custom: return String(localized: "Custom")
        }
    }

    /// Masking character applied per censored character. `hidden` returns an
    /// empty marker handled separately by the masker.
    var marker: String {
        switch self {
        case .asterisks: return "*"
        case .bullets: return "•"
        case .dashes: return "—"
        case .blocks: return "█"
        case .blurred: return "▓"
        case .hidden, .custom: return "•"
        }
    }
}

// MARK: - Sub-configurations

struct SKLyricsTypography: Codable, Hashable, Sendable {
    var primary = SKTextStyle()
    var backgroundVocal = SKTextStyle()
    var translation = SKTextStyle()
    var romanization = SKTextStyle()
    var activeSizeScale: Double = 1.0
    var inactiveSizeScale: Double = 0.9
    var previousSizeScale: Double = 0.9
    var upcomingSizeScale: Double = 0.9
    var paragraphSpacing: Double = 1.0
    var alignment: SKHorizontalAlignment = .leading
    var indentation: Double = 0
    var textWidth: Double = 1.0   // fraction of available width

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        primary = try c.decodeIfPresent(SKTextStyle.self, forKey: .primary) ?? SKTextStyle()
        backgroundVocal = try c.decodeIfPresent(SKTextStyle.self, forKey: .backgroundVocal) ?? SKTextStyle()
        translation = try c.decodeIfPresent(SKTextStyle.self, forKey: .translation) ?? SKTextStyle()
        romanization = try c.decodeIfPresent(SKTextStyle.self, forKey: .romanization) ?? SKTextStyle()
        activeSizeScale = try c.decodeIfPresent(Double.self, forKey: .activeSizeScale) ?? 1.0
        inactiveSizeScale = try c.decodeIfPresent(Double.self, forKey: .inactiveSizeScale) ?? 0.9
        previousSizeScale = try c.decodeIfPresent(Double.self, forKey: .previousSizeScale) ?? 0.9
        upcomingSizeScale = try c.decodeIfPresent(Double.self, forKey: .upcomingSizeScale) ?? 0.9
        paragraphSpacing = try c.decodeIfPresent(Double.self, forKey: .paragraphSpacing) ?? 1.0
        alignment = try c.decodeIfPresent(SKHorizontalAlignment.self, forKey: .alignment) ?? .leading
        indentation = try c.decodeIfPresent(Double.self, forKey: .indentation) ?? 0
        textWidth = try c.decodeIfPresent(Double.self, forKey: .textWidth) ?? 1.0
    }
}

struct SKLyricsColors: Codable, Hashable, Sendable {
    var active = SKColorSpec(hex: "#FFFFFF")
    var inactive = SKColorSpec(hex: "#FFFFFF", opacity: 0.55)
    var previous = SKColorSpec(hex: "#FFFFFF", opacity: 0.45)
    var upcoming = SKColorSpec(hex: "#FFFFFF", opacity: 0.6)
    var backgroundVocal = SKColorSpec(hex: "#FFFFFF", opacity: 0.7)
    var translation = SKColorSpec(hex: "#FFFFFF", opacity: 0.75)
    var romanization = SKColorSpec(hex: "#FFFFFF", opacity: 0.75)
    var wordHighlight = SKColorSpec(hex: "#FFFFFF")
    var outline = SKColorSpec(hex: "#000000", opacity: 0.8)
    var highlightBackground = SKColorSpec(kind: .solid, hex: "#FFFFFF", opacity: 0.18)
    var textShadow = SKShadowSpec()
    var dynamicContrast = true
    var colorCycling = false
    var beatReactive = false
    /// Saturation applied to artwork-derived colors so they stay readable.
    var artworkSaturation: Double = 1.0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func spec(_ key: CodingKeys, _ fallback: SKColorSpec) throws -> SKColorSpec {
            try c.decodeIfPresent(SKColorSpec.self, forKey: key) ?? fallback
        }
        active = try spec(.active, SKColorSpec(hex: "#FFFFFF"))
        inactive = try spec(.inactive, SKColorSpec(hex: "#FFFFFF", opacity: 0.55))
        previous = try spec(.previous, SKColorSpec(hex: "#FFFFFF", opacity: 0.45))
        upcoming = try spec(.upcoming, SKColorSpec(hex: "#FFFFFF", opacity: 0.6))
        backgroundVocal = try spec(.backgroundVocal, SKColorSpec(hex: "#FFFFFF", opacity: 0.7))
        translation = try spec(.translation, SKColorSpec(hex: "#FFFFFF", opacity: 0.75))
        romanization = try spec(.romanization, SKColorSpec(hex: "#FFFFFF", opacity: 0.75))
        wordHighlight = try spec(.wordHighlight, SKColorSpec(hex: "#FFFFFF"))
        outline = try spec(.outline, SKColorSpec(hex: "#000000", opacity: 0.8))
        highlightBackground = try spec(.highlightBackground, SKColorSpec(kind: .solid, hex: "#FFFFFF", opacity: 0.18))
        textShadow = try c.decodeIfPresent(SKShadowSpec.self, forKey: .textShadow) ?? SKShadowSpec()
        dynamicContrast = try c.decodeIfPresent(Bool.self, forKey: .dynamicContrast) ?? true
        colorCycling = try c.decodeIfPresent(Bool.self, forKey: .colorCycling) ?? false
        beatReactive = try c.decodeIfPresent(Bool.self, forKey: .beatReactive) ?? false
        artworkSaturation = try c.decodeIfPresent(Double.self, forKey: .artworkSaturation) ?? 1.0
    }
}

struct SKLyricsLayout: Codable, Hashable, Sendable {
    var presentation: SKLyricsPresentation = .standard
    var verticalPosition: SKLyricVerticalPosition = .center
    var horizontalPadding: Double = 1.0   // multiplier of base padding
    var verticalPadding: Double = 1.0
    var visibleLineCount: Int = 0         // 0 = all
    var alternatingAlignment = false      // lead/backing vocal alternation
    var duetLayout = false
    var translationPlacement: SKAuxiliaryPlacement = .below
    var romanizationPlacement: SKAuxiliaryPlacement = .below
    var backgroundVocalPlacement: SKAuxiliaryPlacement = .inline
    var elementSpacing: Double = 1.0      // translation/romanization gap multiplier
    var autoScroll: SKLyricAutoScroll = .smooth
    var focusPosition: Double = 0.5       // 0 = top, 1 = bottom of viewport
    var edgeFading = true
    var inactiveBlur: Double = 0          // 0…1 mapped to blur radius
    var previousVisibility: Double = 1.0
    var upcomingVisibility: Double = 1.0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presentation = try c.decodeIfPresent(SKLyricsPresentation.self, forKey: .presentation) ?? .standard
        verticalPosition = try c.decodeIfPresent(SKLyricVerticalPosition.self, forKey: .verticalPosition) ?? .center
        horizontalPadding = try c.decodeIfPresent(Double.self, forKey: .horizontalPadding) ?? 1.0
        verticalPadding = try c.decodeIfPresent(Double.self, forKey: .verticalPadding) ?? 1.0
        visibleLineCount = try c.decodeIfPresent(Int.self, forKey: .visibleLineCount) ?? 0
        alternatingAlignment = try c.decodeIfPresent(Bool.self, forKey: .alternatingAlignment) ?? false
        duetLayout = try c.decodeIfPresent(Bool.self, forKey: .duetLayout) ?? false
        translationPlacement = try c.decodeIfPresent(SKAuxiliaryPlacement.self, forKey: .translationPlacement) ?? .below
        romanizationPlacement = try c.decodeIfPresent(SKAuxiliaryPlacement.self, forKey: .romanizationPlacement) ?? .below
        backgroundVocalPlacement = try c.decodeIfPresent(SKAuxiliaryPlacement.self, forKey: .backgroundVocalPlacement) ?? .inline
        elementSpacing = try c.decodeIfPresent(Double.self, forKey: .elementSpacing) ?? 1.0
        autoScroll = try c.decodeIfPresent(SKLyricAutoScroll.self, forKey: .autoScroll) ?? .smooth
        focusPosition = try c.decodeIfPresent(Double.self, forKey: .focusPosition) ?? 0.5
        edgeFading = try c.decodeIfPresent(Bool.self, forKey: .edgeFading) ?? true
        inactiveBlur = try c.decodeIfPresent(Double.self, forKey: .inactiveBlur) ?? 0
        previousVisibility = try c.decodeIfPresent(Double.self, forKey: .previousVisibility) ?? 1.0
        upcomingVisibility = try c.decodeIfPresent(Double.self, forKey: .upcomingVisibility) ?? 1.0
    }
}

struct SKLyricsAnimation: Codable, Hashable, Sendable {
    var style: SKLyricAnimationStyle = .smoothReveal
    var speed: Double = 1.0               // multiplier
    var duration: Double = 0.35           // seconds, base
    var damping: Double = 0.85            // spring damping fraction
    var intensity: Double = 0.6           // amplitude of movement/glow
    var easing: SKAnimationEasing = .easeOut
    var delay: Double = 0                 // seconds before line entrance
    var movementDistance: Double = 14     // points travelled on entrance
    var animateBackgroundVocals = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = try c.decodeIfPresent(SKLyricAnimationStyle.self, forKey: .style) ?? .smoothReveal
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1.0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0.35
        damping = try c.decodeIfPresent(Double.self, forKey: .damping) ?? 0.85
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 0.6
        easing = try c.decodeIfPresent(SKAnimationEasing.self, forKey: .easing) ?? .easeOut
        delay = try c.decodeIfPresent(Double.self, forKey: .delay) ?? 0
        movementDistance = try c.decodeIfPresent(Double.self, forKey: .movementDistance) ?? 14
        animateBackgroundVocals = try c.decodeIfPresent(Bool.self, forKey: .animateBackgroundVocals) ?? true
    }
}

struct SKLyricsEffects: Codable, Hashable, Sendable {
    var neonGlow = SKEffectParams()
    var bloom = SKEffectParams()
    var shadow = SKEffectParams()
    var outline = SKEffectParams()
    var glassBackground = SKEffectParams()
    var highlightCapsule = SKEffectParams()
    var animatedGradient = SKEffectParams()
    var motionBlur = SKEffectParams()
    var chromaticAberration = SKEffectParams()
    var waveDistortion = SKEffectParams()
    var particles = SKEffectParams()
    var spotlight = SKEffectParams()
    var textMask = SKEffectParams()
    var texture = SKEffectParams()
    var audioReactive = SKEffectParams()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func fx(_ key: CodingKeys) throws -> SKEffectParams {
            try c.decodeIfPresent(SKEffectParams.self, forKey: key) ?? SKEffectParams()
        }
        neonGlow = try fx(.neonGlow)
        bloom = try fx(.bloom)
        shadow = try fx(.shadow)
        outline = try fx(.outline)
        glassBackground = try fx(.glassBackground)
        highlightCapsule = try fx(.highlightCapsule)
        animatedGradient = try fx(.animatedGradient)
        motionBlur = try fx(.motionBlur)
        chromaticAberration = try fx(.chromaticAberration)
        waveDistortion = try fx(.waveDistortion)
        particles = try fx(.particles)
        spotlight = try fx(.spotlight)
        textMask = try fx(.textMask)
        texture = try fx(.texture)
        audioReactive = try fx(.audioReactive)
    }
}

struct SKLyricsTranslationStyle: Codable, Hashable, Sendable {
    var presentation: SKTranslationPresentation = .bilingual
    var font = SKTextStyle()
    var opacity: Double = 0.8
    var spacing: Double = 1.0
    var alignment: SKHorizontalAlignment?    // nil = follow primary
    var languagePriority: [String] = []      // preferred target languages, in order

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presentation = try c.decodeIfPresent(SKTranslationPresentation.self, forKey: .presentation) ?? .bilingual
        font = try c.decodeIfPresent(SKTextStyle.self, forKey: .font) ?? SKTextStyle()
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.8
        spacing = try c.decodeIfPresent(Double.self, forKey: .spacing) ?? 1.0
        alignment = try c.decodeIfPresent(SKHorizontalAlignment.self, forKey: .alignment)
        languagePriority = try c.decodeIfPresent([String].self, forKey: .languagePriority) ?? []
    }
}

struct SKCensorshipStyle: Codable, Hashable, Sendable {
    var appearance: SKCensorshipAppearance = .bullets
    var customMarker: String = "•"
    var animated = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try c.decodeIfPresent(SKCensorshipAppearance.self, forKey: .appearance) ?? .bullets
        customMarker = try c.decodeIfPresent(String.self, forKey: .customMarker) ?? "•"
        animated = try c.decodeIfPresent(Bool.self, forKey: .animated) ?? false
    }
}

// MARK: - SKLyricsStyle

struct SKLyricsStyle: Codable, Hashable, Sendable {
    var typography = SKLyricsTypography()
    var colors = SKLyricsColors()
    var layout = SKLyricsLayout()
    var animation = SKLyricsAnimation()
    var effects = SKLyricsEffects()
    var translation = SKLyricsTranslationStyle()
    var censorship = SKCensorshipStyle()

    /// Named preset this style derives from; nil for freeform custom styles.
    var presetID: String?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        typography = try c.decodeIfPresent(SKLyricsTypography.self, forKey: .typography) ?? SKLyricsTypography()
        colors = try c.decodeIfPresent(SKLyricsColors.self, forKey: .colors) ?? SKLyricsColors()
        layout = try c.decodeIfPresent(SKLyricsLayout.self, forKey: .layout) ?? SKLyricsLayout()
        animation = try c.decodeIfPresent(SKLyricsAnimation.self, forKey: .animation) ?? SKLyricsAnimation()
        effects = try c.decodeIfPresent(SKLyricsEffects.self, forKey: .effects) ?? SKLyricsEffects()
        translation = try c.decodeIfPresent(SKLyricsTranslationStyle.self, forKey: .translation) ?? SKLyricsTranslationStyle()
        censorship = try c.decodeIfPresent(SKCensorshipStyle.self, forKey: .censorship) ?? SKCensorshipStyle()
        presetID = try c.decodeIfPresent(String.self, forKey: .presetID)
    }

    /// Size scale for a given line state relative to the base synced size.
    func sizeScale(for state: SKLyricLineState) -> Double {
        switch state {
        case .active: return typography.activeSizeScale
        case .previous: return typography.previousSizeScale
        case .upcoming: return typography.upcomingSizeScale
        case .inactive, .backgroundVocal, .translation, .romanization:
            return typography.inactiveSizeScale
        }
    }

    func colorSpec(for state: SKLyricLineState) -> SKColorSpec {
        switch state {
        case .active: return colors.active
        case .inactive: return colors.inactive
        case .previous: return colors.previous
        case .upcoming: return colors.upcoming
        case .backgroundVocal: return colors.backgroundVocal
        case .translation: return colors.translation
        case .romanization: return colors.romanization
        }
    }
}
