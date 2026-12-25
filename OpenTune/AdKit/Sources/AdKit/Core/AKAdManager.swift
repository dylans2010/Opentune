import Foundation
import Observation

/// Public facade for Listenify. Every advertising operation goes through
/// AdKit: configuration, requesting, presentation tracking, playback,
/// consent, diagnostics and (in debug builds only) developer overrides.
@MainActor
@Observable
public final class AKAdManager {
    public static let shared = AKAdManager()

    public private(set) var configuration: AKAdConfiguration = .productionDefault()
    public private(set) var hostEligibilityContext = AKAdEligibilityContext()
    /// Host hook used by Refresh Advertisement Configuration so AdKit can ask
    /// Listenify to fetch remote flags without depending on CloudShared.
    @ObservationIgnored public var onRemoteRefreshRequest: (@MainActor @Sendable () async -> Void)?
    public private(set) var featureFlags: AKFeatureFlagSnapshot = .productionDefault
    public private(set) var providerStatuses: [AKAdProviderStatus] = []
    public private(set) var activeProviderStatus: AKAdProviderStatus?
    public private(set) var lastSuppression: AKAdSuppressionReason?
    public private(set) var lastErrorDescription: String?
    public private(set) var eligibilityDecision: AKAdEligibilityDecision = .eligible
    public private(set) var effectiveRules: AKAdFrequencyRules = .disabled
    /// Incremented whenever configuration changes so SwiftUI placement slots
    /// can refresh only when needed.
    public private(set) var configurationRevision = 0

    #if DEBUG
    public private(set) var debugOverrides: AKAdDebugOverrides = .empty
    public private(set) var pendingMockSimulation: AKMockAdSimulation = .none
    #endif

    @ObservationIgnored public let engine: AKAdEngine
    @ObservationIgnored private var baseConfiguration: AKAdConfiguration = .productionDefault()
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private var didConfigure = false
    #if DEBUG
    @ObservationIgnored private let debugStore: AKAdDebugConfigurationStore
    #endif

    public init(engine: AKAdEngine? = nil, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.engine = engine ?? AKAdEngine()
        self.clock = clock
        #if DEBUG
        let store = AKAdDebugConfigurationStore()
        self.debugStore = store
        self.debugOverrides = store.load()
        #endif
    }

    // MARK: - Derived state

    /// True only when advertising is enabled globally and the emergency kill
    /// switch is not active.
    public var isEnabled: Bool {
        configuration.isEnabled && !configuration.isEmergencyKillSwitchActive && !featureFlags.emergencyKillSwitch
    }

    public var isKillSwitchActive: Bool {
        configuration.isEmergencyKillSwitchActive || featureFlags.emergencyKillSwitch
    }

    /// Whether a presentation surface may show an advertisement right now.
    public var isPresentationAllowed: Bool {
        isEnabled
    }

    public func isAdTypeEnabled(_ type: AKAdType) -> Bool {
        isEnabled && configuration.enabledAdTypes.contains(type) && !configuration.isEmergencyKillSwitchActive
    }

    /// Whether the app has completed its first configuration.
    public var isConfigured: Bool {
        didConfigure
    }

    // MARK: - Configuration

    /// Applies host base configuration (environment, unit IDs, audio tuning)
    /// and remote feature flags, then layers DEBUG overrides on top. Never
    /// called automatically: the host bridge invokes it at launch and when
    /// feature flags change.
    public func configure(
        baseConfiguration: AKAdConfiguration,
        featureFlags: AKFeatureFlagSnapshot,
        hostEligibilityContext: AKAdEligibilityContext
    ) async {
        self.baseConfiguration = baseConfiguration
        self.featureFlags = featureFlags
        self.hostEligibilityContext = hostEligibilityContext
        await wireProviderEvents()
        let playback = AKAdPlaybackCoordinator.shared
        playback.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                await self?.handlePlaybackEvent(event)
            }
        }
        playback.configureAudio(
            volume: baseConfiguration.audioAdNormalizedVolume,
            timeout: baseConfiguration.audioAdTimeoutSeconds
        )
        await rebuildEffectiveConfiguration()
        didConfigure = true
    }

    /// Applies updated remote feature flags without restarting the app.
    public func applyFeatureFlags(_ flags: AKFeatureFlagSnapshot) async {
        featureFlags = flags
        await rebuildEffectiveConfiguration()
    }

    /// Refreshes host eligibility facts (subscription, content source,
    /// playback mode, CarPlay). Privacy facts are managed inside AdKit.
    public func updateHostEligibilityContext(_ context: AKAdEligibilityContext) async {
        hostEligibilityContext = context
        await engine.updateHostContext(context)
        let pair = await engine.currentEligibilityStatus()
        eligibilityDecision = pair.decision
    }

    private func wireProviderEvents() async {
        let providers = await engine.allProviders()
        for provider in providers {
            if let google = provider as? AKGoogleAdMobProvider {
                google.onReportedEvent = { [weak self] event in
                    _ = Task { @MainActor [weak self] in
                        await self?.handleProviderEvent(event)
                    }
                }
            }
        }
    }

    private func rebuildEffectiveConfiguration() async {
        var next = baseConfiguration.applying(featureFlags: featureFlags)
        #if DEBUG
        next = debugOverrides.applying(to: next)
        #endif
        // The remote emergency kill switch always wins over every setting.
        next.isEmergencyKillSwitchActive = baseConfiguration.isEmergencyKillSwitchActive || featureFlags.emergencyKillSwitch

        configuration = next
        AKAdPlaybackCoordinator.shared.configureAudio(
            volume: next.audioAdNormalizedVolume,
            timeout: next.audioAdTimeoutSeconds
        )
        await engine.configure(configuration: next, hostContext: hostEligibilityContext)

        let snapshot = await engine.frequencySnapshot(now: clock())
        effectiveRules = snapshot.rules
        let pair = await engine.currentEligibilityStatus()
        eligibilityDecision = pair.decision

        if isEnabled {
            await engine.clearSuppression()
            if lastSuppression == .disabled || lastSuppression == .featureFlagOff || lastSuppression == .emergencyKillSwitch {
                lastSuppression = nil
            }
        } else {
            await enforceDisabledRuntime()
        }

        await refreshProviderStatus()
        configurationRevision += 1
    }

    private func enforceDisabledRuntime() async {
        await engine.cancelAllPending()
        await engine.clearQueue()
        AKAdPresentationCoordinator.shared.dismissAllVisibleAds()
        await AKAdPlaybackCoordinator.shared.disableAndRestore()
        if isKillSwitchActive {
            lastSuppression = .emergencyKillSwitch
        } else if !featureFlags.isEnabled {
            lastSuppression = .featureFlagOff
        } else {
            lastSuppression = .disabled
        }
    }

    public func refreshProviderStatus() async {
        providerStatuses = await engine.providerStatuses()
        activeProviderStatus = await engine.activeProviderStatus()
        if let status = activeProviderStatus {
            if let error = status.lastError, !error.isEmpty {
                lastErrorDescription = error
            }
        }
        let snapshot = await engine.frequencySnapshot(now: clock())
        effectiveRules = snapshot.rules
    }

    // MARK: - Provider selection

    /// Switches the active provider without restarting the app. Switching
    /// cancels pending work and clears cached ads from the previous provider.
    public func selectProvider(_ preference: AKAdProviderPreference) async {
        configuration.providerPreference = preference
        baseConfiguration.providerPreference = preference
        await engine.updateProviderPreference(preference)
        await refreshProviderStatus()
        if preference == .none {
            AKAdPresentationCoordinator.shared.dismissAllVisibleAds()
        }
        configurationRevision += 1
    }

    public func providerInstance(for identifier: String) async -> (any AKAdProvider)? {
        await engine.providerInstance(for: identifier)
    }

    // MARK: - Requests

    /// Requests an advertisement on a placement. Returns nil when suppressed;
    /// advertising failures never interrupt Listenify.
    public func requestAd(placement: AKAdPlacement, type: AKAdType) async -> AKAdResponse? {
        guard isEnabled else {
            if isKillSwitchActive {
                lastSuppression = .emergencyKillSwitch
            } else if !featureFlags.isEnabled {
                lastSuppression = .featureFlagOff
            } else {
                lastSuppression = .disabled
            }
            return nil
        }
        let session = await engine.session()
        let request = AKAdRequest(
            placement: placement,
            adType: type,
            sessionID: session.id,
            requestedAt: clock(),
            timeoutSeconds: configuration.requestTimeoutSeconds,
            context: AKAdRequestContext(
                nonPersonalized: !configuration.allowPersonalizedAds,
                contextualKeywords: ["music"],
                contentSource: hostEligibilityContext.contentSource,
                isDebugTest: false
            )
        )
        do {
            let response = try await engine.load(request)
            let pair = await engine.currentEligibilityStatus()
            eligibilityDecision = pair.decision
            lastSuppression = await engine.currentSuppressionReason()
            lastErrorDescription = nil
            await refreshProviderStatus()
            return response
        } catch {
            let engineSuppression = await engine.currentSuppressionReason()
            lastSuppression = engineSuppression ?? (error as? AKAdError)?.suppressionReason ?? lastSuppression
            lastErrorDescription = error.localizedDescription
            let pair = await engine.currentEligibilityStatus()
            eligibilityDecision = pair.decision
            await refreshProviderStatus()
            return nil
        }
    }

    @discardableResult
    public func preloadAd(placement: AKAdPlacement, type: AKAdType) async -> AKAdResponse? {
        guard isEnabled else { return nil }
        let response = await engine.preloadAd(placement: placement, type: type)
        if response != nil {
            await refreshProviderStatus()
        }
        return response
    }

    public func schedulePreload(placement: AKAdPlacement, type: AKAdType) async {
        guard isEnabled else { return }
        await engine.schedulePreload(placement: placement, type: type)
    }

    /// Records that a song finished and was counted as a play. Used by the
    /// frequency controller for "songs between audio ads".
    public func noteSongPlayed() async {
        await engine.recordSongPlayed()
    }

    // MARK: - Presentation events

    public func recordDisplayed(_ response: AKAdResponse) async {
        await engine.recordDisplayed(response)
        let pair = await engine.currentEligibilityStatus()
        eligibilityDecision = pair.decision
    }

    public func recordClicked(_ response: AKAdResponse) async {
        await engine.recordClicked(response)
    }

    public func recordSkipped(_ response: AKAdResponse) async {
        await engine.recordSkipped(response)
    }

    public func recordCompleted(_ response: AKAdResponse, skipped: Bool = false) async {
        await engine.recordCompleted(response, skipped: skipped)
    }

    public func recordFailedPresentation(response: AKAdResponse, message: String) async {
        await engine.recordFailedPresentation(response: response, message: message)
        let suppression = await engine.currentSuppressionReason()
        lastSuppression = suppression ?? .loadFailed
    }

    private func handleProviderEvent(_ event: AKAdProviderReportedEvent) async {
        await engine.handleProviderEvent(event)
    }

    private func handlePlaybackEvent(_ event: AKAdPlaybackEvent) async {
        switch event {
        case .started(let response):
            await engine.recordDisplayed(response)
        case .completed(let response):
            await engine.recordCompleted(response, skipped: false)
        case .skipped(let response):
            await engine.recordSkipped(response)
        case .failed(let response, let message):
            await engine.recordFailedPresentation(response: response, message: message)
        case .timedOut(let response):
            await engine.recordFailedPresentation(response: response, message: "The audio advertisement timed out.")
        case .cancelled:
            break
        }
    }

    // MARK: - Consent and privacy

    /// Refreshes consent without automatically prompting for tracking. When a
    /// view controller is supplied, Google's UMP form is presented only if
    /// Google requires it. Callers should invoke this only when advertising
    /// is enabled and consent is needed.
    @discardableResult
    public func refreshConsent(from viewController: AnyObject? = nil) async -> AKAdConsentStatus {
        var status: AKAdConsentStatus = .unknown
        let active: AKAdProviderStatus?
        if let current = activeProviderStatus {
            active = current
        } else {
            active = await engine.activeProviderStatus()
        }
        var googleProvider: AKGoogleAdMobProvider?
        if let identifier = active?.identifier,
           let provider = await engine.providerInstance(for: identifier) as? AKGoogleAdMobProvider {
            googleProvider = provider
        } else if configuration.providerPreference == .automatic || configuration.providerPreference == .googleAdMob {
            // Google is chosen lazily in automatic mode, so it is not the
            // "active" provider before the first load. Ask it directly.
            googleProvider = await engine.providerInstance(for: AKAdProviderIdentifier.googleAdMob) as? AKGoogleAdMobProvider
        }
        if let google = googleProvider {
            // gatherConsent presents Google's UMP form only when Google
            // requires it and falls back to the top view controller.
            status = await google.gatherConsent(from: viewController)
            await engine.setPrivacyConsent(status)
            let pair = await engine.currentEligibilityStatus()
            eligibilityDecision = pair.decision
            await refreshProviderStatus()
            return status
        }
        status = await engine.refreshConsent()
        let pair = await engine.currentEligibilityStatus()
        eligibilityDecision = pair.decision
        await refreshProviderStatus()
        return status
    }

    /// Presents the privacy options form for providers that require an entry
    /// point (for example Google UMP). Only call from an explicit user action.
    @discardableResult
    public func presentPrivacyOptionsForm(from viewController: AnyObject? = nil) async -> Bool {
        let active: AKAdProviderStatus?
        if let current = activeProviderStatus {
            active = current
        } else {
            active = await engine.activeProviderStatus()
        }
        guard let identifier = active?.identifier,
              let provider = await engine.providerInstance(for: identifier) as? AKGoogleAdMobProvider else {
            return false
        }
        return await provider.presentPrivacyOptionsForm(from: viewController)
    }

    /// True when the active Google provider requires a privacy options entry
    /// point (for example under GDPR). Hosts show the entry only in that case.
    public func isPrivacyOptionsFormRequired() async -> Bool {
        let active: AKAdProviderStatus?
        if let current = activeProviderStatus {
            active = current
        } else {
            active = await engine.activeProviderStatus()
        }
        guard let identifier = active?.identifier,
              let google = await engine.providerInstance(for: identifier) as? AKGoogleAdMobProvider else {
            return false
        }
        return await google.privacyOptionsFormRequired()
    }

    // MARK: - Statistics and diagnostics

    public func statistics() async -> AKAdStatisticsSnapshot {
        await engine.statistics()
    }

    public func session() async -> AKAdSession {
        await engine.session()
    }

    public func nextEligibleDelay(placement: AKAdPlacement? = nil, type: AKAdType? = nil) async -> TimeInterval? {
        await engine.nextEligibleDelay(placement: placement, type: type)
    }

    /// Cancels pending advertisement work. Used when the host enters a
    /// prohibited context such as CarPlay or background termination.
    public func cancelAllPendingAds() async {
        await engine.cancelAllPending()
        await engine.clearQueue()
    }

    public func exportDiagnostics() async throws -> String {
        let snapshot = await engine.diagnosticsSnapshot(
            debugOverridesActive: {
                #if DEBUG
                return !debugOverrides.isEmpty
                #else
                return false
                #endif
            }(),
            notes: [
                "AdKit diagnostics export",
                "No listening history, account information or personal identifiers are included.",
            ]
        )
        return try await engine.diagnostics.exportString(snapshot)
    }

    // MARK: - DEBUG management

    #if DEBUG
    public func managementSnapshot() async -> AKAdManagementSnapshot {
        let pair = await engine.currentEligibilityStatus()
        eligibilityDecision = pair.decision
        let frequency = await engine.frequencySnapshot(now: clock())
        effectiveRules = frequency.rules
        let stats = await engine.statistics()
        let session = await engine.session()
        let delay = await engine.nextEligibleDelay()
        let engineSuppression = await engine.currentSuppressionReason()
        let privacy = await engine.privacySummary()

        let suppression: AKAdSuppressionReason?
        if isKillSwitchActive {
            suppression = .emergencyKillSwitch
        } else if !configuration.isEnabled {
            suppression = featureFlags.isEnabled ? .disabled : .featureFlagOff
        } else if frequency.preset == .disabled {
            suppression = .frequencyDisabled
        } else {
            suppression = engineSuppression ?? lastSuppression
        }

        var adTypeStates: [AKAdType: Bool] = [:]
        for type in AKAdType.allCases {
            adTypeStates[type] = configuration.enabledAdTypes.contains(type)
        }

        let flags: [String: Bool] = [
            "com.Listenify.AdKit.isEnabled": featureFlags.isEnabled,
            "com.Listenify.AdKit.nativeAds.isEnabled": featureFlags.nativeAdsEnabled,
            "com.Listenify.AdKit.bannerAds.isEnabled": featureFlags.bannerAdsEnabled,
            "com.Listenify.AdKit.audioAds.isEnabled": featureFlags.audioAdsEnabled,
            "com.Listenify.AdKit.videoAds.isEnabled": featureFlags.videoAdsEnabled,
            "com.Listenify.AdKit.rewardedAds.isEnabled": featureFlags.rewardedAdsEnabled,
            "com.Listenify.AdKit.sponsoredContent.isEnabled": featureFlags.sponsoredContentEnabled,
            "com.Listenify.AdKit.interstitialAds.isEnabled": featureFlags.interstitialAdsEnabled,
            "com.Listenify.AdKit.emergencyKillSwitch.isEnabled": featureFlags.emergencyKillSwitch,
        ]

        var simulation: AKMockAdSimulation = .none
        if let mock = await engine.mockProvider {
            simulation = await mock.currentSimulation()
        }

        return AKAdManagementSnapshot(
            isEnabled: isEnabled,
            adTypeStates: adTypeStates,
            frequencyPreset: configuration.frequency.preset,
            frequencyIntensity: configuration.frequency.intensity,
            effectiveRules: frequency.rules,
            customRules: configuration.frequency.customRules,
            providerPreference: configuration.providerPreference,
            activeProvider: activeProviderStatus,
            providerStatuses: providerStatuses,
            statistics: stats,
            session: session,
            eligibilityDecision: pair.decision,
            eligibilityContext: pair.context,
            suppressionReason: suppression,
            killSwitchActive: isKillSwitchActive,
            remoteFlags: flags,
            remoteFrequency: featureFlags.frequencyPreset.rawValue,
            remoteProvider: featureFlags.providerPreference.rawValue,
            debugOverridesActive: !debugOverrides.isEmpty,
            privacySummary: privacy,
            timeUntilNextEligibleAd: delay,
            mockSimulation: simulation
        )
    }

    private func persistDebugAndRebuild() async {
        debugStore.save(debugOverrides)
        await rebuildEffectiveConfiguration()
    }

    public func debugSetEnabled(_ enabled: Bool) async {
        debugOverrides.isEnabled = enabled
        await persistDebugAndRebuild()
    }

    public func debugSetAdType(_ type: AKAdType, enabled: Bool) async {
        debugOverrides.adTypeOverrides[type.rawValue] = enabled
        await persistDebugAndRebuild()
    }

    public func debugSetFrequencyPreset(_ preset: AKAdFrequencyPreset) async {
        debugOverrides.frequencyPreset = preset
        if preset == .custom {
            let intensity = debugOverrides.frequencyIntensity ?? max(10, configuration.frequency.intensity)
            debugOverrides.frequencyIntensity = intensity
            if debugOverrides.customRules == nil {
                debugOverrides.customRules = AKAdFrequencyCatalog.interpolatedRules(intensity: intensity)
            }
        } else {
            debugOverrides.frequencyIntensity = nil
            debugOverrides.customRules = nil
        }
        await persistDebugAndRebuild()
    }

    /// The 0–100 slider sets advertisement aggressiveness and switches to the
    /// Custom preset with interpolated, safety-clamped rules.
    public func debugSetFrequencyIntensity(_ value: Int) async {
        let clamped = min(max(value, 0), 100)
        debugOverrides.frequencyPreset = .custom
        debugOverrides.frequencyIntensity = clamped
        debugOverrides.customRules = AKAdFrequencyCatalog.interpolatedRules(intensity: clamped)
        await persistDebugAndRebuild()
    }

    public func debugSetCustomRules(_ rules: AKAdFrequencyRules) async {
        debugOverrides.frequencyPreset = .custom
        if debugOverrides.frequencyIntensity == nil {
            debugOverrides.frequencyIntensity = configuration.frequency.intensity > 0 ? configuration.frequency.intensity : 50
        }
        debugOverrides.customRules = AKAdFrequencySafety.clamp(rules)
        await persistDebugAndRebuild()
    }

    public func debugSetProviderPreference(_ preference: AKAdProviderPreference) async {
        debugOverrides.providerPreference = preference
        debugStore.save(debugOverrides)
        await engine.updateProviderPreference(preference)
        var next = baseConfiguration.applying(featureFlags: featureFlags)
        next = debugOverrides.applying(to: next)
        next.isEmergencyKillSwitchActive = baseConfiguration.isEmergencyKillSwitchActive || featureFlags.emergencyKillSwitch
        configuration = next
        await engine.configure(configuration: next, hostContext: hostEligibilityContext)
        if preference == .none {
            AKAdPresentationCoordinator.shared.dismissAllVisibleAds()
        }
        await refreshProviderStatus()
        let pair = await engine.currentEligibilityStatus()
        eligibilityDecision = pair.decision
        configurationRevision += 1
    }

    /// Restores shipped default advertisement settings by explicitly
    /// overriding remote flags off, with frequency Disabled and Automatic
    /// provider. Licensing, privacy and kill switch still apply.
    public func debugRestoreDefaultConfiguration() async {
        var defaults = AKAdDebugOverrides()
        defaults.isEnabled = false
        for type in AKAdType.allCases {
            defaults.adTypeOverrides[type.rawValue] = false
        }
        defaults.frequencyPreset = .disabled
        defaults.providerPreference = .automatic
        debugOverrides = defaults
        pendingMockSimulation = .none
        await engine.debugSetMockSimulation(.none)
        await persistDebugAndRebuild()
    }

    /// Clears every debug override so remote feature flags apply unchanged.
    public func debugResetAllOverrides() async {
        debugOverrides = .empty
        pendingMockSimulation = .none
        debugStore.clear()
        await engine.debugSetMockSimulation(.none)
        await engine.debugResetMock()
        await rebuildEffectiveConfiguration()
    }

    /// Fetches remote flags through the host hook, then re-reads persisted
    /// debug settings and re-applies the refreshed configuration.
    public func debugRefreshConfiguration() async {
        await onRemoteRefreshRequest?()
        debugOverrides = debugStore.load()
        pendingMockSimulation = .none
        await engine.debugSetMockSimulation(.none)
        await engine.debugResetMock()
        await wireProviderEvents()
        await rebuildEffectiveConfiguration()
    }

    public func debugSetMockSimulation(_ simulation: AKMockAdSimulation) async {
        pendingMockSimulation = simulation
        await engine.debugSetMockSimulation(simulation)
        await refreshProviderStatus()
    }

    public func debugRunTestAction(_ action: AKAdTestAction) async -> AKAdTestOutcome {
        switch action {
        case .requestTestNative:
            return await debugLoadTest(type: .native)
        case .requestTestBanner:
            return await debugLoadTest(type: .banner)
        case .requestTestRewarded:
            return await debugLoadAndPresent(type: .rewarded)
        case .requestTestInterstitial:
            return await debugLoadAndPresent(type: .interstitial)
        case .simulateSponsoredPlaylist:
            return await debugLoadTest(type: .sponsoredPlaylist)
        case .playMockAudio:
            return await debugPlayMockAudio()
        case .simulateLoadingFailure:
            return await debugSimulate(.loadingFailure)
        case .simulateProviderUnavailability:
            return await debugSimulate(.providerUnavailable)
        case .simulateNetworkFailure:
            return await debugSimulate(.networkFailure)
        case .simulateTimeout:
            return await debugSimulate(.timeout)
        case .resetCooldown:
            await engine.resetCooldown()
            await refreshProviderStatus()
            return AKAdTestOutcome(success: true, message: "Advertisement cooldown and backoff were reset.")
        case .clearQueue:
            await engine.clearQueue()
            await refreshProviderStatus()
            return AKAdTestOutcome(success: true, message: "The advertisement queue and scheduled opportunities were cleared.")
        case .clearCache:
            await engine.clearCache()
            await refreshProviderStatus()
            return AKAdTestOutcome(success: true, message: "Cached advertisements were cleared.")
        case .resetStatistics:
            await engine.resetStatistics()
            await refreshProviderStatus()
            let pair = await engine.currentEligibilityStatus()
            eligibilityDecision = pair.decision
            return AKAdTestOutcome(success: true, message: "Advertisement statistics were reset.")
        }
    }

    private func debugLoadTest(type: AKAdType) async -> AKAdTestOutcome {
        do {
            let response = try await engine.debugLoadTest(type: type)
            lastSuppression = await engine.currentSuppressionReason()
            lastErrorDescription = nil
            await refreshProviderStatus()
            let pair = await engine.currentEligibilityStatus()
            eligibilityDecision = pair.decision
            return AKAdTestOutcome(
                success: true,
                message: "Loaded \(type.displayName) test advertisement from the mock provider.",
                response: response
            )
        } catch {
            let engineSuppression = await engine.currentSuppressionReason()
            lastSuppression = engineSuppression ?? (error as? AKAdError)?.suppressionReason ?? lastSuppression
            lastErrorDescription = error.localizedDescription
            await refreshProviderStatus()
            let pair = await engine.currentEligibilityStatus()
            eligibilityDecision = pair.decision
            return AKAdTestOutcome(success: false, message: error.localizedDescription)
        }
    }

    private func debugLoadAndPresent(type: AKAdType) async -> AKAdTestOutcome {
        do {
            let response = try await engine.debugLoadTest(type: type)
            lastErrorDescription = nil
            await refreshProviderStatus()
            let presented = await AKAdPresentationCoordinator.shared.presentFullScreen(response: response)
            if presented {
                return AKAdTestOutcome(
                    success: true,
                    message: "Presented \(type.displayName) test advertisement.",
                    response: response,
                    didPresentFullScreen: true
                )
            }
            return AKAdTestOutcome(
                success: false,
                message: "Loaded a \(type.displayName) test advertisement, but it could not be presented.",
                response: response
            )
        } catch {
            let engineSuppression = await engine.currentSuppressionReason()
            lastSuppression = engineSuppression ?? (error as? AKAdError)?.suppressionReason ?? lastSuppression
            lastErrorDescription = error.localizedDescription
            await refreshProviderStatus()
            return AKAdTestOutcome(success: false, message: error.localizedDescription)
        }
    }

    private func debugPlayMockAudio() async -> AKAdTestOutcome {
        do {
            let response = try await engine.debugLoadTest(type: .audio)
            lastErrorDescription = nil
            await refreshProviderStatus()
            let outcome = await AKAdPlaybackCoordinator.shared.playDebugMockAudioAd(response: response)
            switch outcome {
            case .completed:
                return AKAdTestOutcome(success: true, message: "Mock audio advertisement completed and playback was restored.", response: response, didPresentFullScreen: true)
            case .skipped:
                return AKAdTestOutcome(success: true, message: "Mock audio advertisement was skipped and playback was restored.", response: response, didPresentFullScreen: true)
            case .timedOut:
                return AKAdTestOutcome(success: false, message: "Mock audio advertisement timed out and playback was restored.", response: response)
            case .failed:
                return AKAdTestOutcome(success: false, message: "Mock audio advertisement failed to play and playback was restored.", response: response)
            case .cancelled:
                return AKAdTestOutcome(success: true, message: "Mock audio advertisement was cancelled and playback was restored.", response: response)
            }
        } catch {
            let engineSuppression = await engine.currentSuppressionReason()
            lastSuppression = engineSuppression ?? (error as? AKAdError)?.suppressionReason ?? lastSuppression
            lastErrorDescription = error.localizedDescription
            await refreshProviderStatus()
            return AKAdTestOutcome(success: false, message: error.localizedDescription)
        }
    }

    private func debugSimulate(_ simulation: AKMockAdSimulation) async -> AKAdTestOutcome {
        await debugSetMockSimulation(simulation)
        return AKAdTestOutcome(
            success: true,
            message: "The mock provider will simulate \(simulation.displayName.lowercased()) on the next test request. One-shot.",
            didPresentFullScreen: false
        )
    }
    #endif
}
