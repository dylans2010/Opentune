import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Plays timelines of generated sound for one experience at a time.
///
/// A session begins when an experience starts and ends when it does. While it
/// is open, timelines are scheduled against the anchor of the event they
/// belong to. Beginning a new session fades out whatever the last one left
/// playing, so two can never sound together; ending one either lets the last
/// sounds ring out or fades them, and then releases the engine, the session
/// and the audio held in memory.
@MainActor
public final class SonicPlaybackController {
    public enum Ending: Sendable, Equatable {
        /// Schedule nothing more, and release everything once the sounds
        /// already playing have decayed.
        case ringOut
        /// Fade everything out over the given time, then release.
        case fadeOut(TimeInterval)
    }

    /// How much quieter sounds are when the app's music is playing.
    public static let mixedGain: Float = 0.6

    public let accessibility: SonicAccessibilityManager
    public let session: SonicAudioSession
    /// Whether generated audio is also kept on disk. Read when a session's
    /// cache is created: worth it for an experience that will be shown again
    /// soon, not for one that is seen once.
    public var persistsAudio = true

    private let persistentCacheDirectory: URL?
    private let synchronizer = AnimationSynchronizer()
    private let makeEngine: @MainActor (Double) -> SonicEngine
    private let renderer: SonicAudioCache.Renderer
    private var cache: SonicAudioCache?
    private var engine: SonicEngine?
    private var prepareTask: Task<Void, Never>?
    private var releaseTask: Task<Void, Never>?
    private var sessionID = 0
    private var gain: Float = 1
    private var lastVoiceEnd: UInt64 = 0
    private var lifecycleObservers: [any NSObjectProtocol] = []
    /// Interface sound does not follow the app into the background.
    private var isInBackground = false

    public private(set) var isSessionActive = false

    public convenience init(
        accessibility: SonicAccessibilityManager = SonicAccessibilityManager(),
        session: SonicAudioSession = SonicAudioSession(),
        persistentCacheDirectory: URL? = SonicConfiguration.defaultCacheDirectory
    ) {
        self.init(
            accessibility: accessibility,
            session: session,
            persistentCacheDirectory: persistentCacheDirectory,
            renderer: { $0.render(sampleRate: $1) },
            makeEngine: { SonicEngine(sampleRate: $0) }
        )
    }

    init(
        accessibility: SonicAccessibilityManager,
        session: SonicAudioSession,
        persistentCacheDirectory: URL?,
        renderer: @escaping SonicAudioCache.Renderer,
        makeEngine: @escaping @MainActor (Double) -> SonicEngine
    ) {
        self.accessibility = accessibility
        self.session = session
        self.persistentCacheDirectory = persistentCacheDirectory
        self.renderer = renderer
        self.makeEngine = makeEngine
        session.onInterruption = { [weak self] in self?.engine?.stop() }
        session.onOutputLost = { [weak self] in self?.engine?.fadeOut(over: 0.05) }
        #if canImport(UIKit)
        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isInBackground = true
                self?.engine?.stop()
            }
        })
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isInBackground = false
            }
        })
        #endif
    }

    /// The engine in use and the preparation under way, for tests.
    var currentEngine: SonicEngine? { engine }
    var preparation: Task<Void, Never>? { prepareTask }

    /// Starts making `cues` ready in the background, in the order given, so
    /// they can be scheduled without waiting on synthesis.
    public func prepare(_ cues: [SonicCue]) {
        let cache = currentCache()
        let previous = prepareTask
        prepareTask = Task {
            await previous?.value
            await cache.prepare(cues)
        }
    }

    /// Opens a session. Returns false, and plays nothing until the next
    /// session, if the audio session's owner refuses or the output is muted.
    @discardableResult
    public func beginSession(intensity: SonicIntensity = .full) -> Bool {
        releaseTask?.cancel()
        releaseTask = nil
        // An experience restarted before it ended, or while the last one was
        // still ringing out: that sound goes before this one starts.
        engine?.fadeOut(over: 0.12)
        sessionID += 1
        lastVoiceEnd = 0
        guard !session.isOutputMuted else {
            finishRelease()
            return false
        }
        let grant = session.begin()
        guard grant != .denied else {
            finishRelease()
            return false
        }
        gain = intensity.gain * (grant == .mixedWithPlayback ? Self.mixedGain : 1)
        isSessionActive = true
        // Starting an engine takes a moment. It is spent here, as the
        // experience opens and before anything in it moves, so that no sound
        // scheduled later has to wait for it.
        startEngine(sampleRate: currentCache().configuration.sampleRate)
        return true
    }

    /// Schedules `timeline` relative to `anchor` — by default, now. A cue that
    /// is not ready yet joins in step as soon as it is.
    public func play(_ timeline: SonicTimeline, anchor: SonicAnchor? = nil) {
        guard isSessionActive, !timeline.isEmpty else { return }
        let anchor = anchor ?? synchronizer.now()
        let cache = currentCache()
        for entry in timeline.entries {
            if let storage = cache.cached(entry.cue) {
                schedule(storage, entry, anchor: anchor)
            } else {
                let id = sessionID
                Task {
                    let storage = await cache.storage(for: entry.cue)
                    guard id == sessionID, isSessionActive else { return }
                    schedule(storage, entry, anchor: anchor)
                }
            }
        }
    }

    public func endSession(_ ending: Ending) {
        guard isSessionActive else { return }
        isSessionActive = false
        let id = sessionID
        let wait: TimeInterval
        switch ending {
        case .ringOut:
            wait = max(synchronizer.seconds(from: synchronizer.now().hostTime, to: lastVoiceEnd), 0) + 0.25
        case .fadeOut(let duration):
            engine?.fadeOut(over: duration)
            wait = duration + 0.1
        }
        releaseTask = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, id == sessionID else { return }
            finishRelease()
        }
    }

    private func schedule(_ storage: SonicPCMStorage, _ entry: SonicTimeline.Entry, anchor: SonicAnchor) {
        // Running already, unless an interruption stopped it since.
        guard !isInBackground, let engine = startEngine(sampleRate: storage.sampleRate) else { return }
        let now = synchronizer.now().hostTime
        let start = synchronizer.hostTime(for: entry.offset, after: anchor, outputLatency: engine.outputLatency, now: now)
        let end = start &+ synchronizer.ticks(storage.duration)
        guard end > now, engine.schedule(storage, atHostTime: start, gain: gain * entry.gain) else { return }
        lastVoiceEnd = max(lastVoiceEnd, end)
    }

    @discardableResult
    private func startEngine(sampleRate: Double) -> SonicEngine? {
        let engine = self.engine ?? makeEngine(sampleRate)
        self.engine = engine
        do {
            try engine.start()
            return engine
        } catch {
            // No output to play through (a call in progress, no hardware).
            return nil
        }
    }

    private func currentCache() -> SonicAudioCache {
        if let cache { return cache }
        let configuration = SonicConfiguration(
            sampleRate: session.hardwareSampleRate,
            persistentCacheDirectory: persistsAudio ? persistentCacheDirectory : nil
        )
        let cache = SonicAudioCache(configuration: configuration, renderer: renderer)
        self.cache = cache
        return cache
    }

    /// Deletes every sound kept on disk; they are generated again when next
    /// needed. For after a session has ended: nothing further is prepared.
    public func removePersistedAudio() {
        guard let persistentCacheDirectory else { return }
        prepareTask?.cancel()
        let cache = cache
        Task.detached(priority: .utility) {
            await cache?.removePersistedAudio()
            try? FileManager.default.removeItem(at: persistentCacheDirectory)
        }
    }

    /// Releases the engine, the audio session and everything in memory.
    private func finishRelease() {
        prepareTask?.cancel()
        prepareTask = nil
        engine?.shutdown()
        engine = nil
        session.end()
        cache?.purgeMemory()
        cache = nil
        isSessionActive = false
    }
}
