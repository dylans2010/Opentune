import AdKit
import Foundation
import OpenTuneCore
#if canImport(UIKit)
import UIKit
#endif

/// Bridges Listenify's existing feature flags, playback state and privacy facts
/// into AdKit. All advertising decisions stay inside AdKit; this type only
/// supplies host facts and starts configuration at launch.
@MainActor
final class AdKitListenifyBridge {
    static let shared = AdKitListenifyBridge()

    private weak var player: Player?
    private var flagsObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private var isStarted = false

    private init() {}

    // MARK: - Lifecycle

    func start(player: Player, library: Library) {
        guard !isStarted else { return }
        isStarted = true
        self.player = player
        AKAdPlaybackCoordinator.shared.host = player

        AKAdManager.shared.onRemoteRefreshRequest = { [weak self] in
            await FeatureFlags.refreshRemoteFlags()
            await self?.configureFromFlags()
        }

        flagsObserver = NotificationCenter.default.addObserver(
            forName: .featureFlagsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.featureFlagsDidChange()
            }
        }

        #if canImport(UIKit) && os(iOS)
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.appDidBecomeActive()
            }
        }
        #endif

        Task { @MainActor [weak self] in
            await self?.configureFromFlags()
        }
    }

    func stop() {
        if let flagsObserver {
            NotificationCenter.default.removeObserver(flagsObserver)
            self.flagsObserver = nil
        }
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
            self.foregroundObserver = nil
        }
        AKAdManager.shared.onRemoteRefreshRequest = nil
        AKAdPlaybackCoordinator.shared.host = nil
        isStarted = false
    }

    /// Retries Google's consent check once the UI exists and is active. UMP
    /// presents its form only when Google requires it; ATT is never automatic.
    private func appDidBecomeActive() {
        Task { @MainActor [weak self] in
            guard self != nil, AKAdManager.shared.isEnabled else { return }
            await AKAdManager.shared.refreshConsent(from: nil)
            await AKAdManager.shared.schedulePreload(placement: .home, type: .native)
        }
    }

    private func featureFlagsDidChange() {
        Task { @MainActor [weak self] in
            await self?.configureFromFlags()
        }
    }

    private func configureFromFlags() async {
        let manager = AKAdManager.shared
        let flags = currentFeatureFlagSnapshot()
        let context = makeHostContext()
        let base = makeBaseConfiguration()
        await manager.configure(
            baseConfiguration: base,
            featureFlags: flags,
            hostEligibilityContext: context
        )
        // Consent is refreshed only when advertising is enabled. This never
        // prompts for ATT automatically; Google's UMP form appears only when
        // Google requires it and a presenter is supplied.
        if manager.isEnabled {
            await manager.refreshConsent(from: nil)
            // Preload only when advertising is enabled. The engine enforces
            // frequency, cooldown, eligibility and kill-switch rules.
            await manager.schedulePreload(placement: .home, type: .native)
        }
    }

    // MARK: - Remote feature flags

    private func currentFeatureFlagSnapshot() -> AKFeatureFlagSnapshot {
        let frequencyRaw = (FeatureFlags.effectiveValue(forKeyPath: FeatureFlags.adKitFrequency) as? String) ?? "disabled"
        let providerRaw = (FeatureFlags.effectiveValue(forKeyPath: FeatureFlags.adKitProvider) as? String) ?? "automatic"
        return AKFeatureFlagSnapshot(
            // `showAds` is the master ad switch: when it is off, no ads show.
            isEnabled: FeatureFlags.isEnabled(FeatureFlags.showAds) && FeatureFlags.isEnabled(FeatureFlags.adKit),
            nativeAdsEnabled: FeatureFlags.isEnabled(FeatureFlags.adKitNativeAds),
            bannerAdsEnabled: FeatureFlags.isEnabled(FeatureFlags.adKitBannerAds),
            audioAdsEnabled: FeatureFlags.isEnabled(FeatureFlags.adKitAudioAds),
            videoAdsEnabled: FeatureFlags.isEnabled(FeatureFlags.adKitVideoAds),
            rewardedAdsEnabled: FeatureFlags.isEnabled(FeatureFlags.adKitRewardedAds),
            sponsoredContentEnabled: FeatureFlags.isEnabled(FeatureFlags.adKitSponsoredContent),
            interstitialAdsEnabled: FeatureFlags.isEnabled(FeatureFlags.adKitInterstitialAds),
            frequencyPreset: AKAdFrequencyPreset(rawValue: frequencyRaw) ?? .disabled,
            providerPreference: AKAdProviderPreference(rawValue: providerRaw) ?? .automatic,
            emergencyKillSwitch: FeatureFlags.isEnabled(FeatureFlags.adKitEmergencyKillSwitch)
        )
    }

    // MARK: - Base configuration

    private func makeBaseConfiguration() -> AKAdConfiguration {
        #if DEBUG
        let environment: AKAdEnvironment = .debug
        #else
        let environment: AKAdEnvironment = .production
        #endif
        let info = Bundle.main.infoDictionary ?? [:]
        func infoString(_ key: String) -> String {
            (info[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func resolvedInfoValue(_ key: String) -> String {
            let value = infoString(key)
            return value.contains("$(") ? "" : value
        }

        var units = AKAdUnitIdentifiers(
            applicationID: resolvedInfoValue("GADApplicationIdentifier"),
            native: resolvedInfoValue("ADKITAdMobNativeUnitID"),
            banner: resolvedInfoValue("ADKITAdMobBannerUnitID"),
            rewarded: resolvedInfoValue("ADKITAdMobRewardedUnitID"),
            interstitial: resolvedInfoValue("ADKITAdMobInterstitialUnitID")
        )
        var configuration = AKAdConfiguration.productionDefault(environment: environment)
        #if DEBUG
        // Google's official demo identifiers are used during development when
        // build configuration did not resolve. Never used in release builds.
        if units.isEmpty {
            units = .googleTest
        }
        configuration.testMode = true
        #else
        // Production identifiers come only from build configuration/Info.plist.
        // Missing identifiers leave Google AdMob invalid and fail closed.
        configuration.testMode = false
        #endif
        configuration.adUnitIdentifiers = units
        configuration.allowPersonalizedAds = false
        configuration.allowAutomaticTrackingPrompt = false
        configuration.audioAdNormalizedVolume = 0.85
        configuration.audioAdTimeoutSeconds = 15
        return configuration
    }

    // MARK: - Host eligibility context

    private func makeHostContext() -> AKAdEligibilityContext {
        let song = player?.current
        let source: AKAdContentSource
        if let song {
            source = song.isLocalTrack ? .localUserFile : .youtubeMusicStream
        } else {
            // Browsing surfaces are first-party application functionality.
            source = .firstParty
        }

        let djActive = DJSession.shared.isActive
        let radioActive = RadioPlaybackManager.shared.isActive
        let excludedName: String? = djActive ? "DJ" : (radioActive ? "Radio" : nil)

        var isForeground = true
        var isCarPlay = false
        #if canImport(UIKit) && os(iOS)
        isForeground = UIApplication.shared.applicationState == .active
        // CarPlay's scene role lives in the CarPlay framework; match its
        // documented raw value so this file stays free of CarPlay imports.
        isCarPlay = UIApplication.shared.connectedScenes.contains(where: { scene -> Bool in
            scene.session.role.rawValue == "CPTemplateApplicationSceneSessionRoleApplication"
        })
        #endif

        return AKAdEligibilityContext(
            // Listenify has no paid subscription tier today; free listeners are
            // eligible only when licensing and consent requirements pass.
            subscriptionStatus: .free,
            contentSource: source,
            isForeground: isForeground,
            isCarPlayActive: isCarPlay,
            isAppleMusicActive: false,
            isExcludedPlaybackModeActive: djActive || radioActive,
            excludedPlaybackModeName: excludedName,
            consentStatus: .unknown,
            trackingStatus: .unavailable,
            requiresConsentForProvider: true
        )
    }

    /// Recomputes host eligibility facts (playback source, mode, CarPlay,
    /// foreground state) and hands them to AdKit.
    func refreshHostContext() async {
        await AKAdManager.shared.updateHostEligibilityContext(makeHostContext())
    }

    // MARK: - Playback integration

    /// Counted music plays advance AdKit's "songs between audio ads" counter.
    /// Advertisement playback never calls this.
    func noteSongPlayed() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let context = self.makeHostContext()
            await AKAdManager.shared.updateHostEligibilityContext(context)
            await AKAdManager.shared.noteSongPlayed()
        }
    }

    /// Called by `Player.advanceAfterTrackEnd()` before advancing the queue.
    /// Returns true when AdKit takes over the transition. Audio ads are only
    /// considered at a track boundary and only for independently licensed,
    /// monetizable content; current third-party streams and local files fail
    /// closed, so normal playback continues immediately.
    func beginTrackBoundaryInterceptionIfNeeded(resume: @escaping @MainActor () -> Void) -> Bool {
        let manager = AKAdManager.shared
        guard manager.isEnabled,
              manager.isAdTypeEnabled(.audio),
              !AKAdPlaybackCoordinator.shared.isPlayingAd else {
            return false
        }
        let context = makeHostContext()
        let playbackContext = AKAdPlaybackEligibilityContext(
            isAtTrackBoundary: true,
            isForeground: context.isForeground,
            isCarPlayActive: context.isCarPlayActive,
            isExcludedModeActive: context.isExcludedPlaybackModeActive,
            excludedModeName: context.excludedPlaybackModeName,
            contentSource: context.contentSource,
            isAppleMusicActive: context.isAppleMusicActive,
            isAdAlreadyPlaying: AKAdPlaybackCoordinator.shared.isPlayingAd
        )
        guard AKAdPlaybackEligibility.evaluate(playbackContext).isEligible else {
            return false
        }

        Task { @MainActor [weak self] in
            guard let self else {
                resume()
                return
            }
            await manager.updateHostEligibilityContext(self.makeHostContext())
            let response = await manager.requestAd(placement: .playbackTransition, type: .audio)
            if let response {
                // The queue advances through resume(), so do not also resume
                // the finished track inside the host restore step.
                _ = await AKAdPlaybackCoordinator.shared.playAudioAd(
                    response: response,
                    resumeHostAfterRestore: false
                )
            }
            resume()
        }
        return true
    }
}
