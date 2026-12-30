import Foundation

/// Centralized, flag-aware feature access check. Global feature flags and
/// server-published plan entitlements are evaluated separately.
struct PKFeatureAccessManager: Sendable {
    func hasAccess(
        to feature: PKFeature,
        activeFeatureIDs: Set<String>,
        membershipActive: Bool,
        isFlagEnabled: @Sendable (String) -> Bool = { FeatureFlags.isEnabled($0) }
    ) -> Bool {
        // Existing Listenify feature flags still gate their own features.
        if let linkedFlag = feature.linkedFeatureFlag, !isFlagEnabled(linkedFlag) {
            return false
        }
        guard membershipActive else { return false }
        return activeFeatureIDs.contains(feature.id)
    }
}
