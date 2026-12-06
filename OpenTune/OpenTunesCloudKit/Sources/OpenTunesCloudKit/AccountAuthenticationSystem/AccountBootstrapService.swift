import Foundation

/// Exchanges the Auth0 ID token for a signed-in Firebase session.
///
/// The app implements this with `OpenSocialKit.SocialAuthService`, keeping the
/// Firebase SDK out of this package. The exchange verifies the Auth0 token on
/// the backend and mints a Firebase custom token for the permanent account.
public protocol AccountBootstrapExchanging: Sendable {
    func exchange(auth0IDToken: String) async throws -> CloudTokens
}

public struct AccountBootstrapResult: Sendable {
    public var identity: AccountIdentity
    public var device: RegisteredDevice
    public var sessionID: SessionID
    public var sessionExpiresAt: Date?
    public var restoredFromCloud: Bool
}

/// Performs the authenticated bootstrap sequence.
///
/// 1. Exchange the Auth0 token for Firebase credentials.
/// 2. Resolve the permanent account identity on the backend.
/// 3. Register or restore this installation.
/// 4. Establish the session and return the identity every other system needs.
public actor AccountBootstrapService {
    private let client: CloudAPIClient
    private let session: CloudSession
    private let deviceIdentity: DeviceIdentityStore
    private let identityStore: AccountIdentityStore
    private let metadataProvider: any DeviceMetadataProviding
    private let exchanger: any AccountBootstrapExchanging

    public init(
        client: CloudAPIClient,
        session: CloudSession,
        deviceIdentity: DeviceIdentityStore,
        identityStore: AccountIdentityStore,
        metadataProvider: any DeviceMetadataProviding = DefaultDeviceMetadataProvider(),
        exchanger: any AccountBootstrapExchanging
    ) {
        self.client = client
        self.session = session
        self.deviceIdentity = deviceIdentity
        self.identityStore = identityStore
        self.metadataProvider = metadataProvider
        self.exchanger = exchanger
    }

    public func bootstrap(auth0IDToken: String) async throws -> AccountBootstrapResult {
        let tokens = try await exchanger.exchange(auth0IDToken: auth0IDToken)
        await session.update(tokens: tokens)
        await session.setRefreshHandler { [exchanger] in
            try await exchanger.exchange(auth0IDToken: auth0IDToken)
        }

        let deviceID = await deviceIdentity.deviceID()
        await session.updateDeviceID(deviceID)
        await client.setDeviceID(deviceID)

        let metadata = await metadataProvider.currentMetadata()
        let capabilities: [DeviceCapability] = [.playback, .remoteControl, .handoff, .backgroundPlayback]
        let body = try CloudCoding.encode(BootstrapRequest(
            auth0IDToken: auth0IDToken,
            deviceID: deviceID,
            metadata: metadata,
            capabilities: capabilities.map(\.rawValue)
        ))
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.bootstrap,
            body: body,
            idempotencyKey: "bootstrap-\(deviceID.rawValue)"
        )
        let response: BootstrapResponse = try await client.send(request, as: BootstrapResponse.self)

        let identity = response.account.identity
        try await identityStore.store(identity)
        return AccountBootstrapResult(
            identity: identity,
            device: response.device,
            sessionID: response.sessionID,
            sessionExpiresAt: response.sessionExpiresAt,
            restoredFromCloud: true
        )
    }

    /// Overrides how an expired session is renewed. The app supplies a handler
    /// that fetches a fresh Auth0 ID token and re-exchanges it, instead of
    /// replaying the token used at sign-in.
    public func setRefreshHandler(_ handler: @escaping @Sendable () async throws -> CloudTokens) async {
        await session.setRefreshHandler(handler)
    }

    /// Signs out locally: clears tokens, the active account marker and this
    /// account's local cloud state. Never deletes cloud data.
    public func signOutLocally(accountID: OpenTunesUserID) async throws {
        await session.clear()
        try await identityStore.setActiveAccount(nil)
        try await identityStore.removeLocalAccount(accountID)
    }
}
