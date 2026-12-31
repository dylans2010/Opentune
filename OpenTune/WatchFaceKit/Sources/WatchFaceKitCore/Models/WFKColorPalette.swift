import Foundation

/// Straight sRGB colour components in 0...1. Kept free of UIKit/SwiftUI so the
/// palette maths can be tested on every platform.
public struct WFKColorComponents: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let white = WFKColorComponents(red: 1, green: 1, blue: 1)
    public static let black = WFKColorComponents(red: 0, green: 0, blue: 0)
    public static let clear = WFKColorComponents(red: 0, green: 0, blue: 0, alpha: 0)

    public var clamped: WFKColorComponents {
        WFKColorComponents(
            red: min(max(red, 0), 1),
            green: min(max(green, 0), 1),
            blue: min(max(blue, 0), 1),
            alpha: min(max(alpha, 0), 1)
        )
    }

    public var isValid: Bool {
        (0...1).contains(red) && (0...1).contains(green) && (0...1).contains(blue) && (0...1).contains(alpha)
    }

    /// "#RRGGBB" (alpha is dropped because the palette is opaque).
    public var hexString: String {
        let c = clamped
        return String(
            format: "#%02X%02X%02X",
            Int((c.red * 255).rounded()),
            Int((c.green * 255).rounded()),
            Int((c.blue * 255).rounded())
        )
    }

    /// Accepts "#RRGGBB", "RRGGBB", "#RRGGBBAA" and "RRGGBBAA".
    public init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6 || value.count == 8, value.allSatisfy({ $0.isHexDigit }) else { return nil }
        let chars = Array(value)
        func pair(_ index: Int) -> Double {
            Double(UInt8(String(chars[index...index + 1]), radix: 16) ?? 0) / 255
        }
        self.init(red: pair(0), green: pair(2), blue: pair(4), alpha: value.count == 8 ? pair(6) : 1)
    }

    // MARK: WCAG luminance and contrast

    private func linearized(_ channel: Double) -> Double {
        let c = min(max(channel, 0), 1)
        return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// WCAG relative luminance.
    public var relativeLuminance: Double {
        0.2126 * linearized(red) + 0.7152 * linearized(green) + 0.0722 * linearized(blue)
    }

    /// WCAG contrast ratio in 1...21.
    public func contrastRatio(with other: WFKColorComponents) -> Double {
        let a = relativeLuminance
        let b = other.relativeLuminance
        let lighter = max(a, b)
        let darker = min(a, b)
        return (lighter + 0.05) / (darker + 0.05)
    }

    // MARK: Mixing and adjustment

    public func mixed(with other: WFKColorComponents, fraction: Double) -> WFKColorComponents {
        let t = min(max(fraction, 0), 1)
        return WFKColorComponents(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        ).clamped
    }

    public func withAlpha(_ value: Double) -> WFKColorComponents {
        WFKColorComponents(red: red, green: green, blue: blue, alpha: min(max(value, 0), 1))
    }

    /// HSB tuple: hue 0...1, saturation 0...1, brightness 0...1.
    public var hsb: (hue: Double, saturation: Double, brightness: Double) {
        let r = min(max(red, 0), 1)
        let g = min(max(green, 0), 1)
        let b = min(max(blue, 0), 1)
        let maxValue = max(r, g, b)
        let minValue = min(r, g, b)
        let delta = maxValue - minValue
        var hue: Double = 0
        if delta > 0.0001 {
            if maxValue == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxValue == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        let saturation = maxValue <= 0.0001 ? 0 : delta / maxValue
        return (hue, saturation, maxValue)
    }

    public init(hue: Double, saturation: Double, brightness: Double, alpha: Double = 1) {
        let h = ((hue.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        let s = min(max(saturation, 0), 1)
        let v = min(max(brightness, 0), 1)
        let sector = h * 6
        let index = Int(floor(sector)) % 6
        let fraction = sector - floor(sector)
        let p = v * (1 - s)
        let q = v * (1 - s * fraction)
        let t = v * (1 - s * (1 - fraction))
        switch index {
        case 0: self.init(red: v, green: t, blue: p, alpha: alpha)
        case 1: self.init(red: q, green: v, blue: p, alpha: alpha)
        case 2: self.init(red: p, green: v, blue: t, alpha: alpha)
        case 3: self.init(red: p, green: q, blue: v, alpha: alpha)
        case 4: self.init(red: t, green: p, blue: v, alpha: alpha)
        default: self.init(red: v, green: p, blue: q, alpha: alpha)
        }
    }

    public func rotatedHue(by turn: Double) -> WFKColorComponents {
        let parts = hsb
        return WFKColorComponents(hue: parts.hue + turn, saturation: parts.saturation, brightness: parts.brightness, alpha: alpha)
    }

    public func withSaturation(_ value: Double) -> WFKColorComponents {
        let parts = hsb
        return WFKColorComponents(hue: parts.hue, saturation: value, brightness: parts.brightness, alpha: alpha)
    }

    public func withBrightness(_ value: Double) -> WFKColorComponents {
        let parts = hsb
        return WFKColorComponents(hue: parts.hue, saturation: parts.saturation, brightness: value, alpha: alpha)
    }

    /// Lifts or darkens this colour until it reaches `minimumContrast` against
    /// `background`. Chooses the direction with the smaller change first and
    /// falls back to white or black when needed.
    public func adjustedForContrast(against background: WFKColorComponents, minimum: Double = 4.5) -> WFKColorComponents {
        let clamped = self.clamped
        if clamped.contrastRatio(with: background) >= minimum { return clamped }
        let backgroundIsLight = background.relativeLuminance > 0.45
        let target: WFKColorComponents = backgroundIsLight ? .black : .white
        var candidate = clamped
        for step in 1...10 {
            let fraction = Double(step) / 10
            let mixed = clamped.mixed(with: target, fraction: fraction)
            if mixed.contrastRatio(with: background) >= minimum {
                return mixed
            }
            candidate = mixed
        }
        return target == .black ? .black : .white
    }
}

/// A complete face palette. Auto-generated palettes come from artwork colours
/// and always keep text readable against the background.
public struct WFKColorPalette: Codable, Hashable, Sendable {
    public var primary: WFKColorComponents
    public var secondary: WFKColorComponents
    public var accent: WFKColorComponents
    public var background: WFKColorComponents
    public var text: WFKColorComponents
    /// True when the palette was generated from artwork or a seed.
    public var isAutomatic: Bool

    public init(
        primary: WFKColorComponents,
        secondary: WFKColorComponents,
        accent: WFKColorComponents,
        background: WFKColorComponents,
        text: WFKColorComponents? = nil,
        isAutomatic: Bool = false
    ) {
        self.primary = primary.clamped
        self.secondary = secondary.clamped
        self.accent = accent.clamped
        self.background = background.clamped
        let resolvedText = text ?? Self.readableText(on: background)
        self.text = resolvedText.clamped
        self.isAutomatic = isAutomatic
    }

    private enum CodingKeys: String, CodingKey {
        case primary, secondary, accent, background, text, isAutomatic
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let bg = try c.decodeIfPresent(WFKColorComponents.self, forKey: .background) ?? WFKColorComponents(red: 0.04, green: 0.04, blue: 0.06)
        let p = try c.decodeIfPresent(WFKColorComponents.self, forKey: .primary) ?? WFKColorPalette.listenifyDefault.primary
        let s = try c.decodeIfPresent(WFKColorComponents.self, forKey: .secondary) ?? WFKColorPalette.listenifyDefault.secondary
        let a = try c.decodeIfPresent(WFKColorComponents.self, forKey: .accent) ?? WFKColorPalette.listenifyDefault.accent
        let t = try c.decodeIfPresent(WFKColorComponents.self, forKey: .text) ?? Self.readableText(on: bg)
        self.init(primary: p, secondary: s, accent: a, background: bg, text: t, isAutomatic: try c.decodeIfPresent(Bool.self, forKey: .isAutomatic) ?? false)
    }

    // MARK: Presets

    public static let listenifyDefault = WFKColorPalette(
        primary: WFKColorComponents(red: 0.95, green: 0.27, blue: 0.33),
        secondary: WFKColorComponents(red: 0.36, green: 0.24, blue: 0.72),
        accent: WFKColorComponents(red: 0.25, green: 0.88, blue: 0.54),
        background: WFKColorComponents(red: 0.035, green: 0.035, blue: 0.05)
    )

    public static func readableText(on background: WFKColorComponents) -> WFKColorComponents {
        let whiteContrast = WFKColorComponents.white.contrastRatio(with: background)
        let blackContrast = WFKColorComponents.black.contrastRatio(with: background)
        return whiteContrast >= blackContrast ? .white : WFKColorComponents(red: 0.04, green: 0.04, blue: 0.05)
    }

    public var textContrastRatio: Double {
        text.contrastRatio(with: background)
    }

    public var primaryContrastRatio: Double {
        primary.contrastRatio(with: background)
    }

    /// Returns a copy whose text and accent reach the requested contrast.
    public func ensuringContrast(minimumText: Double = 4.5, minimumAccent: Double = 3.0) -> WFKColorPalette {
        var copy = self
        copy.text = text.adjustedForContrast(against: background, minimum: minimumText)
        copy.accent = accent.adjustedForContrast(against: background, minimum: minimumAccent)
        copy.primary = primary.adjustedForContrast(against: background, minimum: minimumAccent)
        return copy
    }

    /// Generates a palette from extracted artwork colours. `dominant` and
    /// `secondary` are optional: missing colours fall back to the Listenify
    /// palette so an artwork-less face still looks intentional.
    public static func generated(
        dominant: WFKColorComponents?,
        secondary: WFKColorComponents? = nil,
        preferDarkBackground: Bool = true,
        isAutomatic: Bool = true
    ) -> WFKColorPalette {
        guard let dominant else {
            var fallback = WFKColorPalette.listenifyDefault
            fallback.isAutomatic = isAutomatic
            return fallback.ensuringContrast()
        }
        let base = dominant.clamped
        let secondBase = (secondary ?? base.rotatedHue(by: 0.11)).clamped
        let background: WFKColorComponents
        if preferDarkBackground {
            background = base.mixed(with: .black, fraction: 0.84).withBrightness(0.085)
        } else {
            background = base.mixed(with: .white, fraction: 0.86).withBrightness(0.94)
        }
        let parts = base.hsb
        let primary = WFKColorComponents(hue: parts.hue, saturation: min(max(parts.saturation * 1.15, 0.35), 0.95), brightness: min(max(parts.brightness, 0.62), 0.96))
        let secondParts = secondBase.hsb
        let secondaryColor = WFKColorComponents(hue: secondParts.hue, saturation: min(max(secondParts.saturation, 0.35), 0.95), brightness: min(max(secondParts.brightness, 0.55), 0.92))
        let brightest = [primary, secondaryColor].max { $0.relativeLuminance < $1.relativeLuminance } ?? primary
        let accent = WFKColorComponents(hue: brightest.hsb.hue, saturation: min(max(brightest.hsb.saturation, 0.45), 0.95), brightness: 0.92)
        let text = readableText(on: background)
        var palette = WFKColorPalette(
            primary: primary,
            secondary: secondaryColor,
            accent: accent,
            background: background,
            text: text,
            isAutomatic: isAutomatic
        )
        palette = palette.ensuringContrast()
        return palette
    }

    /// Deterministic palette generated from a string seed (used for
    /// Listenify-generated palettes and offline recommendations).
    public static func seeded(_ seed: String) -> WFKColorPalette {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        let hue = Double(hash % 360) / 360
        let secondHue = (hue + 0.14 + Double((hash >> 8) % 20) / 200).truncatingRemainder(dividingBy: 1)
        let dominant = WFKColorComponents(hue: hue, saturation: 0.72, brightness: 0.88)
        let secondary = WFKColorComponents(hue: secondHue, saturation: 0.62, brightness: 0.78)
        return generated(dominant: dominant, secondary: secondary)
    }
}
