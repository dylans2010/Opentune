import Foundation
import RecommendationRankingCXX

/// Deep per-user personalization kept entirely in native C++ (`RKPersonalizer`): a taste
/// embedding learned from everything the user engaged with, decaying affinity tables,
/// a co-membership graph built from playlists and back-to-back plays, and term interest
/// learned from searches. Swift only feeds observations and asks for scores — all the
/// learning and math runs natively.
public actor DeepPersonalizationEngine {
    public struct Summary: Sendable {
        public var affinities: Int
        public var playlistLinks: Int
        public var observations: Int
        public var playlistsIngested: Int
        public var libraryItemsIngested: Int
        public var searchTermsIngested: Int
        public var lastIngestedAt: Date?
    }

    /// Owns the native state so it is always destroyed with the engine, on any thread.
    private final class PersonalizerBox: @unchecked Sendable {
        var pointer: OpaquePointer?

        init(dims: Int) {
            pointer = rk_personalizer_create(dims)
        }

        deinit {
            if let pointer { rk_personalizer_destroy(pointer) }
        }

        func swap(_ replacement: OpaquePointer?) {
            if let pointer { rk_personalizer_destroy(pointer) }
            pointer = replacement
        }
    }

    private let box: PersonalizerBox
    private var handle: OpaquePointer? { box.pointer }
    private let fileURL: URL
    private var ingestedPlaylists = 0
    private var ingestedLibraryItems = 0
    private var ingestedSearchTerms = 0
    private var lastIngestedAt: Date?
    private var needsSave = false

    private static let fnvOffset: UInt64 = 14_695_981_039_346_656_037
    private static let fnvPrime: UInt64 = 1_099_511_628_211

    /// Mirrors RKAffinityKind in RKPersonalizer.h.
    private enum AffinityKind {
        static let artist: Int32 = 0
        static let genre: Int32 = 1
        static let album: Int32 = 2
        static let track: Int32 = 3
        static let term: Int32 = 4
    }

    public init(scope: String, storage: any RecommendationStorageLocation) {
        let directory = storage.persistentRoot.appendingPathComponent("RecommendationKit", isDirectory: true)
        let safe = scope.isEmpty ? "default" : scope
        fileURL = directory.appendingPathComponent("deep-personalization-\(safe).bin")
        box = PersonalizerBox(dims: MusicEmbeddingEngine.dimensions)
    }

    // MARK: - Keys

    /// FNV-1a so Swift and any other producer hash keys identically.
    nonisolated static func key(_ text: String) -> UInt64 {
        guard !text.isEmpty else { return 0 }
        var hash = fnvOffset
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* fnvPrime
        }
        return hash == 0 ? 1 : hash
    }

    private static func keys(for item: MusicItem) -> (item: UInt64, artist: UInt64, genre: UInt64, album: UInt64) {
        (
            key(item.id),
            key(item.artistKey),
            key(item.genreKey),
            key(item.albumKey)
        )
    }

    // MARK: - Observations

    /// Weights a listening event: completions and favourites teach strongly, skips teach
    /// negatively, abandoned plays barely register.
    public func observe(_ event: ListeningEvent) {
        guard handle != nil else { return }
        let weight: Double
        switch event.kind {
        case .playbackCompleted: weight = 0.6 + 0.4 * event.completionRatio
        case .playbackAbandoned: weight = event.completionRatio >= 0.5 ? 0.15 : -0.25
        case .skipped: weight = event.completionRatio < 0.2 ? -0.6 : -0.2
        case .manualSelection: weight = 0.35
        case .automaticSelection: weight = 0.1
        case .recommendedSelection, .recommendationAccepted: weight = 0.5
        case .recommendationIgnored: weight = -0.1
        case .recommendationRejected: weight = -0.5
        case .favorited: weight = 1.0
        case .unfavorited: weight = -0.6
        case .addedToPlaylist: weight = 0.8
        case .removedFromPlaylist: weight = -0.4
        case .artistSelected, .albumSelected, .genreSelected: weight = 0.5
        case .searchPerformed, .searchResultSelected: weight = 0.3
        case .playlistPlayed: weight = 0.4
        case .downloaded: weight = 0.7
        case .downloadRemoved: weight = -0.3
        case .playbackStarted: weight = 0.1
        case .playbackPaused, .playbackResumed: weight = 0.05
        case .queueModified, .sessionStarted, .sessionEnded: weight = 0.05
        }
        let originScale: Double
        switch event.origin {
        case .user, .queue: originScale = 1
        case .recommendation, .automatic, .system: originScale = 0.6
        }
        let final = weight * originScale
        guard final != 0 else { return }
        let keys = Self.keys(for: event.item)
        let embedding = MusicEmbeddingEngine().embed(item: event.item).vector
        embedding.withUnsafeBufferPointer { buffer in
            rk_personalizer_observe(
                handle,
                keys.item, keys.artist, keys.genre, keys.album,
                buffer.baseAddress,
                final,
                event.occurredAt.timeIntervalSince1970
            )
        }
        needsSave = true
    }

    /// A playlist is strong evidence its songs belong together — links every pair and teaches
    /// a modest positive affinity for each member.
    public func ingestPlaylists(_ playlists: [[MusicItem]], now: Date = Date()) {
        guard handle != nil else { return }
        let timestamp = now.timeIntervalSince1970
        var count = 0
        for playlist in playlists where playlist.count > 1 {
            count += 1
            let items = Array(playlist.prefix(120))
            for item in items where item.isTrack {
                let keys = Self.keys(for: item)
                rk_personalizer_observe_interest(handle, AffinityKind.artist, keys.artist, 0.15, timestamp)
                rk_personalizer_observe_interest(handle, AffinityKind.track, keys.item, 0.2, timestamp)
            }
            for i in items.indices where items[i].isTrack {
                for j in items.indices where j != i {
                    rk_personalizer_link(handle, Self.key(items[i].id), Self.key(items[j].id), 1.0)
                }
            }
        }
        ingestedPlaylists = count
        lastIngestedAt = now
        needsSave = true
    }

    /// Play counts and likes from the library become affinity observations: every play is a
    /// small positive observation, likes are big ones.
    public func ingestLibrary(_ items: [(item: MusicItem, playCount: Int, isLiked: Bool)], now: Date = Date()) {
        guard handle != nil else { return }
        let timestamp = now.timeIntervalSince1970
        var count = 0
        for entry in items where entry.item.isTrack {
            count += 1
            let keys = Self.keys(for: entry.item)
            let weight = min(Double(max(entry.playCount, 0)) * 0.08, 0.8) + (entry.isLiked ? 0.6 : 0)
            guard weight > 0 else { continue }
            let embedding = MusicEmbeddingEngine().embed(item: entry.item).vector
            embedding.withUnsafeBufferPointer { buffer in
                rk_personalizer_observe(
                    handle,
                    keys.item, keys.artist, keys.genre, keys.album,
                    buffer.baseAddress,
                    weight,
                    timestamp
                )
            }
        }
        ingestedLibraryItems = count
        lastIngestedAt = now
        needsSave = true
    }

    /// Search terms and selected entities teach term/artist interest. Affinity keys must live
    /// in the same space the scorer queries (`MusicItem.artistKey`/`itemKey` — `key("name:…")`
    /// or `key("id:…")`); hashing the raw text would write affinities no candidate ever hits.
    public func ingestSearchInterest(terms: [String], artistNames: [String], now: Date = Date()) {
        guard handle != nil else { return }
        let timestamp = now.timeIntervalSince1970
        var count = 0
        for term in terms {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else { continue }
            count += 1
            rk_personalizer_observe_interest(handle, AffinityKind.term, Self.key("name:\(trimmed)"), 0.3, timestamp)
        }
        for name in artistNames {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else { continue }
            count += 1
            rk_personalizer_observe_interest(handle, AffinityKind.artist, Self.key("name:\(trimmed)"), 0.4, timestamp)
            rk_personalizer_observe_interest(handle, AffinityKind.term, Self.key("name:\(trimmed)"), 0.4, timestamp)
        }
        ingestedSearchTerms += count
        lastIngestedAt = now
        needsSave = true
    }

    /// Onboarding taste picks are the strongest pre-listening signal: write them straight
    /// into the artist/genre affinity tables using the candidate key space.
    public func ingestTasteProfile(artistNames: [String], artistIds: [String] = [], genres: [String] = [], now: Date = Date()) {
        guard handle != nil else { return }
        let timestamp = now.timeIntervalSince1970
        var count = 0
        for name in artistNames {
            let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty else { continue }
            count += 1
            rk_personalizer_observe_interest(handle, AffinityKind.artist, Self.key("name:\(normalized)"), 0.6, timestamp)
            rk_personalizer_observe_interest(handle, AffinityKind.term, Self.key("name:\(normalized)"), 0.4, timestamp)
        }
        for id in artistIds {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            count += 1
            rk_personalizer_observe_interest(handle, AffinityKind.artist, Self.key("id:\(trimmed)"), 0.6, timestamp)
        }
        for genre in genres {
            let normalized = genre.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty else { continue }
            count += 1
            rk_personalizer_observe_interest(handle, AffinityKind.genre, Self.key(normalized), 0.5, timestamp)
        }
        guard count > 0 else { return }
        lastIngestedAt = now
        needsSave = true
    }

    // MARK: - Scoring

    /// The native personal score for a candidate. `seed` supplies the co-membership channel.
    public func score(item: MusicItem, seed: MusicItem?, now: Date = Date()) -> Double {
        guard let handle else { return 0 }
        let keys = Self.keys(for: item)
        let embedding = MusicEmbeddingEngine().embed(item: item).vector
        let seedKey = seed.map { Self.key($0.id) } ?? 0
        return embedding.withUnsafeBufferPointer { buffer in
            rk_personalizer_score(
                handle,
                buffer.baseAddress,
                keys.item, keys.artist, keys.genre, keys.album,
                seedKey,
                now.timeIntervalSince1970
            )
        }
    }

    /// Scores a batch of candidates without re-entering the actor per item.
    public func scores(items: [MusicItem], seed: MusicItem?, now: Date = Date()) -> [Double] {
        items.map { score(item: $0, seed: seed, now: now) }
    }

    // MARK: - Summary & persistence

    public func summary() -> Summary {
        Summary(
            affinities: Int(rk_personalizer_affinity_count(handle)),
            playlistLinks: Int(rk_personalizer_link_count(handle)),
            observations: Int(rk_personalizer_observation_count(handle)),
            playlistsIngested: ingestedPlaylists,
            libraryItemsIngested: ingestedLibraryItems,
            searchTermsIngested: ingestedSearchTerms,
            lastIngestedAt: lastIngestedAt
        )
    }

    public func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let restored = data.withUnsafeBytes({ bytes -> OpaquePointer? in
                  guard let base = bytes.baseAddress else { return nil }
                  return rk_personalizer_deserialize(base.assumingMemoryBound(to: UInt8.self), bytes.count)
              })
        else { return }
        box.swap(restored)
    }

    public func save() {
        guard let handle, needsSave else { return }
        let capacity = rk_personalizer_serialized_size(handle)
        guard capacity > 0 else { return }
        var data = Data(count: capacity)
        let written = data.withUnsafeMutableBytes { bytes -> Int in
            guard let base = bytes.baseAddress else { return 0 }
            return rk_personalizer_serialize(handle, base.assumingMemoryBound(to: UInt8.self), bytes.count)
        }
        guard written > 0 else { return }
        data.count = written
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
        needsSave = false
    }

    public func reset() {
        if let handle { rk_personalizer_reset(handle) }
        ingestedPlaylists = 0
        ingestedLibraryItems = 0
        ingestedSearchTerms = 0
        lastIngestedAt = nil
        try? FileManager.default.removeItem(at: fileURL)
        needsSave = false
    }
}
