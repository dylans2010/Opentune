import Foundation

struct SemanticSearchPlan: Hashable, Sendable {
    var remoteQueries: [String]
    var genres: [String]
    var moods: [String]
    var yearRange: ClosedRange<Int>?
    var seedText: String?
}
