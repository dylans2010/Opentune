import Foundation

/// Builds merged, ordered text ranges for every query term found in a result
/// title, so the UI can bold matches without searching again per term.
enum SKUHighlightRanges {
    static func ranges(for terms: [String], in text: String) -> [Range<String.Index>] {
        let cleaned = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }
        guard !cleaned.isEmpty, !text.isEmpty else { return [] }

        var found: [Range<String.Index>] = []
        for term in cleaned {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(
                      of: term,
                      options: [.caseInsensitive, .diacriticInsensitive],
                      range: searchStart..<text.endIndex
                  ) {
                if !found.contains(where: { $0.overlaps(range) }) {
                    found.append(range)
                }
                searchStart = range.upperBound
            }
        }
        return found.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// Percentage positions for a UI that draws highlights on a scaled label.
    static func normalizedPositions(for terms: [String], in text: String) -> [(start: Double, end: Double)] {
        guard !text.isEmpty else { return [] }
        let length = Double(text.count)
        return ranges(for: terms, in: text).map { range in
            let start = Double(text.distance(from: text.startIndex, to: range.lowerBound)) / length
            let end = Double(text.distance(from: text.startIndex, to: range.upperBound)) / length
            return (start, end)
        }
    }

    /// True when any term matches — a cheap "show the highlight" signal.
    static func hasMatch(terms: [String], in text: String) -> Bool {
        !ranges(for: terms, in: text).isEmpty
    }
}
