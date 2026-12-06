import Foundation
import OpenTunesCloudKit
import OpenTuneCore

/// macOS playlist bridge for account sync.
@MainActor
final class MacCloudPlaylistSync {
    private weak var library: MacLibrary?
    private weak var services: CloudAccountServices?
    private let paths: CloudPaths
    private var stateURL: URL?
    private var known: [String: Double] = [:]
    private var loadedAccount: OpenTunesUserID?

    init(library: MacLibrary, services: CloudAccountServices, paths: CloudPaths = CloudPaths()) {
        self.library = library
        self.services = services
        self.paths = paths
    }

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

struct MacPlaylistChangeApplier: CloudChangeApplying {
    let library: MacLibrary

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
