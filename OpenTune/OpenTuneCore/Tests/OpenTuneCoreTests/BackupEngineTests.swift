import Foundation
import Testing
import ZIPFoundation
@testable import OpenTuneCore

/// Engine tests for the Backup & Restore launch slice:
/// manifest encode/decode round-trip + validation, settings-snapshot
/// clamping, and archive creation via ZIPFoundation.
struct BackupEngineTests {

    private func sampleManifest() -> BackupManifest {
        let song = Song(
            videoId: "dQw4w9WgXcQ",
            title: "Never Gonna Give You Up",
            artist: "Rick Astley",
            thumbnailUrl: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg",
            durationText: "3:33",
            albumName: "Whenever You Need Somebody",
            isVideo: true,
            releaseYear: 1987
        )
        let local = Song(
            videoId: "local-12345678",
            title: "  My  Song ",
            artist: "Local Artist",
            durationText: "2:05",
            localFileName: "my-song.mp3"
        )
        let playlist = BackupPlaylist(
            sourcePlaylistId: "a1b2c3d4",
            name: "Favourites",
            description: "Test playlist",
            folder: BackupPlaylistFolder(id: "f1", name: "Mood"),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            songs: [
                BackupSong(song, isrc: "GBARL8700001"),
                BackupSong(local, importedIdentity: BackupImportedIdentity.make(for: local, byteSize: 4096)),
            ],
            artworkEntry: "artwork/a1b2c3d4.jpg",
            artworkByteSize: 1234
        )
        return BackupManifest(
            appVersion: "1.0",
            exportedAt: Date(timeIntervalSince1970: 1_730_000_000),
            sourceDevice: BackupSourceDevice(model: "iPhone 13 Pro", osName: "iOS", osVersion: "26.1"),
            settings: BackupSettingsSnapshot(
                playback: BackupSettingsSnapshot.Playback(speed: 1.5, repeatMode: .all),
                sing: BackupSettingsSnapshot.Sing(vocalLevel: 0.8)
            ),
            playlists: [playlist],
            audio: [BackupAudioEntry(archivePath: "audio/local-12345678.mp3", videoId: "local-12345678", byteSize: 4096, originalFileName: "my-song.mp3")]
        )
    }

    private func roundTrip(_ manifest: BackupManifest) throws -> BackupManifest {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupManifest.self, from: data)
    }

    // MARK: - Manifest

    @Test func manifestRoundTripPreservesPayload() throws {
        let manifest = sampleManifest()
        let decoded = try roundTrip(manifest)
        #expect(decoded.format == BackupManifest.formatIdentifier)
        #expect(decoded.version == BackupManifest.currentVersion)
        #expect(decoded.appVersion == "1.0")
        #expect(decoded.sourceDevice.model == "iPhone 13 Pro")
        #expect(decoded.playlists.count == 1)
        let playlist = decoded.playlists[0]
        #expect(playlist.sourcePlaylistId == "a1b2c3d4")
        #expect(playlist.folder?.name == "Mood")
        #expect(playlist.songs.count == 2)
        let streamed = playlist.songs[0]
        #expect(streamed.videoId == "dQw4w9WgXcQ")
        #expect(streamed.isrc == "GBARL8700001")
        #expect(streamed.durationMs == 213_000)
        #expect(streamed.thumbnailUrl == "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")
        let local = playlist.songs[1]
        #expect(local.isLocalTrack)
        #expect(local.importedIdentity?.normalizedTitle == "my song")
        #expect(local.importedIdentity?.durationSeconds == 125)
        #expect(local.importedIdentity?.byteSize == 4096)
        #expect(decoded.includesAudio)
        #expect(decoded.audio[0].archivePath == "audio/local-12345678.mp3")
        #expect(decoded.settings.playback.speed == 1.5)
        #expect(decoded.settings.playback.repeatMode == .all)
        #expect(decoded.settings.sing.vocalLevel == 0.8)
        try decoded.validated()
    }

    @Test func manifestToleratesUnknownFields() throws {
        let json = """
        {
          "format": "opentune.backup",
          "version": 1,
          "appVersion": "9.9",
          "exportedAt": "2026-12-01T08:51:00Z",
          "sourceDevice": {"model": "iPhone", "osName": "iOS", "osVersion": "26.1", "futureField": true},
          "settings": {"playback": {"speed": 1.25, "brandNewSetting": "x"}, "futureGroup": {}},
          "playlists": [],
          "audio": [],
          "futureTopLevel": [1, 2, 3]
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(BackupManifest.self, from: json)
        #expect(manifest.appVersion == "9.9")
        #expect(manifest.settings.playback.speed == 1.25)
        try manifest.validated()
    }

    @Test func manifestValidationRejectsBadFormatAndVersion() {
        var badFormat = sampleManifest()
        badFormat.format = "something.else"
        #expect(throws: BackupManifestError.self) { try badFormat.validated() }

        var future = sampleManifest()
        future.version = 2
        #expect(throws: BackupManifestError.self) { try future.validated() }
    }

    @Test func manifestValidationRequiresLocalTrackIdentity() {
        let local = Song(videoId: "local-abcdef12", title: "No Identity", artist: "X", localFileName: "x.mp3")
        var manifest = sampleManifest()
        manifest.playlists = [BackupPlaylist(sourcePlaylistId: "p1", name: "P", songs: [BackupSong(local)])]
        manifest.audio = []
        #expect(throws: BackupManifestError.self) { try manifest.validated() }
    }

    // MARK: - Settings snapshot

    @Test func snapshotClampsNumericsAndValidatesEnums() throws {
        let json = """
        {
          "playback": {"speed": 5.0, "repeatMode": "sideways", "shuffleMode": "intelligent", "stereoBalance": -3.0, "background": "artwork"},
          "sing": {"vocalLevel": -0.5},
          "appearance": {"colorScheme": "neon", "motionArtwork": "loops"},
          "lyrics": {"fontSize": "large", "translationEngine": "apple"},
          "haptics": {"audioReactiveStrength": "strong"},
          "general": {"language": "en", "startupTab": "library"},
          "library": {"layoutGrid": true, "sortField": "title"},
          "privacy": {"recordHistory": false},
          "dj": {"showExplanations": true},
          "equalizer": {"preampDb": 99.0, "bands": [0.0, 20.0, -20.0]}
        }
        """.data(using: .utf8)!
        let snapshot = try JSONDecoder().decode(BackupSettingsSnapshot.self, from: json)
        #expect(snapshot.playback.speed == 2.0)
        #expect(snapshot.playback.repeatMode == nil)
        #expect(snapshot.playback.shuffleMode == .intelligent)
        #expect(snapshot.playback.stereoBalance == -1.0)
        #expect(snapshot.playback.background == "artwork")
        #expect(snapshot.sing.vocalLevel == 0.0)
        #expect(snapshot.appearance.colorScheme == nil)
        #expect(snapshot.appearance.motionArtwork == "loops")
        #expect(snapshot.lyrics.fontSize == "large")
        #expect(snapshot.lyrics.translationEngine == "apple")
        #expect(snapshot.haptics.audioReactiveStrength == "strong")
        #expect(snapshot.general.language == "en")
        #expect(snapshot.general.startupTab == "library")
        #expect(snapshot.library.layoutGrid == true)
        #expect(snapshot.library.sortField == "title")
        #expect(snapshot.privacy.recordHistory == false)
        #expect(snapshot.dj.showExplanations == true)
        // The excluded `player.eq*` keys are ignored: no equalizer group exists.
    }

    /// The old unshipped schema mistyped three fields (`playback.background`
    /// as `Bool`, `lyrics.fontSize` and `haptics.audioReactiveStrength` as
    /// numbers). A backup carrying the old types must still restore
    /// everything else — the mistyped values drop to `nil`, nothing fails.
    @Test func snapshotToleratesOldMistypedValues() throws {
        let json = """
        {
          "playback": {"background": true, "speed": 1.0},
          "lyrics": {"fontSize": 17.0},
          "haptics": {"audioReactiveStrength": 0.8, "musicEnabled": true}
        }
        """.data(using: .utf8)!
        let snapshot = try JSONDecoder().decode(BackupSettingsSnapshot.self, from: json)
        #expect(snapshot.playback.background == nil)
        #expect(snapshot.playback.speed == 1.0)
        #expect(snapshot.lyrics.fontSize == nil)
        #expect(snapshot.haptics.audioReactiveStrength == nil)
        #expect(snapshot.haptics.musicEnabled == true)
    }

    @Test func snapshotRoundTripsFileBackedGroups() throws {
        var preferences = IntelligentDownloadPreferences()
        preferences.isEnabled = true
        preferences.selectedPlaylistIds = ["pl-1234"]
        let snapshot = BackupSettingsSnapshot(
            intelligentDownloads: preferences,
            musicMemoryEnabled: true,
            openShareBackgroundSyncEnabled: false,
            sectionRepeat: ["vid-1": SavedRepeatSections(sections: [])]
        )
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(BackupSettingsSnapshot.self, from: data)
        #expect(decoded.intelligentDownloads?.isEnabled == true)
        #expect(decoded.intelligentDownloads?.selectedPlaylistIds == ["pl-1234"])
        #expect(decoded.musicMemoryEnabled == true)
        #expect(decoded.openShareBackgroundSyncEnabled == false)
        #expect(decoded.sectionRepeat?["vid-1"]?.sections.isEmpty == true)
    }

    @Test func snapshotDropsNonHttpsThumbnails() {
        let fileThumb = Song(videoId: "v1", title: "T", artist: "A", thumbnailUrl: "file:///tmp/art.jpg")
        #expect(BackupSong(fileThumb).thumbnailUrl == nil)
        let httpThumb = Song(videoId: "v2", title: "T", artist: "A", thumbnailUrl: "http://example.com/a.jpg")
        #expect(BackupSong(httpThumb).thumbnailUrl == nil)
        let httpsThumb = Song(videoId: "v3", title: "T", artist: "A", thumbnailUrl: "https://example.com/a.jpg")
        #expect(BackupSong(httpsThumb).thumbnailUrl == "https://example.com/a.jpg")
    }

    @Test func importedIdentityOnlyForLocalTracks() {
        let streamed = Song(videoId: "abc", title: "T", artist: "A")
        #expect(BackupImportedIdentity.make(for: streamed, byteSize: 100) == nil)
        let local = Song(videoId: "local-1", title: "  Hello   World ", artist: "  Some  Artist ", localFileName: "h.mp3")
        let identity = BackupImportedIdentity.make(for: local, byteSize: 100)
        #expect(identity?.normalizedTitle == "hello world")
        #expect(identity?.normalizedArtist == "some artist")
    }

    // MARK: - Archive writer

    @Test func archiveFileNameFormat() {
        let epoch = Date(timeIntervalSince1970: 0)
        #expect(BackupArchiveWriter.fileName(for: epoch) == "OpenTune-Backup-1970-01-01-0000.zip")
        let name = BackupArchiveWriter.fileName(for: Date(timeIntervalSince1970: 1_796_115_060))
        #expect(name == "OpenTune-Backup-2026-12-01-0851.zip")
    }

    @Test func writerCreatesReadableArchive() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        // Fake artwork + audio payloads on disk.
        let artworkURL = temp.appendingPathComponent("a1b2c3d4.jpg")
        try Data(repeating: 0xFF, count: 1234).write(to: artworkURL)
        let audioURL = temp.appendingPathComponent("my-song.mp3")
        try Data(repeating: 0x11, count: 4096).write(to: audioURL)

        let manifest = sampleManifest()
        let libraryData = #"{"schemaVersion":2,"playlists":[]}"#.data(using: .utf8)!
        let archiveURL = try BackupArchiveWriter.write(
            BackupArchiveWriter.Input(
                manifest: manifest,
                libraryData: libraryData,
                artworkFiles: [BackupArchiveWriter.ArtworkFile(archivePath: "artwork/a1b2c3d4.jpg", fileURL: artworkURL)],
                audioFiles: [BackupArchiveWriter.AudioFile(archivePath: "audio/local-12345678.mp3", fileURL: audioURL, videoId: "local-12345678")]
            ),
            to: temp
        )
        #expect(archiveURL.lastPathComponent.hasPrefix("OpenTune-Backup-"))
        #expect(archiveURL.pathExtension == "zip")

        guard let archive = try? Archive(url: archiveURL, accessMode: .read) else {
            Issue.record("created archive could not be opened for reading")
            return
        }
        let paths = archive.map { $0.path }
        #expect(paths.contains("manifest.json"))
        #expect(paths.contains("settings.json"))
        #expect(paths.contains("library.json"))
        #expect(paths.contains("artwork/a1b2c3d4.jpg"))
        #expect(paths.contains("audio/local-12345678.mp3"))

        // The stored manifest decodes and validates.
        guard let manifestEntry = archive["manifest.json"] else {
            Issue.record("manifest.json missing from archive")
            return
        }
        let extracted = temp.appendingPathComponent("manifest-out.json")
        _ = try archive.extract(manifestEntry, to: extracted)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stored = try decoder.decode(BackupManifest.self, from: Data(contentsOf: extracted))
        #expect(stored.playlists[0].sourcePlaylistId == "a1b2c3d4")
        try stored.validated()
    }

    @Test func writerRefusesAudioNotInManifest() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let audioURL = temp.appendingPathComponent("stray.mp3")
        try Data(repeating: 0x11, count: 100).write(to: audioURL)
        var manifest = sampleManifest()
        manifest.audio = []
        #expect(throws: BackupArchiveWriter.BackupArchiveError.self) {
            try BackupArchiveWriter.write(
                BackupArchiveWriter.Input(
                    manifest: manifest,
                    libraryData: Data(),
                    audioFiles: [BackupArchiveWriter.AudioFile(archivePath: "audio/stray.mp3", fileURL: audioURL, videoId: "stray")]
                ),
                to: temp
            )
        }
        // No partial archive left behind.
        let leftovers = (try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? []
        #expect(leftovers.filter { $0.pathExtension == "zip" }.isEmpty)
    }

    @Test func writerEnforcesTotalCap() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        var limits = BackupArchiveWriter.Limits.default
        limits.maxTotalBytes = 10
        #expect(throws: BackupArchiveWriter.BackupArchiveError.self) {
            try BackupArchiveWriter.write(
                BackupArchiveWriter.Input(manifest: sampleManifest(), libraryData: Data(repeating: 0, count: 100)),
                to: temp,
                limits: limits
            )
        }
    }

    // MARK: - Exporter

    private func exporterStore(in temp: URL) throws -> LibraryStore {
        let store = LibraryStore(directory: temp.appendingPathComponent("library", isDirectory: true))
        let imported = store.directory.appendingPathComponent("Imported", isDirectory: true)
        try FileManager.default.createDirectory(at: imported, withIntermediateDirectories: true)
        let artwork = store.directory.appendingPathComponent("PlaylistArtwork", isDirectory: true)
        try FileManager.default.createDirectory(at: artwork, withIntermediateDirectories: true)
        return store
    }

    private func exporterManifest(from archiveURL: URL, in temp: URL) throws -> BackupManifest {
        guard let archive = try? Archive(url: archiveURL, accessMode: .read),
              let entry = archive["manifest.json"] else {
            Issue.record("created archive could not be opened or has no manifest")
            throw BackupManifestError.invalidEntry("no manifest")
        }
        let out = temp.appendingPathComponent("exporter-manifest.json")
        _ = try archive.extract(entry, to: out)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupManifest.self, from: Data(contentsOf: out))
    }

    @Test func exporterWritesMetadataOnlyBackup() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupExporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let store = try exporterStore(in: temp)
        let audioData = Data(repeating: 0x22, count: 2048)
        try audioData.write(to: store.directory.appendingPathComponent("Imported/my-song.mp3"))
        try Data(repeating: 0xFF, count: 512).write(to: store.directory.appendingPathComponent("PlaylistArtwork/cover.jpg"))
        let streamed = Song(videoId: "dQw4w9WgXcQ", title: "Streamed", artist: "A", durationText: "3:33")
        let local = Song(videoId: "local-12345678", title: "Local", artist: "B", durationText: "2:05", localFileName: "my-song.mp3")
        let playlistId = store.createPlaylist("Mixed", description: nil, songs: [streamed, local], folderId: nil)
        store.setPlaylistArtwork(playlistId, path: "cover.jpg")

        let destination = temp.appendingPathComponent(BackupArchiveWriter.fileName())
        let report = try BackupExporter.export(
            settings: BackupSettingsSnapshot(playback: BackupSettingsSnapshot.Playback(background: "artwork")),
            libraryData: store.exportBackup(),
            from: store,
            to: destination,
            options: BackupExporter.Options(includeAudio: false, appVersion: "1.0")
        )
        #expect(report.playlistCount == 1)
        #expect(report.audioFileCount == 0)
        #expect(report.skippedLocalTracks.isEmpty)
        #expect(report.archiveURL == destination)

        guard let archive = try? Archive(url: destination, accessMode: .read) else {
            Issue.record("created archive could not be opened for reading")
            return
        }
        let paths = archive.map { $0.path }
        #expect(paths.contains("manifest.json"))
        #expect(paths.contains("settings.json"))
        #expect(paths.contains("library.json"))
        #expect(paths.contains("artwork/\(playlistId).jpg"))
        #expect(!paths.contains { $0.hasPrefix("audio/") })

        let manifest = try exporterManifest(from: destination, in: temp)
        try manifest.validated()
        #expect(manifest.audio.isEmpty)
        #expect(manifest.playlists.count == 1)
        #expect(manifest.playlists[0].songs.count == 2)
        #expect(manifest.playlists[0].artworkEntry == "artwork/\(playlistId).jpg")
        #expect(manifest.playlists[0].songs[1].importedIdentity?.byteSize == 2048)
        #expect(manifest.settings.playback.background == "artwork")
    }

    @Test func exporterBundlesImportedAudioOnly() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupExporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let store = try exporterStore(in: temp)
        try Data(repeating: 0x33, count: 1024).write(to: store.directory.appendingPathComponent("Imported/my-song.mp3"))
        let streamed = Song(videoId: "dQw4w9WgXcQ", title: "Streamed", artist: "A", durationText: "3:33")
        let local = Song(videoId: "local-12345678", title: "Local", artist: "B", durationText: "2:05", localFileName: "my-song.mp3")
        _ = store.createPlaylist("Mixed", description: nil, songs: [streamed, local], folderId: nil)

        let destination = temp.appendingPathComponent(BackupArchiveWriter.fileName())
        let report = try BackupExporter.export(
            settings: BackupSettingsSnapshot(),
            libraryData: store.exportBackup(),
            from: store,
            to: destination,
            options: BackupExporter.Options(includeAudio: true, appVersion: "1.0")
        )
        #expect(report.audioFileCount == 1)
        let manifest = try exporterManifest(from: destination, in: temp)
        try manifest.validated()
        #expect(manifest.audio.count == 1)
        #expect(manifest.audio[0].videoId == "local-12345678")
        #expect(manifest.audio[0].archivePath == "audio/local-12345678.mp3")
        #expect(manifest.audio[0].byteSize == 1024)
    }

    @Test func exporterSkipsLocalTrackWithoutFile() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupExporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let store = try exporterStore(in: temp)
        // No Imported/ file for this track: the export must still succeed.
        let local = Song(videoId: "local-deadbeef", title: "Gone", artist: "B", durationText: "1:00", localFileName: "gone.mp3")
        _ = store.createPlaylist("Broken", description: nil, songs: [local], folderId: nil)

        let destination = temp.appendingPathComponent(BackupArchiveWriter.fileName())
        let report = try BackupExporter.export(
            settings: BackupSettingsSnapshot(),
            libraryData: store.exportBackup(),
            from: store,
            to: destination,
            options: BackupExporter.Options(includeAudio: true, appVersion: "1.0")
        )
        #expect(report.skippedLocalTracks == ["Gone"])
        let manifest = try exporterManifest(from: destination, in: temp)
        try manifest.validated()
        #expect(manifest.playlists[0].songs.isEmpty)
        #expect(manifest.audio.isEmpty)
    }

    @Test func exporterHonoursCancellation() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupExporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let store = try exporterStore(in: temp)
        #expect(throws: BackupExporter.Failure.self) {
            try BackupExporter.export(
                settings: BackupSettingsSnapshot(),
                libraryData: store.exportBackup(),
                from: store,
                to: temp.appendingPathComponent(BackupArchiveWriter.fileName()),
                options: BackupExporter.Options(appVersion: "1.0"),
                shouldCancel: { true }
            )
        }
    }
}
