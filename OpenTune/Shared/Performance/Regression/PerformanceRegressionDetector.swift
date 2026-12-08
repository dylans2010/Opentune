import Foundation
import os

struct RegressionVerdict: Equatable, Sendable {
    enum BudgetStatus: String, Sendable {
        case withinTarget
        case withinBudget
        case overBudget
        case untracked
    }

    var metric: PerformanceMetric
    var value: Double
    var status: BudgetStatus
    var baseline: Double?
    var regressedFromBaseline: Bool

    var needsAttention: Bool { status == .overBudget || regressedFromBaseline }
}

final class PerformanceRegressionDetector: Sendable {
    static let sampleLimit = 20
    static let minimumBaselineSamples = 5
    static let regressionRatio = 1.25

    private let samples: OSAllocatedUnfairLock<[String: [Double]]>
    private let save: @Sendable (Data) -> Void

    init(load: @Sendable () -> Data? = { nil }, save: @escaping @Sendable (Data) -> Void = { _ in }) {
        let stored = load().flatMap { try? JSONDecoder().decode([String: [Double]].self, from: $0) } ?? [:]
        samples = OSAllocatedUnfairLock(initialState: stored.mapValues { Array($0.filter(\.isFinite).suffix(Self.sampleLimit)) })
        self.save = save
    }

    static func userDefaultsBacked(_ defaults: UserDefaults = .standard, key: String = "performance.regression.baselines") -> PerformanceRegressionDetector {
        PerformanceRegressionDetector(
            load: { defaults.data(forKey: key) },
            save: { defaults.set($0, forKey: key) }
        )
    }

    func baseline(for metric: PerformanceMetric) -> Double? {
        let values = samples.withLock { $0[metric.rawValue] ?? [] }
        guard values.count >= Self.minimumBaselineSamples else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    static let baselineMetrics: Set<PerformanceMetric> = [
        .coldLaunch, .warmLaunch, .playbackStartup, .lyricLoad, .tabSwitch, .artworkLoad,
    ]

    @discardableResult
    func evaluate(_ metric: PerformanceMetric, value: Double) -> RegressionVerdict {
        let target = PerformanceTargets.target(for: metric)
        let status: RegressionVerdict.BudgetStatus
        if let target {
            status = value <= target.target ? .withinTarget : (value <= target.upperBudget ? .withinBudget : .overBudget)
        } else {
            status = .untracked
        }
        let baseline = baseline(for: metric)
        let tolerance = (target?.upperBudget ?? value) * 0.05
        let regressed = baseline.map { value > $0 * Self.regressionRatio && value - $0 > tolerance } ?? false
        guard value.isFinite, value >= 0 else {
            return RegressionVerdict(metric: metric, value: value, status: .untracked, baseline: baseline, regressedFromBaseline: false)
        }
        guard Self.baselineMetrics.contains(metric) else {
            return RegressionVerdict(metric: metric, value: value, status: status, baseline: nil, regressedFromBaseline: false)
        }
        let encoded: Data? = samples.withLock { all in
            var values = all[metric.rawValue] ?? []
            values.append(value)
            if values.count > Self.sampleLimit { values.removeFirst(values.count - Self.sampleLimit) }
            all[metric.rawValue] = values
            return try? JSONEncoder().encode(all)
        }
        if let encoded { save(encoded) }
        return RegressionVerdict(metric: metric, value: value, status: status, baseline: baseline, regressedFromBaseline: regressed)
    }
}
