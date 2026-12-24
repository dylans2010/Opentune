import Foundation

public enum AKAdProviderIdentifier {
    public static let googleAdMob = "google.admob"
    public static let listenifyAds = "listenify.ads"
    public static let custom = "custom"
    public static let mock = "mock"
    public static let none = "none"

    public static func identifier(for preference: AKAdProviderPreference) -> String? {
        switch preference {
        case .automatic: return nil
        case .googleAdMob: return googleAdMob
        case .listenifyAds: return listenifyAds
        case .custom: return custom
        case .mock: return mock
        case .none: return none
        }
    }
}

public enum AKAdProviderInitializationState: Codable, Sendable, Equatable {
    case uninitialized
    case initializing
    case ready
    case unavailable(String)
    case failed(String)

    public var displayName: String {
        switch self {
        case .uninitialized: return "Not initialized"
        case .initializing: return "Initializing"
        case .ready: return "Ready"
        case .unavailable(let reason): return "Unavailable — \(reason)"
        case .failed(let reason): return "Failed — \(reason)"
        }
    }

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

/// Declares what a provider can actually do. AdKit never requests a format a
/// provider does not support.
public struct AKAdProviderCapabilities: Codable, Sendable, Equatable {
    public var supportedAdTypes: Set<AKAdType>
    public var requiresConsent: Bool
    public var supportsTestAds: Bool
    public var supportsNativeRendering: Bool
    public var supportsBannerRendering: Bool
    public var supportsFullScreenPresentation: Bool
    public var supportsAudio: Bool
    public var supportsVideo: Bool
    public var supportsImpressionCallbacks: Bool
    public var supportsClickCallbacks: Bool
    public var supportsRequestCancellation: Bool
    public var requiresNetwork: Bool
    public var isMockOnly: Bool

    public init(
        supportedAdTypes: Set<AKAdType> = [],
        requiresConsent: Bool = true,
        supportsTestAds: Bool = false,
        supportsNativeRendering: Bool = false,
        supportsBannerRendering: Bool = false,
        supportsFullScreenPresentation: Bool = false,
        supportsAudio: Bool = false,
        supportsVideo: Bool = false,
        supportsImpressionCallbacks: Bool = false,
        supportsClickCallbacks: Bool = false,
        supportsRequestCancellation: Bool = false,
        requiresNetwork: Bool = true,
        isMockOnly: Bool = false
    ) {
        self.supportedAdTypes = supportedAdTypes
        self.requiresConsent = requiresConsent
        self.supportsTestAds = supportsTestAds
        self.supportsNativeRendering = supportsNativeRendering
        self.supportsBannerRendering = supportsBannerRendering
        self.supportsFullScreenPresentation = supportsFullScreenPresentation
        self.supportsAudio = supportsAudio
        self.supportsVideo = supportsVideo
        self.supportsImpressionCallbacks = supportsImpressionCallbacks
        self.supportsClickCallbacks = supportsClickCallbacks
        self.supportsRequestCancellation = supportsRequestCancellation
        self.requiresNetwork = requiresNetwork
        self.isMockOnly = isMockOnly
    }
}

/// Full status report for one provider. Shown in the debug management UI.
public struct AKAdProviderStatus: Codable, Sendable, Equatable {
    public var identifier: String
    public var displayName: String
    public var initialization: AKAdProviderInitializationState
    public var isAvailable: Bool
    public var availabilityDetail: String?
    public var isConfigurationValid: Bool
    public var configurationDetail: String?
    public var supportedAdTypes: Set<AKAdType>
    public var isTestMode: Bool
    public var requiresConsent: Bool
    public var isMockOnly: Bool
    public var lastError: String?

    public init(
        identifier: String,
        displayName: String,
        initialization: AKAdProviderInitializationState,
        isAvailable: Bool,
        availabilityDetail: String? = nil,
        isConfigurationValid: Bool,
        configurationDetail: String? = nil,
        supportedAdTypes: Set<AKAdType>,
        isTestMode: Bool,
        requiresConsent: Bool,
        isMockOnly: Bool,
        lastError: String? = nil
    ) {
        self.identifier = identifier
        self.displayName = displayName
        self.initialization = initialization
        self.isAvailable = isAvailable
        self.availabilityDetail = availabilityDetail
        self.isConfigurationValid = isConfigurationValid
        self.configurationDetail = configurationDetail
        self.supportedAdTypes = supportedAdTypes
        self.isTestMode = isTestMode
        self.requiresConsent = requiresConsent
        self.isMockOnly = isMockOnly
        self.lastError = lastError
    }

    public var isUsable: Bool {
        isAvailable && isConfigurationValid
    }
}

/// Provider-reported lifecycle events (for example Google's SDK impression
/// and click callbacks). Identifiers are ephemeral AdKit response IDs.
public enum AKAdProviderReportedEvent: Sendable, Equatable {
    case impression(responseID: UUID)
    case click(responseID: UUID)
    case presented(responseID: UUID)
    case dismissed(responseID: UUID)
    case rewarded(responseID: UUID)
    case failed(responseID: UUID, message: String)
}

/// Unified provider interface. Every advertising provider — Google AdMob,
/// Listenify Ads, custom, mock or none — is hidden behind this protocol.
public protocol AKAdProvider: AnyObject, Sendable {
    var identifier: String { get }
    var displayName: String { get }
    var capabilities: AKAdProviderCapabilities { get }

    func status() async -> AKAdProviderStatus
    func initialize(configuration: AKAdProviderConfiguration) async
    func load(_ request: AKAdRequest) async throws -> AKAdResponse
    func cancel(requestID: UUID) async
    func recordImpression(for response: AKAdResponse) async
    func recordClick(for response: AKAdResponse) async
    func clearCache() async
}

public extension AKAdProvider {
    func clearCache() async {}
}

/// The "no provider" adapter. It always reports unavailable and never
/// interrupts Listenify.
public actor AKNoAdProvider: AKAdProvider {
    public nonisolated let identifier = AKAdProviderIdentifier.none
    public nonisolated let displayName = "No Provider"
    public nonisolated let capabilities = AKAdProviderCapabilities(
        supportedAdTypes: [],
        requiresConsent: false,
        supportsTestAds: false,
        requiresNetwork: false
    )

    public init() {}

    public func status() async -> AKAdProviderStatus {
        AKAdProviderStatus(
            identifier: identifier,
            displayName: displayName,
            initialization: .unavailable("No advertisement provider selected"),
            isAvailable: false,
            availabilityDetail: "Advertising is turned off for this provider selection.",
            isConfigurationValid: true,
            supportedAdTypes: [],
            isTestMode: false,
            requiresConsent: false,
            isMockOnly: false
        )
    }

    public func initialize(configuration: AKAdProviderConfiguration) async {}

    public func load(_ request: AKAdRequest) async throws -> AKAdResponse {
        throw AKAdError.providerUnavailable("No advertisement provider selected")
    }

    public func cancel(requestID: UUID) async {}
    public func recordImpression(for response: AKAdResponse) async {}
    public func recordClick(for response: AKAdResponse) async {}
}

/// Owns registered providers, provider selection and availability reporting.
public actor AKAdProviderRegistry {
    private var providers: [String: any AKAdProvider] = [:]
    private var automaticOrder: [String] = []
    private var preference: AKAdProviderPreference = .automatic

    public init() {}

    public func register(_ provider: any AKAdProvider, autoPreferred: Bool = true) {
        providers[provider.identifier] = provider
        if autoPreferred, !automaticOrder.contains(provider.identifier) {
            automaticOrder.append(provider.identifier)
        }
    }

    public func setPreference(_ newPreference: AKAdProviderPreference) {
        preference = newPreference
    }

    public func currentPreference() -> AKAdProviderPreference {
        preference
    }

    public func provider(for identifier: String) -> (any AKAdProvider)? {
        providers[identifier]
    }

    public func allStatuses() async -> [AKAdProviderStatus] {
        let ordered = automaticOrder.compactMap { providers[$0] } + providers.values.filter { !automaticOrder.contains($0.identifier) }
        var statuses: [AKAdProviderStatus] = []
        var seen = Set<String>()
        for provider in ordered where seen.insert(provider.identifier).inserted {
            statuses.append(await provider.status())
        }
        return statuses
    }

    /// The provider considered active for the current preference.
    public func activeStatus() async -> AKAdProviderStatus? {
        if let explicit = AKAdProviderIdentifier.identifier(for: preference) {
            return await providers[explicit]?.status()
        }
        guard preference == .automatic else { return nil }
        let statuses = await allStatuses()
        return statuses.first(where: { automaticOrder.contains($0.identifier) && $0.isUsable })
            ?? statuses.first(where: { automaticOrder.contains($0.identifier) && $0.isAvailable })
            ?? statuses.first(where: \.isUsable)
    }

    public func activeProvider() async -> (any AKAdProvider)? {
        if let explicit = AKAdProviderIdentifier.identifier(for: preference) {
            return providers[explicit]
        }
        guard preference == .automatic else { return nil }
        let statuses = await allStatuses()
        guard let active = statuses.first(where: { automaticOrder.contains($0.identifier) && $0.isUsable })
            ?? statuses.first(where: { automaticOrder.contains($0.identifier) && $0.isAvailable })
            ?? statuses.first(where: \.isUsable) else { return nil }
        return providers[active.identifier]
    }

    /// Ordered providers to try for a request. Explicit selections return one
    /// provider only. Automatic selection returns usable providers in order so
    /// `AKAdFallbackManager` can switch without repeated requests.
    public func candidateProviders(explicitID: String? = nil) async -> [any AKAdProvider] {
        if let explicitID {
            guard let provider = providers[explicitID] else { return [] }
            return [provider]
        }
        switch preference {
        case .none:
            // No provider selection means no usable candidates; requests fail
            // closed with providerUnavailable instead of trying another SDK.
            return []
        case .automatic:
            var candidates: [any AKAdProvider] = []
            for identifier in automaticOrder {
                guard let provider = providers[identifier] else { continue }
                let status = await provider.status()
                // Include platform-available providers that are not initialized
                // yet. Delivery initializes lazily and validates configuration.
                if status.isAvailable {
                    candidates.append(provider)
                }
            }
            return candidates
        default:
            guard let identifier = AKAdProviderIdentifier.identifier(for: preference),
                  let provider = providers[identifier] else { return [] }
            return [provider]
        }
    }

    public func requiresConsentForActiveProvider() async -> Bool {
        if let active = await activeProvider() {
            return active.capabilities.requiresConsent
        }
        // Fail closed: unknown provider requires consent.
        return true
    }
}
