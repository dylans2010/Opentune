// Thin application integration boundary for RecommendationKit.
//
// This file only connects OpenTune to the package: it maps `Song` into
// `RecommendationKit.MusicItem`, forwards real listening events, and
// resolves recommended ids back to catalog songs. It contains no taste
// logic, no ranking and no model training — those live in the package.
//
// One `RecommendationKit.MusicRecommendationsSystem` is created per app
// launch for the local profile. No listening history or learned state is
// sent anywhere; the package has no network client of its own.

import AVFoundation
import Combine
import Foundation
import OpenTuneCore
import RecommendationKit
import SwiftUI

// MARK: - Catalog adapter

/// Maps the app's catalog/library into the package's provider protocol.
///
/// It resolves items back to real `Song` values through the existing
/// catalog paths only (`MusicRepository.radio(after:)` and
/// `MusicCatalogSearch`), never through invented identifiers. The
/// main-actor state it starts from is snapshotted once at launch.
final class OpenTuneRecommendationCatalog: RecommendationCatalog, @unchecked Sendable {
    private let store: LibraryStore
    private var downloadedIDs: Set<String>
    private var likedIDs: Set<String>
    private var knownSongs: [String: Song] = [:]
    private let lock = NSLock()
    private var songsByItemID: [String: Song] = [:]
    private var itemsByItemID: [String: MusicItem] = [:]
    private weak var libraryRef: Library?

    @MainActor
    init(library: Library) {
        store = library.intelligenceStore
        downloadedIDs = library.downloadedIds
        likedIDs = library.likedIds
        libraryRef = library
        var songs: [String: Song] = [:]
        for song in store.allLibrarySongs() where !song.videoId.isEmpty {
            songs[song.videoId] = song
        }
        knownSongs = songs
    }

    func song(forID id: String) -> Song? {
        lock.withLock { songsByItemID[id] ?? knownSongs[id] }
    }

    /// Re-reads the library's liked/downloaded flags so a card never
    /// shows a flag that was snapshotted at launch.
    func refreshFlags(downloaded: Set<String>, liked: Set<String>) {
        lock.withLock {
            downloadedIDs = downloaded
            likedIDs = liked
        }
    }

    private func item(for song: Song) -> MusicItem {
        let item = Self.item(
            for: song,
            isDownloaded: downloadedIDs.contains(song.videoId),
            isLiked: likedIDs.contains(song.videoId)
        )
        lock.withLock {
            songsByItemID[item.id] = song
            itemsByItemID[item.id] = item
            if songsByItemID.count > 4_000 { songsByItemID.removeAll(keepingCapacity: true) }
            if itemsByItemID.count > 4_000 { itemsByItemID.removeAll(keepingCapacity: true) }
        }
        return item
    }

    static func item(for song: Song, isDownloaded: Bool = false, isLiked: Bool = false) -> MusicItem {
        MusicItem(
            id: song.videoId,
            title: song.title,
            artistID: song.artistId,
            artistName: song.artist,
            albumID: song.albumId,
            albumName: song.albumName,
            genreName: song.genre,
            durationSeconds: seconds(from: song.durationText),
            isDownloaded: isDownloaded,
            isLiked: isLiked,
            isExplicit: song.isExplicit == true,
            releaseYear: song.releaseYear
        )
    }

    /// Parses the catalog's "3:45" / "1:02:03" duration text; 0 when the
    /// catalog does not expose a duration (never a guessed value).
    static func seconds(from durationText: String?) -> Double {
        guard let durationText else { return 0 }
        let parts = durationText.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty, parts.count <= 3 else { return 0 }
        var total = 0.0
        for (index, part) in parts.enumerated() {
            total += part * pow(60, Double(parts.count - 1 - index))
        }
        return total.isFinite ? total : 0
    }

    func item(id: String) async -> MusicItem? {
        if let item = lock.withLock({ itemsByItemID[id] }) { return item }
        guard let song = lock.withLock({ songsByItemID[id] }) ?? knownSongs[id] else { return nil }
        return item(for: song)
    }

    func libraryItems(limit: Int) async -> [MusicItem] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        let cached = lock.withLock { Array(songsByItemID.values) }
        let source = (cached + store.allLibrarySongs())
            .filter { !$0.isLocalTrack && !$0.videoId.isEmpty && seen.insert($0.videoId).inserted }
        return source.prefix(limit).map { item(for: $0) }
    }

    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem] {
        guard limit > 0, let song = self.song(forID: item.id) else { return [] }
        let radio = (try? await MusicRepository.radio(after: song)) ?? []
        return radio
            .filter { !$0.videoId.isEmpty }
            .prefix(limit)
            .map { self.item(for: $0) }
    }

    func searchItems(matching query: String, limit: Int) async -> [MusicItem] {
        guard limit > 0 else { return [] }
        let results = (try? await MusicCatalogSearch.shared.songs(query)) ?? []
        return results
            .filter { !$0.videoId.isEmpty }
            .prefix(limit)
            .map { item(for: $0) }
    }

    func popularItems(limit: Int) async -> [MusicItem] {
        guard limit > 0 else { return [] }
        return store.recentSongs(limit: limit)
            .filter { !$0.videoId.isEmpty }
            .prefix(limit)
            .map { item(for: $0) }
    }

    /// Authorized local audio for on-device acoustic analysis: only
    /// files the user already downloaded or imported, never a stream
    /// fetch. Only a bounded head window is decoded (analysis samples
    /// that window), and DRM-protected content cannot be decoded and
    /// simply reports "unavailable".
    func audioSamples(for id: String) async -> RecommendationKit.RecommendationAudioSamples? {
        let url: URL? = await MainActor.run { [weak libraryRef] in
            libraryRef?.offline(id)?.url
        }
        guard let url else { return nil }
        return await Task.detached(priority: .background, operation: {
            Self.decodeHeadWindow(of: url)
        }).value
    }

    private static func decodeHeadWindow(
        of url: URL,
        seconds: Double = 30
    ) -> RecommendationKit.RecommendationAudioSamples? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        guard format.commonFormat == .pcmFormatFloat32, format.sampleRate > 0, file.length > 0
        else { return nil }
        let rate = format.sampleRate
        let wanted = min(AVAudioFrameCount(max(1, Int(seconds * rate))), AVAudioFrameCount(file.length))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: wanted) else { return nil }
        do {
            try file.read(into: buffer, frameCount: wanted)
        } catch {
            return nil
        }
        let frames = Int(buffer.frameLength)
        guard frames > 0, let channels = buffer.floatChannelData else { return nil }
        let channelCount = max(1, Int(format.channelCount))
        var samples = [Float](repeating: 0, count: frames)
        for frame in 0..<frames {
            var accumulator: Float = 0
            for channel in 0..<channelCount {
                accumulator += channels[channel][frame]
            }
            samples[frame] = accumulator / Float(channelCount)
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? Int) ?? 0
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return RecommendationKit.RecommendationAudioSamples(
            samples: samples,
            sampleRate: rate,
            version: "file-\(size)-\(Int(modified))"
        )
    }
}

struct OpenTuneRecommendationStorage: RecommendationStorageLocation {
    var persistentRoot: URL { OpenTuneCacheLocations.authoritativeRoot }
    var cacheRoot: URL { OpenTuneCacheLocations.disposableRoot }
}

// MARK: - Manager

/// The single application boundary between OpenTune and
/// RecommendationKit.
///
/// Responsibilities: create the package system, forward real listening
/// events, expose typed recommendations to existing consumers, and
/// forward observed recommendation outcomes. It contains no learning or
/// ranking logic of its own.
@MainActor
final class UserMusicRecommendationManager: ObservableObject {
    static let shared = UserMusicRecommendationManager()

    private var system: RecommendationKit.MusicRecommendationsSystem?
    private var catalog: OpenTuneRecommendationCatalog?
    private var eventTask: Task<Void, Never>?
    private var started = false
    private weak var library: Library?
    private var cancellables: Set<AnyCancellable> = []
    /// The recommendation served for each item, so the player's
    /// completion or skip can be recorded as that recommendation's
    /// outcome.
    private var served: [String: (recommendationID: String, objective: RecommendationKit.RecommendationObjective)] = [:]
    /// Continuation stitching for the package's session attribution: the
    /// Core bus emits exactly one `ListeningSession` per track, while the
    /// package's session tracker and relationship graph need the tracks
    /// of one listening stretch to share a session id. Tracks that start
    /// within `groupGapSeconds` of the previous one join its group;
    /// anything later begins a fresh session.
    private var listeningGroup = UUID()
    private var lastListenEnd: Date?
    private static let groupGapSeconds: TimeInterval = 5 * 60
    static let discoveryTuningKey = "recommendations.taste.discovery"
    static let varietyTuningKey = "recommendations.taste.variety"
    static let confidenceTuningKey = "recommendations.taste.minimumConfidence"
    static let avoidRecentTuningKey = "recommendations.taste.avoidRecent"
    static let explicitTuningKey = "recommendations.taste.allowExplicit"

    private func stitchGroup(for session: OpenTuneCore.ListeningSession) -> UUID {
        if let last = lastListenEnd {
            if session.startedAt.timeIntervalSince(last) > Self.groupGapSeconds {
                listeningGroup = UUID()
            }
        } else {
            listeningGroup = UUID()
        }
        lastListenEnd = session.endedAt
        return listeningGroup
    }

    /// One recommendation resolved back to a catalog song, keeping the
    /// package's identity so a consumer can report what happened to it.
    struct Recommendation: Sendable {
        var song: Song
        var objective: RecommendationKit.RecommendationObjective
        var result: RecommendationKit.RecommendationResult
    }

    /// Whether the package is serving this launch. Consumers use it to
    /// keep the legacy path while the package has no state.
    var isEnabled: Bool { system != nil }

    private init() {}

    /// Starts the package for this launch. Cheap: it creates the system,
    /// loads persisted learning state, and subscribes to the listening
    /// event bus; all real work is deferred until a request or event.
    func start(library: Library) {
        guard !started else { return }
        started = true
        let adapter = OpenTuneRecommendationCatalog(library: library)
        catalog = adapter
        self.library = library
        // Library changes (like, download, import, history clear) are
        // catalog changes: the result cache must not serve a bundle that
        // was built against the old catalog.
        library.objectWillChange
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                adapter.refreshFlags(
                    downloaded: library.downloadedIds,
                    liked: library.likedIds
                )
                Task { await self.system?.catalogDidChange() }
            }
            .store(in: &cancellables)
        let created = RecommendationKit.MusicRecommendationsSystem.make(
            catalog: adapter,
            storage: OpenTuneRecommendationStorage(),
            scopeIdentifier: "local"
        )
        system = created
        eventTask = Task { [weak self] in
            await created.start()
            guard let self else { return }
            for await event in ListeningEventBus.shared.events() {
                await self.handle(event)
            }
        }
    }

    /// Forwards one real listening event into continuous learning.
    private func handle(_ event: OpenTuneCore.ListeningEvent) async {
        switch event {
        case let .session(session):
            await forward(session)
        case let .likeChanged(song, liked, at):
            guard let system, let catalog else { return }
            guard let item = await catalog.item(id: song.videoId) else { return }
            let event = RecommendationKit.ListeningEvent(
                kind: liked ? .favorited : .unfavorited,
                item: item,
                origin: .user,
                occurredAt: at,
                sessionID: listeningGroup
            )
            await system.handle(event)
        case .historyCleared:
            await system?.deleteAllLearning()
        }
    }

    private func forward(_ session: OpenTuneCore.ListeningSession) async {
        guard let system, let catalog else { return }
        guard let item = await catalog.item(id: session.song.videoId) else { return }
        let listenedSeconds = Double(session.listenedMs) / 1000
        let trackSeconds = max(Double(session.trackDurationMs) / 1000, item.durationSeconds)
        let completion = trackSeconds > 0 ? min(1, listenedSeconds / trackSeconds) : 0
        let kind: RecommendationKit.ListeningEventKind
        switch session.endReason {
        case .finished:
            kind = .playbackCompleted
        case .skippedNext, .skippedPrevious:
            kind = .skipped
        case .stopped, .replaced:
            kind = .playbackAbandoned
        }
        // A shuffled/automatic play is not an explicit choice, so the
        // generic completion signal must not teach as strongly as a chosen
        // one. The session id is threaded through, so events of one
        // playback session share one session and transitions are
        // learnable.
        let origin: RecommendationKit.ListeningEventOrigin = session.wasShuffled ? .automatic : .user
        let servedEntry = served.removeValue(forKey: session.song.videoId)
        let event = RecommendationKit.ListeningEvent(
            kind: kind,
            item: item,
            origin: origin,
            occurredAt: session.endedAt,
            listenedSeconds: listenedSeconds,
            playbackPositionSeconds: min(
                Double(session.startPositionMs) / 1000 + listenedSeconds,
                trackSeconds
            ),
            completionRatio: completion,
            sessionID: stitchGroup(for: session),
            source: session.isOffline ? .offline : .library,
            isOffline: session.isOffline
        )
        await system.handle(event)

        // A completed or skipped recommendation teaches through its own
        // outcome, not only through the listening event.
        if let servedEntry {
            let outcome: RecommendationKit.RecommendationFeedback.Outcome
            switch session.endReason {
            case .finished: outcome = .completed
            case .skippedNext, .skippedPrevious: outcome = .skipped
            case .stopped, .replaced: outcome = .skippedEarly
            }
            let version = await system.activeModel(for: servedEntry.objective).version
            await system.recordFeedback(
                RecommendationKit.RecommendationFeedback(
                    recommendationID: servedEntry.recommendationID,
                    item: item,
                    objective: servedEntry.objective,
                    outcome: outcome,
                    occurredAt: session.endedAt,
                    modelVersion: version
                )
            )
        }
    }

    /// Typed recommendations for one existing consumer. Every returned
    /// song resolves to a real catalog song through the adapter.
    func recommendations(
        for consumer: RecommendationKit.RecommendationConsumer,
        seed: Song? = nil,
        context: RecommendationKit.RecommendationContextSnapshot = RecommendationKit.RecommendationContextSnapshot(source: .library),
        limit: Int? = nil,
        excluding: Set<String> = []
    ) async -> [Song] {
        await recommendationResults(
            for: consumer,
            seed: seed,
            context: context,
            limit: limit,
            excluding: excluding
        ).map(\.song)
    }

    /// Typed recommendations for one consumer: each entry keeps the
    /// package's result (id, score, confidence, explanation, model
    /// version) so the consumer can report the outcome and the learning
    /// loop can be closed.
    func recommendationResults(
        for consumer: RecommendationKit.RecommendationConsumer,
        seed: Song? = nil,
        context: RecommendationKit.RecommendationContextSnapshot = RecommendationKit.RecommendationContextSnapshot(source: .library),
        limit: Int? = nil,
        excluding: Set<String> = []
    ) async -> [Recommendation] {
        guard let system, let catalog else { return [] }
        let defaults = UserDefaults.standard
        let discovery = min(1, max(0, defaults.object(forKey: Self.discoveryTuningKey) as? Double ?? 0.5))
        let variety = min(1, max(0, defaults.object(forKey: Self.varietyTuningKey) as? Double ?? 0.5))
        let defaultPolicy = consumer.defaultPolicy
        let confidence = min(1, max(0, defaults.object(forKey: Self.confidenceTuningKey) as? Double ?? defaultPolicy.minimumConfidence))
        let avoidRecentlyRecommended = defaults.object(forKey: Self.avoidRecentTuningKey) as? Bool ?? defaultPolicy.avoidRecentlyRecommended
        let allowExplicit = defaults.object(forKey: Self.explicitTuningKey) as? Bool ?? defaultPolicy.allowExplicit
        let policy = RecommendationKit.RecommendationPolicy(
            objective: defaultPolicy.objective,
            limit: limit ?? defaultPolicy.limit,
            explorationRate: defaultPolicy.explorationRate + (discovery - 0.5) * 0.5,
            diversityWeight: defaultPolicy.diversityWeight + (variety - 0.5) * 0.5,
            minimumConfidence: max(defaultPolicy.minimumConfidence, confidence),
            requiresDownloaded: defaultPolicy.requiresDownloaded,
            allowUnfamiliar: defaultPolicy.allowUnfamiliar,
            avoidRecentlyRecommended: avoidRecentlyRecommended,
            allowExplicit: allowExplicit
        )
        let seedItem = seed.map { OpenTuneRecommendationCatalog.item(for: $0) }
        var requestContext = context
        requestContext.seedItemID = seedItem?.id
        let request = RecommendationKit.RecommendationRequest(
            consumer: consumer,
            policy: policy,
            context: requestContext,
            seedItem: seedItem,
            excludedItemIDs: excluding
        )
        let bundle = await system.recommend(request)
        for result in bundle.results {
            served[result.item.id] = (result.recommendationID, bundle.objective)
        }
        return bundle.results.compactMap { result in
            guard let song = catalog.song(forID: result.item.id) else { return nil }
            return Recommendation(song: song, objective: bundle.objective, result: result)
        }
    }

    func searchSuggestions(seed: Song?, excluding: Set<String>, limit: Int = 12) async -> [Recommendation] {
        await recommendationResults(
            for: .search,
            seed: seed,
            context: RecommendationKit.RecommendationContextSnapshot(source: .search),
            limit: limit,
            excluding: excluding
        )
    }

    func djRecommendations(seed: Song?, excluding: Set<String>, limit: Int = 12) async -> [Recommendation] {
        await recommendationResults(
            for: .dj,
            seed: seed,
            context: RecommendationKit.RecommendationContextSnapshot(source: .recommendation),
            limit: limit,
            excluding: excluding
        )
    }

    func playlistGenerationRecommendations(seed: Song?, excluding: Set<String>, limit: Int = 25) async -> [Recommendation] {
        await recommendationResults(
            for: .playlistGeneration,
            seed: seed,
            context: RecommendationKit.RecommendationContextSnapshot(source: .playlist),
            limit: limit,
            excluding: excluding
        )
    }

    func playlistCompletionRecommendations(seed: Song?, excluding: Set<String>, limit: Int = 10) async -> [Recommendation] {
        await recommendationResults(
            for: .playlistCompletion,
            seed: seed,
            context: RecommendationKit.RecommendationContextSnapshot(source: .playlist),
            limit: limit,
            excluding: excluding
        )
    }

    func askForMusicRecommendations(seed: Song?, excluding: Set<String>, limit: Int = 12) async -> [Recommendation] {
        await recommendationResults(
            for: .discover,
            seed: seed,
            context: RecommendationKit.RecommendationContextSnapshot(source: .search),
            limit: limit,
            excluding: excluding
        )
    }

    func automaticQueueRecommendations(seed: Song?, excluding: Set<String>, limit: Int = 10) async -> [Recommendation] {
        await recommendationResults(
            for: .automaticQueue,
            seed: seed,
            context: RecommendationKit.RecommendationContextSnapshot(source: .recommendation),
            limit: limit,
            excluding: excluding
        )
    }

    func recordPreference(for song: Song, event kind: RecommendationKit.ListeningEventKind) async {
        guard let system, let catalog, let item = await catalog.item(id: song.videoId) else { return }
        await system.handle(RecommendationKit.ListeningEvent(
            kind: kind,
            item: item,
            origin: .user,
            occurredAt: Date(),
            sessionID: listeningGroup
        ))
    }

    func recordDJFeedback(for song: Song, liked: Bool) async {
        await recordPreference(for: song, event: liked ? .recommendationAccepted : .recommendationRejected)
        await recordOutcome(for: song, outcome: liked ? .favorited : .rejected)
    }

    /// Records an observed outcome (selected, completed, skipped,
    /// rejected) for a recommendation the UI showed.
    func recordOutcome(for item: Song, outcome: RecommendationKit.RecommendationFeedback.Outcome) async {
        guard let servedEntry = served.removeValue(forKey: item.videoId) else { return }
        await recordOutcome(
            recommendationID: servedEntry.recommendationID,
            item: item,
            objective: servedEntry.objective,
            outcome: outcome
        )
    }

    /// Removes all RecommendationKit learning for the local scope. The
    /// package also clears its replay window, models, feedback and caches.
    func deleteAllLearning() async {
        served.removeAll()
        await system?.deleteAllLearning()
    }

    /// Records an observed outcome (selected, completed, skipped,
    /// rejected) for a recommendation the UI showed.
    func recordOutcome(
        recommendationID: String,
        item: Song,
        objective: RecommendationKit.RecommendationObjective,
        outcome: RecommendationKit.RecommendationFeedback.Outcome
    ) async {
        guard let system else { return }
        // The model version that actually ranked the recommendation, so
        // stale feedback is detectable instead of being attributed to 0.
        let modelVersion = await system.activeModel(for: objective).version
        let feedback = RecommendationKit.RecommendationFeedback(
            recommendationID: recommendationID,
            item: OpenTuneRecommendationCatalog.item(for: item),
            objective: objective,
            outcome: outcome,
            modelVersion: modelVersion
        )
        // No per-outcome full-profile flush here: the profile is flushed
        // in batch on background (see `OpenTuneApp`), not per interaction.
        await system.recordFeedback(feedback)
    }

    func flush() async {
        await system?.flush()
    }

    func statistics() async -> RecommendationKit.RecommendationFeedbackSystem.Statistics? {
        await system?.feedbackStatistics()
    }

    deinit {
        eventTask?.cancel()
    }
}
