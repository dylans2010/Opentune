import Foundation
import OpenTuneCore
import SwiftUI

// MARK: - Migration manager
//
// One-time seeding of the active profile from the user's *existing* settings
// so nothing they already chose is lost: lyrics customization, accent,
// appearance toggles, haptics, and layout prefs all flow into the document.

@MainActor
final class SKMigrationManager {
    static let shared = SKMigrationManager()

    private static let migratedKey = "stylekit.migrated.v1"

    private init() {}

    func migrateIfNeeded(into manager: SKStyleManager) {
        let d = UserDefaults.standard
        guard !d.bool(forKey: Self.migratedKey) else { return }
        d.set(true, forKey: Self.migratedKey)

        guard let activeID = manager.document.activeProfileID,
              manager.profile(id: activeID) != nil else { return }

        // Built-ins are restored to their shipped values on every launch, so
        // the seeded style must live on a user-owned copy — otherwise the
        // user's existing choices would revert on the next start.
        if manager.profile(id: activeID)?.isBuiltIn == true,
           let copy = manager.duplicateProfile(id: activeID, name: String(localized: "My Listenify")) {
            manager.applyProfile(id: copy.id)
        }

        // Seed the active profile from the existing user choices.
        manager.editActiveCategory(.lyrics) { profile in
            profile.lyrics = Self.lyricsFromExisting()
        }
        manager.editActiveCategory(.theme) { profile in
            profile.theme = Self.themeFromExisting()
        }
        manager.editActiveCategory(.haptics) { profile in
            profile.haptics = Self.hapticsFromExisting()
        }
        manager.editActiveCategory(.layout) { profile in
            profile.layout = Self.layoutFromExisting()
        }
        manager.editActiveCategory(.typography) { profile in
            profile.typography = Self.typographyFromExisting()
        }
        manager.editActiveCategory(.artwork) { profile in
            profile.artwork = Self.artworkFromExisting()
        }
    }

    // MARK: Existing-setting readers

    private static func lyricsFromExisting() -> SKLyricsStyle {
        var style = SKLyricsStyle()
        let c = LyricCustomizationStore.shared.value
        style.typography.activeSizeScale = c.textSize
        style.typography.inactiveSizeScale = c.otherLineSizes
        style.typography.primary.lineSpacing = c.lineSpacing
        switch c.alignment {
        case .leading: style.typography.alignment = .leading
        case .center: style.typography.alignment = .center
        case .trailing: style.typography.alignment = .trailing
        }
        style.layout.inactiveBlur = c.blur
        style.animation.movementDistance = c.wordLift
        if c.glow > 0.05 {
            style.effects.neonGlow = SKEffectParams(enabled: true, intensity: c.glow)
        }
        return style
    }

    private static func themeFromExisting() -> SKThemeStyle {
        var style = SKThemeStyle()
        let accent = AccentStore.shared
        let appearance = AppearanceStore.shared
        style.darkMode = appearance.themeMode
        if accent.matchSongColor {
            style.tokens.artworkDerived = true
        } else if accent.useCustomColor {
            style.tokens.accentHex = accent.customHex
        } else {
            style.tokens.accentPreset = accent.preset.rawValue
        }
        return style
    }

    private static func hapticsFromExisting() -> SKHapticsStyle {
        var style = SKHapticsStyle()
        style.globalEnabled = Haptics.isEnabled
        style.preset = Haptics.isEnabled ? .system : .disabled
        return style
    }

    private static func layoutFromExisting() -> SKLayoutStyle {
        var style = SKLayoutStyle()
        let d = UserDefaults.standard
        style.libraryPresentation = d.bool(forKey: "library.layoutGrid") ? .grid : .list
        style.showTabLabels = d.object(forKey: AppearanceStore.showTabLabelsKey) as? Bool ?? true
        style.compactMiniPlayer = AppearanceStore.shared.compactMiniPlayer
        style.densityScale = switch AppearanceStore.shared.uiDensity {
        case .compact: 0.85
        case .standard: 1.0
        case .spacious: 1.15
        }
        return style
    }

    private static func typographyFromExisting() -> SKTypographyStyle {
        var style = SKTypographyStyle()
        let d = UserDefaults.standard
        switch d.string(forKey: "appearance.font") ?? "system" {
        case "rounded": style.base.design = .rounded
        case "serif": style.base.design = .serif
        case "monospaced": style.base.design = .monospaced
        default: style.base.design = .system
        }
        switch d.string(forKey: "appearance.weight") ?? "regular" {
        case "medium": style.base.weight = .medium
        case "bold": style.base.weight = .bold
        default: style.base.weight = .regular
        }
        return style
    }

    private static func artworkFromExisting() -> SKArtworkStyle {
        var style = SKArtworkStyle()
        let d = UserDefaults.standard
        let animated = d.object(forKey: "player.animatedBackground") as? Bool ?? true
        style.presentation = animated ? .blurred : .static
        return style
    }
}
