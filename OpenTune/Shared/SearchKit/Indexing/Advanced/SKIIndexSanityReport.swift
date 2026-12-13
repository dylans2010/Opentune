import Foundation

/// Health check over an index snapshot. Reports what is structurally wrong
/// without mutating anything, so a caller can log or repair deliberately.
struct SKIIndexSanityReport: Sendable, Equatable {
    var documentCount: Int
    var termCount: Int
    var emptyDocuments: Int
    var postingsOutOfRange: Int
    var duplicatePostings: Int
    var unsortedPostings: Int

    var isHealthy: Bool {
        emptyDocuments == 0 && postingsOutOfRange == 0 && duplicatePostings == 0 && unsortedPostings == 0
    }

    var summary: String {
        guard !isHealthy else { return "index ok (\(documentCount) docs, \(termCount) terms)" }
        return "index needs repair: \(emptyDocuments) empty, \(postingsOutOfRange) out of range, "
            + "\(duplicatePostings) duplicated, \(unsortedPostings) unsorted"
    }

    static func inspect(documentCount: Int, postings: [String: [Int]]) -> SKIIndexSanityReport {
        var emptyDocuments = 0
        var outOfRange = 0
        var duplicates = 0
        var unsorted = 0
        for ids in postings.values {
            if ids.isEmpty { emptyDocuments += 1 }
            if ids.contains(where: { $0 < 0 || $0 >= documentCount }) { outOfRange += 1 }
            if Set(ids).count != ids.count { duplicates += 1 }
            if zip(ids, ids.dropFirst()).contains(where: { $0 > $1 }) { unsorted += 1 }
        }
        return SKIIndexSanityReport(
            documentCount: documentCount,
            termCount: postings.count,
            emptyDocuments: emptyDocuments,
            postingsOutOfRange: outOfRange,
            duplicatePostings: duplicates,
            unsortedPostings: unsorted
        )
    }
}
