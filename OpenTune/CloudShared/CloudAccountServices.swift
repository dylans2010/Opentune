import Combine
import Foundation
import OpenAuthKit
import OpenTunesCloudKit
import SwiftUI

/// App-level bridge between Auth0/Firebase and the account cloud layer.
///
/// It owns the real `CloudAPIClient`, session, bootstrap, settings sync, sync
/// engine, diagnostics, device registry and restoration coordinator. Nothing
/// here fabricates state: every value comes from the backend or local files.
@MainActor
public final class CloudAccountServices: ObservableObject {
    public enum Status: Equatable {
        case signedOut
        case connecting
        case ready
        case failed(String)
    }

    public static let defaultBaseURL = URL(string: "https://opentune-auth0-exchange.vercel.app")!

    @Published public private(set) var status: Status = .signedOut
    @Published public private(set) var account: AccountIdentity?
    @Published public private(set) var deviceID: DeviceID?
    @Published public private(set) var lastError: String?
    @Published public private(set) var lastSyncAt: Date?
    @Published public private(set) var isSyncing = false
    @Published public private(set) var diagnostics: CloudDiagnosticsSnapshot?

    public private(set) var manageDevicesModel: ManageDevicesModel?
    public private(set) var cloudSyncModel: CloudSyncModel?
    public private(set) var sessionID: SessionID?
    /// The live Realtime Database connection for presence and remote commands.
    public let realtime: FirebaseRealtimeClient
    /// Runs when the account is fully connected. The app uses it to start
    /// playback presence and command handling.
    public var onReady: (@MainActor () -> Void)?

    public static var currentPlatform: DeviceMetadata.Platform {
        #if os(macOS)
        return .macOS
        #elseif os(visionOS)
        return .visionOS
        #elseif os(iOS)
        return .iOS
        #else
        return .unknown
        #endif
    }

    private let platform: DeviceMetadata.Platform
    private let session: CloudSession
    private let client: CloudAPIClient
    private let identityStore: AccountIdentityStore
    private let deviceIdentity: DeviceIdentityStore
    private let router = ChangeRouter()

    private var bootstrapService: AccountBootstrapService?
    private var engine: CloudSyncEngine?
    private var settingsSync: SettingsSyncService?
    private var diagnosticsProvider: SynchronizationDiagnostics?
    private var changeApplier: (any CloudChangeApplying)?
    private var captureChanges: (@Sendable () async throws -> Void)?
    private var authManager: OpenAuthManager?
    private var firebaseTokenProvider: (@Sendable () async throws -> String)?
    private var authCancellable: AnyCancellable?
    private var syncLoop: Task<Void, Never>?

    public init(
        platform: DeviceMetadata.Platform = CloudAccountServices.currentPlatform,
        baseURL: URL = CloudAccountServices.defaultBaseURL
    ) {
        self.platform = platform
        let session = CloudSession()
        self.session = session
        self.client = CloudAPIClient(baseURL: baseURL, tokenProvider: session)
        self.realtime = FirebaseRealtimeClient(
            configuration: FirebaseRealtimeConfiguration(
                databaseURL: URL(string: "https://opentune-social-app-default-rtdb.firebaseio.com")!
            ),
            tokenProvider: session
        )
        self.identityStore = AccountIdentityStore()
        self.deviceIdentity = DeviceIdentityStore()
    }

    /// Begins observing the Auth0 session. Signing in bootstraps the account;
    /// signing out stops cloud work without deleting cloud or pending data.
    public func attach(
        authManager: OpenAuthManager,
        firebaseToken: @escaping @Sendable () async throws -> String,
        applier: any CloudChangeApplying,
        capture: (@Sendable () async throws -> Void)? = nil
    ) {
        self.authManager = authManager
        self.firebaseTokenProvider = firebaseToken
        self.changeApplier = applier
        self.captureChanges = capture

        authCancellable = authManager.$currentUser
            .map { $0?.id }
            .removeDuplicates()
            .sink { [weak self] userID in
                guard let self else { return }
                if userID != nil {
                    Task { await self.connect() }
                } else {
                    Task { await self.disconnect() }
                }
            }

        if authManager.currentUser != nil {
            Task { await connect() }
        }
    }

    /// Retries a failed bootstrap using the current Auth0 session.
    public func retry() async {
        guard authManager?.currentUser != nil else { return }
        await connect()
    }

    public func syncNow() async {
        guard let cloudSyncModel, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        await cloudSyncModel.syncNow()
        lastSyncAt = cloudSyncModel.lastSyncFinishedAt
        diagnostics = await diagnosticsProvider?.snapshot()
    }

    public var currentAccountID: OpenTunesUserID? { account?.openTunesUserID }

    /// The authenticated account client, for subsystem services (playback,
    /// intelligence) that need to call the trusted API.
    public var cloudClient: CloudAPIClient { client }

    /// Queues one local change for the next sync. Used by subsystem bridges
    /// (for example playlists) so their edits reach the cloud.
    public func enqueue(
        _ category: SyncCategory,
        _ recordID: String,
        _ action: SyncPushOperation.Action,
        payload: Data?
    ) async throws {
        guard let engine else { throw CloudError.unauthenticated }
        try await engine.enqueue(
            category: category,
            recordID: recordID,
            action: action,
            payload: payload
        )
    }

    public func refreshDiagnostics() async {
        diagnostics = await diagnosticsProvider?.snapshot()
        lastSyncAt = diagnostics?.lastSyncAt
    }

    /// Called when the app becomes active.
    public func handleForeground() async {
        guard case .ready = status else { return }
        await syncNow()
    }

    /// Called when the app goes to the background. Pending work stays in the
    /// durable outbox and is retried on the next foreground or sync.
    public func handleBackground() async {
        guard case .ready = status else { return }
        try? await settingsSync?.flush()
    }

    // MARK: - Bootstrap

    private func connect() async {
        guard status != .connecting else { return }
        if case .ready = status { return }
        guard let authManager, let firebaseTokenProvider else { return }

        status = .connecting
        lastError = nil
        do {
            let auth0Token = try await authManager.freshIDToken()
            let firebaseToken = try await firebaseTokenProvider()
            let initialTokens = CloudTokens(
                auth0IDToken: auth0Token,
                firebaseIDToken: firebaseToken,
                expiresAt: Date().addingTimeInterval(3000)
            )

            let bootstrap = AccountBootstrapService(
                client: client,
                session: session,
                deviceIdentity: deviceIdentity,
                identityStore: identityStore,
                exchanger: PreloadedTokenExchanger(tokens: initialTokens)
            )
            self.bootstrapService = bootstrap
            let result = try await bootstrap.bootstrap(auth0IDToken: auth0Token)

            // Every renewal uses a fresh Auth0 token, never the token captured
            // at sign-in.
            await bootstrap.setRefreshHandler {
                let renewedAuth0 = try await authManager.freshIDToken()
                let renewedFirebase = try await firebaseTokenProvider()
                return CloudTokens(
                    auth0IDToken: renewedAuth0,
                    firebaseIDToken: renewedFirebase,
                    expiresAt: Date().addingTimeInterval(3000)
                )
            }

            try await configure(account: result.identity, device: result.device, sessionID: result.sessionID)
            status = .ready
            onReady?()
            startSyncLoop()
            await manageDevicesModel?.load()
            await syncNow()
        } catch {
            let message = (error as? CloudError)?.localizedDescription ?? error.localizedDescription
            lastError = message
            status = .failed(message)
        }
    }

    private func configure(account: AccountIdentity, device: RegisteredDevice, sessionID: SessionID) async throws {
        let deviceID = await deviceIdentity.deviceID()
        if device.id != deviceID {
            // The backend is authoritative; a mismatch means this installation
            // was not the device that was registered.
            throw CloudError.invalidPayload("The registered device does not match this installation.")
        }

        let registry = DeviceRegistryService(accountID: account.openTunesUserID, client: client)
        let settings = SettingsSyncService(
            accountID: account.openTunesUserID,
            deviceID: deviceID,
            platform: platform,
            store: UserDefaultsSettingsStore(platform: platform),
            client: client
        )
        await router.add(SettingsChangeApplier(settingsSync: settings))
        if let changeApplier {
            await router.add(changeApplier)
        }

        let outbox = SyncOutbox(accountID: account.openTunesUserID)
        let checkpoints = SyncCheckpointStore(accountID: account.openTunesUserID)
        let tombstones = TombstoneStore(accountID: account.openTunesUserID)
        let snapshotStore = IntelligenceSnapshotStore(accountID: account.openTunesUserID)
        let engine = CloudSyncEngine(
            accountID: account.openTunesUserID,
            transport: HTTPCloudSyncTransport(client: client),
            applier: router,
            outbox: outbox,
            checkpoints: checkpoints,
            tombstones: tombstones
        )
        let diagnostics = SynchronizationDiagnostics(
            accountID: account.openTunesUserID,
            deviceID: deviceID,
            outbox: outbox,
            checkpoints: checkpoints,
            tombstones: tombstones,
            snapshotStore: snapshotStore,
            engine: engine
        )
        let runner = CloudRestorationRunner {
            _ = try await settings.captureLocalChanges()
            try await settings.flush()
            _ = try await engine.syncNow()
        }
        let restoration = AccountRestorationCoordinator(
            accountID: account.openTunesUserID,
            runner: runner
        )

        let manageModel = ManageDevicesModel(currentDeviceID: deviceID, service: registry)
        let syncModel = CloudSyncModel(
            engine: engine,
            diagnosticsProvider: diagnostics,
            settingsSync: settings,
            manageDevicesModel: manageModel,
            restorationCoordinator: restoration
        )
        let capture = captureChanges
        syncModel.prepareForSync = {
            if let capture {
                try await capture()
            }
        }

        self.account = account
        self.deviceID = deviceID
        self.sessionID = sessionID
        self.settingsSync = settings
        self.engine = engine
        self.diagnosticsProvider = diagnostics
        self.manageDevicesModel = manageModel
        self.cloudSyncModel = syncModel
    }

    // MARK: - Session lifecycle

    private func disconnect() async {
        syncLoop?.cancel()
        syncLoop = nil
        await session.clear()
        try? await identityStore.setActiveAccount(nil)
        account = nil
        deviceID = nil
        sessionID = nil
        status = .signedOut
        lastError = nil
        lastSyncAt = nil
        diagnostics = nil
        manageDevicesModel = nil
        cloudSyncModel = nil
        settingsSync = nil
        engine = nil
        diagnosticsProvider = nil
        bootstrapService = nil
    }

    private func startSyncLoop() {
        syncLoop?.cancel()
        syncLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled, let self else { return }
                guard case .ready = self.status else { continue }
                await self.syncNow()
            }
        }
    }
}

/// Returns the tokens already obtained by the app for the initial bootstrap.
private struct PreloadedTokenExchanger: AccountBootstrapExchanging {
    let tokens: CloudTokens

    func exchange(auth0IDToken: String) async throws -> CloudTokens {
        tokens
    }
}

/// Runs real synchronization for the stages that own cloud data. Stages with
/// no synchronous work are completed by the coordinator without pretending
/// they performed a network request.
public struct CloudRestorationRunner: RestorationStageRunning {
    private let sync: @Sendable () async throws -> Void

    public init(sync: @escaping @Sendable () async throws -> Void) {
        self.sync = sync
    }

    public func run(stage: RestorationStage) async throws {
        switch stage {
        case .connecting, .profile, .listeningHistory, .devicesAndPlayback, .finishing:
            return
        case .settings, .library, .playlists, .musicIntelligence:
            try await sync()
        }
    }
}
