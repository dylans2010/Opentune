import Foundation

public enum BackupExporter {
    public struct Options: Sendable {
        public var includeAudio: Bool
        public var appVersion: String
        public var sourceDevice: BackupSourceDevice

        public init(
            includeAudio: Bool = false,
            appVersion: String,
            sourceDevice: BackupSourceDevice = BackupSourceDevice()
        ) {
            self.includeAudio = includeAudio
            self.appVersion = appVersion
            self.sourceDevice = sourceDevice
        }
    }

    public enum Phase: String, Sendable, Equatable {
        case collecting
        case writing
    }

    public struct Progress: Sendable, Equatable {
        public var phase: Phase
        public var fraction: Double
        public var currentItem: String?

        public init(phase: Phase, fraction: Double, currentItem: String? = nil) {
            self.phase = phase
            self.fraction = fraction
            self.currentItem = currentItem
        }
    }

    public struct Report: Sendable {
        public var archiveURL: URL
        public var playlistCount: Int
        public var audioFileCount: Int
        public var skippedLocalTracks: [String]
        public var warnings: [String]

        public init(
            archiveURL: URL,
            playlistCount: Int = 0,
            audioFileCount: Int = 0,
            skippedLocalTracks: [String] = [],
            warnings: [String] = []
        ) {
            self.archiveURL = archiveURL
            self.playlistCount = playlistCount
            self.audioFileCount = audioFileCount
            self.skippedLocalTracks = skippedLocalTracks
            self.warnings = warnings
        }
    }

    public enum Failure: Error, LocalizedError {
        case cancelled
        case exportFailed(String)

        public var errorDescription: String? {
            switch self {
            case .cancelled:
                return "Export cancelled."
            case .exportFailed(let reason):
                return reason
            }
        }
    }

    @discardableResult
    public static func export(
        settings: BackupSettingsSnapshot,
        libraryData: Data,
        from store: LibraryStore,
        to destination: URL,
        options: Options,
        onProgress: @Sendable (Progress) -> Void = { _ in },
        shouldCancel: @Sendable () -> Bool = { false }
    ) throws -> Report {
        func checkCancelled() throws {
            if shouldCancel() { throw Failure.cancelled }
        }
        try checkCancelled()
        onProgress(Progress(phase: .collecting, fraction: 0.05))

        let snapshot = store.snapshot()
        let importedDir = store.directory.appendingPathComponent("Imported", isDirectory: true)
        let artworkDir = store.directory.appendingPathComponent("PlaylistArtwork", isDirectory: true)
        let foldersById: [String: PlaylistFolder] = Dictionary(
            snapshot.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )

        struct LocalAudio {
            var song: Song
            var fileURL: URL
            var byteSize: Int64
        }
        var localAudioByVideoId: [String: LocalAudio] = [:]
        var allLocalSongs: [Song] = []
        allLocalSongs.append(contentsOf: snapshot.playlists.flatMap(\.songs))
        allLocalSongs.append(contentsOf: snapshot.liked)
        allLocalSongs.append(contentsOf: snapshot.importedTracks)
        var seenLocal = Set<String>()
        for song in allLocalSongs where song.isLocalTrack {
            guard seenLocal.insert(song.videoId).inserted else { continue }
            guard let fileName = song.localFileName else { continue }
            let fileURL = importedDir.appendingPathComponent(fileName)
            guard let size = fileSize(of: fileURL) else { continue }
            localAudioByVideoId[song.videoId] = LocalAudio(song: song, fileURL: fileURL, byteSize: size)
        }

        var skippedLocalTracks: [String] = []
        var warnings: [String] = []
        var backupPlaylists: [BackupPlaylist] = []
        var artworkFiles: [BackupArchiveWriter.ArtworkFile] = []
        let totalPlaylists = snapshot.playlists.count
        for (index, playlist) in snapshot.playlists.enumerated() {
            try checkCancelled()
            onProgress(Progress(
                phase: .collecting,
                fraction: 0.05 + 0.45 * Double(index) / Double(max(totalPlaylists, 1)),
                currentItem: playlist.name
            ))
            var songs: [BackupSong] = []
            for song in playlist.songs {
                if song.isLocalTrack || song.videoId.hasPrefix("local-") {
                    guard let audio = localAudioByVideoId[song.videoId] else {
                        skippedLocalTracks.append(song.title)
                        continue
                    }
                    songs.append(BackupSong(
                        song,
                        importedIdentity: BackupImportedIdentity.make(for: song, byteSize: audio.byteSize)
                    ))
                } else {
                    songs.append(BackupSong(song))
                }
            }
            var artworkEntry: String?
            var artworkByteSize: Int64?
            if let customPath = playlist.customArtworkPath {
                let fileName = URL(fileURLWithPath: customPath).lastPathComponent
                let fileURL = artworkDir.appendingPathComponent(fileName)
                if let size = fileSize(of: fileURL) {
                    let ext = fileURL.pathExtension.isEmpty ? "jpg" : fileURL.pathExtension
                    let archivePath = "artwork/\(playlist.id).\(ext)"
                    artworkEntry = archivePath
                    artworkByteSize = size
                    artworkFiles.append(BackupArchiveWriter.ArtworkFile(archivePath: archivePath, fileURL: fileURL))
                } else {
                    warnings.append("Artwork for playlist “\(playlist.name)” is missing, so it will export without custom artwork.")
                }
            }
            backupPlaylists.append(BackupPlaylist(
                sourcePlaylistId: playlist.id,
                name: playlist.name,
                description: playlist.description,
                folder: playlist.folderId.flatMap { foldersById[$0] }.map {
                    BackupPlaylistFolder(id: $0.id, name: $0.name)
                },
                createdAt: playlist.createdAt,
                songs: songs,
                artworkEntry: artworkEntry,
                artworkByteSize: artworkByteSize
            ))
        }

        var audioEntries: [BackupAudioEntry] = []
        var audioFiles: [BackupArchiveWriter.AudioFile] = []
        if options.includeAudio {
            for audio in localAudioByVideoId.values.sorted(by: { $0.song.videoId < $1.song.videoId }) {
                try checkCancelled()
                let ext = audio.fileURL.pathExtension.isEmpty ? "mp3" : audio.fileURL.pathExtension
                let archivePath = "audio/\(audio.song.videoId).\(ext)"
                audioEntries.append(BackupAudioEntry(
                    archivePath: archivePath,
                    videoId: audio.song.videoId,
                    byteSize: audio.byteSize,
                    originalFileName: audio.song.localFileName
                ))
                audioFiles.append(BackupArchiveWriter.AudioFile(
                    archivePath: archivePath, fileURL: audio.fileURL, videoId: audio.song.videoId
                ))
            }
        }

        let manifest = BackupManifest(
            appVersion: options.appVersion,
            sourceDevice: options.sourceDevice,
            settings: settings,
            playlists: backupPlaylists,
            audio: audioEntries
        )
        try checkCancelled()
        onProgress(Progress(phase: .collecting, fraction: 0.5))

        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        onProgress(Progress(phase: .writing, fraction: 0.55))
        let archiveURL: URL
        do {
            archiveURL = try BackupArchiveWriter.write(
                BackupArchiveWriter.Input(
                    manifest: manifest,
                    libraryData: libraryData,
                    artworkFiles: artworkFiles,
                    audioFiles: audioFiles
                ),
                to: destination.deletingLastPathComponent(),
                fileName: destination.lastPathComponent
            )
        } catch let error as BackupArchiveWriter.BackupArchiveError {
            throw Failure.exportFailed(plainMessage(for: error))
        }
        try checkCancelled()
        onProgress(Progress(phase: .writing, fraction: 1.0))
        return Report(
            archiveURL: archiveURL,
            playlistCount: backupPlaylists.count,
            audioFileCount: audioFiles.count,
            skippedLocalTracks: skippedLocalTracks,
            warnings: warnings
        )
    }

    private static func fileSize(of fileURL: URL) -> Int64? {
        guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize
        else { return nil }
        return Int64(size)
    }

    private static func plainMessage(for error: BackupArchiveWriter.BackupArchiveError) -> String {
        switch error {
        case .invalidManifest(let reason):
            return "The backup couldn't be put together (\(reason))."
        case .destinationExists(let url):
            return "A backup named “\(url.lastPathComponent)” already exists."
        case .archiveCreationFailed(_, let reason):
            return "The backup file couldn't be created (\(reason))."
        case .entryTooLarge(let path, _):
            return "“\(path)” is too large to include in a backup."
        case .totalTooLarge:
            return "This backup is too large to write."
        case .tooManyEntries(let count):
            return "This backup has too many files (\(count))."
        case .insufficientDiskSpace(let required, let available):
            return "Not enough free space for this backup (needs \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)), \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) available)."
        case .sourceFileMissing(let url):
            return "A file needed for this backup is missing (\(url.lastPathComponent))."
        case .audioNotDescribedInManifest(let path):
            return "Audio file “\(path)” isn't listed in the backup, so it was left out."
        case .audioSizeMismatch(let path, _, _):
            return "Audio file “\(path)” changed while the backup was being made; try again."
        case .unsafeEntryPath(let path):
            return "“\(path)” isn't a safe file name for a backup."
        case .writeFailed(let name, let reason):
            return "Writing “\(name)” failed (\(reason))."
        }
    }
}
