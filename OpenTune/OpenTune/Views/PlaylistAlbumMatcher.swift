import Foundation
import OpenShare
import OpenTuneCore
import SwiftUI

// TEMPORARY — Match Songs.
// Delete this whole file and the `MatchSongsButton` row in `LocalPlaylistView`
// when it is no longer needed.

/// A temporary row that reviews the playlist and swaps single releases for the
/// album release of the same recording, keeping each swapped song's slot.
struct MatchSongsButton: View {
    @EnvironmentObject private var library: Library
    let playlistId: String

    var body: some View {
        Button {
            let replaced = library.addAlbumSongToPlaylist(playlistId)
            if replaced > 0 { Haptics.notification(.success) }
        } label: {
            HStack(spacing: AppSpacing.xs) {
                Image(systemName: "wand.and.stars")
                    .foregroundStyle(AppTheme.textAccent)
                Text("Match Songs")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Match songs to album releases")
    }
}

// TEMPORARY — delete together with `MatchSongsButton`.
extension Library {
    /// Reviews every song in the playlist and replaces single releases with
    /// the album release of the same recording. The album track stays in the
    /// exact slot the single occupied.
    ///
    /// The SDK's album-release priority makes the final call for each slot, so
    /// a candidate only wins when the SDK groups it with the original single.
    /// - Returns: The number of slots that were replaced.
    @discardableResult
    func addAlbumSongToPlaylist(_ playlistId: String) -> Int {
        guard let playlist = playlist(playlistId), !playlist.songs.isEmpty else { return 0 }

        let albumPool = Dictionary(grouping: allLibrarySongs.filter(Self.isAlbumRelease)) {
            Self.coreTitle($0.title)
        }

        var songs = playlist.songs
        var replacedSlots = Set<Int>()
        var replacedAlbumIds = Set<String>()

        for index in songs.indices {
            let single = songs[index]
            guard !Self.isAlbumRelease(single) else { continue }

            let title = Self.coreTitle(single.title)
            let candidates = (albumPool[title] ?? []).filter { candidate in
                candidate.videoId != single.videoId && Self.matchesArtist(single, candidate)
            }
            guard !candidates.isEmpty else { continue }

            let tracks = [Self.shareTrack(single, position: 0)]
                + candidates.prefix(16).map { Self.shareTrack($0, position: 1) }
            let review = OpenSharePlaylist(
                id: playlist.id,
                title: playlist.name,
                description: playlist.description,
                source: OpenShareSource(provider: OpenShareProviderID("opentune"), playlistID: playlist.id),
                tracks: tracks
            )

            let preferred = review.preferringAlbumReleases()
            guard preferred.tracks.count == 1,
                  let picked = preferred.tracks.first,
                  let pickedID = picked.sourceID,
                  pickedID != single.videoId,
                  let replacement = candidates.first(where: { $0.videoId == pickedID }) else { continue }

            songs[index] = replacement
            replacedSlots.insert(index)
            replacedAlbumIds.insert(replacement.videoId)
        }

        guard !replacedSlots.isEmpty else { return 0 }

        // A replaced album track may already have been elsewhere in the
        // playlist. Keep the slot that took the single's place and drop the
        // other copy so the playlist stays free of the duplicate.
        var seenReplacements = Set<String>()
        var result: [Song] = []
        result.reserveCapacity(songs.count)
        for (index, song) in songs.enumerated() {
            if replacedSlots.contains(index) {
                if seenReplacements.insert(song.videoId).inserted {
                    result.append(song)
                }
            } else if !replacedAlbumIds.contains(song.videoId) {
                result.append(song)
            }
        }

        guard result != playlist.songs else { return 0 }
        setSongs(result, forPlaylist: playlistId)
        return replacedSlots.count
    }

    /// True when the song came from a full album release rather than a single.
    private static func isAlbumRelease(_ song: Song) -> Bool {
        guard let album = song.albumName?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty else {
            return false
        }
        guard song.trackNumber != nil || song.discNumber != nil else { return false }
        let normalizedAlbum = normalized(album)
        guard !normalizedAlbum.isEmpty, !normalizedAlbum.contains("single") else { return false }
        return coreTitle(album) != coreTitle(song.title)
    }

    private static func matchesArtist(_ lhs: Song, _ rhs: Song) -> Bool {
        let left = normalized(lhs.artist)
        let right = normalized(rhs.artist)
        guard !left.isEmpty, !right.isEmpty else { return true }
        return left.contains(right) || right.contains(left)
    }

    private static func coreTitle(_ title: String) -> String {
        let stripped = title.replacingOccurrences(
            of: "\\s*[\\(\\[].*?[\\)\\]]", with: "", options: .regularExpression
        )
        let base = stripped.components(separatedBy: " - ").first ?? stripped
        return normalized(base)
    }

    private static func normalized(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
        .filter { $0.isLetter || $0.isNumber }
    }

    private static func shareTrack(_ song: Song, position: Int) -> OpenShareTrack {
        var names: [String] = []
        var seen = Set<String>()
        for name in OpenShareTrackNormalizer.splitArtists(song.artist)
            + OpenShareTrackNormalizer.featuredArtists(in: song.title) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            names.append(trimmed)
        }

        let album = song.albumName.flatMap { name -> OpenShareAlbum? in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let identifiers = song.albumId.map {
                [OpenShareIdentifier(provider: OpenShareProviderID("opentune"), value: $0)]
            }
            return OpenShareAlbum(title: trimmed, identifiers: identifiers)
        }

        return OpenShareTrack(
            id: "\\(position)-\\(song.videoId)",
            title: song.title,
            artists: names.map { OpenShareArtist(name: $0) },
            album: album,
            durationMs: song.durationMs > 0 ? song.durationMs : nil,
            isrc: nil,
            sourceID: song.videoId,
            sourceURL: nil,
            releaseDate: song.releaseYear.map(String.init),
            isExplicit: song.isExplicit,
            discNumber: song.discNumber,
            trackNumber: song.trackNumber,
            artwork: song.thumbnailUrl.flatMap(URL.init(string:)).map { OpenShareArtwork(url: $0) },
            position: position
        )
    }
}
