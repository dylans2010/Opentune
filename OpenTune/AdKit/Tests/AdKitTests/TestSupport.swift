import XCTest
@testable import AdKit

final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.date = start
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        date = date.addingTimeInterval(seconds)
        lock.unlock()
    }
}

enum TestFixtures {
    static let start = Date(timeIntervalSince1970: 1_700_000_000)

    static func rules(
        isEnabled: Bool = true,
        minimumInterval: TimeInterval = 30,
        minimumSongs: Int = 0,
        maxSession: Int = 30,
        maxHour: Int = 12,
        maxDay: Int = 60,
        nativeSpacing: Int = 0,
        sponsoredFrequency: Int = 0,
        probability: Double = 1.0,
        launchGrace: TimeInterval = 0,
        cooldown: TimeInterval = 15,
        consecutive: Int = 2
    ) -> AKAdFrequencyRules {
        AKAdFrequencyRules(
            isEnabled: isEnabled,
            minimumIntervalSeconds: minimumInterval,
            minimumSongsBetweenAudioAds: minimumSongs,
            maximumAdsPerSession: maxSession,
            maximumAdsPerHour: maxHour,
            maximumAdsPerDay: maxDay,
            nativeAdSpacing: nativeSpacing,
            sponsoredContentFrequency: sponsoredFrequency,
            probability: probability,
            launchGracePeriodSeconds: launchGrace,
            cooldownSeconds: cooldown,
            consecutiveAdLimit: consecutive
        )
    }

    static func configuration(
        isEnabled: Bool = true,
        types: Set<AKAdType> = Set(AKAdType.allCases),
        killSwitch: Bool = false,
        rules: AKAdFrequencyRules = TestFixtures.rules(),
        provider: AKAdProviderPreference = .mock
    ) -> AKAdConfiguration {
        AKAdConfiguration(
            environment: .testing,
            isEnabled: isEnabled,
            enabledAdTypes: types,
            frequency: AKAdFrequencyConfiguration(preset: .custom, customRules: rules),
            providerPreference: provider,
            isEmergencyKillSwitchActive: killSwitch,
            allowPersonalizedAds: false,
            allowAutomaticTrackingPrompt: false,
            testMode: true
        )
    }

    static func hostContext(
        source: AKAdContentSource = .firstParty,
        subscription: AKAdSubscriptionStatus = .free,
        consent: AKAdConsentStatus = .granted,
        requiresConsent: Bool = false,
        isAppleMusicActive: Bool = false,
        isCarPlayActive: Bool = false,
        isExcludedMode: Bool = false
    ) -> AKAdEligibilityContext {
        AKAdEligibilityContext(
            subscriptionStatus: subscription,
            contentSource: source,
            isForeground: true,
            isCarPlayActive: isCarPlayActive,
            isAppleMusicActive: isAppleMusicActive,
            isExcludedPlaybackModeActive: isExcludedMode,
            excludedPlaybackModeName: isExcludedMode ? "DJ" : nil,
            consentStatus: consent,
            trackingStatus: .unavailable,
            requiresConsentForProvider: requiresConsent
        )
    }

    static func request(
        placement: AKAdPlacement = .home,
        type: AKAdType = .native,
        context: AKAdRequestContext = AKAdRequestContext(contentSource: .firstParty)
    ) -> AKAdRequest {
        AKAdRequest(
            placement: placement,
            adType: type,
            sessionID: UUID(),
            requestedAt: start,
            timeoutSeconds: 2,
            context: context
        )
    }
}

actor StubAdProvider: AKAdProvider {
    enum Behavior: Sendable {
        case succeed(delayNanoseconds: UInt64)
        case fail(AKAdError)
        case delayThenFail(delayNanoseconds: UInt64, error: AKAdError)
    }

    nonisolated let identifier: String
    nonisolated let displayName: String
    nonisolated let capabilities: AKAdProviderCapabilities
    private let behavior: Behavior
    private(set) var loadCount = 0
    private(set) var cancelCount = 0
    private(set) var impressionCount = 0
    private(set) var clickCount = 0
    private var lastError: String?

    init(
        identifier: String,
        behavior: Behavior,
        capabilities: AKAdProviderCapabilities = AKAdProviderCapabilities(
            supportedAdTypes: Set(AKAdType.allCases),
            requiresConsent: false,
            supportsTestAds: true,
            supportsAudio: true,
            supportsVideo: true,
            supportsImpressionCallbacks: true,
            supportsClickCallbacks: true,
            supportsRequestCancellation: true,
            requiresNetwork: false,
            isMockOnly: false
        )
    ) {
        self.identifier = identifier
        self.displayName = identifier
        self.behavior = behavior
        self.capabilities = capabilities
    }

    func status() async -> AKAdProviderStatus {
        AKAdProviderStatus(
            identifier: identifier,
            displayName: displayName,
            initialization: .ready,
            isAvailable: true,
            availabilityDetail: nil,
            isConfigurationValid: true,
            configurationDetail: "Stub ready",
            supportedAdTypes: capabilities.supportedAdTypes,
            isTestMode: true,
            requiresConsent: capabilities.requiresConsent,
            isMockOnly: false,
            lastError: lastError
        )
    }

    func initialize(configuration: AKAdProviderConfiguration) async {}

    func load(_ request: AKAdRequest) async throws -> AKAdResponse {
        loadCount += 1
        switch behavior {
        case .succeed(let delay):
            if delay > 0 {
                try await Task.sleep(nanoseconds: delay)
            }
            let now = Date()
            return AKAdResponse(
                requestID: request.id,
                providerID: identifier,
                placement: request.placement,
                adType: request.adType,
                creative: AKAdCreative(
                    advertiserName: "Stub Advertiser",
                    headline: "Stub Advertisement",
                    body: "Stub body",
                    callToAction: "Open",
                    durationSeconds: 1,
                    isTest: true
                ),
                loadedAt: now,
                expiresAt: now.addingTimeInterval(3600),
                loadDuration: 0.01,
                isTestAd: true,
                isDebugTest: request.context.isDebugTest
            )
        case .fail(let error):
            lastError = error.localizedDescription
            throw error
        case .delayThenFail(let delay, let error):
            try await Task.sleep(nanoseconds: delay)
            lastError = error.localizedDescription
            throw error
        }
    }

    func cancel(requestID: UUID) async {
        cancelCount += 1
    }

    func recordImpression(for response: AKAdResponse) async {
        impressionCount += 1
    }

    func recordClick(for response: AKAdResponse) async {
        clickCount += 1
    }

    func clearCache() async {}
}
