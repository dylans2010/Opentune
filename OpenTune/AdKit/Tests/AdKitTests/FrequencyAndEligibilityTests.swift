import XCTest
@testable import AdKit

final class FrequencyAndEligibilityTests: XCTestCase {
    // MARK: - Frequency presets and custom rules

    func testDisabledPresetNeverAllowsAds() async {
        let rules = AKAdFrequencyCatalog.defaultRules(for: .disabled)
        XCTAssertFalse(rules.isEnabled)
        let controller = AKAdFrequencyController(rules: rules, sessionStartedAt: TestFixtures.start, clock: { TestFixtures.start }, random: { 0 })
        let decision = await controller.evaluate(TestFixtures.request(), now: TestFixtures.start.addingTimeInterval(10_000))
        XCTAssertFalse(decision.allowed)
        XCTAssertEqual(decision.reason, .frequencyDisabled)
    }

    func testPresetFrequenciesAreOrderedAndConfigurable() async {
        let minimal = AKAdFrequencyCatalog.defaultRules(for: .minimal)
        let low = AKAdFrequencyCatalog.defaultRules(for: .low)
        let balanced = AKAdFrequencyCatalog.defaultRules(for: .balanced)
        let high = AKAdFrequencyCatalog.defaultRules(for: .high)
        let maximum = AKAdFrequencyCatalog.defaultRules(for: .maximum)

        XCTAssertGreaterThan(minimal.minimumSongsBetweenAudioAds, low.minimumSongsBetweenAudioAds)
        XCTAssertGreaterThan(low.minimumSongsBetweenAudioAds, balanced.minimumSongsBetweenAudioAds)
        XCTAssertGreaterThan(balanced.minimumSongsBetweenAudioAds, high.minimumSongsBetweenAudioAds)
        XCTAssertGreaterThan(high.minimumSongsBetweenAudioAds, maximum.minimumSongsBetweenAudioAds)
        XCTAssertLessThan(minimal.probability, maximum.probability)
        XCTAssertGreaterThan(minimal.minimumIntervalSeconds, low.minimumIntervalSeconds)
        XCTAssertGreaterThan(low.minimumIntervalSeconds, maximum.minimumIntervalSeconds)

        // Presets are configurable, not hard-coded: an override replaces the catalogue value.
        let override = TestFixtures.rules(minimumInterval: 4000, minimumSongs: 99, probability: 0.01, consecutive: 1)
        let configuration = AKAdFrequencyConfiguration(preset: .balanced, presetOverrides: [AKAdFrequencyPreset.balanced.rawValue: override])
        let resolved = configuration.resolvedRules()
        XCTAssertEqual(resolved.minimumSongsBetweenAudioAds, 99)
        XCTAssertEqual(resolved.probability, 0.01, accuracy: 0.0001)
        XCTAssertEqual(resolved.minimumIntervalSeconds, 4000)
    }

    func testCustomRulesAreClampedBySafetyLimits() {
        let unsafe = AKAdFrequencyRules(
            isEnabled: true,
            minimumIntervalSeconds: 1,
            minimumSongsBetweenAudioAds: -5,
            maximumAdsPerSession: 999,
            maximumAdsPerHour: 999,
            maximumAdsPerDay: 999,
            nativeAdSpacing: -2,
            sponsoredContentFrequency: -2,
            probability: 5,
            launchGracePeriodSeconds: -10,
            cooldownSeconds: 1,
            consecutiveAdLimit: 99
        )
        let clamped = AKAdFrequencySafety.clamp(unsafe)
        XCTAssertEqual(clamped.minimumIntervalSeconds, AKAdFrequencySafety.minimumIntervalHardFloorSeconds)
        XCTAssertEqual(clamped.cooldownSeconds, AKAdFrequencySafety.minimumCooldownHardFloorSeconds)
        XCTAssertEqual(clamped.maximumAdsPerSession, AKAdFrequencySafety.maximumAdsPerSessionHardCap)
        XCTAssertEqual(clamped.maximumAdsPerHour, AKAdFrequencySafety.maximumAdsPerHourHardCap)
        XCTAssertEqual(clamped.maximumAdsPerDay, AKAdFrequencySafety.maximumAdsPerDayHardCap)
        XCTAssertEqual(clamped.probability, AKAdFrequencySafety.maximumProbabilityHardCap, accuracy: 0.0001)
        XCTAssertEqual(clamped.minimumSongsBetweenAudioAds, 0)
        XCTAssertEqual(clamped.nativeAdSpacing, 0)
        XCTAssertEqual(clamped.sponsoredContentFrequency, 0)
        XCTAssertEqual(clamped.launchGracePeriodSeconds, 0)
        XCTAssertEqual(clamped.consecutiveAdLimit, 2)

        let disabled = AKAdFrequencyConfiguration(preset: .custom, customRules: TestFixtures.rules(isEnabled: false))
        XCTAssertFalse(disabled.resolvedRules().isEnabled)
    }

    func testIntensitySliderMappingIsMonotonicAndSafe() {
        let zero = AKAdFrequencyCatalog.interpolatedRules(intensity: 0)
        XCTAssertFalse(zero.isEnabled)

        let low = AKAdFrequencyCatalog.interpolatedRules(intensity: 20)
        let mid = AKAdFrequencyCatalog.interpolatedRules(intensity: 50)
        let high = AKAdFrequencyCatalog.interpolatedRules(intensity: 90)
        XCTAssertGreaterThan(low.minimumIntervalSeconds, mid.minimumIntervalSeconds)
        XCTAssertGreaterThan(mid.minimumIntervalSeconds, high.minimumIntervalSeconds)
        XCTAssertLessThan(low.probability, mid.probability)
        XCTAssertLessThan(mid.probability, high.probability)
        XCTAssertGreaterThan(low.maximumAdsPerSession, 0)

        let clampedLow = AKAdFrequencySafety.clamp(low)
        let clampedHigh = AKAdFrequencySafety.clamp(high)
        XCTAssertLessThanOrEqual(clampedHigh.maximumAdsPerHour, AKAdFrequencySafety.maximumAdsPerHourHardCap)
        XCTAssertGreaterThanOrEqual(clampedHigh.minimumIntervalSeconds, AKAdFrequencySafety.minimumIntervalHardFloorSeconds)
        XCTAssertGreaterThanOrEqual(clampedLow.launchGracePeriodSeconds, 0)

        let configuration = AKAdFrequencyConfiguration(preset: .balanced).withIntensity(70)
        XCTAssertEqual(configuration.preset, .custom)
        XCTAssertEqual(configuration.intensity, 70)
        XCTAssertEqual(configuration.resolvedRules(), AKAdFrequencySafety.clamp(AKAdFrequencyCatalog.interpolatedRules(intensity: 70)))
    }

    func testLaunchGracePeriodBlocksRequests() async {
        let rules = TestFixtures.rules(launchGrace: 60, consecutive: 2)
        let controller = AKAdFrequencyController(rules: rules, sessionStartedAt: TestFixtures.start, clock: { TestFixtures.start }, random: { 0 })
        let early = await controller.evaluate(TestFixtures.request(), now: TestFixtures.start.addingTimeInterval(10))
        XCTAssertFalse(early.allowed)
        XCTAssertEqual(early.reason, .launchGracePeriod)
        XCTAssertEqual(early.retryAfter ?? 0, 50, accuracy: 0.001)
        let later = await controller.evaluate(TestFixtures.request(), now: TestFixtures.start.addingTimeInterval(61))
        XCTAssertTrue(later.allowed)
    }

    func testAudioAdNeedsEligibleSongsBetweenAds() async {
        let rules = TestFixtures.rules(minimumSongs: 2, consecutive: 2)
        let controller = AKAdFrequencyController(rules: rules, sessionStartedAt: TestFixtures.start, clock: { TestFixtures.start }, random: { 0 })
        let audioRequest = TestFixtures.request(placement: .playbackTransition, type: .audio, context: AKAdRequestContext(contentSource: .independentlyLicensed))

        let blocked = await controller.evaluate(audioRequest, now: TestFixtures.start.addingTimeInterval(5))
        XCTAssertFalse(blocked.allowed)
        XCTAssertEqual(blocked.reason, .frequencyLimit)

        await controller.registerSongPlayed()
        let oneSong = await controller.evaluate(audioRequest, now: TestFixtures.start.addingTimeInterval(5))
        XCTAssertFalse(oneSong.allowed)
        XCTAssertEqual(oneSong.reason, .frequencyLimit)

        await controller.registerSongPlayed()
        let allowed = await controller.evaluate(audioRequest, now: TestFixtures.start.addingTimeInterval(5))
        XCTAssertTrue(allowed.allowed)
    }

    func testCooldownAndConsecutiveRestrictionsBlockTooSoon() async {
        let rules = TestFixtures.rules(minimumInterval: 30, cooldown: 15, consecutive: 2)
        let controller = AKAdFrequencyController(rules: rules, sessionStartedAt: TestFixtures.start, clock: { TestFixtures.start }, random: { 0 })
        let request = TestFixtures.request(placement: .home, type: .native)

        let first = await controller.evaluate(request, now: TestFixtures.start.addingTimeInterval(1))
        XCTAssertTrue(first.allowed)

        await controller.registerAdDisplayed(at: TestFixtures.start.addingTimeInterval(1), placement: .home, type: .native)
        let tooSoon = await controller.evaluate(request, now: TestFixtures.start.addingTimeInterval(20))
        XCTAssertFalse(tooSoon.allowed)
        XCTAssertEqual(tooSoon.reason, .cooldown)

        let afterInterval = await controller.evaluate(request, now: TestFixtures.start.addingTimeInterval(32))
        XCTAssertTrue(afterInterval.allowed)

        await controller.registerAdDisplayed(at: TestFixtures.start.addingTimeInterval(32), placement: .home, type: .native)
        await controller.registerAdDisplayed(at: TestFixtures.start.addingTimeInterval(64), placement: .home, type: .native)
        let afterLimit = await controller.evaluate(request, now: TestFixtures.start.addingTimeInterval(100))
        XCTAssertFalse(afterLimit.allowed)
        XCTAssertEqual(afterLimit.reason, .consecutiveLimit)

        // A played song resets consecutive advertising state.
        await controller.registerSongPlayed()
        let afterSong = await controller.evaluate(request, now: TestFixtures.start.addingTimeInterval(100))
        XCTAssertTrue(afterSong.allowed)
    }

    func testProbabilityZeroBlocksRequests() async {
        let rules = TestFixtures.rules(probability: 0, consecutive: 2)
        let controller = AKAdFrequencyController(rules: rules, sessionStartedAt: TestFixtures.start, clock: { TestFixtures.start }, random: { 0 })
        let decision = await controller.evaluate(TestFixtures.request(), now: TestFixtures.start.addingTimeInterval(5))
        XCTAssertFalse(decision.allowed)
        XCTAssertEqual(decision.reason, .frequencyLimit)
    }

    func testSessionHourlyAndDailyCaps() async {
        let rules = TestFixtures.rules(minimumInterval: 30, maxSession: 2, maxHour: 2, maxDay: 2, cooldown: 15, consecutive: 10)
        let controller = AKAdFrequencyController(rules: rules, sessionStartedAt: TestFixtures.start, clock: { TestFixtures.start }, random: { 0 })
        await controller.registerAdDisplayed(at: TestFixtures.start, placement: .home, type: .native)
        await controller.registerAdDisplayed(at: TestFixtures.start.addingTimeInterval(31), placement: .home, type: .native)
        let blocked = await controller.evaluate(TestFixtures.request(), now: TestFixtures.start.addingTimeInterval(100))
        XCTAssertFalse(blocked.allowed)
        XCTAssertEqual(blocked.reason, .frequencyLimit)
    }

    // MARK: - Eligibility

    private func evaluate(
        placement: AKAdPlacement = .home,
        type: AKAdType = .native,
        context: AKAdEligibilityContext = TestFixtures.hostContext(),
        configuration: AKAdConfiguration = TestFixtures.configuration(),
        capabilities: AKAdProviderCapabilities? = nil
    ) async -> AKAdEligibilityDecision {
        let manager = AKAdEligibilityManager()
        return await manager.evaluate(
            placement: placement,
            adType: type,
            context: context,
            configuration: configuration,
            providerCapabilities: capabilities
        )
    }

    func testEligibleFreeListenerWithFirstPartyContent() async {
        let decision = await evaluate()
        XCTAssertTrue(decision.isEligible)
    }

    func testAppleMusicCannotBeMonetized() async {
        let sources: [AKAdContentSource] = [.appleMusic, .appleMusicLibrary, .musicKitCatalog]
        for source in sources {
            let context = TestFixtures.hostContext(source: source)
            let native = await evaluate(placement: .home, type: .native, context: context)
            XCTAssertFalse(native.isEligible, "Expected \(source) to be ineligible")
            XCTAssertEqual(native.reason, .appleMusicProtected)

            let audio = await evaluate(
                placement: .playbackTransition,
                type: .audio,
                context: TestFixtures.hostContext(source: .independentlyLicensed, isAppleMusicActive: true)
            )
            XCTAssertFalse(audio.isEligible)
            XCTAssertEqual(audio.reason, .appleMusicProtected)

            let interstitial = await evaluate(placement: .appTransition, type: .interstitial, context: context)
            XCTAssertFalse(interstitial.isEligible)
            XCTAssertEqual(interstitial.reason, .appleMusicProtected)
        }
    }

    func testUnknownContentDefaultsToIneligibleForContentFormats() async {
        let context = TestFixtures.hostContext(source: .unknown)
        let audio = await evaluate(placement: .playbackTransition, type: .audio, context: context)
        XCTAssertFalse(audio.isEligible)
        XCTAssertEqual(audio.reason, .unknownContent)

        let interstitial = await evaluate(placement: .appTransition, type: .interstitial, context: context)
        XCTAssertFalse(interstitial.isEligible)
        XCTAssertEqual(interstitial.reason, .unknownContent)

        let video = await evaluate(placement: .playbackTransition, type: .video, context: context)
        XCTAssertFalse(video.isEligible)

        // Unknown content is also ineligible for inline UI placements; a
        // browsing surface must be identified explicitly as first-party.
        let native = await evaluate(placement: .home, type: .native, context: context)
        XCTAssertFalse(native.isEligible)
        XCTAssertEqual(native.reason, .unknownContent)
        let banner = await evaluate(placement: .search, type: .banner, context: context)
        XCTAssertFalse(banner.isEligible)
        XCTAssertEqual(banner.reason, .unknownContent)
    }

    func testNonMonetizableThirdPartyAndLocalContentIsIneligibleForAudio() async {
        for source in [AKAdContentSource.youtubeMusicStream, .thirdPartyCatalog, .localUserFile] {
            let decision = await evaluate(
                placement: .playbackTransition,
                type: .audio,
                context: TestFixtures.hostContext(source: source)
            )
            XCTAssertFalse(decision.isEligible, "\(source) must not be monetizable")
            XCTAssertEqual(decision.reason, .contentIneligible)
        }
    }

    func testAdFreeAndUnknownSubscriptionAreIneligible() async {
        let adFree = await evaluate(context: TestFixtures.hostContext(subscription: .adFreeSubscriber))
        XCTAssertFalse(adFree.isEligible)
        XCTAssertEqual(adFree.reason, .subscriptionAdFree)

        let unknown = await evaluate(context: TestFixtures.hostContext(subscription: .unknown))
        XCTAssertFalse(unknown.isEligible)
        XCTAssertEqual(unknown.reason, .subscriptionAdFree)

        let subscriberWithAds = await evaluate(context: TestFixtures.hostContext(subscription: .subscriberWithAds))
        XCTAssertTrue(subscriberWithAds.isEligible)

        let iosFree = await evaluate(context: TestFixtures.hostContext(subscription: .free))
        XCTAssertTrue(iosFree.isEligible)
    }

    func testConsentRequirementsFailClosed() async {
        let refused = await evaluate(
            context: TestFixtures.hostContext(consent: .requiredNotGranted, requiresConsent: true)
        )
        XCTAssertFalse(refused.isEligible)
        XCTAssertEqual(refused.reason, .consentMissing)

        let unknownConsent = await evaluate(
            context: TestFixtures.hostContext(consent: .unknown, requiresConsent: true)
        )
        XCTAssertFalse(unknownConsent.isEligible)
        XCTAssertEqual(unknownConsent.reason, .consentMissing)

        let unknownNoRequirement = await evaluate(
            context: TestFixtures.hostContext(consent: .unknown, requiresConsent: false)
        )
        XCTAssertTrue(unknownNoRequirement.isEligible)

        let granted = await evaluate(
            context: TestFixtures.hostContext(consent: .granted, requiresConsent: true)
        )
        XCTAssertTrue(granted.isEligible)
    }

    func testProhibitedPlacementsNeverServeAds() async {
        let prohibited: [AKAdPlacement] = [.lyrics, .playerControls, .authentication, .permissionDialog, .errorRecovery, .carPlay]
        for placement in prohibited {
            let decision = await evaluate(
                placement: placement,
                type: .native,
                context: TestFixtures.hostContext(consent: .granted),
                configuration: TestFixtures.configuration()
            )
            XCTAssertFalse(decision.isEligible, "\(placement) is prohibited")
            XCTAssertEqual(decision.reason, .prohibitedSurface)
        }
    }

    func testCarPlayBlocksEveryPlacement() async {
        let decision = await evaluate(context: TestFixtures.hostContext(isCarPlayActive: true))
        XCTAssertFalse(decision.isEligible)
        XCTAssertEqual(decision.reason, .prohibitedSurface)
    }

    func testExcludedPlaybackModeBlocksAudio() async {
        let decision = await evaluate(
            placement: .playbackTransition,
            type: .audio,
            context: TestFixtures.hostContext(source: .independentlyLicensed, isExcludedMode: true)
        )
        XCTAssertFalse(decision.isEligible)
        XCTAssertEqual(decision.reason, .ineligiblePlayback)

        let playbackEligibility = AKAdPlaybackEligibility.evaluate(
            AKAdPlaybackEligibilityContext(
                isAtTrackBoundary: true,
                isExcludedModeActive: true,
                excludedModeName: "DJ",
                contentSource: .independentlyLicensed
            )
        )
        XCTAssertFalse(playbackEligibility.isEligible)
        XCTAssertEqual(playbackEligibility.reason, .ineligiblePlayback)
    }

    func testKillSwitchTakesPrecedenceOverEverything() async {
        let configuration = TestFixtures.configuration(killSwitch: true)
        let context = TestFixtures.hostContext(consent: .granted, requiresConsent: false)
        let decision = await evaluate(context: context, configuration: configuration)
        XCTAssertFalse(decision.isEligible)
        XCTAssertEqual(decision.reason, .emergencyKillSwitch)
    }

    func testDisabledConfigurationAndDisabledFormatBlock() async {
        let disabled = await evaluate(configuration: TestFixtures.configuration(isEnabled: false))
        XCTAssertFalse(disabled.isEligible)
        XCTAssertEqual(disabled.reason, .featureFlagOff)

        let typeOff = await evaluate(
            type: .banner,
            configuration: TestFixtures.configuration(types: [.native])
        )
        XCTAssertFalse(typeOff.isEligible)
        XCTAssertEqual(typeOff.reason, .disabled)
    }

    func testProviderCapabilityValidationFailsClosed() async {
        let capabilities = AKAdProviderCapabilities(supportedAdTypes: [.native], requiresConsent: false)
        let decision = await evaluate(
            placement: .playbackTransition,
            type: .audio,
            context: TestFixtures.hostContext(source: .independentlyLicensed),
            configuration: TestFixtures.configuration(),
            capabilities: capabilities
        )
        XCTAssertFalse(decision.isEligible)
        XCTAssertEqual(decision.reason, .unsupportedFormat)
    }

    func testPlacementFormatMismatchIsBlocked() async {
        let decision = await evaluate(
            placement: .playbackTransition,
            type: .native,
            context: TestFixtures.hostContext(source: .independentlyLicensed)
        )
        XCTAssertFalse(decision.isEligible)
        XCTAssertEqual(decision.reason, .unsupportedFormat)
    }
}
