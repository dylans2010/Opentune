import Foundation

/// Coordinates server-state resolution and verified offline snapshots.
@MainActor
final class PKEntitlementManager {
    let resolver = PKEntitlementResolver()
    let validator = PKEntitlementValidator()
    let offline: PKOfflineManager
    private let cache: PKCacheManager

    init(offline: PKOfflineManager, cache: PKCacheManager = .shared) {
        self.offline = offline
        self.cache = cache
    }

    func resolve(state: PKEntitlementStateResponse, catalog: PKPlanCatalog) -> PKResolvedMembership {
        resolver.resolve(state: state, catalog: catalog)
    }

    /// Verifies the server-signed snapshot, stores it only when valid, and
    /// returns the offline validity deadline.
    func verifyAndStore(snapshot: PKSignedSnapshot, accountID: String, now: Date = Date()) -> Date? {
        guard let payload = try? offline.verify(snapshot: snapshot, accountID: accountID, now: now) else {
            return nil
        }
        cache.saveSnapshot(snapshot, accountID: accountID)
        return Date(timeIntervalSince1970: TimeInterval(payload.offlineValidUntil))
    }

    /// Returns a verified offline membership for the account when possible.
    func cachedOfflineMembership(accountID: String, catalog: PKPlanCatalog, now: Date = Date()) -> PKResolvedMembership? {
        guard let snapshot = cache.loadSnapshot(accountID: accountID),
              let payload = try? offline.verify(snapshot: snapshot, accountID: accountID, now: now) else {
            return nil
        }
        return resolver.resolve(offline: payload, catalog: catalog, now: now)
    }

    func clearOfflineSnapshot(accountID: String) {
        cache.clearAccount(accountID)
    }
}
