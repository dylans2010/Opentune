import Foundation

/// Plan catalog repository with Keychain-backed read-through cache.
@MainActor
final class PKPlanRepository {
    private let backend: PKBackendClient
    private let cache: PKCacheManager

    init(backend: PKBackendClient, cache: PKCacheManager = .shared) {
        self.backend = backend
        self.cache = cache
    }

    func cachedCatalog() -> PKPlanCatalog? {
        cache.loadCatalog()
    }

    func refreshCatalog() async throws -> PKPlanCatalog {
        let catalog = try await backend.fetchPlans()
        cache.saveCatalog(catalog)
        return catalog
    }
}

/// Owns the active plan catalog and resolves individual plans.
@MainActor
final class PKPlanManager {
    private(set) var catalog: PKPlanCatalog

    init(catalog: PKPlanCatalog = PKPlanCatalog(plans: [])) {
        self.catalog = catalog
    }

    func apply(_ catalog: PKPlanCatalog) {
        self.catalog = catalog
    }

    var paidPlans: [PKPlan] { catalog.paidPlans }
    var freePlan: PKPlan { catalog.free }
    func plan(id: String) -> PKPlan? { catalog.plan(id: id) }
}
