import Combine
import Foundation
import OpenSocialKit
import OpenTuneCore
import SwiftUI

extension Notification.Name {
    static let openTuneOpenSocialDestination = Notification.Name("com.opentune.openSocialDestination")
}

/// App-level `@MainActor` coordinator owning `SocialEcosystem`, wiring OpenTune's bridges,
/// forwarding lifecycle/deep-link/push events, and synchronizing live state for iOS SwiftUI views.
@MainActor
final class SocialCenter: ObservableObject {
    let ecosystem: SocialEcosystem

    @Published private(set) var sharedPlaylistState = SharedPlaylistLiveState()
    @Published private(set) var playbackSyncStatus: PlaybackSyncStatus = .idle
    @Published private(set) var friendListeningStatuses: [String: ListeningStatusSnapshot] = [:]
    @Published private(set) var listenAlongState: ListenAlongState = .idle
    @Published private(set) var incomingListenAlongRequests: [ListenAlongRequest] = []
    @Published var pendingDeepLink: SocialDestination?
    @Published var activeErrorMessage: String?
    /// The real outcome of the last SharePlay activation attempt, for the UI.
    @Published var sharePlayMessage: String?

    @Published var incognitoListening: Bool {
        didSet {
            UserDefaults.standard.set(incognitoListening, forKey: Self.incognitoKey)
            let enabled = incognitoListening
            let service = ecosystem.listeningStatusService
            Task { await service.setIncognitoEnabled(enabled) }
        }
    }

    private static let incognitoKey = "social.incognitoListening"

    private weak var library: Library?
    private weak var player: Player?
    private weak var localSync: LocalSyncManager?
    private var previousLocalSyncSharePlaying: Bool?
    private var pendingAPNsToken: Data?
    private var sharePlayCoordinator: SharePlaySessionCoordinator?
    private var hasStarted = false

    private var cancellables: Set<AnyCancellable> = []
    private var streamTasks: [Task<Void, Never>] = []

    init(library: Library, player: Player) {
        self.library = library
        self.player = player
        self.incognitoListening = UserDefaults.standard.bool(forKey: Self.incognitoKey)

        let bridges = SocialHostBridges(
            playback: OpenTuneSocialPlaybackBridge(player: player),
            library: OpenTuneSocialLibraryBridge(library: library),
            recommendation: OpenTuneSocialRecommendationBridge(library: library),
            catalog: OpenTuneSocialCatalogBridge(library: library),
            cache: OpenTuneSocialCacheBridge()
        )
        self.ecosystem = SocialEcosystem(bridges: bridges)

        // Forward ecosystem and child ObservableObject services so SwiftUI views observing SocialCenter stay reactive.
        let publishers: [AnyPublisher<Void, Never>] = [
            ecosystem.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.authService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.profileService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.privacyService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.moderationService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.friendshipService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.presenceService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.messagingService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.invitationService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.notificationService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.playlistSharingService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.blendService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.groupDiscoveryService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.sharePlayService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            ecosystem.musicDropService.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(publishers)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    var isSignedIn: Bool { ecosystem.authState.isSignedIn }
    var currentUser: SocialAuthUser? { ecosystem.authState.currentUser }
    var activeSharedSession: SharedPlaylistSession? { sharedPlaylistState.session }
    var isInLiveSocialSession: Bool {
        sharedPlaylistState.session != nil || ecosystem.sharePlayService.isSharePlayActive
    }

    /// Starts the social ecosystem, attaches bridges, observes live streams, and coordinates with `LocalSyncManager`.
    func start(localSync: LocalSyncManager? = nil) async {
        if let localSync {
            self.localSync = localSync
        }
        guard !hasStarted else { return }
        hasStarted = true

        await ecosystem.start()
        ecosystem.sharePlayService.startObservingSessions()
        let sharePlayCoordinator = SharePlaySessionCoordinator(socialCenter: self)
        sharePlayCoordinator.start()
        self.sharePlayCoordinator = sharePlayCoordinator

        if let bridge = ecosystem.bridges.playback {
            await ecosystem.listeningStatusService.attachToPlaybackBridge(bridge)
        }
        await ecosystem.listeningStatusService.setIncognitoEnabled(incognitoListening)

        subscribeToActorStreams()
        observeAuthForServiceStartup()
        observePlayerForListeningStatus()
        observeMusicDropAccepted()

        if let token = pendingAPNsToken {
            pendingAPNsToken = nil
            await forwardAPNsToken(token)
        }
    }

    func handleForeground() async {
        await ecosystem.handleForeground()
        await refreshSignedInObservationsIfReady()
    }

    func handleBackground() async {
        await ecosystem.handleBackground()
    }

    func registerAPNsDeviceToken(_ deviceToken: Data) {
        guard hasStarted, ecosystem.configurationState.isReady, isSignedIn else {
            pendingAPNsToken = deviceToken
            return
        }
        Task { await forwardAPNsToken(deviceToken) }
    }

    private func forwardAPNsToken(_ deviceToken: Data) async {
        do {
            try await ecosystem.notificationService.registerAPNsDeviceToken(deviceToken)
        } catch {
            // Non-fatal: APNs registration may fail in simulator or when unconfigured.
        }
    }

    /// Parses and handles `opentune://social/...` and `https://opentune.app/social/...` URLs.
    /// Returns `true` if the URL belonged to the social subsystem.
    @discardableResult
    func handle(url: URL) -> Bool {
        guard let link = ecosystem.deepLinkParser.parse(url) else {
            return false
        }
        let destination = mapDeepLink(link)
        pendingDeepLink = destination
        NotificationCenter.default.post(name: .openTuneOpenSocialDestination, object: destination)
        return true
    }

    /// Starts a SharePlay listening session for whatever is playing and returns
    /// the outcome to show. Activation is reported honestly: a disabled or
    /// cancelled attempt is never presented as a running session.
    @discardableResult
    func startSharePlayFromPlayer() async -> String? {
        let activity = OpenTuneListeningActivity(
            title: player?.current?.title ?? "OpenTune Listening Session",
            subtitle: player?.current?.artist,
            initialTrack: player?.current?.toSocialTrackRef()
        )
        do {
            switch try await ecosystem.sharePlayService.activate(activity: activity) {
            case .activated:
                sharePlayMessage = "SharePlay started. Invite friends from your FaceTime call."
            case .activationDisabled:
                sharePlayMessage = "SharePlay is unavailable. Start a FaceTime call first, then try again."
            case .cancelled:
                sharePlayMessage = "SharePlay was cancelled."
            case .unsupported:
                sharePlayMessage = "This device cannot start SharePlay."
            }
        } catch {
            sharePlayMessage = SocialErrorMessage.localized(error)
        }
        return sharePlayMessage
    }

    func presentError(_ error: Error) {
        activeErrorMessage = SocialErrorMessage.localized(error)
    }

    func clearError() {
        activeErrorMessage = nil
    }

    // MARK: - Private Subscriptions & Authority Coordination

    private func subscribeToActorStreams() {
        for task in streamTasks { task.cancel() }
        streamTasks.removeAll()

        let sharedService = ecosystem.sharedPlaylistService
        streamTasks.append(Task { @MainActor [weak self] in
            let stream = await sharedService.stateStream()
            for await state in stream {
                guard let self, !Task.isCancelled else { break }
                self.sharedPlaylistState = state
                self.reconcileLocalSyncAuthority()
            }
        })

        let syncEngine = ecosystem.playbackSyncEngine
        streamTasks.append(Task { @MainActor [weak self] in
            let stream = await syncEngine.statusStream()
            for await status in stream {
                guard let self, !Task.isCancelled else { break }
                self.playbackSyncStatus = status
            }
        })

        let statusService = ecosystem.listeningStatusService
        streamTasks.append(Task { @MainActor [weak self] in
            let stream = await statusService.friendStatusStream()
            for await map in stream {
                guard let self, !Task.isCancelled else { break }
                self.friendListeningStatuses = map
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

        ecosystem.sharePlayService.$isSharePlayActive
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.reconcileLocalSyncAuthority()
            }
            .store(in: &cancellables)
    }

    /// Prevents `LocalSyncManager` (LAN Device Sync) from fighting with live Shared Playlists or SharePlay.
    private func reconcileLocalSyncAuthority() {
        guard let localSync else { return }
        if isInLiveSocialSession {
            if previousLocalSyncSharePlaying == nil {
                previousLocalSyncSharePlaying = localSync.sharePlayingEnabled
                if localSync.sharePlayingEnabled {
                    localSync.sharePlayingEnabled = false
                }
            }
        } else if let previous = previousLocalSyncSharePlaying {
            previousLocalSyncSharePlaying = nil
            localSync.sharePlayingEnabled = previous
        }
    }

    private func observeAuthForServiceStartup() {
        ecosystem.$authState
            .removeDuplicates()
            .sink { [weak self] state in
                guard let self else { return }
                Task { @MainActor in
                    switch state {
                    case .signedIn:
                        await self.refreshSignedInObservationsIfReady()
                        if let token = self.pendingAPNsToken {
                            self.pendingAPNsToken = nil
                            await self.forwardAPNsToken(token)
                        }
                    case .signedOut, .unconfigured:
                        self.ecosystem.musicDropService.stopRelayInbox()
                    }
                }
            }
            .store(in: &cancellables)
    }

    private func refreshSignedInObservationsIfReady() async {
        guard ecosystem.configurationState.isReady, isSignedIn else { return }
        try? await ecosystem.profileService.observeCurrentProfile()
        try? await ecosystem.privacyService.observeSettings()
        try? await ecosystem.moderationService.observeBlockedUsers()
        try? await ecosystem.friendshipService.startObserving()
        try? await ecosystem.messagingService.observeConversations()
        try? await ecosystem.invitationService.observeInvitations()
        try? await ecosystem.notificationService.observeNotifications()
        try? await ecosystem.blendService.startObserving()
        try? await ecosystem.playlistSharingService.observePlaylists()
        try? await ecosystem.listenAlongService.startObservingIncomingRequests()

        let friendIds = Array(ecosystem.friendshipService.friendIds)
        if !friendIds.isEmpty {
            try? await ecosystem.presenceService.observeFriends(friendIds)
            await ecosystem.listeningStatusService.observeFriendsListeningStatus(friendUserIds: friendIds)
        }
        ecosystem.musicDropService.updateFriendUserIds(ecosystem.friendshipService.friendIds)
        ecosystem.musicDropService.updateBlockedUserIds(ecosystem.moderationService.blockedUserIds)
        // Music Drop delivery runs through Firestore, so the inbox must be listening whenever an
        // account is signed in — not only while the user is on the Music Drop screen.
        ecosystem.musicDropService.startRelayInbox()

        let privacy = ecosystem.privacyService.settings
        await ecosystem.listeningStatusService.configure(
            isOptedIn: privacy.listeningVisibility != .nobody && !privacy.invisibleMode,
            visibility: privacy.invisibleMode ? .invisible : ListeningStatusVisibility(visibilityScope: privacy.listeningVisibility),
            isIncognitoEnabled: incognitoListening
        )
    }

    private func observePlayerForListeningStatus() {
        guard let player else { return }
        Publishers.CombineLatest(
            player.$isPlaying.removeDuplicates(),
            player.$queueState.map(\.current?.videoId).removeDuplicates()
        )
        .sink { [weak self, weak player] isPlaying, _ in
            guard let self, let player else { return }
            let event = SocialPlaybackEvent(
                currentTrack: player.current?.toSocialTrackRef(),
                isPlaying: isPlaying,
                positionSeconds: player.precisePosition,
                playbackRate: Double(player.speed)
            )
            let service = self.ecosystem.listeningStatusService
            Task { await service.handlePlaybackEvent(event) }
        }
        .store(in: &cancellables)
    }

    private func observeMusicDropAccepted() {
        ecosystem.musicDropService.onTransferAccepted = { [weak self] _, envelope in
            guard let self else { return }
            switch envelope.payload.kind {
            case .track:
                if let track = envelope.payload.track {
                    self.player?.play([track.toSong()], source: .named(String(localized: "Music Drop"), icon: "dot.radiowaves.left.and.right"))
                }
            case .playlist:
                if !envelope.payload.tracks.isEmpty {
                    let title = envelope.payload.playlistTitle ?? "Music Drop Playlist"
                    _ = self.library?.createPlaylist(
                        title,
                        description: "Received via Music Drop from \(envelope.senderDisplayName)",
                        songs: envelope.payload.tracks.map { $0.toSong() }
                    )
                }
            case .sessionInvite:
                if let sessionId = envelope.payload.sessionId {
                    self.pendingDeepLink = .sharedPlaylistSession(id: sessionId)
                    NotificationCenter.default.post(
                        name: .openTuneOpenSocialDestination,
                        object: SocialDestination.sharedPlaylistSession(id: sessionId)
                    )
                }
            }
        }
    }

    private func mapDeepLink(_ link: SocialDeepLink) -> SocialDestination {
        switch link {
        case .profile(let identifier, _):
            return .profile(userID: identifier)
        case .sharedPlaylist(let playlistId, _):
            return .collaborativePlaylist(id: playlistId)
        case .collaborativePlaylist(let playlistId):
            return .collaborativePlaylist(id: playlistId)
        case .sharedSession(let sessionId, _):
            return .sharedPlaylistSession(id: sessionId)
        case .invitation:
            return .invitations
        case .musicRoom(let roomId):
            return .musicRoomDetail(id: roomId)
        case .blend(let blendId):
            return .blendDetail(id: blendId)
        case .groupDiscovery(let sessionId):
            return .groupDiscoverySession(id: sessionId)
        case .conversation(let conversationId, _):
            return .conversation(id: conversationId)
        case .friendRequests:
            return .friends
        case .notifications:
            return .notifications
        }
    }
}
