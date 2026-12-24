import XCTest
@testable import AdKit

@MainActor
private final class FakePlaybackHost: AKAdPlaybackHost {
    let snapshot = AKAdHostPlaybackSnapshot(wasPlaying: true, position: 42, trackIdentifier: "track-1")
    var events: [String] = []
    var restoreResumeFlags: [Bool] = []

    func suspendPlaybackForAdvertisement() -> AKAdHostPlaybackSnapshot {
        events.append("suspend")
        return snapshot
    }

    func restorePlaybackAfterAdvertisement(_ snapshot: AKAdHostPlaybackSnapshot, resume: Bool) {
        restoreResumeFlags.append(resume)
        events.append("restore-\(Int(snapshot.position))-\(snapshot.trackIdentifier ?? "none")")
    }

    func setMusicRemoteCommandsEnabled(_ enabled: Bool) {
        events.append("remote-\(enabled)")
    }

    func publishNowPlayingMetadataForRestoredPlayback() {
        events.append("nowPlaying")
    }
}

@MainActor
private final class FakeAudioAdPlayer: AKAudioAdPlaying {
    var outcome: AKAudioAdPlaybackOutcome = .completed
    private(set) var playedCreatives: [AKAdCreative] = []
    private(set) var cancelCount = 0
    private(set) var skipCount = 0

    func play(
        creative: AKAdCreative,
        timeout: TimeInterval,
        onProgress: @escaping @MainActor @Sendable (TimeInterval, TimeInterval) -> Void
    ) async -> AKAudioAdPlaybackOutcome {
        playedCreatives.append(creative)
        onProgress(1, 2)
        return outcome
    }

    func cancel() async {
        cancelCount += 1
    }

    func stop() async {}

    func skip() async {
        skipCount += 1
    }
}

final class PlaybackAndDebugTests: XCTestCase {
    private func audioResponse(duration: Double = 2) -> AKAdResponse {
        let now = TestFixtures.start
        return AKAdResponse(
            requestID: UUID(),
            providerID: AKAdProviderIdentifier.mock,
            placement: .playbackTransition,
            adType: .audio,
            creative: AKAdCreative(
                advertiserName: "Test Audio Advertiser",
                headline: "Test Audio",
                durationSeconds: duration,
                isTest: true
            ),
            loadedAt: now,
            expiresAt: now.addingTimeInterval(3600),
            isTestAd: true
        )
    }

    // MARK: - Playback eligibility

    func testAudioAdsOnlyAllowedAtEligibleTrackBoundaries() {
        let eligible = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(isAtTrackBoundary: true, contentSource: .independentlyLicensed)
        )
        XCTAssertTrue(eligible.isEligible)

        let midSong = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(isAtTrackBoundary: false, contentSource: .independentlyLicensed)
        )
        XCTAssertFalse(midSong.isEligible)
        XCTAssertEqual(midSong.reason, .ineligiblePlayback)

        let alreadyPlaying = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(isAtTrackBoundary: true, contentSource: .independentlyLicensed, isAdAlreadyPlaying: true)
        )
        XCTAssertFalse(alreadyPlaying.isEligible)

        let background = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(isAtTrackBoundary: true, isForeground: false, contentSource: .independentlyLicensed)
        )
        XCTAssertFalse(background.isEligible)

        let carPlay = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(isAtTrackBoundary: true, isCarPlayActive: true, contentSource: .independentlyLicensed)
        )
        XCTAssertFalse(carPlay.isEligible)
        XCTAssertEqual(carPlay.reason, .prohibitedSurface)

        let appleMusic = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(isAtTrackBoundary: true, contentSource: .appleMusic, isAppleMusicActive: true)
        )
        XCTAssertFalse(appleMusic.isEligible)
        XCTAssertEqual(appleMusic.reason, .appleMusicProtected)

        let unknown = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(isAtTrackBoundary: true, contentSource: .unknown)
        )
        XCTAssertFalse(unknown.isEligible)
        XCTAssertEqual(unknown.reason, .unknownContent)

        let thirdParty = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(isAtTrackBoundary: true, contentSource: .youtubeMusicStream)
        )
        XCTAssertFalse(thirdParty.isEligible)
        XCTAssertEqual(thirdParty.reason, .contentIneligible)
    }

    // MARK: - Playback restoration

    @MainActor
    func testAudioPlaybackRestoresHostAfterCompletion() async {
        let player = FakeAudioAdPlayer()
        player.outcome = .completed
        let coordinator = AKAdPlaybackCoordinator(audioPlayer: player)
        let host = FakePlaybackHost()
        let response = audioResponse()

        let outcome = await coordinator.playAudioAd(response: response, host: host)
        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(player.playedCreatives.count, 1)
        XCTAssertEqual(player.playedCreatives.first?.headline, "Test Audio")
        XCTAssertEqual(host.events, ["suspend", "remote-false", "remote-true", "restore-42-track-1", "nowPlaying"])
        XCTAssertEqual(host.restoreResumeFlags, [true])
        XCTAssertFalse(coordinator.isPlayingAd)
        XCTAssertEqual(coordinator.currentSession?.state, .completed)
        XCTAssertNotNil(coordinator.currentSession?.hostSnapshot)
    }

    @MainActor
    func testAudioPlaybackRestoresHostAfterSkipFailureAndTimeout() async {
        for outcome in [AKAudioAdPlaybackOutcome.skipped, .failed, .timedOut, .cancelled] {
            let player = FakeAudioAdPlayer()
            player.outcome = outcome
            let coordinator = AKAdPlaybackCoordinator(audioPlayer: player)
            let host = FakePlaybackHost()
            let result = await coordinator.playAudioAd(response: audioResponse(), host: host)
            XCTAssertEqual(result, outcome)
            XCTAssertEqual(host.events.last, "nowPlaying", "Host must be restored for \(outcome)")
            XCTAssertTrue(host.events.contains("remote-true"), "Remote commands must be restored for \(outcome)")
            XCTAssertTrue(host.events.contains("restore-42-track-1"), "Playback must be restored for \(outcome)")
            XCTAssertFalse(coordinator.isPlayingAd)
        }
    }

    @MainActor
    func testTrackBoundaryAudioAdDoesNotResumeFinishedTrack() async {
        let player = FakeAudioAdPlayer()
        player.outcome = .completed
        let coordinator = AKAdPlaybackCoordinator(audioPlayer: player)
        let host = FakePlaybackHost()
        let result = await coordinator.playAudioAd(
            response: audioResponse(),
            host: host,
            resumeHostAfterRestore: false
        )
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(host.restoreResumeFlags, [false])
    }

    @MainActor
    func testAudioPlaybackWithoutHostFailsGracefully() async {
        let player = FakeAudioAdPlayer()
        let coordinator = AKAdPlaybackCoordinator(audioPlayer: player)
        let outcome = await coordinator.playAudioAd(response: audioResponse(), host: nil)
        XCTAssertEqual(outcome, .failed)
        XCTAssertTrue(player.playedCreatives.isEmpty)
        XCTAssertFalse(coordinator.isPlayingAd)
    }

    @MainActor
    func testStopAndSkipDelegateToActiveAudioPlayer() async {
        let player = FakeAudioAdPlayer()
        let coordinator = AKAdPlaybackCoordinator(audioPlayer: player)
        // No active ad: stop and skip are safe no-ops.
        await coordinator.stopCurrentAd()
        await coordinator.skipCurrentAd()
        XCTAssertEqual(player.cancelCount, 0)
        XCTAssertEqual(player.skipCount, 0)
        XCTAssertEqual(coordinator.audioAdTimeoutSeconds, 15, accuracy: 0.001)
        coordinator.configureAudio(volume: 0.5, timeout: 9)
        XCTAssertEqual(coordinator.audioAdTimeoutSeconds, 9, accuracy: 0.001)
    }

    // MARK: - Simulated audio player

    @MainActor
    func testSimulatedAudioAdPlayerCompletesAndTimesOut() async {
        let player = AKAudioAdPlayer()
        let completed = await player.play(
            creative: AKAdCreative(advertiserName: "Test", headline: "Short", durationSeconds: 0.3, isTest: true),
            timeout: 3,
            onProgress: { _, _ in }
        )
        XCTAssertEqual(completed, .completed)

        let timedOut = await player.play(
            creative: AKAdCreative(advertiserName: "Test", headline: "Long", durationSeconds: 5, isTest: true),
            timeout: 0.12,
            onProgress: { _, _ in }
        )
        XCTAssertEqual(timedOut, .timedOut)

        let normalised = AKAudioAdPlayer.normalizedVolume(rawVolume: 0.5, target: 0.85)
        XCTAssertGreaterThan(normalised, 0)
        XCTAssertLessThanOrEqual(normalised, 1)
        XCTAssertEqual(AKAudioAdPlayer.normalizedVolume(rawVolume: 0, target: 0.85), 0)
    }

    // MARK: - Debug configuration persistence and isolation

    #if DEBUG
    @MainActor
    func testDebugOverridesPersistInDedicatedNamespace() {
        let suiteName = "com.Listenify.AdKit.Tests.DebugStore.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Could not create isolated defaults suite")
        }
        defaults.removePersistentDomain(forName: suiteName)
        let store = AKAdDebugConfigurationStore(defaults: defaults, key: "test.overrides")

        XCTAssertFalse(store.hasStoredOverrides())
        XCTAssertEqual(store.load(), .empty)

        var overrides = AKAdDebugOverrides()
        overrides.isEnabled = true
        overrides.adTypeOverrides = [AKAdType.native.rawValue: true]
        overrides.frequencyPreset = .custom
        overrides.frequencyIntensity = 70
        overrides.providerPreference = .mock
        store.save(overrides)

        XCTAssertTrue(store.hasStoredOverrides())
        let loaded = store.load()
        XCTAssertEqual(loaded, overrides)
        XCTAssertEqual(loaded.frequencyIntensity, 70)
        XCTAssertEqual(loaded.providerPreference, .mock)

        // The dedicated namespace is distinct from production flag keys and
        // never writes into the standard defaults domain.
        XCTAssertEqual(AKAdDebugConfigurationStore.suiteName, "com.Listenify.AdKit.Debug")
        XCTAssertFalse(AKFeatureFlagSnapshot.flagIdentifiers.contains(AKAdDebugConfigurationStore.overridesKey))
        XCTAssertFalse(AKFeatureFlagSnapshot.configurationIdentifiers.contains(AKAdDebugConfigurationStore.overridesKey))
        XCTAssertNil(UserDefaults.standard.object(forKey: "test.overrides"))

        store.clear()
        XCTAssertFalse(store.hasStoredOverrides())
        XCTAssertEqual(store.load(), .empty)
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDebugOverridesApplyWithoutBypassingKillSwitchOrPolicy() {
        let base = TestFixtures.configuration(isEnabled: false, types: [], killSwitch: true)
        var overrides = AKAdDebugOverrides()
        overrides.isEnabled = true
        overrides.adTypeOverrides = Dictionary(uniqueKeysWithValues: AKAdType.allCases.map { ($0.rawValue, true) })
        overrides.frequencyPreset = .maximum
        overrides.providerPreference = .googleAdMob

        let applied = overrides.applying(to: base)
        XCTAssertTrue(applied.isEnabled)
        XCTAssertEqual(applied.enabledAdTypes, Set(AKAdType.allCases))
        XCTAssertEqual(applied.frequency.preset, .maximum)
        XCTAssertEqual(applied.providerPreference, .googleAdMob)
        // The kill switch is never cleared by a debug override.
        XCTAssertTrue(applied.isEmergencyKillSwitchActive)

        // Applying the same overrides without the kill switch enables the setting.
        var noKillSwitch = base
        noKillSwitch.isEmergencyKillSwitchActive = false
        let enabled = overrides.applying(to: noKillSwitch)
        XCTAssertTrue(enabled.isEnabled)
        XCTAssertFalse(enabled.isEmergencyKillSwitchActive)

        // Custom debug rules are clamped.
        var customOverrides = AKAdDebugOverrides()
        customOverrides.frequencyPreset = .custom
        customOverrides.frequencyIntensity = 80
        customOverrides.customRules = AKAdFrequencyRules(
            isEnabled: true,
            minimumIntervalSeconds: 1,
            maximumAdsPerSession: 500,
            maximumAdsPerHour: 500,
            maximumAdsPerDay: 500,
            probability: 2
        )
        var customBase = TestFixtures.configuration(isEnabled: true)
        customBase.frequency = AKAdFrequencyConfiguration(preset: .disabled)
        let customApplied = customOverrides.applying(to: customBase)
        XCTAssertEqual(customApplied.frequency.preset, .custom)
        let resolved = customApplied.frequency.resolvedRules()
        XCTAssertEqual(resolved.maximumAdsPerHour, AKAdFrequencySafety.maximumAdsPerHourHardCap)
        XCTAssertEqual(resolved.minimumIntervalSeconds, AKAdFrequencySafety.minimumIntervalHardFloorSeconds)
        XCTAssertEqual(resolved.probability, AKAdFrequencySafety.maximumProbabilityHardCap, accuracy: 0.0001)
    }
    #endif

    func testRemoteFeatureFlagsMapAllRequiredKeysAndDefaultOff() {
        let flags = AKFeatureFlagSnapshot.productionDefault
        XCTAssertFalse(flags.isEnabled)
        XCTAssertFalse(flags.nativeAdsEnabled)
        XCTAssertFalse(flags.bannerAdsEnabled)
        XCTAssertFalse(flags.audioAdsEnabled)
        XCTAssertFalse(flags.videoAdsEnabled)
        XCTAssertFalse(flags.rewardedAdsEnabled)
        XCTAssertFalse(flags.sponsoredContentEnabled)
        XCTAssertFalse(flags.interstitialAdsEnabled)
        XCTAssertFalse(flags.emergencyKillSwitch)
        XCTAssertEqual(flags.frequencyPreset, .disabled)
        XCTAssertEqual(flags.providerPreference, .automatic)
        XCTAssertTrue(flags.enabledAdTypes.isEmpty)

        let required = [
            "com.Listenify.AdKit.isEnabled",
            "com.Listenify.AdKit.nativeAds.isEnabled",
            "com.Listenify.AdKit.bannerAds.isEnabled",
            "com.Listenify.AdKit.audioAds.isEnabled",
            "com.Listenify.AdKit.videoAds.isEnabled",
            "com.Listenify.AdKit.rewardedAds.isEnabled",
            "com.Listenify.AdKit.sponsoredContent.isEnabled",
            "com.Listenify.AdKit.interstitialAds.isEnabled",
        ]
        for key in required {
            XCTAssertTrue(AKFeatureFlagSnapshot.flagIdentifiers.contains(key), "Missing flag identifier \(key)")
        }
        XCTAssertTrue(AKFeatureFlagSnapshot.configurationIdentifiers.contains("com.Listenify.AdKit.frequency"))
        XCTAssertTrue(AKFeatureFlagSnapshot.configurationIdentifiers.contains("com.Listenify.AdKit.provider"))

        var enabledFlags = flags
        enabledFlags.isEnabled = true
        enabledFlags.nativeAdsEnabled = true
        enabledFlags.audioAdsEnabled = true
        enabledFlags.sponsoredContentEnabled = true
        enabledFlags.frequencyPreset = .balanced
        enabledFlags.providerPreference = .listenifyAds
        let production = AKAdConfiguration.productionDefault(environment: .production)
        let applied = production.applying(featureFlags: enabledFlags)
        XCTAssertTrue(applied.isEnabled)
        XCTAssertTrue(applied.enabledAdTypes.contains(.native))
        XCTAssertTrue(applied.enabledAdTypes.contains(.audio))
        XCTAssertTrue(applied.enabledAdTypes.contains(.sponsoredPlaylist))
        XCTAssertTrue(applied.enabledAdTypes.contains(.sponsoredRecommendation))
        XCTAssertEqual(applied.frequency.preset, .balanced)
        XCTAssertEqual(applied.providerPreference, .listenifyAds)
        XCTAssertFalse(applied.isEmergencyKillSwitchActive)

        var killedFlags = enabledFlags
        killedFlags.emergencyKillSwitch = true
        let killed = production.applying(featureFlags: killedFlags)
        XCTAssertTrue(killed.isEmergencyKillSwitchActive)
        XCTAssertTrue(killed.isEnabled)
    }

    #if DEBUG
    func testDebugTestActionCatalogMatchesRequirements() {
        let titles = Set(AKAdTestAction.allCases.map(\.title))
        let required: Set<String> = [
            "Request Test Native Advertisement",
            "Request Test Banner Advertisement",
            "Play Mock Audio Advertisement",
            "Request Test Rewarded Advertisement",
            "Request Test Interstitial Advertisement",
            "Simulate Sponsored Playlist",
            "Simulate Advertisement Loading Failure",
            "Simulate Provider Unavailability",
            "Simulate Network Failure",
            "Simulate Advertisement Timeout",
            "Reset Advertisement Cooldown",
            "Clear Advertisement Queue",
            "Clear Advertisement Cache",
            "Reset Advertisement Statistics",
        ]
        XCTAssertEqual(titles, required)
        XCTAssertEqual(AKAdTestAction.allCases.count, 14)
    }
    #endif
}
