import Foundation

/// Builds a token → posting list inverted index from documents that are
/// already split into tokens. Positional postings keep the token offsets so a
/// caller can later score phrase matches without re-tokenizing the document.
struct SKIInvertedIndexBuilder: Sendable {
    struct Posting: Sendable, Equatable {
        var documentID: Int
        var termFrequency: Int
        var positions: [Int]
    }

    let documents: [[String]]

    init(documents: [[String]]) {
        self.documents = documents
    }

    /// Returns a dictionary keyed by normalized token. Documents are numbered
    /// by their index in `documents`.
    func build() -> [String: [Posting]] {
        var index: [String: [Posting]] = [:]
        for (documentID, tokens) in documents.enumerated() {
            var local: [String: (count: Int, positions: [Int])] = [:]
            for (position, raw) in tokens.enumerated() {
                let token = Self.normalize(raw)
                guard !token.isEmpty else { continue }
                var entry = local[token] ?? (0, [])
                entry.count += 1
                entry.positions.append(position)
                local[token] = entry
            }
            for (token, entry) in local {
                index[token, default: []].append(
                    Posting(documentID: documentID, termFrequency: entry.count, positions: entry.positions)
                )
            }
        }
        for token in index.keys {
            index[token]?.sort { $0.documentID < $1.documentID }
        }
        return index
    }

    static func normalize(_ token: String) -> String {
        token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
