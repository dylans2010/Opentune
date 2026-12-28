import Foundation
import OpenTuneCore

/// Builds the watch synchronization manifest from the real Listenify library.
///
/// Rules this type enforces:
/// - Metadata, artwork identifiers and available lyrics are always eligible.
/// - Audio is `.offline` only for files the user owns locally (imported files
///   and Listenify downloads of local files). Everything resolved from a
///   streaming provider is `.requiresCompanion`: the app must not copy provider
///   audio, and no DRM is bypassed anywhere.
/// - Sizes come from real files where they exist and are estimates otherwise.
@MainActor
struct LCWMusicSyncCoordinator {
    struct Input {
        var songs: [Song]
        var playlists: [LocalPlaylist]
        var likedIDs: Set<String>
        var downloads: [DownloadedSong]
        var localFileURL: (Song) -> URL?
        var lyricsAvailable: (Song) -> Bool
        var revision: Int64
    }

    struct Plan {
        var manifest: LCWSyncManifest
        var offlineBytes: Int64
        var metadataCount: Int
        var artworkCount: Int
        var lyricsCount: Int
        var requiresCompanionCount: Int
        var notEligibleCount: Int

        var totalEntries: Int { manifest.entries.count }
    }

    static func plan(
        input: Input,
        selectedTrackIDs: Set<String>,
        selectedPlaylistIDs: Set<String>
    ) -> Plan {
        var entries: [LCWManifestEntry] = []
        var offlineBytes: Int64 = 0
        var metadataCount = 0
        var artworkCount = 0
        var lyricsCount = 0
        var requiresCompanion = 0

        let downloadsByID = Dictionary(uniqueKeysWithValues: input.downloads.map { ($0.song.videoId, $0) })
        let selectedPlaylists = input.playlists.filter { selectedPlaylistIDs.contains($0.id) }
        var songIDs = selectedTrackIDs
        for playlist in selectedPlaylists {
            songIDs.formUnion(playlist.songs.map(\.videoId))
        }
        // Favorites are always part of a selection; the songs themselves decide
        // whether their audio may travel.
        songIDs.formUnion(input.likedIDs)

        var seen = Set<String>()
        for song in input.songs where songIDs.contains(song.videoId) {
            guard seen.insert(song.videoId).inserted else { continue }

            entries.append(LCWManifestEntry(
                contentID: song.videoId,
                providerID: song.isLocalTrack ? "local" : "provider",
                kind: .metadata,
                contentRevision: "\(input.revision)-metadata",
                expectedByteSize: 900,
                eligibility: .metadataOnly,
                priority: input.likedIDs.contains(song.videoId)
                    ? LCWTransferPriority.favoritesMetadata
                    : LCWTransferPriority.libraryMetadata,
                trackID: song.videoId
            ))
            metadataCount += 1

            if let artwork = song.thumbnailUrl, !artwork.isEmpty {
                entries.append(LCWManifestEntry(
                    contentID: "artwork:\(song.videoId)",
                    providerID: "artwork",
                    kind: .artwork,
                    contentRevision: artwork,
                    expectedByteSize: 45_000,
                    eligibility: .metadataOnly,
                    dependencies: [song.videoId],
                    priority: input.likedIDs.contains(song.videoId)
                        ? LCWTransferPriority.currentArtwork
                        : LCWTransferPriority.remainingArtwork,
                    trackID: song.videoId
                ))
                artworkCount += 1
            }

            if input.lyricsAvailable(song) {
                entries.append(LCWManifestEntry(
                    contentID: "lyrics:\(song.videoId)",
                    providerID: "lyrics",
                    kind: .lyrics,
                    contentRevision: "\(input.revision)-lyrics",
                    expectedByteSize: 6_000,
                    eligibility: .metadataOnly,
                    dependencies: [song.videoId],
                    priority: LCWTransferPriority.lyricsAndRecommendations,
                    trackID: song.videoId
                ))
                lyricsCount += 1
            }

            let localURL = input.localFileURL(song)
            let downloaded = downloadsByID[song.videoId]
            let byteSize = localFileURLSize(localURL) ?? downloaded?.bytes ?? 0
            if song.isLocalTrack || downloaded != nil, localURL != nil, byteSize > 0 {
                entries.append(LCWManifestEntry(
                    contentID: "audio:\(song.videoId)",
                    providerID: song.isLocalTrack ? "local" : "download",
                    kind: .audio,
                    contentRevision: "\(input.revision)-audio",
                    expectedByteSize: byteSize,
                    eligibility: .offline,
                    dependencies: [song.videoId],
                    priority: input.likedIDs.contains(song.videoId)
                        ? LCWTransferPriority.selectedAudio
                        : LCWTransferPriority.selectedAudio + 1,
                    trackID: song.videoId
                ))
                offlineBytes += byteSize
            } else {
                // Provider audio: metadata only, playback needs the iPhone.
                entries.append(LCWManifestEntry(
                    contentID: "audio:\(song.videoId)",
                    providerID: "provider",
                    kind: .audio,
                    contentRevision: "\(input.revision)-audio",
                    expectedByteSize: 0,
                    eligibility: .requiresCompanion,
                    dependencies: [song.videoId],
                    priority: LCWTransferPriority.selectedAudio,
                    state: .unsupported,
                    trackID: song.videoId
                ))
                requiresCompanion += 1
            }
        }

        for playlist in selectedPlaylists {
            entries.append(LCWManifestEntry(
                contentID: playlist.id,
                providerID: "listenify",
                kind: .playlist,
                contentRevision: "\(input.revision)-\(playlist.updatedAt.timeIntervalSince1970)",
                expectedByteSize: 400,
                eligibility: .metadataOnly,
                priority: LCWTransferPriority.libraryMetadata,
                trackID: nil
            ))
        }

        let manifest = LCWSyncManifest(revision: input.revision, entries: entries)
        return Plan(
            manifest: manifest,
            offlineBytes: offlineBytes,
            metadataCount: metadataCount,
            artworkCount: artworkCount,
            lyricsCount: lyricsCount,
            requiresCompanionCount: requiresCompanion,
            notEligibleCount: 0
        )
    }

    static func localFileURLSize(_ url: URL?) -> Int64? {
        guard let url, let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }

    /// Playlists offered in the music selection screen.
    static func playlistSummaries(_ playlists: [LocalPlaylist]) -> [LCWPlaylistSummary] {
        playlists
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { playlist in
                LCWPlaylistSummary(
                    id: playlist.id,
                    name: playlist.name,
                    trackCount: playlist.songs.count,
                    artworkID: playlist.customArtworkPath,
                    updatedAt: playlist.updatedAt
                )
            }
    }
}
