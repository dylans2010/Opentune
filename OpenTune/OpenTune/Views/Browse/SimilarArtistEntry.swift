import OpenTuneCore
import SwiftUI

/// A distinct artist surfaced by RecommendationKit's `.relatedArtists`
/// consumer — only entries with a resolvable browseId are kept.
struct SimilarArtistEntry: Identifiable, Sendable {
    var browseId: String
    var name: String
    var imageURL: String?
    var id: String { browseId }
}
