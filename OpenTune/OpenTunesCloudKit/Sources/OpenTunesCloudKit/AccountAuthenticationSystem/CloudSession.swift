import Foundation

/// Tokens for one authenticated session. The Firebase ID token authenticates
/// Firestore/Realtime Database requests; the Auth0 ID token is the input to the
/// backend's Firebase custom-token exchange and account resolution.
public struct CloudTokens: Sendable, Equatable {
    public var auth0IDToken: String
    public var firebaseIDToken: String
    public var expiresAt: Date

    public init(auth0IDToken: String, firebaseIDToken: String, expiresAt: Date) {
        self.auth0IDToken = auth0IDToken
        self.firebaseIDToken = firebaseIDToken
        self.expiresAt = expiresAt
    }
}

public protocol CloudTokenProviding: Sendable {
    /// Returns a currently valid Firebase ID token, refreshing when needed.
    func currentIDToken() async throws -> String
}

/// Holds the live session and renews it before expiry.
///
/// The application feeds tokens in from Auth0/Firebase and supplies a refresh
/// closure. No token is ever persisted here; Auth0's `CredentialsManager`
/// owns keychain-backed credential storage.
public actor CloudSession: CloudTokenProviding {
    private static let expirySkew: TimeInterval = 60

    private var tokens: CloudTokens?
    private var refreshHandler: (@Sendable () async throws -> CloudTokens)?
    private var deviceID: DeviceID?

    public init() {}

    public func setRefreshHandler(_ handler: @escaping @Sendable () async throws -> CloudTokens) {
        refreshHandler = handler
    }

    public func update(tokens: CloudTokens) {
        self.tokens = tokens
    }

    public func updateDeviceID(_ deviceID: DeviceID) {
        self.deviceID = deviceID
    }

    public func currentDeviceID() -> DeviceID? {
        deviceID
    }

    public func clear() {
        tokens = nil
        refreshHandler = nil
    }

    public func currentIDToken() async throws -> String {
        if let tokens, tokens.expiresAt.timeIntervalSinceNow > Self.expirySkew {
            return tokens.firebaseIDToken
        }
        guard let refreshHandler else {
            if let tokens, tokens.expiresAt > Date() {
                return tokens.firebaseIDToken
            }
            throw CloudError.unauthenticated
        }
        let refreshed: CloudTokens
        do {
            refreshed = try await refreshHandler()
        } catch let error as CloudError {
            throw error
        } catch {
            throw CloudError.unauthenticated
        }
        tokens = refreshed
        return refreshed.firebaseIDToken
    }
}
