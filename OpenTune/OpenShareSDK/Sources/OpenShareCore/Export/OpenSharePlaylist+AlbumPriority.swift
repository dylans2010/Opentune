import Foundation

public extension OpenSharePlaylist {
    /// Returns the playlist with single releases collapsed into the album
    /// release of the same recording.
    ///
    /// When a song appears both as a standalone single and as a track on an
    /// album, the album version is the most complete release, so it is the one
    /// that gets exported and transferred. The album track keeps the slot of
    /// the first occurrence, so playlist order is otherwise unchanged.
    ///
    /// Repeats of the same recording are only collapsed when an album release
    /// exists; two entries with no album stay untouched.
    func preferringAlbumReleases() -> OpenSharePlaylist {
        guard tracks.count > 1 else { return self }

        var groups: [String: [Int]] = [:]
        var order: [String] = []
        for (index, track) in tracks.enumerated() {
            let key = Self.recordingKey(track)
            if groups[key] == nil {
                groups[key] = []
                order.append(key)
            }
            groups[key]?.append(index)
        }

        var preferred: [String: Int] = [:]
        for key in order {
            guard let indices = groups[key] else { continue }
            let albumTracks = indices.filter { Self.albumRank(tracks[$0]) >= 2 }
            guard !albumTracks.isEmpty else { continue }
            let best = albumTracks.max { lhs, rhs in
                let left = Self.albumRank(tracks[lhs])
                let right = Self.albumRank(tracks[rhs])
                return left == right ? lhs > rhs : left < right
            }
            if let best { preferred[key] = best }
        }

        guard !preferred.isEmpty else { return self }

        var kept: [OpenShareTrack] = []
        var emitted = Set<String>()
        for (index, track) in tracks.enumerated() {
            let key = Self.recordingKey(track)
            if let chosen = preferred[key] {
                guard !emitted.contains(key) else { continue }
                emitted.insert(key)
                kept.append(tracks[chosen])
            } else {
                _ = index
                kept.append(track)
            }
        }

        guard kept.count != tracks.count else { return self }
        var result = self
        result.tracks = kept
        return result
    }

    private static func recordingKey(_ track: OpenShareTrack) -> String {
        let title = OpenShareTrackNormalizer.normalizedTitle(track.title)
        let artist = track.artists.first.map { OpenShareTrackNormalizer.normalizedArtist($0.name) } ?? ""
        return title + "|" + artist
    }

    /// 0 = no album, 2 = album release, 3 = album release with track/disc
    /// numbering. Higher is more complete.
    private static func albumRank(_ track: OpenShareTrack) -> Int {
        guard let album = track.album, !album.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return 0
        }
        return track.trackNumber != nil || track.discNumber != nil ? 3 : 2
    }
}
