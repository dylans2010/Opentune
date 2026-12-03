// LOCAL ONLY: engines receive only a sanitized `RecommendationContext`
// (seed song, playlist songs, excluded ids) and return catalog-resolved
// songs. Taste profiles, history, likes, and skips never leave the device
// and are never handed to an engine. Engines may only resolve songs through
// the existing catalog paths (`RecommendationCatalogSource`); they add no
// network client, analytics, or identifiers of their own.

import Foundation

/// A pluggable source of next-song recommendations.
///
/// The contract:
/// - Input is ONLY a sanitized `RecommendationContext`: the seed song, the
///   current playlist songs, and the ids to exclude. An engine never receives
///   raw listening history, play counts, likes, or skips.
/// - Output is a list of already-resolved, catalog-verified `Song` values.
///   A search plan, a query string, or an unverified id is never a track:
///   every returned song must have come back from the catalogue or the
///   library through `RecommendationCatalogSource`.
/// - An engine that cannot produce anything from real data returns an empty
///   list (or throws, which the system treats as empty). It never invents a
///   song, a title, or an id.
/// - Engines are value types with no shared mutable state so they can be
///   fanned out concurrently by `MusicRecommendationsSystem`.
///
/// Engines may in future be powered by Core ML, Foundation Models, or other
/// native on-device engines through this protocol. In v1 the built-in engine
/// is Swift code over the existing catalog sources.
public protocol MusicRecommendationEngine: Sendable {
    /// Stable identifier, unique across the registry (for example
    /// `"catalog"`). Registration ignores a second engine with the same id.
    var id: String { get }
    /// Human-readable name shown in diagnostics and settings, if any.
    var displayName: String { get }
    /// Returns up to `limit` recommended songs continuing `context.seedSong`,
    /// excluding `context.excludedVideoIds`. Returns `[]` when no real
    /// recommendation can be produced. Throws only for a failed catalog
    /// lookup; the system treats a throw as "this engine has nothing".
    func recommend(context: RecommendationContext, limit: Int) async throws -> [Song]
}
