import AVFoundation
import Combine
import Foundation
import OpenTuneCore
import RecommendationKit
import SwiftUI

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

    func refreshFlags(downloaded: Set<String>, liked: Set<String>) {
        lock.withLock {
            downloadedIDs = downloaded
            likedIDs = liked
        }
    }

    func makeItem(for song: Song) -> MusicItem {
        item(for: song)
    }

    private func item(for song: Song) -> MusicItem {
        let flags = lock.withLock {
            (downloaded: downloadedIDs.contains(song.videoId), liked: likedIDs.contains(song.videoId))
        }
        let item = Self.item(
            for: song,
            isDownloaded: flags.downloaded,
            isLiked: flags.liked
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
        var results = radio.filter { !$0.videoId.isEmpty && $0.videoId != song.videoId }

        // Radio is unavailable offline and occasionally returns no continuation
        // for an otherwise valid song. Keep recommendations useful there by
        // using real library relationships: playlist neighbours first, then the
        // same artist. No synthetic candidates are introduced.
        if results.count < limit {
            var scores: [String: (song: Song, score: Int)] = [:]
            let seedArtist = MusicMemorySnapshot.key(song.artist)
            for playlist in store.playlists {
                guard playlist.songs.contains(where: { $0.videoId == song.videoId }) else { continue }
                for candidate in playlist.songs where candidate.videoId != song.videoId && !candidate.isLocalTrack {
                    var entry = scores[candidate.videoId] ?? (candidate, 0)
                    entry.score += 4
                    scores[candidate.videoId] = entry
                }
            }
            for candidate in store.allLibrarySongs()
            where candidate.videoId != song.videoId && !candidate.isLocalTrack
                && MusicMemorySnapshot.key(candidate.artist) == seedArtist {
                var entry = scores[candidate.videoId] ?? (candidate, 0)
                entry.score += 2 + min(4, store.playCount(for: candidate.videoId))
                scores[candidate.videoId] = entry
            }
            let fallback = scores.values
                .sorted { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    return lhs.song.title.localizedCaseInsensitiveCompare(rhs.song.title) == .orderedAscending
                }
                .map(\.song)
            var seen = Set(results.map(\.videoId)).union([song.videoId])
            results.append(contentsOf: fallback.filter { seen.insert($0.videoId).inserted })
        }
        return results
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
        var plays: [String: (song: Song, count: Int, completed: Int, latest: Date)] = [:]
        for record in store.history where !record.song.isLocalTrack && !record.song.videoId.isEmpty {
            var entry = plays[record.song.videoId] ?? (record.song, 0, 0, .distantPast)
            entry.count += 1
            entry.completed += record.completed == true ? 1 : 0
            entry.latest = max(entry.latest, record.playedAt)
            if entry.count == 1 { entry.song = record.song }
            plays[record.song.videoId] = entry
        }
        let ranked = plays.values.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            if lhs.completed != rhs.completed { return lhs.completed > rhs.completed }
            if lhs.latest != rhs.latest { return lhs.latest > rhs.latest }
            return lhs.song.title.localizedCaseInsensitiveCompare(rhs.song.title) == .orderedAscending
        }.map(\.song)
        let fallback = ranked.isEmpty ? store.liked : []
        return (ranked + fallback)
            .filter { !$0.videoId.isEmpty }
            .reduce(into: (seen: Set<String>(), songs: [Song]())) { partial, song in
                if partial.seen.insert(song.videoId).inserted { partial.songs.append(song) }
            }
            .songs
            .prefix(limit)
            .map { item(for: $0) }
    }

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

@MainActor
final class UserMusicRecommendationManager: ObservableObject {
    static let shared = UserMusicRecommendationManager()

    private var system: RecommendationKit.MusicRecommendationsSystem?
    private var catalog: OpenTuneRecommendationCatalog?
    private var eventTask: Task<Void, Never>?
    private var started = false
    private weak var library: Library?
    private var cancellables: Set<AnyCancellable> = []
    private var served: [String: (recommendationID: String, objective: RecommendationKit.RecommendationObjective)] = [:]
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

    struct Recommendation: Sendable {
        var song: Song
        var objective: RecommendationKit.RecommendationObjective
        var result: RecommendationKit.RecommendationResult
    }

    var isEnabled: Bool { system != nil }

    private init() {}

    func start(library: Library) {
        guard !started else { return }
        started = true
        let adapter = OpenTuneRecommendationCatalog(library: library)
        catalog = adapter
        self.library = library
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
            await self?.ingestPersonalizationData(system: created, catalog: adapter, library: library)
            guard let self else { return }
            for await event in ListeningEventBus.shared.events() {
                await self.handle(event)
            }
        }
    }

    /// Seeds the native personalization engine with the signals that exist before any listening
    /// event: the library's play counts and likes, every playlist (co-membership links), and the
    /// user's real search history (term and artist interest).
    private func ingestPersonalizationData(
        system: RecommendationKit.MusicRecommendationsSystem,
        catalog: OpenTuneRecommendationCatalog,
        library: Library
    ) async {
        let deep = system.orchestrator.deep
        let libraryItems: [(item: MusicItem, playCount: Int, isLiked: Bool)] = library.allLibrarySongs
            .filter { !$0.isLocalTrack && !$0.videoId.isEmpty }
            .map { song in
                (catalog.makeItem(for: song), library.playCount(for: song.videoId), library.isLiked(song))
            }
        await deep.ingestLibrary(libraryItems)
        await deep.ingestPlaylists(
            library.playlists.map { playlist in
                playlist.songs.filter { !$0.isLocalTrack }.map(catalog.makeItem)
            }
        )
        var terms: [String] = []
        var artists: [String] = []
        for entry in SearchHistoryStore.shared.entries {
            switch entry.content {
            case let .query(text): terms.append(text)
            case let .entity(entity):
                if entity.kind == .artist { artists.append(entity.title) }
                else { terms.append(entity.title) }
            }
        }
        await deep.ingestSearchInterest(terms: terms, artistNames: artists)
        if let profile = UserRecommendationProfileStore.shared.profile {
            await deep.ingestTasteProfile(
                artistNames: profile.artists.map(\.name),
                artistIds: profile.artists.map(\.browseId),
                genres: profile.genres
            )
        }
        await deep.save()
    }

    /// Pushes the onboarding taste picks into the native personalizer so queue
    /// recommendations immediately reflect the artists and genres just chosen.
    func seedTasteProfile(artistNames: [String], artistIds: [String], genres: [String]) async {
        guard let deep = system?.orchestrator.deep else { return }
        await deep.ingestTasteProfile(artistNames: artistNames, artistIds: artistIds, genres: genres)
        await deep.save()
    }

    /// Learned-data counts for the Music Memory data-management UI.
    func personalizationSummary() async -> RecommendationKit.DeepPersonalizationEngine.Summary? {
        await system?.orchestrator.deep.summary()
    }

    func resetLearning() async {
        await system?.deleteAllLearning()
    }

    /// Re-runs the snapshot ingest (e.g. from Settings after the library changed a lot).
    func refreshPersonalizationData() async {
        guard let system, let catalog, let library else { return }
        await system.orchestrator.deep.reset()
        await ingestPersonalizationData(system: system, catalog: catalog, library: library)
    }

    /// Forces RecommendationKit to rebuild a fresh batch for the Home
    /// surfaces (pull-to-refresh). Prepared bundles for the Home consumers
    /// are dropped and the catalog generation is bumped so cached result
    /// bundles are regenerated instead of replayed.
    func refreshHomeBatch() async {
        guard let system else { return }
        await system.invalidatePredictions(for: .home)
        await system.invalidatePredictions(for: .predictiveHome)
        await system.invalidatePredictions(for: .quickPicks)
        await system.invalidatePredictions(for: .frequentlyAccessed)
        await system.catalogDidChange()
    }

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
            isOffline: session.isOffline,
            seekForwardCount: session.seekForwardCount,
            seekBackCount: session.seekBackCount,
            pauseCount: session.pauseCount,
            playbackSpeed: session.playbackSpeed,
            isRepeatReplay: session.isRepeatReplay
        )
        await system.handle(event)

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

    func recommendationResults(
        for consumer: RecommendationKit.RecommendationConsumer,
        seed: Song? = nil,
        context: RecommendationKit.RecommendationContextSnapshot = RecommendationKit.RecommendationContextSnapshot(source: .library),
        limit: Int? = nil,
        excluding: Set<String> = []
    ) async -> [Recommendation] {
        await unfilteredRecommendationResults(
            for: consumer, seed: seed, context: context, limit: limit, excluding: excluding
        ).filter { !$0.song.isLocalTrack }
    }

    private func unfilteredRecommendationResults(
        for consumer: RecommendationKit.RecommendationConsumer,
        seed: Song?,
        context: RecommendationKit.RecommendationContextSnapshot,
        limit: Int?,
        excluding: Set<String>,
        policyOverride: RecommendationKit.RecommendationPolicy? = nil
    ) async -> [Recommendation] {
        guard let system, let catalog else { return [] }
        let defaults = UserDefaults.standard
        let discovery = min(1, max(0, defaults.object(forKey: Self.discoveryTuningKey) as? Double ?? 0.5))
        let variety = min(1, max(0, defaults.object(forKey: Self.varietyTuningKey) as? Double ?? 0.5))
        let defaultPolicy = consumer.defaultPolicy
        let confidence = min(1, max(0, defaults.object(forKey: Self.confidenceTuningKey) as? Double ?? defaultPolicy.minimumConfidence))
        let avoidRecentlyRecommended = defaults.object(forKey: Self.avoidRecentTuningKey) as? Bool ?? defaultPolicy.avoidRecentlyRecommended
        let allowExplicit = defaults.object(forKey: Self.explicitTuningKey) as? Bool ?? defaultPolicy.allowExplicit
        let policy = policyOverride ?? RecommendationKit.RecommendationPolicy(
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
        let base = bundle.results.compactMap { result -> Recommendation? in
            guard let song = catalog.song(forID: result.item.id) else { return nil }
            return Recommendation(song: song, objective: bundle.objective, result: result)
        }
        return await supplementedWithMusicBrainz(base, seed: seed)
    }

    private func supplementedWithMusicBrainz(_ recommendations: [Recommendation], seed: Song?) async -> [Recommendation] {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents),
              let engine = MusicBrainzRuntime.shared.engine,
              !recommendations.isEmpty else { return recommendations }
        let savedArtists = Set(await engine.store.allSavedReleases().map { MusicBrainzNormalization.normalized($0.artistName) })
        let enrichments = await engine.store.allEnrichments()
        var fieldsBySong: [String: [String: String]] = [:]
        for record in enrichments where record.id.hasPrefix("song:") {
            fieldsBySong[String(record.id.dropFirst(5))] = record.fields
        }
        let seedTags = seed.flatMap { fieldsBySong[$0.videoId]?["musicbrainz.tags"] }?
            .components(separatedBy: ", ")
            .map { MusicBrainzNormalization.normalized($0) } ?? []
        return recommendations.map { recommendation in
            var recommendation = recommendation
            var supplemental = 0.0
            if savedArtists.contains(MusicBrainzNormalization.normalized(recommendation.song.artist)) {
                supplemental += 0.025
            }
            if let tags = fieldsBySong[recommendation.song.videoId]?["musicbrainz.tags"]?
                .components(separatedBy: ", ")
                .map({ MusicBrainzNormalization.normalized($0) }),
               !seedTags.isEmpty,
               !Set(tags).isDisjoint(with: Set(seedTags)) {
                supplemental += 0.03
            }
            guard supplemental > 0 else { return recommendation }
            recommendation.result = RecommendationKit.RecommendationResult(
                item: recommendation.result.item,
                score: min(1, recommendation.result.score * (1 - supplemental) + supplemental),
                confidence: recommendation.result.confidence,
                explanation: recommendation.result.explanation,
                recommendationID: recommendation.result.recommendationID,
                modelVersion: recommendation.result.modelVersion,
                isExploration: recommendation.result.isExploration
            )
            return recommendation
        }.sorted { lhs, rhs in
            if lhs.result.score != rhs.result.score { return lhs.result.score > rhs.result.score }
            return lhs.song.title.localizedCaseInsensitiveCompare(rhs.song.title) == .orderedAscending
        }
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

    func automaticQueueRecommendations(
        seed: Song?,
        anchor: Song? = nil,
        playbackOrigin: PlaybackOriginSnapshot? = nil,
        excluding: Set<String>,
        limit: Int = 10
    ) async -> [Recommendation] {
        guard let playbackOrigin, playbackOrigin.isAnchoredSearchSession else {
            var context = RecommendationKit.RecommendationContextSnapshot(source: .recommendation)
            if let playbackOrigin, let seed {
                let seedItem = OpenTuneRecommendationCatalog.item(for: seed)
                context.sessionID = playbackOrigin.sessionID
                context.playbackOrigin = recommendationOriginMetadata(from: playbackOrigin, anchor: seedItem)
            }
            let consumer: RecommendationKit.RecommendationConsumer = switch playbackOrigin?.kind {
            case .smartShuffle: .intelligentShuffle
            case .dj: .dj
            default: .automaticQueue
            }
            return await recommendationResults(
                for: consumer,
                seed: seed,
                context: context,
                limit: limit,
                excluding: excluding
            )
        }
        guard let system,
              let catalog,
              let anchorSong = anchor ?? seed,
              anchorSong.videoId == playbackOrigin.selectedTrackID
        else { return [] }

        let anchorItem = catalog.makeItem(for: anchorSong)
        let originMetadata = recommendationOriginMetadata(from: playbackOrigin, anchor: anchorItem)
        let sessionAnchor = await system.establishSearchSessionIfNeeded(
            anchor: anchorItem,
            origin: originMetadata
        )

        let defaults = UserDefaults.standard
        let basePolicy = RecommendationKit.RecommendationConsumer.automaticQueue.defaultPolicy
        let allowExplicit = defaults.object(forKey: Self.explicitTuningKey) as? Bool ?? basePolicy.allowExplicit
        let strictPolicy = RecommendationKit.RecommendationPolicy(
            objective: .search,
            limit: limit,
            explorationRate: 0,
            diversityWeight: 0.2,
            minimumConfidence: 0,
            requiresDownloaded: false,
            allowUnfamiliar: true,
            avoidRecentlyRecommended: true,
            allowExplicit: allowExplicit
        )
        let context = RecommendationKit.RecommendationContextSnapshot(
            source: .search,
            isOffline: !(await NetworkMonitor.shared.status.isConnected),
            seedItemID: seed?.videoId ?? anchorSong.videoId,
            sessionID: playbackOrigin.sessionID,
            playbackOrigin: originMetadata,
            searchAnchor: sessionAnchor
        )
        let strict = await unfilteredRecommendationResults(
            for: .automaticQueue,
            seed: seed ?? anchorSong,
            context: context,
            limit: limit,
            excluding: excluding,
            policyOverride: strictPolicy
        ).filter { !$0.song.isLocalTrack }

        // Adaptive blend: meaningful early skips of session recommendations
        // reduce the anchor's influence — personalized candidates replace part
        // of the strict tail until the session de-anchors entirely.
        let rejections = sessionAnchor.rejectionCount
        guard rejections > 0, !strict.isEmpty else { return strict }
        let personalizedSlots = min(limit, rejections * 3)
        let strictSlots = max(0, limit - personalizedSlots)
        guard personalizedSlots > 0 else { return strict }

        var personalizedContext = RecommendationKit.RecommendationContextSnapshot(source: .recommendation)
        personalizedContext.sessionID = playbackOrigin.sessionID
        personalizedContext.playbackOrigin = originMetadata
        var personalizedExclusions = excluding
        personalizedExclusions.formUnion(strict.map { $0.song.videoId })
        let personalized = await recommendationResults(
            for: .automaticQueue,
            seed: seed,
            context: personalizedContext,
            limit: personalizedSlots,
            excluding: personalizedExclusions
        )
        return Array(strict.prefix(strictSlots)) + personalized.prefix(personalizedSlots)
    }

    /// Rejections at or above which the anchored search session is abandoned.
    static let searchSessionDeAnchorThreshold = RecommendationKit.SearchSessionAnchor.deAnchorThreshold

    /// Records a meaningful early skip of a session-generated recommendation.
    /// Returns the session's rejection total (0 when unknown or not current).
    @discardableResult
    func noteSearchSessionRecommendationSkip(sessionID: UUID?) async -> Int {
        guard let system, let sessionID else { return 0 }
        return await system.noteSearchSessionRejection(sessionID: sessionID)
    }

    func clearSearchPlaybackSession(expectedSessionID: UUID? = nil) async {
        await system?.clearSearchSession(sessionID: expectedSessionID)
    }

    private func recommendationOriginMetadata(
        from snapshot: PlaybackOriginSnapshot,
        anchor: MusicItem
    ) -> RecommendationKit.PlaybackOriginMetadata {
        RecommendationKit.PlaybackOriginMetadata(
            kind: RecommendationKit.PlaybackOriginKind(rawValue: snapshot.kind.rawValue) ?? .unknown,
            identifier: snapshot.originID,
            title: snapshot.metadata["originTitle"],
            searchQuery: snapshot.query,
            artistID: snapshot.artistID ?? anchor.artistID,
            albumID: snapshot.albumID ?? anchor.albumID,
            playlistID: snapshot.playlistID,
            sessionID: snapshot.sessionID,
            isUserInitiated: snapshot.isUserInitiated,
            timestamp: snapshot.timestamp,
            recommendationPolicy: snapshot.recommendationPolicy.flatMap {
                RecommendationKit.RecommendationObjective(rawValue: $0)
            }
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

    func recordOutcome(for item: Song, outcome: RecommendationKit.RecommendationFeedback.Outcome) async {
        guard let servedEntry = served.removeValue(forKey: item.videoId) else { return }
        await recordOutcome(
            recommendationID: servedEntry.recommendationID,
            item: item,
            objective: servedEntry.objective,
            outcome: outcome
        )
    }

    func deleteAllLearning() async {
        served.removeAll()
        await system?.deleteAllLearning()
    }

    func recordOutcome(
        recommendationID: String,
        item: Song,
        objective: RecommendationKit.RecommendationObjective,
        outcome: RecommendationKit.RecommendationFeedback.Outcome
    ) async {
        guard let system else { return }
        let modelVersion = await system.activeModel(for: objective).version
        let feedback = RecommendationKit.RecommendationFeedback(
            recommendationID: recommendationID,
            item: OpenTuneRecommendationCatalog.item(for: item),
            objective: objective,
            outcome: outcome,
            modelVersion: modelVersion
        )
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
