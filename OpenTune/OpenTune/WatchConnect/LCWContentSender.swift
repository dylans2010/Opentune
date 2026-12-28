import Foundation
import OpenTuneCore

/// Sends the real library and the real audio files to the watch.
///
/// The payload shapes match the shared module. A file travels with its entry id
/// so the watch stores it under the entry it already holds; provider audio is
/// never copied, only files the user owns locally.
@MainActor
enum LCWContentSender {
    /// Offer body. Same fields as the watch's `LWTransferOffer`.
    private struct TransferOfferBody: Codable, Sendable {
        var entryID: String
        var contentID: String
        var byteSize: Int64
        var checksum: String?
    }

    /// Tracks per library part. A part is a few kilobytes, so each one travels
    /// in one quick message and a big library starts arriving at once.
    static let tracksPerChunk = 100

    /// Playlists, track metadata and favorites. The watch shows the same names
    /// as the iPhone instead of raw identifiers. The library is sent in parts so
    /// nothing waits for one huge message.
    static func sendLibrary(
        input: LCWMusicSyncCoordinator.Input,
        revision: Int64,
        accountScope: String?,
        connectivity: LCWConnectivityManager
    ) {
        let membership = playlistMembership(input.playlists)
        var tracks: [LCWLibraryTrack] = []
        tracks.reserveCapacity(input.songs.count)

        for song in input.songs {
            let downloaded = input.downloads.contains { $0.song.videoId == song.videoId }
            let snapshot = LCWTrackSnapshot(
                id: song.videoId,
                title: song.title,
                artist: song.artist,
                album: "",
                duration: Double(song.durationMs) / 1000,
                artworkID: song.thumbnailUrl,
                providerID: song.isLocalTrack ? "local" : "provider",
                isLocal: song.isLocalTrack,
                isAvailableOffline: song.isLocalTrack || downloaded
            )
            tracks.append(LCWLibraryTrack(
                track: snapshot,
                playlists: membership[song.videoId] ?? [],
                favorite: input.likedIDs.contains(song.videoId)
            ))
        }

        let playlists = input.playlists.map { playlist in
            LCWPlaylistSummary(
                id: playlist.id,
                name: playlist.name,
                trackCount: playlist.songs.count,
                artworkID: playlist.customArtworkPath,
                updatedAt: playlist.updatedAt
            )
        }

        let generatedAt = Date()
        let count = max(1, (tracks.count + Self.tracksPerChunk - 1) / Self.tracksPerChunk)
        for index in 0..<count {
            let start = min(index * Self.tracksPerChunk, tracks.count)
            let end = min(start + Self.tracksPerChunk, tracks.count)
            let part = LCWLibraryChunk(
                revision: revision,
                index: index,
                count: count,
                tracks: start < end ? Array(tracks[start..<end]) : [],
                playlists: index == 0 ? playlists : [],
                generatedAt: generatedAt
            )
            guard let envelope = try? LCWEnvelope(
                type: .libraryChunk,
                originInstallationID: connectivity.localInstallationID,
                accountScope: accountScope,
                revision: revision,
                body: part
            ) else { continue }
            connectivity.sendFast(envelope)
        }
    }

    /// One offer and one file for every audio entry the user owns locally.
    /// Artwork and lyrics stay identifiers; nothing pretends to send them.
    static func sendAudioFiles(
        manifest: LCWSyncManifest,
        input: LCWMusicSyncCoordinator.Input,
        accountScope: String?,
        connectivity: LCWConnectivityManager
    ) {
        let songs = Dictionary(input.songs.map { ($0.videoId, $0) }, uniquingKeysWith: { first, _ in first })

        for entry in manifest.entries where entry.kind == .audio && entry.eligibility == .offline {
            guard let trackID = entry.trackID,
                  let song = songs[trackID],
                  let url = input.localFileURL(song) else { continue }

            let offer = TransferOfferBody(
                entryID: entry.id,
                contentID: entry.contentID,
                byteSize: entry.expectedByteSize,
                checksum: nil
            )
            if let envelope = try? LCWEnvelope(
                type: .transferOffer,
                originInstallationID: connectivity.localInstallationID,
                accountScope: accountScope,
                revision: manifest.revision,
                body: offer
            ) {
                connectivity.send(envelope)
            }

            _ = connectivity.transferFile(
                at: url,
                metadata: [
                    "entryID": entry.id,
                    "contentID": entry.contentID,
                    "kind": entry.kind.rawValue,
                ]
            )
        }
    }

    private static func playlistMembership(_ playlists: [LocalPlaylist]) -> [String: [String]] {
        var membership: [String: [String]] = [:]
        for playlist in playlists {
            for song in playlist.songs {
                if !(membership[song.videoId]?.contains(playlist.id) ?? false) {
                    membership[song.videoId, default: []].append(playlist.id)
                }
            }
        }
        return membership
    }
}
