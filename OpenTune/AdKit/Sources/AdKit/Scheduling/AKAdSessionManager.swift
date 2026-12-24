import Foundation

/// Tracks the current listening session's advertisement state. All mutation is
/// actor isolated.
public actor AKAdSessionManager {
    private let clock: @Sendable () -> Date
    private var session: AKAdSession

    public init(sessionStartedAt: Date = Date(), clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
        self.session = AKAdSession(startedAt: sessionStartedAt)
    }

    public func currentSession() -> AKAdSession {
        session
    }

    public func startNewSession(at date: Date? = nil) {
        session = AKAdSession(startedAt: date ?? clock())
    }

    public func recordSongPlayed() {
        session.songsPlayed += 1
        session.songsPlayedSinceLastAudioAd += 1
        session.consecutiveAds = 0
    }

    public func recordAdDisplayed(placement: AKAdPlacement, type: AKAdType, at date: Date? = nil) {
        let now = date ?? clock()
        session.adsDisplayed += 1
        session.lastAdAt = now
        session.lastPlacement = placement
        session.consecutiveAds += 1
        if type == .audio || type == .video {
            session.audioAdsDisplayed += 1
            session.lastAudioAdAt = now
            session.songsPlayedSinceLastAudioAd = 0
        }
    }

    public func recordAdSkipped() {
        session.consecutiveAds = max(session.consecutiveAds, 1)
    }

    public func resetCounters() {
        session.adsDisplayed = 0
        session.audioAdsDisplayed = 0
        session.songsPlayed = 0
        session.songsPlayedSinceLastAudioAd = 0
        session.lastAdAt = nil
        session.lastAudioAdAt = nil
        session.lastPlacement = nil
        session.consecutiveAds = 0
    }
}

/// Explicit cooldown state for post-ad windows and placement-specific holds.
public actor AKAdCooldownManager {
    private let clock: @Sendable () -> Date
    private var globalUntil: Date?
    private var placementUntil: [AKAdPlacement: Date] = [:]

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    public func start(seconds: TimeInterval, from date: Date? = nil) {
        guard seconds > 0 else { return }
        let start = date ?? clock()
        let until = start.addingTimeInterval(seconds)
        if let existing = globalUntil {
            globalUntil = max(existing, until)
        } else {
            globalUntil = until
        }
    }

    public func start(placement: AKAdPlacement, seconds: TimeInterval, from date: Date? = nil) {
        guard seconds > 0 else { return }
        let start = date ?? clock()
        placementUntil[placement] = max(placementUntil[placement] ?? .distantPast, start.addingTimeInterval(seconds))
    }

    public func remaining(for placement: AKAdPlacement? = nil, at date: Date? = nil) -> TimeInterval {
        let now = date ?? clock()
        var remaining: TimeInterval = 0
        if let globalUntil, globalUntil > now {
            remaining = max(remaining, globalUntil.timeIntervalSince(now))
        }
        if let placement, let until = placementUntil[placement], until > now {
            remaining = max(remaining, until.timeIntervalSince(now))
        }
        return remaining
    }

    public func isCoolingDown(for placement: AKAdPlacement? = nil, at date: Date? = nil) -> Bool {
        remaining(for: placement, at: date) > 0
    }

    public func reset() {
        globalUntil = nil
        placementUntil.removeAll()
    }
}
