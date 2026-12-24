import Foundation

public enum AKAdAnalyticsEventKind: String, Codable, Sendable {
    case requested
    case loaded
    case loadFailed
    case blocked
    case displayed
    case completed
    case clicked
    case skipped
}

/// Privacy-safe advertisement analytics event. It carries no user identifiers,
/// no listening history and no account data.
public struct AKAdAnalyticsEvent: Codable, Sendable, Equatable {
    public let kind: AKAdAnalyticsEventKind
    public let at: Date
    public let placement: AKAdPlacement?
    public let adType: AKAdType?
    public let providerID: String?
    public let duration: TimeInterval?
    public let reason: String?
    public let isTest: Bool

    public init(
        kind: AKAdAnalyticsEventKind,
        at: Date = Date(),
        placement: AKAdPlacement? = nil,
        adType: AKAdType? = nil,
        providerID: String? = nil,
        duration: TimeInterval? = nil,
        reason: String? = nil,
        isTest: Bool = false
    ) {
        self.kind = kind
        self.at = at
        self.placement = placement
        self.adType = adType
        self.providerID = providerID
        self.duration = duration
        self.reason = reason
        self.isTest = isTest
    }
}

/// Advertisement statistics source. It is completely separate from Listenify's
/// music analytics and listening history.
public actor AKAdAnalyticsManager {
    private let maximumEvents = 300
    private var counts: [AKAdAnalyticsEventKind: Int] = [:]
    private var loadDurations: [TimeInterval] = []
    private var events: [AKAdAnalyticsEvent] = []
    private var displayedTimestamps: [Date] = []
    private var lastAdAt: Date?
    private var lastPlacement: AKAdPlacement?
    private var lastError: String?
    private var lastErrorAt: Date?

    public init() {}

    public func recordRequested(_ request: AKAdRequest, at date: Date? = nil) {
        let now = date ?? Date()
        append(AKAdAnalyticsEvent(kind: .requested, at: now, placement: request.placement, adType: request.adType, isTest: request.context.isDebugTest))
    }

    public func recordLoaded(_ response: AKAdResponse, at date: Date? = nil) {
        let now = date ?? Date()
        loadDurations.append(max(0, response.loadDuration))
        if loadDurations.count > 100 {
            loadDurations.removeFirst(loadDurations.count - 100)
        }
        append(AKAdAnalyticsEvent(kind: .loaded, at: now, placement: response.placement, adType: response.adType, providerID: response.providerID, duration: response.loadDuration, isTest: response.isTestAd))
    }

    public func recordLoadFailed(
        placement: AKAdPlacement?,
        adType: AKAdType?,
        providerID: String?,
        error: Error,
        duration: TimeInterval? = nil,
        at date: Date? = nil
    ) {
        let now = date ?? Date()
        lastError = error.localizedDescription
        lastErrorAt = now
        append(AKAdAnalyticsEvent(kind: .loadFailed, at: now, placement: placement, adType: adType, providerID: providerID, duration: duration, reason: error.localizedDescription))
    }

    public func recordBlocked(placement: AKAdPlacement?, adType: AKAdType?, reason: AKAdSuppressionReason, detail: String? = nil, at date: Date? = nil) {
        let now = date ?? Date()
        append(AKAdAnalyticsEvent(kind: .blocked, at: now, placement: placement, adType: adType, reason: detail ?? reason.displayName))
    }

    public func recordDisplayed(_ response: AKAdResponse, at date: Date? = nil) {
        let now = date ?? Date()
        lastAdAt = now
        lastPlacement = response.placement
        displayedTimestamps.append(now)
        append(AKAdAnalyticsEvent(kind: .displayed, at: now, placement: response.placement, adType: response.adType, providerID: response.providerID, isTest: response.isTestAd))
    }

    public func recordCompleted(_ response: AKAdResponse, at date: Date? = nil) {
        append(AKAdAnalyticsEvent(kind: .completed, at: date ?? Date(), placement: response.placement, adType: response.adType, providerID: response.providerID, isTest: response.isTestAd))
    }

    public func recordSkipped(_ response: AKAdResponse, at date: Date? = nil) {
        append(AKAdAnalyticsEvent(kind: .skipped, at: date ?? Date(), placement: response.placement, adType: response.adType, providerID: response.providerID, isTest: response.isTestAd))
    }

    public func recordClicked(_ response: AKAdResponse, at date: Date? = nil) {
        append(AKAdAnalyticsEvent(kind: .clicked, at: date ?? Date(), placement: response.placement, adType: response.adType, providerID: response.providerID, isTest: response.isTestAd))
    }

    public func snapshot(now: Date = Date()) -> AKAdStatisticsSnapshot {
        let requested = counts[.requested] ?? 0
        let loaded = counts[.loaded] ?? 0
        let fillRate: Double? = requested > 0 ? min(1, Double(loaded) / Double(requested)) : nil
        let average: TimeInterval? = loadDurations.isEmpty ? nil : loadDurations.reduce(0, +) / Double(loadDurations.count)
        return AKAdStatisticsSnapshot(
            adsRequested: requested,
            adsLoaded: loaded,
            adsDisplayed: counts[.displayed] ?? 0,
            adsCompleted: counts[.completed] ?? 0,
            adsClicked: counts[.clicked] ?? 0,
            adsSkipped: counts[.skipped] ?? 0,
            adsBlocked: counts[.blocked] ?? 0,
            loadingFailures: counts[.loadFailed] ?? 0,
            fillRate: fillRate,
            averageLoadDuration: average,
            timeSinceLastAd: lastAdAt.map { max(0, now.timeIntervalSince($0)) },
            lastPlacement: lastPlacement,
            lastError: lastError,
            lastErrorAt: lastErrorAt
        )
    }

    public func eventsSnapshot(limit: Int = 100) -> [AKAdAnalyticsEvent] {
        Array(events.suffix(max(0, limit)))
    }

    public func reset() {
        counts.removeAll()
        loadDurations.removeAll()
        events.removeAll()
        displayedTimestamps.removeAll()
        lastAdAt = nil
        lastPlacement = nil
        lastError = nil
        lastErrorAt = nil
    }

    private func append(_ event: AKAdAnalyticsEvent) {
        counts[event.kind, default: 0] += 1
        events.append(event)
        if events.count > maximumEvents {
            events.removeFirst(events.count - maximumEvents)
        }
    }
}

/// Records at most one impression per loaded response. All IDs are ephemeral.
public actor AKAdImpressionTracker {
    private var recorded: [UUID: Date] = [:]

    public init() {}

    public func record(responseID: UUID, at date: Date = Date()) -> Bool {
        guard recorded[responseID] == nil else { return false }
        recorded[responseID] = date
        if recorded.count > 500 {
            let cutoff = date.addingTimeInterval(-3600)
            recorded = recorded.filter { $0.value > cutoff }
            if recorded.count > 500 {
                let oldest = recorded.sorted { $0.value < $1.value }.prefix(recorded.count - 500).map(\.key)
                for key in oldest { recorded.removeValue(forKey: key) }
            }
        }
        return true
    }

    public func hasRecorded(responseID: UUID) -> Bool {
        recorded[responseID] != nil
    }

    public func reset() {
        recorded.removeAll()
    }
}

/// Records at most one click per loaded response.
public actor AKAdClickTracker {
    private var recorded: [UUID: Date] = [:]

    public init() {}

    public func record(responseID: UUID, at date: Date = Date()) -> Bool {
        guard recorded[responseID] == nil else { return false }
        recorded[responseID] = date
        if recorded.count > 500 {
            let cutoff = date.addingTimeInterval(-3600)
            recorded = recorded.filter { $0.value > cutoff }
        }
        return true
    }

    public func reset() {
        recorded.removeAll()
    }
}
