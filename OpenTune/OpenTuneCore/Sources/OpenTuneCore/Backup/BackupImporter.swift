import Foundation

struct BackupLibraryPayload {
    var liked: [Song] = []
    var savedSongs: [Song] = []
    var playlists: [LocalPlaylist] = []
    var folders: [PlaylistFolder] = []
    var importedTracks: [Song] = []
    var downloads: [DownloadedSong] = []
    var playbackSession: PlaybackSessionState?
    var songCount = 0
    var skippedTracks = 0
    var playlistsSkipped = 0
    var foldersSkipped = 0
    var warnings: [String] = []

    static func decode(from data: Data) -> BackupLibraryPayload {
        var payload = BackupLibraryPayload()
        guard let json = try? JSONSerialization.jsonObject(with: data),
              let root = json as? [String: Any] else {
            payload.warnings.append("library.json isn't a JSON object.")
            return payload
        }
        let (liked, likedSkipped) = decodeArray(Song.self, from: root["liked"])
        payload.liked = liked
        let (savedSongs, savedSongsSkipped) = decodeArray(Song.self, from: root["savedSongs"])
        payload.savedSongs = savedSongs
        let (playlists, playlistsSkipped, salvagedSkippedSongs) = decodePlaylists(from: root["playlists"])
        payload.playlists = playlists
        payload.playlistsSkipped = playlistsSkipped
        let (folders, foldersSkipped) = decodeArray(PlaylistFolder.self, from: root["folders"])
        payload.folders = folders
        payload.foldersSkipped = foldersSkipped
        let (imported, importedSkipped) = decodeArray(Song.self, from: root["importedTracks"])
        payload.importedTracks = imported
        let (downloads, _) = decodeArray(DownloadedSong.self, from: root["downloads"])
        payload.downloads = downloads
        payload.skippedTracks = savedSongsSkipped + likedSkipped + importedSkipped + salvagedSkippedSongs
        payload.songCount = savedSongs.count + liked.count + imported.count + playlists.reduce(0) { $0 + $1.songs.count }
        if let sessionValue = root["playbackSession"] as? [String: Any],
           let sessionData = try? JSONSerialization.data(withJSONObject: sessionValue),
           let session = try? JSONDecoder().decode(PlaybackSessionState.self, from: sessionData) {
            payload.playbackSession = session
        }
        if likedSkipped > 0 {
            payload.warnings.append("\(likedSkipped) liked song\(likedSkipped == 1 ? "" : "s") couldn't be read and will be skipped.")
        }
        if savedSongsSkipped > 0 {
            payload.warnings.append("\(savedSongsSkipped) saved song\(savedSongsSkipped == 1 ? "" : "s") couldn't be read and will be skipped.")
        }
        if importedSkipped > 0 {
            payload.warnings.append("\(importedSkipped) imported track\(importedSkipped == 1 ? "" : "s") couldn't be read and will be skipped.")
        }
        if salvagedSkippedSongs > 0 {
            payload.warnings.append("\(salvagedSkippedSongs) song\(salvagedSkippedSongs == 1 ? "" : "s") inside playlists couldn't be read and will be skipped.")
        }
        if playlistsSkipped > 0 {
            payload.warnings.append("\(playlistsSkipped) playlist\(playlistsSkipped == 1 ? "" : "s") couldn't be read and will be skipped.")
        }
        if foldersSkipped > 0 {
            payload.warnings.append("\(foldersSkipped) folder\(foldersSkipped == 1 ? "" : "s") couldn't be read and will be skipped.")
        }
        return payload
    }

    private static func decodePlaylists(from value: Any?) -> (items: [LocalPlaylist], skipped: Int, skippedSongs: Int) {
        guard let array = value as? [Any] else { return ([], 0, 0) }
        var items: [LocalPlaylist] = []
        var skipped = 0
        var skippedSongs = 0
        for element in array {
            guard let dict = element as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: dict) else {
                skipped += 1
                continue
            }
            if let decoded = decodeElement(LocalPlaylist.self, from: data) {
                items.append(decoded)
                continue
            }
            if let salvaged = salvagePlaylist(dict, skippedSongs: &skippedSongs) {
                items.append(salvaged)
            } else {
                skipped += 1
            }
        }
        return (items, skipped, skippedSongs)
    }

    private static func salvagePlaylist(_ dict: [String: Any], skippedSongs: inout Int) -> LocalPlaylist? {
        guard let id = dict["id"] as? String, !id.isEmpty,
              let name = dict["name"] as? String else { return nil }
        let createdAt: Date
        if let seconds = (dict["createdAt"] as? NSNumber)?.doubleValue {
            createdAt = Date(timeIntervalSince1970: seconds)
        } else if let text = dict["createdAt"] as? String,
                  let date = ISO8601DateFormatter().date(from: text) {
            createdAt = date
        } else {
            createdAt = Date()
        }
        var songs: [Song] = []
        if let songDicts = dict["songs"] as? [Any] {
            for songValue in songDicts {
                guard let songDict = songValue as? [String: Any],
                      let songData = try? JSONSerialization.data(withJSONObject: songDict),
                      let song = decodeElement(Song.self, from: songData) else {
                    skippedSongs += 1
                    continue
                }
                songs.append(song)
            }
        }
        return LocalPlaylist(
            id: id, name: name, songs: songs, createdAt: createdAt,
            description: dict["description"] as? String,
            folderId: dict["folderId"] as? String,
            customArtworkPath: dict["customArtworkPath"] as? String,
            transferID: dict["transferID"] as? String
        )
    }

    private static func decodeArray<T: Decodable>(_ type: T.Type, from value: Any?) -> (items: [T], skipped: Int) {
        guard let array = value as? [Any] else { return ([], 0) }
        var items: [T] = []
        var skipped = 0
        for element in array {
            guard let dict = element as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = decodeElement(type, from: data) else {
                skipped += 1
                continue
            }
            items.append(decoded)
        }
        return (items, skipped)
    }

    private static func decodeElement<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        if let decoded = try? JSONDecoder().decode(type, from: data) { return decoded }
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        return try? isoDecoder.decode(type, from: data)
    }
}

public struct BackupSettingsContext: Sendable {
    public var playlistIdMapping: [String: String]
    public var availableBytes: Int64?

    public init(playlistIdMapping: [String: String] = [:], availableBytes: Int64? = nil) {
        self.playlistIdMapping = playlistIdMapping
        self.availableBytes = availableBytes
    }
}

public struct BackupSettingsApplyResult: Sendable {
    public var appliedKeys: [String]
    public var skippedKeys: [String]

    public init(appliedKeys: [String] = [], skippedKeys: [String] = []) {
        self.appliedKeys = appliedKeys
        self.skippedKeys = skippedKeys
    }
}

public typealias BackupSettingsApplier = @Sendable (BackupSettingsSnapshot, BackupSettingsContext) -> BackupSettingsApplyResult

public enum BackupImporter {

    public enum Mode: String, Sendable {
        case merge
        case replace
    }

    public struct Report: Sendable {
        public var mode: Mode
        public var cancelled = false
        public var playlistsCreated = 0
        public var playlistsMerged = 0
        public var playlistsSkipped = 0
        public var foldersCreated = 0
        public var foldersReused = 0
        public var songsAdded = 0
        public var songsSkippedDuplicate = 0
        public var songsSkippedUnrestorable = 0
        public var likedAdded = 0
        public var savedSongsAdded = 0
        public var localTracksMatched = 0
        public var localTracksIngested = 0
        public var playlistIdMapping: [String: String] = [:]
        public var folderIdMapping: [String: String] = [:]
        public var tracksNeedingRedownload: [String] = []
        public var quarantinedLibraryURL: URL?
        public var settingsAppliedKeys: [String] = []
        public var settingsSkippedKeys: [String] = []
        public var playbackSessionRestored = false
        public var warnings: [String] = []

        public init(mode: Mode) {
            self.mode = mode
        }
    }

    public static func `import`(
        from extracted: ExtractedBackup,
        into store: LibraryStore,
        mode: Mode,
        applySettings: BackupSettingsApplier? = nil,
        shouldCancel: @Sendable () -> Bool = { false }
    ) -> Report {
        switch mode {
        case .merge:
            return importMerge(from: extracted, into: store, applySettings: applySettings, shouldCancel: shouldCancel)
        case .replace:
            return importReplace(from: extracted, into: store, applySettings: applySettings, shouldCancel: shouldCancel)
        }
    }

    private struct ResolvableTrack {
        var song: Song
        var importedIdentity: BackupImportedIdentity?
        var bundledAudio: BackupArchiveReader.ExtractedEntry?

        var isLocal: Bool { song.isLocalTrack }
    }

    static func identitiesMatch(_ a: BackupImportedIdentity, _ b: BackupImportedIdentity) -> Bool {
        guard a.normalizedTitle == b.normalizedTitle,
              a.normalizedArtist == b.normalizedArtist,
              a.normalizedAlbum == b.normalizedAlbum,
              a.durationSeconds == b.durationSeconds else { return false }
        if a.byteSize >= 0, b.byteSize >= 0 {
            return a.byteSize == b.byteSize
        }
        return true
    }

    static func durationText(fromMilliseconds ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        let totalSeconds = ms / 1000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%lld:%02lld:%02lld", hours, minutes, seconds)
        }
        return String(format: "%lld:%02lld", minutes, seconds)
    }

    static func song(from backup: BackupSong) -> Song {
        Song(
            videoId: backup.videoId,
            title: backup.title,
            artist: backup.artist,
            thumbnailUrl: backup.thumbnailUrl,
            durationText: durationText(fromMilliseconds: backup.durationMs),
            artistId: backup.artistId,
            albumId: backup.albumId,
            albumName: backup.albumName,
            isVideo: backup.isVideo,
            isExplicit: backup.isExplicit,
            localFileName: backup.localFileName,
            genre: backup.genre,
            releaseYear: backup.releaseYear,
            trackNumber: backup.trackNumber,
            discNumber: backup.discNumber
        )
    }

    private static func importMerge(
        from extracted: ExtractedBackup,
        into store: LibraryStore,
        applySettings: BackupSettingsApplier?,
        shouldCancel: @Sendable () -> Bool
    ) -> Report {
        var report = Report(mode: .merge)
        guard let manifest = extracted.manifest else {
            report.warnings.append("The backup manifest couldn't be read; nothing was imported.")
            return report
        }
        let payload: BackupLibraryPayload
        if let libraryData = try? Data(contentsOf: extracted.libraryURL) {
            payload = BackupLibraryPayload.decode(from: libraryData)
            report.warnings.append(contentsOf: payload.warnings)
            report.playlistsSkipped = payload.playlistsSkipped
        } else {
            payload = BackupLibraryPayload()
            report.warnings.append("library.json couldn't be read; liked songs and download records were skipped (playlists still import from the manifest).")
        }

        let snapshot = store.snapshot()
        var knownVideoIds = Set(snapshot.allLibrarySongs.map(\.videoId))
        var likedIds = Set(snapshot.liked.map(\.videoId))
        var playlistById: [String: LocalPlaylist] = [:]
        var playlistByName: [String: LocalPlaylist] = [:]
        for playlist in snapshot.playlists {
            playlistById[playlist.id] = playlist
            playlistByName[normalizeName(playlist.name)] = playlist
        }
        var folderById: [String: PlaylistFolder] = [:]
        var folderByName: [String: PlaylistFolder] = [:]
        for folder in snapshot.folders {
            folderById[folder.id] = folder
            folderByName[normalizeName(folder.name)] = folder
        }
        let importedDir = store.directory.appendingPathComponent("Imported", isDirectory: true)
        var localIdentities: [(identity: BackupImportedIdentity, song: Song)] = snapshot.importedTracks.compactMap { song in
            guard let identity = identityForExisting(song, in: importedDir) else { return nil }
            return (identity, song)
        }
        var audioByPath: [String: BackupArchiveReader.ExtractedEntry] = [:]
        for file in extracted.audioFiles { audioByPath[file.archivePath] = file }
        var audioByVideoId: [String: BackupArchiveReader.ExtractedEntry] = [:]
        for audio in manifest.audio {
            if let file = audioByPath[audio.archivePath] {
                audioByVideoId[audio.videoId] = file
            }
        }
        var artworkByPath: [String: BackupArchiveReader.ExtractedEntry] = [:]
        for file in extracted.artworkFiles { artworkByPath[file.archivePath] = file }

        func resolve(_ track: ResolvableTrack, countDuplicate: Bool = true) -> Song? {
            if track.isLocal {
                let identity = track.importedIdentity
                    ?? BackupImportedIdentity.make(for: track.song, byteSize: track.bundledAudio?.byteCount ?? -1)
                if let identity, let match = localIdentities.first(where: { identitiesMatch($0.identity, identity) }) {
                    report.localTracksMatched += 1
                    return match.song
                }
                guard let bundled = track.bundledAudio else {
                    report.songsSkippedUnrestorable += 1
                    report.warnings.append("“\(track.song.title)” couldn't be restored: its audio wasn't in the backup.")
                    return nil
                }
                let freshId = String(UUID().uuidString.prefix(8).lowercased())
                let ext = bundled.fileURL.pathExtension.isEmpty ? "mp3" : bundled.fileURL.pathExtension
                let fileName = "local-\(freshId).\(ext)"
                do {
                    try FileManager.default.createDirectory(at: importedDir, withIntermediateDirectories: true)
                    let dest = importedDir.appendingPathComponent(fileName)
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: bundled.fileURL, to: dest)
                } catch {
                    report.songsSkippedUnrestorable += 1
                    report.warnings.append("“\(track.song.title)” couldn't be restored: its audio couldn't be copied (\(error.localizedDescription)).")
                    return nil
                }
                var ingested = track.song
                ingested.videoId = "local-\(freshId)"
                ingested.localFileName = fileName
                store.addImportedTrack(ingested)
                if let identity = BackupImportedIdentity.make(for: ingested, byteSize: bundled.byteCount) {
                    localIdentities.append((identity, ingested))
                }
                knownVideoIds.insert(ingested.videoId)
                report.localTracksIngested += 1
                return ingested
            }
            if knownVideoIds.contains(track.song.videoId) {
                if countDuplicate { report.songsSkippedDuplicate += 1 }
                return snapshot.allLibrarySongs.first { $0.videoId == track.song.videoId } ?? track.song
            }
            knownVideoIds.insert(track.song.videoId)
            report.songsAdded += 1
            return track.song
        }

        for song in payload.importedTracks where song.isLocalTrack {
            if shouldCancel() { report.cancelled = true; return report }
            let track = ResolvableTrack(
                song: song, importedIdentity: nil,
                bundledAudio: audioByVideoId[song.videoId]
            )
            _ = resolve(track)
        }

        var foldersBySourceId: [String: BackupPlaylistFolder] = [:]
        for playlist in manifest.playlists {
            if let folder = playlist.folder {
                foldersBySourceId[folder.id] = folder
            }
        }
        for folder in foldersBySourceId.values {
            if shouldCancel() { report.cancelled = true; return report }
            if let existing = folderById[folder.id] ?? folderByName[normalizeName(folder.name)] {
                report.folderIdMapping[folder.id] = existing.id
                report.foldersReused += 1
                continue
            }
            let newId = store.createFolder(folder.name)
            report.folderIdMapping[folder.id] = newId
            report.foldersCreated += 1
            folderById[newId] = PlaylistFolder(id: newId, name: folder.name)
        }

        for playlist in manifest.playlists {
            if shouldCancel() { report.cancelled = true; return report }
            var resolved: [Song] = []
            var seenInPlaylist = Set<String>()
            for backupSong in playlist.songs {
                guard !backupSong.videoId.isEmpty, !backupSong.title.isEmpty else { continue }
                let track = ResolvableTrack(
                    song: song(from: backupSong),
                    importedIdentity: backupSong.importedIdentity,
                    bundledAudio: audioByVideoId[backupSong.videoId]
                )
                guard let target = resolve(track), seenInPlaylist.insert(target.videoId).inserted else { continue }
                resolved.append(target)
            }
            let targetFolderId = playlist.folder.flatMap { report.folderIdMapping[$0.id] }
            if let existing = playlistById[playlist.sourcePlaylistId] ?? playlistByName[normalizeName(playlist.name)] {
                report.playlistIdMapping[playlist.sourcePlaylistId] = existing.id
                _ = store.addToPlaylist(existing.id, songs: resolved)
                report.playlistsMerged += 1
                continue
            }
            let newId = store.createPlaylist(
                playlist.name, description: playlist.description,
                songs: resolved, folderId: targetFolderId
            )
            report.playlistIdMapping[playlist.sourcePlaylistId] = newId
            report.playlistsCreated += 1
            playlistById[newId] = LocalPlaylist(
                id: newId, name: playlist.name, songs: resolved, createdAt: playlist.createdAt,
                description: playlist.description, folderId: targetFolderId
            )
            playlistByName[normalizeName(playlist.name)] = playlistById[newId]!
            if let artworkPath = playlist.artworkEntry,
               let bundled = artworkByPath[artworkPath] {
                restorePlaylistArtwork(bundled, forPlaylist: newId, in: store, report: &report)
            }
        }

        for song in payload.liked {
            if shouldCancel() { report.cancelled = true; return report }
            let track = ResolvableTrack(
                song: song, importedIdentity: nil,
                bundledAudio: audioByVideoId[song.videoId]
            )
            guard let target = resolve(track) else { continue }
            if likedIds.contains(target.videoId) { continue }
            if store.setLiked(true, song: target) {
                likedIds.insert(target.videoId)
                report.likedAdded += 1
            }
        }

        for song in payload.savedSongs {
            if shouldCancel() { report.cancelled = true; return report }
            let track = ResolvableTrack(
                song: song, importedIdentity: nil,
                bundledAudio: audioByVideoId[song.videoId]
            )
            guard let target = resolve(track, countDuplicate: false) else { continue }
            if store.addSavedSong(target) {
                report.savedSongsAdded += 1
            }
        }

        report.tracksNeedingRedownload = redownloadList(
            downloads: payload.downloads, knownVideoIds: knownVideoIds
        )
        applySettingsIfPresent(
            extracted: extracted, store: store, report: &report,
            applySettings: applySettings
        )
        report.warnings.append("The source playback session isn't restored in Merge mode.")
        return report
    }

    private static func identityForExisting(_ song: Song, in importedDir: URL) -> BackupImportedIdentity? {
        guard let fileName = song.localFileName else { return nil }
        let size = (try? importedDir.appendingPathComponent(fileName)
            .resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        guard let size else { return nil }
        return BackupImportedIdentity.make(for: song, byteSize: size)
    }

    private static func importReplace(
        from extracted: ExtractedBackup,
        into store: LibraryStore,
        applySettings: BackupSettingsApplier?,
        shouldCancel: @Sendable () -> Bool
    ) -> Report {
        var report = Report(mode: .replace)
        let libraryData: Data
        do {
            libraryData = try Data(contentsOf: extracted.libraryURL)
        } catch {
            report.warnings.append("library.json couldn't be read; nothing was imported.")
            return report
        }

        let libraryFile = store.directory.appendingPathComponent("library.json")
        if FileManager.default.fileExists(atPath: libraryFile.path) {
            let quarantine = store.directory.appendingPathComponent(
                "library.json.corrupt-\(Int(Date().timeIntervalSince1970))"
            )
            if (try? FileManager.default.copyItem(at: libraryFile, to: quarantine)) != nil {
                report.quarantinedLibraryURL = quarantine
            } else if let data = try? Data(contentsOf: libraryFile),
                      (try? data.write(to: quarantine, options: .atomic)) != nil {
                report.quarantinedLibraryURL = quarantine
            } else {
                report.warnings.append("The current library couldn't be quarantined before replace.")
            }
        }
        if shouldCancel() { report.cancelled = true; return report }

        do {
            try store.importBackup(libraryData)
        } catch {
            report.warnings.append("The backup library couldn't be applied (\(error.localizedDescription)). The current library was left in place.")
            return report
        }

        let payload = BackupLibraryPayload.decode(from: libraryData)
        let importedDir = store.directory.appendingPathComponent("Imported", isDirectory: true)
        var audioByPath: [String: BackupArchiveReader.ExtractedEntry] = [:]
        for file in extracted.audioFiles { audioByPath[file.archivePath] = file }
        var audioEntryByVideoId: [String: BackupAudioEntry] = [:]
        for audio in extracted.manifest?.audio ?? [] { audioEntryByVideoId[audio.videoId] = audio }
        for song in payload.importedTracks where song.isLocalTrack {
            if shouldCancel() { report.cancelled = true; return report }
            guard let entry = audioEntryByVideoId[song.videoId],
                  let bundled = audioByPath[entry.archivePath] else {
                report.warnings.append("“\(song.title)” has no audio in the backup; the track was restored without its file.")
                continue
            }
            let fileName = song.localFileName ?? entry.originalFileName ?? bundled.fileURL.lastPathComponent
            do {
                try FileManager.default.createDirectory(at: importedDir, withIntermediateDirectories: true)
                let dest = importedDir.appendingPathComponent(fileName)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: bundled.fileURL, to: dest)
            } catch {
                report.warnings.append("“\(song.title)” audio couldn't be copied (\(error.localizedDescription)).")
            }
        }
        let artworkDir = store.directory.appendingPathComponent("PlaylistArtwork", isDirectory: true)
        for file in extracted.artworkFiles {
            if shouldCancel() { report.cancelled = true; return report }
            do {
                try FileManager.default.createDirectory(at: artworkDir, withIntermediateDirectories: true)
                let dest = artworkDir.appendingPathComponent(file.fileURL.lastPathComponent)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: file.fileURL, to: dest)
            } catch {
                report.warnings.append("Artwork “\(file.archivePath)” couldn't be copied (\(error.localizedDescription)).")
            }
        }

        for playlist in payload.playlists {
            report.playlistIdMapping[playlist.id] = playlist.id
        }
        for playlist in extracted.manifest?.playlists ?? [] {
            report.playlistIdMapping[playlist.sourcePlaylistId] = playlist.sourcePlaylistId
        }
        for folder in payload.folders {
            report.folderIdMapping[folder.id] = folder.id
        }
        report.tracksNeedingRedownload = redownloadList(
            downloads: payload.downloads,
            knownVideoIds: Set(payload.playlists.flatMap(\.songs).map(\.videoId))
                .union(payload.liked.map(\.videoId))
        )
        applySettingsIfPresent(
            extracted: extracted, store: store, report: &report,
            applySettings: applySettings
        )
        report.playbackSessionRestored = restoreSessionBestEffort(store: store, report: &report)
        return report
    }

    private static func restoreSessionBestEffort(store: LibraryStore, report: inout Report) -> Bool {
        guard var session = store.loadSession() else { return false }
        guard !session.queue.isEmpty,
              session.index >= 0, session.index < session.queue.count,
              session.position.isFinite, session.position >= 0 else {
            store.clearSession()
            report.warnings.append("The source playback session was invalid and was dropped.")
            return false
        }
        if session.duration > 0, session.position > session.duration {
            session.position = session.duration
            store.saveSession(session)
            report.warnings.append("The restored playback position was clamped to the track duration.")
        }
        return true
    }

    private static func applySettingsIfPresent(
        extracted: ExtractedBackup,
        store: LibraryStore,
        report: inout Report,
        applySettings: BackupSettingsApplier?
    ) {
        var snapshot = extracted.manifest?.settings
        if let settingsURL = extracted.settingsURL,
           let data = try? Data(contentsOf: settingsURL),
           let decoded = BackupManifestValidator.decodeSettings(from: data) {
            snapshot = decoded
        } else if extracted.settingsURL != nil {
            report.warnings.append("settings.json couldn't be read; settings were read from the manifest instead.")
        }
        guard let snapshot else { return }
        let available = availableBytes(at: store.directory)
        let context = BackupSettingsContext(
            playlistIdMapping: report.playlistIdMapping, availableBytes: available
        )
        guard let applySettings else {
            report.settingsSkippedKeys = ["settings"]
            report.warnings.append("No settings applier was provided; settings were skipped.")
            return
        }
        let result = applySettings(snapshot, context)
        report.settingsAppliedKeys = result.appliedKeys
        report.settingsSkippedKeys = result.skippedKeys
    }

    private static func restorePlaylistArtwork(
        _ bundled: BackupArchiveReader.ExtractedEntry, forPlaylist id: String, in store: LibraryStore, report: inout Report
    ) {
        let artworkDir = store.directory.appendingPathComponent("PlaylistArtwork", isDirectory: true)
        let fileName = bundled.fileURL.lastPathComponent
        do {
            try FileManager.default.createDirectory(at: artworkDir, withIntermediateDirectories: true)
            let dest = artworkDir.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: bundled.fileURL, to: dest)
            store.setPlaylistArtwork(id, path: fileName)
        } catch {
            report.warnings.append("Playlist artwork “\(fileName)” couldn't be copied (\(error.localizedDescription)).")
        }
    }

    private static func redownloadList(downloads: [DownloadedSong], knownVideoIds: Set<String>) -> [String] {
        var seen = Set<String>()
        return downloads
            .map(\.song.videoId)
            .filter { !$0.hasPrefix("local-") && knownVideoIds.contains($0) && seen.insert($0).inserted }
    }

    private static func normalizeName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func availableBytes(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }
}
