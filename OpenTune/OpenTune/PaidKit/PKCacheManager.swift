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
    private func stateKey(_ accountID: String) -> String { "account.\(accountID).state.v1" }
    private func snapshotKey(_ accountID: String) -> String { "account.\(accountID).snapshot.v1" }

    func saveCatalog(_ catalog: PKPlanCatalog) {
        if let data = try? encoder.encode(catalog) {
            keychain.save(data, for: Self.catalogKey)
        }
    }

    func loadCatalog() -> PKPlanCatalog? {
        guard let data = keychain.load(for: Self.catalogKey) else { return nil }
        return try? decoder.decode(PKPlanCatalog.self, from: data)
    }

    func saveState(_ state: PKEntitlementStateResponse) {
        guard let data = try? encoder.encode(state) else { return }
        keychain.save(data, for: stateKey(state.accountID))
    }

    func loadState(accountID: String) -> PKEntitlementStateResponse? {
        guard let data = keychain.load(for: stateKey(accountID)) else { return nil }
        return try? decoder.decode(PKEntitlementStateResponse.self, from: data)
    }

    func saveSnapshot(_ snapshot: PKSignedSnapshot, accountID: String) {
        guard let data = try? encoder.encode(snapshot) else { return }
        keychain.save(data, for: snapshotKey(accountID))
    }

    func loadSnapshot(accountID: String) -> PKSignedSnapshot? {
        guard let data = keychain.load(for: snapshotKey(accountID)) else { return nil }
        return try? decoder.decode(PKSignedSnapshot.self, from: data)
    }

    func clearAccount(_ accountID: String) {
        keychain.remove(for: stateKey(accountID))
        keychain.remove(for: snapshotKey(accountID))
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
