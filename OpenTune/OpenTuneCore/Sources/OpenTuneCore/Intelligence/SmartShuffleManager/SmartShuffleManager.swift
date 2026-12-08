import Foundation

@MainActor
public final class SmartShuffleManager {
    public static let shared = SmartShuffleManager()

    public private(set) var preferences: SmartShufflePreferences
    public private(set) var learned: SmartShuffleLearnedState
    public private(set) var session: SmartShuffleSession
    public private(set) var diagnostics = SmartShuffleDiagnostics()

    private var storage: SmartShuffleStorage

    public init(storage: SmartShuffleStorage = SmartShuffleStorage(url: nil)) {
        self.storage = storage
        let loaded = storage.load() ?? .default
        preferences = loaded.preferences
        learned = loaded.learned
        session = .idle
    }

    public func configureStorage(_ url: URL?) {
        storage = SmartShuffleStorage(url: url)
        if let document = storage.load() {
            preferences = document.preferences
            learned = document.learned
        }
    }

    public func updatePreferences(_ update: SmartShufflePreferences) {
        guard update != preferences else { return }
        preferences = update
        persist()
    }

    public func resetPreferences() {
        updatePreferences(.default)
    }

    public func mutatePreferences(_ mutate: (inout SmartShufflePreferences) -> Void) {
        var copy = preferences
        mutate(&copy)
        updatePreferences(SmartShufflePreferences(
            discovery: copy.discovery,
            rediscovery: copy.rediscovery,
            artistDiversity: copy.artistDiversity,
            genreDiversity: copy.genreDiversity,
            repetitionWindow: copy.repetitionWindow,
            transitionCompatibility: copy.transitionCompatibility,
            sessionAdaptation: copy.sessionAdaptation,
            playlistOnly: copy.playlistOnly,
            allowExternalDiscovery: copy.allowExternalDiscovery,
            avoidRecentlyPlayed: copy.avoidRecentlyPlayed,
            allowExplicit: copy.allowExplicit,
            offlineOnly: copy.offlineOnly
        ))
    }

    public func beginSession(at date: Date = Date()) {
        session.begin(at: date)
        diagnostics.sessionStarts += 1
    }

    public func endSession() {
        session.end()
    }

    public func endSessionIfIdle(now: Date = Date(), gap: TimeInterval = 30 * 60) {
        guard let last = session.lastActivityAt else { return }
        if now.timeIntervalSince(last) > gap {
            session.end()
        }
    }

    public func record(_ event: SmartShuffleFeedbackEvent) {
        SmartShuffleFeedback.apply(
            event,
            session: &session,
            learned: &learned,
            preferences: preferences
        )
        diagnostics.recordFeedback(event.kind)
        persist()
    }

    public func recordPlayback(song: Song, energy: Double? = nil, at date: Date = Date()) {
        record(SmartShuffleFeedbackEvent(kind: .started, song: song, energy: energy, at: date))
    }

    public func rank(
        candidates: [SmartShuffleCandidate],
        current: Song?,
        context: SmartShuffleContext,
        memory: MusicMemorySnapshot,
        now: Date = Date(),
        seed: UInt64? = nil,
        alreadyQueued: Set<String> = []
    ) -> SmartShuffleResult {
        let start = DispatchTime.now().uptimeNanoseconds
        let effectiveSeed = seed ?? UInt64.random(in: 1...UInt64.max)
        let measuredDiscovery = memory.livePlays >= SmartShuffleConfiguration.measuredDiscoveryMinimumPlays
            ? memory.discoveryRate
            : nil
        let request = SmartShuffleRequest(
            current: current,
            candidates: candidates,
            preferences: preferences,
            session: session,
            context: context,
            learned: learned,
            now: now,
            seed: effectiveSeed,
            alreadyQueued: alreadyQueued,
            contextTimeAffinity: SmartShuffleContextAnalysis.timeAffinity(memory: memory, at: now),
            discoveryRate: measuredDiscovery
        )
        let result = SmartShuffleRankingPipeline.rank(request)
        markExposed(result)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        diagnostics.recordBuild(result: result, at: now, durationMs: elapsed)
        if session.startedAt == nil, let current {
            session.begin(at: now)
            session.recordPlayback(song: current, energy: nil, at: now)
        }
        persist()
        return result
    }

    private func markExposed(_ result: SmartShuffleResult) {
        let now = Date()
        for item in result.ranked where item.candidate.origin == .recommendation {
            learned.exposedRecommendationIds[item.candidate.song.videoId] = now
        }
        learned.trim(now: now)
    }

    public func wasRecentlyExposed(_ videoId: String, within: TimeInterval, now: Date = Date()) -> Bool {
        learned.wasExposed(videoId, within: within, now: now)
    }

    public func portableState() -> SmartShufflePortableState {
        SmartShufflePortableState(
            preferences: preferences,
            learned: learned,
            updatedAt: max(learned.updatedAt, Date())
        )
    }

    public func restore(_ state: SmartShufflePortableState, merge: Bool = true) {
        let merged = merge
            ? SmartShuffleCloudMerge.merge(local: portableState(), remote: state)
            : state
        preferences = merged.preferences
        learned = merged.learned
        persist()
    }

    public func diagnosticsSnapshot() -> SmartShuffleDiagnostics { diagnostics }

    private func persist() {
        var document = SmartShufflePortableState(
            preferences: preferences,
            learned: learned,
            updatedAt: Date()
        )
        document.learned.trim()
        storage.save(document)
    }
}
