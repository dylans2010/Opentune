import Combine
import OpenTuneCore
import SwiftUI
import UIKit

// MARK: - StyleKit host
//
// Glue between StyleKit and the running app: feeds the resolver's context from
// the live Player, installs the audio bridge (Player.audioEffects / loudness /
// transitions / effectsBypassed), registers persisted fonts, and refreshes the
// artwork-derived color on track change.

@MainActor
@Observable
final class SKStyleKitHost {
    static let shared = SKStyleKitHost()

    private var started = false
    private var cancellables: Set<AnyCancellable> = []
    private weak var player: Player?

    private init() {
        // Runtime flag enforcement: a disabled StylesConfig flag detaches every
        // observer and reverts applied styling; re-enabling starts again.
        NotificationCenter.default.addObserver(
            forName: .featureFlagsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reconcileFlagState() }
        }
    }

    private func reconcileFlagState() {
        if FeatureFlags.isEnabled(FeatureFlags.stylesConfig) {
            if !started, let player {
                start(player: player)
            }
        } else {
            stop()
        }
    }

    func start(player: Player) {
        // Keep the player reference even while the flag is off so a runtime
        // enable can still start the engines.
        self.player = player
        // Feature flag off: no engines start, nothing is applied, and no
        // document is created — StyleKit is completely inert.
        guard FeatureFlags.isEnabled(FeatureFlags.stylesConfig) else { return }
        guard !started else { return }
        started = true
        SKStyleManager.shared.setSuspended(false)

        installHooks(player: player)

        if SKRecoveryManager.shared.shouldRecover() {
            // The store already fell back to last-known-good on load.
        }
        SKStyleManager.shared.start()
        SKTypographyEngine.shared.registerPersistedFonts(SKStyleManager.shared.resolved.typography.customFonts)
        SKAccessibilityEngine.shared.start()
        SKAutomationEngine.shared.start()

        // Track changes feed the adaptive context.
        player.$queueState
            .map { $0.current?.videoId }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshTrackContext()
                }
            }
            .store(in: &cancellables)

        player.$isPlaying
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { playing in
                SKStyleManager.shared.updateContext { $0.isPlaying = playing }
            }
            .store(in: &cancellables)

        // System signals the resolver tests.
        NotificationCenter.default.publisher(for: Notification.Name("NSProcessInfoPowerStateDidChangeNotification"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshSystemContext() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshSystemContext() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)
            .sink { [weak self] _ in self?.refreshSystemContext() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIScreen.brightnessDidChangeNotification)
            .sink { [weak self] _ in self?.refreshAppearanceContext() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)
            .sink { [weak self] _ in self?.refreshAppearanceContext() }
            .store(in: &cancellables)

        refreshTrackContext()
        refreshSystemContext()
        refreshAppearanceContext()
    }

    /// Detaches every context feed and engine, then applies the default style
    /// so all StyleKit-injected presentation is reverted. The user's stored
    /// style document is untouched.
    func stop() {
        guard started else { return }
        started = false
        cancellables.removeAll()
        SKAutomationEngine.shared.stop()
        SKAccessibilityEngine.shared.stop()
        SKStyleManager.shared.setSuspended(true)
    }

    // MARK: Context feeding

    private func refreshTrackContext() {
        SKStyleManager.shared.refreshArtworkColor()
        guard let song = player?.current else {
            SKStyleManager.shared.updateContext { ctx in
                ctx.songID = nil; ctx.songTitle = nil; ctx.artist = nil
                ctx.album = nil; ctx.genre = nil; ctx.durationSeconds = nil
            }
            return
        }
        SKStyleManager.shared.updateContext { ctx in
            ctx.songID = song.videoId
            ctx.songTitle = song.title
            ctx.artist = song.artist
            ctx.album = song.albumName
            ctx.genre = song.genre
            ctx.durationSeconds = Double(song.durationMs) / 1000
        }
        Task { @MainActor in
            if let color = await ArtworkColorExtractor.shared.dominantColor(forArtwork: song.thumbnailUrl) {
                SKStyleManager.shared.updateContext { ctx in
                    ctx.artworkDominantHex = SKColorParser.hexString(from: color)
                }
            }
        }
        SKAdaptiveEngine.shared.evaluate(
            context: SKStyleManager.shared.context,
            rules: SKStyleManager.shared.automationRules,
            manualOverride: false
        )
    }

    private func refreshSystemContext() {
        let info = ProcessInfo.processInfo
        UIDevice.current.isBatteryMonitoringEnabled = true
        SKStyleManager.shared.updateContext { ctx in
            ctx.lowPowerMode = info.isLowPowerModeEnabled
            ctx.thermalState = info.thermalState.rawValue
            ctx.batteryLevel = UIDevice.current.batteryLevel
        }
        SKPerformanceEngine.shared.applyPolicy(
            animatesDecorations: AppPerformanceSystem.shared.rendering.policy.animatesDecorations,
            lowPower: info.isLowPowerModeEnabled,
            thermalFairOrWorse: info.thermalState != .nominal
        )
    }

    private func refreshAppearanceContext() {
        let dark = UITraitCollection.current.userInterfaceStyle == .dark
        let landscape = UIDevice.current.orientation.isLandscape
        SKStyleManager.shared.updateContext { ctx in
            ctx.isDarkAppearance = dark
            ctx.isLandscape = landscape
        }
    }

    // MARK: Hooks

    private func installHooks(player: Player) {
        var hooks = SKApplyHooks()

        hooks.applyAudioProfile = { [weak player] config in
            guard let player else { return }
            // Map onto the real playback profile — AudioExperienceKit remains
            // the DSP authority; these are the player's own effect controls.
            var effects = player.audioEffects
            var changed = false
            if let bass = config.bass, effects.bassDb != Float(bass) {
                effects.bassDb = Float(bass); changed = true
            }
            if let treble = config.treble, effects.trebleDb != Float(treble) {
                effects.trebleDb = Float(treble); changed = true
            }
            if let mid = config.midrange, effects.vocalPresenceDb != Float(mid) {
                effects.vocalPresenceDb = Float(mid); changed = true
            }
            if let preamp = config.preampGain, effects.preampDb != Float(preamp) {
                effects.preampDb = Float(preamp); changed = true
            }
            if let balance = config.stereoBalance, effects.balance != Float(balance) {
                effects.balance = Float(balance); changed = true
            }
            if let width = config.stereoWidth, effects.stereoWidth != Float(width) {
                effects.stereoWidth = Float(width); changed = true
            }
            if changed { player.audioEffects = effects.clamped() }

            if let norm = config.loudnessNormalization, player.loudness.isEnabled != norm {
                player.loudness.isEnabled = norm
            }
            if let crossfade = config.crossfadeSeconds,
               player.transitionProfile.crossfadeDuration != crossfade {
                var profile = player.transitionProfile
                profile.crossfadeDuration = crossfade
                player.transitionProfile = profile
            }
            if let gapless = config.gapless, player.transitionProfile.gapless != gapless {
                var profile = player.transitionProfile
                profile.gapless = gapless
                player.transitionProfile = profile
            }
            if let bypass = config.effectsBypassed, player.effectsBypassed != bypass {
                player.effectsBypassed = bypass
            }
        }

        hooks.artworkColor = { [weak player] in
            guard let url = player?.current?.thumbnailUrl else { return nil }
            return await ArtworkColorExtractor.shared.dominantColor(forArtwork: url)
        }

        hooks.registerFonts = { fonts in
            SKTypographyEngine.shared.registerPersistedFonts(fonts)
        }

        SKStyleManager.shared.hooks = hooks
    }
}
