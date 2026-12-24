import Foundation

/// Result of evaluating the frequency engine for one request.
public struct AKAdFrequencyDecision: Sendable, Equatable {
    public let allowed: Bool
    public let reason: AKAdSuppressionReason?
    public let retryAfter: TimeInterval?
    public let detail: String?

    public init(allowed: Bool, reason: AKAdSuppressionReason? = nil, retryAfter: TimeInterval? = nil, detail: String? = nil) {
        self.allowed = allowed
        self.reason = reason
        self.retryAfter = retryAfter
        self.detail = detail
    }

    public static let allowed = AKAdFrequencyDecision(allowed: true)

    public static func blocked(_ reason: AKAdSuppressionReason, retryAfter: TimeInterval? = nil, detail: String? = nil) -> AKAdFrequencyDecision {
        AKAdFrequencyDecision(allowed: false, reason: reason, retryAfter: retryAfter, detail: detail)
    }
}

/// Implements the frequency engine: every limit is evaluated independently
/// and the engine is event driven. Presets are clamped by
/// `AKAdFrequencySafety` and never bypass consent, licensing, privacy or
/// provider restrictions.
public actor AKAdFrequencyController {
    private let clock: @Sendable () -> Date
    private let random: @Sendable () -> Double

    private var rules: AKAdFrequencyRules
    private var sessionStartedAt: Date
    private var adTimestamps: [Date] = []
    private var placementTimestamps: [AKAdPlacement: [Date]] = [:]
    private var typeTimestamps: [AKAdType: [Date]] = [:]
    private var lastAdAt: Date?
    private var lastAudioAdAt: Date?
    private var lastNativeAdAt: Date?
    private var lastSponsoredAt: Date?
    private var songsPlayed: Int = 0
    private var songsSinceLastAudioAd: Int = 0
    private var contentItemsSinceLastNativeAd: Int = 0
    private var contentItemsSinceLastSponsored: Int = 0
    private var consecutiveAds: Int = 0
    private var lastPlacement: AKAdPlacement?

    public init(
        rules: AKAdFrequencyRules = .disabled,
        sessionStartedAt: Date = Date(),
        clock: @escaping @Sendable () -> Date = { Date() },
        random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }
    ) {
        self.rules = AKAdFrequencySafety.clamp(rules)
        self.sessionStartedAt = sessionStartedAt
        self.clock = clock
        self.random = random
    }

    public func updateRules(_ newRules: AKAdFrequencyRules) {
        rules = AKAdFrequencySafety.clamp(newRules)
    }

    public func currentRules() -> AKAdFrequencyRules {
        rules
    }

    public func startSession(at date: Date) {
        sessionStartedAt = date
        adTimestamps.removeAll()
        placementTimestamps.removeAll()
        typeTimestamps.removeAll()
        lastAdAt = nil
        lastAudioAdAt = nil
        lastNativeAdAt = nil
        lastSponsoredAt = nil
        songsPlayed = 0
        songsSinceLastAudioAd = 0
        contentItemsSinceLastNativeAd = 0
        contentItemsSinceLastSponsored = 0
        consecutiveAds = 0
        lastPlacement = nil
    }

    /// A music track started. Resets consecutive-ad state and advances the
    /// spacing counters.
    public func registerSongPlayed() {
        songsPlayed += 1
        songsSinceLastAudioAd += 1
        contentItemsSinceLastNativeAd += 1
        contentItemsSinceLastSponsored += 1
        consecutiveAds = 0
    }

    public func registerAdDisplayed(at date: Date? = nil, placement: AKAdPlacement, type: AKAdType) {
        let now = date ?? clock()
        adTimestamps.append(now)
        prune(now: now)
        placementTimestamps[placement, default: []].append(now)
        typeTimestamps[type, default: []].append(now)
        lastAdAt = now
        lastPlacement = placement
        consecutiveAds += 1
        if type == .audio || type == .video {
            lastAudioAdAt = now
            songsSinceLastAudioAd = 0
        }
        if type == .native {
            lastNativeAdAt = now
            contentItemsSinceLastNativeAd = 0
        }
        if type.isSponsored {
            lastSponsoredAt = now
            contentItemsSinceLastSponsored = 0
        }
    }

    public func registerAdSkipped(at date: Date? = nil) {
        let now = date ?? clock()
        _ = now
        // A skipped ad still counts as consecutive advertising.
        consecutiveAds = max(consecutiveAds, 1)
    }

    public func resetCooldown() {
        lastAdAt = nil
        lastAudioAdAt = nil
        lastNativeAdAt = nil
        lastSponsoredAt = nil
        adTimestamps.removeAll()
        placementTimestamps.removeAll()
        typeTimestamps.removeAll()
        consecutiveAds = 0
    }

    public func resetStatistics() {
        songsPlayed = 0
        (contentItemsSinceLastNativeAd, contentItemsSinceLastSponsored) = (0, 0)
    }

    public func snapshot(now: Date? = nil) -> (rules: AKAdFrequencyRules, songsPlayed: Int, songsSinceLastAudioAd: Int, lastAdAt: Date?, lastPlacement: AKAdPlacement?) {
        let current = now ?? clock()
        prune(now: current)
        return (rules, songsPlayed, songsSinceLastAudioAd, lastAdAt, lastPlacement)
    }

    /// Evaluates all frequency controls for a request.
    public func evaluate(_ request: AKAdRequest, now: Date? = nil) -> AKAdFrequencyDecision {
        let current = now ?? clock()
        prune(now: current)
        let effective = AKAdFrequencySafety.clamp(rules)
        guard effective.isEnabled, effective.maximumAdsPerSession > 0, effective.maximumAdsPerHour > 0, effective.maximumAdsPerDay > 0 else {
            return .blocked(.frequencyDisabled, detail: "Frequency is disabled.")
        }

        // Application launch grace period.
        let graceEnd = sessionStartedAt.addingTimeInterval(effective.launchGracePeriodSeconds)
        if current < graceEnd {
            return .blocked(.launchGracePeriod, retryAfter: graceEnd.timeIntervalSince(current), detail: "Launch grace period is active.")
        }

        // Consecutive advertisement restriction.
        if consecutiveAds > effective.consecutiveAdLimit {
            return .blocked(.consecutiveLimit, detail: "Consecutive advertisement limit reached.")
        }

        // Minimum time between advertisements (and cooldown after an ad).
        if let lastAdAt {
            let minimum = max(effective.minimumIntervalSeconds, effective.cooldownSeconds)
            let due = lastAdAt.addingTimeInterval(minimum)
            if current < due {
                return .blocked(.cooldown, retryAfter: due.timeIntervalSince(current), detail: "Minimum interval or cooldown is active.")
            }
        }

        // Session cap.
        if adTimestamps.count >= effective.maximumAdsPerSession {
            return .blocked(.frequencyLimit, detail: "Session advertisement limit reached.")
        }

        // Rolling hour and day caps.
        let hourAgo = current.addingTimeInterval(-3600)
        let dayAgo = current.addingTimeInterval(-86400)
        let lastHour = adTimestamps.filter { $0 > hourAgo }.count
        if lastHour >= effective.maximumAdsPerHour {
            let oldestInWindow = adTimestamps.filter { $0 > hourAgo }.min() ?? current
            return .blocked(.frequencyLimit, retryAfter: max(0, oldestInWindow.addingTimeInterval(3600).timeIntervalSince(current)), detail: "Hourly advertisement limit reached.")
        }
        let lastDay = adTimestamps.filter { $0 > dayAgo }.count
        if lastDay >= effective.maximumAdsPerDay {
            let oldestInWindow = adTimestamps.filter { $0 > dayAgo }.min() ?? current
            return .blocked(.frequencyLimit, retryAfter: max(0, oldestInWindow.addingTimeInterval(86400).timeIntervalSince(current)), detail: "Daily advertisement limit reached.")
        }

        // Audio placement needs eligible songs between audio advertisements.
        if request.adType == .audio || request.adType == .video {
            if songsSinceLastAudioAd < effective.minimumSongsBetweenAudioAds {
                return .blocked(.frequencyLimit, detail: "Not enough eligible songs since the last audio advertisement.")
            }
        }

        // Native spacing and sponsored content frequency.
        if request.adType == .native {
            if contentItemsSinceLastNativeAd < effective.nativeAdSpacing {
                return .blocked(.frequencyLimit, detail: "Native advertisement spacing has not been reached.")
            }
        }
        if request.adType == .sponsoredPlaylist || request.adType == .sponsoredRecommendation {
            if contentItemsSinceLastSponsored < effective.sponsoredContentFrequency {
                return .blocked(.frequencyLimit, detail: "Sponsored content frequency has not been reached.")
            }
        }

        // Per-placement limits.
        if let placementLimit = effective.perPlacementLimits[request.placement.rawValue] {
            if let decision = evaluateLimit(
                placementLimit,
                timestamps: placementTimestamps[request.placement] ?? [],
                now: current,
                label: "placement"
            ) {
                return decision
            }
        }

        // Per-format limits.
        if let typeLimit = effective.perAdTypeLimits[request.adType.rawValue] {
            if let decision = evaluateLimit(
                typeLimit,
                timestamps: typeTimestamps[request.adType] ?? [],
                now: current,
                label: "format"
            ) {
                return decision
            }
        }

        // Probability last so deterministic limits always win.
        if effective.probability <= 0 {
            return .blocked(.frequencyLimit, detail: "Advertisement probability is zero.")
        }
        if effective.probability < 1, random() >= effective.probability {
            return .blocked(.frequencyLimit, retryAfter: nil, detail: "Probability check did not pass.")
        }

        return .allowed
    }

    /// Earliest time at which a request of this shape could become eligible
    /// by time alone. Returns nil when no time-based window applies.
    public func nextEligibleDate(for request: AKAdRequest? = nil, now: Date? = nil) -> Date? {
        let current = now ?? clock()
        let effective = AKAdFrequencySafety.clamp(rules)
        guard effective.isEnabled else { return nil }
        var candidates: [Date] = []
        let graceEnd = sessionStartedAt.addingTimeInterval(effective.launchGracePeriodSeconds)
        if graceEnd > current { candidates.append(graceEnd) }
        if let lastAdAt {
            let due = lastAdAt.addingTimeInterval(max(effective.minimumIntervalSeconds, effective.cooldownSeconds))
            if due > current { candidates.append(due) }
        }
        let hourAgo = current.addingTimeInterval(-3600)
        let hourly = adTimestamps.filter { $0 > hourAgo }
        if hourly.count >= effective.maximumAdsPerHour, let oldest = hourly.min() {
            candidates.append(oldest.addingTimeInterval(3600))
        }
        if let request, let placementLimit = effective.perPlacementLimits[request.placement.rawValue] {
            let timestamps = placementTimestamps[request.placement] ?? []
            candidateForLimit(placementLimit, timestamps: timestamps, now: current, into: &candidates)
        }
        return candidates.filter { $0 > current }.min()
    }

    private func evaluateLimit(
        _ limit: AKAdPlacementLimit,
        timestamps: [Date],
        now: Date,
        label: String
    ) -> AKAdFrequencyDecision? {
        let hourAgo = now.addingTimeInterval(-3600)
        let dayAgo = now.addingTimeInterval(-86400)
        let hourly = timestamps.filter { $0 > hourAgo }
        if hourly.count >= limit.maximumPerHour {
            let oldest = hourly.min() ?? now
            return .blocked(.frequencyLimit, retryAfter: max(0, oldest.addingTimeInterval(3600).timeIntervalSince(now)), detail: "Per-\(label) hourly limit reached.")
        }
        let daily = timestamps.filter { $0 > dayAgo }
        if daily.count >= limit.maximumPerDay {
            let oldest = daily.min() ?? now
            return .blocked(.frequencyLimit, retryAfter: max(0, oldest.addingTimeInterval(86400).timeIntervalSince(now)), detail: "Per-\(label) daily limit reached.")
        }
        if let last = timestamps.max() {
            let due = last.addingTimeInterval(limit.minimumIntervalSeconds)
            if now < due {
                return .blocked(.cooldown, retryAfter: due.timeIntervalSince(now), detail: "Per-\(label) interval is active.")
            }
        }
        return nil
    }

    private func candidateForLimit(
        _ limit: AKAdPlacementLimit,
        timestamps: [Date],
        now: Date,
        into candidates: inout [Date]
    ) {
        let hourAgo = now.addingTimeInterval(-3600)
        let hourly = timestamps.filter { $0 > hourAgo }
        if hourly.count >= limit.maximumPerHour, let oldest = hourly.min() {
            candidates.append(oldest.addingTimeInterval(3600))
        }
        if let last = timestamps.max() {
            let due = last.addingTimeInterval(limit.minimumIntervalSeconds)
            if due > now { candidates.append(due) }
        }
    }

    private func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-86400)
        adTimestamps.removeAll { $0 < cutoff }
        for (placement, values) in placementTimestamps {
            placementTimestamps[placement] = values.filter { $0 >= cutoff }
        }
        for (type, values) in typeTimestamps {
            typeTimestamps[type] = values.filter { $0 >= cutoff }
        }
        // Keep session cap bounded by the active session only.
        if adTimestamps.count > 512 {
            adTimestamps = Array(adTimestamps.suffix(512))
        }
        _ = lastNativeAdAt
        _ = lastSponsoredAt
        _ = lastPlacement
    }
}
