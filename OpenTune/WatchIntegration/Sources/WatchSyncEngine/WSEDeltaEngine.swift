import Foundation

/// Tombstone for a deleted entity so a late update cannot bring it back.
public struct WSETombstone: Codable, Sendable, Equatable {
    public var entityID: String
    public var entityType: WSEEntityType
    public var revision: Int64
    public var mutationID: String
    public var deletedAt: Date

    public init(entityID: String, entityType: WSEEntityType, revision: Int64, mutationID: String, deletedAt: Date = Date()) {
        self.entityID = entityID
        self.entityType = entityType
        self.revision = revision
        self.mutationID = mutationID
        self.deletedAt = deletedAt
    }
}

/// Remembers applied mutation ids so a duplicate submission is acknowledged
/// without being applied twice.
public struct WSEAppliedMutations: Codable, Sendable, Equatable {
    public private(set) var appliedAt: [String: Date]
    public let capacity: Int

    public init(appliedAt: [String: Date] = [:], capacity: Int = 10_000) {
        self.appliedAt = appliedAt
        self.capacity = capacity
    }

    public func contains(_ mutationID: String) -> Bool {
        appliedAt[mutationID] != nil
    }

    public mutating func record(_ mutationID: String, at date: Date = Date()) {
        appliedAt[mutationID] = date
        if appliedAt.count > capacity {
            let ordered = appliedAt.sorted { $0.value < $1.value }
            for entry in ordered.prefix(appliedAt.count - capacity) {
                appliedAt.removeValue(forKey: entry.key)
            }
        }
    }

    public mutating func prune(olderThan date: Date) {
        appliedAt = appliedAt.filter { $0.value >= date }
    }
}

public struct WSEMutationContext: Sendable {
    public var accountScope: String
    public var authoritativeDeviceID: String
    public var nextRevision: Int64
    public var logicalClock: Int64
    public var maximumSchemaVersion: Int

    public init(
        accountScope: String,
        authoritativeDeviceID: String,
        nextRevision: Int64,
        logicalClock: Int64 = 0,
        maximumSchemaVersion: Int = WSEConstants.schemaVersion
    ) {
        self.accountScope = accountScope
        self.authoritativeDeviceID = authoritativeDeviceID
        self.nextRevision = nextRevision
        self.logicalClock = logicalClock
        self.maximumSchemaVersion = maximumSchemaVersion
    }
}

public struct WSEMutationOutcome: Sendable {
    public var snapshot: WSESongLibrarySnapshot
    public var accepted: [WSEChangeRecord]
    public var rejected: [WSEMutationRejection]
    public var tombstones: [String: WSETombstone]
    public var applied: WSEAppliedMutations
    public var context: WSEMutationContext
    /// Changes rebased onto the authoritative revision, ready to send back.
    public var delta: WSELibraryDelta?
}

/// Deterministic delta computation, change application and conflict
/// resolution. All decisions use revisions, the logical clock and device ids —
/// never wall-clock ordering alone.
public enum WSEDeltaEngine {
    // MARK: Diff

    public static func diff(
        from old: WSESongLibrarySnapshot,
        to new: WSESongLibrarySnapshot,
        sourceDeviceID: String,
        accountScope: String,
        baseRevision: Int64,
        logicalClock: Int64 = 0
    ) -> [WSEChangeRecord] {
        let oldClean = old.normalized()
        let newClean = new.normalized()
        var changes: [WSEChangeRecord] = []
        let clock = logicalClock + 1

        func record(_ entityID: String, _ entityType: WSEEntityType, _ kind: WSEChangeKind, _ payload: WSEChangePayload = WSEChangePayload()) {
            changes.append(WSEChangeRecord(
                entityID: entityID,
                entityType: entityType,
                kind: kind,
                sourceDeviceID: sourceDeviceID,
                accountScope: accountScope,
                baseRevision: baseRevision,
                logicalClock: clock,
                payload: payload
            ))
        }

        // Songs
        // Duplicate ids in persisted data must never trap the sync engine.
        let oldSongs = Dictionary(oldClean.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newSongs = Dictionary(newClean.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for song in newClean.songs {
            if let previous = oldSongs[song.id] {
                if previous != song {
                    record(song.id, .song, .songUpdated, WSEChangePayload(song: song))
                }
            } else {
                record(song.id, .song, .songAdded, WSEChangePayload(song: song))
            }
        }
        for song in oldClean.songs where newSongs[song.id] == nil {
            record(song.id, .song, .songRemoved)
        }

        // Playlists
        let oldPlaylists = Dictionary(oldClean.playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newPlaylists = Dictionary(newClean.playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for playlist in newClean.playlists {
            guard let previous = oldPlaylists[playlist.id] else {
                record(playlist.id, .playlist, .playlistCreated, WSEChangePayload(playlist: playlist))
                continue
            }
            if previous == playlist { continue }
            if previous.name != playlist.name {
                record(playlist.id, .playlist, .playlistRenamed, WSEChangePayload(playlistID: playlist.id, name: playlist.name))
            }
            if previous.descriptionText != playlist.descriptionText
                || previous.artworkPath != playlist.artworkPath
                || previous.folderID != playlist.folderID {
                // Rename travels as its own change; keep the full record too.
                record(playlist.id, .playlist, .playlistUpdated, WSEChangePayload(playlist: playlist))
            }
            if previous.songIDs != playlist.songIDs {
                let oldSet = Set(previous.songIDs)
                let newSet = Set(playlist.songIDs)
                if oldSet == newSet {
                    record(playlist.id, .playlist, .playlistReordered, WSEChangePayload(playlistID: playlist.id, songIDs: playlist.songIDs))
                } else {
                    for (position, songID) in playlist.songIDs.enumerated() where !oldSet.contains(songID) {
                        record(playlist.id, .playlist, .songAddedToPlaylist, WSEChangePayload(songID: songID, playlistID: playlist.id, position: position))
                    }
                    for songID in previous.songIDs where !newSet.contains(songID) {
                        record(playlist.id, .playlist, .songRemovedFromPlaylist, WSEChangePayload(songID: songID, playlistID: playlist.id))
                    }
                }
            }
        }
        for playlist in oldClean.playlists where newPlaylists[playlist.id] == nil {
            record(playlist.id, .playlist, .playlistDeleted)
        }

        // Favorites, albums, artists
        let oldFavorites = Set(oldClean.favoriteSongIDs)
        let newFavorites = Set(newClean.favoriteSongIDs)
        for songID in newClean.favoriteSongIDs where !oldFavorites.contains(songID) {
            record(songID, .favorite, .favoriteAdded, WSEChangePayload(songID: songID))
        }
        for songID in oldClean.favoriteSongIDs where !newFavorites.contains(songID) {
            record(songID, .favorite, .favoriteRemoved, WSEChangePayload(songID: songID))
        }
        let oldAlbums = Set(oldClean.savedAlbums)
        let newAlbums = Set(newClean.savedAlbums)
        for album in newClean.savedAlbums where !oldAlbums.contains(album) {
            record(album, .album, .albumSaved, WSEChangePayload(album: album))
        }
        for album in oldClean.savedAlbums where !newAlbums.contains(album) {
            record(album, .album, .albumRemoved, WSEChangePayload(album: album))
        }
        let oldArtists = Set(oldClean.savedArtists)
        let newArtists = Set(newClean.savedArtists)
        for artist in newClean.savedArtists where !oldArtists.contains(artist) {
            record(artist, .artist, .artistSaved, WSEChangePayload(artist: artist))
        }
        for artist in oldClean.savedArtists where !newArtists.contains(artist) {
            record(artist, .artist, .artistRemoved, WSEChangePayload(artist: artist))
        }

        // Preferences
        let oldPrefs = oldClean.playbackPreferences
        let newPrefs = newClean.playbackPreferences
        func preference(_ key: String, _ oldValue: String?, _ newValue: String?) {
            guard oldValue != newValue else { return }
            record("preference.\(key)", .preference, .preferenceChanged, WSEChangePayload(preferenceKey: key, preferenceValue: newValue ?? ""))
        }
        preference("playbackMode", oldPrefs.playbackMode, newPrefs.playbackMode)
        preference("shuffleEnabled", String(oldPrefs.shuffleEnabled), String(newPrefs.shuffleEnabled))
        preference("repeatMode", oldPrefs.repeatMode, newPrefs.repeatMode)
        func describe(_ value: Double?) -> String? {
            guard let value else { return nil }
            return String(value)
        }
        preference("volume", describe(oldPrefs.volume), describe(newPrefs.volume))
        preference("crossfadeSeconds", describe(oldPrefs.crossfadeSeconds), describe(newPrefs.crossfadeSeconds))
        for key in Set(oldPrefs.extra.keys).union(newPrefs.extra.keys).sorted() {
            preference("extra.\(key)", oldPrefs.extra[key], newPrefs.extra[key])
        }
        for key in Set(oldClean.libraryPreferences.keys).union(newClean.libraryPreferences.keys).sorted() {
            preference("library.\(key)", oldClean.libraryPreferences[key], newClean.libraryPreferences[key])
        }

        // History
        if oldClean.recentlyPlayed != newClean.recentlyPlayed {
            record("history", .history, .historyUpdated, WSEChangePayload(history: newClean.recentlyPlayed))
        }
        return changes
    }

    // MARK: Apply authoritative delta

    /// Applies an authoritative delta to the local snapshot. Returns the new
    /// snapshot, or throws `.journalGap` when the delta does not follow the
    /// local revision and a replacement snapshot is needed.
    public static func apply(delta: WSELibraryDelta, to snapshot: WSESongLibrarySnapshot) throws -> WSESongLibrarySnapshot {
        if delta.targetRevision <= snapshot.revision {
            return snapshot
        }
        guard !delta.requiresSnapshot else { throw WSEError.journalGap(snapshot.revision) }
        guard delta.baseRevision == snapshot.revision else {
            throw WSEError.journalGap(snapshot.revision)
        }
        var working = snapshot
        let ordered = delta.changes.sorted { lhs, rhs in
            if lhs.revision != rhs.revision { return lhs.revision < rhs.revision }
            return lhs.mutationID < rhs.mutationID
        }
        for change in ordered {
            try applyChange(change, to: &working)
        }
        working.revision = delta.targetRevision
        return working
    }

    /// Applies a single change. Missing targets are treated idempotently where
    /// possible so replaying a delta never corrupts the library.
    public static func applyChange(_ change: WSEChangeRecord, to snapshot: inout WSESongLibrarySnapshot) throws {
        let p = change.payload
        switch change.kind {
        case .songAdded, .songUpdated:
            guard let song = p.song else { throw WSEError.mutationRejected("song payload missing") }
            if let index = snapshot.songs.firstIndex(where: { $0.id == song.id }) {
                snapshot.songs[index] = song
            } else {
                snapshot.songs.append(song)
            }
        case .songRemoved:
            snapshot.songs.removeAll { $0.id == change.entityID }
            snapshot.favoriteSongIDs.removeAll { $0 == change.entityID }
            snapshot.recentlyPlayed.removeAll { $0.songID == change.entityID }
            for index in snapshot.playlists.indices {
                snapshot.playlists[index].songIDs.removeAll { $0 == change.entityID }
            }
        case .playlistCreated, .playlistUpdated:
            guard var playlist = p.playlist else { throw WSEError.mutationRejected("playlist payload missing") }
            playlist.id = change.entityID
            if let index = snapshot.playlists.firstIndex(where: { $0.id == playlist.id }) {
                snapshot.playlists[index] = playlist
            } else {
                snapshot.playlists.append(playlist)
            }
        case .playlistDeleted:
            snapshot.playlists.removeAll { $0.id == change.entityID }
            for index in snapshot.folders.indices {
                snapshot.folders[index].playlistIDs.removeAll { $0 == change.entityID }
            }
        case .playlistRenamed:
            guard let name = p.name,
                  let index = snapshot.playlists.firstIndex(where: { $0.id == change.entityID }) else { return }
            snapshot.playlists[index].name = name
        case .playlistReordered:
            guard let songIDs = p.songIDs,
                  let index = snapshot.playlists.firstIndex(where: { $0.id == change.entityID }) else { return }
            snapshot.playlists[index].songIDs = songIDs
        case .songAddedToPlaylist:
            guard let playlistID = p.playlistID ?? Optional(change.entityID),
                  let songID = p.songID,
                  let index = snapshot.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
            if let position = p.position, position >= 0, position <= snapshot.playlists[index].songIDs.count {
                snapshot.playlists[index].songIDs.insert(songID, at: position)
            } else if !snapshot.playlists[index].songIDs.contains(songID) {
                snapshot.playlists[index].songIDs.append(songID)
            }
        case .songRemovedFromPlaylist:
            guard let playlistID = p.playlistID ?? Optional(change.entityID),
                  let songID = p.songID,
                  let index = snapshot.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
            snapshot.playlists[index].songIDs.removeAll { $0 == songID }
        case .favoriteAdded:
            let songID = p.songID ?? change.entityID
            if !snapshot.favoriteSongIDs.contains(songID) {
                snapshot.favoriteSongIDs.append(songID)
            }
        case .favoriteRemoved:
            let songID = p.songID ?? change.entityID
            snapshot.favoriteSongIDs.removeAll { $0 == songID }
        case .albumSaved:
            let album = p.album ?? change.entityID
            if !snapshot.savedAlbums.contains(album) { snapshot.savedAlbums.append(album) }
        case .albumRemoved:
            let album = p.album ?? change.entityID
            snapshot.savedAlbums.removeAll { $0 == album }
        case .artistSaved:
            let artist = p.artist ?? change.entityID
            if !snapshot.savedArtists.contains(artist) { snapshot.savedArtists.append(artist) }
        case .artistRemoved:
            let artist = p.artist ?? change.entityID
            snapshot.savedArtists.removeAll { $0 == artist }
        case .preferenceChanged:
            guard let key = p.preferenceKey else { return }
            let value = p.preferenceValue
            switch key {
            case "playbackMode": snapshot.playbackPreferences.playbackMode = value ?? "companion"
            case "shuffleEnabled": snapshot.playbackPreferences.shuffleEnabled = value == "true"
            case "repeatMode": snapshot.playbackPreferences.repeatMode = value ?? "off"
            case "volume": snapshot.playbackPreferences.volume = value.flatMap(Double.init)
            case "crossfadeSeconds": snapshot.playbackPreferences.crossfadeSeconds = value.flatMap(Double.init)
            default:
                if key.hasPrefix("extra.") {
                    let extraKey = String(key.dropFirst("extra.".count))
                    if let value { snapshot.playbackPreferences.extra[extraKey] = value }
                    else { snapshot.playbackPreferences.extra.removeValue(forKey: extraKey) }
                } else if key.hasPrefix("library.") {
                    let libraryKey = String(key.dropFirst("library.".count))
                    if let value { snapshot.libraryPreferences[libraryKey] = value }
                    else { snapshot.libraryPreferences.removeValue(forKey: libraryKey) }
                }
            }
        case .historyUpdated:
            snapshot.recentlyPlayed = p.history ?? []
        }
    }

    // MARK: Bidirectional mutations with deterministic conflicts

    public static func apply(
        mutations batch: WSEMutationBatch,
        to snapshot: WSESongLibrarySnapshot,
        context: inout WSEMutationContext,
        applied: inout WSEAppliedMutations,
        tombstones: inout [String: WSETombstone]
    ) -> WSEMutationOutcome {
        var working = snapshot
        var accepted: [WSEChangeRecord] = []
        var appliedChanges: [WSEChangeRecord] = []
        var rejected: [WSEMutationRejection] = []
        // Deterministic processing order for concurrent mutations from both
        // devices: base revision, then logical clock, then device id, then id.
        let ordered = batch.mutations.sorted { lhs, rhs in
            if lhs.baseRevision != rhs.baseRevision { return lhs.baseRevision < rhs.baseRevision }
            if lhs.logicalClock != rhs.logicalClock { return lhs.logicalClock < rhs.logicalClock }
            if lhs.sourceDeviceID != rhs.sourceDeviceID { return lhs.sourceDeviceID < rhs.sourceDeviceID }
            return lhs.mutationID < rhs.mutationID
        }
        context.logicalClock = max(context.logicalClock, batch.mutations.map(\.logicalClock).max() ?? 0)

        for var mutation in ordered {
            if applied.contains(mutation.mutationID) {
                // Duplicate: acknowledge without applying again.
                accepted.append(mutation)
                continue
            }
            if mutation.accountScope != context.accountScope {
                rejected.append(WSEMutationRejection(mutationID: mutation.mutationID, reason: "account mismatch"))
                continue
            }
            if mutation.schemaVersion > context.maximumSchemaVersion {
                rejected.append(WSEMutationRejection(mutationID: mutation.mutationID, reason: "unsupported schema"))
                continue
            }
            if let tombstone = tombstones[mutation.entityID],
               tombstone.revision > mutation.baseRevision,
               mutation.kind != .playlistCreated,
               mutation.kind != .songAdded {
                rejected.append(WSEMutationRejection(mutationID: mutation.mutationID, reason: "deleted"))
                continue
            }
            if let problem = validateDependencies(mutation, in: working) {
                rejected.append(WSEMutationRejection(mutationID: mutation.mutationID, reason: problem))
                continue
            }
            context.nextRevision += 1
            mutation.revision = context.nextRevision
            context.logicalClock += 1
            mutation.logicalClock = context.logicalClock
            do {
                try applyChange(mutation, to: &working)
            } catch {
                rejected.append(WSEMutationRejection(mutationID: mutation.mutationID, reason: error.localizedDescription))
                continue
            }
            applied.record(mutation.mutationID)
            appliedChanges.append(mutation)
            switch mutation.kind {
            case .playlistDeleted, .songRemoved:
                tombstones[mutation.entityID] = WSETombstone(
                    entityID: mutation.entityID,
                    entityType: mutation.entityType,
                    revision: mutation.revision,
                    mutationID: mutation.mutationID
                )
            case .songAdded, .playlistCreated:
                // A record created after a delete clears its tombstone.
                tombstones.removeValue(forKey: mutation.entityID)
            default:
                break
            }
            accepted.append(mutation)
        }

        working.revision = context.nextRevision
        let clean = working.normalized()
        let delta: WSELibraryDelta?
        if appliedChanges.isEmpty {
            delta = nil
        } else {
            delta = WSELibraryDelta(
                baseRevision: snapshot.revision,
                targetRevision: context.nextRevision,
                changes: appliedChanges.sorted { $0.revision < $1.revision }
            )
        }
        return WSEMutationOutcome(
            snapshot: clean,
            accepted: accepted,
            rejected: rejected,
            tombstones: tombstones,
            applied: applied,
            context: context,
            delta: delta
        )
    }

    private static func validateDependencies(_ mutation: WSEChangeRecord, in snapshot: WSESongLibrarySnapshot) -> String? {
        let p = mutation.payload
        switch mutation.kind {
        case .songAddedToPlaylist:
            let playlistID = p.playlistID ?? mutation.entityID
            guard snapshot.playlists.contains(where: { $0.id == playlistID }) else {
                return "missing playlist \(playlistID)"
            }
            if let songID = p.songID, !snapshot.songs.contains(where: { $0.id == songID }) {
                return "missing song \(songID)"
            }
            return nil
        case .songRemovedFromPlaylist, .playlistRenamed, .playlistReordered:
            let playlistID = p.playlistID ?? mutation.entityID
            guard snapshot.playlists.contains(where: { $0.id == playlistID }) else {
                return "missing playlist \(playlistID)"
            }
            return nil
        case .playlistUpdated:
            if p.playlist == nil { return "missing playlist payload" }
            return nil
        case .favoriteAdded, .favoriteRemoved:
            let songID = p.songID ?? mutation.entityID
            if mutation.kind == .favoriteAdded, !snapshot.songs.contains(where: { $0.id == songID }) {
                return "missing song \(songID)"
            }
            return nil
        case .songUpdated:
            if p.song == nil { return "missing song payload" }
            return nil
        default:
            return nil
        }
    }
}

/// Authoritative change journal on the iPhone. When the watch's revision is
/// older than the oldest record kept, sync answers with a fresh snapshot
/// instead of a delta.
public struct WSEChangeJournal: Codable, Sendable, Equatable {
    public var oldestRevision: Int64
    public var latestRevision: Int64
    public var records: [WSEChangeRecord]
    public var maximumRecords: Int
    public var retentionRevisions: Int64

    public init(
        oldestRevision: Int64 = 0,
        latestRevision: Int64 = 0,
        records: [WSEChangeRecord] = [],
        maximumRecords: Int = WSEConstants.journalMaximumRecords,
        retentionRevisions: Int64 = WSEConstants.journalRetentionRevisions
    ) {
        self.oldestRevision = oldestRevision
        self.latestRevision = latestRevision
        self.records = records
        self.maximumRecords = maximumRecords
        self.retentionRevisions = retentionRevisions
    }

    /// Appends authoritative changes and enforces retention.
    public mutating func append(contentsOf changes: [WSEChangeRecord]) {
        guard !changes.isEmpty else { return }
        records.append(contentsOf: changes.sorted { $0.revision < $1.revision })
        latestRevision = max(latestRevision, changes.map(\.revision).max() ?? latestRevision)
        prune()
    }

    public mutating func prune() {
        let oldestAllowed = max(1, latestRevision - retentionRevisions + 1)
        if oldestRevision == 0 {
            oldestRevision = oldestAllowed
        } else {
            oldestRevision = max(oldestRevision, oldestAllowed)
        }
        records.removeAll { $0.revision < oldestRevision }
        if records.count > maximumRecords {
            let drop = records.count - maximumRecords
            records.removeFirst(drop)
            if let first = records.first {
                oldestRevision = max(oldestRevision, first.revision)
            }
        } else if records.isEmpty, latestRevision > 0 {
            // Nothing retained for an old revision range: a watch behind the
            // latest revision needs a fresh snapshot.
            oldestRevision = latestRevision + 1
        }
    }

    /// Changes after `revision`. Returns nil when a snapshot is needed: the
    /// watch is behind the retained range or ahead of the authoritative one.
    public func changes(since revision: Int64) -> [WSEChangeRecord]? {
        if revision == latestRevision { return [] }
        if revision > latestRevision { return nil }
        if oldestRevision == 0 || revision < oldestRevision - 1 { return nil }
        if records.isEmpty { return nil }
        func firstRevision() -> Int64? { records.first?.revision }
        if let first = firstRevision(), revision + 1 < first { return nil }
        return records.filter { $0.revision > revision }
    }

    public mutating func reset(revision: Int64) {
        oldestRevision = revision
        latestRevision = revision
        records = []
    }
}
