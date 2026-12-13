import Foundation

/// An inline ("ghost text") completion: text shown dimmed after the caret that a
/// single commit key would accept.
struct SearchGhostCompletion: Hashable, Sendable {
    var input: String
    /// Text to render after the caret (normalized casing).
    var suffix: String
    /// What accepting the completion produces.
    var fullText: String
    /// 0...1 — how far into the deepest candidate the consensus reaches,
    /// weighted by how many candidates back it.
    var confidence: Double
    /// How many candidates support the completion.
    var completionCount: Int
}

/// Builds an inline completion candidate from the suggestion corpus. A ghost is
/// only produced when candidates agree on a common extension beyond the input —
/// the suffix is the shared prefix of all candidate remainders, so it never
/// completes past the point where suggestions diverge.
struct SearchGhostCompletionBuilder: Sendable {
    /// Inputs shorter than this never get a ghost.
    var minimumInputLength = 2
    /// The shared remainder must be at least this long.
    var minimumRemainderLength = 1

    init() {}

    func ghost(for input: String, candidates: [String]) -> SearchGhostCompletion? {
        let inputKey = SearchText.normalizedKey(input)
        guard inputKey.count >= minimumInputLength, !candidates.isEmpty else { return nil }
        var remainders: [String] = []
        remainders.reserveCapacity(candidates.count)
        for candidate in candidates {
            let candidateKey = SearchText.normalizedKey(candidate)
            guard candidateKey.hasPrefix(inputKey), candidateKey.count > inputKey.count else { continue }
            remainders.append(String(candidateKey.dropFirst(inputKey.count)))
        }
        guard !remainders.isEmpty else { return nil }
        let common = Self.commonPrefix(remainders)
        guard common.count >= minimumRemainderLength else { return nil }
        let agreement = Double(remainders.count) / Double(candidates.count)
        let deepest = remainders.map(\.count).max() ?? common.count
        let coverage = deepest > 0 ? min(1, Double(common.count) / Double(deepest)) : 0
        return SearchGhostCompletion(
            input: inputKey,
            suffix: common,
            fullText: inputKey + common,
            confidence: agreement * coverage,
            completionCount: remainders.count
        )
    }

    private static func commonPrefix(_ strings: [String]) -> String {
        guard var prefix = strings.first else { return "" }
        for candidate in strings.dropFirst() {
            while !candidate.hasPrefix(prefix), !prefix.isEmpty {
                prefix = String(prefix.dropLast())
            }
            if prefix.isEmpty { break }
        }
        return prefix
    }
}
