import Foundation

public struct UserMusicProfile: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var revision: Int
    public var updatedAt: Date
    public var tracks: AffinityTable
    public var artists: AffinityTable
    public var albums: AffinityTable
    public var genres: AffinityTable
    public var contexts: AffinityTable
    public var hours: [String: AffinityTable]
    public var discoveryTolerance: Double
    public var familiarity: Double
    public var playCounts: [String: Int]
    public var skipCounts: [String: Int]
    /// Times a track was replayed shortly after finishing — a much stronger
    /// engagement signal than an ordinary play.
    public var replayCounts: [String: Int]
    /// Times the listener scrubbed backward to re-hear part of a track.
    public var relistenCounts: [String: Int]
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
        replayCounts = [:]
        relistenCounts = [:]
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
        replayCounts = try container.decodeIfPresent([String: Int].self, forKey: .replayCounts) ?? [:]
        relistenCounts = try container.decodeIfPresent([String: Int].self, forKey: .relistenCounts) ?? [:]
        lastPlayed = try container.decodeIfPresent([String: Date].self, forKey: .lastPlayed) ?? [:]
        lastRecommended = try container.decodeIfPresent([String: Date].self, forKey: .lastRecommended) ?? [:]
        recentTrackIDs = try container.decodeIfPresent([String].self, forKey: .recentTrackIDs) ?? []
        recentArtistKeys = try container.decodeIfPresent([String].self, forKey: .recentArtistKeys) ?? []
        seededFromLibrary = try container.decodeIfPresent(Bool.self, forKey: .seededFromLibrary) ?? false
    }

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

    public mutating func noteRecommended(_ id: String, at date: Date) {
        lastRecommended[id] = date
        if lastRecommended.count > 2_000 {
            lastRecommended = lastRecommended.filter { date.timeIntervalSince($0.value) < 30 * 86_400 }
        }
    }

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
            let kept = playCounts.sorted { $0.value > $1.value }.prefix(10_000)
            playCounts = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    public mutating func noteReplayed(_ item: MusicItem) {
        replayCounts[item.id, default: 0] += 1
        if replayCounts.count > 5_000 {
            let kept = replayCounts.sorted { $0.value > $1.value }.prefix(3_000)
            replayCounts = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    public mutating func noteRelistened(_ item: MusicItem, count: Int = 1) {
        relistenCounts[item.id, default: 0] += max(1, count)
        if relistenCounts.count > 5_000 {
            let kept = relistenCounts.sorted { $0.value > $1.value }.prefix(3_000)
            relistenCounts = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    public mutating func noteSkipped(_ item: MusicItem) {
        skipCounts[item.id, default: 0] += 1
        if skipCounts.count > 5_000 {
            skipCounts = skipCounts.filter { $0.value > 1 }
            if skipCounts.count > 5_000 {
                let kept = skipCounts.sorted { $0.value > $1.value }.prefix(4_000)
                skipCounts = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
        }
    }

    public mutating func touch(at date: Date) {
        updatedAt = date
        revision += 1
    }
}
