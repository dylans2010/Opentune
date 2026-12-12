import SwiftUI
import UIKit

// MARK: - Serializable color / gradient / shadow primitives

/// A serializable color description. `artworkAdaptive` resolves against the
/// currently playing artwork palette at render time.
struct SKColorSpec: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable, Identifiable {
        case solid
        case gradient
        case artworkAdaptive

        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .solid: return String(localized: "Solid")
            case .gradient: return String(localized: "Gradient")
            case .artworkAdaptive: return String(localized: "Match Artwork")
            }
        }
    }

    var kind: Kind = .solid
    var hex: String = "#FFFFFF"
    var hex2: String?
    var gradientAngle: Double = 90
    var opacity: Double = 1.0

    init(kind: Kind = .solid, hex: String = "#FFFFFF", hex2: String? = nil, gradientAngle: Double = 90, opacity: Double = 1.0) {
        self.kind = kind
        self.hex = hex
        self.hex2 = hex2
        self.gradientAngle = gradientAngle
        self.opacity = opacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .solid
        hex = try c.decodeIfPresent(String.self, forKey: .hex) ?? "#FFFFFF"
        hex2 = try c.decodeIfPresent(String.self, forKey: .hex2)
        gradientAngle = try c.decodeIfPresent(Double.self, forKey: .gradientAngle) ?? 90
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
    }

    var baseColor: Color {
        SKColorParser.color(from: hex, opacity: opacity)
    }

    /// Resolves the spec into a concrete color. `artwork` is the color extracted
    /// from the current artwork when the spec is artwork-adaptive.
    func resolved(artwork: Color? = nil) -> Color {
        switch kind {
        case .artworkAdaptive:
            return (artwork ?? baseColor).opacity(opacity)
        case .solid, .gradient:
            return baseColor
        }
    }

    var gradientColors: [Color] {
        [SKColorParser.color(from: hex, opacity: opacity),
         SKColorParser.color(from: hex2 ?? hex, opacity: opacity)]
    }
}

enum SKColorParser {
    static func color(from hex: String, opacity: Double = 1) -> Color {
        guard let rgb = rgbComponents(from: hex) else {
            return Color.white.opacity(opacity)
        }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b).opacity(opacity)
    }

    static func uiColor(from hex: String) -> UIColor {
        guard let rgb = rgbComponents(from: hex) else { return .white }
        return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
    }

    static func rgbComponents(from hex: String) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        if cleaned.count == 3 {
            cleaned = cleaned.map { "\($0)\($0)" }.joined()
        }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        return (
            CGFloat((value >> 16) & 0xFF) / 255.0,
            CGFloat((value >> 8) & 0xFF) / 255.0,
            CGFloat(value & 0xFF) / 255.0
        )
    }

    static func hexString(from color: Color) -> String {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return hexString(red: r, green: g, blue: b)
    }

    static func hexString(red: CGFloat, green: CGFloat, blue: CGFloat) -> String {
        let ri = max(0, min(255, Int(round(red * 255))))
        let gi = max(0, min(255, Int(round(green * 255))))
        let bi = max(0, min(255, Int(round(blue * 255))))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }
}

struct SKShadowSpec: Codable, Hashable, Sendable {
    var enabled: Bool = false
    var hex: String = "#000000"
    var radius: Double = 8
    var x: Double = 0
    var y: Double = 4
    var opacity: Double = 0.4

    init() {}

    init(enabled: Bool, hex: String = "#000000", radius: Double = 8, x: Double = 0, y: Double = 4, opacity: Double = 0.4) {
        self.enabled = enabled
        self.hex = hex
        self.radius = radius
        self.x = x
        self.y = y
        self.opacity = opacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        hex = try c.decodeIfPresent(String.self, forKey: .hex) ?? "#000000"
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 8
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 4
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.4
    }

    var color: Color { SKColorParser.color(from: hex, opacity: opacity) }
}

struct SKBorderSpec: Codable, Hashable, Sendable {
    var enabled: Bool = false
    var hex: String = "#FFFFFF"
    var width: Double = 1
    var opacity: Double = 1.0

    init() {}

    init(enabled: Bool, hex: String = "#FFFFFF", width: Double = 1, opacity: Double = 1.0) {
        self.enabled = enabled
        self.hex = hex
        self.width = width
        self.opacity = opacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        hex = try c.decodeIfPresent(String.self, forKey: .hex) ?? "#FFFFFF"
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 1
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
    }

    var color: Color { SKColorParser.color(from: hex, opacity: opacity) }
}

// MARK: - Text primitives

enum SKFontDesign: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case rounded
    case serif
    case monospaced
    case custom

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .system: return String(localized: "Default")
        case .rounded: return String(localized: "Rounded")
        case .serif: return String(localized: "Serif")
        case .monospaced: return String(localized: "Monospaced")
        case .custom: return String(localized: "Imported")
        }
    }

    var design: Font.Design {
        switch self {
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        case .system, .custom: return .default
        }
    }
}

enum SKFontWeight: String, Codable, Sendable, CaseIterable, Identifiable {
    case ultraLight, thin, light, regular, medium, semibold, bold, heavy, black

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .ultraLight: return String(localized: "Ultra Light")
        case .thin: return String(localized: "Thin")
        case .light: return String(localized: "Light")
        case .regular: return String(localized: "Regular")
        case .medium: return String(localized: "Medium")
        case .semibold: return String(localized: "Semibold")
        case .bold: return String(localized: "Bold")
        case .heavy: return String(localized: "Heavy")
        case .black: return String(localized: "Black")
        }
    }

    var weight: Font.Weight {
        switch self {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        }
    }
}

enum SKTextCapitalization: String, Codable, Sendable, CaseIterable, Identifiable {
    case none, uppercase, lowercase, capitalized

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .none: return String(localized: "None")
        case .uppercase: return String(localized: "UPPERCASE")
        case .lowercase: return String(localized: "lowercase")
        case .capitalized: return String(localized: "Capitalized")
        }
    }

    func apply(_ text: String) -> String {
        switch self {
        case .none: return text
        case .uppercase: return text.uppercased()
        case .lowercase: return text.lowercased()
        case .capitalized: return text.capitalized
        }
    }
}

enum SKHorizontalAlignment: String, Codable, Sendable, CaseIterable, Identifiable {
    case leading, center, trailing

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .leading: return String(localized: "Leading")
        case .center: return String(localized: "Center")
        case .trailing: return String(localized: "Trailing")
        }
    }

    var horizontal: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

/// A full typographic recipe for one kind of text.
struct SKTextStyle: Codable, Hashable, Sendable {
    var design: SKFontDesign = .system
    /// PostScript name of an imported font when `design == .custom`.
    var customFontName: String?
    var sizeScale: Double = 1.0
    var weight: SKFontWeight = .semibold
    var italic: Bool = false
    var tracking: Double = 0        // points of letter spacing
    var kerning: Double?            // optional override; nil = follow tracking
    var lineSpacing: Double = 1.0   // multiplier
    var capitalization: SKTextCapitalization = .none

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        design = try c.decodeIfPresent(SKFontDesign.self, forKey: .design) ?? .system
        customFontName = try c.decodeIfPresent(String.self, forKey: .customFontName)
        sizeScale = try c.decodeIfPresent(Double.self, forKey: .sizeScale) ?? 1.0
        weight = try c.decodeIfPresent(SKFontWeight.self, forKey: .weight) ?? .semibold
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        tracking = try c.decodeIfPresent(Double.self, forKey: .tracking) ?? 0
        kerning = try c.decodeIfPresent(Double.self, forKey: .kerning)
        lineSpacing = try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 1.0
        capitalization = try c.decodeIfPresent(SKTextCapitalization.self, forKey: .capitalization) ?? .none
    }

    func font(size: CGFloat) -> Font {
        let base: Font
        if design == .custom, let name = customFontName, !name.isEmpty {
            base = .custom(name, size: size * sizeScale)
        } else {
            base = .system(size: size * sizeScale, weight: weight.weight, design: design.design)
        }
        var result = italic ? base.italic() : base
        if design == .custom {
            result = result.weight(weight.weight)
        }
        return result
    }

    func apply(to text: String) -> String { capitalization.apply(text) }
}

// MARK: - Generic effect parameter

/// A validated on/off effect with an intensity. Used across lyrics and artwork configs.
struct SKEffectParams: Codable, Hashable, Sendable {
    var enabled: Bool = false
    var intensity: Double = 0.5

    init() {}
    init(enabled: Bool, intensity: Double = 0.5) {
        self.enabled = enabled
        self.intensity = intensity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 0.5
    }
}
