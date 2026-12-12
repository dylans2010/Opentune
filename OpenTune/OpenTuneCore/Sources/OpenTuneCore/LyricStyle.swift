import Foundation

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

    public init(
        preset: LyricStylePreset = .default,
        textSize: Double = 1.0,
        glow: Double = 0.55,
        letterWave: Double = 0.5,
        blur: Double = 0.5,
        smoothness: Double = 0.5,
        glowSpread: Double = 14,
        fillSoftness: Double = 0.3,
        wordLift: Double = 4,
        unsungBrightness: Double = 0.38,
        otherLineSizes: Double = 0.95,
        fadeWithDistance: Double = 0.5,
        cascade: Double = 0.5,
        lineSpacing: Double = 1.0,
        backgroundSize: Double = 0.8,
        backgroundBrightness: Double = 0.6,
        alignment: LyricTextAlignment = .leading
    ) {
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
    }

    public static let standard = LyricCustomization()

    public static func presetValues(_ preset: LyricStylePreset) -> LyricCustomization {
        switch preset {
        case .default:
            return LyricCustomization()
        case .subtle:
            return LyricCustomization(
                preset: .subtle,
                textSize: 0.92,
                glow: 0.2,
                letterWave: 0.15,
                blur: 0.25,
                smoothness: 0.75,
                glowSpread: 8,
                fillSoftness: 0.18,
                wordLift: 1.5,
                unsungBrightness: 0.32,
                otherLineSizes: 0.92,
                fadeWithDistance: 0.65,
                cascade: 0.2,
                lineSpacing: 0.95,
                backgroundSize: 0.6,
                backgroundBrightness: 0.3
            )
        case .bold:
            return LyricCustomization(
                preset: .bold,
                textSize: 1.12,
                glow: 0.9,
                letterWave: 0.9,
                blur: 0.65,
                smoothness: 0.35,
                glowSpread: 22,
                fillSoftness: 0.45,
                wordLift: 7,
                unsungBrightness: 0.46,
                otherLineSizes: 1.0,
                fadeWithDistance: 0.35,
                cascade: 0.8,
                lineSpacing: 1.1,
                backgroundSize: 1.05,
                backgroundBrightness: 0.9
            )
        }
    }

    public mutating func apply(_ preset: LyricStylePreset) {
        let values = LyricCustomization.presetValues(preset)
        let savedAlignment = alignment
        self = values
        alignment = savedAlignment
        self.preset = preset
    }

    public mutating func reset() {
        let savedAlignment = alignment
        self = LyricCustomization()
        alignment = savedAlignment
    }

    private enum CodingKeys: String, CodingKey {
        case preset, textSize, glow, letterWave, blur, smoothness
        case glowSpread, fillSoftness, wordLift, unsungBrightness, otherLineSizes
        case fadeWithDistance, cascade, lineSpacing
        case backgroundSize, backgroundBrightness, alignment
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LyricCustomization()
        preset = try c.decodeIfPresent(LyricStylePreset.self, forKey: .preset) ?? base.preset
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
    }
}
