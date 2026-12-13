import Foundation

enum SearchPrewarmStepKind: String, Hashable, Sendable, CaseIterable {
    /// Touch the suggestion index so the next keystroke hits warm pages.
    case suggestionIndexWarm
    /// Rebuild the history structures used for suggestions.
    case historyRebuild
    /// Refresh negative-cache entries close to expiry.
    case negativeCacheWarm
    /// Warm the lyrics index — the most expensive step, longest idle only.
    case lyricIndexWarm
}

struct SearchPrewarmStep: Hashable, Sendable {
    var kind: SearchPrewarmStepKind
    /// Lower runs first.
    var priority: Int
    var estimatedMilliseconds: Int
}

struct SearchPrewarmPlan: Hashable, Sendable {
    var steps: [SearchPrewarmStep]

    var totalEstimatedMilliseconds: Int {
        steps.reduce(0) { $0 + $1.estimatedMilliseconds }
    }

    /// Deepest (most expensive) step included in this plan.
    var deepestKind: SearchPrewarmStepKind? { steps.last?.kind }
}

/// Plans index and cache warm-up work that may only run while the user is idle.
/// The planner tracks the last activity timestamp and sizes the plan to how long
/// the app has been quiet; nothing is ever planned while the workload inputs say
/// the device is constrained, indexing, backgrounded, or playing audio.
actor SearchIdlePrewarmPlanner {
    /// Quiet time required before any prewarm step is allowed.
    var minimumIdle: Duration = .seconds(8)
    /// Quiet time after which the expensive lyrics warm-up may be added.
    var deepWarmIdle: Duration = .seconds(60)
    /// Quiet time after which cache refresh joins the cheap steps.
    var cacheWarmIdle: Duration = .seconds(30)

    private let clock = ContinuousClock()
    private var lastActivity = ContinuousClock().now
    private(set) var plansIssued = 0

    init() {}

    func noteActivity() {
        lastActivity = clock.now
    }

    func idleDuration(now: ContinuousClock.Instant? = nil) -> Duration {
        (now ?? clock.now) - lastActivity
    }

    /// Time until a prewarm plan may be issued — nil while inputs disallow it.
    func delayUntilEligible(now: ContinuousClock.Instant? = nil, inputs: SearchWorkloadInputs = .standard) -> Duration? {
        guard Self.allowsPrewarm(inputs) else { return nil }
        let idle = idleDuration(now: now)
        return idle >= minimumIdle ? .zero : minimumIdle - idle
    }

    /// The plan that may run now, or nil when the app is not quiet or not allowed.
    func plan(now: ContinuousClock.Instant? = nil, inputs: SearchWorkloadInputs = .standard) -> SearchPrewarmPlan? {
        guard Self.allowsPrewarm(inputs) else { return nil }
        let idle = idleDuration(now: now)
        guard idle >= minimumIdle else { return nil }
        var steps = [
            SearchPrewarmStep(kind: .suggestionIndexWarm, priority: 0, estimatedMilliseconds: 120),
            SearchPrewarmStep(kind: .historyRebuild, priority: 1, estimatedMilliseconds: 60),
        ]
        if idle >= cacheWarmIdle {
            steps.append(SearchPrewarmStep(kind: .negativeCacheWarm, priority: 2, estimatedMilliseconds: 40))
        }
        if idle >= deepWarmIdle && inputs.thermalLevel == 0 {
            steps.append(SearchPrewarmStep(kind: .lyricIndexWarm, priority: 3, estimatedMilliseconds: 300))
        }
        plansIssued += 1
        return SearchPrewarmPlan(steps: steps)
    }

    private static func allowsPrewarm(_ inputs: SearchWorkloadInputs) -> Bool {
        inputs.isForeground && !inputs.isConstrained && !inputs.isIndexing && !inputs.isAudioPlaying
    }
}
