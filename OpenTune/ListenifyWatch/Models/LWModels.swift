import Foundation
import WatchKit

/// Top-level state of the watch app.
enum LWAppState: Equatable {
    case launching
    case needsSetup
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

/// Library metadata that came from the iPhone (or the last sync). Never
/// invents a track: everything here was received.
@MainActor
final class LWLibraryStore: ObservableObject {
    @Published private(set) var tracks: [LCWLibraryTrack] = []
    @Published private(set) var playlists: [LCWPlaylistSummary] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastUpdated: Date?

    private var tracksByID: [String: LCWLibraryTrack] = [:]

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

    func apply(_ snapshot: LCWLibrarySnapshot) {
        isLoading = false
        tracks = snapshot.tracks
        playlists = snapshot.playlists
        lastUpdated = snapshot.generatedAt
        tracksByID = Dictionary(uniqueKeysWithValues: snapshot.tracks.map { ($0.id, $0) })
    }

    func markLoading() {
        isLoading = true
    }

    /// Marks a track as playable offline after its audio was verified.
    func markOffline(trackID: String) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[index].track.isAvailableOffline = true
        tracksByID[trackID] = tracks[index]
    }

    func clearOffline(trackID: String) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[index].track.isAvailableOffline = false
        tracksByID[trackID] = tracks[index]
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
        tracks.filter { $0.playlists.contains(id) }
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
        self.tracks = tracks
        self.playlists = playlists
        self.lastUpdated = updatedAt
        tracksByID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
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
