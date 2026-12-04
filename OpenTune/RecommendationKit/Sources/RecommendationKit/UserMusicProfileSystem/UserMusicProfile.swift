import Foundation

/// The complete, evolving musical profile of one user. It is built only
/// from real listening interactions and catalog metadata; there are no
/// inferred moods, identities or personal characteristics.
///
/// `schemaVersion` grows additively only: every field decodes with a
/// default so an existing profile keeps loading after an update.
public struct UserMusicProfile: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var revision: Int
    public var updatedAt: Date
    public var tracks: AffinityTable
    public var artists: AffinityTable
    public var albums: AffinityTable
    public var genres: AffinityTable
    /// Contextual affinities keyed by "source|hourBand".
    public var contexts: AffinityTable
    /// Per-hour tables keyed "0"..."23".
    public var hours: [String: AffinityTable]
    /// Learned tolerance for unfamiliar music in [0, 1].
    public var discoveryTolerance: Double
    /// Learned familiarity preference in [0, 1].
    public var familiarity: Double
    public var playCounts: [String: Int]
    public var skipCounts: [String: Int]
    public var lastPlayed: [String: Date]
    public var lastRecommended: [String: Date]
    public var recentTrackIDs: [String]
    public var recentArtistKeys: [String]
    public var seededFromLibrary: Bool

    public init(now: Date = Date()) {
        schemaVersion = Self.currentSchemaVersion
        revision = 0
        updatedAt = now
        tracks = AffinityTable()
        artists = AffinityTable()
        albums = AffinityTable()
        genres = AffinityTable()
        contexts = AffinityTable(halfLife: 60 * 86_400)
        hours = [:]
        discoveryTolerance = 0.5
        familiarity = 0.5
        playCounts = [:]
        skipCounts = [:]
        lastPlayed = [:]
        lastRecommended = [:]
        recentTrackIDs = []
        recentArtistKeys = []
        seededFromLibrary = false
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? Self.currentSchemaVersion
        revision = max(0, try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        tracks = try container.decodeIfPresent(AffinityTable.self, forKey: .tracks) ?? AffinityTable()
        artists = try container.decodeIfPresent(AffinityTable.self, forKey: .artists) ?? AffinityTable()
        albums = try container.decodeIfPresent(AffinityTable.self, forKey: .albums) ?? AffinityTable()
        genres = try container.decodeIfPresent(AffinityTable.self, forKey: .genres) ?? AffinityTable()
        contexts = try container.decodeIfPresent(AffinityTable.self, forKey: .contexts)
            ?? AffinityTable(halfLife: 60 * 86_400)
        hours = try container.decodeIfPresent([String: AffinityTable].self, forKey: .hours) ?? [:]
        discoveryTolerance = try container.decodeIfPresent(Double.self, forKey: .discoveryTolerance) ?? 0.5
        familiarity = try container.decodeIfPresent(Double.self, forKey: .familiarity) ?? 0.5
        playCounts = try container.decodeIfPresent([String: Int].self, forKey: .playCounts) ?? [:]
        skipCounts = try container.decodeIfPresent([String: Int].self, forKey: .skipCounts) ?? [:]
        lastPlayed = try container.decodeIfPresent([String: Date].self, forKey: .lastPlayed) ?? [:]
        lastRecommended = try container.decodeIfPresent([String: Date].self, forKey: .lastRecommended) ?? [:]
        recentTrackIDs = try container.decodeIfPresent([String].self, forKey: .recentTrackIDs) ?? []
        recentArtistKeys = try container.decodeIfPresent([String].self, forKey: .recentArtistKeys) ?? []
        seededFromLibrary = try container.decodeIfPresent(Bool.self, forKey: .seededFromLibrary) ?? false
    }

    /// True while the profile has no meaningful learned evidence.
    public var isEmpty: Bool {
        tracks.count == 0 && artists.count == 0 && genres.count == 0
            && playCounts.isEmpty && tracks.entries.isEmpty
    }

    public func affinityTable(for scope: BehaviorScope) -> AffinityTable {
        switch scope {
        case .track: return tracks
        case .artist: return artists
        case .album: return albums
        case .genre: return genres
        }
    }

    /// Mutates the table for `scope` with the given closure.
    public mutating func modify(_ scope: BehaviorScope, _ body: (inout AffinityTable) -> Void) {
        switch scope {
        case .track: body(&tracks)
        case .artist: body(&artists)
        case .album: body(&albums)
        case .genre: body(&genres)
        }
    }

    public func keyForScope(_ scope: BehaviorScope, item: MusicItem) -> String {
        switch scope {
        case .track: return item.id
        case .artist: return item.artistKey
        case .album: return item.albumKey
        case .genre: return item.genreKey
        }
    }

    /// Records that a recommendation for `id` was displayed at `date`.
    public mutating func noteRecommended(_ id: String, at date: Date) {
        lastRecommended[id] = date
        if lastRecommended.count > 2_000 {
            lastRecommended = lastRecommended.filter { date.timeIntervalSince($0.value) < 30 * 86_400 }
        }
    }

    /// Keeps the "recently played" rings bounded and ordered newest
    /// first, used for repetition fatigue and session context.
    public mutating func notePlayed(_ item: MusicItem, at date: Date) {
        lastPlayed[item.id] = date
        playCounts[item.id, default: 0] += 1
        recentTrackIDs.removeAll { $0 == item.id }
        recentTrackIDs.insert(item.id, at: 0)
        if !item.artistKey.isEmpty {
            recentArtistKeys.removeAll { $0 == item.artistKey }
            recentArtistKeys.insert(item.artistKey, at: 0)
        }
        if recentTrackIDs.count > 200 { recentTrackIDs.removeSubrange(200...) }
        if recentArtistKeys.count > 60 { recentArtistKeys.removeSubrange(60...) }
        if lastPlayed.count > 5_000 {
            lastPlayed = lastPlayed.filter { date.timeIntervalSince($0.value) < 180 * 86_400 }
        }
        if playCounts.count > 20_000 {
            // Keep the most-played tracks; play counts are bounded like the
            // affinity tables so one profile cannot grow without limit.
            let kept = playCounts.sorted { $0.value > $1.value }.prefix(10_000)
            playCounts = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    public mutating func noteSkipped(_ item: MusicItem) {
        skipCounts[item.id, default: 0] += 1
        if skipCounts.count > 5_000 {
            // Drop one-off skips first, then keep the most-skipped tracks.
            // Never wipe the whole table: that erased the user's history.
            skipCounts = skipCounts.filter { $0.value > 1 }
            if skipCounts.count > 5_000 {
                let kept = skipCounts.sorted { $0.value > $1.value }.prefix(4_000)
                skipCounts = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
        }
    }

    /// Bumps the revision and timestamp after any change.
    public mutating func touch(at date: Date) {
        updatedAt = date
        revision += 1
    }
}
