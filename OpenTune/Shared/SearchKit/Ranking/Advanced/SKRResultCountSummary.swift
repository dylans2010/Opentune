import Foundation

/// Counts and labels what a result snapshot actually contains.
///
/// The results page, the diagnostics log and the funnel all need the same
/// numbers: how many of each kind, how many were hidden, which provider
/// supplied the head. This type computes them once from a plain list so no
/// view recomputes a count in its body.
enum SKRResultCountSummary {
    struct Entry: Equatable, Sendable {
        var id: String
        var kind: String
        var provider: String
    }

    struct Summary: Sendable {
        var total: Int
        var byKind: [(kind: String, count: Int)]
        var byProvider: [(provider: String, count: Int)]
        var headProvider: String?
        var isEmpty: Bool
        var accessibilityText: String
    }

    static func summarise(_ entries: [Entry]) -> Summary {
        var kinds: [String: Int] = [:]
        var providers: [String: Int] = [:]
        for entry in entries {
            kinds[entry.kind, default: 0] += 1
            providers[entry.provider, default: 0] += 1
        }
        let byKind = kinds.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.map { (kind: $0.key, count: $0.value) }
        let byProvider = providers.sorted { $0.key < $1.key }.map { (provider: $0.key, count: $0.value) }
        let headProvider = entries.first?.provider
        let text: String
        if entries.isEmpty {
            text = "No results"
        } else {
            let parts = byKind.map { "\($0.count) \($0.kind)" }
            text = "\(entries.count) results: " + parts.joined(separator: ", ")
        }
        return Summary(
            total: entries.count,
            byKind: byKind,
            byProvider: byProvider,
            headProvider: headProvider,
            isEmpty: entries.isEmpty,
            accessibilityText: text
        )
    }

    /// Compact text for a section header, e.g. "12 songs".
    static func label(count: Int, kind: String) -> String {
        "\(count) \(kind)\(count == 1 ? "" : "s")"
    }

    /// How many entries the head provider contributed to the first `k`.
    static func headConcentration(_ entries: [Entry], k: Int) -> Double {
        guard !entries.isEmpty else { return 0 }
        let head = entries.prefix(max(1, k))
        guard let top = head.first?.provider else { return 0 }
        let same = head.filter { $0.provider == top }.count
        return Double(same) / Double(head.count)
    }
}
