import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
public final class SonicPlaybackController {
    public enum Ending: Sendable, Equatable {
        case ringOut
        case fadeOut(TimeInterval)
    }

    public static let mixedGain: Float = 0.6

    public let accessibility: SonicAccessibilityManager
    public let session: SonicAudioSession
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

    var currentEngine: SonicEngine? { engine }
    var preparation: Task<Void, Never>? { prepareTask }

    public func prepare(_ cues: [SonicCue]) {
        let cache = currentCache()
        let previous = prepareTask
        prepareTask = Task {
            await previous?.value
            await cache.prepare(cues)
        }
    }

    @discardableResult
    public func beginSession(intensity: SonicIntensity = .full) -> Bool {
        releaseTask?.cancel()
        releaseTask = nil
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
        startEngine(sampleRate: currentCache().configuration.sampleRate)
        return true
    }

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

    public func removePersistedAudio() {
        guard let persistentCacheDirectory else { return }
        prepareTask?.cancel()
        let cache = cache
        Task.detached(priority: .utility) {
            await cache?.removePersistedAudio()
            try? FileManager.default.removeItem(at: persistentCacheDirectory)
        }
    }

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
