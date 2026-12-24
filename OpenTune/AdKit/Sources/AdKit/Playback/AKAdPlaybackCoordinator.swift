import Foundation
import Observation

public enum AKAdPlaybackEvent: Sendable, Equatable {
    case started(AKAdResponse)
    case completed(AKAdResponse)
    case skipped(AKAdResponse)
    case failed(AKAdResponse, String)
    case timedOut(AKAdResponse)
    case cancelled(AKAdResponse)
}

/// Coordinates audio advertisement playback with the host's music player.
/// It snapshots and restores music playback, suspends remote commands,
/// publishes ad Now Playing metadata and handles interruptions and timeouts.
@MainActor
@Observable
public final class AKAdPlaybackCoordinator {
    public static let shared = AKAdPlaybackCoordinator()

    public weak var host: (any AKAdPlaybackHost)?
    public var onEvent: (@MainActor @Sendable (AKAdPlaybackEvent) -> Void)?

    public private(set) var currentSession: AKAdPlaybackSession?
    public private(set) var isPlayingAd = false

    @ObservationIgnored private let audioPlayer: any AKAudioAdPlaying
    @ObservationIgnored private let audioSessionManager: AKAdAudioSessionManager
    @ObservationIgnored private let nowPlayingManager: AKAdNowPlayingManager
    @ObservationIgnored private var hostSnapshot: AKAdHostPlaybackSnapshot?
    @ObservationIgnored private var resumeHostAfterRestore = true
    @ObservationIgnored private var isPausedByInterruption = false
    @ObservationIgnored private var eventGeneration = 0
    @ObservationIgnored public var audioAdTimeoutSeconds: TimeInterval = 15

    public init(
        audioPlayer: any AKAudioAdPlaying = AKAudioAdPlayer(),
        audioSessionManager: AKAdAudioSessionManager = AKAdAudioSessionManager(),
        nowPlayingManager: AKAdNowPlayingManager = AKAdNowPlayingManager()
    ) {
        self.audioPlayer = audioPlayer
        self.audioSessionManager = audioSessionManager
        self.nowPlayingManager = nowPlayingManager
        configureInterruptions()
    }

    private func configureInterruptions() {
        audioSessionManager.onInterruptionBegan = { [weak self] in
            guard let self else { return }
            guard self.isPlayingAd else { return }
            self.isPausedByInterruption = true
            Task { @MainActor in
                await self.audioPlayer.pauseForInterruption()
                if let session = self.currentSession {
                    self.nowPlayingManager.update(
                        elapsed: session.elapsedSeconds,
                        duration: session.durationSeconds,
                        isPlaying: false
                    )
                }
            }
        }
        audioSessionManager.onInterruptionEnded = { [weak self] shouldResume in
            guard let self, self.isPlayingAd, self.isPausedByInterruption else { return }
            self.isPausedByInterruption = false
            guard shouldResume else { return }
            Task { @MainActor in
                await self.audioPlayer.resumeAfterInterruption()
            }
        }
    }

    /// Plays one audio advertisement. The host's playback state is always
    /// restored, including after failures, timeouts, cancellations and
    /// interruptions.
    @discardableResult
    public func playAudioAd(
        response: AKAdResponse,
        host: (any AKAdPlaybackHost)? = nil,
        resumeHostAfterRestore: Bool = true
    ) async -> AKAudioAdPlaybackOutcome {
        guard !isPlayingAd else { return .cancelled }
        guard let playbackHost = host ?? self.host else {
            onEvent?(.failed(response, "No playback host is attached."))
            return .failed
        }
        eventGeneration += 1
        let generation = eventGeneration
        isPlayingAd = true
        isPausedByInterruption = false
        self.resumeHostAfterRestore = resumeHostAfterRestore

        let snapshot = playbackHost.suspendPlaybackForAdvertisement()
        hostSnapshot = snapshot
        playbackHost.setMusicRemoteCommandsEnabled(false)

        let duration = max(1, response.creative.durationSeconds ?? 8)
        var session = AKAdPlaybackSession(
            response: response,
            startedAt: Date(),
            durationSeconds: duration,
            state: .preparing,
            hostSnapshot: snapshot
        )
        currentSession = session

        guard audioSessionManager.activate() else {
            finishRestoration(host: playbackHost, snapshot: snapshot)
            session.state = .failed
            currentSession = session
            cleanupActiveAd()
            onEvent?(.failed(response, "The audio session could not be activated."))
            return .failed
        }

        nowPlayingManager.setMetadata(creative: response.creative)
        nowPlayingManager.begin(creative: response.creative, duration: duration)
        session.state = .playing
        currentSession = session
        onEvent?(.started(response))

        let outcome = await audioPlayer.play(creative: response.creative, timeout: audioTimeout(for: response), onProgress: { [weak self] elapsed, total in
            guard let self, self.eventGeneration == generation, self.isPlayingAd else { return }
            var updated = self.currentSession
            updated?.elapsedSeconds = elapsed
            updated?.durationSeconds = total
            self.currentSession = updated
            self.nowPlayingManager.update(elapsed: elapsed, duration: total, isPlaying: !self.isPausedByInterruption)
        })

        guard generation == eventGeneration else { return outcome }

        if let latest = currentSession {
            session.elapsedSeconds = latest.elapsedSeconds
            session.durationSeconds = latest.durationSeconds
        }
        switch outcome {
        case .completed:
            session.state = .completed
        case .skipped:
            session.state = .skipped
        case .failed:
            session.state = .failed
        case .timedOut:
            session.state = .timedOut
        case .cancelled:
            session.state = .cancelled
        }
        session.elapsedSeconds = min(session.durationSeconds, max(session.elapsedSeconds, 0))
        currentSession = session

        nowPlayingManager.end()
        audioSessionManager.deactivate()
        finishRestoration(host: playbackHost, snapshot: snapshot)
        cleanupActiveAd()

        switch outcome {
        case .completed:
            onEvent?(.completed(response))
        case .skipped:
            onEvent?(.skipped(response))
        case .failed:
            onEvent?(.failed(response, "Audio advertisement playback failed."))
        case .timedOut:
            onEvent?(.timedOut(response))
        case .cancelled:
            onEvent?(.cancelled(response))
        }
        return outcome
    }

    /// Cancels the active audio advertisement safely and restores playback.
    public func stopCurrentAd(restorePlayback: Bool = true) async {
        guard isPlayingAd else { return }
        resumeHostAfterRestore = restorePlayback
        await audioPlayer.cancel()
    }

    /// Applies AdKit's audio volume normalization target and timeout.
    public func configureAudio(volume: Float, timeout: TimeInterval) {
        audioAdTimeoutSeconds = max(2, timeout)
        if let player = audioPlayer as? AKAudioAdPlayer {
            player.setNormalizedVolume(volume)
        }
    }

    /// Skips the active audio advertisement.
    public func skipCurrentAd() async {
        guard isPlayingAd else { return }
        await audioPlayer.skip()
    }

    /// Stops playback immediately when advertisements are disabled.
    public func disableAndRestore() async {
        await stopCurrentAd(restorePlayback: true)
    }

    private func audioTimeout(for response: AKAdResponse) -> TimeInterval {
        let metadataValue = response.creative.metadata["audio_timeout"].flatMap(TimeInterval.init)
        return max(2, metadataValue ?? audioAdTimeoutSeconds)
    }

    private func finishRestoration(host: any AKAdPlaybackHost, snapshot: AKAdHostPlaybackSnapshot) {
        let shouldResume = resumeHostAfterRestore
        resumeHostAfterRestore = true
        host.setMusicRemoteCommandsEnabled(true)
        host.restorePlaybackAfterAdvertisement(snapshot, resume: shouldResume)
        host.publishNowPlayingMetadataForRestoredPlayback()
        hostSnapshot = nil
    }

    private func cleanupActiveAd() {
        isPlayingAd = false
        isPausedByInterruption = false
    }

    #if DEBUG
    /// Debug-only test action. It plays a mock audio advertisement that was
    /// loaded exclusively through the mock provider and restores the host.
    @discardableResult
    public func playDebugMockAudioAd(response: AKAdResponse) async -> AKAudioAdPlaybackOutcome {
        await playAudioAd(response: response)
    }
    #endif
}
