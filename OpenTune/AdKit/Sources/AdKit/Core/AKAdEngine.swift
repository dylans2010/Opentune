import Foundation

/// The AdKit engine coordinates eligibility, frequency, provider delivery,
/// queueing, statistics, privacy and diagnostics. All shared mutable state is
/// actor isolated.
public actor AKAdEngine {
    public let registry: AKAdProviderRegistry
    public let delivery: AKAdDeliveryCoordinator
    public let queue: AKAdQueueManager
    public let preload: AKAdPreloadManager
    public let scheduler: AKAdScheduler
    public let frequency: AKAdFrequencyController
    public let eligibility: AKAdEligibilityManager
    public let cooldown: AKAdCooldownManager
    public let sessionManager: AKAdSessionManager
    public let analytics: AKAdAnalyticsManager
    public let impressions: AKAdImpressionTracker
    public let clicks: AKAdClickTracker
    public let fallback: AKAdFallbackManager
    public let performance: AKAdPerformanceMonitor
    public let diagnostics: AKAdDiagnosticsManager
    public let privacy: AKAdPrivacyManager

    private let clock: @Sendable () -> Date
    private var configuration: AKAdConfiguration
    private var hostContext: AKAdEligibilityContext
    private var providersRegistered = false
    private var lastSuppression: AKAdSuppressionReason?
    private var lastEligibilityDecision: AKAdEligibilityDecision = .eligible
    private var recentResponses: [UUID: AKAdResponse] = [:]
    private var recentOrder: [UUID] = []
    private var completedResponses: Set<UUID> = []

    #if DEBUG
    public private(set) var mockProvider: AKMockAdProvider?
    #endif

    public init(
        configuration: AKAdConfiguration = .productionDefault(),
        hostContext: AKAdEligibilityContext = AKAdEligibilityContext(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.clock = clock
        self.configuration = configuration
        self.hostContext = hostContext
        let registry = AKAdProviderRegistry()
        let fallback = AKAdFallbackManager()
        self.registry = registry
        self.fallback = fallback
        self.delivery = AKAdDeliveryCoordinator(registry: registry, fallback: fallback)
        self.queue = AKAdQueueManager(maximumCount: configuration.maximumCachedAds, clock: clock)
        self.preload = AKAdPreloadManager(clock: clock)
        self.scheduler = AKAdScheduler(clock: clock)
        self.frequency = AKAdFrequencyController(
            rules: configuration.frequency.resolvedRules(),
            sessionStartedAt: clock(),
            clock: clock
        )
        self.eligibility = AKAdEligibilityManager()
        self.cooldown = AKAdCooldownManager(clock: clock)
        self.sessionManager = AKAdSessionManager(sessionStartedAt: clock(), clock: clock)
        self.analytics = AKAdAnalyticsManager()
        self.impressions = AKAdImpressionTracker()
        self.clicks = AKAdClickTracker()
        self.performance = AKAdPerformanceMonitor()
        self.diagnostics = AKAdDiagnosticsManager()
        self.privacy = AKAdPrivacyManager()
    }

    private func ensureProvidersRegistered() async {
        guard !providersRegistered else { return }
        providersRegistered = true
        await registry.register(AKNoAdProvider(), autoPreferred: false)
        await registry.register(await AKGoogleAdMobProvider(), autoPreferred: true)
        await registry.register(AKListenifyAdProvider(clock: clock), autoPreferred: true)
        await registry.register(AKCustomAdProvider(clock: clock), autoPreferred: true)
        #if DEBUG
        let mock = AKMockAdProvider(clock: clock)
        mockProvider = mock
        await registry.register(mock, autoPreferred: true)
        #endif
        await registry.setPreference(configuration.providerPreference)
        await scheduler.setHandler { [weak self] placement, type in
            _ = await self?.preloadAd(placement: placement, type: type)
        }
    }

    // MARK: - Configuration

    public func configure(configuration: AKAdConfiguration, hostContext: AKAdEligibilityContext? = nil) async {
        await ensureProvidersRegistered()
        self.configuration = configuration
        if let hostContext {
            self.hostContext = hostContext
        }
        await frequency.updateRules(configuration.frequency.resolvedRules())
        await queue.configure(maximumCount: configuration.maximumCachedAds)
        await privacy.configure(
            allowPersonalizedAds: configuration.allowPersonalizedAds,
            allowAutomaticTrackingPrompt: configuration.allowAutomaticTrackingPrompt
        )
        await registry.setPreference(configuration.providerPreference)
        // Lazy initialization: automatic selection starts a provider only when
        // an ad is actually requested. An explicit selection is prepared here
        // so the debug UI reports real configuration validity.
        if configuration.providerPreference != .automatic, configuration.providerPreference != .none {
            if let provider = await registry.activeProvider() {
                await provider.initialize(configuration: configuration.providerConfiguration())
            }
        }
    }

    public func currentConfiguration() -> AKAdConfiguration {
        configuration
    }

    public func updateHostContext(_ context: AKAdEligibilityContext) {
        hostContext = context
    }

    public func currentHostContext() -> AKAdEligibilityContext {
        hostContext
    }

    public func setPrivacyConsent(_ status: AKAdConsentStatus) async {
        await privacy.updateConsentStatus(status)
        await diagnostics.log("Consent status updated: \(status.rawValue)")
    }

    @discardableResult
    public func refreshConsent() async -> AKAdConsentStatus {
        // Prefer a provider that can answer consent (Google UMP) over a
        // lazily inactive or non-consent provider (for example the debug
        // mock). Otherwise consent stays unknown and every request is blocked.
        var provider = await registry.activeProvider()
        if !(provider is AKAdConsentHandling) {
            let candidates = await registry.candidateProviders()
            if let consentProvider = candidates.first(where: { $0 is AKAdConsentHandling }) {
                provider = consentProvider
            }
        }
        let status = await privacy.refreshConsent(using: provider)
        await diagnostics.log("Consent refresh: \(status.rawValue)")
        return status
    }

    public func updateProviderPreference(_ preference: AKAdProviderPreference) async {
        await ensureProvidersRegistered()
        configuration.providerPreference = preference
        await registry.setPreference(preference)
        await delivery.cancelAll()
        await preload.cancelAll()
        await queue.removeAll()
        await scheduler.cancelAll()
        await fallback.reset()
        lastSuppression = nil
        if preference != .automatic, preference != .none {
            if let provider = await registry.activeProvider() {
                await provider.initialize(configuration: configuration.providerConfiguration())
            }
        }
        await diagnostics.log("Provider preference set: \(preference.rawValue)")
    }

    // MARK: - Context helpers

    private func providerCapabilitiesForDisplay() async -> AKAdProviderCapabilities {
        let candidates = await registry.candidateProviders()
        if let first = candidates.first {
            return first.capabilities
        }
        return AKAdProviderCapabilities(supportedAdTypes: [], requiresConsent: true)
    }

    private func combinedContext(for capabilities: AKAdProviderCapabilities) async -> AKAdEligibilityContext {
        var context = hostContext
        let effective = await privacy.effectiveConsent(for: capabilities.requiresConsent)
        let privacySnapshot = await privacy.snapshot()
        context.consentStatus = effective
        context.trackingStatus = privacySnapshot.trackingStatus
        context.requiresConsentForProvider = capabilities.requiresConsent
        return context
    }

    private func buildRequest(
        placement: AKAdPlacement,
        type: AKAdType,
        isDebugTest: Bool = false,
        providerID: String? = nil,
        contentSourceOverride: AKAdContentSource? = nil
    ) async -> AKAdRequest {
        let session = await sessionManager.currentSession()
        let source = contentSourceOverride ?? hostContext.contentSource
        return AKAdRequest(
            placement: placement,
            adType: type,
            sessionID: session.id,
            requestedAt: clock(),
            timeoutSeconds: configuration.requestTimeoutSeconds,
            context: AKAdRequestContext(
                nonPersonalized: !configuration.allowPersonalizedAds,
                contextualKeywords: ["music"],
                contentSource: source,
                isDebugTest: isDebugTest
            ),
            providerID: providerID
        )
    }

    // MARK: - Eligibility snapshot

    public func currentEligibilityStatus() async -> (decision: AKAdEligibilityDecision, context: AKAdEligibilityContext) {
        await ensureProvidersRegistered()
        let capabilities = await providerCapabilitiesForDisplay()
        let context = await combinedContext(for: capabilities)
        let type = AKAdType.allCases.first(where: { configuration.isAdTypeEnabled($0) }) ?? .native
        let placement = AKAdPlacement.allCases.first(where: { $0.allows(type) && !$0.isProhibitedSurface }) ?? .home
        let decision = await eligibility.evaluate(
            placement: placement,
            adType: type,
            context: context,
            configuration: configuration,
            providerCapabilities: capabilities
        )
        lastEligibilityDecision = decision
        return (decision, context)
    }

    // MARK: - Loading

    /// Full advertisement request pipeline: kill switch, eligibility, frequency,
    /// cooldown, cache, provider delivery and statistics.
    public func load(_ request: AKAdRequest) async throws -> AKAdResponse {
        await ensureProvidersRegistered()

        if configuration.isEmergencyKillSwitchActive {
            let decision = AKAdEligibilityDecision.blocked(.emergencyKillSwitch, "The remote emergency kill switch is active.")
            lastSuppression = decision.reason
            lastEligibilityDecision = decision
            await analytics.recordBlocked(placement: request.placement, adType: request.adType, reason: .emergencyKillSwitch)
            throw AKAdError.emergencyKillSwitchActive
        }

        let candidates = await registry.candidateProviders(explicitID: request.providerID)
        let capabilities = candidates.first?.capabilities
            ?? AKAdProviderCapabilities(supportedAdTypes: [], requiresConsent: false)
        let context = await combinedContext(for: capabilities)
        let decision = await eligibility.evaluate(
            placement: request.placement,
            adType: request.adType,
            context: context,
            configuration: configuration,
            providerCapabilities: candidates.isEmpty ? nil : capabilities
        )
        lastEligibilityDecision = decision
        guard decision.isEligible else {
            lastSuppression = decision.reason
            await analytics.recordBlocked(placement: request.placement, adType: request.adType, reason: decision.reason ?? .ineligible, detail: decision.detail)
            throw mapEligibilityError(decision, placement: request.placement, type: request.adType)
        }

        guard !candidates.isEmpty else {
            lastSuppression = .providerUnavailable
            await analytics.recordBlocked(placement: request.placement, adType: request.adType, reason: .providerUnavailable, detail: "No usable provider")
            throw AKAdError.providerUnavailable(request.providerID ?? configuration.providerPreference.displayName)
        }

        let frequencyDecision = await frequency.evaluate(request, now: clock())
        guard frequencyDecision.allowed else {
            lastSuppression = frequencyDecision.reason
            await analytics.recordBlocked(placement: request.placement, adType: request.adType, reason: frequencyDecision.reason ?? .frequencyLimit, detail: frequencyDecision.detail)
            throw mapFrequencyError(frequencyDecision)
        }

        let cooldownRemaining = await cooldown.remaining(for: request.placement, at: clock())
        if cooldownRemaining > 0 {
            lastSuppression = .cooldown
            await analytics.recordBlocked(placement: request.placement, adType: request.adType, reason: .cooldown, detail: "Cooldown active")
            throw AKAdError.cooldownActive(cooldownRemaining)
        }

        // A preloaded ad satisfies the request without another network call.
        if !request.context.isDebugTest,
           let queued = await queue.dequeue(placement: request.placement, type: request.adType, now: clock()) {
            storeRecent(queued)
            lastSuppression = nil
            return queued
        }

        return try await performProviderLoad(request)
    }

    private func performProviderLoad(_ request: AKAdRequest) async throws -> AKAdResponse {
        guard !request.context.isDebugTest,
              let queued = await queue.dequeue(placement: request.placement, type: request.adType, now: clock()) else {
            await analytics.recordRequested(request, at: clock())
            let started = clock()
            #if DEBUG
            if let mockProvider,
               (await mockProvider.currentSimulation()) == .providerUnavailable,
               request.providerID == mockProvider.identifier || configuration.providerPreference == .mock {
                await mockProvider.setSimulation(.none)
                throw AKAdError.providerUnavailable("Simulated provider unavailability")
            }
            #endif
            do {
                let response = try await delivery.load(
                    request,
                    explicitProviderID: request.providerID,
                    providerConfiguration: configuration.providerConfiguration()
                )
                guard !response.isExpired(at: clock()) else {
                    throw AKAdError.expired
                }
                lastSuppression = nil
                storeRecent(response)
                await analytics.recordLoaded(response, at: clock())
                await performance.recordLoad(duration: max(response.loadDuration, clock().timeIntervalSince(started)), providerID: response.providerID)
                await diagnostics.log("Loaded \(response.adType.rawValue) from \(response.providerID)")
                return response
            } catch {
                lastSuppression = (error as? AKAdError)?.suppressionReason ?? .loadFailed
                await analytics.recordLoadFailed(
                    placement: request.placement,
                    adType: request.adType,
                    providerID: request.providerID,
                    error: error,
                    duration: clock().timeIntervalSince(started),
                    at: clock()
                )
                await diagnostics.log("Load failed for \(request.adType.rawValue)")
                throw error
            }
        }
        storeRecent(queued)
        lastSuppression = nil
        return queued
    }

    // MARK: - Preloading and scheduling

    @discardableResult
    public func preloadAd(placement: AKAdPlacement, type: AKAdType) async -> AKAdResponse? {
        await ensureProvidersRegistered()
        if configuration.isEmergencyKillSwitchActive { return nil }
        guard configuration.isEnabled, configuration.isPlacementEnabled(placement), configuration.isAdTypeEnabled(type) else {
            return nil
        }
        if await queue.contains(placement: placement, type: type, now: clock()) { return nil }
        let key = "\(placement.rawValue)|\(type.rawValue)"
        if await preload.isPreloading(key: key) { return nil }

        let request = await buildRequest(placement: placement, type: type)
        let frequencyDecision = await frequency.evaluate(request, now: clock())
        guard frequencyDecision.allowed else { return nil }
        let cooldownRemaining = await cooldown.remaining(for: placement, at: clock())
        guard cooldownRemaining <= 0 else { return nil }
        do {
            let response = try await preload.preload(key: key) { [weak self] in
                guard let self else { throw AKAdError.cancelled }
                return try await self.performPreloadRequest(placement: placement, type: type)
            }
            _ = await queue.enqueue(response)
            return response
        } catch {
            return nil
        }
    }

    private func performPreloadRequest(placement: AKAdPlacement, type: AKAdType) async throws -> AKAdResponse {
        let request = await buildRequest(placement: placement, type: type)
        let candidates = await registry.candidateProviders(explicitID: request.providerID)
        let capabilities = candidates.first?.capabilities ?? AKAdProviderCapabilities(supportedAdTypes: [], requiresConsent: true)
        let context = await combinedContext(for: capabilities)
        let decision = await eligibility.evaluate(
            placement: placement,
            adType: type,
            context: context,
            configuration: configuration,
            providerCapabilities: capabilities
        )
        guard decision.isEligible else { throw mapEligibilityError(decision, placement: placement, type: type) }
        let frequencyDecision = await frequency.evaluate(request, now: clock())
        guard frequencyDecision.allowed else { throw mapFrequencyError(frequencyDecision) }
        let cooldownRemaining = await cooldown.remaining(for: placement, at: clock())
        guard cooldownRemaining <= 0 else { throw AKAdError.cooldownActive(cooldownRemaining) }
        await analytics.recordRequested(request, at: clock())
        do {
            let response = try await delivery.load(
                request,
                explicitProviderID: request.providerID,
                providerConfiguration: configuration.providerConfiguration()
            )
            guard !response.isExpired(at: clock()) else { throw AKAdError.expired }
            await analytics.recordLoaded(response, at: clock())
            await performance.recordLoad(duration: response.loadDuration, providerID: response.providerID)
            storeRecent(response)
            return response
        } catch {
            await analytics.recordLoadFailed(
                placement: placement,
                adType: type,
                providerID: request.providerID,
                error: error,
                duration: nil,
                at: clock()
            )
            throw error
        }
    }

    /// Schedules a single future preload opportunity, driven by the frequency
    /// engine and `AKAdScheduler` instead of polling.
    public func schedulePreload(placement: AKAdPlacement, type: AKAdType) async {
        await ensureProvidersRegistered()
        guard configuration.isEnabled,
              !configuration.isEmergencyKillSwitchActive,
              configuration.isPlacementEnabled(placement),
              configuration.isAdTypeEnabled(type) else { return }
        let request = await buildRequest(placement: placement, type: type)
        let now = clock()
        // Load immediately when allowed; otherwise schedule the next eligible
        // time. Disabled frequency returns no time and is never polled.
        let decision = await frequency.evaluate(request, now: now)
        let next: Date
        if decision.allowed {
            next = now
        } else if let eligibleAt = await frequency.nextEligibleDate(for: request, now: now) {
            next = eligibleAt
        } else {
            return
        }
        await scheduler.schedule(placement: placement, type: type, at: next)
    }

    public func nextScheduledDate() async -> Date? {
        await scheduler.nextScheduledDate()
    }

    // MARK: - Presentation events

    public func recordDisplayed(_ response: AKAdResponse, at date: Date? = nil) async {
        let now = date ?? clock()
        storeRecent(response)
        guard await impressions.record(responseID: response.id, at: now) else { return }
        await analytics.recordDisplayed(response, at: now)
        await sessionManager.recordAdDisplayed(placement: response.placement, type: response.adType, at: now)
        await frequency.registerAdDisplayed(at: now, placement: response.placement, type: response.adType)
        let rules = await frequency.currentRules()
        await cooldown.start(seconds: rules.cooldownSeconds, from: now)
        await cooldown.start(placement: response.placement, seconds: rules.cooldownSeconds, from: now)
        if let provider = await registry.provider(for: response.providerID) {
            await provider.recordImpression(for: response)
        }
        await diagnostics.log("Displayed \(response.adType.rawValue) on \(response.placement.rawValue)")
    }

    public func recordClicked(_ response: AKAdResponse) async {
        storeRecent(response)
        await recordClicked(responseID: response.id)
    }

    public func recordClicked(responseID: UUID) async {
        guard let stored = recentResponses[responseID] else { return }
        guard await clicks.record(responseID: responseID, at: clock()) else { return }
        await analytics.recordClicked(stored, at: clock())
        if let provider = await registry.provider(for: stored.providerID) {
            await provider.recordClick(for: stored)
        }
    }

    public func recordSkipped(_ response: AKAdResponse) async {
        storeRecent(response)
        await analytics.recordSkipped(response, at: clock())
        await sessionManager.recordAdSkipped()
        await frequency.registerAdSkipped(at: clock())
    }

    public func recordCompleted(_ response: AKAdResponse, skipped: Bool = false) async {
        storeRecent(response)
        if skipped {
            await recordSkipped(response)
            return
        }
        guard completedResponses.insert(response.id).inserted else { return }
        await analytics.recordCompleted(response, at: clock())
    }

    public func recordFailedPresentation(response: AKAdResponse, message: String) async {
        await analytics.recordLoadFailed(
            placement: response.placement,
            adType: response.adType,
            providerID: response.providerID,
            error: AKAdError.presentationFailed(message),
            duration: nil,
            at: clock()
        )
        lastSuppression = .loadFailed
    }

    public func handleProviderEvent(_ event: AKAdProviderReportedEvent) async {
        switch event {
        case .impression(let responseID):
            if let response = recentResponses[responseID] {
                await recordDisplayed(response, at: clock())
            }
        case .click(let responseID):
            await recordClicked(responseID: responseID)
        case .rewarded(let responseID):
            if let response = recentResponses[responseID] {
                await recordCompleted(response, skipped: false)
            }
        case .dismissed(let responseID):
            if let response = recentResponses[responseID] {
                if response.adType == .rewarded {
                    if !completedResponses.contains(responseID) {
                        await recordSkipped(response)
                    }
                } else {
                    await recordCompleted(response, skipped: false)
                }
            }
        case .failed(let responseID, let message):
            if let response = recentResponses[responseID] {
                await recordFailedPresentation(response: response, message: message)
            }
        case .presented:
            break
        }
    }

    public func recordSongPlayed() async {
        await sessionManager.recordSongPlayed()
        await frequency.registerSongPlayed()
    }

    // MARK: - Cancellation and resets

    public func cancel(requestID: UUID) async {
        await delivery.cancel(requestID: requestID)
    }

    public func cancelAllPending() async {
        await delivery.cancelAll()
        await preload.cancelAll()
        await scheduler.cancelAll()
    }

    public func resetCooldown() async {
        await cooldown.reset()
        await frequency.resetCooldown()
        await preload.resetThrottle()
        await fallback.reset()
        lastSuppression = nil
        await diagnostics.log("Cooldown reset")
    }

    public func clearQueue() async {
        await queue.removeAll()
        await preload.cancelAll()
        await scheduler.cancelAll()
        await diagnostics.log("Advertisement queue cleared")
    }

    public func clearCache() async {
        await queue.removeAll()
        await preload.cancelAll()
        await delivery.cancelAll()
        for provider in await allProviders() {
            await provider.clearCache()
        }
        await diagnostics.log("Advertisement cache cleared")
    }

    public func resetStatistics() async {
        await analytics.reset()
        await performance.reset()
        await sessionManager.resetCounters()
        await frequency.resetStatistics()
        await impressions.reset()
        await clicks.reset()
        completedResponses.removeAll()
        lastSuppression = nil
        lastEligibilityDecision = .eligible
        await diagnostics.log("Advertisement statistics reset")
    }

    // MARK: - Status and snapshots

    public func providerStatuses() async -> [AKAdProviderStatus] {
        await ensureProvidersRegistered()
        return await registry.allStatuses()
    }

    public func activeProviderStatus() async -> AKAdProviderStatus? {
        await ensureProvidersRegistered()
        return await registry.activeStatus()
    }

    public func providerInstance(for identifier: String) async -> (any AKAdProvider)? {
        await ensureProvidersRegistered()
        return await registry.provider(for: identifier)
    }

    public func allProviders() async -> [any AKAdProvider] {
        await ensureProvidersRegistered()
        var result: [any AKAdProvider] = []
        for status in await registry.allStatuses() {
            if let provider = await registry.provider(for: status.identifier) {
                result.append(provider)
            }
        }
        return result
    }

    public func statistics(now: Date? = nil) async -> AKAdStatisticsSnapshot {
        await analytics.snapshot(now: now ?? clock())
    }

    public func session() async -> AKAdSession {
        await sessionManager.currentSession()
    }

    public func frequencySnapshot(now: Date? = nil) async -> (preset: AKAdFrequencyPreset, intensity: Int, rules: AKAdFrequencyRules) {
        let current = now ?? clock()
        let snapshot = await frequency.snapshot(now: current)
        return (configuration.frequency.preset, configuration.frequency.intensity, snapshot.rules)
    }

    public func nextEligibleDelay(placement: AKAdPlacement? = nil, type: AKAdType? = nil) async -> TimeInterval? {
        let resolvedType = type ?? AKAdType.allCases.first(where: { configuration.isAdTypeEnabled($0) }) ?? .audio
        let resolvedPlacement = placement ?? AKAdPlacement.allCases.first(where: { $0.allows(resolvedType) && !$0.isProhibitedSurface }) ?? .playbackTransition
        let request = await buildRequest(placement: resolvedPlacement, type: resolvedType)
        let now = clock()
        guard let date = await frequency.nextEligibleDate(for: request, now: now) else { return nil }
        return max(0, date.timeIntervalSince(now))
    }

    public func privacySummary() async -> String {
        await privacy.summary()
    }

    public func currentSuppressionReason() -> AKAdSuppressionReason? {
        lastSuppression
    }

    /// Clears a previous suppression reason after advertising is re-enabled.
    public func clearSuppression() {
        lastSuppression = nil
    }

    public func diagnosticsSnapshot(debugOverridesActive: Bool, notes: [String]) async -> AKAdDiagnosticsSnapshot {
        await ensureProvidersRegistered()
        let statuses = await registry.allStatuses()
        let activeStatus = await registry.activeStatus()
        let stats = await analytics.snapshot(now: clock())
        let session = await sessionManager.currentSession()
        let eligibility = await currentEligibilityStatus()
        let rules = await frequency.currentRules()
        let privacySummary = await privacy.summary()
        let events = await analytics.eventsSnapshot(limit: 100)
        return AKAdDiagnosticsSnapshot(
            generatedAt: clock(),
            environment: configuration.environment,
            isEnabled: configuration.isEnabled,
            isEmergencyKillSwitchActive: configuration.isEmergencyKillSwitchActive,
            frequencyPreset: configuration.frequency.preset,
            frequencyIntensity: configuration.frequency.intensity,
            effectiveRules: rules,
            providerPreference: configuration.providerPreference,
            activeProviderID: activeStatus?.identifier,
            providerStatuses: statuses,
            statistics: stats,
            session: session,
            eligibilityContext: eligibility.context,
            eligibilityDecision: eligibility.decision,
            suppressionReason: lastSuppression,
            privacySummary: privacySummary,
            events: events,
            debugOverridesActive: debugOverridesActive,
            notes: notes
        )
    }

    #if DEBUG
    // MARK: - Debug test loading

    /// Loads a mock test advertisement. It respects the kill switch, global
    /// enable switch, subscription state, consent and content policy, but
    /// ignores frequency limits so a developer can trigger a test request on
    /// demand. Only the mock provider is ever used.
    public func debugLoadTest(type: AKAdType) async throws -> AKAdResponse {
        await ensureProvidersRegistered()
        guard let mockProvider else { throw AKAdError.debugOnly }
        if configuration.isEmergencyKillSwitchActive {
            lastSuppression = .emergencyKillSwitch
            await analytics.recordBlocked(placement: nil, adType: type, reason: .emergencyKillSwitch)
            throw AKAdError.emergencyKillSwitchActive
        }
        guard configuration.isEnabled else {
            lastSuppression = .featureFlagOff
            await analytics.recordBlocked(placement: nil, adType: type, reason: .featureFlagOff)
            throw AKAdError.advertisingDisabled
        }

        let placement = Self.debugPlacement(for: type)
        var testConfig = configuration
        testConfig.enabledAdTypes.insert(type)
        testConfig.disabledPlacements.remove(placement)
        let capabilities = mockProvider.capabilities
        let context = await combinedContext(for: capabilities)
        var testContext = context
        if !testContext.isAppleMusicActive && !testContext.contentSource.isAppleMusicProtected {
            // Test advertisements run as first-party app functionality. Apple
            // Music protections are never overridden, even in debug builds.
            testContext.contentSource = .firstParty
        }
        let decision = await eligibility.evaluate(
            placement: placement,
            adType: type,
            context: testContext,
            configuration: testConfig,
            providerCapabilities: capabilities
        )
        lastEligibilityDecision = decision
        guard decision.isEligible else {
            lastSuppression = decision.reason
            await analytics.recordBlocked(placement: placement, adType: type, reason: decision.reason ?? .ineligible, detail: decision.detail)
            throw mapEligibilityError(decision, placement: placement, type: type)
        }
        let request = AKAdRequest(
            placement: placement,
            adType: type,
            sessionID: (await sessionManager.currentSession()).id,
            requestedAt: clock(),
            timeoutSeconds: configuration.requestTimeoutSeconds,
            context: AKAdRequestContext(
                nonPersonalized: true,
                contextualKeywords: ["test"],
                contentSource: .firstParty,
                isDebugTest: true
            ),
            providerID: mockProvider.identifier
        )
        await analytics.recordRequested(request, at: clock())
        // A developer test request must not be blocked by a previous simulated
        // failure's backoff; the simulation itself is still one-shot.
        await fallback.noteSuccess(providerID: mockProvider.identifier)
        // Provider unavailability is observed through provider.status(), so
        // consume it here before delivery skips the mock provider.
        if (await mockProvider.currentSimulation()) == .providerUnavailable {
            await mockProvider.setSimulation(.none)
            let error = AKAdError.providerUnavailable("Simulated provider unavailability")
            lastSuppression = error.suppressionReason
            await analytics.recordLoadFailed(
                placement: placement,
                adType: type,
                providerID: mockProvider.identifier,
                error: error,
                duration: nil,
                at: clock()
            )
            throw error
        }
        do {
            let response = try await delivery.load(
                request,
                explicitProviderID: mockProvider.identifier,
                providerConfiguration: testConfig.providerConfiguration()
            )
            storeRecent(response)
            lastSuppression = nil
            await analytics.recordLoaded(response, at: clock())
            await performance.recordLoad(duration: response.loadDuration, providerID: response.providerID)
            return response
        } catch {
            lastSuppression = (error as? AKAdError)?.suppressionReason ?? .loadFailed
            await analytics.recordLoadFailed(placement: placement, adType: type, providerID: mockProvider.identifier, error: error, duration: nil, at: clock())
            throw error
        }
    }

    public func debugSetMockSimulation(_ simulation: AKMockAdSimulation) async {
        await ensureProvidersRegistered()
        await mockProvider?.setSimulation(simulation)
    }

    public func debugResetMock() async {
        await mockProvider?.reset()
        await fallback.reset()
    }

    public static func debugPlacement(for type: AKAdType) -> AKAdPlacement {
        switch type {
        case .rewarded, .interstitial:
            return .appTransition
        case .audio:
            return .playbackTransition
        default:
            return .sponsoredContent
        }
    }
    #endif

    // MARK: - Helpers

    private func storeRecent(_ response: AKAdResponse) {
        if recentResponses[response.id] == nil {
            recentOrder.append(response.id)
        }
        recentResponses[response.id] = response
        if recentOrder.count > 64 {
            let overflow = recentOrder.count - 64
            for id in recentOrder.prefix(overflow) {
                recentResponses.removeValue(forKey: id)
            }
            recentOrder.removeFirst(overflow)
        }
    }

    private func mapEligibilityError(_ decision: AKAdEligibilityDecision, placement: AKAdPlacement, type: AKAdType) -> AKAdError {
        switch decision.reason {
        case .emergencyKillSwitch:
            return .emergencyKillSwitchActive
        case .featureFlagOff:
            return .advertisingDisabled
        case .disabled:
            return configuration.isEnabled ? .adTypeDisabled(type) : .advertisingDisabled
        case .prohibitedSurface:
            return placement.isProhibitedSurface ? .prohibitedPlacement(placement) : .unsupportedPlacement(placement)
        case .placementDisabled:
            return .unsupportedPlacement(placement)
        case .subscriptionAdFree:
            return .subscriptionAdFree
        case .consentMissing:
            return .consentNotGranted
        case .trackingDenied:
            return .trackingDenied
        case .appleMusicProtected:
            return .appleMusicProtected
        case .contentIneligible:
            return .contentIneligible(hostContext.contentSource)
        case .unknownContent:
            return .contentIneligible(.unknown)
        case .unsupportedFormat:
            return placement.allows(type) ? .unsupportedAdType(type) : .placementNotAllowed(placement, type)
        default:
            return .loadFailed(decision.detail ?? "Advertisement is not eligible.")
        }
    }

    private func mapFrequencyError(_ decision: AKAdFrequencyDecision) -> AKAdError {
        switch decision.reason {
        case .frequencyDisabled:
            return .frequencyCapped("frequency disabled")
        case .launchGracePeriod:
            return .launchGracePeriod(decision.retryAfter ?? 0)
        case .cooldown:
            return .cooldownActive(decision.retryAfter ?? 0)
        case .consecutiveLimit:
            return .consecutiveAdLimit
        default:
            return .frequencyCapped(decision.detail ?? "limit")
        }
    }
}
