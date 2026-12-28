import CoreImage
import OpenTuneCore
import SwiftUI
import UIKit

enum AppSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
}

enum AppRadius {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let pill: CGFloat = 999
}

@Observable
final class AccentStore: @unchecked Sendable {
    static let shared = AccentStore()

    private(set) var preset: AppTheme.AccentPreset
    private(set) var useCustomColor: Bool
    private(set) var customHex: String
    private(set) var matchSongColor: Bool
    private(set) var songColor: Color?

    private static let useCustomKey = "appearance.useCustomAccent"
    private static let customHexKey = "appearance.customAccentHex"
    private static let matchSongKey = "appearance.matchSongColor"

    private init() {
        let raw = UserDefaults.standard.string(forKey: AppTheme.accentStorageKey)
        preset = raw.flatMap(AppTheme.AccentPreset.init(rawValue:)) ?? .crimson
        useCustomColor = UserDefaults.standard.bool(forKey: Self.useCustomKey)
        customHex = UserDefaults.standard.string(forKey: Self.customHexKey) ?? "#FF5A65"
        matchSongColor = UserDefaults.standard.bool(forKey: Self.matchSongKey)
    }

    var activeColor: Color {
        if matchSongColor, let songColor {
            return Self.accentColor(from: songColor)
        }
        if useCustomColor, let rgb = Self.parseHex(customHex) {
            return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
        }
        return preset.color
    }

    var activeTextColor: Color {
        if matchSongColor, let songColor {
            return Self.textColor(from: Self.accentColor(from: songColor))
        }
        if useCustomColor, let rgb = Self.parseHex(customHex) {
            return Color(uiColor: UIColor { traits in
                guard traits.userInterfaceStyle != .dark else {
                    return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
                }
                let k: CGFloat = 0.6
                return UIColor(red: rgb.red * k, green: rgb.green * k, blue: rgb.blue * k, alpha: 1)
            })
        }
        return preset.textColor
    }

    var activeDisplayName: String {
        if matchSongColor { return String(localized: "Song Artwork") }
        return useCustomColor ? String(localized: "Custom") : preset.displayName
    }

    @MainActor
    func select(_ preset: AppTheme.AccentPreset) {
        let changed = self.preset != preset || self.useCustomColor || matchSongColor
        guard changed else { return }
        self.preset = preset
        self.useCustomColor = false
        self.matchSongColor = false
        UserDefaults.standard.set(preset.rawValue, forKey: AppTheme.accentStorageKey)
        UserDefaults.standard.set(false, forKey: Self.useCustomKey)
        UserDefaults.standard.set(false, forKey: Self.matchSongKey)
        NotificationCenter.default.post(name: .openTuneAccentChanged, object: nil)
    }

    @MainActor
    func selectCustomColor(_ color: Color) {
        let hex = Self.hexString(from: color)
        self.customHex = hex
        self.useCustomColor = true
        self.matchSongColor = false
        UserDefaults.standard.set(hex, forKey: Self.customHexKey)
        UserDefaults.standard.set(true, forKey: Self.useCustomKey)
        UserDefaults.standard.set(false, forKey: Self.matchSongKey)
        NotificationCenter.default.post(name: .openTuneAccentChanged, object: nil)
    }

    @MainActor
    func setMatchSongColor(_ enabled: Bool) {
        guard matchSongColor != enabled else { return }
        matchSongColor = enabled
        UserDefaults.standard.set(enabled, forKey: Self.matchSongKey)
        NotificationCenter.default.post(name: .openTuneAccentChanged, object: nil)
    }

    @MainActor
    func updateSongColor(_ color: Color?) {
        guard songColor != color else { return }
        songColor = color
        guard matchSongColor else { return }
        NotificationCenter.default.post(name: .openTuneAccentChanged, object: nil)
    }

    private static func accentColor(from color: Color) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 1
        guard UIColor(color).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return color
        }
        guard brightness < 0.5 else { return color }
        return Color(uiColor: UIColor(hue: hue, saturation: saturation, brightness: 0.5, alpha: 1))
    }

    private static func textColor(from color: Color) -> Color {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return color }
        return Color(uiColor: UIColor { traits in
            guard traits.userInterfaceStyle != .dark else {
                return UIColor(red: red, green: green, blue: blue, alpha: 1)
            }
            let k: CGFloat = 0.6
            return UIColor(red: red * k, green: green * k, blue: blue * k, alpha: 1)
        })
    }

    private static func parseHex(_ hex: String) -> (red: CGFloat, green: CGFloat, blue: CGFloat)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        return (
            red: CGFloat((value >> 16) & 0xFF) / 255.0,
            green: CGFloat((value >> 8) & 0xFF) / 255.0,
            blue: CGFloat(value & 0xFF) / 255.0
        )
    }

    private static func hexString(from color: Color) -> String {
        var r: CGFloat = 1, g: CGFloat = 0.35, b: CGFloat = 0.4, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = max(0, min(255, Int(round(r * 255))))
        let gi = max(0, min(255, Int(round(g * 255))))
        let bi = max(0, min(255, Int(round(b * 255))))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }
}

@Observable
final class AppearanceStore: @unchecked Sendable {
    static let shared = AppearanceStore()

    static let showTabLabelsKey = "appearance.showTabLabels"

    enum ThemeMode: String, CaseIterable, Identifiable, Codable, Sendable {
        case system
        case light
        case dark

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .system: return String(localized: "System")
            case .light: return String(localized: "Light")
            case .dark: return String(localized: "Dark")
            }
        }

        var colorSchemeValue: String {
            switch self {
            case .system: return "system"
            case .light: return "light"
            case .dark: return "dark"
            }
        }
    }

    enum ArtworkCornerStyle: String, CaseIterable, Identifiable, Codable, Sendable {
        case sharp
        case rounded
        case squircle
        case pillSoft

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .sharp: return String(localized: "Sharp")
            case .rounded: return String(localized: "Rounded")
            case .squircle: return String(localized: "Squircle")
            case .pillSoft: return String(localized: "Pill-soft")
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .sharp: return 2
            case .rounded: return 10
            case .squircle: return 16
            case .pillSoft: return 24
            }
        }
    }

    enum CardStyle: String, CaseIterable, Identifiable, Codable, Sendable {
        case glass
        case frosted
        case solid
        case minimal

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .glass: return String(localized: "Glass")
            case .frosted: return String(localized: "Frosted")
            case .solid: return String(localized: "Solid")
            case .minimal: return String(localized: "Minimal")
            }
        }
    }

    enum FontDesignOption: String, CaseIterable, Identifiable, Codable, Sendable {
        case system
        case rounded
        case serif
        case monospaced

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .system: return String(localized: "Default")
            case .rounded: return String(localized: "Rounded")
            case .serif: return String(localized: "Serif")
            case .monospaced: return String(localized: "Monospaced")
            }
        }
    }

    enum TextWeightOption: String, CaseIterable, Identifiable, Codable, Sendable {
        case regular
        case medium
        case bold

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .regular: return String(localized: "Regular")
            case .medium: return String(localized: "Medium")
            case .bold: return String(localized: "Bold")
            }
        }
    }

    enum UIDensity: String, CaseIterable, Identifiable, Codable, Sendable {
        case compact
        case standard
        case spacious

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .compact: return String(localized: "Compact")
            case .standard: return String(localized: "Standard")
            case .spacious: return String(localized: "Spacious")
            }
        }

        var rowVerticalPadding: CGFloat {
            switch self {
            case .compact: return 4
            case .standard: return 8
            case .spacious: return 12
            }
        }
    }

    enum AppIconOption: String, CaseIterable, Identifiable, Codable, Sendable {
        case listenify
        case listenifyMidnight
        case listenifyGlacier
        case listenifyCarbon
        case listenifyCrimson
        case listenifyElectric
        case listenifyViolet
        case listenifyEmerald
        case listenifySolar
        case listenifyMono
        case listenifyFrost
        case listenifySpectrum
        case listenifyObsidian
        case listenifyPearl
        case listenifyAurora
        case listenifyStudio
        case listenifyDusk
        case listenifyLagoon
        case listenifyRose
        case listenifyLime
        case listenifyGilded
        case listenifyPulse
        case listenifySakura
        case listenifyEmber
        case listenifyMint
        case listenifyIndigo
        case listenifyCoral
        case listenifySapphire
        case listenifyLavender
        case listenifyCopper
        case listenifySky
        case listenifyPlum
        case listenifyDune
        case listenifyRuby
        case listenifySlate
        case listenifyHolo
        case listenifyVapor
        case listenifyGraphiteGold
        case classic
        case midnight
        case sunset
        case neon
        case ocean
        case forest
        case obsidian
        case roseGold
        case cyber
        case vinyl
        case cassette
        case prism
        case aurora
        case crimson
        case emerald
        case royal
        case monochrome
        case retro
        case vaporwave
        case minimal
        case gold
        case arctic
        case amber
        case velvet
        case cobalt

        var id: String { rawValue }

        enum Collection: String, CaseIterable, Sendable {
            case listenify
            case legacy
        }

        static let `default`: AppIconOption = .listenify

        var collection: Collection {
            rawValue.hasPrefix("listenify") ? .listenify : .legacy
        }

        var isDefault: Bool { self == Self.default }

        static func options(in collection: Collection) -> [AppIconOption] {
            allCases.filter { $0.collection == collection }
        }

        static func option(forAlternateIconName name: String?) -> AppIconOption? {
            allCases.first { $0.assetName == name }
        }

        var previewAssetName: String { "IconPreview-\(assetName ?? "AppIcon")" }

        var accessibilityDescription: String {
            switch collection {
            case .listenify: return isDefault ? String(localized: "Listenify Original, the default app icon") : String(localized: "\(displayName) Listenify app icon")
            case .legacy: return String(localized: "\(displayName) Listenify legacy app icon")
            }
        }

        var assetName: String? {
            switch self {
            case .listenify: return nil
            case .listenifyMidnight: return "AppIcon-Listenify-Midnight"
            case .listenifyGlacier: return "AppIcon-Listenify-Glacier"
            case .listenifyCarbon: return "AppIcon-Listenify-Carbon"
            case .listenifyCrimson: return "AppIcon-Listenify-Crimson"
            case .listenifyElectric: return "AppIcon-Listenify-Electric"
            case .listenifyViolet: return "AppIcon-Listenify-Violet"
            case .listenifyEmerald: return "AppIcon-Listenify-Emerald"
            case .listenifySolar: return "AppIcon-Listenify-Solar"
            case .listenifyMono: return "AppIcon-Listenify-Mono"
            case .listenifyFrost: return "AppIcon-Listenify-Frost"
            case .listenifySpectrum: return "AppIcon-Listenify-Spectrum"
            case .listenifyObsidian: return "AppIcon-Listenify-Obsidian"
            case .listenifyPearl: return "AppIcon-Listenify-Pearl"
            case .listenifyAurora: return "AppIcon-Listenify-Aurora"
            case .listenifyStudio: return "AppIcon-Listenify-Studio"
            case .listenifyDusk: return "AppIcon-Listenify-Dusk"
            case .listenifyLagoon: return "AppIcon-Listenify-Lagoon"
            case .listenifyRose: return "AppIcon-Listenify-Rose"
            case .listenifyLime: return "AppIcon-Listenify-Lime"
            case .listenifyGilded: return "AppIcon-Listenify-Gilded"
            case .listenifyPulse: return "AppIcon-Listenify-Pulse"
            case .listenifySakura: return "AppIcon-Listenify-Sakura"
            case .listenifyEmber: return "AppIcon-Listenify-Ember"
            case .listenifyMint: return "AppIcon-Listenify-Mint"
            case .listenifyIndigo: return "AppIcon-Listenify-Indigo"
            case .listenifyCoral: return "AppIcon-Listenify-Coral"
            case .listenifySapphire: return "AppIcon-Listenify-Sapphire"
            case .listenifyLavender: return "AppIcon-Listenify-Lavender"
            case .listenifyCopper: return "AppIcon-Listenify-Copper"
            case .listenifySky: return "AppIcon-Listenify-Sky"
            case .listenifyPlum: return "AppIcon-Listenify-Plum"
            case .listenifyDune: return "AppIcon-Listenify-Dune"
            case .listenifyRuby: return "AppIcon-Listenify-Ruby"
            case .listenifySlate: return "AppIcon-Listenify-Slate"
            case .listenifyHolo: return "AppIcon-Listenify-Holo"
            case .listenifyVapor: return "AppIcon-Listenify-Vapor"
            case .listenifyGraphiteGold: return "AppIcon-Listenify-GraphiteGold"
            case .classic: return "AppIcon-Classic"
            case .midnight: return "AppIcon-Midnight"
            case .sunset: return "AppIcon-Sunset"
            case .neon: return "AppIcon-Neon"
            case .ocean: return "AppIcon-Ocean"
            case .forest: return "AppIcon-Forest"
            case .obsidian: return "AppIcon-Obsidian"
            case .roseGold: return "AppIcon-RoseGold"
            case .cyber: return "AppIcon-Cyber"
            case .vinyl: return "AppIcon-Vinyl"
            case .cassette: return "AppIcon-Cassette"
            case .prism: return "AppIcon-Prism"
            case .aurora: return "AppIcon-Aurora"
            case .crimson: return "AppIcon-Crimson"
            case .emerald: return "AppIcon-Emerald"
            case .royal: return "AppIcon-Royal"
            case .monochrome: return "AppIcon-Monochrome"
            case .retro: return "AppIcon-Retro"
            case .vaporwave: return "AppIcon-Vaporwave"
            case .minimal: return "AppIcon-Minimal"
            case .gold: return "AppIcon-Gold"
            case .arctic: return "AppIcon-Arctic"
            case .amber: return "AppIcon-Amber"
            case .velvet: return "AppIcon-Velvet"
            case .cobalt: return "AppIcon-Cobalt"
            }
        }

        var displayName: String {
            switch self {
            case .listenify: return String(localized: "Listenify Original")
            case .listenifyMidnight: return String(localized: "Midnight")
            case .listenifyGlacier: return String(localized: "Glacier")
            case .listenifyCarbon: return String(localized: "Carbon")
            case .listenifyCrimson: return String(localized: "Crimson")
            case .listenifyElectric: return String(localized: "Electric")
            case .listenifyViolet: return String(localized: "Violet")
            case .listenifyEmerald: return String(localized: "Emerald")
            case .listenifySolar: return String(localized: "Solar")
            case .listenifyMono: return String(localized: "Mono")
            case .listenifyFrost: return String(localized: "Frost")
            case .listenifySpectrum: return String(localized: "Spectrum")
            case .listenifyObsidian: return String(localized: "Obsidian")
            case .listenifyPearl: return String(localized: "Pearl")
            case .listenifyAurora: return String(localized: "Aurora")
            case .listenifyStudio: return String(localized: "Studio")
            case .listenifyDusk: return String(localized: "Dusk")
            case .listenifyLagoon: return String(localized: "Lagoon")
            case .listenifyRose: return String(localized: "Rosé")
            case .listenifyLime: return String(localized: "Lime")
            case .listenifyGilded: return String(localized: "Gilded")
            case .listenifyPulse: return String(localized: "Pulse")
            case .listenifySakura: return String(localized: "Sakura")
            case .listenifyEmber: return String(localized: "Ember")
            case .listenifyMint: return String(localized: "Mint")
            case .listenifyIndigo: return String(localized: "Indigo")
            case .listenifyCoral: return String(localized: "Coral")
            case .listenifySapphire: return String(localized: "Sapphire")
            case .listenifyLavender: return String(localized: "Lavender")
            case .listenifyCopper: return String(localized: "Copper")
            case .listenifySky: return String(localized: "Sky")
            case .listenifyPlum: return String(localized: "Plum")
            case .listenifyDune: return String(localized: "Dune")
            case .listenifyRuby: return String(localized: "Ruby")
            case .listenifySlate: return String(localized: "Slate")
            case .listenifyHolo: return String(localized: "Holo")
            case .listenifyVapor: return String(localized: "Vapor")
            case .listenifyGraphiteGold: return String(localized: "Graphite Gold")
            case .classic: return String(localized: "Classic")
            case .midnight: return String(localized: "Midnight")
            case .sunset: return String(localized: "Sunset")
            case .neon: return String(localized: "Neon")
            case .ocean: return String(localized: "Ocean")
            case .forest: return String(localized: "Forest")
            case .obsidian: return String(localized: "Obsidian")
            case .roseGold: return String(localized: "Rose Gold")
            case .cyber: return String(localized: "Cyber")
            case .vinyl: return String(localized: "Vinyl")
            case .cassette: return String(localized: "Cassette")
            case .prism: return String(localized: "Prism")
            case .aurora: return String(localized: "Aurora")
            case .crimson: return String(localized: "Crimson")
            case .emerald: return String(localized: "Emerald")
            case .royal: return String(localized: "Royal")
            case .monochrome: return String(localized: "Monochrome")
            case .retro: return String(localized: "Retro")
            case .vaporwave: return String(localized: "Vaporwave")
            case .minimal: return String(localized: "Minimal")
            case .gold: return String(localized: "Gold")
            case .arctic: return String(localized: "Arctic")
            case .amber: return String(localized: "Amber")
            case .velvet: return String(localized: "Velvet")
            case .cobalt: return String(localized: "Cobalt")
            }
        }

        var previewStyle: (top: Color, bottom: Color, accent: Color, symbol: String) {
            switch self {
            case .classic: return (Color(red: 0.96, green: 0.25, blue: 0.36), Color(red: 0.65, green: 0.08, blue: 0.22), .white, "music.note")
            case .midnight: return (Color(red: 0.05, green: 0.06, blue: 0.16), Color(red: 0.15, green: 0.19, blue: 0.42), Color(red: 0.51, green: 0.65, blue: 1.0), "waveform")
            case .sunset: return (Color(red: 1.0, green: 0.37, blue: 0.23), Color(red: 0.77, green: 0.15, blue: 0.46), Color(red: 1.0, green: 0.91, blue: 0.73), "sun.horizon.fill")
            case .neon: return (Color(red: 0.05, green: 0.04, blue: 0.13), Color(red: 0.11, green: 0.06, blue: 0.24), Color(red: 0.0, green: 1.0, blue: 0.84), "waveform.path.ecg")
            case .ocean: return (Color(red: 0.02, green: 0.22, blue: 0.38), Color(red: 0.07, green: 0.64, blue: 0.78), Color(red: 0.82, green: 0.98, blue: 1.0), "water.waves")
            case .forest: return (Color(red: 0.05, green: 0.18, blue: 0.13), Color(red: 0.14, green: 0.45, blue: 0.28), Color(red: 0.71, green: 0.96, blue: 0.78), "chart.bar.fill")
            case .obsidian: return (Color(red: 0.04, green: 0.04, blue: 0.05), Color(red: 0.13, green: 0.13, blue: 0.16), .white, "play.circle.fill")
            case .roseGold: return (Color(red: 0.58, green: 0.34, blue: 0.35), Color(red: 0.91, green: 0.66, blue: 0.64), Color(red: 1.0, green: 0.94, blue: 0.93), "music.note")
            case .cyber: return (Color(red: 0.07, green: 0.03, blue: 0.13), Color(red: 0.28, green: 0.07, blue: 0.42), Color(red: 1.0, green: 0.19, blue: 0.70), "music.note")
            case .vinyl: return (Color(red: 0.09, green: 0.09, blue: 0.10), Color(red: 0.19, green: 0.19, blue: 0.22), Color(red: 1.0, green: 0.35, blue: 0.39), "opticaldisc.fill")
            case .cassette: return (Color(red: 0.17, green: 0.19, blue: 0.23), Color(red: 0.11, green: 0.12, blue: 0.15), Color(red: 1.0, green: 0.69, blue: 0.23), "recordingtape")
            case .prism: return (Color(red: 0.10, green: 0.09, blue: 0.22), Color(red: 0.31, green: 0.16, blue: 0.52), .white, "triangle.fill")
            case .aurora: return (Color(red: 0.03, green: 0.14, blue: 0.21), Color(red: 0.10, green: 0.58, blue: 0.50), Color(red: 0.66, green: 1.0, blue: 0.88), "sparkles")
            case .crimson: return (Color(red: 0.55, green: 0.06, blue: 0.13), Color(red: 0.92, green: 0.23, blue: 0.31), .white, "music.note")
            case .emerald: return (Color(red: 0.03, green: 0.35, blue: 0.22), Color(red: 0.13, green: 0.77, blue: 0.49), .white, "chart.bar.fill")
            case .royal: return (Color(red: 0.13, green: 0.09, blue: 0.44), Color(red: 0.38, green: 0.23, blue: 0.83), Color(red: 0.96, green: 0.86, blue: 0.55), "crown.fill")
            case .monochrome: return (Color(red: 0.09, green: 0.09, blue: 0.09), Color(red: 0.25, green: 0.25, blue: 0.25), .white, "chart.bar.fill")
            case .retro: return (Color(red: 0.85, green: 0.46, blue: 0.20), Color(red: 0.64, green: 0.19, blue: 0.28), Color(red: 0.99, green: 0.93, blue: 0.77), "sun.max.fill")
            case .vaporwave: return (Color(red: 0.36, green: 0.16, blue: 0.66), Color(red: 0.95, green: 0.37, blue: 0.70), Color(red: 0.44, green: 0.96, blue: 1.0), "music.note")
            case .minimal: return (Color(red: 0.95, green: 0.95, blue: 0.97), Color(red: 0.87, green: 0.88, blue: 0.91), Color(red: 0.11, green: 0.11, blue: 0.13), "music.note")
            case .gold: return (Color(red: 0.38, green: 0.27, blue: 0.05), Color(red: 0.83, green: 0.64, blue: 0.19), Color(red: 1.0, green: 0.97, blue: 0.82), "play.circle.fill")
            case .arctic: return (Color(red: 0.73, green: 0.89, blue: 0.97), Color(red: 0.46, green: 0.71, blue: 0.89), Color(red: 0.07, green: 0.20, blue: 0.35), "snowflake")
            case .amber: return (Color(red: 0.52, green: 0.22, blue: 0.03), Color(red: 0.95, green: 0.58, blue: 0.09), Color(red: 1.0, green: 0.96, blue: 0.85), "waveform.path.ecg")
            case .velvet: return (Color(red: 0.27, green: 0.05, blue: 0.20), Color(red: 0.58, green: 0.13, blue: 0.36), Color(red: 1.0, green: 0.84, blue: 0.93), "opticaldisc.fill")
            case .cobalt: return (Color(red: 0.05, green: 0.16, blue: 0.50), Color(red: 0.16, green: 0.46, blue: 0.96), .white, "music.note")
            default: return (Color(red: 0.23, green: 0.12, blue: 0.82), Color(red: 0.48, green: 0.23, blue: 1.0), .white, "waveform")
            }
        }
    }

    static let themeModeKey = "appearance.themeMode"
    static let colorSchemeKey = "appearance.colorScheme"
    static let artworkCornerKey = "appearance.artworkCornerStyle"
    static let cardStyleKey = "appearance.cardStyle"
    static let blurIntensityKey = "appearance.backdropBlurIntensity"
    static let tintIntensityKey = "appearance.backdropTintIntensity"
    static let fontKey = "appearance.font"
    static let weightKey = "appearance.weight"
    static let uiDensityKey = "appearance.uiDensity"
    static let appIconIDKey = "appearance.appIconID"
    static let appIconNameKey = "appearance.appIconName"
    static let appIconMigrationKey = "appearance.appIconMigrationVersion"

    nonisolated static func resolvedAppIcon(defaults: UserDefaults = .standard) -> AppIconOption {
        let systemName: String? = Thread.isMainThread ? MainActor.assumeIsolated { UIApplication.shared.alternateIconName } : nil
        if let systemName, let actual = AppIconOption.option(forAlternateIconName: systemName) {
            return actual
        }
        let stored = defaults.string(forKey: appIconIDKey)
        if defaults.integer(forKey: appIconMigrationKey) < 1 {
            defaults.set(1, forKey: appIconMigrationKey)
            if stored == nil || stored == AppIconOption.classic.rawValue {
                defaults.set(AppIconOption.default.rawValue, forKey: appIconIDKey)
                defaults.set(AppIconOption.default.displayName, forKey: appIconNameKey)
                return .default
            }
        }
        guard systemName == nil else { return stored.flatMap(AppIconOption.init(rawValue:)) ?? .default }
        return .default
    }
    static let artworkShadowKey = "appearance.artworkShadow"
    static let highContrastLyricsKey = "appearance.highContrastLyrics"
    static let compactMiniPlayerKey = "appearance.compactMiniPlayer"

    private(set) var themeMode: ThemeMode
    private(set) var artworkCornerStyle: ArtworkCornerStyle
    private(set) var cardStyle: CardStyle
    private(set) var backdropBlurIntensity: Double
    private(set) var backdropTintIntensity: Double
    private(set) var fontDesign: FontDesignOption
    private(set) var textWeight: TextWeightOption
    private(set) var uiDensity: UIDensity
    private(set) var selectedAppIcon: AppIconOption
    private(set) var artworkShadow: Bool
    private(set) var highContrastLyrics: Bool
    private(set) var compactMiniPlayer: Bool

    static func migrateLegacyThemeMode(in defaults: UserDefaults = .standard) {
        guard defaults.string(forKey: themeModeKey) == "amoled" || defaults.string(forKey: colorSchemeKey) == "amoled" else {
            return
        }
        defaults.set(ThemeMode.dark.rawValue, forKey: themeModeKey)
        defaults.set(ThemeMode.dark.colorSchemeValue, forKey: colorSchemeKey)
    }

    private init() {
        let d = UserDefaults.standard
        Self.migrateLegacyThemeMode(in: d)
        if let rawTheme = d.string(forKey: Self.themeModeKey), let parsed = ThemeMode(rawValue: rawTheme) {
            themeMode = parsed
        } else if let rawScheme = d.string(forKey: Self.colorSchemeKey), let parsed = ThemeMode(rawValue: rawScheme) {
            themeMode = parsed
        } else {
            themeMode = .system
        }

        artworkCornerStyle = d.string(forKey: Self.artworkCornerKey).flatMap(ArtworkCornerStyle.init(rawValue:)) ?? .rounded
        cardStyle = d.string(forKey: Self.cardStyleKey).flatMap(CardStyle.init(rawValue:)) ?? .glass
        backdropBlurIntensity = d.object(forKey: Self.blurIntensityKey) != nil ? d.double(forKey: Self.blurIntensityKey) : 0.7
        backdropTintIntensity = d.object(forKey: Self.tintIntensityKey) != nil ? d.double(forKey: Self.tintIntensityKey) : 0.6
        fontDesign = d.string(forKey: Self.fontKey).flatMap(FontDesignOption.init(rawValue:)) ?? .system
        textWeight = d.string(forKey: Self.weightKey).flatMap(TextWeightOption.init(rawValue:)) ?? .regular
        uiDensity = d.string(forKey: Self.uiDensityKey).flatMap(UIDensity.init(rawValue:)) ?? .standard
        selectedAppIcon = Self.resolvedAppIcon(defaults: d)
        artworkShadow = d.object(forKey: Self.artworkShadowKey) != nil ? d.bool(forKey: Self.artworkShadowKey) : true
        highContrastLyrics = d.bool(forKey: Self.highContrastLyricsKey)
        compactMiniPlayer = d.bool(forKey: Self.compactMiniPlayerKey)
    }

    @MainActor
    func setThemeMode(_ mode: ThemeMode) {
        themeMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.themeModeKey)
        UserDefaults.standard.set(mode.colorSchemeValue, forKey: Self.colorSchemeKey)
    }

    @MainActor
    func setArtworkCornerStyle(_ style: ArtworkCornerStyle) {
        artworkCornerStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: Self.artworkCornerKey)
    }

    @MainActor
    func setCardStyle(_ style: CardStyle) {
        cardStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: Self.cardStyleKey)
    }

    @MainActor
    func setBackdropBlurIntensity(_ value: Double) {
        let clamped = max(0, min(1, value))
        backdropBlurIntensity = clamped
        UserDefaults.standard.set(clamped, forKey: Self.blurIntensityKey)
    }

    @MainActor
    func setBackdropTintIntensity(_ value: Double) {
        let clamped = max(0, min(1, value))
        backdropTintIntensity = clamped
        UserDefaults.standard.set(clamped, forKey: Self.tintIntensityKey)
    }

    @MainActor
    func setFontDesign(_ option: FontDesignOption) {
        fontDesign = option
        UserDefaults.standard.set(option.rawValue, forKey: Self.fontKey)
    }

    @MainActor
    func setTextWeight(_ option: TextWeightOption) {
        textWeight = option
        UserDefaults.standard.set(option.rawValue, forKey: Self.weightKey)
    }

    @MainActor
    func setUIDensity(_ density: UIDensity) {
        uiDensity = density
        UserDefaults.standard.set(density.rawValue, forKey: Self.uiDensityKey)
    }

    @MainActor
    func setArtworkShadow(_ enabled: Bool) {
        artworkShadow = enabled
        UserDefaults.standard.set(enabled, forKey: Self.artworkShadowKey)
    }

    @MainActor
    func setHighContrastLyrics(_ enabled: Bool) {
        highContrastLyrics = enabled
        UserDefaults.standard.set(enabled, forKey: Self.highContrastLyricsKey)
    }

    @MainActor
    func setCompactMiniPlayer(_ enabled: Bool) {
        compactMiniPlayer = enabled
        UserDefaults.standard.set(enabled, forKey: Self.compactMiniPlayerKey)
    }

    @MainActor
    func setAppIcon(_ option: AppIconOption) {
        selectedAppIcon = option
        UserDefaults.standard.set(option.rawValue, forKey: Self.appIconIDKey)
        UserDefaults.standard.set(option.displayName, forKey: Self.appIconNameKey)

        guard UIApplication.shared.supportsAlternateIcons else { return }
        let targetName = option.assetName
        guard UIApplication.shared.alternateIconName != targetName else { return }
        UIApplication.shared.setAlternateIconName(targetName) { error in
            guard error != nil else { return }
            Task { @MainActor in
                let actual = Self.resolvedAppIcon()
                AppearanceStore.shared.selectedAppIcon = actual
                UserDefaults.standard.set(actual.rawValue, forKey: Self.appIconIDKey)
                UserDefaults.standard.set(actual.displayName, forKey: Self.appIconNameKey)
            }
        }
    }

    @MainActor
    func resetToDefaults() {
        setThemeMode(.system)
        AccentStore.shared.select(.crimson)
        setAppIcon(.default)
        setArtworkCornerStyle(.rounded)
        setCardStyle(.glass)
        setBackdropBlurIntensity(0.7)
        setBackdropTintIntensity(0.6)
        setFontDesign(.system)
        setTextWeight(.regular)
        setUIDensity(.standard)
        setArtworkShadow(true)
        setHighContrastLyrics(false)
        setCompactMiniPlayer(false)

        let d = UserDefaults.standard
        d.set(true, forKey: "appearance.artworkColors")
        d.set(true, forKey: "player.animatedBackground")
        d.set(true, forKey: Haptics.enabledKey)
        d.set(MotionArtworkPreference.always.rawValue, forKey: MotionArtworkPreference.storageKey)
    }
}

extension Notification.Name {
    static let openTuneAccentChanged = Notification.Name("openTuneAccentChanged")
}

enum AppTheme {
    enum AccentPreset: String, CaseIterable, Identifiable, Codable, Sendable {
        case crimson
        case rose
        case coral
        case orange
        case amber
        case gold
        case lime
        case emerald
        case mint
        case teal
        case cyan
        case sky
        case blue
        case indigo
        case violet
        case purple
        case magenta
        case graphite

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .crimson: return String(localized: "Crimson")
            case .rose: return String(localized: "Rose")
            case .coral: return String(localized: "Coral")
            case .orange: return String(localized: "Orange")
            case .amber: return String(localized: "Amber")
            case .gold: return String(localized: "Gold")
            case .lime: return String(localized: "Lime")
            case .emerald: return String(localized: "Emerald")
            case .mint: return String(localized: "Mint")
            case .teal: return String(localized: "Teal")
            case .cyan: return String(localized: "Cyan")
            case .sky: return String(localized: "Sky")
            case .blue: return String(localized: "Blue")
            case .indigo: return String(localized: "Indigo")
            case .violet: return String(localized: "Violet")
            case .purple: return String(localized: "Purple")
            case .magenta: return String(localized: "Magenta")
            case .graphite: return String(localized: "Graphite")
            }
        }

        private var rgb: (red: CGFloat, green: CGFloat, blue: CGFloat) {
            switch self {
            case .crimson: return (1.0, 0.353, 0.396)
            case .rose: return (0.957, 0.247, 0.369)
            case .coral: return (1.0, 0.478, 0.380)
            case .orange: return (0.976, 0.451, 0.086)
            case .amber: return (0.961, 0.620, 0.043)
            case .gold: return (0.918, 0.702, 0.031)
            case .lime: return (0.518, 0.800, 0.086)
            case .emerald: return (0.133, 0.773, 0.490)
            case .mint: return (0.204, 0.827, 0.651)
            case .teal: return (0.078, 0.722, 0.651)
            case .cyan: return (0.024, 0.714, 0.831)
            case .sky: return (0.220, 0.741, 0.973)
            case .blue: return (0.231, 0.510, 0.965)
            case .indigo: return (0.388, 0.400, 0.945)
            case .violet: return (0.659, 0.333, 0.969)
            case .purple: return (0.576, 0.200, 0.918)
            case .magenta: return (0.851, 0.275, 0.937)
            case .graphite: return (0.557, 0.584, 0.627)
            }
        }

        var color: Color {
            Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
        }

        var textColor: Color {
            Color(uiColor: textUIColor)
        }

        var textUIColor: UIColor {
            UIColor { [rgb] traits in
                guard traits.userInterfaceStyle != .dark else {
                    return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
                }
                let k: CGFloat = 0.6
                return UIColor(red: rgb.red * k, green: rgb.green * k, blue: rgb.blue * k, alpha: 1)
            }
        }

        var uiColor: UIColor {
            UIColor(color)
        }
    }

    static let accentStorageKey = "appearance.accentPreset"

    static var currentPreset: AccentPreset {
        AccentStore.shared.preset
    }

    static var accent: Color {
        AccentStore.shared.activeColor
    }

    static var textAccent: Color {
        AccentStore.shared.activeTextColor
    }

    static let intelligenceColors: [Color] = [
        Color(red: 0.98, green: 0.58, blue: 0.24),
        Color(red: 0.94, green: 0.33, blue: 0.53),
        Color(red: 0.58, green: 0.42, blue: 0.96),
        Color(red: 0.26, green: 0.62, blue: 0.98),
    ]

    static var intelligenceGradient: LinearGradient {
        LinearGradient(colors: intelligenceColors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var background: Color {
        Color(.systemGroupedBackground)
    }
    static let secondaryBackground = Color(.secondarySystemGroupedBackground)
    static let card = Color(.secondarySystemGroupedBackground)
    static let elevatedSurface = Color(.tertiarySystemGroupedBackground)
    static let primaryText = Color(.label)
    static let subtle = Color(.secondaryLabel)
    static let tertiaryText = Color(.tertiaryLabel)
    static let separator = Color(.separator)

    static let destructive = Color.red
    static let success = Color.green

    static func adaptiveTint(from artworkColor: Color?, fallback: Color? = nil) -> Color {
        let base = artworkColor ?? fallback ?? accent
        return Color(uiColor: UIColor { traits in
            let resolved = UIColor(base).resolvedColor(with: traits)
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
                return resolved
            }
            func linearized(_ c: CGFloat) -> CGFloat {
                c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linearized(red) + 0.7152 * linearized(green) + 0.0722 * linearized(blue)
            let isDark = traits.userInterfaceStyle == .dark
            let unreadable = isDark ? luminance < 0.10 : luminance > 0.55
            guard unreadable else { return resolved }
            return UIColor(textAccent).resolvedColor(with: traits)
        })
    }
}

enum AppType {
    static let pageTitle = Font.largeTitle.weight(.bold)
    static let sectionHeading = Font.headline
    static let songTitle = Font.subheadline.weight(.semibold)
    static let artist = Font.caption
    static let metadata = Font.caption2
}

@MainActor
enum Haptics {
    static let enabledKey = "appearance.hapticsEnabled"

    private static let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private static let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    static var isEnabled: Bool {
        if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: enabledKey)
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard isEnabled else { return }
        if StyleKitRuntimeGate.isEnabled {
            SKHapticsEngine.shared.impact(style)
            return
        }
        switch style {
        case .light, .soft, .rigid: lightImpact.impactOccurred()
        case .medium: mediumImpact.impactOccurred()
        case .heavy: heavyImpact.impactOccurred()
        @unknown default: lightImpact.impactOccurred()
        }
    }

    static func selection() {
        guard isEnabled else { return }
        if StyleKitRuntimeGate.isEnabled {
            SKHapticsEngine.shared.selection()
        } else {
            selectionGenerator.selectionChanged()
        }
    }

    static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isEnabled else { return }
        if StyleKitRuntimeGate.isEnabled {
            SKHapticsEngine.shared.notification(type)
        } else {
            notificationGenerator.notificationOccurred(type)
        }
    }
}

extension View {
    @ViewBuilder
    func adaptiveAnimation<V: Equatable>(_ animation: Animation?, value: V, reduceMotion: Bool) -> some View {
        self.animation(reduceMotion ? nil : animation, value: value)
    }

    func withAccessibilityTraits<Content: View>(
        @ViewBuilder content: @escaping (_ reduceMotion: Bool, _ reduceTransparency: Bool, _ highContrast: Bool) -> Content
    ) -> some View {
        AccessibilityContextReader(content: content)
    }
}

private struct AccessibilityContextReader<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ViewBuilder let content: (_ reduceMotion: Bool, _ reduceTransparency: Bool, _ highContrast: Bool) -> Content

    var body: some View {
        content(reduceMotion, reduceTransparency, colorSchemeContrast == .increased)
    }
}

struct LiquidGlassModifier<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(tint ?? .clear, in: shape)
                .background(AppTheme.elevatedSurface, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(contrast == .increased ? 0.5 : 0.15), lineWidth: 1))
        } else if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            content
                .glassEffect(resolvedGlass, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(contrast == .increased ? 0.5 : 0.12), lineWidth: 1))
        }
    }

    @available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass = Glass.regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

struct LiquidGlassContainer<Content: View>: View {
    var spacing: CGFloat = AppSpacing.sm
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    func liquidGlass<S: Shape>(
        in shape: S = Capsule(),
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(LiquidGlassModifier(shape: shape, tint: tint, interactive: interactive))
    }

    @ViewBuilder
    func liquidGlassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
                    .tint(tint)
            } else {
                self.buttonStyle(.glass)
                    .tint(tint)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
                    .tint(tint)
            } else {
                self.buttonStyle(.bordered)
                    .tint(tint)
            }
        }
    }

    func bottomScrollClearance(_ amount: CGFloat = AppSpacing.lg) -> some View {
        self.contentMargins(.bottom, amount, for: .scrollContent)
    }
}

actor ArtworkColorExtractor {
    static let shared = ArtworkColorExtractor()

    nonisolated(unsafe) private let cache: NSCache<NSString, UIColor> = {
        let c = NSCache<NSString, UIColor>()
        c.countLimit = 150
        return c
    }()

    private var inFlight: [String: Task<Color?, Never>] = [:]

    nonisolated func cachedColor(for key: String) -> Color? {
        if let hit = cache.object(forKey: key as NSString) {
            return Color(uiColor: hit)
        }
        if let persisted = ArtworkCache.shared.cachedPaletteUIColor(for: key) {
            cache.setObject(persisted, forKey: key as NSString)
            return Color(uiColor: persisted)
        }
        return nil
    }

    nonisolated func purgeMemory() {
        cache.removeAllObjects()
    }

    func dominantColor(for image: UIImage, cacheKey: String) async -> Color? {
        if let hit = cachedColor(for: cacheKey) {
            return hit
        }
        if let existing = inFlight[cacheKey] {
            return await existing.value
        }

        let task = Task<Color?, Never> {
            let extracted = await Task.detached(priority: .utility) {
                Self.computeDominantUIColor(from: image)
            }.value

            if let extracted {
                cache.setObject(extracted, forKey: cacheKey as NSString)
                await ArtworkCache.shared.storePaletteUIColor(extracted, for: cacheKey)
                return Color(uiColor: extracted)
            }
            return nil
        }

        inFlight[cacheKey] = task
        let result = await task.value
        inFlight[cacheKey] = nil
        return result
    }

    func colorPlaylistViewBackdrop(_ coverURLs: [String]) async -> Color? {
        let urls = Array(coverURLs.prefix(4))
        guard !urls.isEmpty else { return nil }
        let key = urls.joined(separator: "|") + "|playlist-backdrop"
        if let cached = cachedColor(for: key) { return cached }
        var images: [UIImage] = []
        await withTaskGroup(of: UIImage?.self) { group in
            for string in urls {
                group.addTask {
                    guard let url = Optional(string).artworkAt(Art.row) else { return nil }
                    return await ArtworkCache.shared.image(for: url, maxPixelSize: Art.row, priority: .visibleContent)
                }
            }
            for await image in group { if let image { images.append(image) } }
        }
        guard !images.isEmpty else { return nil }
        let color = await Task.detached(priority: .utility) { Self.blendedTint(images) }.value
        guard let color else { return nil }
        cache.setObject(color, forKey: key as NSString)
        return Color(uiColor: color)
    }

    func playlistCoverColor(fileURL: URL) async -> Color? {
        let key = fileURL.path + "|\((try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0)|playlist-cover"
        if let cached = cachedColor(for: key) { return cached }
        let color = await Task.detached(priority: .utility) { () -> UIColor? in
            guard let image = UIImage(contentsOfFile: fileURL.path) else { return nil }
            return Self.blendedTint([image])
        }.value
        guard let color else { return nil }
        cache.setObject(color, forKey: key as NSString)
        return Color(uiColor: color)
    }

    nonisolated static func blendedTint(_ images: [UIImage]) -> UIColor? {
        let bins = 18
        var weight = [CGFloat](repeating: 0, count: bins)
        var red = [CGFloat](repeating: 0, count: bins)
        var green = [CGFloat](repeating: 0, count: bins)
        var blue = [CGFloat](repeating: 0, count: bins)
        var meanR: CGFloat = 0, meanG: CGFloat = 0, meanB: CGFloat = 0, meanCount: CGFloat = 0
        var vivid: CGFloat = 0
        for image in images {
            let pixels = sampledRGBPixels(from: image)
            guard !pixels.isEmpty else { continue }
            var imageWeights: [(bin: Int, w: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat)] = []
            var imageTotal: CGFloat = 0
            for pixel in pixels {
                meanR += pixel.r; meanG += pixel.g; meanB += pixel.b; meanCount += 1
                let color = UIColor(red: pixel.r, green: pixel.g, blue: pixel.b, alpha: 1)
                var h: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, a: CGFloat = 0
                guard color.getHue(&h, saturation: &sat, brightness: &bri, alpha: &a), bri > 0.1, bri < 0.98, sat > 0.12 else { continue }
                let w = sat * sat * (0.4 + bri)
                imageWeights.append((min(bins - 1, Int(h * CGFloat(bins))), w, pixel.r, pixel.g, pixel.b))
                imageTotal += w
            }
            guard imageTotal > 0 else { continue }
            vivid += min(1, imageTotal / CGFloat(pixels.count) * 4)
            for item in imageWeights {
                let share = item.w / imageTotal
                weight[item.bin] += share
                red[item.bin] += item.r * share
                green[item.bin] += item.g * share
                blue[item.bin] += item.b * share
            }
        }
        guard meanCount > 0 else { return nil }
        let neutral = UIColor(red: meanR / meanCount, green: meanG / meanCount, blue: meanB / meanCount, alpha: 1)
        guard vivid / CGFloat(max(images.count, 1)) > 0.08 else { return neutral }
        var best = 0
        var bestScore: CGFloat = -1
        for index in 0..<bins {
            let score = weight[index] + 0.5 * (weight[(index + bins - 1) % bins] + weight[(index + 1) % bins])
            if score > bestScore { bestScore = score; best = index }
        }
        var w: CGFloat = 0, r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        for offset in -1...1 {
            let index = (best + offset + bins) % bins
            let factor: CGFloat = offset == 0 ? 1 : 0.5
            w += weight[index] * factor
            r += red[index] * factor
            g += green[index] * factor
            b += blue[index] * factor
        }
        guard w > 0 else { return neutral }
        return UIColor(red: r / w, green: g / w, blue: b / w, alpha: 1)
    }

    func surfaceColor(forArtwork urlString: String?) async -> Color? {
        guard let url = urlString.artworkAt(Art.row) else { return nil }
        let key = url.absoluteString + "|player-surface"
        if let cached = cachedColor(for: key) { return cached }
        guard let image = await ArtworkCache.shared.image(for: url, maxPixelSize: Art.row, priority: .visibleContent) else {
            return nil
        }
        if let existing = inFlight[key] { return await existing.value }
        let task = Task<Color?, Never> {
            let color = await Task.detached(priority: .utility) {
                let pixels = Self.sampledRGBPixels(from: image)
                guard !pixels.isEmpty else { return nil as UIColor? }
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
                for pixel in pixels {
                    r += pixel.r
                    g += pixel.g
                    b += pixel.b
                }
                let count = CGFloat(pixels.count)
                return UIColor(red: r / count, green: g / count, blue: b / count, alpha: 1)
            }.value
            guard let color else { return nil }
            cache.setObject(color, forKey: key as NSString)
            return Color(uiColor: color)
        }
        inFlight[key] = task
        let color = await task.value
        inFlight[key] = nil
        return color
    }

    func secondaryColor(forArtwork urlString: String?) async -> Color? {
        guard let url = urlString.artworkAt(Art.row) else { return nil }
        let cacheKey = url.absoluteString + "|secondary"
        if let cached = cachedColor(for: cacheKey) { return cached }
        guard let image = await ArtworkCache.shared.image(for: url, maxPixelSize: Art.row, priority: .visibleContent) else { return nil }
        return await secondaryColor(for: image, cacheKey: cacheKey)
    }

    func secondaryColor(for image: UIImage, cacheKey: String) async -> Color? {
        if let hit = cachedColor(for: cacheKey) {
            return hit
        }
        if let existing = inFlight[cacheKey] {
            return await existing.value
        }

        let task = Task<Color?, Never> {
            let extracted = await Task.detached(priority: .utility) {
                let dominant = Self.computeDominantUIColor(from: image)
                return Self.computeSecondaryUIColor(from: image, excluding: dominant)
            }.value

            if let extracted {
                cache.setObject(extracted, forKey: cacheKey as NSString)
                await ArtworkCache.shared.storePaletteUIColor(extracted, for: cacheKey)
                return Color(uiColor: extracted)
            }
            return nil
        }

        inFlight[cacheKey] = task
        let result = await task.value
        inFlight[cacheKey] = nil
        return result
    }

    private nonisolated static func computeSecondaryUIColor(from image: UIImage, excluding dominant: UIColor?) -> UIColor? {
        let pixels = sampledRGBPixels(from: image)
        guard !pixels.isEmpty else { return nil }

        var dominantRGB: (CGFloat, CGFloat, CGFloat)?
        if let dominant {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            if dominant.getRed(&r, green: &g, blue: &b, alpha: &a) {
                dominantRGB = (r, g, b)
            }
        }

        var bestScore: CGFloat = -1
        var bestColor: UIColor?
        for (r, g, b) in pixels {
            if let d = dominantRGB {
                let dr = r - d.0, dg = g - d.1, db = b - d.2
                guard dr * dr + dg * dg + db * db > 0.09 else { continue }
            }

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let saturation = maxC > 0 ? (maxC - minC) / maxC : 0
            let brightness = maxC

            guard brightness > 0.22 && brightness < 0.95 else { continue }
            let score = saturation * 2.0 + (1.0 - abs(brightness - 0.6)) * 0.5
            if score > bestScore {
                bestScore = score
                bestColor = UIColor(red: r, green: g, blue: b, alpha: 1.0)
            }
        }

        guard let bestColor, bestScore > 0.35 else { return nil }
        return bestColor
    }

    private nonisolated static func computeDominantUIColor(from image: UIImage) -> UIColor? {
        let pixels = sampledRGBPixels(from: image)
        guard !pixels.isEmpty else { return nil }

        var bestScore: CGFloat = -1
        var bestColor: UIColor?
        var rSum: CGFloat = 0
        var gSum: CGFloat = 0
        var bSum: CGFloat = 0
        var count: CGFloat = 0

        for (r, g, b) in pixels {
            rSum += r
            gSum += g
            bSum += b
            count += 1

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let saturation = maxC > 0 ? (maxC - minC) / maxC : 0
            let brightness = maxC

            guard brightness > 0.22 && brightness < 0.95 else { continue }
            let score = saturation * 2.0 + (1.0 - abs(brightness - 0.6)) * 0.5
            if score > bestScore {
                bestScore = score
                bestColor = UIColor(red: r, green: g, blue: b, alpha: 1.0)
            }
        }

        if let bestColor, bestScore > 0.35 {
            return bestColor
        }
        guard count > 0 else { return nil }
        return UIColor(red: rSum / count, green: gSum / count, blue: bSum / count, alpha: 1.0)
    }

    private nonisolated static func sampledRGBPixels(from image: UIImage) -> [(r: CGFloat, g: CGFloat, b: CGFloat)] {
        guard let cgImage = image.cgImage else { return [] }

        let sampleSize = 24
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var bytes = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)

        guard let context = CGContext(
            data: &bytes,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return []
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        var pixels: [(r: CGFloat, g: CGFloat, b: CGFloat)] = []
        pixels.reserveCapacity(sampleSize * sampleSize)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let a = CGFloat(bytes[i + 3]) / 255.0
            guard a > 0.5 else { continue }
            pixels.append((
                r: CGFloat(bytes[i]) / 255.0,
                g: CGFloat(bytes[i + 1]) / 255.0,
                b: CGFloat(bytes[i + 2]) / 255.0
            ))
        }
        return pixels
    }
}

actor BlurredArtworkCache {
    static let shared = BlurredArtworkCache()

    nonisolated(unsafe) private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 24
        return c
    }()

    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    nonisolated func purgeMemory() {
        cache.removeAllObjects()
    }

    func image(for urlString: String?) async -> UIImage? {
        guard let url = urlString.artworkAt(Art.row) else { return nil }
        let key = url.absoluteString
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let existing = inFlight[key] { return await existing.value }

        let task = Task<UIImage?, Never> {
            guard let source = await ArtworkCache.shared.image(for: url, maxPixelSize: Art.row) else { return nil }
            return await Task.detached(priority: .userInitiated) { Self.blurred(source) }.value
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result { cache.setObject(result, forKey: key as NSString) }
        return result
    }

    private nonisolated static func blurred(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let side = 96
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        context.draw(cgImage, in: rect)
        guard let small = context.makeImage() else { return nil }
        let blurred = CIImage(cgImage: small)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 12)
            .cropped(to: rect)
        guard let output = ArtworkCache.sharedCIContext.createCGImage(blurred, from: rect) else { return nil }
        return UIImage(cgImage: output)
    }
}

struct ArtworkBackdrop: View {
    let tint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            AppTheme.background
            if let tint, !reduceTransparency {
                let tintScale = AppearanceStore.shared.backdropTintIntensity / 0.6
                let strength = (colorScheme == .dark ? 1.0 : 0.68) * tintScale
                LinearGradient(
                    stops: [
                        .init(color: tint.opacity(0.50 * strength), location: 0),
                        .init(color: tint.opacity(0.30 * strength), location: 0.35),
                        .init(color: tint.opacity(0.14 * strength), location: 0.7),
                        .init(color: tint.opacity(0.08 * strength), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.45), value: tint)
    }
}

private struct ArtworkBackdropModifier: ViewModifier {
    let artworkURL: String?
    @AppStorage("appearance.artworkColors") private var artworkColors = true
    @State private var tint: Color?

    func body(content: Content) -> some View {
        content
            .background { ArtworkBackdrop(tint: artworkColors ? tint : nil) }
            .task(id: artworkURL) { tint = await ArtworkColorExtractor.shared.dominantColor(forArtwork: artworkURL) }
    }
}

extension View {
    func artworkBackdrop(_ artworkURL: String?) -> some View {
        modifier(ArtworkBackdropModifier(artworkURL: artworkURL))
    }
}

extension ArtworkColorExtractor {
    func dominantColor(forArtwork urlString: String?) async -> Color? {
        guard let url = urlString.artworkAt(Art.row) else { return nil }
        if let cached = cachedColor(for: url.absoluteString) { return cached }
        guard let image = await ArtworkCache.shared.image(for: url, maxPixelSize: Art.row, priority: .visibleContent) else { return nil }
        return await dominantColor(for: image, cacheKey: url.absoluteString)
    }
}

struct StatePlaceholder: View {
    let systemImage: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(AppTheme.subtle)
                .accessibilityHidden(true)

            Text(LocalizedStringKey(title))
                .font(.headline)
                .foregroundStyle(AppTheme.primaryText)
                .multilineTextAlignment(.center)

            if let message, !message.isEmpty {
                Text(LocalizedStringKey(message))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
            }

            if let actionTitle, let action {
                Button(LocalizedStringKey(actionTitle), action: action)
                    .liquidGlassButton(prominent: true)
                    .padding(.top, AppSpacing.xxs)
            }
        }
        .padding(AppSpacing.xl)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}

struct LoadingState: View {
    var message: String?

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            ProgressView()
                .controlSize(.large)
                .tint(AppTheme.accent)
            if let message, !message.isEmpty {
                Text(LocalizedStringKey(message))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(AppSpacing.xl)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(LocalizedStringKey(message ?? "Loading"))
    }
}

struct EmptyState: View {
    var systemImage: String = "music.note.list"
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        StatePlaceholder(
            systemImage: systemImage,
            title: title,
            message: message,
            actionTitle: actionTitle,
            action: action
        )
    }
}

struct OfflineState: View {
    var title: String = "You're offline"
    var message: String = "Check your internet connection and try again."
    var retry: (() -> Void)?

    var body: some View {
        StatePlaceholder(
            systemImage: "wifi.slash",
            title: title,
            message: message,
            actionTitle: retry != nil ? "Try again" : nil,
            action: retry
        )
    }
}

struct ErrorState: View {
    var title: String = "Couldn't load"
    let message: String
    var retry: (() -> Void)?

    init(title: String = "Couldn't load", message: String, retry: (() -> Void)? = nil) {
        self.title = title
        self.message = message
        self.retry = retry
    }

    init(message: String, retry: (() -> Void)? = nil) {
        self.title = "Couldn't load"
        self.message = message
        self.retry = retry
    }

    var body: some View {
        StatePlaceholder(
            systemImage: "wifi.exclamationmark",
            title: title,
            message: message,
            actionTitle: retry != nil ? "Try again" : nil,
            action: retry
        )
    }
}

struct AppleIntelligenceGlyph: View {
    var size: CGFloat = 12

    var body: some View {
        Image(systemName: "apple.intelligence")
            .symbolRenderingMode(.multicolor)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(AppTheme.intelligenceGradient)
            .accessibilityHidden(true)
    }
}

struct AppleIntelligenceLabel: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            AppleIntelligenceGlyph()
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(AppTheme.intelligenceGradient)
    }
}

struct IntelligenceSymbol: View {
    var size: CGFloat = 20

    var body: some View {
        AppleIntelligenceGlyph(size: size)
    }
}

struct IntelligenceCardModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    var cornerRadius: CGFloat = AppRadius.xl

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .liquidGlass(in: shape)
            .overlay {
                shape
                    .strokeBorder(AppTheme.intelligenceGradient, lineWidth: 1)
                    .opacity(contrast == .increased ? 0.7 : 0.32)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func intelligenceCard(cornerRadius: CGFloat = AppRadius.xl) -> some View {
        modifier(IntelligenceCardModifier(cornerRadius: cornerRadius))
    }
}
