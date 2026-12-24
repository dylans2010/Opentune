import Foundation

/// Result of an audio advertisement playback attempt.
public enum AKAudioAdPlaybackOutcome: String, Codable, Sendable, Equatable {
    case completed
    case skipped
    case failed
    case timedOut
    case cancelled
}

/// An audio advertisement playback session. It is separate from Listenify's
/// music session and never publishes to the listening event bus.
public struct AKAdPlaybackSession: Codable, Sendable, Equatable, Identifiable {
    public enum State: String, Codable, Sendable {
        case preparing
        case playing
        case completed
        case skipped
        case failed
        case timedOut
        case cancelled
    }

    public let id: UUID
    public let response: AKAdResponse
    public let startedAt: Date
    public var elapsedSeconds: TimeInterval
    public var durationSeconds: TimeInterval
    public var state: State
    public var hostSnapshot: AKAdHostPlaybackSnapshot?

    public init(
        id: UUID = UUID(),
        response: AKAdResponse,
        startedAt: Date = Date(),
        elapsedSeconds: TimeInterval = 0,
        durationSeconds: TimeInterval,
        state: State = .preparing,
        hostSnapshot: AKAdHostPlaybackSnapshot? = nil
    ) {
        self.id = id
        self.response = response
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
        self.durationSeconds = durationSeconds
        self.state = state
        self.hostSnapshot = hostSnapshot
    }
}

/// Playback context used by `AKAdPlaybackEligibility`.
public struct AKAdPlaybackEligibilityContext: Codable, Sendable, Equatable {
    public var isAtTrackBoundary: Bool
    public var isForeground: Bool
    public var isCarPlayActive: Bool
    public var isExcludedModeActive: Bool
    public var excludedModeName: String?
    public var contentSource: AKAdContentSource
    public var isAppleMusicActive: Bool
    public var isAdAlreadyPlaying: Bool

    public init(
        isAtTrackBoundary: Bool,
        isForeground: Bool = true,
        isCarPlayActive: Bool = false,
        isExcludedModeActive: Bool = false,
        excludedModeName: String? = nil,
        contentSource: AKAdContentSource = .unknown,
        isAppleMusicActive: Bool = false,
        isAdAlreadyPlaying: Bool = false
    ) {
        self.isAtTrackBoundary = isAtTrackBoundary
        self.isForeground = isForeground
        self.isCarPlayActive = isCarPlayActive
        self.isExcludedModeActive = isExcludedModeActive
        self.excludedModeName = excludedModeName
        self.contentSource = contentSource
        self.isAppleMusicActive = isAppleMusicActive
        self.isAdAlreadyPlaying = isAdAlreadyPlaying
    }
}

/// Pure playback eligibility rules. Ads are only inserted at track
/// boundaries, never in the middle of a song, and never in DJ, Smart Shuffle
/// hands-free, Sing, radio, CarPlay or Apple Music contexts.
public enum AKAdPlaybackEligibility {
    public static func evaluate(_ context: AKAdPlaybackEligibilityContext) -> AKAdEligibilityDecision {
        if context.isAdAlreadyPlaying {
            return .blocked(.ineligiblePlayback, "An audio advertisement is already playing.")
        }
        guard context.isAtTrackBoundary else {
            return .blocked(.ineligiblePlayback, "Audio advertisements are only allowed at a track boundary.")
        }
        guard context.isForeground else {
            return .blocked(.ineligiblePlayback, "Audio advertisements do not start while Listenify is in the background.")
        }
        if context.isCarPlayActive {
            return .blocked(.prohibitedSurface, "Advertising is not available in CarPlay.")
        }
        if context.isExcludedModeActive {
            return .blocked(.ineligiblePlayback, "Audio advertisements are disabled during \(context.excludedModeName ?? "this playback mode").")
        }
        if context.isAppleMusicActive || context.contentSource.isAppleMusicProtected {
            return .blocked(.appleMusicProtected, "Apple Music access cannot be monetized with advertisements.")
        }
        if context.contentSource == .unknown {
            return .blocked(.unknownContent, "Unknown content eligibility defaults to ineligible.")
        }
        guard context.contentSource.isMonetizable else {
            return .blocked(.contentIneligible, "\(context.contentSource.displayName) content is not independently licensed for advertising.")
        }
        return .eligible
    }
}

/// Host integration for audio advertisement playback. The host keeps its own
/// playback engine; AdKit only suspends and restores it around an ad.
@MainActor
public protocol AKAdPlaybackHost: AnyObject {
    func suspendPlaybackForAdvertisement() -> AKAdHostPlaybackSnapshot
    func restorePlaybackAfterAdvertisement(_ snapshot: AKAdHostPlaybackSnapshot, resume: Bool)
    func setMusicRemoteCommandsEnabled(_ enabled: Bool)
    func publishNowPlayingMetadataForRestoredPlayback()
}

/// Injectable audio ad playback boundary, used by the real AVPlayer player and
/// by deterministic tests.
public protocol AKAudioAdPlaying: AnyObject, Sendable {
    @MainActor
    func play(
        creative: AKAdCreative,
        timeout: TimeInterval,
        onProgress: @escaping @MainActor @Sendable (TimeInterval, TimeInterval) -> Void
    ) async -> AKAudioAdPlaybackOutcome

    @MainActor
    func cancel() async

    @MainActor
    func stop() async

    @MainActor
    func skip() async

    @MainActor
    func pauseForInterruption() async

    @MainActor
    func resumeAfterInterruption() async
}

public extension AKAudioAdPlaying {
    @MainActor
    func skip() async {
        await cancel()
    }

    @MainActor
    func pauseForInterruption() async {}

    @MainActor
    func resumeAfterInterruption() async {}
}
