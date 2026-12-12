import SwiftUI

// MARK: - Theme engine
//
// Applies the resolved theme to the app's real appearance stores. Accent and
// appearance mode write through to AccentStore / AppearanceStore so every
// existing view updates; extra semantic tokens are exposed through
// `SKThemeTokens` for StyleKit surfaces.

@MainActor
@Observable
final class SKThemeEngine {
    static let shared = SKThemeEngine()

    private(set) var current = SKThemeStyle()
    private var lastApplied: SKThemeStyle?

    private init() {}

    func apply(_ style: SKThemeStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style

        let appearance = AppearanceStore.shared
        let accent = AccentStore.shared

        // Preset → appearance mode + accent + surface defaults.
        applyPreset(style.preset, style: style)

        // Explicit color scheme always wins over the preset's implied mode.
        if style.darkMode != appearance.themeMode {
            appearance.setThemeMode(style.darkMode)
        }

        // Accent: custom hex > named preset > artwork-derived flag.
        let tokens = style.tokens
        if tokens.artworkDerived {
            if !accent.matchSongColor { accent.setMatchSongColor(true) }
        } else if let hex = tokens.accentHex,
                  let rgb = SKColorParser.rgbComponents(from: hex) {
            let color = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
            accent.selectCustomColor(color)
        } else if let presetName = tokens.accentPreset,
                  let preset = AppTheme.AccentPreset(rawValue: presetName),
                  accent.preset != preset || accent.useCustomColor {
            accent.select(preset)
        }
    }

    private func applyPreset(_ preset: SKThemePreset, style: SKThemeStyle) {
        let appearance = AppearanceStore.shared
        let accent = AccentStore.shared
        switch preset {
        case .system:
            break
        case .light:
            appearance.setThemeMode(.light)
        case .dark, .amoled, .midnight, .liquid, .aurora, .ocean, .forest,
             .sunset, .monochrome, .retro, .cinematic, .adaptive:
            appearance.setThemeMode(.dark)
        case .minimal:
            break
        }
        switch preset {
        case .amoled, .midnight:
            if accent.preset != .blue && !accent.useCustomColor { accent.select(.blue) }
        case .aurora:
            if accent.preset != .mint && !accent.useCustomColor { accent.select(.mint) }
        case .ocean:
            if accent.preset != .teal && !accent.useCustomColor { accent.select(.teal) }
        case .forest:
            if accent.preset != .emerald && !accent.useCustomColor { accent.select(.emerald) }
        case .sunset:
            if accent.preset != .coral && !accent.useCustomColor { accent.select(.coral) }
        case .retro:
            if accent.preset != .amber && !accent.useCustomColor { accent.select(.amber) }
        case .monochrome, .minimal:
            if accent.preset != .graphite && !accent.useCustomColor { accent.select(.graphite) }
        default:
            break
        }
        _ = style
    }

    // MARK: Semantic token accessors (StyleKit surfaces + opt-in views)

    func accent(for scheme: SKColorScheme) -> Color {
        if let hex = current.tokens(for: scheme).accentHex {
            return SKColorParser.color(from: hex)
        }
        return AppTheme.accent
    }

    func background(for scheme: SKColorScheme) -> Color {
        let tokens = current.tokens(for: scheme)
        if tokens.gradientBackground {
            return SKColorParser.color(from: tokens.gradientStartHex)
        }
        if let hex = tokens.backgroundHex {
            return SKColorParser.color(from: hex)
        }
        return AppTheme.background
    }

    func surface(for scheme: SKColorScheme) -> Color {
        if let hex = current.tokens(for: scheme).surfaceHex {
            return SKColorParser.color(from: hex)
        }
        return AppTheme.secondaryBackground
    }

    func primaryText(for scheme: SKColorScheme) -> Color {
        if let hex = current.tokens(for: scheme).primaryTextHex {
            return SKColorParser.color(from: hex)
        }
        return AppTheme.primaryText
    }

    func cornerRadius(_ base: CGFloat, for scheme: SKColorScheme) -> CGFloat {
        base * current.tokens(for: scheme).cornerRadiusScale
    }
}


