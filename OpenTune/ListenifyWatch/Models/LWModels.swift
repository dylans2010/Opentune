import Foundation
import WatchKit

/// Top-level state of the watch app.
enum LWAppState: Equatable {
    case launching
    case onboarding
    case waitingForDevice
    case ready
    case recovery
}

/// What this Apple Watch can really do. Every value comes from a public API or
/// is deliberately left false, never guessed.
struct LWDeviceCapabilities: Equatable, Sendable {
    var systemVersion: String = "—"
    var isCellular: Bool = false
    var supportsIndependentPlayback: Bool = false
    var supportsStreaming: Bool = false
    var supportsOfflinePlayback: Bool = false
    /// Independent radio needs a stream the watch can open itself. Listenify
    /// resolves streams on the iPhone, so this stays false until a provider
    /// offers watch-playable audio.
    var supportsRadio: Bool = false
    var supportsCrownVolume: Bool = false
    var availableStorageBytes: Int64 = 0
    var modelIdentifier: String?

    /// Nothing detected yet.
    static let unknown = LWDeviceCapabilities()

    var watchOSMajor: Int {
        Int(systemVersion.split(separator: ".").first ?? "") ?? 0
    }
}

/// A pairing confirmation waiting for the wearer's answer.
struct LWPendingConfirmation: Equatable, Identifiable {
    var id: String
    var code: String
    var peerName: String
    var receivedAt: Date
}

/// Latest WatchConnectivity facts, copied for the UI.
struct LWConnectionSnapshot: Equatable, Sendable {
    var state: LCWConnectionState = .unknown
    var activation: LWActivationState = .notActivated
    var isReachable: Bool = false
    var isCompanionInstalled: Bool = true
    var isSystemPaired: Bool = true
    var lastError: String?
}

enum LWActivationState: String, Equatable, Sendable {
    case notActivated
    case inactive
    case activated
    case unsupported
}

/// Artwork bytes travel as an envelope payload. Artwork is only ever requested
/// at watch size, so one image stays small.
struct LWArtworkTransfer: Codable, Sendable, Equatable {
    var artworkID: String
    var data: Data
    var pixelSize: Int
}

/// A file the iPhone sent, already moved out of the system's temporary folder.
/// `entryID` is the manifest entry it belongs to, so sync can verify it.
struct LWReceivedFileTransfer: Identifiable, Sendable, Equatable {
    var id = UUID()
    var url: URL
    var entryID: String?
    var contentID: String?
    var kind: LCWAssetKind?
    var byteSize: Int64
}

/// Setup preferences the iPhone sends once the watch is registered. The JSON
/// keys are the property names, so the iPhone encodes the same shape.
struct LWSettingsUpdateMessage: Codable, Sendable, Equatable {
    var preferences: LCWSyncPreferences
    var playbackMode: LCWPlaybackMode
    var updatedAt: Date
}

struct LWSyncRequestMessage: Codable, Sendable, Equatable {
    var reason: String
    var requestedAt: Date
}

struct LWRemovalMessage: Codable, Sendable, Equatable {
    var installationID: String
    var removeLocalData: Bool
    var reason: String
}

/// A user-facing failure with an action the screens can offer.
struct LWRecoveryError: Equatable, Identifiable {
    var id = UUID()
    var title: String
    var message: String
    var actionTitle: String
}

/// The watch library. When paired it holds the synced snapshot; without a
/// pairing it keeps its own saved library, favourites and listening history
/// in Application Support. Local choices are reconciled (never erased) when a
/// pairing is added later.
@MainActor
final class LWLibraryStore: ObservableObject {
    @Published private(set) var tracks: [LCWLibraryTrack] = []
    @Published private(set) var playlists: [LCWPlaylistSummary] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastUpdated: Date?
    /// True when the current tracks came from a paired iPhone snapshot.
    @Published private(set) var isSynced = false
    /// Song ids the wearer favourited on the watch before/without a pairing.
    private(set) var localFavoriteIDs: Set<String> = []
    /// Song ids played locally while unpaired; sent to the iPhone on pairing.
    private(set) var pendingLocalPlays: [String] = []

    private var tracksByID: [String: LCWLibraryTrack] = [:]
    /// Playlist id → ordered song ids, so playback follows the playlist order.
    private var playlistSongOrder: [String: [String]] = [:]
    private let storage = LWStorage()
    private var libraryURL: URL { storage.root.appendingPathComponent("library.json") }

    private struct PersistedLibrary: Codable, Sendable {
        var tracks: [LCWLibraryTrack]
        var playlists: [LCWPlaylistSummary]
        var updatedAt: Date?
        var isSynced: Bool
        var localFavoriteIDs: [String]
        var pendingLocalPlays: [String]
        var localPlayedAt: [String: Date]
        var localPlayCounts: [String: Int]
        var playlistSongOrder: [String: [String]]?
        var legacyOfflineTrackIDs: [String]?
    }

    /// Serial background writer so encoding the library never blocks a tap or
    /// animation on the main thread.
    private static let ioQueue = DispatchQueue(label: "com.opentune.ios.watch.library.io", qos: .utility)

    private var localPlayedAt: [String: Date] = [:]
    private var localPlayCounts: [String: Int] = [:]
    /// Track ids the legacy WSE download flow reports as offline. Kept apart
    /// from the WLRE projection so removal on either side clears the flag.
    private var legacyOfflineTrackIDs: Set<String> = []

    init() {
        loadPersisted()
    }

    var recentlyPlayed: [LCWLibraryTrack] {
        tracks
            .filter { $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
            .prefix(20)
            .map { $0 }
    }

    var favorites: [LCWLibraryTrack] {
        tracks.filter(\.favorite)
    }

    /// Tracks the watch holds audio for, by content id.
    var offlineTrackIDs: Set<String> {
        Set(tracks.filter { $0.track.isAvailableOffline }.map(\.id))
    }

    /// Applies a snapshot received from the paired iPhone. Local favourites and
    /// listening history are kept on top of it until the iPhone acknowledges.
    // MARK: Songwork artwork recovery

    /// Applies recovered artwork URLs to non-local library tracks. Local
    /// imported files are skipped so they keep only their own artwork.
    @discardableResult
    func applySongworkArtwork(_ urlsBySongID: [String: String]) -> Int {
        guard !urlsBySongID.isEmpty else { return 0 }
        var updated = tracks
        var changed = 0
        for index in updated.indices where !updated[index].track.isLocal {
            let songID = updated[index].id
            guard let url = urlsBySongID[songID], !url.isEmpty else { continue }
            if updated[index].track.artworkID != url {
                updated[index].track.artworkID = url
                tracksByID[songID] = updated[index]
                changed += 1
            }
        }
        guard changed > 0 else { return 0 }
        tracks = updated
        playlists = updatedPlaylistsWithArtwork()
        persist()
        return changed
    }

    /// Artwork ids for a playlist cover mosaic, in playlist order, with each
    /// distinct artwork shown only once.
    func uniqueArtworkIDs(inPlaylist id: String, limit: Int = 4) -> [String?] {
        var seen = Set<String>()
        var result: [String?] = []
        for item in orderedTracks(inPlaylist: id) {
            guard let artwork = item.track.artworkID, !artwork.isEmpty, seen.insert(artwork).inserted else { continue }
            result.append(artwork)
            if result.count >= limit { break }
        }
        return result
    }

    /// Start-up repair: every playlist's saved cover points at the first
    /// distinct artwork of its songs. Playlists with duplicate artwork covers
    /// are rewritten and persisted automatically.
    @discardableResult
    func cleanupDuplicatePlaylistArtwork() -> Int {
        let updated = updatedPlaylistsWithArtwork()
        guard updated != playlists else { return 0 }
        var changed = 0
        for (old, new) in zip(playlists, updated) where old.artworkID != new.artworkID { changed += 1 }
        playlists = updated
        persist()
        return changed
    }

    private func updatedPlaylistsWithArtwork() -> [LCWPlaylistSummary] {
        var updated = playlists
        for index in updated.indices {
            let id = updated[index].id
            let firstUnique = orderedTracks(inPlaylist: id).lazy.compactMap { item -> String? in
                guard let artwork = item.track.artworkID, !artwork.isEmpty else { return nil }
                return artwork
            }.first
            if let firstUnique, updated[index].artworkID != firstUnique {
                updated[index].artworkID = firstUnique
            }
        }
        return updated
    }

    func apply(_ snapshot: LCWLibrarySnapshot, playlistSongOrder order: [String: [String]] = [:]) {
        isLoading = false
        lastUpdated = snapshot.generatedAt
        isSynced = true
        playlistSongOrder = order
        let localFavorites = localFavoriteIDs
        let playedAt = localPlayedAt
        let counts = localPlayCounts
        legacyOfflineTrackIDs = Set(snapshot.tracks.filter { $0.track.isAvailableOffline }.map(\.id))
        tracks = snapshot.tracks.map { item in
            var copy = item
            if localFavorites.contains(copy.id) { copy.favorite = true }
            if let played = playedAt[copy.id], played > (copy.lastPlayedAt ?? .distantPast) {
                copy.lastPlayedAt = played
            }
            copy.playCount = max(copy.playCount, counts[copy.id] ?? 0)
            return copy
        }
        playlists = snapshot.playlists
        // Duplicate ids in a synced snapshot must never trap the app.
        tracksByID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        persist()
    }

    /// Merges the library replicated by WatchLibraryReplicationEngine into the
    /// watch's own library. Tracks and playlists that exist only in the
    /// replication manifest (for example saved album tracks the legacy snapshot
    /// does not carry) become browsable and playable offline. Local choices —
    /// favourites, listening history, watch-created playlists — are preserved.
    func applyReplicatedLibrary(
        tracks replicatedTracks: [LCWLibraryTrack],
        playlists replicatedPlaylists: [LCWPlaylistSummary],
        playlistSongOrder replicatedOrder: [String: [String]]
    ) {
        guard !replicatedTracks.isEmpty || !replicatedPlaylists.isEmpty else { return }
        let replicatedPlaylistIDs = Set(replicatedPlaylists.map(\.id))
        var byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let playedAt = localPlayedAt
        let counts = localPlayCounts
        for item in replicatedTracks {
            var merged = item
            if let existing = byID[item.id] {
                merged.track.isAvailableOffline = item.track.isAvailableOffline || legacyOfflineTrackIDs.contains(item.id)
                merged.favorite = existing.favorite || item.favorite || localFavoriteIDs.contains(item.id)
                // Manifest membership is authoritative for replicated
                // playlists; watch-created playlists stay on the track.
                let localOnly = existing.playlists.filter { !replicatedPlaylistIDs.contains($0) && !item.playlists.contains($0) }
                merged.playlists = item.playlists + localOnly
                merged.addedAt = existing.addedAt ?? item.addedAt
                merged.playCount = max(existing.playCount, item.playCount)
                if let existingPlayed = existing.lastPlayedAt, existingPlayed > (merged.lastPlayedAt ?? .distantPast) {
                    merged.lastPlayedAt = existingPlayed
                }
            } else {
                merged.favorite = merged.favorite || localFavoriteIDs.contains(merged.id)
            }
            if let played = playedAt[merged.id], played > (merged.lastPlayedAt ?? .distantPast) {
                merged.lastPlayedAt = played
            }
            merged.playCount = max(merged.playCount, counts[merged.id] ?? 0)
            byID[merged.id] = merged
        }
        for playlist in replicatedPlaylists {
            if let index = playlists.firstIndex(where: { $0.id == playlist.id }) {
                if (playlists[index].updatedAt ?? .distantPast) <= (playlist.updatedAt ?? .distantPast) {
                    playlists[index] = playlist
                }
            } else {
                playlists.append(playlist)
            }
        }
        for (playlistID, order) in replicatedOrder where replicatedPlaylistIDs.contains(playlistID) {
            let valid = order.filter { byID[$0] != nil }
            playlistSongOrder[playlistID] = valid
            for trackID in valid {
                guard var item = byID[trackID], !item.playlists.contains(playlistID) else { continue }
                item.playlists.append(playlistID)
                byID[trackID] = item
            }
        }
        // Deterministic order: keep the existing watch order, then append new
        // replicated tracks in manifest order.
        var ordered: [LCWLibraryTrack] = []
        var seen = Set<String>()
        for item in tracks {
            guard let latest = byID[item.id], seen.insert(item.id).inserted else { continue }
            ordered.append(latest)
        }
        for item in replicatedTracks where seen.insert(item.id).inserted {
            if let latest = byID[item.id] { ordered.append(latest) }
        }
        tracks = ordered
        tracksByID = byID
        persist()
    }

    func markLoading() {
        isLoading = true
    }

    /// Marks a track as playable offline after its audio was verified.
    func markOffline(trackID: String) {
        legacyOfflineTrackIDs.insert(trackID)
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[index].track.isAvailableOffline = true
        tracksByID[trackID] = tracks[index]
        persist()
    }

    func clearOffline(trackID: String) {
        legacyOfflineTrackIDs.remove(trackID)
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[index].track.isAvailableOffline = false
        tracksByID[trackID] = tracks[index]
        persist()
    }

    func search(_ query: String) -> [LCWLibraryTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return tracks.filter { item in
            item.track.title.localizedCaseInsensitiveContains(trimmed)
                || item.track.artist.localizedCaseInsensitiveContains(trimmed)
                || item.track.album.localizedCaseInsensitiveContains(trimmed)
        }
    }

    func tracks(inPlaylist id: String) -> [LCWLibraryTrack] {
        orderedTracks(inPlaylist: id)
    }

    /// Returns the playlist's tracks in the playlist's own order, with any
    /// membership not present in the saved order appended in library order.
    func orderedTracks(inPlaylist id: String) -> [LCWLibraryTrack] {
        var result: [LCWLibraryTrack] = []
        var seen = Set<String>()
        for songID in playlistSongOrder[id] ?? [] {
            guard seen.insert(songID).inserted,
                  let item = tracksByID[songID],
                  item.playlists.contains(id) else { continue }
            result.append(item)
        }
        for item in tracks where item.playlists.contains(id) && seen.insert(item.id).inserted {
            result.append(item)
        }
        return result
    }

    /// Creates a playlist on the watch without a paired iPhone. The tracks keep
    /// their playlist membership in the persisted local library. A `watch-` id
    /// lets the coordinator push the playlist to the iPhone when pairing is
    /// added later.
    @discardableResult
    func createLocalPlaylist(id: String, name: String, songIDs: [String]) -> LCWPlaylistSummary {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = cleanName.isEmpty ? "New Playlist" : String(cleanName.prefix(80))
        let validIDs = songIDs.filter { tracksByID[$0] != nil }
        let uniqueIDs = validIDs.reduce(into: [String]()) { result, id in
            if !result.contains(id) { result.append(id) }
        }
        for index in tracks.indices where uniqueIDs.contains(tracks[index].id) {
            if !tracks[index].playlists.contains(id) {
                tracks[index].playlists.append(id)
            }
            tracksByID[tracks[index].id] = tracks[index]
        }
        playlistSongOrder[id] = uniqueIDs
        let artwork = uniqueIDs.lazy.compactMap { self.tracksByID[$0]?.track.artworkID }.first
        let summary = LCWPlaylistSummary(
            id: id,
            name: resolvedName,
            trackCount: uniqueIDs.count,
            artworkID: artwork,
            updatedAt: Date()
        )
        playlists.removeAll { $0.id == id }
        playlists.insert(summary, at: 0)
        persist()
        return summary
    }

    func renameLocalPlaylist(id: String, name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = String(clean.prefix(80))
        playlists[index].updatedAt = Date()
        persist()
    }

    func deleteLocalPlaylist(id: String) {
        playlists.removeAll { $0.id == id }
        playlistSongOrder.removeValue(forKey: id)
        for index in tracks.indices where tracks[index].playlists.contains(id) {
            tracks[index].playlists.removeAll { $0 == id }
            tracksByID[tracks[index].id] = tracks[index]
        }
        persist()
    }

    func addLocalSong(songID: String, toPlaylist id: String) {
        guard let index = tracks.firstIndex(where: { $0.id == songID }) else { return }
        guard let playlistIndex = playlists.firstIndex(where: { $0.id == id }) else { return }
        if !tracks[index].playlists.contains(id) {
            tracks[index].playlists.append(id)
            tracksByID[songID] = tracks[index]
            var order = playlistSongOrder[id] ?? tracks.filter { $0.playlists.contains(id) && $0.id != songID }.map(\.id)
            if !order.contains(songID) { order.append(songID) }
            playlistSongOrder[id] = order
            playlists[playlistIndex].trackCount = tracks.filter { $0.playlists.contains(id) }.count
            playlists[playlistIndex].updatedAt = Date()
            persist()
        }
    }

    func removeLocalSong(songID: String, fromPlaylist id: String) {
        guard let index = tracks.firstIndex(where: { $0.id == songID }) else { return }
        if tracks[index].playlists.contains(id) {
            tracks[index].playlists.removeAll { $0 == id }
            tracksByID[songID] = tracks[index]
            playlistSongOrder[id]?.removeAll { $0 == songID }
        }
        if let playlistIndex = playlists.firstIndex(where: { $0.id == id }) {
            playlists[playlistIndex].trackCount = tracks.filter { $0.playlists.contains(id) }.count
            playlists[playlistIndex].updatedAt = Date()
        }
        persist()
    }

    /// Playlists created on the watch before an iPhone was paired, ready to
    /// send into the sync engine.
    func pendingLocalPlaylists() -> [(id: String, name: String, songIDs: [String])] {
        playlists
            .filter { $0.id.hasPrefix("watch-") }
            .map { playlist in
                (playlist.id, playlist.name, orderedTracks(inPlaylist: playlist.id).map(\.id))
            }
    }

    func albumGroups() -> [(album: String, artist: String, tracks: [LCWLibraryTrack])] {
        var order: [String] = []
        var groups: [String: [LCWLibraryTrack]] = [:]
        for item in tracks {
            let key = "\(item.track.album)|\(item.track.artist)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        return order.compactMap { key in
            guard let items = groups[key], let first = items.first else { return nil }
            return (album: first.track.album, artist: first.track.artist, tracks: items)
        }
    }

    func artistGroups() -> [(artist: String, tracks: [LCWLibraryTrack])] {
        var order: [String] = []
        var groups: [String: [LCWLibraryTrack]] = [:]
        for item in tracks {
            let key = item.track.artist
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        return order.compactMap { key in
            guard let items = groups[key] else { return nil }
            return (artist: key, tracks: items)
        }
    }

    func track(id: String) -> LCWLibraryTrack? {
        tracksByID[id]
    }

    func restore(tracks: [LCWLibraryTrack], playlists: [LCWPlaylistSummary], updatedAt: Date?) {
        // Duplicate ids must never trap the app.
        let deduped = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.tracks = deduped.values.sorted { $0.id < $1.id }
        self.playlists = playlists
        self.lastUpdated = updatedAt
        tracksByID = Dictionary(self.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        persist()
    }

    // MARK: Local (unpaired) library changes

    func isFavorite(songID: String) -> Bool {
        tracksByID[songID]?.favorite == true
    }

    /// Toggles a favourite without a paired iPhone. The change is stored on
    /// the watch and sent to the iPhone when a pairing exists later.
    @discardableResult
    func toggleFavoriteLocally(songID: String) -> Bool {
        guard let index = tracks.firstIndex(where: { $0.id == songID }) else { return false }
        let next = !tracks[index].favorite
        tracks[index].favorite = next
        tracksByID[songID] = tracks[index]
        if next {
            localFavoriteIDs.insert(songID)
        } else {
            localFavoriteIDs.remove(songID)
        }
        persist()
        return next
    }

    /// Records a play on the watch when no iPhone is paired.
    func recordLocalPlay(songID: String) {
        guard let index = tracks.firstIndex(where: { $0.id == songID }) else { return }
        let now = Date()
        tracks[index].lastPlayedAt = now
        tracks[index].playCount += 1
        tracksByID[songID] = tracks[index]
        localPlayedAt[songID] = now
        localPlayCounts[songID] = (localPlayCounts[songID] ?? 0) + 1
        if !pendingLocalPlays.contains(songID) { pendingLocalPlays.append(songID) }
        persist()
    }

    /// Local favourites waiting to be pushed to the iPhone after pairing.
    func takeLocalFavoritesForReconciliation() -> [String] {
        Array(localFavoriteIDs)
    }

    func clearLocalFavorites(_ ids: [String]) {
        for id in ids { localFavoriteIDs.remove(id) }
        persist()
    }

    func takePendingLocalPlays() -> [String] {
        let ids = pendingLocalPlays
        pendingLocalPlays.removeAll()
        persist()
        return ids
    }

    // MARK: Persistence

    private func loadPersisted() {
        guard let data = try? Data(contentsOf: libraryURL),
              let saved = try? LCWCodec.decode(PersistedLibrary.self, from: data) else { return }
        tracks = saved.tracks
        playlists = saved.playlists
        lastUpdated = saved.updatedAt
        isSynced = saved.isSynced
        localFavoriteIDs = Set(saved.localFavoriteIDs)
        pendingLocalPlays = saved.pendingLocalPlays
        localPlayedAt = saved.localPlayedAt
        localPlayCounts = saved.localPlayCounts
        playlistSongOrder = saved.playlistSongOrder ?? [:]
        legacyOfflineTrackIDs = Set(saved.legacyOfflineTrackIDs ?? [])
        tracksByID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func persist() {
        let snapshot = PersistedLibrary(
            tracks: tracks,
            playlists: playlists,
            updatedAt: lastUpdated,
            isSynced: isSynced,
            localFavoriteIDs: Array(localFavoriteIDs),
            pendingLocalPlays: pendingLocalPlays,
            localPlayedAt: localPlayedAt,
            localPlayCounts: localPlayCounts,
            playlistSongOrder: playlistSongOrder,
            legacyOfflineTrackIDs: Array(legacyOfflineTrackIDs)
        )
        let directory = storage.root
        let url = libraryURL
        Self.ioQueue.async {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let data = try LCWCodec.encode(snapshot)
                try data.write(to: url, options: .atomic)
            } catch {
                // Persistence failure must not stop playback or the UI.
            }
        }
    }
}

extension LCWPlaybackMode {
    /// Why a mode is unavailable on this watch, or nil when it works.
    func unavailableReason(on capabilities: LWDeviceCapabilities) -> String? {
        switch self {
        case .companion:
            return nil
        case .independent:
            guard capabilities.supportsIndependentPlayback else {
                return "Listenify prepares music streams on your iPhone, so this Apple Watch controls playback on your iPhone instead."
            }
            return nil
        case .automatic:
            guard capabilities.supportsIndependentPlayback else {
                return "Automatic follows your iPhone with Companion Playback. Independent playback needs a provider that allows it on this watch."
            }
            return nil
        }
    }
}
