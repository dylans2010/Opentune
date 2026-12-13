import Foundation
import OpenTuneCore

/// The execution shape of a search made while connectivity is absent: which
/// providers still answer, which categories silently degrade, and which
/// non-index fallbacks remain available.
struct OfflineSearchPlan: Sendable {
    /// Local providers able to satisfy the request's required capabilities.
    var providers: [SearchSourceID]
    /// Categories no offline provider can answer — the UI should suppress or
    /// mark them rather than show an empty section.
    var droppedCategories: [SearchCategory]
    /// The category the request degrades to when its own was dropped.
    var effectiveCategory: SearchCategory
    /// The resolved scope; offline searches force at least library scope for
    /// remote-only intents.
    var scope: SearchScopeHint
    /// Whether history suggestions remain a valid autocomplete source.
    var allowsHistorySuggestions: Bool
    /// Whether previously cached remote pages may still be served.
    var allowsCachedResults: Bool

    var isEmpty: Bool { providers.isEmpty }
}

enum OfflineSearchPlanner {
    /// Categories that never make sense without connectivity.
    static let remoteOnlyCategories: [SearchCategory] = [.radio]

    static func plan(
        request: SearchProviderRequest,
        providers: [any SearchProvider],
        allowsCachedResults: Bool = true
    ) -> OfflineSearchPlan {
        let usable = providers.filter { provider in
            !provider.requiresNetwork
                && !provider.capabilities.isDisjoint(with: request.requiredCapabilities)
        }
        let coveredCapabilities = usable.reduce(SearchProviderCapabilities()) { $0.union($1.capabilities) }
        let dropped = SearchCategory.allCases.filter { category in
            if remoteOnlyCategories.contains(category) { return true }
            guard let kind = category.entityKind else { return false }
            return coveredCapabilities.isDisjoint(with: SearchProviderCapabilities.capability(for: kind))
        }
        let effective = dropped.contains(request.category) ? SearchCategory.all : request.category
        return OfflineSearchPlan(
            providers: usable.map(\.id),
            droppedCategories: dropped,
            effectiveCategory: effective,
            scope: OfflineSearchEngine.scope(for: request.query, intent: request.intent),
            allowsHistorySuggestions: true,
            allowsCachedResults: allowsCachedResults
        )
    }

    /// Fast check for "does this category answer anything offline" without
    /// building a full plan.
    static func isCategoryAnswerable(_ category: SearchCategory, offlineCapabilities: SearchProviderCapabilities) -> Bool {
        if remoteOnlyCategories.contains(category) { return false }
        guard let kind = category.entityKind else { return !offlineCapabilities.isEmpty }
        return !offlineCapabilities.isDisjoint(with: SearchProviderCapabilities.capability(for: kind))
    }
}
