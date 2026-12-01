import Foundation

/// End-to-end export facade: assembles a backup manifest from a filled
/// settings snapshot + a `LibraryStore` and drives `BackupArchiveWriter`.
///
/// The UI never builds a manifest by hand: the adapter hands this facade
/// the snapshot it collected (converted to the Core shape), the verbatim
/// `LibraryStore.exportBackup()` document, and the target store, and gets
/// back a finished `OpenTune-Backup-YYYY-MM-DD-HHmm.zip`.
///
/// What it collects, in order:
/// - playlists from `store.snapshot()`, with their folders, mapped to
///   `BackupPlaylist` values (songs mapped to `BackupSong`, with a dedup
///   identity for every local track whose `Imported/` file still exists);
/// - playlist artwork from `PlaylistArtwork/` (`artwork/<playlistId>.<ext>`,
///   real file extension — the writer stores media uncompressed);
/// - when `includeAudio` is on, `Imported/` audio files for every local
///   track referenced by a playlist, a like, or the imported-tracks list
///   (`audio/<videoId>.<ext>`). Downloaded streamed audio is NEVER bundled
///   — it re-downloads by `videoId` on import, so streamed tracks never
///   appear in `manifest.audio`.
///
/// A local track whose `Imported/` file is gone cannot be restored on
/// another device and has no identity for `BackupManifest.validated()`, so
/// it is left out of the manifest playlists (it still rides along in
/// `library.json`, where the importer reports it unrestorable) and its title
/// is recorded in `Report.skippedLocalTracks`. The export never fails the
/// whole backup for one missing file.
///
/// Synchronous by design — `BackupArchiveWriter` is synchronous, and the
/// manifest assembly is cheap file measurement, not I/O streaming. Call it
/// off the main thread (the app adapter runs it in a detached task) and
/// report progress around it: progress is phased (`collecting` → `writing`,
/// fractions 0...1 overall) and `shouldCancel` is checked between phases
/// and between playlists. Once the writer starts, the write runs to
/// completion — cancellation is honoured before it, not mid-archive.
public enum BackupExporter {

    /// Export options. `appVersion` and `sourceDevice` are stamped into the
    /// manifest; Core is Foundation-only, so the app layer supplies them
    /// (bundle version, `UIDevice` model/OS).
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

    /// Phased export progress. `fraction` is overall progress, 0...1:
    /// collecting covers 0...0.5, writing 0.5...1.
    public struct Progress: Sendable, Equatable {
        public var phase: Phase
        /// Overall progress, 0...1.
        public var fraction: Double
        /// The playlist or file currently being handled, if any.
        public var currentItem: String?

        public init(phase: Phase, fraction: Double, currentItem: String? = nil) {
            self.phase = phase
            self.fraction = fraction
            self.currentItem = currentItem
        }
    }

    /// What an export produced.
    public struct Report: Sendable {
        /// The finished archive (exactly the caller-provided destination).
        public var archiveURL: URL
        public var playlistCount: Int
        public var audioFileCount: Int
        /// Titles of local tracks left out of the manifest because their
        /// `Imported/` file is gone (still present in `library.json`).
        public var skippedLocalTracks: [String]
        /// Non-fatal notes (e.g. playlist artwork whose file is gone).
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

    /// Exports a backup to `destination` (the full file URL, whose last
    /// path component should be `BackupArchiveWriter.fileName()`).
    /// The destination directory is created if needed; the destination file
    /// itself must not already exist (the writer refuses to overwrite).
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

        // Local-track audio table: every local track the library references
        // (playlists, liked, imported tracks), keyed by videoId, with its
        // `Imported/` file when the file still exists.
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

        // Playlists: songs mapped with dedup identities; a local track with
        // no file is left out (recorded, never fatal to the export).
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
                // Local by either test: Core `Song.isLocalTrack` (a file
                // name) or the `local-` videoId prefix (`BackupSong`'s own
                // test). A local track with no file is left out (recorded,
                // never fatal) — without an identity `validated()` would
                // reject the whole manifest.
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
                // Stored as a bare file name; take the last component so a
                // stray directory prefix can never escape PlaylistArtwork/.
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

        // Audio entries: `Imported/` files only, and only when requested.
        // Streamed tracks never appear here — their audio re-downloads.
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

    // MARK: - Helpers

    /// Size of a regular file, or `nil` when it is missing / not a file.
    private static func fileSize(of fileURL: URL) -> Int64? {
        guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize
        else { return nil }
        return Int64(size)
    }

    /// Plain-language message for a writer failure (the writer's error type
    /// carries no `LocalizedError` conformance, so the facade translates).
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
