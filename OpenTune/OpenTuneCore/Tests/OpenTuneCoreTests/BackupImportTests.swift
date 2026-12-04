import Foundation
import Testing
@testable import OpenTuneCore

/// Minimal stored (uncompressed) ZIP writer for tests: local file headers +
/// central directory + end-of-central-directory record, with CRC32. Avoids
/// depending on ZIPFoundation's writer from the test target.
private func backupImportCRC32(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data {
        crc ^= UInt32(byte)
        for _ in 0..<8 {
            crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
        }
    }
    return crc ^ 0xFFFF_FFFF
}

private func backupImportStoredZip(entries: [(path: String, data: Data)]) -> Data {
    func u16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    func u32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)]
    }
    var out = Data()
    var central = Data()
    for entry in entries {
        let name = Data(entry.path.utf8)
        let crc = backupImportCRC32(entry.data)
        let offset = UInt32(out.count)
        out.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
        out.append(contentsOf: u16(20) + u16(0) + u16(0) + u16(0) + u16(0))
        out.append(contentsOf: u32(crc) + u32(UInt32(entry.data.count)) + u32(UInt32(entry.data.count)))
        out.append(contentsOf: u16(UInt16(name.count)) + u16(0))
        out.append(name)
        out.append(entry.data)
        central.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
        central.append(contentsOf: u16(20) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0))
        central.append(contentsOf: u32(crc) + u32(UInt32(entry.data.count)) + u32(UInt32(entry.data.count)))
        central.append(contentsOf: u16(UInt16(name.count)) + u16(0) + u16(0) + u16(0) + u16(0) + u32(0))
        central.append(contentsOf: u32(offset))
        central.append(name)
    }
    let cdOffset = UInt32(out.count)
    out.append(central)
    out.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
    out.append(contentsOf: u16(0) + u16(0) + u16(UInt16(entries.count)) + u16(UInt16(entries.count)))
    out.append(contentsOf: u32(UInt32(central.count)) + u32(cdOffset) + u16(0))
    return out
}

private func backupImportManifestData(
    format: String = BackupManifest.formatIdentifier,
    version: Int = BackupManifest.currentVersion,
    playlists: [BackupPlaylist] = [],
    audio: [BackupAudioEntry] = []
) -> Data {
    var manifest = BackupManifest(
        appVersion: "1.0",
        sourceDevice: BackupSourceDevice(model: "Test", osName: "iOS", osVersion: "26.1"),
        settings: BackupSettingsSnapshot(),
        playlists: playlists,
        audio: audio
    )
    manifest.format = format
    manifest.version = version
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    return try! encoder.encode(manifest)
}

private func backupImportLibraryJSON(playlists: [[String: Any]] = [], savedSongs: [[String: Any]] = []) -> Data {
    let json: [String: Any] = [
        "schemaVersion": 2, "liked": [], "savedSongs": savedSongs, "history": [], "playlists": playlists,
        "saved": [], "savedArtists": [], "downloads": [], "searches": [],
        "skips": [], "folders": [], "smartPlaylists": [], "equalizerPresets": [],
        "lyricOffsets": [:], "importedTracks": [], "songAddedDates": [:],
    ]
    return try! JSONSerialization.data(withJSONObject: json)
}

private func backupImportSettingsData() -> Data {
    try! JSONEncoder().encode(BackupSettingsSnapshot())
}

private func backupImportTempDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("backup-import-tests-\(UUID().uuidString)", isDirectory: true)
}

private func backupImportWriteZip(_ data: Data, in directory: URL) -> URL {
    try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("backup.zip")
    try! data.write(to: url)
    return url
}

private func backupImportSong(_ videoId: String) -> BackupSong {
    BackupSong(videoId: videoId, title: "Title \(videoId)", artist: "Artist", durationMs: 200_000)
}

@Test func validatorAcceptsValidBackup() throws {
    let directory = backupImportTempDirectory()
    let manifest = backupImportManifestData()
    let zip = backupImportStoredZip(entries: [
        (path: "manifest.json", data: manifest),
        (path: "settings.json", data: backupImportSettingsData()),
        (path: "library.json", data: backupImportLibraryJSON()),
    ])
    let archiveURL = backupImportWriteZip(zip, in: directory)

    let report = try BackupManifestValidator.validateArchive(at: archiveURL)

    #expect(report.isValid)
    #expect(report.fatals.isEmpty)
    #expect(report.manifest?.version == BackupManifest.currentVersion)
    #expect(report.manifest?.format == BackupManifest.formatIdentifier)

    let extracted = try BackupArchiveReader.extract(from: archiveURL, into: directory.appendingPathComponent("out"))
    let deep = BackupManifestValidator.validateExtracted(extracted)
    #expect(deep.isValid)
    #expect(deep.librarySongCount == 0)
}

@Test func validatorRejectsFutureVersion() throws {
    let directory = backupImportTempDirectory()
    let zip = backupImportStoredZip(entries: [
        (path: "manifest.json", data: backupImportManifestData(version: 99)),
        (path: "library.json", data: backupImportLibraryJSON()),
    ])
    let archiveURL = backupImportWriteZip(zip, in: directory)

    let report = try BackupManifestValidator.validateArchive(at: archiveURL)

    #expect(!report.isValid)
    #expect(report.fatals.contains { $0.code == "unsupportedVersion" })
}

@Test func validatorRejectsWrongFormat() throws {
    let directory = backupImportTempDirectory()
    let zip = backupImportStoredZip(entries: [
        (path: "manifest.json", data: backupImportManifestData(format: "not-opentune")),
        (path: "library.json", data: backupImportLibraryJSON()),
    ])
    let archiveURL = backupImportWriteZip(zip, in: directory)

    let report = try BackupManifestValidator.validateArchive(at: archiveURL)

    #expect(!report.isValid)
    #expect(report.fatals.contains { $0.code == "unknownFormat" })
}

@Test func validatorReportsMissingManifest() throws {
    let directory = backupImportTempDirectory()
    let zip = backupImportStoredZip(entries: [
        (path: "library.json", data: backupImportLibraryJSON()),
    ])
    let archiveURL = backupImportWriteZip(zip, in: directory)

    let report = try BackupManifestValidator.validateArchive(at: archiveURL)

    #expect(!report.isValid)
    #expect(report.fatals.contains { $0.code == "missingManifest" })
}

@Test func validatorFlagsOversizedEntry() throws {
    let directory = backupImportTempDirectory()
    let zip = backupImportStoredZip(entries: [
        (path: "manifest.json", data: backupImportManifestData()),
        (path: "library.json", data: backupImportLibraryJSON()),
    ])
    let archiveURL = backupImportWriteZip(zip, in: directory)
    var limits = ZipAudioArchive.Limits.default
    limits.maxEntryBytes = 10

    let report = try BackupManifestValidator.validateArchive(at: archiveURL, limits: limits)

    #expect(report.warnings.contains { $0.code == "entryOversize" && $0.entryPath == "library.json" })
    #expect(throws: BackupArchiveReader.Failure.self) {
        try BackupArchiveReader.extract(from: archiveURL, into: directory.appendingPathComponent("out"), limits: limits)
    }
}

@Test func readerSkipsPathTraversalEntries() throws {
    let directory = backupImportTempDirectory()
    let zip = backupImportStoredZip(entries: [
        (path: "manifest.json", data: backupImportManifestData()),
        (path: "settings.json", data: backupImportSettingsData()),
        (path: "library.json", data: backupImportLibraryJSON()),
        (path: "../evil.json", data: Data("x".utf8)),
        (path: "/absolute.json", data: Data("x".utf8)),
    ])
    let archiveURL = backupImportWriteZip(zip, in: directory)

    let validation = try BackupManifestValidator.validateArchive(at: archiveURL)
    #expect(validation.warnings.contains { $0.code == "unsafeEntries" })

    let extracted = try BackupArchiveReader.extract(from: archiveURL, into: directory.appendingPathComponent("out"))
    #expect(extracted.skippedUnsafe == 2)
    #expect(extracted.manifest != nil)
    #expect(FileManager.default.fileExists(atPath: extracted.libraryURL.path))
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("evil.json").path))
}

@Test func mergeDedupsByVideoIdAndIngestsLocalTracks() throws {
    let directory = backupImportTempDirectory()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    // Target library already has "Road Trip" with song "abc".
    let store = LibraryStore(directory: directory.appendingPathComponent("library"))
    let existingSong = Song(videoId: "abc", title: "Title abc", artist: "Artist", durationText: "3:20")
    let existingId = store.createPlaylist("Road Trip", description: nil, songs: [existingSong], folderId: nil)

    // Backup manifest: same playlist (same name, different source id) with
    // "abc" again, a new streamed song "def", and a bundled local track.
    let audioBytes = Data(repeating: 0xAA, count: 128)
    let audioURL = directory.appendingPathComponent("audio-local-source1.mp3")
    try audioBytes.write(to: audioURL)
    let localSong = BackupSong(
        videoId: "local-source1", title: "Local Song", artist: "Local Artist",
        durationMs: 200_000, localFileName: "local-source1.mp3",
        importedIdentity: BackupImportedIdentity(
            normalizedTitle: "local song", normalizedArtist: "local artist",
            normalizedAlbum: nil, durationSeconds: 200, byteSize: 128
        )
    )
    let backupPlaylist = BackupPlaylist(
        sourcePlaylistId: "pl-source1", name: "Road Trip",
        songs: [backupImportSong("abc"), backupImportSong("def"), localSong]
    )
    var manifest = BackupManifest(
        appVersion: "1.0",
        sourceDevice: BackupSourceDevice(model: "Test", osName: "iOS", osVersion: "26.1"),
        settings: BackupSettingsSnapshot(),
        playlists: [backupPlaylist],
        audio: [BackupAudioEntry(
            archivePath: "audio/local-source1.mp3", videoId: "local-source1",
            byteSize: 128, originalFileName: "local-source1.mp3"
        )]
    )
    let manifestData: Data = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try! encoder.encode(manifest)
    }()
    manifest = BackupManifestValidator.decodeManifest(from: manifestData)!
    let manifestURL = directory.appendingPathComponent("manifest.json")
    try manifestData.write(to: manifestURL)
    let libraryURL = directory.appendingPathComponent("library.json")
    let savedSongData = try! JSONEncoder().encode(Song(videoId: "def", title: "Title def", artist: "Artist", durationText: "3:20"))
    let savedSong = try! JSONSerialization.jsonObject(with: savedSongData) as! [String: Any]
    try backupImportLibraryJSON(savedSongs: [savedSong]).write(to: libraryURL)

    let extracted = ExtractedBackup(
        directory: directory,
        manifest: manifest,
        manifestURL: manifestURL,
        settingsURL: nil,
        libraryURL: libraryURL,
        artworkDirectory: nil,
        audioFiles: [BackupArchiveReader.ExtractedEntry(
            archivePath: "audio/local-source1.mp3", fileURL: audioURL, byteCount: 128
        )],
        artworkFiles: [],
        backupEntriesFound: 3,
        skippedUnsupported: 0,
        skippedUnsafe: 0,
        skippedOversize: 0,
        failedEntries: [],
        totalExpandedBytes: 128
    )

    let report = BackupImporter.`import`(from: extracted, into: store, mode: .merge)

    #expect(!report.cancelled)
    #expect(report.playlistsCreated == 0)
    #expect(report.playlistsMerged == 1)
    #expect(report.songsSkippedDuplicate == 1)
    #expect(report.localTracksIngested == 1)
    #expect(report.savedSongsAdded == 1)
    #expect(report.playlistIdMapping["pl-source1"] == existingId)

    let merged = store.snapshot().playlists.first { $0.id == existingId }!
    #expect(merged.songs.map(\.videoId).filter { $0 == "abc" }.count == 1)
    #expect(merged.songs.contains { $0.videoId == "def" })
    let ingested = merged.songs.first { $0.videoId.hasPrefix("local-") && $0.videoId != "local-source1" }
    #expect(ingested != nil)
    #expect(ingested?.localFileName?.hasPrefix("local-") == true)
    #expect(store.snapshot().importedTracks.contains { $0.videoId == ingested?.videoId })
    #expect(store.savedSongs.map(\.videoId) == ["def"])

    // A second merge of the same backup adds nothing: same-name dedup plus
    // videoId dedup make the import idempotent.
    let second = BackupImporter.`import`(from: extracted, into: store, mode: .merge)
    #expect(second.playlistsCreated == 0)
    #expect(second.songsAdded == 0)
    #expect(second.localTracksIngested == 0)
    #expect(second.savedSongsAdded == 0)
    #expect(store.snapshot().playlists.count == 1)
    #expect(store.snapshot().playlists.first { $0.id == existingId }!.songs.count == 3)
}

@Test func replaceQuarantinesCurrentLibrary() throws {
    let directory = backupImportTempDirectory()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let store = LibraryStore(directory: directory.appendingPathComponent("library"))
    _ = store.createPlaylist("Old Playlist", description: nil, songs: [], folderId: nil)
    store.flushSync()
    #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("library/library.json").path))

    // Backup library document with a different playlist.
    let backupPlaylistJSON: [String: Any] = [
        "id": "pl-backup", "name": "New Playlist", "songs": [] as [[String: Any]],
        "createdAt": Date().timeIntervalSince1970,
    ]
    let manifest = BackupManifestValidator.decodeManifest(from: backupImportManifestData())!
    let manifestURL = directory.appendingPathComponent("manifest.json")
    try backupImportManifestData().write(to: manifestURL)
    let libraryURL = directory.appendingPathComponent("library.json")
    try backupImportLibraryJSON(playlists: [backupPlaylistJSON]).write(to: libraryURL)

    let extracted = ExtractedBackup(
        directory: directory,
        manifest: manifest,
        manifestURL: manifestURL,
        settingsURL: nil,
        libraryURL: libraryURL,
        artworkDirectory: nil,
        audioFiles: [],
        artworkFiles: [],
        backupEntriesFound: 2,
        skippedUnsupported: 0,
        skippedUnsafe: 0,
        skippedOversize: 0,
        failedEntries: [],
        totalExpandedBytes: 0
    )

    let report = BackupImporter.`import`(from: extracted, into: store, mode: .replace)

    #expect(!report.cancelled)
    #expect(report.quarantinedLibraryURL != nil)
    #expect(FileManager.default.fileExists(atPath: report.quarantinedLibraryURL!.path))
    #expect(report.quarantinedLibraryURL!.lastPathComponent.hasPrefix("library.json.corrupt-"))
    let playlists = store.snapshot().playlists
    #expect(playlists.count == 1)
    #expect(playlists.first?.name == "New Playlist")
    #expect(report.playlistIdMapping["pl-backup"] == "pl-backup")
}
