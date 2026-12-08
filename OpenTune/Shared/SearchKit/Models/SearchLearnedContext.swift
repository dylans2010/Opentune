import Foundation

struct SearchLearnedContext: Hashable, Sendable {
    static let confidentAffinity = 0.5
    static let exactAffinityFloor = 0.6

    var queryAffinity: [String: Double] = [:]
    var artistAffinity: [String: Double] = [:]
    var kindAffinity: [SearchEntityKind: Double] = [:]

    static let none = SearchLearnedContext()

    var isEmpty: Bool { queryAffinity.isEmpty && artistAffinity.isEmpty }
}
