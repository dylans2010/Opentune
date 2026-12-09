import AppIntents
@preconcurrency import CoreSpotlight
import Foundation
import OpenTuneCore

/// Connects the app's Spotlight index to App Entities so Siri can find Listenify content without
/// launching the app. Songs and playlists reuse the items `SpotlightIndexer` already maintains
/// (each item is associated with its entity, so nothing is indexed twice); albums and artists are
/// indexed here, incrementally, from stable fingerprints that survive relaunches.
@MainActor
final class SiriSpotlightManager {
    static let shared = SiriSpotlightManager()

    private weak var manager: SiriManager?
    private var derivedTask: Task<Void, Never>?
    private static let fingerprintKey = "siri.spotlight.derivedFingerprints"

    private init() {}

    var isEnabled: Bool { FeatureFlags.isEnabled(FeatureFlags.spotlightIndex) && FeatureFlags.isEnabled(FeatureFlags.appIntents) }

    func attach(_ manager: SiriManager) {
        self.manager = manager
    }

    /// Called by `SpotlightIndexer` for every item it writes.
    func associate(_ item: CSSearchableItem, song: Song) {
        guard isEnabled, #available(iOS 27.0, *), let manager else { return }
        item.associateAppEntity(manager.entity(song), priority: manager.library.isLiked(song) ? 1 : 0)
    }

    func associate(_ item: CSSearchableItem, playlist: LocalPlaylist) {
        guard isEnabled, #available(iOS 27.0, *), let manager else { return }
        item.associateAppEntity(manager.entity(playlist), priority: playlist.isPinned ? 2 : 1)
    }

    /// Called after `SpotlightIndexer` finishes a pass. Debounced by the indexer itself.
    func libraryIndexDidUpdate() {
        guard isEnabled, #available(iOS 27.0, *) else { return }
        derivedTask?.cancel()
        derivedTask = Task(priority: .background) { [weak self] in
            await self?.indexDerivedEntities()
        }
    }

    /// System-driven reindex request from an `IndexedEntityQuery`.
    func reindex() async {
        guard isEnabled, let manager else { return }
        UserDefaults.standard.removeObject(forKey: Self.fingerprintKey)
        SpotlightIndexer.shared.rebuildIndex(manager.library)
    }

    func removeAll() async {
        UserDefaults.standard.removeObject(forKey: Self.fingerprintKey)
        guard #available(iOS 27.0, *) else { return }
        try? await CSSearchableIndex.default().deleteAppEntities(ofType: ListenifyAlbum.self)
        try? await CSSearchableIndex.default().deleteAppEntities(ofType: ListenifyArtist.self)
    }

    @available(iOS 27.0, *)
    private func indexDerivedEntities() async {
        guard let manager else { return }
        let albums = manager.resolver.albums(limit: .max).map(manager.entity)
        let artists = manager.resolver.artists(limit: .max).map(manager.entity)
        var current: [String: String] = [:]
        for album in albums {
            current["album:\(album.id)"] = CacheStorage.fnv1a("\(album.title)|\(album.artistName)|\(album.songCount)|\(album.artworkURL?.absoluteString ?? "")")
        }
        for artist in artists {
            current["artist:\(artist.id)"] = CacheStorage.fnv1a("\(artist.name)|\(artist.songCount)|\(artist.isFollowed)")
        }
        let previous = UserDefaults.standard.dictionary(forKey: Self.fingerprintKey) as? [String: String] ?? [:]
        guard current != previous else { return }

        let changedAlbums = albums.filter { previous["album:\($0.id)"] != current["album:\($0.id)"] }
        let changedArtists = artists.filter { previous["artist:\($0.id)"] != current["artist:\($0.id)"] }
        let removed = previous.keys.filter { current[$0] == nil }
        let removedAlbums = removed.filter { $0.hasPrefix("album:") }.map { String($0.dropFirst(6)) }
        let removedArtists = removed.filter { $0.hasPrefix("artist:") }.map { String($0.dropFirst(7)) }

        let index = CSSearchableIndex.default()
        do {
            if !removedAlbums.isEmpty { try await index.deleteAppEntities(identifiedBy: removedAlbums, ofType: ListenifyAlbum.self) }
            if !removedArtists.isEmpty { try await index.deleteAppEntities(identifiedBy: removedArtists, ofType: ListenifyArtist.self) }
            try Task.checkCancellation()
            for start in stride(from: 0, to: changedAlbums.count, by: 200) {
                try await index.indexAppEntities(Array(changedAlbums[start..<min(start + 200, changedAlbums.count)]))
                try Task.checkCancellation()
            }
            for start in stride(from: 0, to: changedArtists.count, by: 200) {
                try await index.indexAppEntities(Array(changedArtists[start..<min(start + 200, changedArtists.count)]))
                try Task.checkCancellation()
            }
            UserDefaults.standard.set(current, forKey: Self.fingerprintKey)
        } catch {
            // Leave the stored fingerprints untouched so the next pass retries the same changes.
        }
    }
}
