import Foundation
import OpenTuneCore

/// Entity fields a provider can be expected to populate — used to route
/// queries to providers that actually carry the data being asked for.
enum SearchProviderField: String, Hashable, Sendable, CaseIterable {
    case title
    case artist
    case album
    case artwork
    case year
    case duration
    case isrc
    case snippet
}

/// One row of the matrix: what a provider can return and how complete its
/// entities are.
struct SearchProviderCoverage: Sendable {
    var source: SearchSourceID
    var capabilities: SearchProviderCapabilities
    var categories: [SearchCategory]
    var fields: Set<SearchProviderField>
    var isLocal: Bool

    /// Categories minus capabilities this provider cannot serve for a request.
    func canServe(_ request: SearchProviderRequest) -> Bool {
        !capabilities.isDisjoint(with: request.requiredCapabilities)
    }
}

/// Static per-source field-coverage table plus derived category routing.
struct SearchProviderCoverageMatrix: Sendable {
    private(set) var entries: [SearchSourceID: SearchProviderCoverage]

    init(providers: [any SearchProvider]) {
        var entries: [SearchSourceID: SearchProviderCoverage] = [:]
        for provider in providers {
            entries[provider.id] = SearchProviderCoverage(
                source: provider.id,
                capabilities: provider.capabilities,
                categories: Self.categories(for: provider.capabilities),
                fields: Self.fields(for: provider.id),
                isLocal: !provider.requiresNetwork
            )
        }
        self.entries = entries
    }

    func coverage(for source: SearchSourceID) -> SearchProviderCoverage? {
        entries[source]
    }

    /// Providers able to answer the request — remote and local alike; the
    /// caller decides whether network providers are reachable.
    func serving(_ request: SearchProviderRequest) -> [SearchSourceID] {
        entries.values.filter { $0.canServe(request) }.map(\.source)
    }

    /// Local providers able to answer the request while offline.
    func servingOffline(_ request: SearchProviderRequest) -> [SearchSourceID] {
        entries.values.filter { $0.isLocal && $0.canServe(request) }.map(\.source)
    }

    /// Requested fields no single provider covers completely — a hint that
    /// merged results are needed to satisfy the query.
    func uncoveredFields(for request: SearchProviderRequest, among sources: [SearchSourceID]) -> Set<SearchProviderField> {
        let combined = sources.compactMap { entries[$0] }.reduce(Set<SearchProviderField>()) { $0.union($1.fields) }
        return Set(SearchProviderField.allCases).subtracting(combined)
    }

    static func categories(for capabilities: SearchProviderCapabilities) -> [SearchCategory] {
        SearchCategory.allCases.filter { category in
            switch category {
            case .lyrics: return capabilities.contains(.lyrics)
            case .all: return !capabilities.isDisjoint(with: .music)
            default:
                guard let kind = category.entityKind else { return false }
                return capabilities.contains(SearchProviderCapabilities.capability(for: kind))
            }
        }
    }

    /// Hand-maintained field coverage per source — providers do not declare
    /// per-field completeness, so the matrix encodes what each one reliably
    /// returns.
    static func fields(for source: SearchSourceID) -> Set<SearchProviderField> {
        switch source {
        case .library, .downloads, .localIndex:
            return [.title, .artist, .album, .artwork, .year, .duration, .isrc]
        case .catalog:
            return [.title, .artist, .album, .artwork, .year, .duration]
        case .radio:
            return [.title, .artwork]
        case .lyrics:
            return [.title, .artist, .snippet]
        case .semantic:
            return [.title, .artist, .album]
        case .musicBrainz:
            return [.title, .album, .year, .isrc]
        }
    }
}
