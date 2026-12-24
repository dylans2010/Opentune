import Foundation

/// Campaign creative assets for Listenify Ads.
public struct AKListenifyCampaignAssets: Codable, Sendable, Equatable {
    public var imageURL: URL?
    public var iconURL: URL?
    public var audioURL: URL?
    public var videoURL: URL?

    public init(imageURL: URL? = nil, iconURL: URL? = nil, audioURL: URL? = nil, videoURL: URL? = nil) {
        self.imageURL = imageURL
        self.iconURL = iconURL
        self.audioURL = audioURL
        self.videoURL = videoURL
    }
}

public struct AKListenifyCampaignSchedule: Codable, Sendable, Equatable {
    public var startsAt: Date
    public var endsAt: Date

    public init(startsAt: Date, endsAt: Date) {
        self.startsAt = startsAt
        self.endsAt = endsAt
    }

    public func isActive(at date: Date) -> Bool {
        date >= startsAt && date < endsAt
    }
}

/// Contextual targeting only. It never contains listener-specific data.
public struct AKListenifyCampaignTargeting: Codable, Sendable, Equatable {
    public var placements: [AKAdPlacement]
    public var adTypes: [AKAdType]
    public var contextualKeywords: [String]

    public init(placements: [AKAdPlacement], adTypes: [AKAdType], contextualKeywords: [String] = []) {
        self.placements = placements
        self.adTypes = adTypes
        self.contextualKeywords = contextualKeywords
    }

    public func matches(request: AKAdRequest) -> Bool {
        placements.contains(request.placement) && adTypes.contains(request.adType)
    }
}

public struct AKListenifyCampaignEligibility: Codable, Sendable, Equatable {
    public var isEligible: Bool
    public var reason: String?

    public init(isEligible: Bool, reason: String? = nil) {
        self.isEligible = isEligible
        self.reason = reason
    }
}

public struct AKListenifyFrequencyCap: Codable, Sendable, Equatable {
    public var maximumImpressionsPerSession: Int
    public var maximumImpressionsPerHour: Int
    public var maximumImpressionsPerDay: Int

    public init(maximumImpressionsPerSession: Int = 2, maximumImpressionsPerHour: Int = 2, maximumImpressionsPerDay: Int = 6) {
        self.maximumImpressionsPerSession = maximumImpressionsPerSession
        self.maximumImpressionsPerHour = maximumImpressionsPerHour
        self.maximumImpressionsPerDay = maximumImpressionsPerDay
    }
}

public enum AKListenifyCampaignModerationState: String, Codable, Sendable {
    case pending
    case approved
    case rejected
    case expired
}

/// A first-party Listenify Ads campaign. Extensible for a future service.
public struct AKListenifyCampaign: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var advertiserName: String
    public var headline: String
    public var body: String?
    public var callToAction: String?
    public var disclosure: AKAdDisclosureKind
    public var assets: AKListenifyCampaignAssets
    public var clickThroughURL: URL?
    public var schedule: AKListenifyCampaignSchedule
    public var targeting: AKListenifyCampaignTargeting
    public var moderationState: AKListenifyCampaignModerationState
    public var eligibility: AKListenifyCampaignEligibility
    public var frequencyCap: AKListenifyFrequencyCap
    public var expiration: Date?

    public init(
        id: String,
        advertiserName: String,
        headline: String,
        body: String? = nil,
        callToAction: String? = nil,
        disclosure: AKAdDisclosureKind = .sponsored,
        assets: AKListenifyCampaignAssets = AKListenifyCampaignAssets(),
        clickThroughURL: URL? = nil,
        schedule: AKListenifyCampaignSchedule,
        targeting: AKListenifyCampaignTargeting,
        moderationState: AKListenifyCampaignModerationState = .pending,
        eligibility: AKListenifyCampaignEligibility = AKListenifyCampaignEligibility(isEligible: true),
        frequencyCap: AKListenifyFrequencyCap = AKListenifyFrequencyCap(),
        expiration: Date? = nil
    ) {
        self.id = id
        self.advertiserName = advertiserName
        self.headline = headline
        self.body = body
        self.callToAction = callToAction
        self.disclosure = disclosure
        self.assets = assets
        self.clickThroughURL = clickThroughURL
        self.schedule = schedule
        self.targeting = targeting
        self.moderationState = moderationState
        self.eligibility = eligibility
        self.frequencyCap = frequencyCap
        self.expiration = expiration
    }

    public func isServing(at date: Date, request: AKAdRequest) -> Bool {
        guard moderationState == .approved, eligibility.isEligible else { return false }
        guard schedule.isActive(at: date) else { return false }
        if let expiration, date >= expiration { return false }
        return targeting.matches(request: request)
    }
}

/// Service boundary for a future Listenify Ads backend.
public protocol AKListenifyCampaignService: Sendable {
    func fetchCampaigns(for request: AKAdRequest) async throws -> [AKListenifyCampaign]
    func reportImpression(campaignID: String, placement: AKAdPlacement, at date: Date) async throws
    func reportClick(campaignID: String, placement: AKAdPlacement, at date: Date) async throws
}

/// Minimal HTTP service for a future Listenify Ads endpoint. It performs no
/// work until an endpoint is explicitly configured.
public actor AKListenifyRemoteCampaignService: AKListenifyCampaignService {
    private let baseURL: URL
    private let apiKey: String?
    private let session: URLSession

    public init(baseURL: URL, apiKey: String? = nil, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.session = session
    }

    public func fetchCampaigns(for request: AKAdRequest) async throws -> [AKListenifyCampaign] {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/campaigns"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "placement", value: request.placement.rawValue),
            URLQueryItem(name: "format", value: request.adType.rawValue),
        ]
        guard let url = components?.url else { throw AKAdError.configurationInvalid("Invalid Listenify Ads endpoint") }
        var urlRequest = URLRequest(url: url, timeoutInterval: request.timeoutSeconds)
        urlRequest.httpMethod = "GET"
        if let apiKey { urlRequest.setValue(apiKey, forHTTPHeaderField: "X-Listenify-Ads-Key") }
        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AKAdError.networkUnavailable
        }
        return try JSONDecoder.akAdDecoder.decode([AKListenifyCampaign].self, from: data)
    }

    public func reportImpression(campaignID: String, placement: AKAdPlacement, at date: Date) async throws {
        try await report(path: "v1/impressions", campaignID: campaignID, placement: placement, date: date)
    }

    public func reportClick(campaignID: String, placement: AKAdPlacement, at date: Date) async throws {
        try await report(path: "v1/clicks", campaignID: campaignID, placement: placement, date: date)
    }

    private func report(path: String, campaignID: String, placement: AKAdPlacement, date: Date) async throws {
        let payload: [String: String] = [
            "campaign_id": campaignID,
            "placement": placement.rawValue,
            "occurred_at": ISO8601DateFormatter().string(from: date),
        ]
        var request = URLRequest(url: baseURL.appendingPathComponent(path), timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey { request.setValue(apiKey, forHTTPHeaderField: "X-Listenify-Ads-Key") }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AKAdError.networkUnavailable
        }
    }
}

/// First-party Listenify Ads adapter. It stays unavailable until a campaign
/// service is provided. Debug overrides never make it bypass moderation,
/// eligibility, consent or expiry checks. Consent is host-supplied through
/// `updateConsentStatus(_:)` or an async `consentSource`; until a status is
/// supplied it stays `.unknown` and fails closed.
public actor AKListenifyAdProvider: AKAdProvider, AKAdConsentHandling {
    public nonisolated let identifier = AKAdProviderIdentifier.listenifyAds
    public nonisolated let displayName = "Listenify Ads"
    public nonisolated let capabilities = AKAdProviderCapabilities(
        supportedAdTypes: Set(AKAdType.allCases),
        requiresConsent: true,
        supportsTestAds: true,
        supportsNativeRendering: false,
        supportsBannerRendering: false,
        supportsFullScreenPresentation: false,
        supportsAudio: true,
        supportsVideo: true,
        supportsImpressionCallbacks: true,
        supportsClickCallbacks: true,
        supportsRequestCancellation: true,
        requiresNetwork: true,
        isMockOnly: false
    )

    private let clock: @Sendable () -> Date
    private var service: (any AKListenifyCampaignService)?
    private var configuration: AKAdProviderConfiguration = AKAdProviderConfiguration()
    private var initialization: AKAdProviderInitializationState = .uninitialized
    private var lastError: String?
    private var campaignsByCreativeID: [String: AKListenifyCampaign] = [:]
    private var consentStatus: AKAdConsentStatus = .unknown
    private var consentSource: (@Sendable () async -> AKAdConsentStatus)?

    public init(
        service: (any AKListenifyCampaignService)? = nil,
        consentSource: (@Sendable () async -> AKAdConsentStatus)? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.service = service
        self.consentSource = consentSource
        self.clock = clock
    }

    public func setService(_ service: (any AKListenifyCampaignService)?) {
        self.service = service
        initialization = .uninitialized
    }

    // MARK: - Consent

    /// Records the host's consent decision for Listenify Ads. Unknown or
    /// required-but-not-granted states stay fail-closed in eligibility.
    public func updateConsentStatus(_ status: AKAdConsentStatus) {
        consentStatus = status
    }

    /// Sets or clears the async consent source consulted by
    /// `refreshConsentStatus()`. Without a source, the stored status is used.
    public func setConsentSource(_ source: (@Sendable () async -> AKAdConsentStatus)?) {
        consentSource = source
    }

    public nonisolated func refreshConsentStatus() async -> AKAdConsentStatus {
        await consentStatusForCurrentSource()
    }

    private func consentStatusForCurrentSource() async -> AKAdConsentStatus {
        guard let consentSource else { return consentStatus }
        let refreshed = await consentSource()
        consentStatus = refreshed
        return refreshed
    }

    public func status() async -> AKAdProviderStatus {
        let configured = service != nil
        return AKAdProviderStatus(
            identifier: identifier,
            displayName: displayName,
            initialization: configured ? initialization : .unavailable("Listenify Ads service is not configured"),
            isAvailable: configured,
            availabilityDetail: configured ? nil : "No Listenify Ads campaign service is attached.",
            isConfigurationValid: configured,
            configurationDetail: configured ? nil : "A campaign service or endpoint is required.",
            supportedAdTypes: capabilities.supportedAdTypes,
            isTestMode: configuration.isTestMode,
            requiresConsent: capabilities.requiresConsent,
            isMockOnly: false,
            lastError: lastError
        )
    }

    public func initialize(configuration: AKAdProviderConfiguration) async {
        self.configuration = configuration
        if service == nil, let endpoint = configuration.listenifyAdsEndpoint {
            service = AKListenifyRemoteCampaignService(baseURL: endpoint, apiKey: configuration.listenifyAdsAPIKey)
        }
        guard service != nil else {
            initialization = .unavailable("Listenify Ads service is not configured")
            return
        }
        initialization = .ready
    }

    public func load(_ request: AKAdRequest) async throws -> AKAdResponse {
        try Task.checkCancellation()
        guard let service else {
            throw AKAdError.providerUnavailable("Listenify Ads service is not configured")
        }
        if initialization == .uninitialized {
            await initialize(configuration: configuration)
        }
        guard initialization.isReady || service != nil else {
            throw AKAdError.providerNotInitialized(displayName)
        }

        let started = clock()
        do {
            let campaigns = try await service.fetchCampaigns(for: request)
            let now = clock()
            guard let campaign = campaigns.first(where: { $0.isServing(at: now, request: request) }) else {
                throw AKAdError.loadFailed("No eligible Listenify campaign is serving")
            }
            try Task.checkCancellation()
            let creativeID = UUID()
            let providerCreativeID = campaign.id
            campaignsByCreativeID[providerCreativeID] = campaign
            let creative = AKAdCreative(
                id: creativeID,
                advertiserName: campaign.advertiserName,
                headline: campaign.headline,
                body: campaign.body,
                callToAction: campaign.callToAction,
                disclosure: campaign.disclosure,
                imageURL: campaign.assets.imageURL,
                iconURL: campaign.assets.iconURL,
                audioURL: campaign.assets.audioURL,
                videoURL: campaign.assets.videoURL,
                clickThroughURL: campaign.clickThroughURL,
                durationSeconds: campaign.assets.audioURL == nil && campaign.assets.videoURL == nil ? nil : 15,
                campaignID: campaign.id,
                isTest: configuration.isTestMode,
                providerCreativeID: providerCreativeID,
                metadata: ["provider": identifier]
            )
            let duration = max(0, clock().timeIntervalSince(started))
            let response = AKAdResponse(
                requestID: request.id,
                providerID: identifier,
                placement: request.placement,
                adType: request.adType,
                creative: creative,
                loadedAt: now,
                expiresAt: now.addingTimeInterval(3600),
                loadDuration: duration,
                isTestAd: configuration.isTestMode,
                isDebugTest: request.context.isDebugTest
            )
            lastError = nil
            return response
        } catch let error as AKAdError {
            lastError = error.localizedDescription
            throw error
        } catch {
            lastError = error.localizedDescription
            throw AKAdError.loadFailed(error.localizedDescription)
        }
    }

    public func cancel(requestID: UUID) async {}

    public func recordImpression(for response: AKAdResponse) async {
        guard let creativeID = response.creative.providerCreativeID,
              let campaign = campaignsByCreativeID[creativeID],
              let service else { return }
        do {
            try await service.reportImpression(campaignID: campaign.id, placement: response.placement, at: clock())
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func recordClick(for response: AKAdResponse) async {
        guard let creativeID = response.creative.providerCreativeID,
              let campaign = campaignsByCreativeID[creativeID],
              let service else { return }
        do {
            try await service.reportClick(campaignID: campaign.id, placement: response.placement, at: clock())
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func clearCache() async {
        campaignsByCreativeID.removeAll()
    }

    private func currentCampaignCount() -> Int {
        campaignsByCreativeID.count
    }
}

/// A custom advertiser campaign loaded through a host-supplied closure.
public typealias AKCustomAdLoader = @Sendable (AKAdRequest) async throws -> AKAdCreative

public actor AKCustomAdProvider: AKAdProvider {
    public nonisolated let identifier = AKAdProviderIdentifier.custom
    public nonisolated let displayName = "Custom Provider"
    public nonisolated let capabilities = AKAdProviderCapabilities(
        supportedAdTypes: Set(AKAdType.allCases),
        requiresConsent: true,
        supportsTestAds: true,
        supportsNativeRendering: false,
        supportsBannerRendering: false,
        supportsFullScreenPresentation: false,
        supportsAudio: true,
        supportsVideo: true,
        supportsImpressionCallbacks: true,
        supportsClickCallbacks: true,
        supportsRequestCancellation: true,
        requiresNetwork: true,
        isMockOnly: false
    )

    private let clock: @Sendable () -> Date
    private var loader: AKCustomAdLoader?
    private var impressionHandler: (@Sendable (AKAdResponse) async -> Void)?
    private var clickHandler: (@Sendable (AKAdResponse) async -> Void)?
    private var configuration = AKAdProviderConfiguration()
    private var initialization: AKAdProviderInitializationState = .uninitialized
    private var lastError: String?

    public init(
        loader: AKCustomAdLoader? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.loader = loader
        self.clock = clock
    }

    public func setLoader(_ loader: AKCustomAdLoader?) {
        self.loader = loader
        initialization = .uninitialized
    }

    public func setEventHandlers(
        impression: (@Sendable (AKAdResponse) async -> Void)?,
        click: (@Sendable (AKAdResponse) async -> Void)?
    ) {
        impressionHandler = impression
        clickHandler = click
    }

    public func status() async -> AKAdProviderStatus {
        let configured = loader != nil
        return AKAdProviderStatus(
            identifier: identifier,
            displayName: displayName,
            initialization: configured ? initialization : .unavailable("No custom advertisement loader is registered"),
            isAvailable: configured,
            availabilityDetail: configured ? nil : "Register a custom loader to enable this provider.",
            isConfigurationValid: configured,
            configurationDetail: configured ? nil : "A custom loader is required.",
            supportedAdTypes: capabilities.supportedAdTypes,
            isTestMode: configuration.isTestMode,
            requiresConsent: capabilities.requiresConsent,
            isMockOnly: false,
            lastError: lastError
        )
    }

    public func initialize(configuration: AKAdProviderConfiguration) async {
        self.configuration = configuration
        initialization = loader == nil ? .unavailable("No custom advertisement loader is registered") : .ready
    }

    public func load(_ request: AKAdRequest) async throws -> AKAdResponse {
        try Task.checkCancellation()
        guard let loader else {
            throw AKAdError.providerUnavailable("No custom advertisement loader is registered")
        }
        let started = clock()
        do {
            let creative = try await loader(request)
            try Task.checkCancellation()
            let now = clock()
            let response = AKAdResponse(
                requestID: request.id,
                providerID: identifier,
                placement: request.placement,
                adType: request.adType,
                creative: creative,
                loadedAt: now,
                expiresAt: now.addingTimeInterval(3600),
                loadDuration: now.timeIntervalSince(started),
                isTestAd: creative.isTest,
                isDebugTest: request.context.isDebugTest
            )
            lastError = nil
            return response
        } catch let error as AKAdError {
            lastError = error.localizedDescription
            throw error
        } catch {
            lastError = error.localizedDescription
            throw AKAdError.loadFailed(error.localizedDescription)
        }
    }

    public func cancel(requestID: UUID) async {}

    public func recordImpression(for response: AKAdResponse) async {
        await impressionHandler?(response)
    }

    public func recordClick(for response: AKAdResponse) async {
        await clickHandler?(response)
    }
}

extension JSONDecoder {
    static var akAdDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
