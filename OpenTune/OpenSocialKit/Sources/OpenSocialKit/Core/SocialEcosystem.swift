import Combine
import Foundation

public enum SocialLifecycleState: Sendable, Equatable {
    case idle
    case starting
    case running
    case backgrounded
    case stopped
}

@MainActor
public final class SocialEcosystem: ObservableObject {
    @Published public private(set) var configurationState: SocialConfigurationState = .unconfigured(reason: "Not started")
    @Published public private(set) var authState: SocialAuthState = .unconfigured
    @Published public private(set) var lifecycleState: SocialLifecycleState = .idle
    @Published public private(set) var activeUserId: String?

    public let bootstrap: FirebaseBootstrap
    public let authService: SocialAuthService
    public let listenerRegistry: ListenerRegistry
    public let clockSync: ServerClockSync
    public let localStore: SocialLocalStore
    public let cacheManager: SocialCacheManager
    public let diagnostics: SocialDiagnostics
    public let retryPolicy: RetryPolicy
    public private(set) var bridges: SocialHostBridges

    public let deepLinkParser: SocialDeepLinkParser
    public let moderationService: ModerationService
    public let privacyService: PrivacyService
    public let profileService: UserProfileService
    public let friendshipService: FriendshipService
    public let userDiscoveryService: UserDiscoveryService
    public let presenceService: PresenceService
    public let notificationService: SocialNotificationService
    public let invitationService: InvitationService
    public let playlistSharingService: PlaylistSharingService
    public let messagingService: MessagingService
    public let playbackSyncEngine: PlaybackSyncEngine
    public let sharedPlaylistService: SharedPlaylistService
    public let listeningStatusService: ListeningStatusService
    public let listenAlongService: ListenAlongService
    public let collaborativePlaylistService: CollaborativePlaylistService
    public let musicRoomService: MusicRoomService
    public let blendService: BlendService
    public let groupDiscoveryService: GroupDiscoveryService
    public let sharePlayService: SharePlayService
    public let musicDropService: MusicDropService

    private var authObserverTask: Task<Void, Never>?

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        bridges: SocialHostBridges = SocialHostBridges(),
        localStore: SocialLocalStore = SocialLocalStore(),
        cacheManager: SocialCacheManager = SocialCacheManager(),
        diagnostics: SocialDiagnostics = .shared,
        retryPolicy: RetryPolicy = .default,
        deepLinkParser: SocialDeepLinkParser = SocialDeepLinkParser()
    ) {
        self.bootstrap = bootstrap
        self.bridges = bridges
        self.localStore = localStore
        self.cacheManager = cacheManager
        self.diagnostics = diagnostics
        self.retryPolicy = retryPolicy
        self.deepLinkParser = deepLinkParser

        let listenerRegistry = ListenerRegistry(diagnostics: diagnostics)
        let clockSync = ServerClockSync(listenerRegistry: listenerRegistry, diagnostics: diagnostics)
        let authService = SocialAuthService(bootstrap: bootstrap)

        self.listenerRegistry = listenerRegistry
        self.clockSync = clockSync
        self.authService = authService

        let moderationService = ModerationService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            cacheManager: cacheManager,
            diagnostics: diagnostics
        )
        let privacyService = PrivacyService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            cacheManager: cacheManager,
            diagnostics: diagnostics
        )
        let profileService = UserProfileService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            localStore: localStore,
            cacheManager: cacheManager,
            diagnostics: diagnostics,
            moderationService: moderationService,
            deepLinkParser: deepLinkParser
        )
        let friendshipService = FriendshipService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            cacheManager: cacheManager,
            diagnostics: diagnostics,
            moderationService: moderationService
        )
        let userDiscoveryService = UserDiscoveryService(
            bootstrap: bootstrap,
            authService: authService,
            diagnostics: diagnostics,
            moderationService: moderationService,
            friendshipService: friendshipService
        )
        let presenceService = PresenceService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            clockSync: clockSync,
            diagnostics: diagnostics,
            privacyService: privacyService,
            moderationService: moderationService
        )
        let notificationService = SocialNotificationService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            diagnostics: diagnostics,
            moderationService: moderationService,
            deepLinkParser: deepLinkParser
        )
        let invitationService = InvitationService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            localStore: localStore,
            diagnostics: diagnostics,
            moderationService: moderationService,
            deepLinkParser: deepLinkParser
        )
        let playlistSharingService = PlaylistSharingService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            diagnostics: diagnostics,
            libraryBridge: bridges.library,
            moderationService: moderationService,
            deepLinkParser: deepLinkParser
        )
        let messagingService = MessagingService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            diagnostics: diagnostics,
            retryPolicy: retryPolicy,
            privacyService: privacyService,
            moderationService: moderationService
        )

        let playbackSyncEngine = PlaybackSyncEngine(
            playbackBridge: bridges.playback,
            clockSync: clockSync,
            diagnostics: diagnostics
        )
        let sharedPlaylistService = SharedPlaylistService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            clockSync: clockSync,
            syncEngine: playbackSyncEngine,
            libraryBridge: bridges.library,
            recommendationBridge: bridges.recommendation,
            diagnostics: diagnostics
        )
        let listeningStatusService = ListeningStatusService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            clockSync: clockSync,
            diagnostics: diagnostics
        )
        let listenAlongService = ListenAlongService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            clockSync: clockSync,
            sharedPlaylistService: sharedPlaylistService,
            listeningStatusService: listeningStatusService,
            diagnostics: diagnostics
        )

        let collaborativePlaylistService = CollaborativePlaylistService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            localStore: localStore,
            libraryBridge: bridges.library,
            diagnostics: diagnostics
        )
        let musicRoomService = MusicRoomService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            clockSync: clockSync,
            sharedPlaylistService: sharedPlaylistService,
            recommendationBridge: bridges.recommendation,
            diagnostics: diagnostics
        )

        let blendService = BlendService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            diagnostics: diagnostics,
            retryPolicy: retryPolicy,
            recommendationBridge: bridges.recommendation,
            libraryBridge: bridges.library
        )
        let groupDiscoveryService = GroupDiscoveryService(
            bootstrap: bootstrap,
            authService: authService,
            listenerRegistry: listenerRegistry,
            diagnostics: diagnostics,
            recommendationBridge: bridges.recommendation,
            libraryBridge: bridges.library,
            playbackBridge: bridges.playback
        )
        let sharePlayService = SharePlayService(
            playbackBridge: bridges.playback
        )
        let musicDropService = MusicDropService()

        self.moderationService = moderationService
        self.privacyService = privacyService
        self.profileService = profileService
        self.friendshipService = friendshipService
        self.userDiscoveryService = userDiscoveryService
        self.presenceService = presenceService
        self.notificationService = notificationService
        self.invitationService = invitationService
        self.playlistSharingService = playlistSharingService
        self.messagingService = messagingService
        self.playbackSyncEngine = playbackSyncEngine
        self.sharedPlaylistService = sharedPlaylistService
        self.listeningStatusService = listeningStatusService
        self.listenAlongService = listenAlongService
        self.collaborativePlaylistService = collaborativePlaylistService
        self.musicRoomService = musicRoomService
        self.blendService = blendService
        self.groupDiscoveryService = groupDiscoveryService
        self.sharePlayService = sharePlayService
        self.musicDropService = musicDropService

        sharePlayService.onSharePlayAuthorityChanged = { [weak self] isSharePlayActive in
            guard let self else { return }
            let sharedPlaylist = self.sharedPlaylistService
            let syncEngine = self.playbackSyncEngine
            Task {
                if isSharePlayActive {
                    await sharedPlaylist.yieldPlaybackAuthority(
                        to: .sharePlay,
                        reason: "SharePlay session active"
                    )
                    await syncEngine.yieldAuthority(reason: "SharePlay session active")
                } else {
                    await sharedPlaylist.reclaimPlaybackAuthority()
                    await syncEngine.resumeAuthority()
                }
            }
        }
    }

    public func updateBridges(_ newBridges: SocialHostBridges) {
        self.bridges = newBridges

        playlistSharingService.updateLibraryBridge(newBridges.library)
        blendService.updateBridges(
            recommendation: newBridges.recommendation,
            library: newBridges.library
        )
        groupDiscoveryService.updateBridges(
            recommendation: newBridges.recommendation,
            library: newBridges.library,
            playback: newBridges.playback
        )
        sharePlayService.updatePlaybackBridge(newBridges.playback)

        let syncEngine = self.playbackSyncEngine
        let sharedPlaylist = self.sharedPlaylistService
        let collaborativePlaylist = self.collaborativePlaylistService
        let musicRoom = self.musicRoomService
        let cacheManager = self.cacheManager

        Task {
            await syncEngine.updatePlaybackBridge(newBridges.playback)
            await sharedPlaylist.updateBridges(
                library: newBridges.library,
                recommendation: newBridges.recommendation
            )
            await collaborativePlaylist.updateLibraryBridge(newBridges.library)
            await musicRoom.updateRecommendationBridge(newBridges.recommendation)
            if let cacheBridge = newBridges.cache {
                await cacheManager.register(with: cacheBridge)
            }
        }
    }

    public func start(
        options: FirebaseBootstrapOptions = FirebaseBootstrapOptions(),
        bundle: Bundle = .main
    ) async {
        lifecycleState = .starting

        let state = bootstrap.configure(options: options, bundle: bundle)
        configurationState = state

        if let cacheBridge = bridges.cache {
            await cacheManager.register(with: cacheBridge)
        }

        authService.startListening()
        authState = authService.authState
        activeUserId = authService.currentUser?.uid

        startObservingAuthChanges()

        if state.isReady {
            await clockSync.start()
        }

        lifecycleState = .running
        SocialLogger.ecosystem.info("SocialEcosystem started in state: \(state.summary, privacy: .public)")
    }

    public func handleBackground() async {
        guard lifecycleState == .running else { return }
        lifecycleState = .backgrounded
        await presenceService.handleBackground()
        await listeningStatusService.stopObservingFriends()
        await listenerRegistry.removeScopes(withPrefix: "foreground:")
        await clockSync.stop()
        await cacheManager.prune()
        SocialLogger.ecosystem.debug("SocialEcosystem transitioned to background")
    }

    public func handleForeground() async {
        guard lifecycleState == .backgrounded || lifecycleState == .running else { return }
        lifecycleState = .running
        if configurationState.isReady {
            await clockSync.start()
        }
        await presenceService.handleForeground()
        SocialLogger.ecosystem.debug("SocialEcosystem transitioned to foreground")
    }

    public func handleLogout(clearLocalData: Bool = true) async {
        let previousUid = activeUserId ?? authService.lastKnownUserId

        await presenceService.handleLogout()
        await listeningStatusService.clearPublishedStatus()
        await listeningStatusService.stopObservingFriends()
        await listenAlongService.leave()
        await listenAlongService.stopObservingIncomingRequests()
        await playbackSyncEngine.stop()
        sharePlayService.leaveSession()
        sharePlayService.stopObservingSessions()
        musicDropService.stopAll()
        await messagingService.stopObservingAll()
        await notificationService.stopObserving()
        await invitationService.stopObserving()
        await playlistSharingService.stopObserving()
        await friendshipService.stopObserving()
        await profileService.stopObservingCurrentProfile()
        await privacyService.stopObserving()
        await moderationService.stopObserving()
        await blendService.stopObserving()
        await groupDiscoveryService.leaveSession()

        await listenerRegistry.removeAll()
        await clockSync.stop()

        do {
            try authService.signOut()
        } catch {
            SocialLogger.auth.error("Sign out reported error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }

        if clearLocalData, let previousUid {
            try? await localStore.clearAccount(uid: previousUid)
            await cacheManager.purgeEntries(forUserId: previousUid)
        }
        await cacheManager.purgeAll()

        activeUserId = nil
        authState = authService.authState
        SocialLogger.ecosystem.info("SocialEcosystem completed logout cleanup")
    }

    public func switchAccount(to newUser: SocialAuthUser) async {
        let previousUid = activeUserId
        if previousUid != newUser.uid {
            await presenceService.handleLogout()
            await listeningStatusService.clearPublishedStatus()
            await listenerRegistry.removeAll()
            if let previousUid {
                await cacheManager.purgeEntries(forUserId: previousUid)
            }
            activeUserId = newUser.uid
            musicDropService.updateLocalIdentity(
                MusicDropLocalIdentity(
                    userId: newUser.uid,
                    displayName: newUser.displayName ?? "Listenify Listener"
                )
            )
            if configurationState.isReady {
                await clockSync.start()
            }
            SocialLogger.ecosystem.info("SocialEcosystem switched active account to \(SocialLogger.redact(userId: newUser.uid), privacy: .public)")
        }
    }

    public func stop() async {
        authObserverTask?.cancel()
        authObserverTask = nil
        authService.stopListening()
        await presenceService.handleBackground()
        await listeningStatusService.stopObservingFriends()
        await playbackSyncEngine.stop()
        sharePlayService.stopObservingSessions()
        musicDropService.stopAll()
        await clockSync.stop()
        await listenerRegistry.removeAll()
        lifecycleState = .stopped
    }

    private func startObservingAuthChanges() {
        authObserverTask?.cancel()
        let stream = authService.authStateStream()
        authObserverTask = Task { @MainActor [weak self] in
            for await newState in stream {
                guard let self, !Task.isCancelled else { break }
                self.authState = newState
                switch newState {
                case .signedIn(let user):
                    if self.activeUserId != user.uid {
                        await self.switchAccount(to: user)
                    }
                case .signedOut, .unconfigured:
                    if self.activeUserId != nil {
                        await self.listenerRegistry.removeAll()
                        self.activeUserId = nil
                    }
                }
            }
        }
    }
}
