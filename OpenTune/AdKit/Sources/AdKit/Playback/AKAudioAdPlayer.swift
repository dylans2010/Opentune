import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Plays an audio advertisement with AVPlayer. Mock test ads without an audio
/// URL use a timer-driven simulated playback. It never calls into Listenify's
/// music player or listening history.
@MainActor
public final class AKAudioAdPlayer: NSObject, AKAudioAdPlaying {
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var timeoutTask: Task<Void, Never>?
    private var simulatedTask: Task<Void, Never>?
    private var continuation: CheckedContinuation<AKAudioAdPlaybackOutcome, Never>?
    private var progressHandler: (@MainActor @Sendable (TimeInterval, TimeInterval) -> Void)?
    private var expectedDuration: TimeInterval = 0
    private var active = false
    private var pausedForInterruption = false

    /// Target playback volume after normalization (0–1).
    public var normalizedVolume: Float = 0.85

    public override init() {
        super.init()
    }

    public func setNormalizedVolume(_ volume: Float) {
        normalizedVolume = min(max(volume, 0), 1)
        #if canImport(AVFoundation)
        player?.volume = normalizedVolume
        #endif
    }

    public func play(
        creative: AKAdCreative,
        timeout: TimeInterval,
        onProgress: @escaping @MainActor @Sendable (TimeInterval, TimeInterval) -> Void
    ) async -> AKAudioAdPlaybackOutcome {
        await stopIfActive()
        progressHandler = onProgress
        let duration = max(0.2, creative.durationSeconds ?? 8)
        expectedDuration = duration
        active = true
        pausedForInterruption = false

        #if canImport(AVFoundation)
        if let url = creative.audioURL {
            return await playRemote(url: url, duration: duration, timeout: timeout)
        }
        #endif
        return await playSimulated(duration: duration, timeout: timeout)
    }

    public func cancel() async {
        finish(.cancelled)
    }

    public func skip() async {
        finish(.skipped)
    }

    public func stop() async {
        finish(.cancelled)
    }

    public func pauseForInterruption() async {
        guard active else { return }
        pausedForInterruption = true
        #if canImport(AVFoundation)
        player?.pause()
        #endif
        simulatedTask?.cancel()
    }

    public func resumeAfterInterruption() async {
        guard active, pausedForInterruption else { return }
        pausedForInterruption = false
        #if canImport(AVFoundation)
        player?.play()
        #endif
    }

    // MARK: - Simulated playback (mock ads)

    private func playSimulated(duration: TimeInterval, timeout: TimeInterval) async -> AKAudioAdPlaybackOutcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<AKAudioAdPlaybackOutcome, Never>) in
            self.continuation = continuation
            self.scheduleTimeout(timeout)
            self.simulatedTask = Task { @MainActor [weak self] in
                var elapsed: TimeInterval = 0
                let step = 0.1
                while elapsed < duration {
                    do {
                        try await Task.sleep(nanoseconds: 100_000_000)
                    } catch {
                        return
                    }
                    guard let self, self.active, !self.pausedForInterruption else { return }
                    elapsed = min(duration, elapsed + step)
                    self.progressHandler?(elapsed, duration)
                    if elapsed >= duration {
                        self.finish(.completed)
                        return
                    }
                }
            }
        }
    }

    // MARK: - AVPlayer playback

    #if canImport(AVFoundation)
    private func playRemote(url: URL, duration: TimeInterval, timeout: TimeInterval) async -> AKAudioAdPlaybackOutcome {
        let item = AVPlayerItem(url: url)
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.volume = normalizedVolume
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        self.player = avPlayer

        return await withCheckedContinuation { (continuation: CheckedContinuation<AKAudioAdPlaybackOutcome, Never>) in
            self.continuation = continuation
            self.scheduleTimeout(timeout)

            self.timeObserver = avPlayer.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
                queue: .main
            ) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let elapsed = max(0, time.seconds.isFinite ? time.seconds : 0)
                    let total = self.expectedDuration > 0 ? self.expectedDuration : max(duration, elapsed)
                    if elapsed > 0.05 {
                        // Playback started: the timeout covers loading and stalls.
                        self.cancelTimeout()
                    }
                    self.progressHandler?(min(elapsed, total), total)
                }
            }

            self.endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.finish(.completed)
                }
            }

            avPlayer.play()
        }
    }

    private func cancelTimeout() {
        timeoutTask?.cancel()
        timeoutTask = nil
    }
    #endif

    private func scheduleTimeout(_ timeout: TimeInterval) {
        timeoutTask?.cancel()
        let safeTimeout = max(0.05, timeout)
        timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(safeTimeout * 1_000_000_000))
            } catch {
                return
            }
            guard let self, self.active else { return }
            self.finish(.timedOut)
        }
    }

    private func stopIfActive() async {
        if active {
            finish(.cancelled)
        }
        cleanup()
    }

    private func finish(_ outcome: AKAudioAdPlaybackOutcome) {
        guard active || continuation != nil else { return }
        active = false
        cleanup()
        let pending = continuation
        continuation = nil
        pending?.resume(returning: outcome)
    }

    private func cleanup() {
        timeoutTask?.cancel()
        timeoutTask = nil
        simulatedTask?.cancel()
        simulatedTask = nil
        #if canImport(AVFoundation)
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
        #endif
        progressHandler = nil
    }

    /// Normalizes a raw asset volume into AdKit's configured target range.
    public static func normalizedVolume(rawVolume: Float, target: Float) -> Float {
        let clampedRaw = min(max(rawVolume, 0), 1)
        let clampedTarget = min(max(target, 0), 1)
        guard clampedRaw > 0.0001 else { return 0 }
        return min(1, clampedTarget * (0.9 + 0.1 * clampedRaw))
    }
}
