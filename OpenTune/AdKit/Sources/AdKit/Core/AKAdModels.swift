import Foundation

/// Where the content around an advertisement came from.
///
/// Eligibility is fail-closed: only independently licensed content, Listenify
/// owned content and first-party app functionality can be monetized. Apple
/// Music, MusicKit, third-party catalogue streams, local user files and
/// unknown sources are never eligible.
public enum AKAdContentSource: String, Codable, CaseIterable, Sendable, Hashable {
    case listenifyOwned
    case independentlyLicensed
    case firstParty
    case appleMusic
    case appleMusicLibrary
    case musicKitCatalog
    case youtubeMusicStream
    case thirdPartyCatalog
    case localUserFile
    case unknown

    public var displayName: String {
        switch self {
        case .listenifyOwned: return "Listenify owned"
        case .independentlyLicensed: return "Independently licensed"
        case .firstParty: return "First-party app functionality"
        case .appleMusic: return "Apple Music"
        case .appleMusicLibrary: return "Apple Music library"
        case .musicKitCatalog: return "MusicKit catalog"
        case .youtubeMusicStream: return "Third-party stream"
        case .thirdPartyCatalog: return "Third-party catalog"
        case .localUserFile: return "Local user file"
        case .unknown: return "Unknown"
        }
    }

    /// Whether content from this source may carry advertisements.
    public var isMonetizable: Bool {
        switch self {
        case .listenifyOwned, .independentlyLicensed, .firstParty:
            return true
        default:
            return false
        }
    }

    /// Whether this source is Apple Music or MusicKit.
    public var isAppleMusicProtected: Bool {
        switch self {
        case .appleMusic, .appleMusicLibrary, .musicKitCatalog:
            return true
        default:
            return false
        }
    }
}

public enum AKAdSubscriptionStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case unknown
    case free
    case adFreeSubscriber
    case subscriberWithAds

    public var displayName: String {
        switch self {
        case .unknown: return "Unknown"
        case .free: return "Free tier"
        case .adFreeSubscriber: return "Ad-free subscriber"
        case .subscriberWithAds: return "Subscriber (ads permitted for eligible content)"
        }
    }

    public var removesAdvertisements: Bool {
        self == .adFreeSubscriber
    }
}

public enum AKAdConsentStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case unknown
    case requiredNotGranted
    case granted
    case notRequired

    public var displayName: String {
        switch self {
        case .unknown: return "Unknown"
        case .requiredNotGranted: return "Required — not granted"
        case .granted: return "Granted"
        case .notRequired: return "Not required"
        }
    }
}

public enum AKAdTrackingStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case unavailable
    case notDetermined
    case denied
    case restricted
    case authorized

    public var displayName: String {
        switch self {
        case .unavailable: return "Unavailable"
        case .notDetermined: return "Not determined"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .authorized: return "Authorized"
        }
    }

    public var permitsTracking: Bool {
        self == .authorized
    }
}

public enum AKAdEnvironment: String, Codable, CaseIterable, Sendable, Hashable {
    case debug
    case development
    case staging
    case production
    case testing

    public var isProduction: Bool {
        self == .production
    }
}

public enum AKAdProviderPreference: String, Codable, CaseIterable, Sendable, Hashable {
    case automatic
    case googleAdMob
    case listenifyAds
    case custom
    case mock
    case none

    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .googleAdMob: return "Google AdMob"
        case .listenifyAds: return "Listenify Ads"
        case .custom: return "Custom Provider"
        case .mock: return "Mock Provider"
        case .none: return "No Provider"
        }
    }
}

/// Context sent with an ad request. It never contains listening history,
/// personal playlists, account information or identifiers.
public struct AKAdRequestContext: Codable, Sendable, Equatable {
    public var nonPersonalized: Bool
    public var contextualKeywords: [String]
    public var contentSource: AKAdContentSource
    public var isDebugTest: Bool

    public init(
        nonPersonalized: Bool = true,
        contextualKeywords: [String] = [],
        contentSource: AKAdContentSource = .unknown,
        isDebugTest: Bool = false
    ) {
        self.nonPersonalized = nonPersonalized
        self.contextualKeywords = contextualKeywords
        self.contentSource = contentSource
        self.isDebugTest = isDebugTest
    }
}

/// A single advertisement request.
public struct AKAdRequest: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var placement: AKAdPlacement
    public var adType: AKAdType
    public var sessionID: UUID
    public var requestedAt: Date
    public var timeoutSeconds: TimeInterval
    public var context: AKAdRequestContext
    public var providerID: String?

    public init(
        id: UUID = UUID(),
        placement: AKAdPlacement,
        adType: AKAdType,
        sessionID: UUID,
        requestedAt: Date = Date(),
        timeoutSeconds: TimeInterval = 12,
        context: AKAdRequestContext = AKAdRequestContext(),
        providerID: String? = nil
    ) {
        self.id = id
        self.placement = placement
        self.adType = adType
        self.sessionID = sessionID
        self.requestedAt = requestedAt
        self.timeoutSeconds = timeoutSeconds
        self.context = context
        self.providerID = providerID
    }
}

/// Provider-independent creative description. Provider-rendered assets keep
/// an opaque `providerCreativeID` that the provider resolves internally.
public struct AKAdCreative: Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var advertiserName: String
    public var headline: String
    public var body: String?
    public var callToAction: String?
    public var disclosure: AKAdDisclosureKind
    public var imageURL: URL?
    public var iconURL: URL?
    public var audioURL: URL?
    public var videoURL: URL?
    public var clickThroughURL: URL?
    public var durationSeconds: Double?
    public var campaignID: String?
    public var isTest: Bool
    public var providerCreativeID: String?
    public var metadata: [String: String]

    public init(
        id: UUID = UUID(),
        advertiserName: String,
        headline: String,
        body: String? = nil,
        callToAction: String? = nil,
        disclosure: AKAdDisclosureKind = .advertisement,
        imageURL: URL? = nil,
        iconURL: URL? = nil,
        audioURL: URL? = nil,
        videoURL: URL? = nil,
        clickThroughURL: URL? = nil,
        durationSeconds: Double? = nil,
        campaignID: String? = nil,
        isTest: Bool = false,
        providerCreativeID: String? = nil,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.advertiserName = advertiserName
        self.headline = headline
        self.body = body
        self.callToAction = callToAction
        self.disclosure = disclosure
        self.imageURL = imageURL
        self.iconURL = iconURL
        self.audioURL = audioURL
        self.videoURL = videoURL
        self.clickThroughURL = clickThroughURL
        self.durationSeconds = durationSeconds
        self.campaignID = campaignID
        self.isTest = isTest
        self.providerCreativeID = providerCreativeID
        self.metadata = metadata
    }
}

/// A loaded advertisement returned by a provider.
public struct AKAdResponse: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let requestID: UUID
    public let providerID: String
    public var placement: AKAdPlacement
    public var adType: AKAdType
    public var creative: AKAdCreative
    public let loadedAt: Date
    public let expiresAt: Date
    public let loadDuration: TimeInterval
    public var isTestAd: Bool
    public var impressionRecorded: Bool
    public var clickRecorded: Bool
    public var isDebugTest: Bool

    public init(
        id: UUID = UUID(),
        requestID: UUID,
        providerID: String,
        placement: AKAdPlacement,
        adType: AKAdType,
        creative: AKAdCreative,
        loadedAt: Date = Date(),
        expiresAt: Date,
        loadDuration: TimeInterval = 0,
        isTestAd: Bool = false,
        impressionRecorded: Bool = false,
        clickRecorded: Bool = false,
        isDebugTest: Bool = false
    ) {
        self.id = id
        self.requestID = requestID
        self.providerID = providerID
        self.placement = placement
        self.adType = adType
        self.creative = creative
        self.loadedAt = loadedAt
        self.expiresAt = expiresAt
        self.loadDuration = loadDuration
        self.isTestAd = isTestAd
        self.impressionRecorded = impressionRecorded
        self.clickRecorded = clickRecorded
        self.isDebugTest = isDebugTest
    }

    public func isExpired(at date: Date) -> Bool {
        date >= expiresAt
    }
}

/// Per-session advertisement counters.
public struct AKAdSession: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    public var adsDisplayed: Int
    public var audioAdsDisplayed: Int
    public var songsPlayed: Int
    public var songsPlayedSinceLastAudioAd: Int
    public var lastAdAt: Date?
    public var lastAudioAdAt: Date?
    public var lastPlacement: AKAdPlacement?
    public var consecutiveAds: Int

    public init(id: UUID = UUID(), startedAt: Date = Date()) {
        self.id = id
        self.startedAt = startedAt
        self.adsDisplayed = 0
        self.audioAdsDisplayed = 0
        self.songsPlayed = 0
        self.songsPlayedSinceLastAudioAd = 0
        self.lastAdAt = nil
        self.lastAudioAdAt = nil
        self.lastPlacement = nil
        self.consecutiveAds = 0
    }
}

/// Host-provided eligibility facts. Privacy state (consent, tracking) is added
/// by `AKAdManager` from `AKAdPrivacyManager` so a caller cannot spoof it.
public struct AKAdEligibilityContext: Codable, Sendable, Equatable {
    public var subscriptionStatus: AKAdSubscriptionStatus
    public var contentSource: AKAdContentSource
    public var isForeground: Bool
    public var isCarPlayActive: Bool
    public var isAppleMusicActive: Bool
    public var isExcludedPlaybackModeActive: Bool
    public var excludedPlaybackModeName: String?
    public var consentStatus: AKAdConsentStatus
    public var trackingStatus: AKAdTrackingStatus
    public var requiresConsentForProvider: Bool

    public init(
        subscriptionStatus: AKAdSubscriptionStatus = .unknown,
        contentSource: AKAdContentSource = .unknown,
        isForeground: Bool = true,
        isCarPlayActive: Bool = false,
        isAppleMusicActive: Bool = false,
        isExcludedPlaybackModeActive: Bool = false,
        excludedPlaybackModeName: String? = nil,
        consentStatus: AKAdConsentStatus = .unknown,
        trackingStatus: AKAdTrackingStatus = .unavailable,
        requiresConsentForProvider: Bool = true
    ) {
        self.subscriptionStatus = subscriptionStatus
        self.contentSource = contentSource
        self.isForeground = isForeground
        self.isCarPlayActive = isCarPlayActive
        self.isAppleMusicActive = isAppleMusicActive
        self.isExcludedPlaybackModeActive = isExcludedPlaybackModeActive
        self.excludedPlaybackModeName = excludedPlaybackModeName
        self.consentStatus = consentStatus
        self.trackingStatus = trackingStatus
        self.requiresConsentForProvider = requiresConsentForProvider
    }
}

/// The result of a fail-closed eligibility evaluation.
public struct AKAdEligibilityDecision: Codable, Sendable, Equatable {
    public let isEligible: Bool
    public let reason: AKAdSuppressionReason?
    public let detail: String?

    public init(isEligible: Bool, reason: AKAdSuppressionReason? = nil, detail: String? = nil) {
        self.isEligible = isEligible
        self.reason = reason
        self.detail = detail
    }

    public static let eligible = AKAdEligibilityDecision(isEligible: true)

    public static func blocked(_ reason: AKAdSuppressionReason, _ detail: String? = nil) -> AKAdEligibilityDecision {
        AKAdEligibilityDecision(isEligible: false, reason: reason, detail: detail)
    }
}

/// Snapshot of the listener's playback state, taken before an audio ad and
/// restored afterwards.
public struct AKAdHostPlaybackSnapshot: Codable, Sendable, Equatable {
    public var wasPlaying: Bool
    public var position: TimeInterval
    public var trackIdentifier: String?

    public init(wasPlaying: Bool, position: TimeInterval = 0, trackIdentifier: String? = nil) {
        self.wasPlaying = wasPlaying
        self.position = position
        self.trackIdentifier = trackIdentifier
    }
}

/// Events emitted by a presentation surface (full-screen or inline).
public enum AKAdPresentationEvent: String, Codable, Sendable, Equatable {
    case loaded
    case displayed
    case impression
    case clicked
    case completed
    case skipped
    case dismissed
    case failed
}

/// Immutable, privacy-safe statistics snapshot computed from real AdKit events.
public struct AKAdStatisticsSnapshot: Codable, Sendable, Equatable {
    public var adsRequested: Int
    public var adsLoaded: Int
    public var adsDisplayed: Int
    public var adsCompleted: Int
    public var adsClicked: Int
    public var adsSkipped: Int
    public var adsBlocked: Int
    public var loadingFailures: Int
    public var fillRate: Double?
    public var averageLoadDuration: TimeInterval?
    public var timeSinceLastAd: TimeInterval?
    public var lastPlacement: AKAdPlacement?
    public var lastError: String?
    public var lastErrorAt: Date?

    public init(
        adsRequested: Int = 0,
        adsLoaded: Int = 0,
        adsDisplayed: Int = 0,
        adsCompleted: Int = 0,
        adsClicked: Int = 0,
        adsSkipped: Int = 0,
        adsBlocked: Int = 0,
        loadingFailures: Int = 0,
        fillRate: Double? = nil,
        averageLoadDuration: TimeInterval? = nil,
        timeSinceLastAd: TimeInterval? = nil,
        lastPlacement: AKAdPlacement? = nil,
        lastError: String? = nil,
        lastErrorAt: Date? = nil
    ) {
        self.adsRequested = adsRequested
        self.adsLoaded = adsLoaded
        self.adsDisplayed = adsDisplayed
        self.adsCompleted = adsCompleted
        self.adsClicked = adsClicked
        self.adsSkipped = adsSkipped
        self.adsBlocked = adsBlocked
        self.loadingFailures = loadingFailures
        self.fillRate = fillRate
        self.averageLoadDuration = averageLoadDuration
        self.timeSinceLastAd = timeSinceLastAd
        self.lastPlacement = lastPlacement
        self.lastError = lastError
        self.lastErrorAt = lastErrorAt
    }
}
