import Foundation

/// Structural snapshot of an in-memory record set: entity counts per kind and
/// flag, the dominant tokens, and anomalies worth surfacing in diagnostics.
struct SearchIndexHealthReport: Sendable {
    var recordCount = 0
    var kindCounts: [SearchEntityKind: Int] = [:]
    var inLibraryCount = 0
    var likedCount = 0
    var downloadedCount = 0
    var catalogOnlyCount = 0
    var recentCount = 0
    var emptyTitleCount = 0
    var songsMissingArtistCount = 0
    var duplicateEntityIDs: [String] = []
    var topTokens: [(token: String, documents: Int)] = []
    var averageTitleLength = 0.0
    var anomalies: [String] = []
}

enum SearchIndexHealthAnalyzer {
    static let topTokenLimit = 12
    static let dominantTokenFraction = 0.5

    /// Scans records once and aggregates the report. `records` may come from
    /// the memory index or from decoded persistent rows — the analyzer only
    /// needs the derived record fields.
    static func report(for records: [SearchIndexRecord], topTokenLimit: Int = topTokenLimit) -> SearchIndexHealthReport {
        var report = SearchIndexHealthReport()
        var identifiers = Set<String>()
        var duplicates = Set<String>()
        var tokenDocuments: [String: Int] = [:]
        var titleLengthSum = 0
        for (offset, record) in records.enumerated() {
            if offset % 512 == 0, Task.isCancelled { break }
            let entity = record.entity
            report.recordCount += 1
            report.kindCounts[entity.kind, default: 0] += 1
            let flags = record.draft.flags
            if flags.contains(.inLibrary) { report.inLibraryCount += 1 }
            if flags.contains(.liked) { report.likedCount += 1 }
            if flags.contains(.downloaded) { report.downloadedCount += 1 }
            if flags.contains(.recent) { report.recentCount += 1 }
            if flags.isDisjoint(with: .libraryMask) { report.catalogOnlyCount += 1 }
            if record.normTitle.isEmpty { report.emptyTitleCount += 1 }
            if entity.kind == .song, record.normArtist.isEmpty { report.songsMissingArtistCount += 1 }
            titleLengthSum += record.normTitle.unicodeScalars.count
            if !identifiers.insert(entity.id).inserted { duplicates.insert(entity.id) }
            for token in Set(record.tokens.prefix(SearchIndexRecord.tokenLimit)) {
                tokenDocuments[token, default: 0] += 1
            }
        }
        report.duplicateEntityIDs = duplicates.sorted()
        if report.recordCount > 0 {
            report.averageTitleLength = Double(titleLengthSum) / Double(report.recordCount)
        }
        report.topTokens = tokenDocuments
            .sorted { lhs, rhs in lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key }
            .prefix(max(1, topTokenLimit))
            .map { (token: $0.key, documents: $0.value) }
        if report.emptyTitleCount > 0 {
            report.anomalies.append("\(report.emptyTitleCount) record(s) have an empty normalized title")
        }
        if !report.duplicateEntityIDs.isEmpty {
            report.anomalies.append("\(report.duplicateEntityIDs.count) duplicated entity identifier(s)")
        }
        let dominant = report.topTokens.first { Double($0.documents) > Double(report.recordCount) * dominantTokenFraction }
        if let dominant {
            report.anomalies.append("token \"\(dominant.token)\" appears in \(dominant.documents) of \(report.recordCount) records")
        }
        return report
    }
}
