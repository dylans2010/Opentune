import AVFoundation
import Foundation
import OpenTuneCore
import UIKit
import os

@MainActor
final class Library: ObservableObject {
    @Published private(set) var liked: [Song] = []
    @Published private(set) var savedSongs: [Song] = []
    @Published private(set) var recent: [Song] = []
    @Published private(set) var historyCount = 0
    @Published private(set) var playlists: [LocalPlaylist] = []
    @Published private(set) var saved: [SavedCollection] = []
    @Published private(set) var savedArtists: [SavedArtist] = []
    @Published private(set) var downloads: [DownloadedSong] = []
    @Published private(set) var searches: [String] = []
    @Published private(set) var folders: [PlaylistFolder] = []
    @Published private(set) var equalizerPresets: [EqualizerPreset] = []
    @Published private(set) var importedTracks: [Song] = []
    @Published private(set) var allLibrarySongs: [Song] = []
    @Published private(set) var automaticCollections: [AutomaticCollection] = []
    @Published private(set) var intelligentMixes: [IntelligentMix] = []
    @Published private(set) var recommendedSongs: [Song] = []
    @Published private(set) var loadingRecommendations = false
    @Published private(set) var listeningStats: ListeningStats = .empty

    @Published private(set) var downloading: [String: Double] = [:]

    private(set) var likedIds: Set<String> = []
    private(set) var savedSongIds: Set<String> = []
    private(set) var downloadedIds: Set<String> = []
    private(set) var playCounts: [String: Int] = [:]
    private(set) var lastPlayedDates: [String: Date] = [:]
    private(set) var addedDates: [String: Date] = [:]
    private var playlistsById: [String: LocalPlaylist] = [:]
    private var offlineFilesById: [String: (url: URL, loudnessDb: Double?)] = [:]
    private(set) var revision = 0
    private(set) var offlineRevision = 0
    private var derivedRefreshTask: Task<Void, Never>?

    private let store: LibraryStore
    private let importedDirectory: URL
    private let importedArtworkDirectory: URL
    private let playlistArtworkDirectory: URL
    let downloadManager: DownloadManager
    private var cachedFreshCandidates: [Song] = []
    private var cachedPersonalizedMixes: [IntelligentMix] = []
    private var lastPersonalizedRefresh: Date?
    /// Device-local record of which download requested each file. Downloads are
    /// physical, per-device assets, so this file never syncs.
    private var downloadAssociations = DownloadAssociationRegistry()
    private let downloadAssociationsURL: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenTune", isDirectory: true)
        store = LibraryStore(directory: dir)
        DownloadManager.registerPrimaryStore(store)
        importedDirectory = dir.appendingPathComponent("Imported", isDirectory: true)
        importedArtworkDirectory = importedDirectory.appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: importedDirectory, withIntermediateDirectories: true)
        playlistArtworkDirectory = dir.appendingPathComponent("PlaylistArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: importedArtworkDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: playlistArtworkDirectory, withIntermediateDirectories: true)
        downloadAssociationsURL = dir.appendingPathComponent("download-associations.json")
        downloadAssociations = DownloadAssociationRegistry.load(from: downloadAssociationsURL)

        downloadManager = DownloadManager.instance(for: store)
        refresh(derivedDelay: .milliseconds(80), triggerSpotlight: false)
        adoptLegacyDownloadOwnership()
        DownloadProgressObserver.shared.attach(library: self, manager: downloadManager)

        Task(priority: .utility) { [weak self] in
            if let cached = await DiscoveryCache.shared.loadSnapshot(allowStale: true) {
                guard let self else { return }
                self.cachedPersonalizedMixes = cached.snapshot.mixes
                self.cachedFreshCandidates = cached.snapshot.freshCandidates
                if self.recommendedSongs.isEmpty {
                    self.recommendedSongs = cached.snapshot.recommendedSongs
                }
                if self.intelligentMixes.isEmpty {
                    self.intelligentMixes = cached.snapshot.mergedMixes
                }
                if cached.isFresh {
                    self.lastPersonalizedRefresh = Date()
                }
            }
        }

        Task(priority: .utility) { [downloadManager] in
            await downloadManager.setAutomaticGate(IntelligentDownloadCoordinator.automaticGate)
            await downloadManager.start()
        }

        Task {
            await NetworkMonitor.shared.start()
        }
    }

    func handleDownloadTerminalState(_ job: DownloadJob) {
        refresh()
        IntelligentDownloadCoordinator.shared.noteTerminal(job)
    }

    func flushPersistence() {
        store.flushSync()
    }

    func isLiked(_ song: Song) -> Bool { likedIds.contains(song.videoId) }

    func toggleLike(_ song: Song) {
        let liked = store.toggleLike(song)
        ListeningEventBus.shared.publish(.likeChanged(song: song, liked: liked, at: Date()))
        refresh()
    }

    func isSavedSong(_ song: Song) -> Bool { savedSongIds.contains(song.videoId) }

    func toggleSavedSong(_ song: Song) {
        store.toggleSavedSong(song)
        refresh()
    }

    static let recordHistoryKey = "privacy.recordHistory"
    var isRecordingHistory: Bool {
        UserDefaults.standard.object(forKey: Self.recordHistoryKey) as? Bool ?? true
    }

    func recordPlay(_ song: Song, durationListenedMs: Int64? = nil, completed: Bool? = nil) {
        guard isRecordingHistory else { return }
        store.recordPlay(song, durationListenedMs: durationListenedMs, completed: completed)
        refresh()
    }

    func recordSkip(_ song: Song, at positionMs: Int64) {
        guard isRecordingHistory else { return }
        store.recordSkip(song, at: positionMs)
        refresh()
    }

    func playCount(for videoId: String) -> Int {
        playCounts[videoId] ?? 0
    }

    func dateAdded(for videoId: String) -> Date? {
        addedDates[videoId]
    }

    var intelligenceStore: LibraryStore { store }

    /// Catalog candidates discovered for personalization, refreshed in the
    /// background. Read-only: discovery rows only ever rank these, never
    /// invent tracks.
    var personalizedFreshCandidates: [Song] { cachedFreshCandidates }

    func clearHistory() {
        store.clearHistory()
        ListeningEventBus.shared.publish(.historyCleared(at: Date()))
        refresh()
    }

    var history: [PlayRecord] { store.history }

    @discardableResult
    func createPlaylist(_ name: String, with song: Song? = nil) -> String {
        // Never make a second playlist that is identical to one that already
        // exists: repeated sync/transfer work used to produce exact copies.
        if let song,
           let existing = playlists.first(where: {
               $0.identitySignature == PlaylistIdentity.signature(name: name, songIds: [song.videoId])
           }) {
            return existing.id
        }
        let id = store.createPlaylist(name)
        if let song { store.addToPlaylist(id, song) }
        refresh()
        return id
    }

    /// Repairs a library that accumulated the same playlist more than once
    /// (device sync and account sync could each insert their own copy of a
    /// playlist the other device had already created). Keeps one complete
    /// copy per playlist, deletes the rest and their unused artwork, and
    /// returns `true` when anything was removed.
    ///
    /// Runs on every app start and is idempotent: when there is nothing to
    /// repair it only walks the playlist list once.
    @discardableResult
    func hasMultipleSamePlaylists() -> Bool {
        let removed = store.removeDuplicatePlaylists()
        guard !removed.isEmpty else { return false }
        for playlist in removed {
            removePlaylistArtworkIfUnused(playlist.customArtworkPath)
        }
        refresh()
        return true
    }

    func renamePlaylist(_ id: String, to name: String) {
        store.renamePlaylist(id, to: name)
        refresh()
    }

    func deletePlaylist(_ id: String) {
        let artwork = playlist(id)?.customArtworkPath
        store.deletePlaylist(id)
        removePlaylistArtworkIfUnused(artwork)
        refresh()
    }

    // MARK: - Account sync

    /// Applies a playlist received from the account cloud. Newer `updatedAt`
    /// wins, so an unseen remote copy never replaces a later local edit.
    func applyCloudPlaylist(_ playlist: LocalPlaylist) {
        if store.upsertCloudPlaylist(playlist) {
            refresh()
        }
    }

    /// Applies a playlist deletion confirmed by the server.
    func applyCloudPlaylistDeletion(_ id: String) {
        guard playlist(id) != nil else { return }
        deletePlaylist(id)
    }

    @discardableResult
    func duplicatePlaylist(_ id: String, newName: String? = nil) -> String? {
        let copyId = store.duplicatePlaylist(id, newName: newName)
        refresh()
        return copyId
    }

    func setPlaylistDescription(_ id: String, description: String?) {
        store.setPlaylistDescription(id, description: description)
        refresh()
    }

    func duplicateTracks(in playlistId: String) -> [Song] {
        store.duplicateTracks(in: playlistId)
    }

    func removeDuplicateTracks(in playlistId: String) {
        guard let p = playlist(playlistId) else { return }
        var seen = Set<String>()
        let unique = p.songs.filter { seen.insert($0.videoId).inserted }
        guard unique.count != p.songs.count else { return }
        store.reorderPlaylist(playlistId, unique)
        refresh()
    }

    func setPlaylistArtwork(_ id: String, imageData: Data?) throws {
        let previous = playlist(id)?.customArtworkPath
        var newPath: String?
        if let imageData, !imageData.isEmpty {
            let url = playlistArtworkDirectory.appendingPathComponent("\(id)-\(Int(Date().timeIntervalSince1970)).jpg")
            try imageData.write(to: url, options: .atomic)
            newPath = url.lastPathComponent
        }
        store.setPlaylistArtwork(id, path: newPath)
        if previous != newPath { removePlaylistArtworkIfUnused(previous) }
        refresh()
    }

    private func removePlaylistArtworkIfUnused(_ name: String?) {
        guard let name, !name.isEmpty, !store.playlists.contains(where: { $0.customArtworkPath == name }) else { return }
        try? FileManager.default.removeItem(at: playlistArtworkDirectory.appendingPathComponent((name as NSString).lastPathComponent))
    }

    nonisolated static func customArtworkURL(for playlist: LocalPlaylist) -> URL? {
        guard let name = playlist.customArtworkPath, !name.isEmpty else { return nil }
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenTune/PlaylistArtwork", isDirectory: true)
            .appendingPathComponent((name as NSString).lastPathComponent)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var duplicateSongGroups: [[Song]] { store.duplicateSongGroups() }

    func lastPlayed(for videoId: String) -> Date? {
        lastPlayedDates[videoId]
    }

    @discardableResult
    func add(_ song: Song, to playlist: String) -> Bool {
        let added = store.addToPlaylist(playlist, song)
        refresh()
        return added
    }

    func remove(_ videoId: String, from playlist: String) {
        store.removeFromPlaylist(playlist, videoId: videoId)
        refresh()
    }

    func reorder(_ playlist: String, _ songs: [Song]) {
        store.reorderPlaylist(playlist, songs)
        refresh()
    }

    func playlist(_ id: String) -> LocalPlaylist? { playlistsById[id] }

    @discardableResult
    func add(_ songs: [Song], to playlist: String) -> Int {
        let added = store.addToPlaylist(playlist, songs: songs)
        refresh()
        return added
    }

    func remove(_ videoIds: some Sequence<String>, from playlist: String) {
        store.removeFromPlaylist(playlist, videoIds: Set(videoIds))
        refresh()
    }

    @discardableResult
    func createPlaylist(_ name: String, description: String? = nil, songs: [Song]) -> String {
        var seen = Set<String>()
        let unique = songs.filter { seen.insert($0.videoId).inserted }
        let id = store.createPlaylist(name, description: description, songs: unique, folderId: nil, transferID: nil)
        refresh()
        return id
    }

    func unlike(_ songs: [Song]) {
        let ids = Set(songs.map(\.videoId)).intersection(likedIds)
        guard !ids.isEmpty else { return }
        store.unlike(videoIds: ids)
        refresh()
    }

    func removeAutomaticDownloads(_ ids: [String]) {
        store.removeDownloads(videoIds: Set(ids), automaticOnly: true)
        refresh()
    }

    func removeDownloads(_ videoIds: [String]) {
        guard !videoIds.isEmpty else { return }
        store.removeDownloads(videoIds: Set(videoIds))
        downloadAssociations.prune(to: downloadedIds.subtracting(videoIds))
        saveDownloadAssociations()
        refresh()
        IntelligentDownloadCoordinator.shared.noteRemovedDownloads(videoIds)
        Task { await downloadManager.cancelAndRemove(videoIds) }
    }

    @discardableResult
    func createFolder(_ name: String) -> String {
        let id = store.createFolder(name)
        refresh()
        return id
    }

    func renameFolder(_ id: String, to name: String) {
        store.renameFolder(id, to: name)
        refresh()
    }

    func deleteFolder(_ id: String) {
        store.deleteFolder(id)
        refresh()
    }

    func movePlaylist(_ playlistId: String, toFolder folderId: String?) {
        store.movePlaylist(playlistId, toFolder: folderId)
        refresh()
    }

    func setPlaylistPinned(_ playlistId: String, isPinned: Bool) {
        store.setPlaylistPinned(playlistId, isPinned: isPinned)
        refresh()
    }

    func isSaved(_ browseId: String) -> Bool { saved.contains { $0.browseId == browseId } }

    func toggleSaved(_ item: SavedCollection) {
        store.toggleSaved(item)
        refresh()
    }

    func isSavedArtist(_ browseId: String) -> Bool { savedArtists.contains { $0.browseId == browseId } }

    func toggleSavedArtist(_ artist: SavedArtist) {
        store.toggleSavedArtist(artist)
        refresh()
    }

    func isDownloaded(_ song: Song) -> Bool { downloadedIds.contains(song.videoId) }

    func offline(_ videoId: String) -> (url: URL, loudnessDb: Double?)? {
        guard let candidate = offlineFilesById[videoId] else { return nil }
        guard FileManager.default.fileExists(atPath: candidate.url.path) else {
            return nil
        }
        return candidate
    }

    func download(_ song: Song) {
        guard !song.isLocalTrack, !isDownloaded(song) else { return }
        recordDownloadOwner(.song(song.videoId), videoIds: [song.videoId])
        IntelligentDownloadCoordinator.shared.noteManualDownloads([song.videoId])
        Task { await downloadManager.enqueue(song) }
    }

    func pauseDownload(_ videoId: String) {
        Task { await downloadManager.pause(videoId) }
    }

    func resumeDownload(_ videoId: String) {
        Task { await downloadManager.resume(videoId) }
    }

    func retryDownload(_ videoId: String) {
        Task { await downloadManager.retry(videoId) }
    }

    func cancelDownload(_ videoId: String) {
        Task { await downloadManager.cancel(videoId) }
    }

    func removeDownload(_ videoId: String) {
        store.removeDownload(videoId)
        downloadAssociations.prune(to: downloadedIds.subtracting([videoId]))
        saveDownloadAssociations()
        refresh()
        IntelligentDownloadCoordinator.shared.noteRemovedDownloads([videoId])
        Task { await downloadManager.cancelAndRemove([videoId]) }
    }

    // MARK: - Collection download removal

    /// Removes the playlist's local downloads without touching the playlist
    /// itself or any file another collection, an individual download or an
    /// Intelligent Download still owns.
    func removeDownloads(forPlaylist playlistId: String, excluding protectedVideoIds: Set<String> = []) {
        guard let playlist = playlistsById[playlistId] else { return }
        let ids = playlist.songs.map(\.videoId)
        var removable: [String] = []
        let owner = DownloadOwner.playlist(playlistId).key
        // A unique playlist name is the identity older download buttons used
        // (they passed only `batchTitle`). Two playlists sharing a name are
        // ambiguous, so their files stay protected.
        let legacyOwner: String? = playlists.filter {
            $0.name.compare(playlist.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }.count == 1 ? DownloadOwner.collection(playlist.name).key : nil
        for videoId in ids where downloadedIds.contains(videoId) && !protectedVideoIds.contains(videoId) {
            downloadAssociations.remove(owner, forVideoIds: [videoId])
            if let legacyOwner {
                downloadAssociations.remove(legacyOwner, forVideoIds: [videoId])
            }
            if remainingOwners(for: videoId, excludingPlaylist: playlistId).isEmpty {
                removable.append(videoId)
            }
        }
        downloadAssociations.prune(to: downloadedIds.subtracting(removable))
        saveDownloadAssociations()
        guard !removable.isEmpty else {
            refresh()
            return
        }
        removeDownloads(removable)
    }

    /// True when every eligible song in the playlist has a validated local
    /// file. The playlist download button uses this instead of a UI boolean.
    func isPlaylistFullyDownloaded(_ playlist: LocalPlaylist) -> Bool {
        let ids = playlist.songs.map(\.videoId).filter { !$0.isEmpty }
        guard !ids.isEmpty else { return false }
        return ids.allSatisfy { downloadedIds.contains($0) }
    }

    /// Every association that still needs this file after one playlist's
    /// association is removed. Legacy records with no association are treated
    /// as individual downloads, which keeps them safe.
    private func remainingOwners(for videoId: String, excludingPlaylist playlistId: String) -> Set<String> {
        var owners = downloadAssociations.owners(for: videoId).filter {
            $0 != DownloadOwner.playlist(playlistId).key
        }
        if owners.isEmpty, !downloadAssociations.contains(videoId) {
            // Downloaded before associations existed (or by an older build):
            // assume it was an individual download rather than deleting it.
            owners.insert(DownloadOwner.song(videoId).key)
        }
        if downloads.first(where: { $0.song.videoId == videoId })?.origin == .automatic {
            owners.insert("intelligent-downloads")
        }
        for other in playlists where other.id != playlistId && isPlaylistFullyDownloaded(other) {
            if other.songs.contains(where: { $0.videoId == videoId }) {
                owners.insert(DownloadOwner.playlist(other.id).key)
            }
        }
        return owners
    }

    private func recordDownloadOwner(_ owner: DownloadOwner, videoIds: [String]) {
        downloadAssociations.add(owner.key, forVideoIds: videoIds)
        saveDownloadAssociations()
    }

    /// Existing downloads predate the association file. Register them as
    /// individual downloads once, so no future collection removal can delete a
    /// file whose origin is unknown.
    private func adoptLegacyDownloadOwnership() {
        guard !downloadedIds.isEmpty else { return }
        var changed = false
        for videoId in downloadedIds where !downloadAssociations.contains(videoId) {
            downloadAssociations.add(DownloadOwner.song(videoId).key, forVideoIds: [videoId])
            changed = true
        }
        if changed { saveDownloadAssociations() }
    }

    private func saveDownloadAssociations() {
        downloadAssociations.save(to: downloadAssociationsURL)
    }

    /// Downloads a collection. `owner` records why this file exists on the
    /// device (a playlist, album or other collection) so removing one collection
    /// later never deletes a file another collection still needs.
    func downloadAll(
        _ songs: [Song],
        batchTitle: String? = nil,
        origin: DownloadOrigin = .manual,
        owner: DownloadOwner? = nil
    ) {
        guard !songs.isEmpty else { return }
        if let owner {
            recordDownloadOwner(owner, videoIds: songs.map(\.videoId))
        } else if let batchTitle, !batchTitle.isEmpty {
            // Older call sites pass only the collection's name. Record it as a
            // collection owner so a later confirmed removal can identify it.
            recordDownloadOwner(.collection(batchTitle), videoIds: songs.map(\.videoId))
        }
        if origin == .manual {
            IntelligentDownloadCoordinator.shared.noteManualDownloads(songs.map(\.videoId))
        }
        Task {
            await downloadManager.enqueueAll(songs, batchTitle: batchTitle, priority: origin == .automatic ? .low : .normal, origin: origin)
        }
    }

    /// Downloads a playlist and records the playlist as the reason for every
    /// file, which is what makes confirmed removal safe later.
    func downloadPlaylist(_ playlist: LocalPlaylist) {
        downloadAll(
            playlist.songs,
            batchTitle: playlist.name,
            origin: .manual,
            owner: .playlist(playlist.id)
        )
    }

    struct OfflineSources: Sendable {
        var downloads: [DownloadedSong]
        var downloadsFolder: URL
        var imported: [Song]
        var importedFolder: URL
    }

    var offlineSources: OfflineSources {
        OfflineSources(downloads: downloads, downloadsFolder: store.downloadsFolder, imported: importedTracks, importedFolder: importedDirectory)
    }

    func downloadJobs() async -> [DownloadJob] { await downloadManager.jobs() }

    func downloadCounts() async -> DownloadManager.Counts { await downloadManager.counts() }

    func retryFailedDownloads() {
        Task { await downloadManager.retryFailed() }
    }

    func cancelAllDownloads() {
        Task { await downloadManager.cancelAll() }
    }

    func clearFinishedDownloads() {
        Task { await downloadManager.clearFinished() }
    }

    var downloadedBytes: Int64 { downloads.reduce(0) { $0 + $1.bytes } }

    @discardableResult
    func importLocalAudio(from url: URL) async throws -> Song {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }

        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let fileId = String(UUID().uuidString.prefix(8).lowercased())
        let ingested = try await ingestImportedAudioFile(
            at: url,
            fileId: fileId,
            fileExtension: ext,
            displayName: url.deletingPathExtension().lastPathComponent
        )
        store.addImportedTrack(ingested.song)
        refresh()
        enqueueLyricPreparation(for: [ingested.song])
        return ingested.song
    }

    /// Fire-and-forget lyric-translation preparation for newly imported songs
    /// (slice D's single entry point). The job validates the cache and the
    /// lyrics hash before translating, so re-importing unchanged lyrics is a
    /// no-op; it never blocks import completion.
    private nonisolated func enqueueLyricPreparation(for songs: [Song]) {
        guard !songs.isEmpty else { return }
        Task(priority: .utility) {
            await LyricsTranslationManager.shared.enqueuePreparation(for: songs, priority: .recentlyAdded)
        }
    }

    // MARK: - ZIP archive import

    /// Live progress of a ZIP archive import, published for the Library UI.
    /// Kept until the user dismisses the finished/cancelled/failed summary.
    struct ZipImportProgress: Equatable, Sendable {
        enum Phase: String, Sendable {
            case inspecting
            case extracting
            case importing
            case finished
            case cancelled
            case failed
        }

        var phase: Phase
        var archiveName: String
        var discovered: Int = 0
        var processed: Int = 0
        var succeeded: Int = 0
        var skippedDuplicates: Int = 0
        var failed: Int = 0
        var currentFile: String?
        var message: String?

        var isTerminal: Bool {
            phase == .finished || phase == .cancelled || phase == .failed
        }

        var isActive: Bool { !isTerminal }

        var fraction: Double {
            guard discovered > 0 else { return 0 }
            return min(1, Double(processed) / Double(discovered))
        }
    }

    @Published private(set) var zipImportProgress: ZipImportProgress?
    private var zipImportTask: Task<Void, Never>?

    var isZipImportActive: Bool { zipImportProgress?.isActive == true }

    /// Starts importing the audio files inside a ZIP archive. At most one ZIP
    /// import runs at a time; a second archive picked while one is active is
    /// ignored by the caller (see the import pickers). Progress is published
    /// in ``zipImportProgress``; the user's original ZIP is never modified
    /// or deleted. Runs off the main actor in a detached user-initiated task.
    func importZipArchive(from url: URL) {
        guard !isZipImportActive else { return }
        zipImportProgress = ZipImportProgress(phase: .inspecting, archiveName: url.lastPathComponent)
        zipImportTask = Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runZipImport(from: url)
        }
    }

    /// Requests cancellation of a running ZIP import. Cooperative: the import
    /// stops between archive entries / files, and tracks already imported
    /// are kept (they are real successes, reported in the summary).
    func cancelZipImport() {
        zipImportTask?.cancel()
    }

    /// Dismisses a finished, cancelled or failed ZIP import summary.
    /// A running import cannot be dismissed this way.
    func clearZipImportProgress() {
        guard !isZipImportActive else { return }
        zipImportProgress = nil
    }

    private func setZipProgress(_ progress: ZipImportProgress) {
        zipImportProgress = progress
    }

    /// The ZIP import worker. Non-isolated so archive extraction and file
    /// I/O stay off the main actor; it hops back only to publish progress,
    /// to do the single end-of-batch ``refresh()``, and to queue audio
    /// analysis. `LibraryStore` is thread-safe (own serial queue), so the
    /// per-track store writes below are safe here.
    private nonisolated func runZipImport(from url: URL) async {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let archiveName = url.lastPathComponent
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenTune-ZIP-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)) != nil else {
            await setZipProgress(ZipImportProgress(
                phase: .failed, archiveName: archiveName,
                message: "Couldn't create a temporary folder for extraction."
            ))
            return
        }
        defer { try? FileManager.default.removeItem(at: tempDir) }

        await setZipProgress(ZipImportProgress(
            phase: .extracting, archiveName: archiveName, message: "Reading archive…"
        ))
        let extraction: ZipAudioArchive.Result
        do {
            // Synchronous extraction inside this detached task; cancellation
            // is checked between entries by the extractor.
            extraction = try ZipAudioArchive.extractAudioFiles(from: url, into: tempDir) { Task.isCancelled }
        } catch ZipAudioArchive.Failure.cancelled {
            await setZipProgress(ZipImportProgress(
                phase: .cancelled, archiveName: archiveName,
                message: "Import cancelled. Nothing was changed."
            ))
            return
        } catch {
            await setZipProgress(ZipImportProgress(
                phase: .failed, archiveName: archiveName, message: error.localizedDescription
            ))
            return
        }
        if Task.isCancelled {
            await setZipProgress(ZipImportProgress(
                phase: .cancelled, archiveName: archiveName,
                message: "Import cancelled. Nothing was changed."
            ))
            return
        }

        let discovered = extraction.files.count
        var seenIdentities = Self.importedIdentities(for: store.importedTracks, in: importedDirectory)
        var imported: [Song] = []
        var skippedDuplicates = 0
        var failed = extraction.failedEntries.count + extraction.skippedOversize
        var processed = 0
        var cancelled = false
        await setZipProgress(ZipImportProgress(
            phase: .importing, archiveName: archiveName, discovered: discovered,
            failed: failed,
            message: "Found \(discovered) audio \(discovered == 1 ? "file" : "files") in the archive."
        ))
        for file in extraction.files {
            if Task.isCancelled { cancelled = true; break }
            processed += 1
            let displayName = file.archivePath
                .split(whereSeparator: { $0 == "/" || $0 == "\\" }).last
                .map { (String($0) as NSString).deletingPathExtension } ?? file.archivePath
            await setZipProgress(ZipImportProgress(
                phase: .importing, archiveName: archiveName, discovered: discovered,
                processed: processed, succeeded: imported.count,
                skippedDuplicates: skippedDuplicates, failed: failed,
                currentFile: displayName
            ))
            do {
                let ingested = try await ingestImportedAudioFile(
                    at: file.fileURL,
                    fileId: String(UUID().uuidString.prefix(8).lowercased()),
                    fileExtension: file.fileURL.pathExtension,
                    displayName: displayName
                )
                let identity = ImportedIdentity(
                    title: ingested.song.title, artist: ingested.song.artist,
                    album: ingested.song.albumName,
                    durationSeconds: ingested.durationSeconds, byteCount: ingested.byteCount
                )
                if seenIdentities.contains(identity) {
                    skippedDuplicates += 1
                    removeIngestedFiles(for: ingested.song)
                } else {
                    seenIdentities.insert(identity)
                    imported.append(ingested.song)
                    store.addImportedTrack(ingested.song)
                }
            } catch {
                failed += 1
            }
        }

        // One Library refresh for the whole batch (bulk rule), even when
        // cancelled part-way: tracks already imported are kept and shown.
        let importedSongs = imported
        await refresh()
        if !importedSongs.isEmpty {
            let importDir = importedDirectory
            // Lyric-translation preparation is enqueued below (slice D entry
            // point, fire-and-forget); Player still loads lyrics on play.
            // Audio analysis is local-files-only and queued at low priority.
            enqueueLyricPreparation(for: importedSongs)
            await MainActor.run {
                AudioAnalysisCoordinator.shared.requestAutomatic(importedSongs.compactMap { song in
                    guard let fileName = song.localFileName else { return nil }
                    return AudioAnalysisCoordinator.Request(
                        videoId: song.videoId,
                        url: importDir.appendingPathComponent(fileName),
                        albumKey: AudioAnalysisCoordinator.albumKey(for: song)
                    )
                })
            }
        }
        if cancelled {
            await setZipProgress(ZipImportProgress(
                phase: .cancelled, archiveName: archiveName, discovered: discovered,
                processed: processed, succeeded: importedSongs.count,
                skippedDuplicates: skippedDuplicates, failed: failed,
                message: "Import cancelled. \(importedSongs.count) \(importedSongs.count == 1 ? "file" : "files") kept."
            ))
        } else {
            await setZipProgress(ZipImportProgress(
                phase: .finished, archiveName: archiveName, discovered: discovered,
                processed: processed, succeeded: importedSongs.count,
                skippedDuplicates: skippedDuplicates, failed: failed,
                message: Self.zipSummary(
                    succeeded: importedSongs.count, skippedDuplicates: skippedDuplicates,
                    failed: failed, skippedUnsupported: extraction.skippedUnsupported,
                    skippedUnsafe: extraction.skippedUnsafe
                )
            ))
        }
    }

    private nonisolated static func zipSummary(
        succeeded: Int, skippedDuplicates: Int, failed: Int,
        skippedUnsupported: Int, skippedUnsafe: Int
    ) -> String {
        var parts: [String] = ["Imported \(succeeded) \(succeeded == 1 ? "file" : "files")."]
        if skippedDuplicates > 0 { parts.append("\(skippedDuplicates) already in your library.") }
        if failed > 0 { parts.append("\(failed) couldn't be imported.") }
        if skippedUnsupported > 0 { parts.append("\(skippedUnsupported) non-audio entries ignored.") }
        if skippedUnsafe > 0 { parts.append("\(skippedUnsafe) unsafe entries ignored.") }
        return parts.joined(separator: " ")
    }

    /// Best-effort duplicate identity for imported tracks: normalized
    /// title/artist/album + rounded duration + exact byte size. The
    /// Library Duplicates sheet remains the backstop for anything this
    /// misses (e.g. the same recording with different metadata).
    private struct ImportedIdentity: Hashable {
        var title: String
        var artist: String
        var album: String?
        var durationSeconds: Int
        var byteCount: Int64

        init(title: String, artist: String, album: String?, durationSeconds: Double, byteCount: Int64) {
            self.title = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.album = album?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.durationSeconds = Int(durationSeconds.rounded())
            self.byteCount = byteCount
        }
    }

    private nonisolated static func importedIdentities(for songs: [Song], in directory: URL) -> Set<ImportedIdentity> {
        Set(songs.compactMap { song in
            guard let fileName = song.localFileName else { return nil }
            let fileURL = directory.appendingPathComponent(fileName)
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return ImportedIdentity(
                title: song.title, artist: song.artist, album: song.albumName,
                durationSeconds: Double(song.durationMs) / 1000, byteCount: size
            )
        })
    }

    private nonisolated func removeIngestedFiles(for song: Song) {
        if let fileName = song.localFileName {
            try? FileManager.default.removeItem(at: importedDirectory.appendingPathComponent(fileName))
        }
        if let artURL = song.thumbnailUrl.flatMap(URL.init(string:)), artURL.isFileURL {
            try? FileManager.default.removeItem(at: artURL)
        }
    }

    enum LocalImportError: LocalizedError {
        case unplayableFile(String)

        var errorDescription: String? {
            switch self {
            case .unplayableFile(let name):
                return "\(name) isn't playable audio."
            }
        }
    }

    private struct IngestedLocalAudio {
        var song: Song
        var durationSeconds: Double
        var byteCount: Int64
    }

    /// Shared single-file ingest for both import paths: copies the file into
    /// `Imported/` as `local-<id>.<ext>`, reads AV metadata + embedded
    /// artwork, and verifies the file is actually playable. On failure the
    /// copied file is removed and the error propagates; the caller decides
    /// registration (one `refresh()` per batch, not per file, for ZIP).
    private nonisolated func ingestImportedAudioFile(
        at sourceURL: URL,
        fileId: String,
        fileExtension ext: String,
        displayName: String
    ) async throws -> IngestedLocalAudio {
        let fileName = "local-\(fileId).\(ext)"
        let destURL = importedDirectory.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        do {
            return try await readImportedAudioFile(at: destURL, fileId: fileId, fileName: fileName, displayName: displayName)
        } catch {
            try? FileManager.default.removeItem(at: destURL)
            throw error
        }
    }

    private nonisolated func readImportedAudioFile(
        at destURL: URL,
        fileId: String,
        fileName: String,
        displayName: String
    ) async throws -> IngestedLocalAudio {
        let asset = AVURLAsset(url: destURL)
        // Local playback verification: an explicit "not playable" rejects
        // the file; an inconclusive probe lets the metadata check decide.
        if let playable = try? await asset.load(.isPlayable), !playable {
            throw LocalImportError.unplayableFile(displayName)
        }
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        let duration = try? await asset.load(.duration)
        let seconds = duration.map { CMTimeGetSeconds($0) } ?? 0
        let durationText: String? = (seconds.isFinite && seconds > 0) ? Self.formatDuration(seconds) : nil

        var title = displayName
        var artist = "Unknown Artist"
        var albumName: String?
        var thumbnailUrl: String?
        var recordLabel: String?
        var copyright: String?

        for item in metadata {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle:
                if let value = try? await item.load(.stringValue) {
                    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { title = clean }
                }
            case .commonKeyArtist:
                if let value = try? await item.load(.stringValue) {
                    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { artist = clean }
                }
            case .commonKeyAlbumName:
                if let value = try? await item.load(.stringValue) {
                    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { albumName = clean }
                }
            case .commonKeyPublisher:
                if let value = try? await item.load(.stringValue) {
                    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { recordLabel = clean }
                }
            case .commonKeyCopyrights:
                if let value = try? await item.load(.stringValue) {
                    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { copyright = clean }
                }
            case .commonKeyArtwork:
                if let data = try? await item.load(.dataValue), !data.isEmpty {
                    let artURL = importedArtworkDirectory.appendingPathComponent("local-\(fileId).jpg")
                    if (try? data.write(to: artURL)) != nil {
                        thumbnailUrl = artURL.absoluteString
                    }
                }
            default:
                break
            }
        }

        let byteCount = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let song = Song(
            videoId: "local-\(fileId)",
            title: title,
            artist: artist,
            thumbnailUrl: thumbnailUrl,
            durationText: durationText,
            albumName: albumName,
            localFileName: fileName,
            recordLabel: recordLabel,
            copyright: copyright
        )
        return IngestedLocalAudio(song: song, durationSeconds: seconds, byteCount: byteCount)
    }

    func updateImportedTrack(
        _ videoId: String,
        title: String,
        artist: String,
        album: String?,
        genre: String? = nil,
        releaseYear: Int? = nil,
        artworkData: Data? = nil,
        removeArtwork: Bool = false
    ) throws {
        guard var song = importedTracks.first(where: { $0.videoId == videoId }) else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanGenre = genre?.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty { song.title = cleanTitle }
        song.artist = cleanArtist.isEmpty ? String(localized: "Unknown Artist") : cleanArtist
        song.albumName = (cleanAlbum?.isEmpty == false) ? cleanAlbum : nil
        song.genre = (cleanGenre?.isEmpty == false) ? cleanGenre : nil
        song.releaseYear = releaseYear

        if let artworkData, !artworkData.isEmpty {
            let previous = song.thumbnailUrl.flatMap(URL.init(string:))
            let artURL = importedArtworkDirectory.appendingPathComponent("\(videoId)-\(Int(Date().timeIntervalSince1970)).jpg")
            try artworkData.write(to: artURL, options: .atomic)
            song.thumbnailUrl = artURL.absoluteString
            if let previous, previous.isFileURL, previous != artURL { try? FileManager.default.removeItem(at: previous) }
        } else if removeArtwork {
            if let previous = song.thumbnailUrl.flatMap(URL.init(string:)), previous.isFileURL {
                try? FileManager.default.removeItem(at: previous)
            }
            song.thumbnailUrl = nil
        }

        store.updateImportedTrack(song)
        refresh()
    }

    func removeImportedTrack(_ videoId: String) {
        if let track = importedTracks.first(where: { $0.videoId == videoId }),
           let fileName = track.localFileName {
            try? FileManager.default.removeItem(at: importedDirectory.appendingPathComponent(fileName))
        }
        let artURL = importedArtworkDirectory.appendingPathComponent("\(videoId).jpg")
        try? FileManager.default.removeItem(at: artURL)
        if let edited = importedTracks.first(where: { $0.videoId == videoId })?.thumbnailUrl.flatMap(URL.init(string:)),
           edited.isFileURL {
            try? FileManager.default.removeItem(at: edited)
        }
        store.removeImportedTrack(videoId)
        refresh()
    }

    func saveEqualizerPreset(_ preset: EqualizerPreset) {
        store.saveEqualizerPreset(preset)
        refresh()
    }

    func deleteEqualizerPreset(_ id: String) {
        store.deleteEqualizerPreset(id)
        refresh()
    }

    func exportEqualizerPreset(_ preset: EqualizerPreset) -> Data? {
        try? store.exportEqualizerPreset(preset)
    }

    func importEqualizerPreset(_ data: Data) throws -> EqualizerPreset {
        let preset = try store.importEqualizerPreset(data)
        refresh()
        return preset
    }

    func lyricOffset(for videoId: String) -> Int64 {
        store.lyricOffset(for: videoId)
    }

    func setLyricOffset(_ offsetMs: Int64, for videoId: String) {
        store.setLyricOffset(offsetMs, for: videoId)
    }

    func saveSession(_ state: PlaybackSessionState) {
        store.saveSession(state)
    }

    func loadSession() -> PlaybackSessionState? {
        store.loadSession()
    }

    func exportBackup() -> Data {
        store.exportBackup()
    }

    func importBackup(_ data: Data) throws {
        try store.importBackup(data)
        refresh()
    }

    var storageUsageBytes: Int64 {
        store.storageUsageBytes() + directoryBytes(at: importedDirectory) + directoryBytes(at: playlistArtworkDirectory)
    }

    var importedBytes: Int64 { directoryBytes(at: importedDirectory) }

    var playlistArtworkBytes: Int64 { directoryBytes(at: playlistArtworkDirectory) }

    func cleanupStorage() {
        Task { await cleanupStorageAsync() }
    }

    func cleanupStorageAsync() async {
        let liveNames = await downloadManager.liveFileNames()
        await downloadManager.removeOrphanPartials()
        store.cleanupOrphanedDownloads(preservingFileNames: liveNames)
        refresh()
    }

    func recordSearch(_ query: String) {
        store.recordSearch(query)
        refresh()
    }

    func removeSearch(_ query: String) {
        store.removeSearch(query)
        refresh()
    }

    func clearSearches() {
        store.clearSearches()
        refresh()
    }

    nonisolated private static let discoveryLogger = Logger(subsystem: "OpenTune", category: "recommendations")

    func refreshPersonalizedDiscovery(force: Bool = false) async {
        let enabled = UserDefaults.standard.object(forKey: "discovery.personalizationEnabled") as? Bool ?? true
        guard enabled else {
            cachedFreshCandidates = []
            cachedPersonalizedMixes = []
            recommendedSongs = []
            intelligentMixes = await Task.detached(priority: .userInitiated) { [store] in
                RecommendationEngine.generateMixes(from: store)
            }.value
            return
        }
        guard await NetworkMonitor.shared.isOnline else { return }
        if !force {
            if let last = lastPersonalizedRefresh, Date().timeIntervalSince(last) < 900, !recommendedSongs.isEmpty {
                return
            }
            if !(await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI()), !intelligentMixes.isEmpty {
                return
            }
        }
        guard !loadingRecommendations else { return }
        loadingRecommendations = true
        defer { loadingRecommendations = false }

        let store = self.store
        let currentRevision = self.revision
        let historyRecords = self.historyCount
        let priority: BackgroundWorkPriority = force ? .userRequested : .aiAndTranslation
        let startedAt = Date()
        let computed = await BackgroundWorkCoordinator.shared.run(lane: .intelligence, priority: priority) {
            await Task.detached(priority: force ? .userInitiated : .utility) { [store] in
                let result = await RecommendationEngine.generatePersonalizedMixes(from: store)
                let recommended = RecommendationEngine.filterNewRecommendations(result.freshRecommendations, excluding: store)
                let merged = Self.mergeMixes(personalized: result.mixes, freshCandidates: result.freshRecommendations, store: store)
                return (mixes: result.mixes, fresh: result.freshRecommendations, recommended: recommended, merged: merged)
            }.value
        }
        let elapsed = Date().timeIntervalSince(startedAt)
        Self.discoveryLogger.debug("Personalized discovery generated in \(elapsed, format: .fixed(precision: 3), privacy: .public)s — \(computed.mixes.count, privacy: .public) mixes, \(computed.fresh.count, privacy: .public) fresh recommendations, \(historyRecords, privacy: .public) history records")
        cachedPersonalizedMixes = computed.mixes
        cachedFreshCandidates = computed.fresh
        if recommendedSongs != computed.recommended { recommendedSongs = computed.recommended }
        if intelligentMixes != computed.merged { intelligentMixes = computed.merged }
        lastPersonalizedRefresh = Date()
        let snapshotPayload = DiscoverySnapshotPayload(
            mixes: computed.mixes,
            freshCandidates: computed.fresh,
            recommendedSongs: computed.recommended,
            mergedMixes: computed.merged,
            libraryRevision: currentRevision,
            historyCount: historyRecords
        )
        Task(priority: .utility) {
            await DiscoveryCache.shared.saveSnapshot(snapshotPayload)
        }
        if derivedRefreshTask != nil { scheduleDerivedRefresh(after: .zero) }
    }

    private nonisolated static func mergeMixes(personalized: [IntelligentMix], freshCandidates: [Song], store: LibraryStore) -> [IntelligentMix] {
        let standard = RecommendationEngine.generateMixes(from: store, candidateTracks: freshCandidates)
        guard !personalized.isEmpty else { return standard }
        let unownedOnlyTypes: Set<IntelligentMixType> = [
            .recommendedForYou, .discoveryMix, .activityMix, .artistRadioMix, .genreExplorerMix
        ]
        var merged: [IntelligentMix] = []
        for var mix in personalized {
            if unownedOnlyTypes.contains(mix.type) {
                mix.songs = RecommendationEngine.filterNewRecommendations(mix.songs, excluding: store)
            }
            if !mix.songs.isEmpty {
                merged.append(mix)
            }
        }
        for mix in standard where !merged.contains(where: { $0.id == mix.id }) {
            merged.append(mix)
        }
        return merged
    }

    /// Rebuilds the library mirrors once after a bulk import. The backup
    /// importer writes per item through store primitives, so the caller
    /// refreshes once here instead of once per item (see AGENTS.md: bulk
    /// changes go through one write and one refresh).
    func refreshAfterImport() {
        refresh()
    }

    private func refresh(derivedDelay: Duration = .milliseconds(180), triggerSpotlight: Bool = true) {
        let snap = store.snapshot(recentLimit: 20)
        let downloadsFolder = store.downloadsFolder

        likedIds = Set(snap.liked.map(\.videoId))
        savedSongIds = Set(snap.savedSongs.map(\.videoId))
        downloadedIds = Set(snap.downloads.map(\.song.videoId))
        playlistsById = Dictionary(snap.playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        addedDates = snap.songAddedDates

        var offlineMap: [String: (url: URL, loudnessDb: Double?)] = [:]
        offlineMap.reserveCapacity(snap.downloads.count + snap.importedTracks.count)
        for item in snap.downloads {
            offlineMap[item.song.videoId] = (downloadsFolder.appendingPathComponent(item.fileName), item.loudnessDb)
        }
        for track in snap.importedTracks {
            if let fileName = track.localFileName {
                offlineMap[track.videoId] = (importedDirectory.appendingPathComponent(fileName), nil)
            }
        }
        offlineFilesById = offlineMap

        var counts: [String: Int] = [:]
        var lastPlayed: [String: Date] = [:]
        counts.reserveCapacity(snap.history.count)
        for record in snap.history {
            counts[record.song.videoId, default: 0] += 1
            if lastPlayed[record.song.videoId] == nil { lastPlayed[record.song.videoId] = record.playedAt }
        }
        playCounts = counts
        lastPlayedDates = lastPlayed
        revision &+= 1

        if liked != snap.liked { liked = snap.liked }
        if savedSongs != snap.savedSongs { savedSongs = snap.savedSongs }
        if recent != snap.recent { recent = snap.recent }
        if historyCount != snap.history.count { historyCount = snap.history.count }
        if playlists != snap.playlists { playlists = snap.playlists }
        if saved != snap.saved { saved = snap.saved }
        if savedArtists != snap.savedArtists { savedArtists = snap.savedArtists }
        let offlineChanged = downloads != snap.downloads || importedTracks != snap.importedTracks
        if downloads != snap.downloads { downloads = snap.downloads }
        if searches != snap.searches { searches = snap.searches }
        if folders != snap.folders { folders = snap.folders }
        if equalizerPresets != snap.equalizerPresets { equalizerPresets = snap.equalizerPresets }
        if importedTracks != snap.importedTracks { importedTracks = snap.importedTracks }
        if allLibrarySongs != snap.allLibrarySongs { allLibrarySongs = snap.allLibrarySongs }

        if offlineChanged {
            offlineRevision &+= 1
            OfflineMixStore.shared.downloadedLibraryChanged()
        }

        scheduleDerivedRefresh(after: derivedDelay)
        AppPlaybackBridge.shared.syncWidgetSnapshot()
        if triggerSpotlight {
            SpotlightIndexer.shared.indexLibrary(self)
        }
    }

    private func scheduleDerivedRefresh(after delay: Duration) {
        derivedRefreshTask?.cancel()
        // Collections, mixes and statistics are rebuilt off the main actor.
        // Defer them further (and drop to background QoS) when the app is not
        // in front or the device is in Low Power Mode: this is the heaviest
        // work a library edit triggers, and it must not burn battery or heat
        // while the user is not looking at it.
        let isConstrained = ProcessInfo.processInfo.isLowPowerModeEnabled
            || UIApplication.shared.applicationState != .active
        let effectiveDelay: Duration = isConstrained ? .seconds(4) : delay
        let priority: TaskPriority = isConstrained ? .utility : .userInitiated
        derivedRefreshTask = Task { [weak self, store] in
            if effectiveDelay > .zero { try? await Task.sleep(for: effectiveDelay) }
            guard !Task.isCancelled, let self else { return }
            let fresh = self.cachedFreshCandidates
            let recommended = self.recommendedSongs
            let personalized = self.cachedPersonalizedMixes
            let derived = await Task.detached(priority: priority) {
                let filteredFresh = RecommendationEngine.filterNewRecommendations(fresh, excluding: store)
                return (
                    collections: RecommendationEngine.generateCollections(from: store),
                    fresh: filteredFresh,
                    recommended: RecommendationEngine.filterNewRecommendations(recommended, excluding: store),
                    mixes: Self.mergeMixes(personalized: personalized, freshCandidates: filteredFresh, store: store),
                    stats: AnalyticsEngine.computeStats(from: store)
                )
            }.value
            guard !Task.isCancelled else { return }
            self.cachedFreshCandidates = derived.fresh
            if self.automaticCollections != derived.collections { self.automaticCollections = derived.collections }
            if self.recommendedSongs != derived.recommended { self.recommendedSongs = derived.recommended }
            if self.intelligentMixes != derived.mixes { self.intelligentMixes = derived.mixes }
            if self.listeningStats != derived.stats { self.listeningStats = derived.stats }
            self.derivedRefreshTask = nil
            AppPlaybackBridge.shared.syncWidgetSnapshot()
        }
    }

    private func directoryBytes(at url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    private nonisolated static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension Library {
    func createImportedPlaylist(name: String, description: String?, songs: [Song], folderName: String?, transferID: String? = nil) -> String {
        var folderId: String?
        if let folderName {
            let clean = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                if let existing = store.folders.first(where: { $0.name.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
                    folderId = existing.id
                } else {
                    folderId = store.createFolder(clean)
                }
            }
        }
        let id = store.createPlaylist(name, description: description, songs: songs, folderId: folderId, transferID: transferID)
        refresh()
        return id
    }

    func setSongs(_ songs: [Song], forPlaylist id: String) {
        store.setPlaylistSongs(id, songs)
        refresh()
    }
}

// MARK: - Download associations

/// Why a local audio file exists on this device. Downloads are physical,
/// device-specific assets, so these owners are never synchronized.
enum DownloadOwner: Hashable, Sendable {
    case song(String)
    case playlist(String)
    case album(String)
    case collection(String)

    var key: String {
        switch self {
        case .song(let id): return "song:\(id)"
        case .playlist(let id): return "playlist:\(id)"
        case .album(let id): return "album:\(id)"
        case .collection(let id): return "collection:\(id)"
        }
    }
}

/// Device-local registry of download associations, persisted beside the
/// library. Decoding is additive: an older or newer file without a field still
/// loads, and an unreadable file starts empty (the adoption pass then treats
/// existing downloads as individual, which is the safe default).
struct DownloadAssociationRegistry: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    var schemaVersion: Int
    private var ownersByVideoId: [String: [String]]

    init() {
        schemaVersion = Self.schemaVersion
        ownersByVideoId = [:]
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.schemaVersion
        ownersByVideoId = try container.decodeIfPresent([String: [String]].self, forKey: .ownersByVideoId) ?? [:]
    }

    func contains(_ videoId: String) -> Bool {
        !(ownersByVideoId[videoId] ?? []).isEmpty
    }

    func owners(for videoId: String) -> Set<String> {
        Set(ownersByVideoId[videoId] ?? [])
    }

    mutating func add(_ owner: String, forVideoIds videoIds: [String]) {
        guard !owner.isEmpty else { return }
        for videoId in videoIds where !videoId.isEmpty {
            var owners = ownersByVideoId[videoId] ?? []
            if !owners.contains(owner) {
                owners.append(owner)
                ownersByVideoId[videoId] = owners
            }
        }
    }

    mutating func remove(_ owner: String, forVideoIds videoIds: [String]) {
        for videoId in videoIds {
            guard var owners = ownersByVideoId[videoId] else { continue }
            owners.removeAll { $0 == owner }
            if owners.isEmpty {
                ownersByVideoId.removeValue(forKey: videoId)
            } else {
                ownersByVideoId[videoId] = owners
            }
        }
    }

    mutating func prune(to keep: Set<String>) {
        ownersByVideoId = ownersByVideoId.filter { keep.contains($0.key) }
    }

    static func load(from url: URL) -> DownloadAssociationRegistry {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let registry = try? JSONDecoder().decode(DownloadAssociationRegistry.self, from: data) else {
            return DownloadAssociationRegistry()
        }
        return registry
    }

    func save(to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }
}
