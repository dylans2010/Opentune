import Foundation

/// Persists account identities and the active account.
///
/// Identities are stored in Application Support (not a cache): resolving the
/// permanent `OpenTunesUserID` is required before any account-scoped data can
/// be read after a relaunch. The active-account marker lives in the Keychain so
/// a local cache copied between accounts can never be silently adopted.
public actor AccountIdentityStore {
    private static let activeAccountKeychainKey = "account.activeOpenTunesUserID"
    private static let identitiesFileName = "identities.json"

    private let paths: CloudPaths
    private let keychain: KeychainStore
    private var identities: [String: AccountIdentity]?

    public init(paths: CloudPaths = CloudPaths(), keychain: KeychainStore = KeychainStore()) {
        self.paths = paths
        self.keychain = keychain
    }

    private var identitiesURL: URL {
        paths.file(Self.identitiesFileName, in: paths.root)
    }

    public func allIdentities() -> [AccountIdentity] {
        load().values.sorted { $0.createdAt < $1.createdAt }
    }

    public func identity(for accountID: OpenTunesUserID) -> AccountIdentity? {
        load()[accountID.rawValue]
    }

    public func activeAccountID() -> OpenTunesUserID? {
        guard let raw = keychain.string(for: Self.activeAccountKeychainKey) else { return nil }
        return try? OpenTunesUserID(validating: raw)
    }

    public func activeIdentity() -> AccountIdentity? {
        guard let id = activeAccountID() else { return nil }
        return identity(for: id)
    }

    /// Stores an identity and marks it active. The same account always keeps
    /// its `OpenTunesUserID`; a newer profile only refreshes contact fields.
    public func store(_ identity: AccountIdentity, makeActive: Bool = true) throws {
        var document = load()
        if let existing = document[identity.openTunesUserID.rawValue] {
            var merged = identity
            merged.createdAt = existing.createdAt
            document[identity.openTunesUserID.rawValue] = merged
        } else {
            document[identity.openTunesUserID.rawValue] = identity
        }
        try save(document)
        if makeActive {
            try keychain.set(identity.openTunesUserID.rawValue, for: Self.activeAccountKeychainKey)
        }
    }

    public func setActiveAccount(_ accountID: OpenTunesUserID?) throws {
        if let accountID {
            try keychain.set(accountID.rawValue, for: Self.activeAccountKeychainKey)
        } else {
            keychain.remove(Self.activeAccountKeychainKey)
        }
    }

    /// Signs an account out locally and deletes its cached synchronization
    /// state. Cloud data is untouched.
    public func removeLocalAccount(_ accountID: OpenTunesUserID) throws {
        var document = load()
        document.removeValue(forKey: accountID.rawValue)
        try save(document)
        if activeAccountID() == accountID {
            keychain.remove(Self.activeAccountKeychainKey)
        }
        paths.removeAccountDirectory(accountID)
    }

    public func removeAllLocalAccounts() {
        identities = [:]
        CloudFileStore.remove(at: identitiesURL)
        keychain.remove(Self.activeAccountKeychainKey)
    }

    private func load() -> [String: AccountIdentity] {
        if let identities { return identities }
        let loaded = (try? CloudFileStore.load([String: AccountIdentity].self, from: identitiesURL)) ?? nil
        identities = loaded ?? [:]
        return identities ?? [:]
    }

    private func save(_ document: [String: AccountIdentity]) throws {
        try CloudFileStore.save(document, to: identitiesURL)
        identities = document
    }
}
