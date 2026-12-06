import Foundation
import OpenTuneCore
import SwiftUI

@MainActor
final class MacSettingsStore: ObservableObject {
    enum Keys {
        static let animatedBackground = "player.animatedBackground"
        static let autoplay = "player.autoplay"
        static let playbackSpeed = "player.speed"
        static let colorScheme = "appearance.colorScheme"
        static let accent = "appearance.accent"
        static let accentPreset = "appearance.accentPreset"
        static let syncSettingsEnabled = "sync.settingsEnabled"
        static let sharePresence = "sync.sharePresence"
        static let losslessAudio = "player.losslessAudio"
        static let dolbyAtmos = "player.dolbyAtmos"
        static let spatialAudio = "player.spatialAudio"
        static let audioLevel = "player.audioLevel"
    }

    @AppStorage(Keys.animatedBackground) var animatedBackground: Bool = true {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.autoplay) var autoplay: Bool = true {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.playbackSpeed) var playbackSpeed: Double = 1.0 {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.colorScheme) var colorScheme: String = "system" {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.accent) var accent: String = "rose" {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.syncSettingsEnabled) var syncSettingsEnabled: Bool = true {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.sharePresence) var sharePresence: Bool = true {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.losslessAudio) var losslessAudio: Bool = false {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.dolbyAtmos) var dolbyAtmos: Bool = false {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.spatialAudio) var spatialAudio: Bool = false {
        willSet { objectWillChange.send() }
    }

    @AppStorage(Keys.audioLevel) var audioLevel: AudioLevel = .low {
        willSet { objectWillChange.send() }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.accent) == nil,
           let preset = defaults.string(forKey: Keys.accentPreset),
           !preset.isEmpty {
            defaults.set(preset, forKey: Keys.accent)
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch colorScheme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    func makeBackupSnapshot() -> BackupSettingsSnapshot {
        let clampedSpeed = min(max(playbackSpeed, BackupSettingsSnapshot.Playback.speedRange.lowerBound), BackupSettingsSnapshot.Playback.speedRange.upperBound)
        return BackupSettingsSnapshot(
            playback: BackupSettingsSnapshot.Playback(
                speed: clampedSpeed,
                autoplay: autoplay,
                animatedBackground: animatedBackground
            ),
            appearance: BackupSettingsSnapshot.Appearance(
                colorScheme: colorScheme,
                accentPreset: accent
            )
        )
    }

    func applyBackupSnapshot(_ snapshot: BackupSettingsSnapshot) {
        if let speed = snapshot.playback.speed {
            playbackSpeed = min(
                max(speed, BackupSettingsSnapshot.Playback.speedRange.lowerBound),
                BackupSettingsSnapshot.Playback.speedRange.upperBound
            )
        }
        if let remoteAutoplay = snapshot.playback.autoplay {
            autoplay = remoteAutoplay
        }
        if let remoteAnimatedBg = snapshot.playback.animatedBackground {
            animatedBackground = remoteAnimatedBg
        }
        if let scheme = snapshot.appearance.colorScheme,
           BackupSettingsSnapshot.Appearance.colorSchemes.contains(scheme) {
            colorScheme = scheme
        }
        if let preset = snapshot.appearance.accentPreset, !preset.isEmpty {
            accent = preset
            defaults.set(preset, forKey: Keys.accentPreset)
        }
    }
}
