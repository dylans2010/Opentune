import Foundation
import OpenTuneCore

/// Whether a search category can be answered without connectivity and, when
/// it cannot, a short explanation for the UI.
struct OfflineCategoryCoverage: Sendable {
    var category: SearchCategory
    var isAnswerable: Bool
    /// Why the category is unavailable offline — nil when answerable.
    var reason: String?
}

/// Maps the union of offline provider capabilities to per-category coverage,
/// so the session can grey out dead sections instead of rendering empties.
enum OfflineCoverageAdvisor {
    static func coverage(
        for categories: [SearchCategory],
        providers: [any SearchProvider]
    ) -> [OfflineCategoryCoverage] {
        let capabilities = providers
            .filter { !$0.requiresNetwork }
            .reduce(SearchProviderCapabilities()) { $0.union($1.capabilities) }
        return categories.map { category in
            OfflineCategoryCoverage(
                category: category,
                isAnswerable: isAnswerable(category, capabilities: capabilities),
                reason: unavailabilityReason(for: category, capabilities: capabilities)
            )
        }
    }

    static func isAnswerable(_ category: SearchCategory, capabilities: SearchProviderCapabilities) -> Bool {
        unavailabilityReason(for: category, capabilities: capabilities) == nil
    }

    private static func unavailabilityReason(for category: SearchCategory, capabilities: SearchProviderCapabilities) -> String? {
        switch category {
        case .radio:
            return "Stations need an internet connection"
        case .lyrics:
            return capabilities.contains(.lyrics) ? nil : "No indexed lyrics available offline"
        case .songs, .artists, .albums, .playlists:
            let required = SearchProviderCapabilities.capability(for: category.entityKind ?? .song)
            return capabilities.contains(required) ? nil : "Not available in your offline library"
        case .all:
            return capabilities.isEmpty ? "Your library is not yet indexed" : nil
        }
    }

    /// Categories the picker should still display while offline.
    static func visibleCategories(from categories: [SearchCategory], providers: [any SearchProvider]) -> [SearchCategory] {
        coverage(for: categories, providers: providers).filter(\.isAnswerable).map(\.category)
    }
}
