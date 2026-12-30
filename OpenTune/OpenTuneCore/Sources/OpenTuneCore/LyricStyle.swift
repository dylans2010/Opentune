import Foundation

/// Legacy three-style picker — kept so saved configurations still decode and
/// map onto the expanded built-in style library.
public enum LyricStylePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case `default`
    case subtle
    case bold

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: return "Default"
        case .subtle: return "Subtle"
        case .bold: return "Bold"
        }
    }

    /// The built-in style id this preset maps onto in the expanded library.
    public var styleId: String { rawValue }
}

public enum LyricTextAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case leading
    case center
    case trailing

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .leading: return "Leading"
        case .center: return "Center"
        case .trailing: return "Trailing"
        }
    }
}

public struct LyricCustomization: Codable, Hashable, Sendable {
    /// Active style id — a `LyricStyleLibrary` built-in id or "custom-<uuid>".
    public var activeStyleId: String
    public var preset: LyricStylePreset
    public var textSize: Double
    public var glow: Double
    public var letterWave: Double
    public var blur: Double
    public var smoothness: Double
    public var glowSpread: Double
    public var fillSoftness: Double
    public var wordLift: Double
    public var unsungBrightness: Double
    public var otherLineSizes: Double
    public var fadeWithDistance: Double
    public var cascade: Double
    public var lineSpacing: Double
    public var backgroundSize: Double
    public var backgroundBrightness: Double
    public var alignment: LyricTextAlignment

    // MARK: Expanded sections (additive)

    public var typography: LyricTypography
    public var textStates: LyricTextStates
    public var colors: LyricColors
    public var layout: LyricLayout
    public var sync: LyricSync
    public var animation: LyricAnimation
    public var background: LyricBackground
    public var effects: LyricEffects
    public var translation: LyricTranslationStyle
    public var vocals: LyricVocalStyle
    public var interactions: LyricInteractions
    public var censorship: LyricCensorship

    public init(
        activeStyleId: String = "default",
        preset: LyricStylePreset = .default,
        textSize: Double = 1.16,
        glow: Double = 0.18,
        letterWave: Double = 0.22,
        blur: Double = 0.55,
        smoothness: Double = 0.72,
        glowSpread: Double = 10,
        fillSoftness: Double = 0.35,
        wordLift: Double = 2,
        unsungBrightness: Double = 0.45,
        otherLineSizes: Double = 1.0,
        fadeWithDistance: Double = 0.5,
        cascade: Double = 0.3,
        lineSpacing: Double = 1.25,
        backgroundSize: Double = 0.8,
        backgroundBrightness: Double = 0.5,
        alignment: LyricTextAlignment = .leading,
        typography: LyricTypography = LyricTypography(),
        textStates: LyricTextStates = LyricTextStates(),
        colors: LyricColors = LyricColors(),
        layout: LyricLayout = LyricLayout(),
        sync: LyricSync = LyricSync(),
        animation: LyricAnimation = LyricAnimation(),
        background: LyricBackground = LyricBackground(),
        effects: LyricEffects = LyricEffects(),
        translation: LyricTranslationStyle = LyricTranslationStyle(),
        vocals: LyricVocalStyle = LyricVocalStyle(),
        interactions: LyricInteractions = LyricInteractions(),
        censorship: LyricCensorship = LyricCensorship()
    ) {
        self.activeStyleId = activeStyleId
        self.preset = preset
        self.textSize = textSize
        self.glow = glow
        self.letterWave = letterWave
        self.blur = blur
        self.smoothness = smoothness
        self.glowSpread = glowSpread
        self.fillSoftness = fillSoftness
        self.wordLift = wordLift
        self.unsungBrightness = unsungBrightness
        self.otherLineSizes = otherLineSizes
        self.fadeWithDistance = fadeWithDistance
        self.cascade = cascade
        self.lineSpacing = lineSpacing
        self.backgroundSize = backgroundSize
        self.backgroundBrightness = backgroundBrightness
        self.alignment = alignment
        self.typography = typography
        self.textStates = textStates
        self.colors = colors
        self.layout = layout
        self.sync = sync
        self.animation = animation
        self.background = background
        self.effects = effects
        self.translation = translation
        self.vocals = vocals
        self.interactions = interactions
        self.censorship = censorship
    }

    public static let standard = LyricCustomization()

    public static func presetValues(_ preset: LyricStylePreset) -> LyricCustomization {
        if let definition = LyricStyleLibrary.definition(for: preset.styleId) {
            return definition.style
        }
        return LyricCustomization(activeStyleId: preset.styleId, preset: preset)
    }

    /// Replaces every property with the built-in style's configuration.
    /// `alignment` is a personal preference and survives the switch.
    public mutating func applyStyle(id: String) {
        guard let definition = LyricStyleLibrary.definition(for: id) else { return }
        let savedAlignment = alignment
        self = definition.style
        alignment = savedAlignment
        activeStyleId = id
        preset = LyricStylePreset(rawValue: id) ?? .default
    }

    public mutating func apply(_ preset: LyricStylePreset) {
        applyStyle(id: preset.styleId)
    }

    public mutating func reset() {
        let savedAlignment = alignment
        self = LyricStyleDocument.factoryCustomization
        alignment = savedAlignment
    }

    /// Clamp every value into a range the renderer can honor — this is the
    /// safeguard that keeps a broken or hand-edited configuration from
    /// making lyrics invisible or unusable.
    public mutating func sanitize() {
        textSize = textSize.clamped(0.5, 2.0)
        glow = glow.clamped(0, 1)
        letterWave = letterWave.clamped(0, 1)
        blur = blur.clamped(0, 1)
        smoothness = smoothness.clamped(0, 1)
        glowSpread = glowSpread.clamped(0, 40)
        fillSoftness = fillSoftness.clamped(0, 1)
        wordLift = wordLift.clamped(0, 20)
        // Sung text must never fade below readable brightness.
        unsungBrightness = unsungBrightness.clamped(0.15, 1)
        otherLineSizes = otherLineSizes.clamped(0.7, 1.15)
        fadeWithDistance = fadeWithDistance.clamped(0, 1.5)
        cascade = cascade.clamped(0, 1)
        lineSpacing = lineSpacing.clamped(0.5, 2.0)
        backgroundSize = backgroundSize.clamped(0.1, 2)
        backgroundBrightness = backgroundBrightness.clamped(0, 1.5)

        typography.tracking = typography.tracking.clamped(-4, 12)
        typography.activeScale = typography.activeScale.clamped(0.8, 1.5)
        typography.wordSpacing = typography.wordSpacing.clamped(0, 16)
        typography.translationScale = typography.translationScale.clamped(0.4, 1.2)

        func fixLineState(_ state: inout LyricLineStateVisual) {
            state.opacity = state.opacity.clamped(0.15, 1)
            state.scale = state.scale.clamped(0.7, 1.35)
            state.blur = state.blur.clamped(0, 12)
            state.offsetY = state.offsetY.clamped(-40, 40)
        }
        fixLineState(&textStates.previousLine)
        fixLineState(&textStates.currentLine)
        fixLineState(&textStates.nextLine)
        fixLineState(&textStates.distantUpcomingLine)
        textStates.currentLine.opacity = max(textStates.currentLine.opacity, 0.45)
        textStates.currentLine.scale = max(textStates.currentLine.scale, 0.85)
        textStates.words.completedOpacity = textStates.words.completedOpacity.clamped(0.25, 1)
        textStates.words.completedScale = textStates.words.completedScale.clamped(0.75, 1.3)
        textStates.words.activeOpacity = textStates.words.activeOpacity.clamped(0.35, 1)
        textStates.words.activeScale = textStates.words.activeScale.clamped(0.75, 1.4)
        textStates.words.upcomingOpacity = textStates.words.upcomingOpacity.clamped(0.25, 1)
        textStates.words.upcomingScale = textStates.words.upcomingScale.clamped(0.75, 1.3)

        layout.horizontalPadding = layout.horizontalPadding.clamped(0, 80)
        layout.topPadding = layout.topPadding.clamped(0, 240)
        layout.bottomPadding = layout.bottomPadding.clamped(0, 280)
        layout.scrollAnchor = layout.scrollAnchor.clamped(0.15, 0.85)
        layout.edgeFade = layout.edgeFade.clamped(0, 1.5)
        layout.previousVisibility = layout.previousVisibility.clamped(0.15, 1)
        layout.upcomingVisibility = layout.upcomingVisibility.clamped(0.15, 1)

        sync.displayOffsetMs = sync.displayOffsetMs.clamped(-5000, 5000)
        sync.scrollDuration = sync.scrollDuration.clamped(0.1, 2)
        sync.returnAfterSeconds = sync.returnAfterSeconds.clamped(0, 60)

        animation.speed = animation.speed.clamped(0.25, 3)
        animation.intensity = animation.intensity.clamped(0, 1)
        animation.delay = animation.delay.clamped(0, 2)
        animation.damping = animation.damping.clamped(0.3, 1)

        background.opacity = background.opacity.clamped(0.2, 1)
        background.dim = background.dim.clamped(0, 0.9)
        background.vignette = background.vignette.clamped(0, 1)
        background.grain = background.grain.clamped(0, 1)
        background.animationSpeed = background.animationSpeed.clamped(0.1, 4)
        if background.kind == .customImage, background.customImageFile == nil {
            background.kind = .default
        }

        effects.outlineWidth = effects.outlineWidth.clamped(0, 6)
        effects.bloom = effects.bloom.clamped(0, 1)
        effects.chromatic = effects.chromatic.clamped(0, 1)
        effects.scanlines = effects.scanlines.clamped(0, 0.5)
        effects.particles = effects.particles.clamped(0, 1)
        effects.softFocus = effects.softFocus.clamped(0, 1)
        effects.shadow.radius = effects.shadow.radius.clamped(0, 30)
        effects.shadow.opacity = effects.shadow.opacity.clamped(0, 1)

        translation.spacing = translation.spacing.clamped(0.4, 2)
        vocals.scale = vocals.scale.clamped(0.5, 1.2)

        func fix(_ spec: inout LyricColorSpec) {
            spec.opacity = spec.opacity.clamped(0.15, 1)
        }
        fix(&colors.active)
        fix(&colors.previous)
        fix(&colors.upcoming)
        fix(&colors.sungWord)
        fix(&colors.translation)
        fix(&colors.vocal)
        fix(&colors.capsule)
        fix(&colors.outline)
        if colors.readabilitySafeguard {
            // Never let the sung word or the active line go below a readable
            // opacity — the dim system already floors at 0.05.
            colors.sungWord.opacity = max(colors.sungWord.opacity, 0.4)
            colors.active.opacity = max(colors.active.opacity, 0.4)
        }
    }

    public func sanitized() -> LyricCustomization {
        var copy = self
        copy.sanitize()
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case activeStyleId, preset, textSize, glow, letterWave, blur, smoothness
        case glowSpread, fillSoftness, wordLift, unsungBrightness, otherLineSizes
        case fadeWithDistance, cascade, lineSpacing
        case backgroundSize, backgroundBrightness, alignment
        case typography, textStates, colors, layout, sync, animation, background, effects
        case translation, vocals, interactions, censorship
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricCustomization()
        preset = try c.decodeIfPresent(LyricStylePreset.self, forKey: .preset) ?? base.preset
        activeStyleId = try c.decodeIfPresent(String.self, forKey: .activeStyleId) ?? preset.styleId
        textSize = try c.decodeIfPresent(Double.self, forKey: .textSize) ?? base.textSize
        glow = try c.decodeIfPresent(Double.self, forKey: .glow) ?? base.glow
        letterWave = try c.decodeIfPresent(Double.self, forKey: .letterWave) ?? base.letterWave
        blur = try c.decodeIfPresent(Double.self, forKey: .blur) ?? base.blur
        smoothness = try c.decodeIfPresent(Double.self, forKey: .smoothness) ?? base.smoothness
        glowSpread = try c.decodeIfPresent(Double.self, forKey: .glowSpread) ?? base.glowSpread
        fillSoftness = try c.decodeIfPresent(Double.self, forKey: .fillSoftness) ?? base.fillSoftness
        wordLift = try c.decodeIfPresent(Double.self, forKey: .wordLift) ?? base.wordLift
        unsungBrightness = try c.decodeIfPresent(Double.self, forKey: .unsungBrightness) ?? base.unsungBrightness
        otherLineSizes = try c.decodeIfPresent(Double.self, forKey: .otherLineSizes) ?? base.otherLineSizes
        fadeWithDistance = try c.decodeIfPresent(Double.self, forKey: .fadeWithDistance) ?? base.fadeWithDistance
        cascade = try c.decodeIfPresent(Double.self, forKey: .cascade) ?? base.cascade
        lineSpacing = try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? base.lineSpacing
        backgroundSize = try c.decodeIfPresent(Double.self, forKey: .backgroundSize) ?? base.backgroundSize
        backgroundBrightness = try c.decodeIfPresent(Double.self, forKey: .backgroundBrightness) ?? base.backgroundBrightness
        alignment = try c.decodeIfPresent(LyricTextAlignment.self, forKey: .alignment) ?? base.alignment
        typography = try c.decodeIfPresent(LyricTypography.self, forKey: .typography) ?? base.typography
        textStates = try c.decodeIfPresent(LyricTextStates.self, forKey: .textStates) ?? base.textStates
        colors = try c.decodeIfPresent(LyricColors.self, forKey: .colors) ?? base.colors
        layout = try c.decodeIfPresent(LyricLayout.self, forKey: .layout) ?? base.layout
        sync = try c.decodeIfPresent(LyricSync.self, forKey: .sync) ?? base.sync
        animation = try c.decodeIfPresent(LyricAnimation.self, forKey: .animation) ?? base.animation
        background = try c.decodeIfPresent(LyricBackground.self, forKey: .background) ?? base.background
        effects = try c.decodeIfPresent(LyricEffects.self, forKey: .effects) ?? base.effects
        translation = try c.decodeIfPresent(LyricTranslationStyle.self, forKey: .translation) ?? base.translation
        vocals = try c.decodeIfPresent(LyricVocalStyle.self, forKey: .vocals) ?? base.vocals
        interactions = try c.decodeIfPresent(LyricInteractions.self, forKey: .interactions) ?? base.interactions
        censorship = try c.decodeIfPresent(LyricCensorship.self, forKey: .censorship) ?? base.censorship
    }
}

extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self {
        guard self == self else { return lo } // NaN → lower bound
        return min(max(self, lo), hi)
    }
}
