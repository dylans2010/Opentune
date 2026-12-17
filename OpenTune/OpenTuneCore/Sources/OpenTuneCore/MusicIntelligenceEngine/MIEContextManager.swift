import Foundation

/// Listening context assembled once per generation: what's playing, what was
/// heard recently, time-of-day, library composition and taste signals.
public struct MIEListeningContext: Sendable {
    public var recentVideoIds: [String]
    public var recentArtistNames: [String]
    public var topArtists: [String]
    public var topGenres: [String]
    public var librarySize: Int
    public var playedCount: Int
    public var currentHour: Int
    public var isLateNight: Bool
    public var memory: MusicMemorySnapshot

    public init(
        recentVideoIds: [String] = [],
        recentArtistNames: [String] = [],
        topArtists: [String] = [],
        topGenres: [String] = [],
        librarySize: Int = 0,
        playedCount: Int = 0,
        currentHour: Int = 12,
        isLateNight: Bool = false,
        memory: MusicMemorySnapshot = .empty
    ) {
        self.recentVideoIds = recentVideoIds
        self.recentArtistNames = recentArtistNames
        self.topArtists = topArtists
        self.topGenres = topGenres
        self.librarySize = librarySize
        self.playedCount = playedCount
        self.currentHour = currentHour
        self.isLateNight = isLateNight
        self.memory = memory
    }
}

/// Builds the listening context from the store and Music Memory.
public enum MIEContextManager {
    public static func context(
        store: LibraryStore,
        memory: MusicMemorySnapshot,
        now: Date,
        recentLimit: Int = 40
    ) -> MIEListeningContext {
        let profile = RecommendationEngine.mergedTasteProfile(from: store, memory: memory, now: now)
        let recent = store.recentSongs(limit: recentLimit)
        let recentArtists = recent.map { MusicMemorySnapshot.primaryArtist($0.artist) }
        let hour = Calendar.current.component(.hour, from: now)
        return MIEListeningContext(
            recentVideoIds: recent.map(\.videoId),
            recentArtistNames: Array(NSOrderedSet(array: recentArtists).array.compactMap { $0 as? String }.prefix(12)),
            topArtists: profile.topArtists.prefix(8).map(\.artist),
            topGenres: profile.topGenres.prefix(8).map(\.genre),
            librarySize: store.allLibrarySongs().count,
            playedCount: store.history.count,
            currentHour: hour,
            isLateNight: hour >= 21 || hour < 5,
            memory: memory
        )
    }

    /// Known artist names for the parser and resolver: library artists,
    /// credited artists, top memory artists and recent artists.
    public static func knownArtistNames(store: LibraryStore, memory: MusicMemorySnapshot) -> [String] {
        var names: [String] = []
        var seen = Set<String>()
        func add(_ name: String) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = MIENameMatcher.normalize(trimmed)
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            names.append(trimmed)
        }
        for song in store.allLibrarySongs() {
            add(song.artist)
            for credit in song.creditedArtists.prefix(3) { add(credit.name) }
        }
        for artist in memory.rankedArtists(limit: 40) { add(artist.name) }
        for record in store.history.prefix(60) { add(record.song.artist) }
        return names
    }
}
