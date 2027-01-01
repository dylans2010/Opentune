import Foundation

/// Local cache of the plan catalog and per-account entitlement snapshots.
/// Entitlements are stored in the Keychain and are only trusted after
/// signature verification by `PKOfflineManager`.
final class PKCacheManager: @unchecked Sendable {
    static let shared = PKCacheManager()

    private let keychain: PKKeychainManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(keychain: PKKeychainManager = .shared) {
        self.keychain = keychain
        self.encoder = PKCoders.makeEncoder()
        self.decoder = PKCoders.makeDecoder()
    }

    private static let catalogKey = "catalog.v1"
    private static let cacheIndexKey = "cache.index.v1"
    private func stateKey(_ accountID: String) -> String { "account.\(accountID).state.v1" }
    private func snapshotKey(_ accountID: String) -> String { "account.\(accountID).snapshot.v1" }
    private func fetchedAtKey(_ accountID: String) -> String { "account.\(accountID).fetchedAt.v1" }

    private func trackedKeys() -> [String] {
        guard let data = keychain.load(for: Self.cacheIndexKey) else { return [] }
        return (try? decoder.decode([String].self, from: data)) ?? []
    }

    private func rememberKey(_ key: String) {
        var keys = trackedKeys()
        guard !keys.contains(key) else { return }
        keys.append(key)
        if let data = try? encoder.encode(keys) {
            keychain.save(data, for: Self.cacheIndexKey)
        }
    }

    private func removeCachedKey(_ key: String) {
        keychain.remove(for: key)
        var keys = trackedKeys()
        keys.removeAll { $0 == key }
        if let data = try? encoder.encode(keys) {
            keychain.save(data, for: Self.cacheIndexKey)
        }
    }

    func saveCatalog(_ catalog: PKPlanCatalog) {
        if let data = try? encoder.encode(catalog) {
            rememberKey(Self.catalogKey)
            keychain.save(data, for: Self.catalogKey)
        }
    }

    func loadCatalog() -> PKPlanCatalog? {
        guard let data = keychain.load(for: Self.catalogKey) else { return nil }
        return try? decoder.decode(PKPlanCatalog.self, from: data)
    }

    func saveState(_ state: PKEntitlementStateResponse, fetchedAt: Date = Date()) {
        guard let data = try? encoder.encode(state) else { return }
        rememberKey(stateKey(state.accountID))
        rememberKey(fetchedAtKey(state.accountID))
        keychain.save(data, for: stateKey(state.accountID))
        if let timestamp = try? encoder.encode(fetchedAt) {
            keychain.save(timestamp, for: fetchedAtKey(state.accountID))
        }
    }

    func loadState(accountID: String) -> PKEntitlementStateResponse? {
        guard let data = keychain.load(for: stateKey(accountID)) else { return nil }
        return try? decoder.decode(PKEntitlementStateResponse.self, from: data)
    }

    func stateFetchedAt(accountID: String) -> Date? {
        guard let data = keychain.load(for: fetchedAtKey(accountID)) else { return nil }
        return try? decoder.decode(Date.self, from: data)
    }

    /// Returns cached state only while it is within the 24-hour window.
    /// Expired state is removed immediately and never reused.
    func loadFreshState(accountID: String, now: Date = Date()) -> PKEntitlementStateResponse? {
        guard let fetchedAt = stateFetchedAt(accountID: accountID) else {
            clearState(accountID: accountID)
            return nil
        }
        if now.timeIntervalSince(fetchedAt) >= PKConstants.accountCacheDuration {
            clearState(accountID: accountID)
            return nil
        }
        guard let state = loadState(accountID: accountID) else {
            clearState(accountID: accountID)
            return nil
        }
        return state
    }

    func clearState(accountID: String) {
        removeCachedKey(stateKey(accountID))
        removeCachedKey(fetchedAtKey(accountID))
    }

    /// Deletes yesterday's account/subscription state so a new day starts
    /// from a fresh server check. The signed snapshot stays for offline use.
    func purgeExpiredAccountCache(now: Date = Date()) {
        for key in trackedKeys() where key.hasSuffix(".fetchedAt.v1") {
            let account = key
                .replacingOccurrences(of: "account.", with: "")
                .replacingOccurrences(of: ".fetchedAt.v1", with: "")
            guard !account.isEmpty else { continue }
            guard let fetchedAt = stateFetchedAt(accountID: account) else {
                clearState(accountID: account)
                continue
            }
            if now.timeIntervalSince(fetchedAt) >= PKConstants.accountCacheDuration {
                clearState(accountID: account)
            }
        }
    }

    func saveSnapshot(_ snapshot: PKSignedSnapshot, accountID: String) {
        guard let data = try? encoder.encode(snapshot) else { return }
        rememberKey(snapshotKey(accountID))
        keychain.save(data, for: snapshotKey(accountID))
    }

    func loadSnapshot(accountID: String) -> PKSignedSnapshot? {
        guard let data = keychain.load(for: snapshotKey(accountID)) else { return nil }
        return try? decoder.decode(PKSignedSnapshot.self, from: data)
    }

    func clearAccount(_ accountID: String) {
        clearState(accountID: accountID)
        removeCachedKey(snapshotKey(accountID))
    }

    func clearAllAccountData() {
        keychain.removeAll()
    }
}

enum PKCoders {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = parseDate(raw) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date")
        }
        return decoder
    }

    static func parseDate(_ raw: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}
