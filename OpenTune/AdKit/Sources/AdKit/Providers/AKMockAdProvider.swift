#if DEBUG
import Foundation

/// Error modes available to the debug management controller. A mode applies to
/// the next mock load and then clears, so a simulated failure never sticks.
public enum AKMockAdSimulation: String, Codable, CaseIterable, Sendable {
    case none
    case loadingFailure
    case providerUnavailable
    case networkFailure
    case timeout

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .loadingFailure: return "Advertisement Loading Failure"
        case .providerUnavailable: return "Provider Unavailability"
        case .networkFailure: return "Network Failure"
        case .timeout: return "Advertisement Timeout"
        }
    }
}

/// Debug-only mock provider. It is compiled out of release builds completely.
public actor AKMockAdProvider: AKAdProvider {
    public nonisolated let identifier = AKAdProviderIdentifier.mock
    public nonisolated let displayName = "Mock Provider"
    public nonisolated let capabilities = AKAdProviderCapabilities(
        supportedAdTypes: Set(AKAdType.allCases),
        requiresConsent: false,
        supportsTestAds: true,
        supportsNativeRendering: false,
        supportsBannerRendering: false,
        supportsFullScreenPresentation: false,
        supportsAudio: true,
        supportsVideo: true,
        supportsImpressionCallbacks: true,
        supportsClickCallbacks: true,
        supportsRequestCancellation: true,
        requiresNetwork: false,
        isMockOnly: true
    )

    private let clock: @Sendable () -> Date
    private var configuration = AKAdProviderConfiguration()
    private var initialization: AKAdProviderInitializationState = .uninitialized
    private var simulation: AKMockAdSimulation = .none
    private var lastError: String?
    private var loadDelayNanoseconds: UInt64 = 120_000_000
    private var cancelledRequests: Set<UUID> = []
    private var impressionCount = 0
    private var clickCount = 0

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    public func initialize(configuration: AKAdProviderConfiguration) async {
        self.configuration = configuration
        initialization = .ready
    }

    public func setSimulation(_ simulation: AKMockAdSimulation) {
        self.simulation = simulation
    }

    public func currentSimulation() -> AKMockAdSimulation {
        simulation
    }

    public func setLoadDelay(milliseconds: Int) {
        loadDelayNanoseconds = UInt64(max(0, milliseconds)) * 1_000_000
    }

    public func status() async -> AKAdProviderStatus {
        let unavailableSimulation = simulation == .providerUnavailable
        return AKAdProviderStatus(
            identifier: identifier,
            displayName: displayName,
            initialization: initialization,
            isAvailable: !unavailableSimulation,
            availabilityDetail: unavailableSimulation ? "Simulated provider unavailability" : nil,
            isConfigurationValid: true,
            configurationDetail: nil,
            supportedAdTypes: capabilities.supportedAdTypes,
            isTestMode: true,
            requiresConsent: capabilities.requiresConsent,
            isMockOnly: true,
            lastError: lastError
        )
    }

    public func load(_ request: AKAdRequest) async throws -> AKAdResponse {
        let activeSimulation = simulation
        simulation = .none

        switch activeSimulation {
        case .providerUnavailable:
            lastError = "Simulated provider unavailability"
            throw AKAdError.providerUnavailable("Simulated provider unavailability")
        case .networkFailure:
            lastError = "Simulated network failure"
            throw AKAdError.networkUnavailable
        case .loadingFailure:
            lastError = "Simulated advertisement loading failure"
            throw AKAdError.loadFailed("Simulated advertisement loading failure")
        case .timeout:
            lastError = "Simulated advertisement timeout"
            throw AKAdError.timeout
        case .none:
            break
        }

        if cancelledRequests.remove(request.id) != nil {
            throw AKAdError.cancelled
        }

        if loadDelayNanoseconds > 0 {
            do {
                try await Task.sleep(nanoseconds: loadDelayNanoseconds)
            } catch {
                throw AKAdError.cancelled
            }
        }
        if Task.isCancelled || cancelledRequests.remove(request.id) != nil {
            throw AKAdError.cancelled
        }

        let now = clock()
        let creative = Self.creative(for: request.adType, now: now)
        let response = AKAdResponse(
            requestID: request.id,
            providerID: identifier,
            placement: request.placement,
            adType: request.adType,
            creative: creative,
            loadedAt: now,
            expiresAt: now.addingTimeInterval(3600),
            loadDuration: Double(loadDelayNanoseconds) / 1_000_000_000,
            isTestAd: true,
            isDebugTest: request.context.isDebugTest
        )
        lastError = nil
        return response
    }

    public func cancel(requestID: UUID) async {
        cancelledRequests.insert(requestID)
        if cancelledRequests.count > 256 {
            cancelledRequests.removeAll()
            cancelledRequests.insert(requestID)
        }
    }

    public func recordImpression(for response: AKAdResponse) async {
        impressionCount += 1
    }

    public func recordClick(for response: AKAdResponse) async {
        clickCount += 1
    }

    public func clearCache() async {
        cancelledRequests.removeAll()
    }

    public func reset() async {
        simulation = .none
        lastError = nil
        cancelledRequests.removeAll()
        impressionCount = 0
        clickCount = 0
    }

    private static func creative(for type: AKAdType, now: Date) -> AKAdCreative {
        let duration: Double? = (type == .audio || type == .video || type == .rewarded || type == .interstitial) ? 8 : nil
        let disclosure = type.defaultDisclosure
        switch type {
        case .native:
            return AKAdCreative(
                advertiserName: "Listenify Test Advertiser",
                headline: "Test Native Advertisement",
                body: "Mock native creative generated locally by AdKit for debug testing.",
                callToAction: "Learn More",
                disclosure: disclosure,
                durationSeconds: nil,
                campaignID: "mock-native",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue]
            )
        case .banner:
            return AKAdCreative(
                advertiserName: "Listenify Test Advertiser",
                headline: "Test Banner Advertisement",
                body: "Mock banner creative",
                callToAction: "Open",
                disclosure: disclosure,
                durationSeconds: nil,
                campaignID: "mock-banner",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue]
            )
        case .audio:
            return AKAdCreative(
                advertiserName: "Listenify Test Audio",
                headline: "Mock Audio Advertisement",
                body: "A simulated audio advertisement plays for a few seconds.",
                callToAction: nil,
                disclosure: disclosure,
                durationSeconds: duration,
                campaignID: "mock-audio",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue, "simulated_audio": "true"]
            )
        case .video:
            return AKAdCreative(
                advertiserName: "Listenify Test Video",
                headline: "Mock Video Advertisement",
                body: "Mock video creative for debug testing.",
                callToAction: "Watch",
                disclosure: disclosure,
                durationSeconds: duration ?? 8,
                campaignID: "mock-video",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue]
            )
        case .rewarded:
            return AKAdCreative(
                advertiserName: "Listenify Test Rewards",
                headline: "Mock Rewarded Advertisement",
                body: "Watch the mock advertisement to receive a test reward.",
                callToAction: "Claim Reward",
                disclosure: disclosure,
                durationSeconds: duration ?? 5,
                campaignID: "mock-rewarded",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue]
            )
        case .sponsoredPlaylist:
            return AKAdCreative(
                advertiserName: "Listenify Test Sponsors",
                headline: "Test Sponsored Playlist",
                body: "A mock sponsored playlist card with a clear sponsored disclosure.",
                callToAction: "View Playlist",
                disclosure: .sponsored,
                durationSeconds: nil,
                campaignID: "mock-sponsored-playlist",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue, "track_count": "20"]
            )
        case .sponsoredRecommendation:
            return AKAdCreative(
                advertiserName: "Listenify Test Sponsors",
                headline: "Test Sponsored Recommendation",
                body: "A mock sponsored recommendation that never poses as a music recommendation.",
                callToAction: "Explore",
                disclosure: .sponsored,
                durationSeconds: nil,
                campaignID: "mock-sponsored-recommendation",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue]
            )
        case .interstitial:
            return AKAdCreative(
                advertiserName: "Listenify Test Interstitial",
                headline: "Mock Interstitial Advertisement",
                body: "A mock interstitial shown at a natural app transition.",
                callToAction: "Continue",
                disclosure: disclosure,
                durationSeconds: duration ?? 5,
                campaignID: "mock-interstitial",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue]
            )
        case .firstPartyPromotional:
            return AKAdCreative(
                advertiserName: "Listenify",
                headline: "Discover Listenify Features",
                body: "A first-party promotional message from Listenify.",
                callToAction: "Learn More",
                disclosure: .promoted,
                durationSeconds: nil,
                campaignID: "mock-first-party",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue]
            )
        case .customCampaign:
            return AKAdCreative(
                advertiserName: "Listenify Test Campaign",
                headline: "Mock Custom Campaign",
                body: "A mock custom advertiser campaign creative.",
                callToAction: "Open",
                disclosure: .advertisement,
                durationSeconds: nil,
                campaignID: "mock-custom-campaign",
                isTest: true,
                providerCreativeID: "mock-\(UUID().uuidString)",
                metadata: ["mock": "true", "format": type.rawValue]
            )
        }
    }
}
#endif
