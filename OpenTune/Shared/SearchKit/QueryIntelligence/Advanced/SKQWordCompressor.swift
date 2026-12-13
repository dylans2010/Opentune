import Foundation

/// Collapses the noise typing produces — repeated words ("love love love")
/// and stretched letters ("soooong" → "song") — without touching real words.
struct SKQWordCompressor: Sendable {
    /// Text with adjacent duplicate words and over-long runs collapsed.
    func compress(_ text: String) -> String {
        var kept: [String] = []
        var lastKey: String?
        for token in text.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let key = token.lowercased()
            if lastKey == key { continue }
            lastKey = key
            kept.append(String(token))
        }
        return kept.map { collapseRuns(in: $0) }.joined(separator: " ")
    }

    /// Reduces any run of the same letter longer than three to three.
    /// Three is kept because English has no longer natural runs ("ssss").
    func collapseRuns(in token: String) -> String {
        var result = ""
        var lastCharacter: Character?
        var runLength = 0
        for character in token {
            if character == lastCharacter {
                runLength += 1
                if runLength <= 3 { result.append(character) }
            } else {
                lastCharacter = character
                runLength = 1
                result.append(character)
            }
        }
        return result
    }

    /// True when the token had a run that was shortened.
    func wasStretched(_ token: String) -> Bool {
        collapseRuns(in: token) != token
    }

    /// How much noise the input carried, 0...1 — repeated words and runs.
    func noiseScore(_ text: String) -> Double {
        let tokens = text.split(whereSeparator: { $0 == " " }).map(String.init)
        guard tokens.count > 1 else {
            return tokens.first.map { wasStretched($0) ? 0.5 : 0 } ?? 0
        }
        var duplicates = 0
        for index in 1..<tokens.count where tokens[index].lowercased() == tokens[index - 1].lowercased() {
            duplicates += 1
        }
        let stretched = tokens.filter { wasStretched($0) }.count
        return min(1, Double(duplicates + stretched) / Double(tokens.count))
    }
}
