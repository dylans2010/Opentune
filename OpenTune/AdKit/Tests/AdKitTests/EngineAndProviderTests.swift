import XCTest
@testable import AdKit

final class EngineAndProviderTests: XCTestCase {
    private func makeEngine(
        clock: MutableClock = MutableClock(),
        configuration: AKAdConfiguration,
        host: AKAdEligibilityContext = TestFixtures.hostContext()
    ) async -> AKAdEngine {
        let engine = AKAdEngine(configuration: configuration, hostContext: host, clock: { clock.now() })
        await engine.configure(configuration: configuration, hostContext: host)
        if let mock = await engine.mockProvider {
            await mock.setLoadDelay(milliseconds: 0)
        }
        return engine
    }

    private func request(
        _ engine: AKAdEngine,
        placement: AKAdPlacement = .home,
        type: AKAdType = .native,
        source: AKAdContentSource = .firstParty
    ) async -> AKAdRequest {
        let session = await engine.session()
        return AKAdRequest(
            placement: placement,
            adType: type,
            sessionID: session.id,
            timeoutSeconds: 2,
            context: AKAdRequestContext(nonPersonalized: true, contextualKeywords: ["music"], contentSource: source, isDebugTest: false)
        )
    }

    // MARK: - Disabled and kill switch

    func testDisabledConfigurationPreventsNewRequests() async {
        let config = TestFixtures.configuration(isEnabled: false, types: [.native])
        let engine = await makeEngine(configuration: config)
        let req = await request(engine)
        do {
            _ = try await engine.load(req)
            XCTFail("Disabled advertising must not load ads")
        } catch {
            XCTAssertEqual(error as? AKAdError, .advertisingDisabled)
        }
        let stats = await engine.statistics()
        XCTAssertEqual(stats.adsRequested, 0)
        XCTAssertEqual(stats.adsLoaded, 0)
        XCTAssertEqual(stats.adsBlocked, 1)
        XCTAssertNil(stats.fillRate)
        let suppression = await engine.currentSuppressionReason()
        XCTAssertEqual(suppression, .featureFlagOff)
    }

    func testEmergencyKillSwitchBlocksRequestsAndTakesPrecedence() async {
        let config = TestFixtures.configuration(isEnabled: true, types: [.native], killSwitch: true)
        let engine = await makeEngine(configuration: config)
        let req = await request(engine)
        do {
            _ = try await engine.load(req)
            XCTFail("Kill switch must block advertising")
        } catch {
            XCTAssertEqual(error as? AKAdError, .emergencyKillSwitchActive)
        }
        let suppression = await engine.currentSuppressionReason()
        XCTAssertEqual(suppression, .emergencyKillSwitch)
        let stats = await engine.statistics()
        XCTAssertEqual(stats.adsRequested, 0)
        XCTAssertEqual(stats.adsBlocked, 1)

        #if DEBUG
        // A debug test request also respects the kill switch.
        do {
            _ = try await engine.debugLoadTest(type: .native)
            XCTFail("Kill switch must block debug test ads")
        } catch {
            XCTAssertEqual(error as? AKAdError, .emergencyKillSwitchActive)
        }
        #endif
    }

    // MARK: - Load, events and statistics

    func testSuccessfulLoadDisplayAndStatisticsUseRealEvents() async throws {
        let clock = MutableClock()
        let config = TestFixtures.configuration(types: [.native])
        let engine = await makeEngine(clock: clock, configuration: config)
        let req = await request(engine)
        let response = try await engine.load(req)

        XCTAssertEqual(response.providerID, AKAdProviderIdentifier.mock)
        XCTAssertTrue(response.isTestAd)
        XCTAssertTrue(response.isDebugTest == false)
        XCTAssertEqual(response.adType, .native)
        XCTAssertFalse(response.creative.headline.isEmpty)

        var stats = await engine.statistics()
        XCTAssertEqual(stats.adsRequested, 1)
        XCTAssertEqual(stats.adsLoaded, 1)
        XCTAssertEqual(stats.adsDisplayed, 0)
        XCTAssertEqual(stats.fillRate ?? 0, 1.0, accuracy: 0.001)
        XCTAssertNotNil(stats.averageLoadDuration)

        clock.advance(2)
        await engine.recordDisplayed(response)
        // Duplicate impression callbacks must not double count.
        await engine.recordDisplayed(response)
        stats = await engine.statistics()
        XCTAssertEqual(stats.adsDisplayed, 1)
        XCTAssertEqual(stats.lastPlacement, .home)
        XCTAssertEqual(stats.timeSinceLastAd ?? -1, 0, accuracy: 0.001)

        let session = await engine.session()
        XCTAssertEqual(session.adsDisplayed, 1)
        XCTAssertEqual(session.lastPlacement, .home)

        await engine.recordClicked(response)
        await engine.recordClicked(response)
        await engine.recordCompleted(response)
        await engine.recordCompleted(response)
        stats = await engine.statistics()
        XCTAssertEqual(stats.adsClicked, 1)
        XCTAssertEqual(stats.adsCompleted, 1)

        await engine.recordSkipped(response)
        stats = await engine.statistics()
        XCTAssertEqual(stats.adsSkipped, 1)

        // Statistics reset clears actual counters.
        await engine.resetStatistics()
        stats = await engine.statistics()
        XCTAssertEqual(stats.adsRequested, 0)
        XCTAssertEqual(stats.adsLoaded, 0)
        XCTAssertEqual(stats.adsDisplayed, 0)
        XCTAssertNil(stats.fillRate)
        XCTAssertNil(stats.averageLoadDuration)
        XCTAssertNil(stats.timeSinceLastAd)
    }

    func testCooldownBlocksThenRecoversAfterInterval() async throws {
        let clock = MutableClock()
        let config = TestFixtures.configuration(types: [.native])
        let engine = await makeEngine(clock: clock, configuration: config)
        let first = try await engine.load(await request(engine))
        await engine.recordDisplayed(first)

        clock.advance(5)
        do {
            _ = try await engine.load(await request(engine))
            XCTFail("Cooldown should block the second request")
        } catch {
            guard let adError = error as? AKAdError, case .cooldownActive = adError else {
                return XCTFail("Expected cooldownActive, got \(error)")
            }
        }

        clock.advance(20)
        do {
            _ = try await engine.load(await request(engine))
            XCTFail("Minimum interval should still block at 25 seconds")
        } catch {
            guard let adError = error as? AKAdError, case .cooldownActive = adError else {
                return XCTFail("Expected cooldownActive, got \(error)")
            }
        }

        clock.advance(20)
        let second = try await engine.load(await request(engine))
        XCTAssertEqual(second.providerID, AKAdProviderIdentifier.mock)
        let stats = await engine.statistics()
        XCTAssertEqual(stats.adsRequested, 2)
        XCTAssertEqual(stats.adsLoaded, 2)
    }

    func testAudioRequestsRequireSongsAndRejectAppleMusic() async throws {
        let clock = MutableClock()
        let rules = TestFixtures.rules(minimumSongs: 1, consecutive: 2)
        let config = TestFixtures.configuration(types: [.audio], rules: rules)
        let host = TestFixtures.hostContext(source: .independentlyLicensed)
        let engine = await makeEngine(clock: clock, configuration: config, host: host)

        let audioRequest = await request(engine, placement: .playbackTransition, type: .audio, source: .independentlyLicensed)
        do {
            _ = try await engine.load(audioRequest)
            XCTFail("Audio ad must wait for eligible songs")
        } catch {
            guard let adError = error as? AKAdError, case .frequencyCapped = adError else {
                return XCTFail("Expected frequencyCapped, got \(error)")
            }
        }

        await engine.recordSongPlayed()
        clock.advance(1)
        let response = try await engine.load(await request(engine, placement: .playbackTransition, type: .audio, source: .independentlyLicensed))
        XCTAssertEqual(response.adType, .audio)
        let session = await engine.session()
        XCTAssertEqual(session.songsPlayed, 1)

        // Apple Music playback can never be monetized, even with debug test loads.
        let appleMusicHost = TestFixtures.hostContext(source: .appleMusic, isAppleMusicActive: true)
        await engine.updateHostContext(appleMusicHost)
        do {
            _ = try await engine.load(await request(engine, placement: .home, type: .native, source: .appleMusic))
            XCTFail("Apple Music must be blocked")
        } catch {
            XCTAssertEqual(error as? AKAdError, .appleMusicProtected)
        }
        #if DEBUG
        do {
            _ = try await engine.debugLoadTest(type: .audio)
            XCTFail("Debug test ads must not bypass Apple Music protection")
        } catch {
            XCTAssertEqual(error as? AKAdError, .appleMusicProtected)
        }
        #endif
    }

    // MARK: - Provider switching

    func testProviderSwitchingDoesNotRequireRestart() async throws {
        let clock = MutableClock()
        let config = TestFixtures.configuration(types: [.native], provider: .mock)
        let engine = await makeEngine(clock: clock, configuration: config)

        let first = try await engine.load(await request(engine))
        XCTAssertEqual(first.providerID, AKAdProviderIdentifier.mock)

        // Switch to no provider: pending requests are cancelled and new
        // requests fail closed without touching the mock provider.
        await engine.updateProviderPreference(.none)
        let statuses = await engine.providerStatuses()
        XCTAssertTrue(statuses.contains { $0.identifier == AKAdProviderIdentifier.none })
        XCTAssertFalse(statuses.isEmpty)
        do {
            _ = try await engine.load(await request(engine))
            XCTFail("No provider must not load advertisements")
        } catch {
            XCTAssertEqual(error as? AKAdError, .providerUnavailable(AKAdProviderPreference.none.displayName))
        }

        // Switch to Google AdMob on a platform where it is unavailable (and
        // consent is not granted): it must fail closed and never silently fall
        // back to the mock provider.
        await engine.updateProviderPreference(.googleAdMob)
        do {
            let response = try await engine.load(await request(engine))
            XCTFail("Expected failure, got provider \(response.providerID)")
        } catch {
            XCTAssertTrue(
                error as? AKAdError == .consentNotGranted
                    || (error as? AKAdError)?.suppressionReason == .providerUnavailable
                    || (error as? AKAdError)?.suppressionReason == .consentMissing,
                "Unexpected error: \(error)"
            )
        }

        // Switch back to mock without restarting: loads work again.
        await engine.updateProviderPreference(.mock)
        let active = await engine.activeProviderStatus()
        XCTAssertEqual(active?.identifier, AKAdProviderIdentifier.mock)
        let third = try await engine.load(await request(engine))
        XCTAssertEqual(third.providerID, AKAdProviderIdentifier.mock)
    }

    func testProviderFallbackAndExplicitFailure() async throws {
        let registry = AKAdProviderRegistry()
        let fallback = AKAdFallbackManager()
        let failing = StubAdProvider(identifier: "stub.fail", behavior: .fail(.loadFailed("primary failed")))
        let healthy = StubAdProvider(identifier: "stub.ok", behavior: .succeed(delayNanoseconds: 0))
        await registry.register(failing, autoPreferred: true)
        await registry.register(healthy, autoPreferred: true)
        let delivery = AKAdDeliveryCoordinator(registry: registry, fallback: fallback)
        let providerConfig = AKAdProviderConfiguration(requestTimeoutSeconds: 1)

        let automatic = try await delivery.load(TestFixtures.request(), providerConfiguration: providerConfig)
        XCTAssertEqual(automatic.providerID, "stub.ok")
        let failedLoads = await failing.loadCount
        let healthyLoads = await healthy.loadCount
        XCTAssertEqual(failedLoads, 1)
        XCTAssertEqual(healthyLoads, 1)

        // Explicit selection must not silently fall back.
        let explicitRequest = TestFixtures.request(placement: .search, type: .native)
        do {
            _ = try await delivery.load(explicitRequest, explicitProviderID: "stub.fail", providerConfiguration: providerConfig)
            XCTFail("Explicit provider failure must surface")
        } catch {
            XCTAssertEqual(error as? AKAdError, .loadFailed("primary failed"))
        }
        let healthyLoadsAfterExplicit = await healthy.loadCount
        XCTAssertEqual(healthyLoadsAfterExplicit, 1)
    }

    func testProviderWithoutSupportedFormatFailsGracefully() async throws {
        let capabilities = AKAdProviderCapabilities(supportedAdTypes: [.banner], requiresConsent: false)
        let registry = AKAdProviderRegistry()
        let fallback = AKAdFallbackManager()
        let bannerOnly = StubAdProvider(identifier: "stub.banner", behavior: .succeed(delayNanoseconds: 0), capabilities: capabilities)
        await registry.register(bannerOnly, autoPreferred: true)
        let delivery = AKAdDeliveryCoordinator(registry: registry, fallback: fallback)
        do {
            _ = try await delivery.load(
                TestFixtures.request(placement: .home, type: .native),
                providerConfiguration: AKAdProviderConfiguration(requestTimeoutSeconds: 1)
            )
            XCTFail("Unsupported format must fail without interrupting the app")
        } catch {
            guard let adError = error as? AKAdError, case .providerDoesNotSupportFormat = adError else {
                return XCTFail("Expected providerDoesNotSupportFormat, got \(error)")
            }
        }
        let loads = await bannerOnly.loadCount
        XCTAssertEqual(loads, 0)
    }

    // MARK: - Concurrency, cancellation and timeouts

    func testConcurrentRequestsAreDeduplicated() async throws {
        let registry = AKAdProviderRegistry()
        let fallback = AKAdFallbackManager()
        let stub = StubAdProvider(identifier: "stub.slow", behavior: .succeed(delayNanoseconds: 150_000_000))
        await registry.register(stub, autoPreferred: true)
        let delivery = AKAdDeliveryCoordinator(registry: registry, fallback: fallback)
        let providerConfig = AKAdProviderConfiguration(requestTimeoutSeconds: 2)

        let first = TestFixtures.request()
        let second = TestFixtures.request()
        async let a = delivery.load(first, providerConfiguration: providerConfig)
        async let b = delivery.load(second, providerConfiguration: providerConfig)
        let (r1, r2) = try await (a, b)
        XCTAssertEqual(r1.id, r2.id)
        let loads = await stub.loadCount
        XCTAssertEqual(loads, 1)
        let inFlight = await delivery.inFlightCount()
        XCTAssertEqual(inFlight, 0)
    }

    func testCancellationStopsPendingRequest() async throws {
        let registry = AKAdProviderRegistry()
        let fallback = AKAdFallbackManager()
        let stub = StubAdProvider(identifier: "stub.pending", behavior: .succeed(delayNanoseconds: 2_000_000_000))
        await registry.register(stub, autoPreferred: true)
        let delivery = AKAdDeliveryCoordinator(registry: registry, fallback: fallback)
        let providerConfig = AKAdProviderConfiguration(requestTimeoutSeconds: 5)

        let request = TestFixtures.request()
        let task = Task {
            try await delivery.load(request, providerConfiguration: providerConfig)
        }
        try await Task.sleep(nanoseconds: 120_000_000)
        await delivery.cancel(requestID: request.id)

        do {
            _ = try await task.value
            XCTFail("Cancelled request must not complete with an advertisement")
        } catch {
            XCTAssertEqual(error as? AKAdError, .cancelled)
        }
        let cancelCount = await stub.cancelCount
        XCTAssertEqual(cancelCount, 1)
        let inFlight = await delivery.inFlightCount()
        XCTAssertEqual(inFlight, 0)
    }

    func testTimedOutRequestCancelsProviderAndThrowsTimeout() async {
        let registry = AKAdProviderRegistry()
        let fallback = AKAdFallbackManager()
        let stub = StubAdProvider(identifier: "stub.hang", behavior: .succeed(delayNanoseconds: 2_000_000_000))
        await registry.register(stub, autoPreferred: true)
        let delivery = AKAdDeliveryCoordinator(registry: registry, fallback: fallback)
        let providerConfig = AKAdProviderConfiguration(requestTimeoutSeconds: 0.15)

        do {
            _ = try await delivery.load(TestFixtures.request(), providerConfiguration: providerConfig)
            XCTFail("Timed out request must fail")
        } catch {
            XCTAssertEqual(error as? AKAdError, .timeout)
        }
        let cancelCount = await stub.cancelCount
        XCTAssertEqual(cancelCount, 1)
        let inFlight = await delivery.inFlightCount()
        XCTAssertEqual(inFlight, 0)
    }

    // MARK: - Debug test loads

    #if DEBUG
    func testDebugTestLoadsUseMockProviderAndRespectSafetyRules() async throws {
        let config = TestFixtures.configuration(types: [.native], rules: TestFixtures.rules(minimumSongs: 10, probability: 0))
        let engine = await makeEngine(configuration: config)

        // Frequency and per-type switches are bypassed for explicit test loads,
        // but only the mock provider is used.
        let audio = try await engine.debugLoadTest(type: .audio)
        XCTAssertEqual(audio.providerID, AKAdProviderIdentifier.mock)
        XCTAssertTrue(audio.isDebugTest)
        XCTAssertTrue(audio.isTestAd)
        XCTAssertEqual(audio.adType, .audio)
        let native = try await engine.debugLoadTest(type: .native)
        XCTAssertEqual(native.adType, .native)

        // Mock simulation applies once and then clears.
        await engine.debugSetMockSimulation(.loadingFailure)
        do {
            _ = try await engine.debugLoadTest(type: .banner)
            XCTFail("Simulated loading failure must fail once")
        } catch {
            XCTAssertEqual(error as? AKAdError, .loadFailed("Simulated advertisement loading failure"))
        }
        let recovered = try await engine.debugLoadTest(type: .banner)
        XCTAssertEqual(recovered.adType, .banner)

        let stats = await engine.statistics()
        XCTAssertEqual(stats.adsRequested, 4)
        XCTAssertEqual(stats.adsLoaded, 3)
        XCTAssertEqual(stats.loadingFailures, 1)

        // Subscription state is not bypassed by debug tests.
        let adFreeHost = TestFixtures.hostContext(subscription: .adFreeSubscriber)
        await engine.updateHostContext(adFreeHost)
        do {
            _ = try await engine.debugLoadTest(type: .native)
            XCTFail("Debug tests must not bypass ad-free subscriptions")
        } catch {
            XCTAssertEqual(error as? AKAdError, .subscriptionAdFree)
        }

        // Disabled configuration also blocks debug test loads.
        var disabled = config
        disabled.isEnabled = false
        await engine.configure(configuration: disabled)
        do {
            _ = try await engine.debugLoadTest(type: .native)
            XCTFail("Disabled configuration must block debug test loads")
        } catch {
            XCTAssertEqual(error as? AKAdError, .advertisingDisabled)
        }
    }

    func testSimulatedProviderUnavailabilityIsOneShotForDebugTests() async throws {
        let config = TestFixtures.configuration(types: [.native])
        let engine = await makeEngine(configuration: config)
        await engine.debugSetMockSimulation(.providerUnavailable)
        do {
            _ = try await engine.debugLoadTest(type: .native)
            XCTFail("Simulated provider unavailability must fail once")
        } catch {
            XCTAssertEqual(error as? AKAdError, .providerUnavailable("Simulated provider unavailability"))
        }
        let recovered = try await engine.debugLoadTest(type: .native)
        XCTAssertEqual(recovered.adType, .native)
        XCTAssertEqual(recovered.providerID, AKAdProviderIdentifier.mock)
    }
    #endif
}
