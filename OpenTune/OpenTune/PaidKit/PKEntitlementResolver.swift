import Foundation

struct PKResolvedMembership: Sendable {
    let plan: PKPlan
    let entitlement: PKEntitlement?
    let features: [PKFeature]
    let status: PKPlanStatus
    let accountID: String?
    let offlineValidUntil: Date?
}

/// Pure resolution of a membership from a server response or a verified
/// offline snapshot.
struct PKEntitlementResolver: Sendable {
    func resolve(
        state: PKEntitlementStateResponse,
        catalog: PKPlanCatalog,
        now: Date = Date()
    ) -> PKResolvedMembership {
        let free = catalog.free
        if let current = state.current, current.entitlement.isActive(at: now) {
            var plan = current.plan
            if plan.features == nil {
                plan.features = current.features
            }
            let features = current.features.filter(\.isEnabled)
            return PKResolvedMembership(
                plan: plan,
                entitlement: current.entitlement,
                features: features,
                status: .active,
                accountID: state.accountID,
                offlineValidUntil: nil
            )
        }
        // Show an expired or revoked status from the most recent entitlement.
        if let latest = state.entitlements?.first(where: { $0.planID != PKConstants.freePlanID }) {
            let status = latest.status(at: now)
            if let plan = catalog.plan(id: latest.planID) {
                return PKResolvedMembership(
                    plan: plan, entitlement: latest, features: [], status: status,
                    accountID: state.accountID, offlineValidUntil: nil
                )
            }
        }
        return PKResolvedMembership(
            plan: free, entitlement: nil, features: [], status: .free,
            accountID: state.accountID, offlineValidUntil: nil
        )
    }

    func resolve(
        offline payload: PKOfflineSnapshotPayload,
        catalog: PKPlanCatalog,
        now: Date = Date()
    ) -> PKResolvedMembership {
        let free = catalog.free
        if !payload.isLifetime, let expiresAt = payload.expiresAt, Date(timeIntervalSince1970: TimeInterval(expiresAt)) <= now {
            return PKResolvedMembership(plan: free, entitlement: nil, features: [], status: .expired, accountID: payload.accountID, offlineValidUntil: Date(timeIntervalSince1970: TimeInterval(payload.offlineValidUntil)))
        }
        let basePlan = catalog.plan(id: payload.planID)
        var plan = basePlan ?? PKPlan(
            id: payload.planID, name: payload.planName, shortDescription: "",
            description: "", icon: payload.planIcon, accentColor: payload.planColor,
            durationDays: nil, isLifetime: payload.isLifetime, isFree: payload.planID == PKConstants.freePlanID
        )
        let catalogFeatures = plan.resolvedFeatures
        var features: [PKFeature] = payload.features.map { id in
            catalogFeatures.first(where: { $0.id == id }) ?? PKFeature(id: id, name: id)
        }
        features = features.filter(\.isEnabled)
        plan.features = features
        let entitlement = PKEntitlement(
            id: "offline-\(payload.accountID)",
            accountID: payload.accountID,
            planID: payload.planID,
            source: "offline_snapshot",
            licenseKeyID: nil,
            redemptionID: nil,
            activatedAt: Date(timeIntervalSince1970: TimeInterval(payload.issuedAt)),
            expiresAt: payload.expiresAt.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            isLifetime: payload.isLifetime,
            revokedAt: nil,
            revocationReason: nil,
            metadata: nil
        )
        return PKResolvedMembership(
            plan: plan,
            entitlement: entitlement,
            features: features,
            status: payload.planID == PKConstants.freePlanID ? .free : .active,
            accountID: payload.accountID,
            offlineValidUntil: Date(timeIntervalSince1970: TimeInterval(payload.offlineValidUntil))
        )
    }

    func activeFeatureIDs(from membership: PKResolvedMembership) -> Set<String> {
        membership.status == .active ? Set(membership.features.map(\.id)) : []
    }
}

struct PKEntitlementValidator: Sendable {
    func validate(state: PKEntitlementStateResponse, expectedAccountID: String) -> Bool {
        state.accountID == expectedAccountID
    }

    func validate(entitlement: PKEntitlement, accountID: String) -> Bool {
        entitlement.accountID == accountID && entitlement.isActive()
    }
}
