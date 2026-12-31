import Foundation
import OpenTuneCore

/// Plain, Sendable copy of the authoritative library sources. Built on the main
/// actor, then converted to manifest entity records off the main actor.
struct WLRELibrarySourceInput: Sendable {
    let songs: [Song]
    let playlists: [LocalPlaylist]
    let likedIds: [String]
    let savedAlbums: [SavedCollection]
    let savedArtists: [String]
    let addedDates: [String: Date]
    let playCounts: [String: Int]
    let lastPlayedDates: [String: Date]
    let offlineTrackIDs: Set<String>
    let offlineFormats: [String: String]
}

/// Library-facing half of the replication engine. The coordinator is the
/// `WLRELibraryHost`: it enumerates the complete library, resolves local
/// sources and asks the existing download manager for remote sources.
extension WLRECoordinator: WLRELibraryHost {
    // MARK: Enumeration

    func enumerateLibrary(accountID: String, deviceID: String) async throws -> WLREEnumerationResult {
        guard let library, self.accountScope == accountID, self.targetDeviceID == deviceID else {
            throw WLREEnumerationError.sourceUnavailable("library")
        }
        try Task.checkCancellation()
        let songs = Self.gatherSongs(from: library)
        var cache: [String: Song] = [:]
        cache.reserveCapacity(songs.count)
        for song in songs { cache[song.videoId] = song }
        songCache = cache

        var offlineTrackIDs = Set<String>()
        var offlineFormats: [String: String] = [:]
        for song in songs {
            if let offline = library.offline(song.videoId) {
                offlineTrackIDs.insert(song.videoId)
                let ext = offline.url.pathExtension.lowercased()
                if !ext.isEmpty { offlineFormats[song.videoId] = ext }
            }
        }
        let inputs = WLRELibrarySourceInput(
            songs: songs,
            playlists: library.playlists,
            likedIds: library.likedIds.sorted(),
            savedAlbums: library.saved,
            savedArtists: library.savedArtists.map(\.name),
            addedDates: library.addedDates,
            playCounts: library.playCounts,
            lastPlayedDates: library.lastPlayedDates,
            offlineTrackIDs: offlineTrackIDs,
            offlineFormats: offlineFormats
        )
        let records: [WLRELibraryEntityRecord] = try await Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try Self.buildRecords(from: inputs)
        }.value
        let uniqueAssetCount = Set(records.filter { $0.entityType == .audioAsset }.compactMap(\.assetID)).count
        return WLREEnumerationResult(
            records: records,
            discoveredTrackCount: songs.count,
            discoveredAssetCount: uniqueAssetCount,
            complete: true,
            issues: []
        )
    }

    /// Every authoritative local source, de-duplicated by canonical track id.
    /// A song referenced by several playlists or by likes and saved songs is
    /// one logical track with one audio asset.
    static func gatherSongs(from library: Library) -> [Song] {
        var seen = Set<String>()
        var result: [Song] = []
        func add(_ songs: [Song]) {
            for song in songs where !song.videoId.isEmpty && seen.insert(song.videoId).inserted {
                result.append(song)
            }
        }
        add(library.allLibrarySongs)
        add(library.liked)
        add(library.savedSongs)
        add(library.importedTracks)
        add(library.playlists.flatMap(\.songs))
        add(library.downloads.map(\.song))
        add(library.recent)
        return result
    }

    /// Converts the library snapshot into manifest entity records. Runs off the
    /// main actor for large libraries. Asset identity is derived from the
    /// provider, the canonical source id and the container format; it is never
    /// derived from title, artist, playlist position or a signed URL.
    nonisolated static func buildRecords(from inputs: WLRELibrarySourceInput) throws -> [WLRELibraryEntityRecord] {
        var records: [WLRELibraryEntityRecord] = []
        let playlistEntryCount = inputs.playlists.reduce(0) { $0 + $1.songs.count }
        records.reserveCapacity(inputs.songs.count * 2 + inputs.playlists.count + playlistEntryCount + inputs.likedIds.count + 64)

        for song in inputs.songs {
            let providerID = song.isLocalTrack ? "local" : "listenify"
            let localExtension = (song.localFileName as NSString?)?.pathExtension.lowercased() ?? ""
            let format = inputs.offlineFormats[song.videoId] ?? (localExtension.isEmpty ? "m4a" : localExtension)
            let identity = WLREAssetIdentityResolver.resolve(
                providerID: providerID,
                sourceID: song.videoId,
                format: format,
                explicitVersion: "1",
                contentDigest: nil
            )
            let eligibility: WLREAssetEligibility
            if inputs.offlineTrackIDs.contains(song.videoId) {
                eligibility = .eligibleLocal
            } else if song.isLocalTrack {
                // The imported file is missing on this iPhone right now. It is
                // recoverable (file restored or re-imported); never permanent.
                eligibility = .temporarilyUnavailable
            } else {
                eligibility = .eligibleRemote
            }
            records.append(WLRELibraryEntityRecord(
                entityType: .track,
                entityID: song.videoId,
                title: song.title,
                artist: song.artist,
                album: song.albumName,
                durationMs: song.durationMs,
                artworkURL: song.thumbnailUrl,
                providerID: providerID,
                isLocal: song.isLocalTrack,
                isExplicit: song.isExplicit,
                trackID: song.videoId,
                addedAt: inputs.addedDates[song.videoId],
                playCount: inputs.playCounts[song.videoId],
                lastPlayedAt: inputs.lastPlayedDates[song.videoId]
            ))
            records.append(WLRELibraryEntityRecord(
                entityType: .audioAsset,
                entityID: identity.assetID,
                title: song.title,
                artist: song.artist,
                album: song.albumName,
                durationMs: song.durationMs,
                providerID: providerID,
                isLocal: song.isLocalTrack,
                trackID: song.videoId,
                assetID: identity.assetID,
                assetVersion: identity.version,
                assetFormat: identity.format,
                eligibility: eligibility
            ))
        }

        for playlist in inputs.playlists {
            records.append(WLRELibraryEntityRecord(
                entityType: .playlist,
                entityID: playlist.id,
                parentID: playlist.folderId,
                title: playlist.name,
                addedAt: playlist.createdAt
            ))
            for (index, song) in playlist.songs.enumerated() where !song.videoId.isEmpty {
                records.append(WLRELibraryEntityRecord(
                    entityType: .playlistEntry,
                    entityID: "\(playlist.id)|\(index)|\(song.videoId)",
                    parentID: playlist.id,
                    position: index,
                    trackID: song.videoId,
                    playlists: [playlist.id]
                ))
            }
        }

        for videoId in inputs.likedIds {
            records.append(WLRELibraryEntityRecord(
                entityType: .favorite,
                entityID: "fav:\(videoId)",
                trackID: videoId,
                addedAt: inputs.addedDates[videoId]
            ))
        }

        for album in inputs.savedAlbums {
            records.append(WLRELibraryEntityRecord(
                entityType: .album,
                entityID: "album:\(album.browseId)",
                title: album.title,
                artist: album.subtitle,
                artworkURL: album.thumbnailUrl,
                addedAt: album.savedAt
            ))
        }

        for name in inputs.savedArtists where !name.isEmpty {
            records.append(WLRELibraryEntityRecord(
                entityType: .artist,
                entityID: "artist:\(name)",
                title: name
            ))
        }

        return records
    }

    // MARK: Source resolution and remote preparation

    /// Local file owned by Listenify on this iPhone: a downloaded copy or an
    /// imported local file. `Library.offline` checks real file existence.
    func resolveLocalSource(trackID: String) -> WLRELocalSource? {
        guard let library, let offline = library.offline(trackID) else { return nil }
        let url = offline.url
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return WLRELocalSource(url: url, format: url.pathExtension)
    }

    /// Asks the existing library download manager to fetch an authorized
    /// source. The engine never talks to a remote URL directly and never sends
    /// a remote URL to the watch as a downloaded song.
    func requestRemoteDownload(trackID: String) -> WLRERemotePreparationOutcome {
        guard let library else { return .failed(.filePreparation, "noLibrary") }
        guard let song = songCache[trackID] ?? WSELibraryBridge.findSong(id: trackID, in: library) else {
            return .notRemote
        }
        songCache[trackID] = song
        if song.isLocalTrack {
            return .notRemote
        }
        if library.isDownloaded(song) { return .alreadyQueued }
        if DownloadProgressObserver.shared.isQueuedOrActive(song.videoId) { return .alreadyQueued }
        library.download(song)
        return .started
    }

    func preparationJobState(trackID: String) -> WLREPreparationJobState {
        guard let job = DownloadProgressObserver.shared.jobsById[trackID] else { return .unknown }
        switch job.state {
        case .failed:
            return .failed(.remoteSourceResolution, "downloadFailed")
        case .completed:
            return .succeeded
        case .cancelled:
            return .failed(.interrupted, "downloadCancelled")
        case .queued, .resolving, .downloading, .verifying, .paused:
            return .active
        }
    }
}
