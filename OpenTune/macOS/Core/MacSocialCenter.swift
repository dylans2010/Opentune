import AppKit
import Combine
import Foundation
import OpenAuthKit
import OpenSocialKit
import OpenTuneCore
import RecommendationKit

// MARK: - Song <-> SocialTrackRef Conversion

extension Song {
    var asSocialTrackRef: SocialTrackRef {
        let durationSeconds: Double? = durationMs > 0 ? Double(durationMs) / 1000.0 : nil
        return SocialTrackRef(
            id: videoId,
            videoId: videoId,
            title: title,
            artist: artist,
            album: albumName,
            durationSeconds: durationSeconds,
            artworkURL: thumbnailUrl.flatMap(URL.init(string:))
        )
    }
}

extension SocialTrackRef {
    var asSong: Song {
        let formattedDuration: String? = durationSeconds.flatMap { secs in
            guard secs.isFinite, secs > 0 else { return nil }
            let total = Int(secs)
            return String(format: "%d:%02d", total / 60, total % 60)
        }
        return Song(
            videoId: videoId ?? id,
            title: title,
            artist: artist,
            thumbnailUrl: artworkURL?.absoluteString,
            durationText: formattedDuration,
            albumName: album
        )
    }
}

// MARK: - Social Section Enum

enum MacSocialSection: String, CaseIterable, Hashable, Identifiable, Sendable {
    case hub = "Social Hub"
    case friends = "Friends"
    case messages = "Messages"
    case sharedPlaylists = "Shared Playlists"
    case collaborativePlaylists = "Collaborative"
    case blend = "Blend"
    case musicRooms = "Music Rooms"
    case groupDiscovery = "Group Discovery"
    case musicDrop = "Music Drop"
    case invitations = "Invitations"

    var id: String { rawValue }
    var title: String { rawValue }

    var systemImage: String {
        switch self {
        case .hub: return "person.2.wave.2"
        case .friends: return "person.2"
        case .messages: return "bubble.left.and.bubble.right"
        case .sharedPlaylists: return "waveform.badge.plus"
        case .collaborativePlaylists: return "music.note.list"
        case .blend: return "circle.lefthalf.filled.righthalf.striped.horizontal"
        case .musicRooms: return "hifispeaker.2"
        case .groupDiscovery: return "sparkles"
        case .musicDrop: return "dot.radiowaves.left.and.right"
        case .invitations: return "envelope.badge"
        }
    }

    var subtitle: String {
        switch self {
        case .hub: return "Your social overview, listening activity, and active sessions"
        case .friends: return "Friends, live listening status, requests, and user search"
        case .messages: return "Direct and group chats with interactive music sharing"
        case .sharedPlaylists: return "Live synchronized listening sessions and shared queues"
        case .collaborativePlaylists: return "Co-edit playlists with role-based access and history"
        case .blend: return "Taste-blended playlists and musical compatibility"
        case .musicRooms: return "Persistent spaces for chat, pinned music, and live sessions"
        case .groupDiscovery: return "Discover and vote on new music together in real time"
        case .musicDrop: return "Share songs, playlists, and invites with nearby devices"
        case .invitations: return "Pending invitations, Listen Along requests, and notifications"
        }
    }
}

// MARK: - Concrete macOS Bridges

final class MacSocialPlaybackBridge: SocialPlaybackBridge, @unchecked Sendable {
    private let player: MacPlayer
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<SocialPlaybackEvent>.Continuation] = [:]
    private var cancellables: Set<AnyCancellable> = []

    init(player: MacPlayer) {
        self.player = player
        Task { @MainActor [weak self, weak player] in
            guard let self, let player else { return }
            self.bindPlayer(player)
        }
    }

    var currentTrack: SocialTrackRef? {
        get async {
            await MainActor.run { player.current?.asSocialTrackRef }
        }
    }

    var isPlaying: Bool {
        get async {
            await MainActor.run { player.isPlaying }
        }
    }

    var positionSeconds: Double {
        get async {
            await MainActor.run { player.position }
        }
    }

    var playbackRate: Double {
        get async {
            await MainActor.run { Double(player.playbackRate) }
        }
    }

    func play(track: SocialTrackRef, at positionSeconds: Double, rate: Double) async throws {
        await MainActor.run {
            let song = track.asSong
            if player.current?.videoId != song.videoId {
                player.play(song)
            } else if !player.isPlaying {
                player.toggle()
            }
            if abs(Double(player.playbackRate) - rate) > 0.01 {
                player.setPlaybackRate(Float(rate))
            }
            if positionSeconds > 0.5 {
                player.seek(to: positionSeconds)
            }
        }
    }

    func pause() async {
        await MainActor.run {
            player.pause()
        }
    }

    func resume() async {
        await MainActor.run {
            if !player.isPlaying {
                player.toggle()
            }
        }
    }

    func seek(to positionSeconds: Double) async {
        await MainActor.run {
            player.seek(to: positionSeconds)
        }
    }

    func setPlaybackRate(_ rate: Double) async {
        await MainActor.run {
            player.setPlaybackRate(Float(rate))
        }
    }

    func replaceQueue(_ tracks: [SocialTrackRef], startIndex: Int) async throws {
        let songs = tracks.map(\.asSong)
        await MainActor.run {
            guard !songs.isEmpty else {
                player.pause()
                return
            }
            let clampedIndex = max(0, min(startIndex, songs.count - 1))
            player.playAll(songs, startingAt: clampedIndex)
        }
    }

    func appendToQueue(_ tracks: [SocialTrackRef]) async throws {
        let songs = tracks.map(\.asSong)
        await MainActor.run {
            for song in songs {
                player.enqueue(song)
            }
        }
    }

    func playbackEvents() -> AsyncStream<SocialPlaybackEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            self.addContinuation(id: id, continuation: continuation)
            Task { @MainActor [weak self] in
                guard let self else { return }
                continuation.yield(self.currentSnapshot())
            }
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(id: id)
            }
        }
    }

    @MainActor
    private func bindPlayer(_ player: MacPlayer) {
        player.$current
            .removeDuplicates { $0?.videoId == $1?.videoId }
            .sink { [weak self] _ in
                self?.emitCurrentSnapshot()
            }
            .store(in: &cancellables)

        player.$isPlaying
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.emitCurrentSnapshot()
            }
            .store(in: &cancellables)

        player.$playbackRate
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.emitCurrentSnapshot()
            }
            .store(in: &cancellables)
    }

    @MainActor
    private func currentSnapshot() -> SocialPlaybackEvent {
        SocialPlaybackEvent(
            currentTrack: player.current?.asSocialTrackRef,
            isPlaying: player.isPlaying,
            positionSeconds: player.position,
            playbackRate: Double(player.playbackRate),
            timestamp: Date()
        )
    }

    @MainActor
    private func emitCurrentSnapshot() {
        let event = currentSnapshot()
        let active = snapshotContinuations()
        for continuation in active {
            continuation.yield(event)
        }
    }

    private func addContinuation(id: UUID, continuation: AsyncStream<SocialPlaybackEvent>.Continuation) {
        lock.lock()
        continuations[id] = continuation
        lock.unlock()
    }

    private func removeContinuation(id: UUID) {
        lock.lock()
        continuations.removeValue(forKey: id)
        lock.unlock()
    }

    private func snapshotContinuations() -> [AsyncStream<SocialPlaybackEvent>.Continuation] {
        lock.lock()
        let values = Array(continuations.values)
        lock.unlock()
        return values
    }
}

final class MacSocialLibraryBridge: SocialLibraryBridge, @unchecked Sendable {
    private let library: MacLibrary

    init(library: MacLibrary) {
        self.library = library
    }

    func localPlaylists() async -> [SocialLocalPlaylistSummary] {
        await MainActor.run {
            library.playlists.map { playlist in
                SocialLocalPlaylistSummary(
                    id: playlist.id,
                    title: playlist.name,
                    description: playlist.description,
                    trackCount: playlist.songs.count,
                    artworkURL: playlist.covers.first.flatMap(URL.init(string:))
                )
            }
        }
    }

    func songsInPlaylist(id: String) async -> [SocialTrackRef] {
        await MainActor.run {
            library.playlists
                .first(where: { $0.id == id })?
                .songs
                .map(\.asSocialTrackRef) ?? []
        }
    }

    @discardableResult
    func createLocalPlaylist(title: String, description: String?, tracks: [SocialTrackRef]) async throws -> String {
        let songs = tracks.map(\.asSong)
        return await MainActor.run {
            library.createPlaylist(title, description: description, songs: songs)
        }
    }

    func addTracksToLibrary(_ tracks: [SocialTrackRef]) async throws {
        let songs = tracks.map(\.asSong)
        await MainActor.run {
            for song in songs where !library.isLiked(song) {
                library.toggleLike(song)
            }
        }
    }

    func replaceLocalPlaylistTracks(id: String, tracks: [SocialTrackRef]) async throws {
        let songs = tracks.map(\.asSong)
        await MainActor.run {
            library.store.setPlaylistSongs(id, songs, at: Date())
            library.refresh()
        }
    }
}

final class MacSocialCatalogBridge: SocialCatalogBridge, @unchecked Sendable {
    private let library: MacLibrary
    private let search: MusicCatalogSearch

    init(library: MacLibrary, search: MusicCatalogSearch = .shared) {
        self.library = library
        self.search = search
    }

    func resolveTrack(id: String) async throws -> SocialTrackRef? {
        if let local = await MainActor.run(body: {
            library.allLibrarySongs.first(where: { $0.videoId == id })
                ?? library.liked.first(where: { $0.videoId == id })
                ?? library.recent.first(where: { $0.videoId == id })
        }) {
            return local.asSocialTrackRef
        }

        let (results, _) = try await search.page(id, params: MusicCatalogSearch.songsParams, retry: .none)
        let songs = MusicCatalogSearch.songs(from: results)
        if let exact = songs.first(where: { $0.videoId == id }) {
            return exact.asSocialTrackRef
        }
        return songs.first?.asSocialTrackRef
    }

    func searchTracks(query: String, limit: Int) async throws -> [SocialTrackRef] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let (results, _) = try await search.page(trimmed, params: MusicCatalogSearch.songsParams, retry: .none)
        let songs = MusicCatalogSearch.songs(from: results)
        return Array(songs.prefix(max(1, limit))).map(\.asSocialTrackRef)
    }
}

final class MacSocialRecommendationBridge: SocialRecommendationBridge, @unchecked Sendable {
    private let library: MacLibrary
    private let search: MusicCatalogSearch
    private let authUserIdProvider: @Sendable () async -> String

    init(
        library: MacLibrary,
        search: MusicCatalogSearch = .shared,
        authUserIdProvider: @escaping @Sendable () async -> String
    ) {
        self.library = library
        self.search = search
        self.authUserIdProvider = authUserIdProvider
    }

    func localTasteProfile() async -> SocialTasteSummary {
        let uid = await authUserIdProvider()
        return await MainActor.run {
            let liked = library.liked
            let recent = library.recent
            let all = library.allLibrarySongs
            let combined = recent + liked + all

            var artistCounts: [String: Double] = [:]
            var genreCounts: [String: Double] = [:]
            for song in combined {
                let artistKey = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                if !artistKey.isEmpty {
                    let weight = library.isLiked(song) ? 2.0 : 1.0
                    artistCounts[artistKey, default: 0] += weight
                }
                if let genre = song.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty {
                    genreCounts[genre, default: 0] += 1.0
                }
            }

            let maxArtist = max(artistCounts.values.max() ?? 1.0, 1.0)
            let topArtists = Dictionary(
                uniqueKeysWithValues: artistCounts
                    .sorted { $0.value > $1.value }
                    .prefix(20)
                    .map { ($0.key, $0.value / maxArtist) }
            )

            let maxGenre = max(genreCounts.values.max() ?? 1.0, 1.0)
            let topGenres = Dictionary(
                uniqueKeysWithValues: genreCounts
                    .sorted { $0.value > $1.value }
                    .prefix(12)
                    .map { ($0.key, $0.value / maxGenre) }
            )

            var seen = Set<String>()
            let topTracks = (recent + liked)
                .filter { seen.insert($0.videoId).inserted }
                .prefix(25)
                .map(\.asSocialTrackRef)

            return SocialTasteSummary(
                userId: uid,
                topGenres: topGenres,
                topArtists: topArtists,
                moodWeights: [:],
                topTrackIds: topTracks.map(\.id),
                recentTrackRefs: Array(topTracks),
                updatedAt: Date()
            )
        }
    }

    func recommendTracks(
        for participants: [SocialTasteSummary],
        excluding excludedTrackIds: Set<String>,
        discoveryIntensity: Double,
        familiarityBalance: Double,
        limit: Int
    ) async throws -> [SocialRecommendedTrack] {
        let boundedLimit = max(1, min(limit, 50))
        var candidates: [SocialRecommendedTrack] = []
        var seenIds = excludedTrackIds

        // 1. Familiar overlap & participant recent tracks
        if familiarityBalance > 0.15 {
            var trackContributors: [String: Set<String>] = [:]
            var trackById: [String: SocialTrackRef] = [:]
            for participant in participants {
                for ref in participant.recentTrackRefs {
                    trackById[ref.id] = ref
                    trackContributors[ref.id, default: []].insert(participant.userId)
                }
            }

            let rankedFamiliar = trackById.values.sorted { lhs, rhs in
                (trackContributors[lhs.id]?.count ?? 0) > (trackContributors[rhs.id]?.count ?? 0)
            }
            for ref in rankedFamiliar where seenIds.insert(ref.id).inserted {
                let contributors = Array(trackContributors[ref.id] ?? [])
                let sharedBoost = contributors.count > 1 ? 0.9 : 0.72
                let reason = contributors.count > 1
                    ? "Loved by \(contributors.count) listeners in this group"
                    : "From group listening history"
                candidates.append(
                    SocialRecommendedTrack(
                        track: ref,
                        score: sharedBoost * (0.5 + familiarityBalance * 0.5),
                        contributorUserIds: contributors,
                        reason: reason,
                        isDiscovery: false
                    )
                )
                if candidates.count >= boundedLimit { break }
            }
        }

        // 2. Discovery via real catalog queries seeded by shared/top artists & genres
        if candidates.count < boundedLimit {
            let seedQueries = buildSeedQueries(from: participants, discoveryIntensity: discoveryIntensity)
            for (query, contributorIds, isDiscoveryQuery) in seedQueries {
                if candidates.count >= boundedLimit { break }
                if let (results, _) = try? await search.page(query, params: MusicCatalogSearch.songsParams, retry: .none) {
                    let songs = MusicCatalogSearch.songs(from: results)
                    for song in songs.prefix(6) where seenIds.insert(song.videoId).inserted {
                        candidates.append(
                            SocialRecommendedTrack(
                                track: song.asSocialTrackRef,
                                score: isDiscoveryQuery ? (0.65 + discoveryIntensity * 0.3) : 0.78,
                                contributorUserIds: contributorIds,
                                reason: isDiscoveryQuery ? "Discovery match for \(query)" : "Matches group taste in \(query)",
                                isDiscovery: isDiscoveryQuery
                            )
                        )
                        if candidates.count >= boundedLimit { break }
                    }
                }
            }
        }

        // 3. Fallback to real local library recommendations if catalog returned few results
        if candidates.count < boundedLimit {
            let localRecs: [Song] = await MainActor.run {
                library.recommendedSongs + library.liked
            }
            for song in localRecs where seenIds.insert(song.videoId).inserted {
                candidates.append(
                    SocialRecommendedTrack(
                        track: song.asSocialTrackRef,
                        score: 0.6,
                        contributorUserIds: participants.first.map { [$0.userId] } ?? [],
                        reason: "From your library recommendations",
                        isDiscovery: false
                    )
                )
                if candidates.count >= boundedLimit { break }
            }
        }

        return Array(candidates.prefix(boundedLimit))
    }

    func generateGroupDJTracks(
        seedTracks: [SocialTrackRef],
        participants: [SocialTasteSummary],
        limit: Int
    ) async throws -> [SocialTrackRef] {
        let excluded = Set(seedTracks.map(\.id))
        var queries: [String] = []
        for track in seedTracks.prefix(3) {
            if !track.artist.isEmpty {
                queries.append(track.artist)
            }
        }
        for participant in participants {
            let topArtist = participant.topArtists.sorted { $0.value > $1.value }.first?.key
            if let topArtist, !queries.contains(topArtist) {
                queries.append(topArtist)
            }
        }

        var collected: [SocialTrackRef] = []
        var seen = excluded
        for query in queries.prefix(4) {
            if collected.count >= limit { break }
            if let (results, _) = try? await search.page(query, params: MusicCatalogSearch.songsParams, retry: .none) {
                for song in MusicCatalogSearch.songs(from: results).prefix(5) {
                    if seen.insert(song.videoId).inserted {
                        collected.append(song.asSocialTrackRef)
                        if collected.count >= limit { break }
                    }
                }
            }
        }

        if collected.count < limit {
            let recs = try await recommendTracks(
                for: participants,
                excluding: seen,
                discoveryIntensity: 0.65,
                familiarityBalance: 0.5,
                limit: limit - collected.count
            )
            collected.append(contentsOf: recs.map(\.track))
        }

        return Array(collected.prefix(limit))
    }

    private func buildSeedQueries(
        from participants: [SocialTasteSummary],
        discoveryIntensity: Double
    ) -> [(query: String, contributors: [String], isDiscovery: Bool)] {
        var artistUsers: [String: [String]] = [:]
        var genreUsers: [String: [String]] = [:]

        for p in participants {
            for (artist, _) in p.topArtists.sorted(by: { $0.value > $1.value }).prefix(4) {
                artistUsers[artist, default: []].append(p.userId)
            }
            for (genre, _) in p.topGenres.sorted(by: { $0.value > $1.value }).prefix(3) {
                genreUsers[genre, default: []].append(p.userId)
            }
        }

        var queries: [(String, [String], Bool)] = []
        for (artist, users) in artistUsers.sorted(by: { $0.value.count > $1.value.count }).prefix(4) {
            let query = discoveryIntensity > 0.6 ? "\(artist) similar" : artist
            queries.append((query, users, discoveryIntensity > 0.6))
        }
        for (genre, users) in genreUsers.sorted(by: { $0.value.count > $1.value.count }).prefix(3) {
            queries.append((genre, users, true))
        }
        return queries
    }
}

// MARK: - MacSocialCenter

@MainActor
final class MacSocialCenter: ObservableObject {
    let ecosystem: SocialEcosystem
    let library: MacLibrary
    let player: MacPlayer
    let syncManager: MacLocalSyncManager

    @Published private(set) var configurationState: SocialConfigurationState = .unconfigured(reason: "Starting")
    @Published private(set) var authState: SocialAuthState = .unconfigured
    @Published private(set) var sharedPlaylistState: SharedPlaylistLiveState = SharedPlaylistLiveState()
    @Published private(set) var friendListeningStatuses: [String: ListeningStatusSnapshot] = [:]
    @Published private(set) var listenAlongState: ListenAlongState = .idle
    @Published private(set) var incomingListenAlongRequests: [ListenAlongRequest] = []
    @Published private(set) var recentSharedSessions: [SharedPlaylistSession] = []

    @Published var pendingDeepLink: SocialDeepLink?
    @Published var requestedSection: MacSocialSection?
    @Published var inlineErrorMessage: String?
    @Published var statusBannerMessage: String?

    @Published var listeningStatusOptedIn: Bool = false
    @Published var listeningStatusVisibility: ListeningStatusVisibility = .friendsOnly
    @Published var listeningStatusIncognito: Bool = false
    @Published var enablePushNotificationsPreference: Bool = true
    @Published var autoSyncCollaborativePlaylists: Bool = true

    @Published private(set) var trackedCollaborativePlaylistIds: [String] = []
    @Published private(set) var trackedMusicRoomIds: [String] = []

    private let playbackBridge: MacSocialPlaybackBridge
    private let libraryBridge: MacSocialLibraryBridge
    private let catalogBridge: MacSocialCatalogBridge
    private var hasStarted = false
    private var cancellables: Set<AnyCancellable> = []
    private var streamTasks: [Task<Void, Never>] = []
    private var lastReportedTrackId: String?
    private var lastReportedPlaying: Bool?
    private var localSyncWasRunningBeforeSocialSession = false

    private static let trackedCollabKey = "social.mac.trackedCollaborativePlaylistIds"
    private static let trackedRoomsKey = "social.mac.trackedMusicRoomIds"

    init(
        library: MacLibrary,
        player: MacPlayer,
        syncManager: MacLocalSyncManager
    ) {
        self.library = library
        self.player = player
        self.syncManager = syncManager

        let playbackBridge = MacSocialPlaybackBridge(player: player)
        let libraryBridge = MacSocialLibraryBridge(library: library)
        let catalogBridge = MacSocialCatalogBridge(library: library)
        self.playbackBridge = playbackBridge
        self.libraryBridge = libraryBridge
        self.catalogBridge = catalogBridge

        let ecosystem = SocialEcosystem(
            bridges: SocialHostBridges(
                playback: playbackBridge,
                library: libraryBridge,
                recommendation: nil,
                catalog: catalogBridge,
                cache: nil
            )
        )
        self.ecosystem = ecosystem

        let recommendationBridge = MacSocialRecommendationBridge(
            library: library,
            authUserIdProvider: { [weak ecosystem] in
                await MainActor.run {
                    ecosystem?.authService.currentUser?.uid ?? "local"
                }
            }
        )
        ecosystem.updateBridges(
            SocialHostBridges(
                playback: playbackBridge,
                library: libraryBridge,
                recommendation: recommendationBridge,
                catalog: catalogBridge,
                cache: nil
            )
        )

        self.trackedCollaborativePlaylistIds = UserDefaults.standard.stringArray(forKey: Self.trackedCollabKey) ?? []
        self.trackedMusicRoomIds = UserDefaults.standard.stringArray(forKey: Self.trackedRoomsKey) ?? []

        bindEcosystem()
        bindPlayerTransitions()
        bindAppLifecycle()
        configureMusicDropHandling()
    }

    deinit {
        for task in streamTasks {
            task.cancel()
        }
    }

    // MARK: - Computed Helpers

    var currentUser: SocialAuthUser? {
        authState.currentUser
    }

    var isSignedIn: Bool {
        authState.isSignedIn
    }

    var hasActiveSharedSession: Bool {
        sharedPlaylistState.session != nil || ecosystem.sharePlayService.isSharePlayActive
    }

    var activeSessionTitle: String? {
        if ecosystem.sharePlayService.isSharePlayActive {
            return ecosystem.sharePlayService.activeActivity?.title ?? "SharePlay"
        }
        return sharedPlaylistState.session?.title
    }

    var unreadSocialCount: Int {
        ecosystem.notificationService.unreadCount
            + ecosystem.invitationService.incomingInvitations.filter { $0.status == .pending }.count
            + ecosystem.friendshipService.incomingRequests.count
            + incomingListenAlongRequests.count
    }

    // MARK: - Lifecycle

    /// Configures Firebase, starts the ecosystem, and wires observers.
    /// `async` on purpose: callers must finish this before using the Auth0 token bridge or any
    /// Firestore/realtime service, otherwise those calls hit an unconfigured Firebase app.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true

        await ecosystem.start()
        configurationState = ecosystem.configurationState
        authState = ecosystem.authState

        ecosystem.musicDropService.updateLocalIdentity(
            MusicDropLocalIdentity(
                userId: currentUser?.uid,
                displayName: ecosystem.profileService.currentProfile?.displayName
                    ?? currentUser?.displayName
                    ?? syncManager.deviceNameForDisplay,
                username: ecosystem.profileService.currentProfile?.username
            )
        )
        // Music Drop is delivered through Firestore, so the inbox listens whenever an account is
        // available rather than only while the Music Drop window is open.
        ecosystem.musicDropService.startRelayInbox()
        ecosystem.sharePlayService.startObservingSessions()
        await ecosystem.listeningStatusService.attachToPlaybackBridge(playbackBridge)

        startActorStreamMirrors()

        if isSignedIn {
            await startAuthenticatedObservers()
        }
    }

    /// `true` once Firebase has been configured successfully for this launch.
    var isFirebaseConfigured: Bool {
        configurationState.isReady
    }

    /// Human-readable, privacy-safe Firebase state for settings screens.
    var firebaseStatusSummary: String {
        switch configurationState {
        case .configured:
            return "Firebase connected (production)"
        case .emulator:
            return "Firebase connected (local emulator)"
        case .unconfigured(let reason):
            return "Firebase not configured: \(reason)"
        case .failed(let message):
            return "Firebase configuration failed: \(message)"
        }
    }

    /// Privacy-safe Auth0 configuration report for settings screens.
    var auth0Diagnostics: OpenAuthDiagnostics {
        OpenAuthConfiguration.diagnostics()
    }

    func presentError(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        inlineErrorMessage = message
    }

    func showStatusBanner(_ message: String) {
        statusBannerMessage = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.statusBannerMessage == message {
                self?.statusBannerMessage = nil
            }
        }
    }

    // MARK: - Deep Link Handling

    func handleOpenURL(_ url: URL) {
        // Auth0 Universal Login returns through `ASWebAuthenticationSession`, which receives the
        // callback itself. Swallow that callback here so nothing tries to interpret it as a deep link.
        if isAuth0CallbackURL(url) {
            return
        }

        if let parsed = ecosystem.deepLinkParser.parse(url) {
            routeDeepLink(parsed)
            return
        }

        // Handle opentune://shared-playlist/<id>?code=...
        if url.scheme?.lowercased() == "opentune",
           url.host?.lowercased() == "shared-playlist" {
            let sessionId = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "code" })?
                .value
            if !sessionId.isEmpty {
                routeDeepLink(.sharedSession(sessionId: sessionId, joinCode: code))
            }
        }
    }

    func routeDeepLink(_ link: SocialDeepLink) {
        pendingDeepLink = link
        switch link {
        case .profile:
            requestedSection = .friends
        case .sharedPlaylist:
            requestedSection = .sharedPlaylists
        case .collaborativePlaylist(let playlistId):
            rememberCollaborativePlaylistId(playlistId)
            requestedSection = .collaborativePlaylists
        case .sharedSession:
            requestedSection = .sharedPlaylists
        case .invitation:
            requestedSection = .invitations
        case .musicRoom(let roomId):
            rememberMusicRoomId(roomId)
            requestedSection = .musicRooms
        case .blend:
            requestedSection = .blend
        case .groupDiscovery:
            requestedSection = .groupDiscovery
        case .conversation:
            requestedSection = .messages
        case .friendRequests:
            requestedSection = .friends
        case .notifications:
            requestedSection = .invitations
        }
    }

    func consumeDeepLink() -> SocialDeepLink? {
        defer { pendingDeepLink = nil }
        return pendingDeepLink
    }

    /// `true` for the Auth0 Universal Login callback (`<scheme>://<tenant>/<platform>/<bundle id>/callback`).
    private func isAuth0CallbackURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        guard !scheme.isEmpty else { return false }
        let path = url.path.lowercased()
        guard path.hasSuffix("/callback") else { return false }
        return path.contains("/ios/") || path.contains("/macos/")
            || scheme == OpenAuthConfiguration.redirectScheme().lowercased()
    }

    // MARK: - Tracking Lists

    func rememberCollaborativePlaylistId(_ id: String) {
        guard !id.isEmpty, !trackedCollaborativePlaylistIds.contains(id) else { return }
        trackedCollaborativePlaylistIds.insert(id, at: 0)
        UserDefaults.standard.set(trackedCollaborativePlaylistIds, forKey: Self.trackedCollabKey)
    }

    func forgetCollaborativePlaylistId(_ id: String) {
        trackedCollaborativePlaylistIds.removeAll { $0 == id }
        UserDefaults.standard.set(trackedCollaborativePlaylistIds, forKey: Self.trackedCollabKey)
    }

    func rememberMusicRoomId(_ id: String) {
        guard !id.isEmpty, !trackedMusicRoomIds.contains(id) else { return }
        trackedMusicRoomIds.insert(id, at: 0)
        UserDefaults.standard.set(trackedMusicRoomIds, forKey: Self.trackedRoomsKey)
    }

    func forgetMusicRoomId(_ id: String) {
        trackedMusicRoomIds.removeAll { $0 == id }
        UserDefaults.standard.set(trackedMusicRoomIds, forKey: Self.trackedRoomsKey)
    }

    // MARK: - Listening Status Preferences

    func applyListeningStatusSettings() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.ecosystem.listeningStatusService.configure(
                isOptedIn: self.listeningStatusOptedIn,
                visibility: self.listeningStatusVisibility,
                isIncognitoEnabled: self.listeningStatusIncognito
            )
            await self.persistLocalPreferences()
        }
    }

    func persistLocalPreferences() async {
        guard let uid = currentUser?.uid else { return }
        let prefs = SocialLocalPreferences(
            enablePresenceBroadcast: !ecosystem.privacyService.settings.invisibleMode,
            enableListeningStatusBroadcast: listeningStatusOptedIn,
            enablePushNotifications: enablePushNotificationsPreference,
            musicDropDiscoverability: ecosystem.musicDropService.discoverability,
            autoSyncCollaborativePlaylists: autoSyncCollaborativePlaylists
        )
        try? await ecosystem.localStore.savePreferences(prefs, for: uid)
    }

    // MARK: - Quick Actions (for Player / Playlist Context Menus)

    func quickStartSharedPlaylist(
        title: String,
        initialTrack: SocialTrackRef? = nil,
        initialQueue: [SocialTrackRef] = []
    ) async {
        do {
            let options = SharedPlaylistSessionOptions(name: title)
            _ = try await ecosystem.sharedPlaylistService.createSession(
                options: options,
                initialTrack: initialTrack,
                initialQueue: initialQueue
            )
            requestedSection = .sharedPlaylists
            showStatusBanner("Started Shared Playlist \"\(title)\"")
        } catch {
            presentError(error)
        }
    }

    func quickStartSharePlay(title: String, initialTrack: SocialTrackRef?) async {
        do {
            let activity = OpenTuneListeningActivity(
                sessionId: sharedPlaylistState.session?.id ?? UUID().uuidString,
                title: title,
                subtitle: initialTrack.map { "\($0.title) — \($0.artist)" },
                initialTrack: initialTrack
            )
            _ = try await ecosystem.sharePlayService.activate(activity: activity)
            showStatusBanner("SharePlay activated for \"\(title)\"")
        } catch {
            presentError(error)
        }
    }

    func quickShareLocalPlaylist(_ playlist: LocalPlaylist) async {
        do {
            let record = try await ecosystem.playlistSharingService.shareLocalPlaylist(
                localPlaylistId: playlist.id,
                visibility: .friendsOnly
            )
            if let url = ecosystem.playlistSharingService.universalLink(for: record)
                ?? ecosystem.playlistSharingService.customSchemeURL(for: record) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                showStatusBanner("Shared playlist link copied to clipboard")
            } else {
                showStatusBanner("Shared playlist \"\(playlist.name)\"")
            }
        } catch {
            presentError(error)
        }
    }

    func quickConvertToCollaborative(_ playlist: LocalPlaylist) async {
        do {
            let collab = try await ecosystem.collaborativePlaylistService.convertLocalPlaylist(
                localPlaylistId: playlist.id,
                visibility: .friendsOnly
            )
            rememberCollaborativePlaylistId(collab.id)
            requestedSection = .collaborativePlaylists
            showStatusBanner("Converted \"\(playlist.name)\" to a Collaborative Playlist")
        } catch {
            presentError(error)
        }
    }

    func quickCreateBlend(title: String) async {
        do {
            _ = try await ecosystem.blendService.createBlend(title: title)
            requestedSection = .blend
            showStatusBanner("Created Blend \"\(title)\"")
        } catch {
            presentError(error)
        }
    }

    // MARK: - Private Wiring

    private func bindEcosystem() {
        ecosystem.$configurationState
            .sink { [weak self] state in
                self?.configurationState = state
            }
            .store(in: &cancellables)

        ecosystem.$authState
            .sink { [weak self] newState in
                guard let self else { return }
                self.authState = newState
                switch newState {
                case .signedIn:
                    Task { @MainActor [weak self] in
                        await self?.startAuthenticatedObservers()
                    }
                case .signedOut, .unconfigured:
                    self.friendListeningStatuses = [:]
                    self.incomingListenAlongRequests = []
                    self.listenAlongState = .idle
                }
            }
            .store(in: &cancellables)

        ecosystem.friendshipService.$friendships
            .sink { [weak self] friendships in
                guard let self else { return }
                let friendIds = friendships.map(\.friendUserId)
                self.ecosystem.musicDropService.updateFriendUserIds(Set(friendIds))
                Task { @MainActor [weak self] in
                    guard let self, self.isSignedIn, self.configurationState.isReady else { return }
                    try? await self.ecosystem.presenceService.observeFriends(friendIds)
                    await self.ecosystem.listeningStatusService.observeFriendsListeningStatus(friendUserIds: friendIds)
                    if !friendIds.isEmpty {
                        _ = try? await self.ecosystem.profileService.fetchProfiles(
                            userIds: friendIds,
                            friendIds: Set(friendIds)
                        )
                    }
                }
            }
            .store(in: &cancellables)

        ecosystem.moderationService.$blockedUserIds
            .sink { [weak self] blocked in
                self?.ecosystem.musicDropService.updateBlockedUserIds(blocked)
            }
            .store(in: &cancellables)

        ecosystem.profileService.$currentProfile
            .sink { [weak self] profile in
                guard let self else { return }
                self.ecosystem.musicDropService.updateLocalIdentity(
                    MusicDropLocalIdentity(
                        userId: profile?.id ?? self.currentUser?.uid,
                        displayName: profile?.displayName ?? self.currentUser?.displayName ?? self.syncManager.deviceNameForDisplay,
                        username: profile?.username
                    )
                )
                self.ecosystem.musicDropService.startRelayInbox()
            }
            .store(in: &cancellables)

        ecosystem.sharePlayService.$isSharePlayActive
            .sink { [weak self] _ in
                self?.coordinateLocalSyncAuthority()
            }
            .store(in: &cancellables)
    }

    private func startAuthenticatedObservers() async {
        guard configurationState.isReady, let user = currentUser else { return }

        if let prefs = try? await ecosystem.localStore.loadPreferences(for: user.uid) {
            listeningStatusOptedIn = prefs.enableListeningStatusBroadcast
            enablePushNotificationsPreference = prefs.enablePushNotifications
            autoSyncCollaborativePlaylists = prefs.autoSyncCollaborativePlaylists
            ecosystem.musicDropService.setDiscoverability(prefs.musicDropDiscoverability)
            await ecosystem.listeningStatusService.configure(
                isOptedIn: listeningStatusOptedIn,
                visibility: listeningStatusVisibility,
                isIncognitoEnabled: listeningStatusIncognito
            )
        }

        try? await ecosystem.profileService.observeCurrentProfile()
        try? await ecosystem.privacyService.observeSettings()
        try? await ecosystem.moderationService.observeBlockedUsers()
        try? await ecosystem.presenceService.goOnline()

        if !user.isAnonymous {
            try? await ecosystem.friendshipService.startObserving()
            try? await ecosystem.messagingService.observeConversations()
            try? await ecosystem.invitationService.observeInvitations()
            try? await ecosystem.notificationService.observeNotifications()
            try? await ecosystem.playlistSharingService.observePlaylists()
            try? await ecosystem.blendService.startObserving()
            try? await ecosystem.listenAlongService.startObservingIncomingRequests()
        }

        if let sessions = try? await ecosystem.sharedPlaylistService.recentSessions() {
            recentSharedSessions = sessions
        }
    }

    private func startActorStreamMirrors() {
        for task in streamTasks { task.cancel() }
        streamTasks.removeAll()

        let sharedService = ecosystem.sharedPlaylistService
        streamTasks.append(Task { @MainActor [weak self] in
            let stream = await sharedService.stateStream()
            for await state in stream {
                guard let self, !Task.isCancelled else { break }
                self.sharedPlaylistState = state
                self.coordinateLocalSyncAuthority()
                await self.ecosystem.listeningStatusService.updateActiveSession(
                    sessionId: state.session?.id,
                    track: self.player.current?.asSocialTrackRef,
                    isPlaying: self.player.isPlaying,
                    positionSeconds: self.player.position
                )
            }
        })

        let listeningService = ecosystem.listeningStatusService
        streamTasks.append(Task { @MainActor [weak self] in
            let stream = await listeningService.friendStatusStream()
            for await statuses in stream {
                guard let self, !Task.isCancelled else { break }
                self.friendListeningStatuses = statuses
            }
        })

        let listenAlong = ecosystem.listenAlongService
        streamTasks.append(Task { @MainActor [weak self] in
            let stream = await listenAlong.stateStream()
            for await state in stream {
                guard let self, !Task.isCancelled else { break }
                self.listenAlongState = state
            }
        })

        streamTasks.append(Task { @MainActor [weak self] in
            let stream = await listenAlong.incomingRequestsStream()
            for await requests in stream {
                guard let self, !Task.isCancelled else { break }
                self.incomingListenAlongRequests = requests
            }
        })
    }

    private func bindPlayerTransitions() {
        player.$current
            .removeDuplicates { $0?.videoId == $1?.videoId }
            .sink { [weak self] _ in
                self?.publishMeaningfulListeningTransition()
            }
            .store(in: &cancellables)

        player.$isPlaying
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.publishMeaningfulListeningTransition()
            }
            .store(in: &cancellables)
    }

    private func publishMeaningfulListeningTransition() {
        let track = player.current?.asSocialTrackRef
        let isPlaying = player.isPlaying
        guard track?.id != lastReportedTrackId || isPlaying != lastReportedPlaying else { return }
        lastReportedTrackId = track?.id
        lastReportedPlaying = isPlaying

        let event = SocialPlaybackEvent(
            currentTrack: track,
            isPlaying: isPlaying,
            positionSeconds: player.position,
            playbackRate: Double(player.playbackRate),
            timestamp: Date()
        )
        let snapshot = ListeningStatusSnapshot(
            track: track,
            isPlaying: isPlaying,
            positionSeconds: player.position,
            activeSessionId: sharedPlaylistState.session?.id
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.ecosystem.listeningStatusService.handlePlaybackEvent(event)
            if self.listeningStatusOptedIn && !self.listeningStatusIncognito && self.listeningStatusVisibility.permitsBroadcast {
                await self.ecosystem.presenceService.updateListeningStatus(snapshot)
            } else {
                await self.ecosystem.presenceService.updateListeningStatus(nil)
            }
        }
    }

    /// Coordinates playback authority between Social sessions (Shared Playlists / SharePlay)
    /// and `MacLocalSyncManager` so local device sync never competes with live group playback.
    private func coordinateLocalSyncAuthority() {
        if hasActiveSharedSession {
            if syncManager.isRunning {
                localSyncWasRunningBeforeSocialSession = true
                syncManager.stop()
            }
        } else if localSyncWasRunningBeforeSocialSession {
            localSyncWasRunningBeforeSocialSession = false
            syncManager.start()
        }
    }

    private func bindAppLifecycle() {
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.ecosystem.handleForeground()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.ecosystem.handleBackground()
                }
            }
            .store(in: &cancellables)
    }

    private func configureMusicDropHandling() {
        ecosystem.musicDropService.onTransferAccepted = { [weak self] transfer, envelope in
            guard let self else { return }
            switch envelope.contentKind {
            case .song:
                if let track = envelope.payload.track {
                    self.player.play(track.asSong)
                    self.showStatusBanner("Playing \"\(track.title)\" from \(transfer.peer.displayName)")
                }
            case .playlist, .album:
                let tracks = envelope.payload.tracks
                if !tracks.isEmpty {
                    let title = envelope.payload.playlistTitle ?? envelope.albumTitle ?? "Music Drop from \(transfer.peer.displayName)"
                    _ = self.library.createPlaylist(title, description: envelope.payload.note, songs: tracks.map(\.asSong))
                    self.showStatusBanner("Saved \"\(title)\" (\(tracks.count) tracks)")
                }
            case .artist:
                if let first = envelope.payload.tracks.first {
                    self.player.play(first.asSong)
                    self.showStatusBanner("Playing \(envelope.artistName ?? first.artist) from \(transfer.peer.displayName)")
                }
            case .sharedPlaylistInvite, .blendInvite, .musicRoomInvite, .groupDiscoveryInvite:
                if let sessionId = envelope.payload.sessionId {
                    self.routeDeepLink(.sharedSession(sessionId: sessionId, joinCode: envelope.payload.sessionJoinCode))
                } else if let refURL = envelope.referenceURL {
                    self.handleOpenURL(refURL)
                }
            }
        }
    }
}
