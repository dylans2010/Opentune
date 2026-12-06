import Foundation
import OpenTunesCloudKit
import OpenTuneCore

/// Bridges native playlists to account sync. Local edits are detected by
/// comparing each playlist's `updatedAt` with the last snapshot that was
/// queued; remote changes are applied with the same newer-wins rule.
@MainActor
final class CloudPlaylistSync {
    private weak var library: Library?
    private weak var services: CloudAccountServices?
    private let paths: CloudPaths
    private var stateURL: URL?
    private var known: [String: Double] = [:]
    private var loadedAccount: OpenTunesUserID?

    init(library: Library, services: CloudAccountServices, paths: CloudPaths = CloudPaths()) {
        self.library = library
        self.services = services
        self.paths = paths
    }

    /// Queues every playlist that changed since the last observed snapshot and
    /// tombstones playlists that no longer exist locally.
    func capture() async throws {
        guard let library, let services, let accountID = services.currentAccountID else { return }
        loadStateIfNeeded(accountID: accountID)

        var present = Set<String>()
        for playlist in library.playlists {
            present.insert(playlist.id)
            let stamp = playlist.updatedAt.timeIntervalSince1970
            guard known[playlist.id] != stamp else { continue }
            let payload = try CloudCoding.encode(playlist)
            try await services.enqueue(.playlist, playlist.id, .upsert, payload: payload)
            known[playlist.id] = stamp
        }

        for id in known.keys where !present.contains(id) {
            try await services.enqueue(.playlist, id, .delete, payload: nil)
            known.removeValue(forKey: id)
        }
        saveState()
    }

    private func loadStateIfNeeded(accountID: OpenTunesUserID) {
        guard loadedAccount != accountID else { return }
        loadedAccount = accountID
        let directory = paths.accountDirectory(accountID)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = paths.file("playlist-sync-state.json", in: directory)
        stateURL = url
        if let data = try? Data(contentsOf: url),
           let stored = try? JSONDecoder().decode([String: Double].self, from: data) {
            known = stored
        } else {
            known = [:]
        }
    }

    private func saveState() {
        guard let stateURL, let data = try? JSONEncoder().encode(known) else { return }
        try? data.write(to: stateURL, options: [.atomic])
    }
}

/// Applies remote playlist records to the real library.
struct PlaylistChangeApplier: CloudChangeApplying {
    let library: Library

    func applyRemoteChange(_ change: SyncChange) async throws {
        guard change.category == SyncCategory.playlist.rawValue else { return }
        if change.action == .delete {
            await MainActor.run {
                library.applyCloudPlaylistDeletion(change.recordID)
            }
            return
        }
        guard let payload = change.payload,
              let playlist = try? CloudCoding.decode(LocalPlaylist.self, from: payload) else { return }
        await MainActor.run {
            library.applyCloudPlaylist(playlist)
        }
    }
}
