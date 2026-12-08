import Foundation
import OpenTuneCore

struct PredictiveHomeSuggestion: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case song
        case album
        case artist
        case playlist
        case mix
        case rediscover
        case dj
    }

    var id: String
    var kind: Kind
    var title: String
    var subtitle: String
    var reason: String
    var thumbnailUrl: String? = nil
    var videoId: String? = nil
    var browseId: String? = nil
    var playlistId: String? = nil
    var mixId: String? = nil
    var rediscoverKind: RediscoverCollectionKind? = nil
    var songs: [Song] = []
    var score: Double = 0
}

struct FrequentHomeItem: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case song
        case album
        case artist
        case playlist
        case mix
    }

    var id: String
    var kind: Kind
    var title: String
    var subtitle: String
    var thumbnailUrl: String? = nil
    var videoId: String? = nil
    var browseId: String? = nil
    var playlistId: String? = nil
    var mixId: String? = nil
    var songs: [Song] = []
    var score: Double = 0

    var artistKey: String {
        if let firstSong = songs.first {
            return MusicMemorySnapshot.artistKey(for: firstSong)
        }
        let raw = kind == .artist ? title : subtitle
        return MusicMemorySnapshot.key(MusicMemorySnapshot.primaryArtist(raw))
    }
}

struct PredictiveHomePayload: Codable, Sendable {
    var suggestions: [PredictiveHomeSuggestion]
    var frequent: [FrequentHomeItem]
    var generatedAt: Date
    var historyCount: Int
}

struct PredictiveHomeInputs: Sendable {
    var now: Date
    var snapshot: MusicMemorySnapshot
    var recent: [Song]
    var history: [PlayRecord]
    var liked: [Song]
    var allLibrarySongs: [Song]
    var playlists: [LocalPlaylist]
    var saved: [SavedCollection]
    var savedArtists: [SavedArtist]
    var intelligentMixes: [IntelligentMix]
    var rediscoverCollections: [RediscoverCollection]
    var djActive: Bool
    var djCurrent: Song?
    var djUpcoming: [Song]
    var addedDates: [String: Date]
    var playCounts: [String: Int]
    var lastPlayedDates: [String: Date]
}

enum PredictiveHomeEngine {
    static let maxSuggestions = 10
    static let maxFrequentItems = 8
    static let refreshInterval: TimeInterval = 900

    static func rank(_ inputs: PredictiveHomeInputs) -> PredictiveHomePayload {
        let suggestions: [PredictiveHomeSuggestion]
        if inputs.snapshot.isEmpty && inputs.history.isEmpty {
            suggestions = coldStartSuggestions(inputs)
        } else {
            suggestions = rankedSuggestions(inputs)
        }
        return PredictiveHomePayload(
            suggestions: suggestions,
            frequent: rankFrequent(inputs),
            generatedAt: inputs.now,
            historyCount: inputs.history.count
        )
    }

    private static func rankedSuggestions(_ inputs: PredictiveHomeInputs) -> [PredictiveHomeSuggestion] {
        let now = inputs.now
        let snapshot = inputs.snapshot
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        let isLateNight = hour >= 22 || hour < 5
        let hourShare: Double = {
            guard snapshot.totalPlays > 0, snapshot.hourlyPlays.indices.contains(hour) else { return 0 }
            return Double(snapshot.hourlyPlays[hour]) / Double(snapshot.totalPlays)
        }()

        let unfinishedCutoff = now.addingTimeInterval(-48 * 3_600)
        var unfinishedIds = Set<String>()
        for record in inputs.history where record.playedAt >= unfinishedCutoff {
            if record.completed == false, (record.durationListenedMs ?? 0) >= 30_000 {
                unfinishedIds.insert(record.song.videoId)
            }
        }

        var songsById: [String: Song] = [:]
        for song in inputs.allLibrarySongs where songsById[song.videoId] == nil { songsById[song.videoId] = song }
        for record in inputs.history where songsById[record.song.videoId] == nil { songsById[record.song.videoId] = record.song }
        for song in inputs.recent where songsById[song.videoId] == nil { songsById[song.videoId] = song }
        for song in inputs.liked where songsById[song.videoId] == nil { songsById[song.videoId] = song }
        for (id, track) in snapshot.tracks { songsById[id] = track.song }

        let recentIds = Set(inputs.recent.map(\.videoId))
        var scored: [(song: Song, score: Double)] = []
        scored.reserveCapacity(songsById.count)
        for song in songsById.values where !song.videoId.isEmpty {
            scored.append((
                song,
                trackScore(
                    song, snapshot: snapshot, now: now, unfinishedIds: unfinishedIds,
                    recentIds: recentIds, isLateNight: isLateNight, hourShare: hourShare
                )
            ))
        }
        scored.sort { $0.score == $1.score ? $0.song.videoId < $1.song.videoId : $0.score > $1.score }
        let scoreById: [String: Double] = Dictionary(uniqueKeysWithValues: scored.map { ($0.song.videoId, $0.score) })

        var usedArtistCounts: [String: Int] = [:]
        var suggestions: [PredictiveHomeSuggestion] = []

        var songCards = 0
        for entry in scored where songCards < 2 {
            let key = MusicMemorySnapshot.artistKey(for: entry.song)
            guard (usedArtistCounts[key] ?? 0) < 2 else { continue }
            usedArtistCounts[key, default: 0] += 1
            songCards += 1
            let memory = snapshot.tracks[entry.song.videoId]
            suggestions.append(PredictiveHomeSuggestion(
                id: "song:\(entry.song.videoId)",
                kind: .song,
                title: entry.song.title,
                subtitle: entry.song.artist,
                reason: songReason(entry.song, memory: memory, unfinished: unfinishedIds.contains(entry.song.videoId), isLateNight: isLateNight, now: now),
                thumbnailUrl: entry.song.thumbnailUrl,
                videoId: entry.song.videoId,
                songs: [entry.song],
                score: entry.score
            ))
        }

        var albumGroups: [String: [Song]] = [:]
        for song in inputs.recent + inputs.history.map(\.song) {
            guard let key = RecentlyPlayedEntry.albumKey(for: song) else { continue }
            albumGroups[key, default: []].append(song)
        }
        var albumCandidates: [(id: String, songs: [Song], score: Double)] = []
        for (_, songs) in albumGroups {
            let unique = dedupeSongs(songs)
            guard let first = unique.first, unique.count >= 2 || first.albumId != nil else { continue }
            let best = unique.compactMap { scoreById[$0.videoId] }.max() ?? 0
            albumCandidates.append(("album:\(first.videoId)", unique, best))
        }
        albumCandidates.sort { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }
        var albumCards = 0
        for candidate in albumCandidates where albumCards < 2 {
            guard let first = candidate.songs.first else { continue }
            let artistKey = MusicMemorySnapshot.artistKey(for: first)
            guard (usedArtistCounts[artistKey] ?? 0) < 2 else { continue }
            usedArtistCounts[artistKey, default: 0] += 1
            albumCards += 1
            let title = candidate.songs.compactMap(\.albumName).first { !$0.isEmpty } ?? first.title
            suggestions.append(PredictiveHomeSuggestion(
                id: candidate.id,
                kind: .album,
                title: title,
                subtitle: first.artist,
                reason: "An album you keep returning to",
                thumbnailUrl: candidate.songs.compactMap(\.thumbnailUrl).first,
                browseId: first.albumId,
                songs: candidate.songs,
                score: candidate.score
            ))
        }

        let browseIds = artistBrowseIds(inputs)
        var artistCards = 0
        for ranked in snapshot.rankedArtists(limit: 6) where artistCards < 2 {
            guard let browseId = browseIds[ranked.key], !browseId.isEmpty else { continue }
            let topTracks = snapshot.tracks.values
                .filter { MusicMemorySnapshot.artistKey(for: $0.song) == ranked.key }
                .sorted { $0.plays == $1.plays ? $0.song.videoId < $1.song.videoId : $0.plays > $1.plays }
                .prefix(8)
                .map(\.song)
            guard !topTracks.isEmpty else { continue }
            artistCards += 1
            suggestions.append(PredictiveHomeSuggestion(
                id: "artist:\(ranked.key)",
                kind: .artist,
                title: ranked.name,
                subtitle: "Artist",
                reason: "One of your most-played artists",
                thumbnailUrl: topTracks.first?.thumbnailUrl,
                browseId: browseId,
                songs: Array(topTracks),
                score: ranked.affinity
            ))
        }

        let recentCutoff = now.addingTimeInterval(-30 * 86_400)
        var playlistCandidates: [(playlist: LocalPlaylist, score: Double)] = []
        for playlist in inputs.playlists where !playlist.songs.isEmpty {
            let memberScores = playlist.songs.compactMap { scoreById[$0.videoId] }
            guard !memberScores.isEmpty else { continue }
            let recentlyPlayed = playlist.songs.contains { song in
                guard let last = inputs.lastPlayedDates[song.videoId] else { return false }
                return last >= recentCutoff
            }
            guard recentlyPlayed else { continue }
            let top = memberScores.sorted(by: >).prefix(3)
            playlistCandidates.append((playlist, top.reduce(0, +) / Double(top.count)))
        }
        playlistCandidates.sort { $0.score == $1.score ? $0.playlist.id < $1.playlist.id : $0.score > $1.score }
        if let best = playlistCandidates.first {
            suggestions.append(PredictiveHomeSuggestion(
                id: "playlist:\(best.playlist.id)",
                kind: .playlist,
                title: best.playlist.name,
                subtitle: songCount(best.playlist.songs.count),
                reason: "Your playlist, played often lately",
                thumbnailUrl: best.playlist.covers.first,
                playlistId: best.playlist.id,
                songs: best.playlist.songs,
                score: best.score
            ))
        }

        var mixCandidates: [(mix: IntelligentMix, score: Double)] = []
        for mix in inputs.intelligentMixes where !mix.songs.isEmpty {
            var score = 0.3
            if !mix.seedArtists.isEmpty {
                let affinities = mix.seedArtists.map { snapshot.artistAffinity[MusicMemorySnapshot.key($0)] ?? 0 }
                score += 0.5 * (affinities.reduce(0, +) / Double(affinities.count))
            }
            if isLateNight && (mix.type == .lateNightMix || mix.type == .activityMix) { score += 0.15 }
            mixCandidates.append((mix, score))
        }
        mixCandidates.sort { $0.score == $1.score ? $0.mix.id < $1.mix.id : $0.score > $1.score }
        for candidate in mixCandidates.prefix(2) {
            suggestions.append(PredictiveHomeSuggestion(
                id: "mix:\(candidate.mix.id)",
                kind: .mix,
                title: candidate.mix.title,
                subtitle: candidate.mix.subtitle,
                reason: "A fresh mix from your listening",
                thumbnailUrl: candidate.mix.songs.first?.thumbnailUrl,
                mixId: candidate.mix.id,
                songs: candidate.mix.songs,
                score: candidate.score
            ))
        }

        if let collection = inputs.rediscoverCollections.first(where: { !$0.songs.isEmpty }) {
            suggestions.append(PredictiveHomeSuggestion(
                id: "rediscover:\(collection.kind.rawValue)",
                kind: .rediscover,
                title: collection.title,
                subtitle: songCount(collection.songs.count),
                reason: collection.subtitle.isEmpty ? "Worth another listen" : collection.subtitle,
                thumbnailUrl: collection.songs.first?.thumbnailUrl,
                rediscoverKind: collection.kind,
                songs: collection.songs,
                score: 0.55
            ))
        }

        if inputs.djActive {
            var djSongs: [Song] = []
            if let current = inputs.djCurrent { djSongs.append(current) }
            djSongs.append(contentsOf: inputs.djUpcoming)
            suggestions.append(PredictiveHomeSuggestion(
                id: "dj:live",
                kind: .dj,
                title: "DJ",
                subtitle: djSongs.first.map { "\($0.title) · \($0.artist)" } ?? "Your live DJ session",
                reason: "Playing now",
                thumbnailUrl: djSongs.first?.thumbnailUrl,
                songs: djSongs,
                score: 0.95
            ))
        }

        suggestions.sort { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }
        return Array(suggestions.prefix(maxSuggestions))
    }

    private static func trackScore(
        _ song: Song, snapshot: MusicMemorySnapshot, now: Date,
        unfinishedIds: Set<String>, recentIds: Set<String>, isLateNight: Bool, hourShare: Double
    ) -> Double {
        let preference = snapshot.preference(for: song, now: now)
        guard let memory = snapshot.tracks[song.videoId] else {
            return recentIds.contains(song.videoId) ? 0.35 : 0
        }
        let age = max(0, now.timeIntervalSince(memory.lastPlayedAt))
        let recency = pow(0.5, age / (30 * 86_400))
        let frequency = min(1, log(1 + Double(memory.plays) + 2 * Double(memory.completions)) / log(21))
        var score = 0.40 * preference + 0.25 * recency + 0.20 * frequency
        score -= 0.30 * memory.skipRate
        if memory.isLiked { score += 0.08 }
        if unfinishedIds.contains(song.videoId) { score += 0.15 }
        if let rediscovered = memory.rediscoveredAt, now.timeIntervalSince(rediscovered) < 30 * 86_400 { score += 0.10 }
        if isLateNight, memory.lateNightPlays > 0 { score += 0.08 }
        if hourShare > 0.08 { score += 0.05 }
        return max(0, score)
    }

    private static func songReason(_ song: Song, memory: TrackMemory?, unfinished: Bool, isLateNight: Bool, now: Date) -> String {
        if unfinished { return "Pick up where you left off" }
        guard let memory else { return "Played recently" }
        if let rediscovered = memory.rediscoveredAt, now.timeIntervalSince(rediscovered) < 30 * 86_400 {
            return "Back after a break — you replayed it"
        }
        if isLateNight, memory.lateNightPlays > 0 { return "A late-night regular" }
        if memory.isLiked { return "A favorite you keep coming back to" }
        if memory.plays >= 10 { return "Played \(memory.plays) times" }
        if memory.completions >= 3 { return "You usually finish this one" }
        return "On repeat lately"
    }

    private static func coldStartSuggestions(_ inputs: PredictiveHomeInputs) -> [PredictiveHomeSuggestion] {
        var suggestions: [PredictiveHomeSuggestion] = []
        var seen = Set<String>()

        let added = inputs.allLibrarySongs
            .compactMap { song -> (song: Song, date: Date)? in
                guard let date = inputs.addedDates[song.videoId] else { return nil }
                return (song, date)
            }
            .sorted { $0.date == $1.date ? $0.song.videoId < $1.song.videoId : $0.date > $1.date }
            .prefix(4)
        for entry in added {
            seen.insert(entry.song.videoId)
            suggestions.append(PredictiveHomeSuggestion(
                id: "song:\(entry.song.videoId)",
                kind: .song,
                title: entry.song.title,
                subtitle: entry.song.artist,
                reason: "Recently added to your library",
                thumbnailUrl: entry.song.thumbnailUrl,
                videoId: entry.song.videoId,
                songs: [entry.song],
                score: 0.6
            ))
        }

        for song in inputs.liked where !seen.contains(song.videoId) {
            guard suggestions.count < 6 else { break }
            seen.insert(song.videoId)
            suggestions.append(PredictiveHomeSuggestion(
                id: "song:\(song.videoId)",
                kind: .song,
                title: song.title,
                subtitle: song.artist,
                reason: "In your Liked Songs",
                thumbnailUrl: song.thumbnailUrl,
                videoId: song.videoId,
                songs: [song],
                score: 0.55
            ))
        }

        for saved in inputs.saved.prefix(2) {
            suggestions.append(PredictiveHomeSuggestion(
                id: "saved:\(saved.browseId)",
                kind: .album,
                title: saved.title,
                subtitle: saved.subtitle,
                reason: "Saved to your library",
                thumbnailUrl: saved.thumbnailUrl,
                browseId: saved.browseId,
                score: 0.5
            ))
        }

        for artist in inputs.savedArtists.prefix(2) {
            suggestions.append(PredictiveHomeSuggestion(
                id: "artist:\(artist.browseId)",
                kind: .artist,
                title: artist.name,
                subtitle: "Artist",
                reason: "An artist you saved",
                thumbnailUrl: artist.thumbnailUrl,
                browseId: artist.browseId,
                score: 0.5
            ))
        }

        for mix in inputs.intelligentMixes.filter({ !$0.songs.isEmpty }).prefix(2) {
            suggestions.append(PredictiveHomeSuggestion(
                id: "mix:\(mix.id)",
                kind: .mix,
                title: mix.title,
                subtitle: mix.subtitle,
                reason: "A fresh mix from your listening",
                thumbnailUrl: mix.songs.first?.thumbnailUrl,
                mixId: mix.id,
                songs: mix.songs,
                score: 0.45
            ))
        }

        return Array(suggestions.prefix(maxSuggestions))
    }

    private static func rankFrequent(_ inputs: PredictiveHomeInputs) -> [FrequentHomeItem] {
        let now = inputs.now
        var items: [FrequentHomeItem] = []

        func decayedScore(plays: Int, lastPlayed: Date?) -> Double {
            let recency: Double
            if let lastPlayed {
                recency = pow(0.5, max(0, now.timeIntervalSince(lastPlayed)) / (45 * 86_400))
            } else {
                recency = 0
            }
            return log(1 + Double(plays)) * (0.35 + 0.65 * recency)
        }

        var albumGroups: [String: [Song]] = [:]
        for record in inputs.history {
            guard let key = RecentlyPlayedEntry.albumKey(for: record.song) else { continue }
            albumGroups[key, default: []].append(record.song)
        }
        for (key, songs) in albumGroups {
            let unique = dedupeSongs(songs)
            let total = unique.reduce(0) { $0 + (inputs.playCounts[$1.videoId] ?? 0) }
            guard total >= 3, let first = unique.first else { continue }
            let latest = unique.compactMap { inputs.lastPlayedDates[$0.videoId] }.max()
            let title = unique.compactMap(\.albumName).first { !$0.isEmpty } ?? first.title
            items.append(FrequentHomeItem(
                id: "album:\(key)",
                kind: .album,
                title: title,
                subtitle: first.artist,
                thumbnailUrl: unique.compactMap(\.thumbnailUrl).first,
                browseId: first.albumId,
                songs: unique,
                score: decayedScore(plays: total, lastPlayed: latest)
            ))
        }

        let browseIds = artistBrowseIds(inputs)
        var artistPlays: [String: Int] = [:]
        var artistLatest: [String: Date] = [:]
        var artistSongs: [String: [Song]] = [:]
        for record in inputs.history {
            let key = MusicMemorySnapshot.artistKey(for: record.song)
            artistPlays[key, default: 0] += 1
            if let last = inputs.lastPlayedDates[record.song.videoId] {
                artistLatest[key] = max(artistLatest[key] ?? .distantPast, last)
            }
            var songs = artistSongs[key] ?? []
            if songs.count < 8, !songs.contains(where: { $0.videoId == record.song.videoId }) {
                songs.append(record.song)
                artistSongs[key] = songs
            }
        }
        for (key, total) in artistPlays where total >= 3 {
            guard let browseId = browseIds[key], !browseId.isEmpty,
                  let songs = artistSongs[key], let firstSong = songs.first else { continue }
            items.append(FrequentHomeItem(
                id: "artist:\(key)",
                kind: .artist,
                title: MusicMemorySnapshot.primaryArtist(firstSong.artist),
                subtitle: "Artist",
                thumbnailUrl: songs.first?.thumbnailUrl,
                browseId: browseId,
                songs: songs,
                score: decayedScore(plays: total, lastPlayed: artistLatest[key])
            ))
        }

        let sorted = items.sorted { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }
        let balancedCap = maxFrequentItems / 2
        var kindCounts: [FrequentHomeItem.Kind: Int] = [:]
        var seenArtists = Set<String>()
        var seenIds = Set<String>()
        var capped: [FrequentHomeItem] = []

        for item in sorted {
            guard (kindCounts[item.kind] ?? 0) < balancedCap else { continue }
            let artistKey = item.artistKey
            if !artistKey.isEmpty {
                guard seenArtists.insert(artistKey).inserted else { continue }
            }
            kindCounts[item.kind, default: 0] += 1
            seenIds.insert(item.id)
            capped.append(item)
            if capped.count == maxFrequentItems { break }
        }

        if capped.count < maxFrequentItems {
            for item in sorted where !seenIds.contains(item.id) {
                let artistKey = item.artistKey
                if !artistKey.isEmpty {
                    guard seenArtists.insert(artistKey).inserted else { continue }
                }
                seenIds.insert(item.id)
                capped.append(item)
                if capped.count == maxFrequentItems { break }
            }
            capped.sort { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }
        }

        return capped
    }

    private static func dedupeSongs(_ songs: [Song]) -> [Song] {
        var seen = Set<String>()
        var out: [Song] = []
        for song in songs where seen.insert(song.videoId).inserted { out.append(song) }
        return out
    }

    private static func artistBrowseIds(_ inputs: PredictiveHomeInputs) -> [String: String] {
        var map: [String: String] = [:]
        for artist in inputs.savedArtists where !artist.browseId.isEmpty {
            map[MusicMemorySnapshot.key(artist.name)] = artist.browseId
        }
        for song in inputs.allLibrarySongs + inputs.recent + inputs.history.map(\.song) {
            guard let artistId = song.artistId, !artistId.isEmpty else { continue }
            let key = MusicMemorySnapshot.artistKey(for: song)
            if map[key] == nil { map[key] = artistId }
        }
        return map
    }
}

enum PredictiveHomeCache {
    static let key = "predictive-home"

    static func load() async -> PredictiveHomePayload? {
        await DiscoveryCache.shared.storage.load(PredictiveHomePayload.self, forKey: key, allowStale: true)?.value
    }

    static func save(_ payload: PredictiveHomePayload) async {
        await DiscoveryCache.shared.storage.store(payload, forKey: key)
    }
}
