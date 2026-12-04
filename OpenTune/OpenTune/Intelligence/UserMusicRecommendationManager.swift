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
    private let downloadedIDs: Set<String>
    private let likedIDs: Set<String>
    private var knownSongs: [String: Song] = [:]
    private let lock = NSLock()
    private var songsByItemID: [String: Song] = [:]
    private var itemsByItemID: [String: MusicItem] = [:]

    @MainActor
    init(library: Library) {
        store = library.intelligenceStore
        downloadedIDs = library.downloadedIds
        likedIDs = library.likedIds
        var songs: [String: Song] = [:]
        for song in store.allLibrarySongs() where !song.videoId.isEmpty {
            songs[song.videoId] = song
        }
        knownSongs = songs
    }

    func song(forID id: String) -> Song? {
        lock.withLock { songsByItemID[id] ?? knownSongs[id] }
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

    private init() {}

    /// Starts the package for this launch. Cheap: it creates the system,
    /// loads persisted learning state, and subscribes to the listening
    /// event bus; all real work is deferred until a request or event.
    func start(library: Library) {
        guard !started else { return }
        started = true
        let adapter = OpenTuneRecommendationCatalog(library: library)
        catalog = adapter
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
                occurredAt: at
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
        let event = RecommendationKit.ListeningEvent(
            kind: kind,
            item: item,
            origin: .user,
            occurredAt: session.endedAt,
            listenedSeconds: listenedSeconds,
            playbackPositionSeconds: Double(session.startPositionMs) / 1000 + listenedSeconds,
            completionRatio: completion,
            source: session.isOffline ? .offline : .library,
            isOffline: session.isOffline
        )
        await system.handle(event)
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
        guard let system, let catalog else { return [] }
        let defaultPolicy = consumer.defaultPolicy
        let policy = limit.map {
            RecommendationKit.RecommendationPolicy(
                objective: defaultPolicy.objective,
                limit: $0,
                explorationRate: defaultPolicy.explorationRate,
                diversityWeight: defaultPolicy.diversityWeight,
                minimumConfidence: defaultPolicy.minimumConfidence,
                requiresDownloaded: defaultPolicy.requiresDownloaded,
                allowUnfamiliar: defaultPolicy.allowUnfamiliar,
                avoidRecentlyRecommended: defaultPolicy.avoidRecentlyRecommended
            )
        }
        let seedItem = seed.map { OpenTuneRecommendationCatalog.item(for: $0) }
        var requestContext = context
        requestContext.seedItemID = seedItem?.id
        let request = RecommendationKit.RecommendationRequest(
            consumer: consumer,
            policy: policy ?? defaultPolicy,
            context: requestContext,
            seedItem: seedItem,
            excludedItemIDs: excluding
        )
        let bundle = await system.recommend(request)
        return bundle.results.compactMap { catalog.song(forID: $0.item.id) }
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
        let feedback = RecommendationKit.RecommendationFeedback(
            recommendationID: recommendationID,
            item: OpenTuneRecommendationCatalog.item(for: item),
            objective: objective,
            outcome: outcome,
            modelVersion: 0
        )
        await system.recordFeedback(feedback)
        await system.flush()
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
