import Foundation

// MARK: - Built-in profiles

enum SKStyleRegistry {
    /// Built-in complete profiles. Built-ins are seeded into the document on
    /// first launch and are recoverable via `SKProfileManager.restoreBuiltIns`.
    static func builtInProfiles() -> [SKStyleProfile] {
        [defaultProfile, midnightDrive, karaokeNight, minimalLight, studioMonitor]
    }

    private static func make(
        _ id: String, _ name: String,
        lyrics: SKLyricsStyle,
        configure: (inout SKStyleProfile) -> Void = { _ in }
    ) -> SKStyleProfile {
        var p = SKStyleProfile(name: name)
        p.id = "builtin.\(id)"
        p.isBuiltIn = true
        p.lyrics = lyrics
        configure(&p)
        return p
    }

    static let defaultProfile = make("default", "Listenify", lyrics: SKLyricsPresets.default.style)

    static let midnightDrive = make("midnight", "Midnight Drive", lyrics: SKLyricsPresets.neon.style) { p in
        p.theme.preset = .amoled
        p.theme.darkMode = .dark
        p.theme.tokens.accentHex = "#4EF3FF"
        p.artwork.presentation = .blurred
        p.artwork.vignette = SKEffectParams(enabled: true, intensity: 0.4)
        p.motion.preset = .cinematic
        p.haptics.preset = .subtle
    }

    static let karaokeNight = make("karaoke", "Karaoke Night", lyrics: SKLyricsPresets.karaoke.style) { p in
        p.player.layout = .lyricsFocus
        p.theme.preset = .dark
        p.theme.darkMode = .dark
        p.haptics.preset = .expressive
        p.motion.preset = .snappy
    }

    static let minimalLight = make("minimal", "Minimal Light", lyrics: SKLyricsPresets.minimal.style) { p in
        p.theme.preset = .minimal
        p.theme.darkMode = .light
        p.player.layout = .minimal
        p.layout.densityScale = 1.1
        p.motion.preset = .minimal
        p.haptics.preset = .subtle
    }

    static let studioMonitor = make("studio", "Studio Monitor", lyrics: SKLyricsPresets.studio.style) { p in
        p.theme.preset = .monochrome
        p.player.layout = .studio
        p.player.controls.progressStyle = .waveform
        p.motion.preset = .static
        p.components.cardStyle = "solid"
    }
}
