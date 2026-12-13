import Foundation

/// Versioned, exportable diagnostics report. All dictionary keys are plain
/// strings so the JSON schema stays stable across refactors.
struct SearchDiagnosticsReport: Codable, Sendable {
    static let currentSchemaVersion = 1

    struct Metric: Codable, Hashable, Sendable {
        var samples: Int
        var averageMilliseconds: Double
        var maximumMilliseconds: Double
        var lastMilliseconds: Double
    }

    struct Provider: Codable, Hashable, Sendable {
        var outcomes: [String: Int]
        var requests: Int
        var reliability: Double
        var averageLatencyMilliseconds: Double
    }

    struct ZeroResult: Codable, Hashable, Sendable {
        var query: String
        var occurrences: Int
        var remoteAttemptedCount: Int
        var lastSeen: Date
    }

    struct Funnel: Codable, Hashable, Sendable {
        var sessions: Int
        var stageSessions: [String: Int]
    }

    var schemaVersion: Int
    var generatedAt: Date
    var metrics: [String: Metric]
    var counters: [String: Int]
    var providers: [String: Provider]
    var funnel: Funnel?
    var zeroResultQueries: [ZeroResult]
    var retainedEvents: Int
}

/// Builds the exportable report from the various diagnostics collectors.
enum SearchDiagnosticsReportBuilder {
    static func build(
        diagnostics: SearchDiagnosticsSnapshot = SearchDiagnostics.shared.snapshot(),
        providerStats: [SearchSourceID: SearchProviderStats] = [:],
        funnel: SearchFunnelSnapshot? = nil,
        zeroResults: [SearchZeroResultEntry] = [],
        retainedEvents: Int = 0,
        at date: Date = Date()
    ) -> SearchDiagnosticsReport {
        var metrics: [String: SearchDiagnosticsReport.Metric] = [:]
        for (metric, summary) in diagnostics.metrics {
            metrics[metric.rawValue] = SearchDiagnosticsReport.Metric(
                samples: summary.samples,
                averageMilliseconds: summary.averageMilliseconds,
                maximumMilliseconds: summary.maximumMilliseconds,
                lastMilliseconds: summary.lastMilliseconds
            )
        }
        var counters: [String: Int] = [:]
        for (counter, value) in diagnostics.counters {
            counters[counter.rawValue] = value
        }
        var providers: [String: SearchDiagnosticsReport.Provider] = [:]
        for (source, stats) in providerStats {
            var outcomes: [String: Int] = [:]
            for (outcome, count) in stats.outcomes {
                outcomes[outcome.rawValue] = count
            }
            providers[source.rawValue] = SearchDiagnosticsReport.Provider(
                outcomes: outcomes,
                requests: stats.requests,
                reliability: stats.reliability,
                averageLatencyMilliseconds: stats.averageLatencyMilliseconds
            )
        }
        let funnelReport = funnel.map { snapshot in
            var stages: [String: Int] = [:]
            for (stage, count) in snapshot.stageSessions {
                stages[stage.rawValue] = count
            }
            return SearchDiagnosticsReport.Funnel(sessions: snapshot.sessions, stageSessions: stages)
        }
        let zeroResultReports = zeroResults.map { entry in
            SearchDiagnosticsReport.ZeroResult(
                query: entry.displayText,
                occurrences: entry.occurrences,
                remoteAttemptedCount: entry.remoteAttemptedCount,
                lastSeen: entry.lastSeen
            )
        }
        return SearchDiagnosticsReport(
            schemaVersion: SearchDiagnosticsReport.currentSchemaVersion,
            generatedAt: date,
            metrics: metrics,
            counters: counters,
            providers: providers,
            funnel: funnelReport,
            zeroResultQueries: zeroResultReports,
            retainedEvents: retainedEvents
        )
    }

    static func json(_ report: SearchDiagnosticsReport, prettyPrinted: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return try encoder.encode(report)
    }
}
