import Foundation

/// Greedy diversity-aware scheduling. The pool is already ranked; this pass
/// picks from a small lookahead window and penalizes repeating an artist, an
/// album or a genre too soon. Every candidate is still emitted exactly once, so
/// diversity changes the order, never the contents of the shuffle.
public enum SmartShuffleDiversityScheduler {
    public static func schedule(
        _ ranked: [SmartShuffleRankedCandidate],
        request: SmartShuffleRequest,
        preferences: SmartShufflePreferences
    ) -> [SmartShuffleRankedCandidate] {
        guard ranked.count > 2 else { return ranked }
        var pool = ranked
        var result: [SmartShuffleRankedCandidate] = []
        result.reserveCapacity(ranked.count)

        var lastArtist = request.current.map { MusicMemorySnapshot.artistKey(for: $0) }
        var recentArtists: [String] = lastArtist.map { [$0] } ?? []
        var lastAlbum = request.current?.albumName.map(MusicMemorySnapshot.key)
        var recentAlbums: [String] = lastAlbum.map { [$0] } ?? []
        var lastGenre = request.current?.genre.map(MusicMemorySnapshot.key)
        var recentGenres: [String] = lastGenre.map { [$0] } ?? []
        var artistRun = lastArtist == nil ? 0 : 1
        var genreRun = lastGenre == nil ? 0 : 1
        var lastSpecialOrigin: SmartShuffleOrigin?
        var recentSpecialOrigins: [SmartShuffleOrigin] = []

        let artistLimit = max(1, preferences.artistDiversity)
        let genreLimit = max(1, preferences.genreDiversity)
        let lookahead = min(SmartShuffleConfiguration.diversityLookahead, pool.count)

        while !pool.isEmpty {
            let window = min(lookahead, pool.count)
            var choice = 0
            var bestAdjusted = -Double.infinity
            for offset in 0..<window {
                let candidate = pool[offset].candidate
                let artist = MusicMemorySnapshot.artistKey(for: candidate.song)
                let album = candidate.song.albumName.map(MusicMemorySnapshot.key)
                let genre = candidate.song.genre.map(MusicMemorySnapshot.key)

                var penalty = 0.0
                if artist == lastArtist {
                    penalty += artistRun >= artistLimit ? 1.2 : 0.35
                } else if recentArtists.suffix(artistLimit).contains(artist) {
                    penalty += 0.18
                }
                if let album, album == lastAlbum {
                    penalty += 0.3
                } else if let album, recentAlbums.suffix(2).contains(album) {
                    penalty += 0.1
                }
                if let genre, genre == lastGenre {
                    penalty += genreRun >= genreLimit ? 0.55 : 0.15
                } else if let genre, recentGenres.suffix(3).contains(genre) {
                    penalty += 0.1
                }
                if candidate.origin == .recommendation || candidate.origin == .rediscovery {
                    if lastSpecialOrigin == candidate.origin {
                        penalty += 0.35
                    } else if recentSpecialOrigins.contains(candidate.origin) {
                        penalty += 0.12
                    }
                }

                let adjusted = pool[offset].score.total - penalty
                if adjusted > bestAdjusted {
                    bestAdjusted = adjusted
                    choice = offset
                }
            }

            let picked = pool.remove(at: choice)
            result.append(picked)
            let song = picked.candidate.song
            if picked.candidate.origin == .recommendation || picked.candidate.origin == .rediscovery {
                lastSpecialOrigin = picked.candidate.origin
                recentSpecialOrigins.append(picked.candidate.origin)
                if recentSpecialOrigins.count > 3 { recentSpecialOrigins.removeFirst() }
            } else {
                lastSpecialOrigin = nil
            }
            let artist = MusicMemorySnapshot.artistKey(for: song)
            artistRun = artist == lastArtist ? artistRun + 1 : 1
            lastArtist = artist
            recentArtists.append(artist)
            if recentArtists.count > 8 { recentArtists.removeFirst() }

            let album = song.albumName.map(MusicMemorySnapshot.key)
            lastAlbum = album
            if let album {
                recentAlbums.append(album)
                if recentAlbums.count > 4 { recentAlbums.removeFirst() }
            }

            let genre = song.genre.map(MusicMemorySnapshot.key)
            genreRun = genre != nil && genre == lastGenre ? genreRun + 1 : (genre == nil ? 0 : 1)
            lastGenre = genre
            if let genre {
                recentGenres.append(genre)
                if recentGenres.count > 6 { recentGenres.removeFirst() }
            }
        }
        return result
    }
}
