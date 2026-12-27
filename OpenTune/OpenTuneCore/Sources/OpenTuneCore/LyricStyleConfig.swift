import Foundation

// MARK: - Lyrics Customization 2.0 model types
//
// All types are Foundation-only, Codable and additive-decoded so saved
// configurations keep loading across versions. Values are clamped by
// `LyricCustomization.sanitized()` — renderers can trust them.

// MARK: Typography primitives

public enum LyricFontDesign: String, Codable, CaseIterable, Identifiable, Sendable {
    case `default`
    case rounded
    case serif
    case monospaced

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: return "Default"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .monospaced: return "Monospaced"
        }
    }
}

public enum LyricFontWeight: String, Codable, CaseIterable, Identifiable, Sendable {
    case light
    case regular
    case medium
    case semibold
    case bold
    case heavy
    case black

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .light: return "Light"
        case .regular: return "Regular"
        case .medium: return "Medium"
        case .semibold: return "Semibold"
        case .bold: return "Bold"
        case .heavy: return "Heavy"
        case .black: return "Black"
        }
    }
}

public enum LyricCapitalization: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case uppercase
    case lowercase
    case capitalized

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .uppercase: return "UPPERCASE"
        case .lowercase: return "lowercase"
        case .capitalized: return "Capitalized"
        }
    }

    public func apply(to text: String) -> String {
        switch self {
        case .none: return text
        case .uppercase: return text.uppercased()
        case .lowercase: return text.lowercased()
        case .capitalized: return text.capitalized
        }
    }
}

public struct LyricTypography: Codable, Hashable, Sendable {
    public var design: LyricFontDesign
    public var activeWeight: LyricFontWeight
    public var inactiveWeight: LyricFontWeight
    public var italic: Bool
    public var tracking: Double
    /// Extra size multiplier applied to the active line only.
    public var activeScale: Double
    public var capitalization: LyricCapitalization
    /// Horizontal gap between karaoke words.
    public var wordSpacing: Double
    /// Translation size relative to the primary line size.
    public var translationScale: Double
    public var translationWeight: LyricFontWeight
    public var translationItalic: Bool

    public init(
        design: LyricFontDesign = .default,
        activeWeight: LyricFontWeight = .heavy,
        inactiveWeight: LyricFontWeight = .bold,
        italic: Bool = false,
        tracking: Double = -0.2,
        activeScale: Double = 1.04,
        capitalization: LyricCapitalization = .none,
        wordSpacing: Double = 5,
        translationScale: Double = 0.6,
        translationWeight: LyricFontWeight = .regular,
        translationItalic: Bool = false
    ) {
        self.design = design
        self.activeWeight = activeWeight
        self.inactiveWeight = inactiveWeight
        self.italic = italic
        self.tracking = tracking
        self.activeScale = activeScale
        self.capitalization = capitalization
        self.wordSpacing = wordSpacing
        self.translationScale = translationScale
        self.translationWeight = translationWeight
        self.translationItalic = translationItalic
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricTypography()
        design = try c.decodeIfPresent(LyricFontDesign.self, forKey: .design) ?? base.design
        activeWeight = try c.decodeIfPresent(LyricFontWeight.self, forKey: .activeWeight) ?? base.activeWeight
        inactiveWeight = try c.decodeIfPresent(LyricFontWeight.self, forKey: .inactiveWeight) ?? base.inactiveWeight
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? base.italic
        tracking = try c.decodeIfPresent(Double.self, forKey: .tracking) ?? base.tracking
        activeScale = try c.decodeIfPresent(Double.self, forKey: .activeScale) ?? base.activeScale
        capitalization = try c.decodeIfPresent(LyricCapitalization.self, forKey: .capitalization) ?? base.capitalization
        wordSpacing = try c.decodeIfPresent(Double.self, forKey: .wordSpacing) ?? base.wordSpacing
        translationScale = try c.decodeIfPresent(Double.self, forKey: .translationScale) ?? base.translationScale
        translationWeight = try c.decodeIfPresent(LyricFontWeight.self, forKey: .translationWeight) ?? base.translationWeight
        translationItalic = try c.decodeIfPresent(Bool.self, forKey: .translationItalic) ?? base.translationItalic
    }
}


// MARK: Independent lyric-state presentation

/// Visual treatment for one line state. All values are multiplicative or
/// additive adjustments over the base style; the neutral defaults reproduce
/// the existing renderer exactly.
public struct LyricLineStateVisual: Codable, Hashable, Sendable {
    public var opacity: Double
    public var scale: Double
    public var blur: Double
    public var offsetY: Double

    public init(opacity: Double = 1, scale: Double = 1, blur: Double = 0, offsetY: Double = 0) {
        self.opacity = opacity
        self.scale = scale
        self.blur = blur
        self.offsetY = offsetY
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricLineStateVisual()
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? base.opacity
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? base.scale
        blur = try c.decodeIfPresent(Double.self, forKey: .blur) ?? base.blur
        offsetY = try c.decodeIfPresent(Double.self, forKey: .offsetY) ?? base.offsetY
    }
}

/// Word-level state treatment used only when genuine word timing exists.
public struct LyricWordStateVisual: Codable, Hashable, Sendable {
    public var completedOpacity: Double
    public var completedScale: Double
    public var activeOpacity: Double
    public var activeScale: Double
    public var upcomingOpacity: Double
    public var upcomingScale: Double

    public init(
        completedOpacity: Double = 1,
        completedScale: Double = 1,
        activeOpacity: Double = 1,
        activeScale: Double = 1,
        upcomingOpacity: Double = 1,
        upcomingScale: Double = 1
    ) {
        self.completedOpacity = completedOpacity
        self.completedScale = completedScale
        self.activeOpacity = activeOpacity
        self.activeScale = activeScale
        self.upcomingOpacity = upcomingOpacity
        self.upcomingScale = upcomingScale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricWordStateVisual()
        completedOpacity = try c.decodeIfPresent(Double.self, forKey: .completedOpacity) ?? base.completedOpacity
        completedScale = try c.decodeIfPresent(Double.self, forKey: .completedScale) ?? base.completedScale
        activeOpacity = try c.decodeIfPresent(Double.self, forKey: .activeOpacity) ?? base.activeOpacity
        activeScale = try c.decodeIfPresent(Double.self, forKey: .activeScale) ?? base.activeScale
        upcomingOpacity = try c.decodeIfPresent(Double.self, forKey: .upcomingOpacity) ?? base.upcomingOpacity
        upcomingScale = try c.decodeIfPresent(Double.self, forKey: .upcomingScale) ?? base.upcomingScale
    }
}

/// Independent line/word state configuration consumed by the production
/// renderer and shared previews.
public struct LyricTextStates: Codable, Hashable, Sendable {
    public var previousLine: LyricLineStateVisual
    public var currentLine: LyricLineStateVisual
    public var nextLine: LyricLineStateVisual
    public var distantUpcomingLine: LyricLineStateVisual
    public var words: LyricWordStateVisual
    /// When linked, next/distant upcoming lines use the previous-line values,
    /// matching the simpler inactive-state mental model.
    public var linkInactiveLines: Bool

    public init(
        previousLine: LyricLineStateVisual = LyricLineStateVisual(),
        currentLine: LyricLineStateVisual = LyricLineStateVisual(),
        nextLine: LyricLineStateVisual = LyricLineStateVisual(),
        distantUpcomingLine: LyricLineStateVisual = LyricLineStateVisual(),
        words: LyricWordStateVisual = LyricWordStateVisual(),
        linkInactiveLines: Bool = false
    ) {
        self.previousLine = previousLine
        self.currentLine = currentLine
        self.nextLine = nextLine
        self.distantUpcomingLine = distantUpcomingLine
        self.words = words
        self.linkInactiveLines = linkInactiveLines
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricTextStates()
        previousLine = try c.decodeIfPresent(LyricLineStateVisual.self, forKey: .previousLine) ?? base.previousLine
        currentLine = try c.decodeIfPresent(LyricLineStateVisual.self, forKey: .currentLine) ?? base.currentLine
        nextLine = try c.decodeIfPresent(LyricLineStateVisual.self, forKey: .nextLine) ?? base.nextLine
        distantUpcomingLine = try c.decodeIfPresent(LyricLineStateVisual.self, forKey: .distantUpcomingLine) ?? base.distantUpcomingLine
        words = try c.decodeIfPresent(LyricWordStateVisual.self, forKey: .words) ?? base.words
        linkInactiveLines = try c.decodeIfPresent(Bool.self, forKey: .linkInactiveLines) ?? base.linkInactiveLines
    }

    public func lineVisual(isActive: Bool, isPast: Bool, distanceFromActive: Int) -> LyricLineStateVisual {
        if isActive { return currentLine }
        if isPast { return previousLine }
        if linkInactiveLines { return previousLine }
        return distanceFromActive <= 1 ? nextLine : distantUpcomingLine
    }
}

// MARK: Color primitives

public enum LyricColorKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Stock white text driven by the dim/focus system.
    case automatic
    case solid
    case gradient
    /// Tinted from the currently playing artwork.
    case artwork

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .solid: return "Solid"
        case .gradient: return "Gradient"
        case .artwork: return "Match Artwork"
        }
    }
}

public struct LyricColorSpec: Codable, Hashable, Sendable {
    public var kind: LyricColorKind
    public var hex: String
    public var hex2: String
    public var angle: Double
    public var opacity: Double

    public init(
        kind: LyricColorKind = .automatic,
        hex: String = "#FFFFFF",
        hex2: String = "#8EC5FF",
        angle: Double = 90,
        opacity: Double = 1.0
    ) {
        self.kind = kind
        self.hex = hex
        self.hex2 = hex2
        self.angle = angle
        self.opacity = opacity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricColorSpec()
        kind = try c.decodeIfPresent(LyricColorKind.self, forKey: .kind) ?? base.kind
        hex = try c.decodeIfPresent(String.self, forKey: .hex) ?? base.hex
        hex2 = try c.decodeIfPresent(String.self, forKey: .hex2) ?? base.hex2
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? base.angle
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? base.opacity
    }
}

public struct LyricShadowSpec: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var hex: String
    public var radius: Double
    public var x: Double
    public var y: Double
    public var opacity: Double

    public init(
        enabled: Bool = false,
        hex: String = "#000000",
        radius: Double = 8,
        x: Double = 0,
        y: Double = 4,
        opacity: Double = 0.45
    ) {
        self.enabled = enabled
        self.hex = hex
        self.radius = radius
        self.x = x
        self.y = y
        self.opacity = opacity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricShadowSpec()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? base.enabled
        hex = try c.decodeIfPresent(String.self, forKey: .hex) ?? base.hex
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? base.radius
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? base.x
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? base.y
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? base.opacity
    }
}

public struct LyricColors: Codable, Hashable, Sendable {
    public var active: LyricColorSpec
    public var previous: LyricColorSpec
    public var upcoming: LyricColorSpec
    /// The sung-portion fill inside karaoke words.
    public var sungWord: LyricColorSpec
    public var translation: LyricColorSpec
    /// Parenthesised / backing-vocal lines.
    public var vocal: LyricColorSpec
    /// Highlight capsule behind the active line.
    public var capsule: LyricColorSpec
    /// Stroke colour for the outline effect.
    public var outline: LyricColorSpec
    /// When true the renderer lifts low-contrast custom colours so lyrics
    /// can never become invisible against the backdrop.
    public var readabilitySafeguard: Bool

    public init(
        active: LyricColorSpec = LyricColorSpec(),
        previous: LyricColorSpec = LyricColorSpec(),
        upcoming: LyricColorSpec = LyricColorSpec(),
        sungWord: LyricColorSpec = LyricColorSpec(),
        translation: LyricColorSpec = LyricColorSpec(opacity: 0.72),
        vocal: LyricColorSpec = LyricColorSpec(opacity: 0.72),
        capsule: LyricColorSpec = LyricColorSpec(kind: .solid, hex: "#FFFFFF", opacity: 0.16),
        outline: LyricColorSpec = LyricColorSpec(kind: .solid, hex: "#000000", opacity: 0.85),
        readabilitySafeguard: Bool = true
    ) {
        self.active = active
        self.previous = previous
        self.upcoming = upcoming
        self.sungWord = sungWord
        self.translation = translation
        self.vocal = vocal
        self.capsule = capsule
        self.outline = outline
        self.readabilitySafeguard = readabilitySafeguard
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricColors()
        active = try c.decodeIfPresent(LyricColorSpec.self, forKey: .active) ?? base.active
        previous = try c.decodeIfPresent(LyricColorSpec.self, forKey: .previous) ?? base.previous
        upcoming = try c.decodeIfPresent(LyricColorSpec.self, forKey: .upcoming) ?? base.upcoming
        sungWord = try c.decodeIfPresent(LyricColorSpec.self, forKey: .sungWord) ?? base.sungWord
        translation = try c.decodeIfPresent(LyricColorSpec.self, forKey: .translation) ?? base.translation
        vocal = try c.decodeIfPresent(LyricColorSpec.self, forKey: .vocal) ?? base.vocal
        capsule = try c.decodeIfPresent(LyricColorSpec.self, forKey: .capsule) ?? base.capsule
        outline = try c.decodeIfPresent(LyricColorSpec.self, forKey: .outline) ?? base.outline
        readabilitySafeguard = try c.decodeIfPresent(Bool.self, forKey: .readabilitySafeguard) ?? base.readabilitySafeguard
    }
}

// MARK: Layout

public enum LyricLayoutMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard
    case centered
    case subtitle
    case compact
    case focus
    case reading
    case duet

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .centered: return "Centered"
        case .subtitle: return "Subtitle"
        case .compact: return "Compact"
        case .focus: return "Focus"
        case .reading: return "Reading"
        case .duet: return "Duet"
        }
    }
}

public struct LyricLayout: Codable, Hashable, Sendable {
    public var mode: LyricLayoutMode
    public var horizontalPadding: Double
    public var topPadding: Double
    public var bottomPadding: Double
    /// Where the active line anchors in the viewport: 0 = top, 1 = bottom.
    public var scrollAnchor: Double
    /// Strength of the top/bottom fade mask (0 disables it).
    public var edgeFade: Double
    public var previousVisibility: Double
    public var upcomingVisibility: Double
    /// Lead lines and backing-vocal lines take opposite alignments.
    public var alternateVocalAlignment: Bool
    public var showInstrumentalBreaks: Bool

    public init(
        mode: LyricLayoutMode = .standard,
        horizontalPadding: Double = 0,
        topPadding: Double = 4,
        bottomPadding: Double = 112,
        scrollAnchor: Double = 0.42,
        edgeFade: Double = 1.0,
        previousVisibility: Double = 1.0,
        upcomingVisibility: Double = 1.0,
        alternateVocalAlignment: Bool = false,
        showInstrumentalBreaks: Bool = true
    ) {
        self.mode = mode
        self.horizontalPadding = horizontalPadding
        self.topPadding = topPadding
        self.bottomPadding = bottomPadding
        self.scrollAnchor = scrollAnchor
        self.edgeFade = edgeFade
        self.previousVisibility = previousVisibility
        self.upcomingVisibility = upcomingVisibility
        self.alternateVocalAlignment = alternateVocalAlignment
        self.showInstrumentalBreaks = showInstrumentalBreaks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricLayout()
        mode = try c.decodeIfPresent(LyricLayoutMode.self, forKey: .mode) ?? base.mode
        horizontalPadding = try c.decodeIfPresent(Double.self, forKey: .horizontalPadding) ?? base.horizontalPadding
        topPadding = try c.decodeIfPresent(Double.self, forKey: .topPadding) ?? base.topPadding
        bottomPadding = try c.decodeIfPresent(Double.self, forKey: .bottomPadding) ?? base.bottomPadding
        scrollAnchor = try c.decodeIfPresent(Double.self, forKey: .scrollAnchor) ?? base.scrollAnchor
        edgeFade = try c.decodeIfPresent(Double.self, forKey: .edgeFade) ?? base.edgeFade
        previousVisibility = try c.decodeIfPresent(Double.self, forKey: .previousVisibility) ?? base.previousVisibility
        upcomingVisibility = try c.decodeIfPresent(Double.self, forKey: .upcomingVisibility) ?? base.upcomingVisibility
        alternateVocalAlignment = try c.decodeIfPresent(Bool.self, forKey: .alternateVocalAlignment) ?? base.alternateVocalAlignment
        showInstrumentalBreaks = try c.decodeIfPresent(Bool.self, forKey: .showInstrumentalBreaks) ?? base.showInstrumentalBreaks
    }
}

// MARK: Synchronization

public struct LyricSync: Codable, Hashable, Sendable {
    /// Presentation-only display offset in milliseconds. Positive shows the
    /// lyric early; never affects playback or the Clean Music timeline.
    public var displayOffsetMs: Double
    /// Word-by-word highlighting when the source provides word timing.
    public var wordTiming: Bool
    public var autoScroll: Bool
    /// Scroll animation duration when the active line moves.
    public var scrollDuration: Double
    /// Seconds of inactivity after manual scrolling before the view returns
    /// to the active line. 0 = return only via the button.
    public var returnAfterSeconds: Double

    public init(
        displayOffsetMs: Double = 0,
        wordTiming: Bool = true,
        autoScroll: Bool = true,
        scrollDuration: Double = 0.45,
        returnAfterSeconds: Double = 0
    ) {
        self.displayOffsetMs = displayOffsetMs
        self.wordTiming = wordTiming
        self.autoScroll = autoScroll
        self.scrollDuration = scrollDuration
        self.returnAfterSeconds = returnAfterSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricSync()
        displayOffsetMs = try c.decodeIfPresent(Double.self, forKey: .displayOffsetMs) ?? base.displayOffsetMs
        wordTiming = try c.decodeIfPresent(Bool.self, forKey: .wordTiming) ?? base.wordTiming
        autoScroll = try c.decodeIfPresent(Bool.self, forKey: .autoScroll) ?? base.autoScroll
        scrollDuration = try c.decodeIfPresent(Double.self, forKey: .scrollDuration) ?? base.scrollDuration
        returnAfterSeconds = try c.decodeIfPresent(Double.self, forKey: .returnAfterSeconds) ?? base.returnAfterSeconds
    }
}

// MARK: Animation

public enum LyricAnimationStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case fade
    case smoothReveal
    case scale
    case spring
    case bounce
    case slide
    case float
    case typewriter
    case wave
    case glowPulse
    case blurTransition
    case spotlight
    case gradientProgression
    case elastic
    case cinematic
    case karaoke
    case sequentialReveal
    case ripple
    case flip
    case laserSweep
    case magnetic
    case prism
    case orbit
    case neonPulse
    case cascadeWords

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .fade: return "Fade"
        case .smoothReveal: return "Smooth Reveal"
        case .scale: return "Scale"
        case .spring: return "Spring"
        case .bounce: return "Bounce"
        case .slide: return "Slide"
        case .float: return "Float"
        case .typewriter: return "Typewriter"
        case .wave: return "Wave"
        case .glowPulse: return "Glow Pulse"
        case .blurTransition: return "Blur Transition"
        case .spotlight: return "Spotlight"
        case .gradientProgression: return "Gradient Progression"
        case .elastic: return "Elastic"
        case .cinematic: return "Cinematic"
        case .karaoke: return "Karaoke"
        case .sequentialReveal: return "Sequential Reveal"
        case .ripple: return "Ripple"
        case .flip: return "Flip"
        case .laserSweep: return "Laser Sweep"
        case .magnetic: return "Magnetic"
        case .prism: return "Prism"
        case .orbit: return "Orbit"
        case .neonPulse: return "Neon Pulse"
        case .cascadeWords: return "Cascade Words"
        }
    }

    /// Progressive styles reveal the line over its own duration — they drive
    /// the line-level reveal mask when no word timing exists. Every animated
    /// style is progressive so the sung portion always tracks the position;
    /// only a whole-line fade-in and an explicit "no animation" skip it.
    public var isProgressive: Bool {
        switch self {
        case .none, .fade:
            return false
        default:
            return true
        }
    }

    /// Reveal styles hide the unsung tail entirely (letters appear as they
    /// are sung) instead of dimming it behind the sung sweep.
    public var hidesUnrevealedTail: Bool {
        switch self {
        case .typewriter, .sequentialReveal:
            return true
        default:
            return false
        }
    }
}

public struct LyricAnimation: Codable, Hashable, Sendable {
    public var style: LyricAnimationStyle
    /// Multiplier on all durations; >1 is faster.
    public var speed: Double
    /// Amplitude of lifts, scales and glow.
    public var intensity: Double
    public var delay: Double
    /// Spring damping for spring/bounce/elastic.
    public var damping: Double

    public init(
        style: LyricAnimationStyle = .smoothReveal,
        speed: Double = 0.8,
        intensity: Double = 0.45,
        delay: Double = 0.0,
        damping: Double = 0.95
    ) {
        self.style = style
        self.speed = speed
        self.intensity = intensity
        self.delay = delay
        self.damping = damping
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricAnimation()
        style = try c.decodeIfPresent(LyricAnimationStyle.self, forKey: .style) ?? base.style
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? base.speed
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? base.intensity
        delay = try c.decodeIfPresent(Double.self, forKey: .delay) ?? base.delay
        damping = try c.decodeIfPresent(Double.self, forKey: .damping) ?? base.damping
    }
}

// MARK: Background

public enum LyricBackgroundKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The shared Now Playing artwork wash — the stock look.
    case `default`
    case black
    case solid
    case gradient
    case mesh
    case animatedGradient
    /// A second, dimmer artwork wash unique to the lyrics pane.
    case artworkWash
    /// A user-imported image stored in Application Support.
    case customImage

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: return "Artwork (Default)"
        case .black: return "Black"
        case .solid: return "Solid Color"
        case .gradient: return "Gradient"
        case .mesh: return "Mesh Gradient"
        case .animatedGradient: return "Animated Gradient"
        case .artworkWash: return "Artwork Wash"
        case .customImage: return "Custom Image"
        }
    }
}

public struct LyricBackground: Codable, Hashable, Sendable {
    public var kind: LyricBackgroundKind
    public var hex: String
    public var hex2: String
    public var hex3: String
    public var opacity: Double
    /// Extra dark overlay on top of any kind.
    public var dim: Double
    public var vignette: Double
    public var grain: Double
    /// Animated-gradient speed multiplier.
    public var animationSpeed: Double
    /// File name inside the lyric-backgrounds folder (customImage kind).
    public var customImageFile: String?

    public init(
        kind: LyricBackgroundKind = .default,
        hex: String = "#0B0B10",
        hex2: String = "#1A1A2E",
        hex3: String = "#241A30",
        opacity: Double = 1.0,
        dim: Double = 0.25,
        vignette: Double = 0,
        grain: Double = 0,
        animationSpeed: Double = 1.0,
        customImageFile: String? = nil
    ) {
        self.kind = kind
        self.hex = hex
        self.hex2 = hex2
        self.hex3 = hex3
        self.opacity = opacity
        self.dim = dim
        self.vignette = vignette
        self.grain = grain
        self.animationSpeed = animationSpeed
        self.customImageFile = customImageFile
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricBackground()
        kind = try c.decodeIfPresent(LyricBackgroundKind.self, forKey: .kind) ?? base.kind
        hex = try c.decodeIfPresent(String.self, forKey: .hex) ?? base.hex
        hex2 = try c.decodeIfPresent(String.self, forKey: .hex2) ?? base.hex2
        hex3 = try c.decodeIfPresent(String.self, forKey: .hex3) ?? base.hex3
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? base.opacity
        dim = try c.decodeIfPresent(Double.self, forKey: .dim) ?? base.dim
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? base.vignette
        grain = try c.decodeIfPresent(Double.self, forKey: .grain) ?? base.grain
        animationSpeed = try c.decodeIfPresent(Double.self, forKey: .animationSpeed) ?? base.animationSpeed
        customImageFile = try c.decodeIfPresent(String.self, forKey: .customImageFile)
    }
}

// MARK: Visual effects

public struct LyricEffects: Codable, Hashable, Sendable {
    /// Highlight capsule behind the active line.
    public var highlightCapsule: Bool
    /// Stroked-text width in points; 0 disables the outline.
    public var outlineWidth: Double
    /// Extra soft bloom around the active line (0…1).
    public var bloom: Double
    /// Chromatic separation of the sung text (0…1).
    public var chromatic: Double
    /// Scanline overlay opacity (0…1).
    public var scanlines: Double
    /// Floating particle overlay density (0…1).
    public var particles: Double
    /// Extra blur applied to non-active lines (0…1).
    public var softFocus: Double
    public var shadow: LyricShadowSpec

    public init(
        highlightCapsule: Bool = false,
        outlineWidth: Double = 0,
        bloom: Double = 0,
        chromatic: Double = 0,
        scanlines: Double = 0,
        particles: Double = 0,
        softFocus: Double = 0,
        shadow: LyricShadowSpec = LyricShadowSpec()
    ) {
        self.highlightCapsule = highlightCapsule
        self.outlineWidth = outlineWidth
        self.bloom = bloom
        self.chromatic = chromatic
        self.scanlines = scanlines
        self.particles = particles
        self.softFocus = softFocus
        self.shadow = shadow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricEffects()
        highlightCapsule = try c.decodeIfPresent(Bool.self, forKey: .highlightCapsule) ?? base.highlightCapsule
        outlineWidth = try c.decodeIfPresent(Double.self, forKey: .outlineWidth) ?? base.outlineWidth
        bloom = try c.decodeIfPresent(Double.self, forKey: .bloom) ?? base.bloom
        chromatic = try c.decodeIfPresent(Double.self, forKey: .chromatic) ?? base.chromatic
        scanlines = try c.decodeIfPresent(Double.self, forKey: .scanlines) ?? base.scanlines
        particles = try c.decodeIfPresent(Double.self, forKey: .particles) ?? base.particles
        softFocus = try c.decodeIfPresent(Double.self, forKey: .softFocus) ?? base.softFocus
        shadow = try c.decodeIfPresent(LyricShadowSpec.self, forKey: .shadow) ?? base.shadow
    }
}

// MARK: Translation + background vocals

public enum LyricAuxPlacement: String, Codable, CaseIterable, Identifiable, Sendable {
    case below
    case above

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .below: return "Below Original"
        case .above: return "Above Original"
        }
    }
}

public struct LyricTranslationStyle: Codable, Hashable, Sendable {
    public var placement: LyricAuxPlacement
    /// Vertical gap between original and translation (multiplier).
    public var spacing: Double

    public init(placement: LyricAuxPlacement = .below, spacing: Double = 2.4) {
        self.placement = placement
        self.spacing = spacing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricTranslationStyle()
        placement = try c.decodeIfPresent(LyricAuxPlacement.self, forKey: .placement) ?? base.placement
        spacing = try c.decodeIfPresent(Double.self, forKey: .spacing) ?? base.spacing
    }
}

public struct LyricVocalStyle: Codable, Hashable, Sendable {
    /// Lines entirely wrapped in parentheses are treated as background
    /// vocals — a lyric convention, not fabricated metadata.
    public var showBackgroundVocals: Bool
    public var italic: Bool
    public var scale: Double

    public init(showBackgroundVocals: Bool = true, italic: Bool = true, scale: Double = 0.85) {
        self.showBackgroundVocals = showBackgroundVocals
        self.italic = italic
        self.scale = scale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricVocalStyle()
        showBackgroundVocals = try c.decodeIfPresent(Bool.self, forKey: .showBackgroundVocals) ?? base.showBackgroundVocals
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? base.italic
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? base.scale
    }
}

// MARK: Interactions

public struct LyricInteractions: Codable, Hashable, Sendable {
    public var tapToSeek: Bool
    public var haptics: Bool
    public var showAttribution: Bool

    public init(tapToSeek: Bool = true, haptics: Bool = true, showAttribution: Bool = true) {
        self.tapToSeek = tapToSeek
        self.haptics = haptics
        self.showAttribution = showAttribution
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricInteractions()
        tapToSeek = try c.decodeIfPresent(Bool.self, forKey: .tapToSeek) ?? base.tapToSeek
        haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? base.haptics
        showAttribution = try c.decodeIfPresent(Bool.self, forKey: .showAttribution) ?? base.showAttribution
    }
}

// MARK: Clean Music marker

public enum LyricCensorAppearance: String, Codable, CaseIterable, Identifiable, Sendable {
    case bullets
    case asterisks
    case dashes
    case blocks
    case hidden
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bullets: return "Bullets"
        case .asterisks: return "Asterisks"
        case .dashes: return "Dashes"
        case .blocks: return "Blocks"
        case .hidden: return "Hidden"
        case .custom: return "Custom"
        }
    }

    /// The glyph written per censored character.
    public var marker: String {
        switch self {
        case .asterisks: return "*"
        case .bullets: return "•"
        case .dashes: return "—"
        case .blocks: return "█"
        case .hidden: return " "
        case .custom: return "•"
        }
    }
}

public struct LyricCensorship: Codable, Hashable, Sendable {
    public var appearance: LyricCensorAppearance
    public var customMarker: String

    public init(appearance: LyricCensorAppearance = .bullets, customMarker: String = "•") {
        self.appearance = appearance
        self.customMarker = customMarker
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricCensorship()
        appearance = try c.decodeIfPresent(LyricCensorAppearance.self, forKey: .appearance) ?? base.appearance
        customMarker = try c.decodeIfPresent(String.self, forKey: .customMarker) ?? base.customMarker
    }

    public var resolvedMarker: String {
        if appearance == .custom, !customMarker.isEmpty { return String(customMarker.prefix(4)) }
        return appearance.marker
    }
}

// MARK: Adaptive rules

public struct LyricAdaptiveRules: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// videoId → styleId
    public var bySong: [String: String]
    /// lowercased artist name → styleId
    public var byArtist: [String: String]
    /// lowercased album name → styleId
    public var byAlbum: [String: String]
    /// lowercased playlist title → styleId
    public var byPlaylist: [String: String]
    /// lowercased genre → styleId
    public var byGenre: [String: String]
    /// Appearance variants — applied on top of the base selection.
    public var darkStyle: String?
    public var lightStyle: String?
    /// "morning" | "afternoon" | "evening" | "night" → styleId
    public var byTimeOfDay: [String: String]

    public init(
        enabled: Bool = false,
        bySong: [String: String] = [:],
        byArtist: [String: String] = [:],
        byAlbum: [String: String] = [:],
        byPlaylist: [String: String] = [:],
        byGenre: [String: String] = [:],
        darkStyle: String? = nil,
        lightStyle: String? = nil,
        byTimeOfDay: [String: String] = [:]
    ) {
        self.enabled = enabled
        self.bySong = bySong
        self.byArtist = byArtist
        self.byAlbum = byAlbum
        self.byPlaylist = byPlaylist
        self.byGenre = byGenre
        self.darkStyle = darkStyle
        self.lightStyle = lightStyle
        self.byTimeOfDay = byTimeOfDay
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricAdaptiveRules()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? base.enabled
        bySong = try c.decodeIfPresent([String: String].self, forKey: .bySong) ?? base.bySong
        byArtist = try c.decodeIfPresent([String: String].self, forKey: .byArtist) ?? base.byArtist
        byAlbum = try c.decodeIfPresent([String: String].self, forKey: .byAlbum) ?? base.byAlbum
        byPlaylist = try c.decodeIfPresent([String: String].self, forKey: .byPlaylist) ?? base.byPlaylist
        byGenre = try c.decodeIfPresent([String: String].self, forKey: .byGenre) ?? base.byGenre
        darkStyle = try c.decodeIfPresent(String.self, forKey: .darkStyle)
        lightStyle = try c.decodeIfPresent(String.self, forKey: .lightStyle)
        byTimeOfDay = try c.decodeIfPresent([String: String].self, forKey: .byTimeOfDay) ?? base.byTimeOfDay
    }

    public static func timeBucket(for date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<12: return "morning"
        case 12..<17: return "afternoon"
        case 17..<22: return "evening"
        default: return "night"
        }
    }
}

// MARK: - Legacy default detection (v3 era)

extension LyricCustomization {
    /// True when a persisted configuration still holds the pre-v4 Default
    /// values in every field that defines the look. `animation.speed` and
    /// `animation.damping` each shipped with two different factory values
    /// across releases, so both variants are treated as "untouched".
    public var isUntouchedLegacyDefault: Bool {
        activeStyleId == "default"
            && preset == .default
            && textSize == 1.0
            && glow == 0.55
            && letterWave == 0.5
            && blur == 0.22
            && smoothness == 0.5
            && glowSpread == 14
            && fillSoftness == 0.3
            && wordLift == 4
            && unsungBrightness == 0.38
            && otherLineSizes == 0.95
            && fadeWithDistance == 0.4
            && cascade == 0.5
            && lineSpacing == 1.0
            && backgroundSize == 0.8
            && backgroundBrightness == 0.6
            && typography.design == .default
            && typography.activeWeight == .bold
            && typography.inactiveWeight == .semibold
            && typography.tracking == -0.3
            && typography.activeScale == 1.0
            && typography.capitalization == .none
            && typography.wordSpacing == 5
            && typography.translationScale == 0.68
            && typography.translationWeight == .medium
            && !typography.italic
            && !typography.translationItalic
            && textStates == LyricTextStates()
            && colors == LyricColors(translation: LyricColorSpec(opacity: 0.78))
            && layout == LyricLayout(scrollAnchor: 0.5)
            && sync == LyricSync(scrollDuration: 0.55)
            && animation.style == .smoothReveal
            && (animation.speed == 0.8 || animation.speed == 1.0)
            && animation.intensity == 0.6
            && animation.delay == 0
            && (animation.damping == 0.82 || animation.damping == 0.95)
            && background == LyricBackground()
            && effects == LyricEffects()
            && translation == LyricTranslationStyle(placement: .below, spacing: 1.0)
            && vocals == LyricVocalStyle()
            && interactions == LyricInteractions()
            && censorship == LyricCensorship()
    }

    /// True when the persisted configuration is exactly the current factory
    /// Default except for text alignment. Alignment is a standalone user
    /// preference, so it is deliberately excluded and survives migration.
    public var isUntouchedFactoryDefault: Bool {
        var candidate = sanitized()
        candidate.alignment = .leading
        return candidate == LyricStyleDocument.factoryCustomization
    }

    /// True when the document still holds the pre-v7 factory look: system
    /// default design, bold weights and tight tracking. Those documents are
    /// upgraded to the current typography on load; any hand-edited typography
    /// value is preserved.
    public var isUntouchedPreV7Default: Bool {
        let legacyTypography = LyricTypography(
            design: .default,
            activeWeight: .bold,
            inactiveWeight: .bold,
            italic: false,
            tracking: -0.5,
            activeScale: 1.0,
            capitalization: .none,
            wordSpacing: 4,
            translationScale: 0.55,
            translationWeight: .regular,
            translationItalic: false
        )
        var candidate = sanitized()
        candidate.alignment = .leading
        candidate.typography = legacyTypography
        var expected = LyricStyleDocument.factoryCustomization
        expected.typography = legacyTypography
        return candidate == expected
    }

    /// True when the document still holds the v7 rounded factory look. It is
    /// upgraded to the system-design typography on load; edited values stay.
    public var isUntouchedPreV8Default: Bool {
        let roundedTypography = LyricTypography(
            design: .rounded,
            activeWeight: .semibold,
            inactiveWeight: .medium,
            italic: false,
            tracking: -0.2,
            activeScale: 1.04,
            capitalization: .none,
            wordSpacing: 5,
            translationScale: 0.68,
            translationWeight: .medium,
            translationItalic: false
        )
        var candidate = sanitized()
        candidate.alignment = .leading
        candidate.typography = roundedTypography
        var expected = LyricStyleDocument.factoryCustomization
        expected.typography = roundedTypography
        return candidate == expected
    }

    /// True when the document still holds the v8 system-design factory look
    /// (semibold active, medium inactive). It is upgraded to the bolder weights
    /// on load; edited values stay.
    public var isUntouchedPreV9Default: Bool {
        let systemTypography = LyricTypography(
            design: .default,
            activeWeight: .semibold,
            inactiveWeight: .medium,
            italic: false,
            tracking: -0.2,
            activeScale: 1.04,
            capitalization: .none,
            wordSpacing: 5,
            translationScale: 0.68,
            translationWeight: .medium,
            translationItalic: false
        )
        var candidate = sanitized()
        candidate.alignment = .leading
        candidate.typography = systemTypography
        var expected = LyricStyleDocument.factoryCustomization
        expected.typography = systemTypography
        return candidate == expected
    }

    /// True when the document still holds the v9 factory look (bold active,
    /// semibold inactive, medium translation). It is upgraded to the heavier
    /// lyrics and subtler translation on load; edited values stay.
    public var isUntouchedPreV10Default: Bool {
        let boldTypography = LyricTypography(
            design: .default,
            activeWeight: .bold,
            inactiveWeight: .semibold,
            italic: false,
            tracking: -0.2,
            activeScale: 1.04,
            capitalization: .none,
            wordSpacing: 5,
            translationScale: 0.68,
            translationWeight: .medium,
            translationItalic: false
        )
        var candidate = sanitized()
        candidate.alignment = .leading
        candidate.typography = boldTypography
        var expected = LyricStyleDocument.factoryCustomization
        expected.typography = boldTypography
        return candidate == expected
    }
}

// MARK: Custom styles + document

public struct CustomLyricStyle: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var detail: String
    /// Built-in style id this was based on ("" for freeform).
    public var base: String
    public var style: LyricCustomization
    public var isFavorite: Bool
    public var created: Date
    public var modified: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        detail: String = "",
        base: String = "default",
        style: LyricCustomization,
        isFavorite: Bool = false,
        created: Date = Date(),
        modified: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.base = base
        self.style = style
        self.isFavorite = isFavorite
        self.created = created
        self.modified = modified
    }
}

/// Everything the lightweight lyrics-customization system persists.
public struct LyricStyleDocument: Codable, Sendable {
    public static let currentVersion = 10

    /// Built-in style shipped as the factory default. The "Default" style is
    /// the flagship look — documents still holding an untouched pre-v4
    /// `.standard` configuration are migrated onto it on load.
    public static let factoryStyleId = "default"

    /// The customization a fresh install starts with.
    public static var factoryCustomization: LyricCustomization {
        var style = LyricCustomization.standard
        style.applyStyle(id: factoryStyleId)
        return style
    }

    public var version: Int
    public var customization: LyricCustomization
    public var customStyles: [CustomLyricStyle]
    /// Style ids (built-in or custom) the user marked favorite.
    public var favorites: [String]
    /// Recently applied style ids, most recent first.
    public var recents: [String]
    public var adaptive: LyricAdaptiveRules

    public init(
        version: Int = LyricStyleDocument.currentVersion,
        customization: LyricCustomization = LyricStyleDocument.factoryCustomization,
        customStyles: [CustomLyricStyle] = [],
        favorites: [String] = [],
        recents: [String] = [],
        adaptive: LyricAdaptiveRules = LyricAdaptiveRules()
    ) {
        self.version = version
        self.customization = customization
        self.customStyles = customStyles
        self.favorites = favorites
        self.recents = recents
        self.adaptive = adaptive
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricStyleDocument()
        let decodedVersion = try c.decodeIfPresent(Int.self, forKey: .version) ?? base.version
        version = decodedVersion
        customization = try c.decodeIfPresent(LyricCustomization.self, forKey: .customization) ?? base.customization
        // Never rewrite a customized built-in style while decoding: the
        // persisted document is the user's preference, not a cache of the
        // built-in definition. Only configurations that exactly match a known
        // untouched factory default are moved forward; alignment and every
        // hand-edited value are otherwise preserved byte-for-byte.
        if decodedVersion < Self.currentVersion {
            if customization.isUntouchedLegacyDefault || customization.isUntouchedFactoryDefault
                || customization.isUntouchedPreV7Default || customization.isUntouchedPreV8Default
                || customization.isUntouchedPreV9Default || customization.isUntouchedPreV10Default {
                customization.applyStyle(id: LyricStyleDocument.factoryStyleId)
            }
            version = Self.currentVersion
        }
        customStyles = try c.decodeIfPresent([CustomLyricStyle].self, forKey: .customStyles) ?? base.customStyles
        favorites = try c.decodeIfPresent([String].self, forKey: .favorites) ?? base.favorites
        recents = try c.decodeIfPresent([String].self, forKey: .recents) ?? base.recents
        adaptive = try c.decodeIfPresent(LyricAdaptiveRules.self, forKey: .adaptive) ?? base.adaptive
    }
}
