import Foundation
import Observation

/// Privacy-conscious record of App Intent executions. Stores action identifiers, outcomes and
/// durations only: never parameter values, entity names, transcripts or anything Siri heard.
@MainActor
@Observable
final class SiriDiagnosticsManager {
    static let shared = SiriDiagnosticsManager()
    static let capacity = 200
    private static let defaultsKey = "siri.diagnostics.records"

    enum Outcome: String, Codable, Sendable {
        case succeeded, failed, cancelled, unavailable, duplicate
    }

    struct Record: Codable, Identifiable, Sendable {
        var id = UUID()
        var action: String
        var outcome: Outcome
        var errorCode: String?
        var durationMs: Int
        var date: Date
    }

    struct ActionSummary: Identifiable, Sendable {
        var id: String { action }
        var action: String
        var runs: Int
        var failures: Int
        var averageMs: Int
        var lastRun: Date
        var lastOutcome: Outcome
    }

    private(set) var records: [Record] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([Record].self, from: data) {
            records = saved
        }
    }

    func record(action: String, outcome: Outcome, errorCode: String? = nil, duration: Duration) {
        let ms = Int(duration.components.seconds * 1_000 + duration.components.attoseconds / 1_000_000_000_000_000)
        records.append(Record(action: action, outcome: outcome, errorCode: errorCode, durationMs: ms, date: Date()))
        if records.count > Self.capacity { records.removeFirst(records.count - Self.capacity) }
        scheduleSave()
    }

    func clear() {
        records.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
    }

    var summaries: [ActionSummary] {
        Dictionary(grouping: records, by: \.action).map { action, runs in
            let last = runs.max { $0.date < $1.date } ?? runs[0]
            return ActionSummary(
                action: action,
                runs: runs.count,
                failures: runs.count { $0.outcome == .failed },
                averageMs: runs.reduce(0) { $0 + $1.durationMs } / runs.count,
                lastRun: last.date,
                lastOutcome: last.outcome
            )
        }
        .sorted { $0.lastRun > $1.lastRun }
    }

    func lastRecord(for action: String) -> Record? {
        records.last { $0.action == action }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            if let data = try? JSONEncoder().encode(self.records) {
                UserDefaults.standard.set(data, forKey: Self.defaultsKey)
            }
        }
    }
}
