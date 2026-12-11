import Foundation

/// Turns the exposure ledger into a ranking signal.
///
/// An item shown many times and never picked is not a negative opinion. It is
/// evidence that the surface is wasting a slot. The penalty stays small and
/// decays, so one later pick can restore the item.
final class ExposureIntelligenceEngine {
    struct Stats: Sendable {
        var shown: Int
        var selected: Int
        var dismissed: Int
        var last: Date
    }

    private var stats: [String: Stats] = [:]

    func load(_ stored: [String: Stats]) {
        stats = stored.filter { $0.value.shown > 0 }
    }

    func noteShown(_ itemID: String, at date: Date = Date()) {
        var entry = stats[itemID] ?? Stats(shown: 0, selected: 0, dismissed: 0, last: date)
        entry.shown += 1
        entry.last = date
        stats[itemID] = entry
    }

    func noteSelected(_ itemID: String, at date: Date = Date()) {
        var entry = stats[itemID] ?? Stats(shown: 0, selected: 0, dismissed: 0, last: date)
        entry.selected += 1
        entry.last = date
        stats[itemID] = entry
    }

    func noteDismissed(_ itemID: String, at date: Date = Date()) {
        var entry = stats[itemID] ?? Stats(shown: 0, selected: 0, dismissed: 0, last: date)
        entry.dismissed += 1
        entry.last = date
        stats[itemID] = entry
    }

    /// Penalty in [0, 0.28] for an item that is shown but never picked.
    func penalty(for itemID: String, now: Date = Date()) -> Double {
        guard let entry = stats[itemID], entry.shown > 0 else { return 0 }
        let ignored = max(0, entry.shown - entry.selected - entry.dismissed)
        guard ignored > 0 else { return 0 }
        let rate = Double(ignored) / Double(entry.shown)
        let evidence = min(1, Double(entry.shown) / 6)
        let recency = exp(-max(0, now.timeIntervalSince(entry.last)) / (30 * 86_400))
        return min(0.28, rate * 0.22 * evidence * (0.4 + 0.6 * recency))
    }

    /// Small penalty for showing the same unpicked item again within a day.
    func repeatPenalty(for itemID: String, now: Date = Date()) -> Double {
        guard let entry = stats[itemID], entry.selected == 0 else { return 0 }
        let age = now.timeIntervalSince(entry.last)
        guard age >= 0, age < 20 * 3_600 else { return 0 }
        return 0.06 * (1 - age / (20 * 3_600))
    }

    func wipe() { stats.removeAll() }

    var count: Int { stats.count }
}

/// Offline quality report. It compares the live model with a popularity
/// baseline on the same listener's own events, so a regression shows up as a
/// number instead of a feeling.
public struct MIEvaluationReport: Sendable, Equatable {
    public var samples: Int
    /// Share of held-out items that appear in the top K.
    public var precisionAtK: Double
    public var mrr: Double
    public var ndcgAtK: Double
    public var baselinePrecisionAtK: Double
    public var baselineMRR: Double
    public var baselineNDCGAtK: Double

    public init(
        samples: Int, precisionAtK: Double, mrr: Double, ndcgAtK: Double,
        baselinePrecisionAtK: Double, baselineMRR: Double, baselineNDCGAtK: Double
    ) {
        self.samples = samples
        self.precisionAtK = precisionAtK
        self.mrr = mrr
        self.ndcgAtK = ndcgAtK
        self.baselinePrecisionAtK = baselinePrecisionAtK
        self.baselineMRR = baselineMRR
        self.baselineNDCGAtK = baselineNDCGAtK
    }

    /// Positive means the model beats popularity. The report is in-sample: the
    /// model has already seen these events, so treat it as a regression signal.
    public var mrrLift: Double { mrr - baselineMRR }
    public var beatsBaseline: Bool { mrrLift > 0.0001 }
}
