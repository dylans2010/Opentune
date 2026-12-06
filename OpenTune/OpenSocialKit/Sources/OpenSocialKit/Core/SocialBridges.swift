import Foundation

// MARK: - Playback Bridge

/// Snapshot of local playback state reported by the host app.
public struct SocialPlaybackEvent: Sendable, Hashable {
    public var currentTrack: SocialTrackRef?
    public var isPlaying: Bool
    public var positionSeconds: Double
    public var playbackRate: Double
    public var timestamp: Date

    public init(
        currentTrack: SocialTrackRef?,
        isPlaying: Bool,
        positionSeconds: Double,
        playbackRate: Double = 1.0,
        timestamp: Date = Date()
    ) {
        self.currentTrack = currentTrack
        self.isPlaying = isPlaying
        self.positionSeconds = positionSeconds
        self.playbackRate = playbackRate
        self.timestamp = timestamp
    }
}

/// Host-app playback integration protocol. Keeps OpenSocialKit decoupled from OpenTune's `Player`.
public protocol SocialPlaybackBridge: Sendable {
    var currentTrack: SocialTrackRef? { get async }
    var isPlaying: Bool { get async }
    var positionSeconds: Double { get async }
    var playbackRate: Double { get async }

    func play(track: SocialTrackRef, at positionSeconds: Double, rate: Double) async throws
    func pause() async
    func resume() async
    func seek(to positionSeconds: Double) async
    func setPlaybackRate(_ rate: Double) async
    func replaceQueue(_ tracks: [SocialTrackRef], startIndex: Int) async throws
    func appendToQueue(_ tracks: [SocialTrackRef]) async throws
    func playbackEvents() -> AsyncStream<SocialPlaybackEvent>
}

// MARK: - Library Bridge

/// Lightweight summary of a host-app local playlist.
public struct SocialLocalPlaylistSummary: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var description: String?
    public var trackCount: Int
    public var artworkURL: URL?

    public init(
        id: String,
        title: String,
        description: String? = nil,
        trackCount: Int = 0,
        artworkURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.trackCount = trackCount
        self.artworkURL = artworkURL
    }
}

/// Host-app library integration protocol. Keeps OpenSocialKit decoupled from OpenTune's `Library`.
public protocol SocialLibraryBridge: Sendable {
    func localPlaylists() async -> [SocialLocalPlaylistSummary]
    func songsInPlaylist(id: String) async -> [SocialTrackRef]
    @discardableResult
    func createLocalPlaylist(title: String, description: String?, tracks: [SocialTrackRef]) async throws -> String
    func addTracksToLibrary(_ tracks: [SocialTrackRef]) async throws
    func replaceLocalPlaylistTracks(id: String, tracks: [SocialTrackRef]) async throws
}

// MARK: - Recommendation Bridge

/// Host-app recommendation and intelligence integration protocol.
/// Keeps OpenSocialKit decoupled from `RecommendationKit` and `OpenTuneCore`.
public protocol SocialRecommendationBridge: Sendable {
    func localTasteProfile() async -> SocialTasteSummary
    func recommendTracks(
        for participants: [SocialTasteSummary],
        excluding excludedTrackIds: Set<String>,
        discoveryIntensity: Double,
        familiarityBalance: Double,
        limit: Int
    ) async throws -> [SocialRecommendedTrack]
    func generateGroupDJTracks(
        seedTracks: [SocialTrackRef],
        participants: [SocialTasteSummary],
        limit: Int
    ) async throws -> [SocialTrackRef]
}

// MARK: - Catalog Bridge

/// Host-app catalog resolution and search protocol.
public protocol SocialCatalogBridge: Sendable {
    func resolveTrack(id: String) async throws -> SocialTrackRef?
    func searchTracks(query: String, limit: Int) async throws -> [SocialTrackRef]
}

// MARK: - Cache Bridge

/// Metrics snapshot reported by `SocialCacheManager` to the host app's `GlobalCacheManager`.
public struct SocialCacheMetrics: Sendable, Hashable {
    public var diskBytes: Int64
    public var entryCount: Int
    public var lastPrunedAt: Date?

    public init(diskBytes: Int64 = 0, entryCount: Int = 0, lastPrunedAt: Date? = nil) {
        self.diskBytes = diskBytes
        self.entryCount = entryCount
        self.lastPrunedAt = lastPrunedAt
    }
}

/// Host-app cache coordination protocol (e.g., for `GlobalCacheManager`).
public protocol SocialCacheBridge: Sendable {
    func registerSocialCache(
        identifier: String,
        displayName: String,
        sizeProvider: @escaping @Sendable () async -> SocialCacheMetrics,
        purgeHandler: @escaping @Sendable () async -> Void
    ) async
    func reportCacheMetrics(_ metrics: SocialCacheMetrics, for identifier: String) async
}

// MARK: - Bridge Container

/// Bundles optional host-app bridges injected into `SocialEcosystem`.
public struct SocialHostBridges: Sendable {
    public var playback: (any SocialPlaybackBridge)?
    public var library: (any SocialLibraryBridge)?
    public var recommendation: (any SocialRecommendationBridge)?
    public var catalog: (any SocialCatalogBridge)?
    public var cache: (any SocialCacheBridge)?

    public init(
        playback: (any SocialPlaybackBridge)? = nil,
        library: (any SocialLibraryBridge)? = nil,
        recommendation: (any SocialRecommendationBridge)? = nil,
        catalog: (any SocialCatalogBridge)? = nil,
        cache: (any SocialCacheBridge)? = nil
    ) {
        self.playback = playback
        self.library = library
        self.recommendation = recommendation
        self.catalog = catalog
        self.cache = cache
    }
}
