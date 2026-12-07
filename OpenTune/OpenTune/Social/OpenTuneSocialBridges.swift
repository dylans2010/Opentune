import Combine
import Foundation
import OpenSocialKit
import OpenTuneCore
import os

// MARK: - Song <-> SocialTrackRef Mapping

extension Song {
    func toSocialTrackRef() -> SocialTrackRef {
        SocialTrackRef(
            id: videoId,
            videoId: videoId,
            title: title,
            artist: artist,
            album: albumName,
            durationSeconds: Self.parseDurationText(durationText),
            artworkURL: thumbnailUrl.flatMap { URL(string: $0) }
        )
    }

    private static func parseDurationText(_ text: String?) -> Double? {
        guard let text, !text.isEmpty else { return nil }
        let parts = text.split(separator: ":").compactMap { Double($0) }
        switch parts.count {
        case 2: return parts[0] * 60 + parts[1]
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default: return nil
        }
    }
}

extension SocialTrackRef {
    func toSong() -> Song {
        let resolvedVideoId = (videoId?.isEmpty == false ? videoId : nil) ?? id
        let durationString: String? = durationSeconds.flatMap { seconds -> String? in
            guard seconds.isFinite, seconds > 0 else { return nil }
            let total = Int(seconds.rounded())
            if total >= 3600 {
                return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            }
            return String(format: "%d:%02d", total / 60, total % 60)
        }
        return Song(
            videoId: resolvedVideoId,
            title: title,
            artist: artist,
            thumbnailUrl: artworkURL?.absoluteString,
            durationText: durationString,
            albumName: album
        )
    }
}

// MARK: - Playback Bridge

/// Thread-safe `SocialPlaybackBridge` wrapping OpenTune's `@MainActor Player`.
/// Suppresses local echo during programmatic remote commands to prevent sync loops.
final class OpenTuneSocialPlaybackBridge: SocialPlaybackBridge, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var continuations: [UUID: AsyncStream<SocialPlaybackEvent>.Continuation] = [:]
        var suppressUntil: Date?
    }

    @MainActor private weak var player: Player?
    @MainActor private var cancellables: Set<AnyCancellable> = []

    @MainActor
    init(player: Player) {
        self.player = player
        observePlayer(player)
    }

    @MainActor
    private func observePlayer(_ player: Player) {
        cancellables.removeAll()

        Publishers.CombineLatest3(
            player.$isPlaying.removeDuplicates(),
            player.$queueState.map(\.current?.videoId).removeDuplicates(),
            player.$speed.removeDuplicates()
        )
        .dropFirst()
        .sink { [weak self, weak player] _, _, _ in
            guard let self, let player else { return }
            self.emitEventIfNotSuppressed(from: player)
        }
        .store(in: &cancellables)
    }

    @MainActor
    private func emitEventIfNotSuppressed(from player: Player) {
        let shouldSuppress = lock.withLock { state -> Bool in
            if let until = state.suppressUntil, Date() < until {
                return true
            }
            state.suppressUntil = nil
            return false
        }
        guard !shouldSuppress else { return }

        let event = SocialPlaybackEvent(
            currentTrack: player.current?.toSocialTrackRef(),
            isPlaying: player.isPlaying,
            positionSeconds: player.precisePosition,
            playbackRate: Double(player.speed),
            timestamp: Date()
        )
        let continuations = lock.withLock { Array($0.continuations.values) }
        for continuation in continuations {
            continuation.yield(event)
        }
    }

    private func markProgrammaticSuppression(duration: TimeInterval = 0.75) {
        lock.withLock { state in
            state.suppressUntil = Date().addingTimeInterval(duration)
        }
    }

    var currentTrack: SocialTrackRef? {
        get async {
            await MainActor.run { player?.current?.toSocialTrackRef() }
        }
    }

    var isPlaying: Bool {
        get async {
            await MainActor.run { player?.isPlaying ?? false }
        }
    }

    var positionSeconds: Double {
        get async {
            await MainActor.run { player?.precisePosition ?? 0 }
        }
    }

    var playbackRate: Double {
        get async {
            await MainActor.run { Double(player?.speed ?? 1.0) }
        }
    }

    func play(track: SocialTrackRef, at positionSeconds: Double, rate: Double) async throws {
        markProgrammaticSuppression()
        await MainActor.run {
            guard let player else { return }
            let song = track.toSong()
            if player.current?.videoId != song.videoId {
                player.play([song], source: .named(String(localized: "Shared Session"), icon: "person.2.fill"))
            } else if !player.isPlaying {
                player.toggle()
            }
            if positionSeconds > 0.5 {
                player.seek(to: positionSeconds)
            }
            let clamped = Float(min(2.0, max(0.5, rate)))
            if abs(player.speed - clamped) > 0.005 {
                player.speed = clamped
            }
        }
    }

    func pause() async {
        markProgrammaticSuppression()
        await MainActor.run {
            player?.pause()
        }
    }

    func resume() async {
        markProgrammaticSuppression()
        await MainActor.run {
            guard let player, !player.isPlaying else { return }
            player.toggle()
        }
    }

    func seek(to positionSeconds: Double) async {
        markProgrammaticSuppression()
        await MainActor.run {
            player?.seek(to: max(0, positionSeconds))
        }
    }

    func setPlaybackRate(_ rate: Double) async {
        markProgrammaticSuppression(duration: 0.35)
        await MainActor.run {
            guard let player else { return }
            let clamped = Float(min(2.0, max(0.5, rate)))
            if abs(player.speed - clamped) > 0.005 {
                player.speed = clamped
            }
        }
    }

    func replaceQueue(_ tracks: [SocialTrackRef], startIndex: Int) async throws {
        markProgrammaticSuppression()
        let songs = tracks.map { $0.toSong() }
        guard !songs.isEmpty else { return }
        let safeIndex = max(0, min(startIndex, songs.count - 1))
        await MainActor.run {
            player?.play(songs, from: safeIndex, source: .named(String(localized: "Shared Session"), icon: "person.2.fill"))
        }
    }

    func appendToQueue(_ tracks: [SocialTrackRef]) async throws {
        let songs = tracks.map { $0.toSong() }
        guard !songs.isEmpty else { return }
        await MainActor.run {
            player?.addToQueue(songs)
        }
    }

    func playbackEvents() -> AsyncStream<SocialPlaybackEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            self.lock.withLock { $0.continuations[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.lock.withLock { _ = $0.continuations.removeValue(forKey: id) }
            }
        }
    }
}

// MARK: - Library Bridge

final class OpenTuneSocialLibraryBridge: SocialLibraryBridge, @unchecked Sendable {
    @MainActor private weak var library: Library?

    @MainActor
    init(library: Library) {
        self.library = library
    }

    func localPlaylists() async -> [SocialLocalPlaylistSummary] {
        await MainActor.run {
            guard let library else { return [] }
            return library.playlists.map { playlist in
                let artwork = Library.customArtworkURL(for: playlist)
                    ?? playlist.covers.first.flatMap { URL(string: $0) }
                return SocialLocalPlaylistSummary(
                    id: playlist.id,
                    title: playlist.name,
                    description: playlist.description,
                    trackCount: playlist.songs.count,
                    artworkURL: artwork
                )
            }
        }
    }

    func songsInPlaylist(id: String) async -> [SocialTrackRef] {
        await MainActor.run {
            library?.playlist(id)?.songs.map { $0.toSocialTrackRef() } ?? []
        }
    }

    @discardableResult
    func createLocalPlaylist(title: String, description: String?, tracks: [SocialTrackRef]) async throws -> String {
        let songs = tracks.map { $0.toSong() }
        return try await MainActor.run {
            guard let library else {
                throw SocialError.storageError("Local library is unavailable.")
            }
            return library.createPlaylist(title, description: description, songs: songs)
        }
    }

    func addTracksToLibrary(_ tracks: [SocialTrackRef]) async throws {
        let songs = tracks.map { $0.toSong() }
        await MainActor.run {
            guard let library else { return }
            for song in songs where !library.isSavedSong(song) {
                library.toggleSavedSong(song)
            }
        }
    }

    func replaceLocalPlaylistTracks(id: String, tracks: [SocialTrackRef]) async throws {
        let songs = tracks.map { $0.toSong() }
        await MainActor.run {
            library?.setSongs(songs, forPlaylist: id)
        }
    }
}

// MARK: - Recommendation Bridge

final class OpenTuneSocialRecommendationBridge: SocialRecommendationBridge, @unchecked Sendable {
    @MainActor private weak var library: Library?

    @MainActor
    init(library: Library) {
        self.library = library
    }

    func localTasteProfile() async -> SocialTasteSummary {
        await MainActor.run {
            let memory = MusicMemoryManager.shared.snapshot
            var genres: [String: Double] = [:]
            for (key, weight) in memory.genreAffinity.sorted(by: { $0.value > $1.value }).prefix(16) {
                let name = memory.genreNames[key] ?? key
                genres[name] = max(0, weight)
            }

            var artists: [String: Double] = [:]
            for (key, weight) in memory.artistAffinity.sorted(by: { $0.value > $1.value }).prefix(25) {
                let name = memory.artistNames[key] ?? key
                artists[name] = max(0, weight)
            }

            let topTracks = memory.tracks.values
                .sorted { $0.plays > $1.plays }
                .prefix(25)
                .map { $0.song.toSocialTrackRef() }

            let recentFromLibrary: [SocialTrackRef]
            if let library {
                recentFromLibrary = Array(library.recent.prefix(25)).map { $0.toSocialTrackRef() }
                if artists.isEmpty {
                    var counts: [String: Int] = [:]
                    for song in library.allLibrarySongs.prefix(150) {
                        counts[song.artist, default: 0] += 1
                    }
                    let maxCount = Double(max(1, counts.values.max() ?? 1))
                    for (artist, count) in counts.sorted(by: { $0.value > $1.value }).prefix(20) {
                        artists[artist] = Double(count) / maxCount
                    }
                }
            } else {
                recentFromLibrary = []
            }

            let combinedRefs = topTracks.isEmpty ? recentFromLibrary : topTracks
            return SocialTasteSummary(
                userId: "",
                topGenres: genres,
                topArtists: artists,
                moodWeights: [:],
                topTrackIds: combinedRefs.map(\.id),
                recentTrackRefs: combinedRefs,
                updatedAt: Date()
            )
        }
    }

    func recommendTracks(
        for participants: [SocialTasteSummary],
        excluding excludedTrackIds: Set<String>,
        discoveryIntensity: Double,
        familiarityBalance: Double,
        limit: Int
    ) async throws -> [SocialRecommendedTrack] {
        guard limit > 0 else { return [] }

        var candidatesById: [String: (track: SocialTrackRef, contributors: Set<String>, isDiscovery: Bool, score: Double, reason: String)] = [:]

        // 1. Collect familiar tracks from participant taste summaries
        for participant in participants {
            for ref in participant.recentTrackRefs where !excludedTrackIds.contains(ref.id) {
                if var existing = candidatesById[ref.id] {
                    existing.contributors.insert(participant.userId)
                    existing.score += 0.35 + familiarityBalance * 0.25
                    existing.reason = "Shared favorite across the group"
                    candidatesById[ref.id] = existing
                } else {
                    candidatesById[ref.id] = (
                        track: ref,
                        contributors: participant.userId.isEmpty ? [] : [participant.userId],
                        isDiscovery: false,
                        score: 0.45 + familiarityBalance * 0.35,
                        reason: "Matches group listening taste"
                    )
                }
            }
        }

        // 2. Gather local library recommendations as supplementary candidates
        let localCandidates: [Song] = await MainActor.run {
            guard let library else { return [] }
            let combined = library.recommendedSongs + library.personalizedFreshCandidates
            return Array(combined.prefix(40))
        }

        let groupArtistWeights = aggregateWeights(participants.map(\.topArtists))
        let groupGenreWeights = aggregateWeights(participants.map(\.topGenres))

        for song in localCandidates where !excludedTrackIds.contains(song.videoId) {
            let ref = song.toSocialTrackRef()
            let artistBoost = groupArtistWeights[song.artist.lowercased()] ?? 0
            let genreBoost = song.genre.flatMap { groupGenreWeights[$0.lowercased()] } ?? 0
            let base = 0.35 + discoveryIntensity * 0.3 + min(0.4, artistBoost * 0.3 + genreBoost * 0.2)
            if candidatesById[ref.id] == nil {
                candidatesById[ref.id] = (
                    track: ref,
                    contributors: [],
                    isDiscovery: true,
                    score: base,
                    reason: artistBoost > 0 ? "Similar to \(song.artist)" : "Fresh pick for your group"
                )
            }
        }

        // 3. Query catalog if we need more discovery tracks
        if candidatesById.count < limit || discoveryIntensity >= 0.4 {
            let topArtists = groupArtistWeights.sorted { $0.value > $1.value }.prefix(3).map(\.key)
            let topGenres = groupGenreWeights.sorted { $0.value > $1.value }.prefix(2).map(\.key)
            let queries = topArtists + topGenres
            let search = MusicCatalogSearch()

            for query in queries.prefix(3) where !query.isEmpty {
                if Task.isCancelled { break }
                if let songs = try? await search.songs(query) {
                    for song in songs.prefix(8) where !excludedTrackIds.contains(song.videoId) {
                        let ref = song.toSocialTrackRef()
                        if candidatesById[ref.id] == nil {
                            candidatesById[ref.id] = (
                                track: ref,
                                contributors: [],
                                isDiscovery: true,
                                score: 0.40 + discoveryIntensity * 0.45,
                                reason: "Discovered from \(query.capitalized)"
                            )
                        }
                    }
                }
            }
        }

        return candidatesById.values
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { entry in
                SocialRecommendedTrack(
                    track: entry.track,
                    score: min(1.0, max(0.0, entry.score)),
                    contributorUserIds: Array(entry.contributors),
                    reason: entry.reason,
                    isDiscovery: entry.isDiscovery
                )
            }
    }

    func generateGroupDJTracks(
        seedTracks: [SocialTrackRef],
        participants: [SocialTasteSummary],
        limit: Int
    ) async throws -> [SocialTrackRef] {
        guard limit > 0 else { return [] }
        let excluded = Set(seedTracks.map(\.id))
        var queries: [String] = []
        for seed in seedTracks.prefix(3) where !seed.artist.isEmpty {
            queries.append("\(seed.artist) \(seed.title)")
        }
        let artistWeights = aggregateWeights(participants.map(\.topArtists))
        for artist in artistWeights.sorted(by: { $0.value > $1.value }).prefix(3).map(\.key) {
            queries.append(artist)
        }
        if queries.isEmpty {
            let local = await localTasteProfile()
            queries = Array(local.topArtists.keys.prefix(3))
        }

        var results: [SocialTrackRef] = []
        var seen = excluded
        let search = MusicCatalogSearch()

        for query in queries.prefix(4) where !query.isEmpty {
            if results.count >= limit || Task.isCancelled { break }
            if let songs = try? await search.songs(query) {
                for song in songs where seen.insert(song.videoId).inserted {
                    results.append(song.toSocialTrackRef())
                    if results.count >= limit { break }
                }
            }
        }

        if results.count < limit {
            let fallback = try await recommendTracks(
                for: participants,
                excluding: seen,
                discoveryIntensity: 0.55,
                familiarityBalance: 0.45,
                limit: limit - results.count
            )
            results.append(contentsOf: fallback.map(\.track))
        }

        return Array(results.prefix(limit))
    }

    private func aggregateWeights(_ maps: [[String: Double]]) -> [String: Double] {
        var combined: [String: Double] = [:]
        for map in maps {
            for (k, v) in map {
                let normalized = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !normalized.isEmpty else { continue }
                combined[normalized, default: 0] += v
            }
        }
        return combined
    }
}

// MARK: - Catalog Bridge

final class OpenTuneSocialCatalogBridge: SocialCatalogBridge, @unchecked Sendable {
    @MainActor private weak var library: Library?
    private let catalogSearch = MusicCatalogSearch()

    @MainActor
    init(library: Library) {
        self.library = library
    }

    func resolveTrack(id: String) async throws -> SocialTrackRef? {
        if let local = await MainActor.run(body: {
            library?.allLibrarySongs.first(where: { $0.videoId == id })?.toSocialTrackRef()
        }) {
            return local
        }
        let matches = try await catalogSearch.songs(id)
        if let exact = matches.first(where: { $0.videoId == id }) {
            return exact.toSocialTrackRef()
        }
        return matches.first?.toSocialTrackRef()
    }

    func searchTracks(query: String, limit: Int) async throws -> [SocialTrackRef] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let songs = try await catalogSearch.songs(trimmed)
        return songs.prefix(limit).map { $0.toSocialTrackRef() }
    }
}

// MARK: - Cache Bridge

final class OpenTuneSocialCacheBridge: SocialCacheBridge, @unchecked Sendable {
    private struct SocialFeatureCacheParticipant: FeatureCacheParticipant {
        let cacheID: String
        let cacheDisplayName: String
        let sizeProvider: @Sendable () async -> SocialCacheMetrics
        let purgeHandler: @Sendable () async -> Void

        func cacheMetrics() async -> FeatureCacheMetrics {
            let m = await sizeProvider()
            return FeatureCacheMetrics(
                id: cacheID,
                displayName: cacheDisplayName,
                diskBytes: m.diskBytes,
                diskEntries: m.entryCount,
                memoryEntries: 0
            )
        }

        func purgeCacheMemory() async {}

        func clearCache() async {
            await purgeHandler()
        }
    }

    func registerSocialCache(
        identifier: String,
        displayName: String,
        sizeProvider: @escaping @Sendable () async -> SocialCacheMetrics,
        purgeHandler: @escaping @Sendable () async -> Void
    ) async {
        let participant = SocialFeatureCacheParticipant(
            cacheID: identifier,
            cacheDisplayName: displayName,
            sizeProvider: sizeProvider,
            purgeHandler: purgeHandler
        )
        await MainActor.run {
            GlobalCacheManager.shared.register(participant)
        }
    }

    func reportCacheMetrics(_ metrics: SocialCacheMetrics, for identifier: String) async {
        // GlobalCacheManager queries `cacheMetrics()` on demand; nothing extra required here.
    }
}
