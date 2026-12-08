import Foundation
#if canImport(Darwin)
import Darwin
#endif

enum StartupStage: Int, CaseIterable, Comparable, Sendable {
    case essential = 0
    case firstUsableInterface
    case deferred
    case opportunistic

    static func < (lhs: StartupStage, rhs: StartupStage) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct StartupTaskRecord: Equatable, Sendable {
    enum Outcome: String, Sendable {
        case pending
        case running
        case completed
        case skippedSafeMode
        case cancelled
    }

    var id: String
    var stage: StartupStage
    var outcome: Outcome = .pending
    var milliseconds: Double?
}

enum ProcessLaunch {
    static func startDate() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_starttime
        guard start.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }

    static var wasPrewarmed: Bool {
        ProcessInfo.processInfo.environment["ActivePrewarm"] == "1"
    }
}

@MainActor
final class StartupOptimizationManager {
    typealias Work = @MainActor @Sendable () async -> Void

    private struct Registration {
        let id: String
        let stage: StartupStage
        let dependencies: [String]
        let isOptional: Bool
        let work: Work
    }

    private let scheduler: IntelligentTaskScheduler
    private let clock: any PerformanceClock
    private let safeMode: Bool
    private let staggerInterval: TimeInterval
    private var registrations: [Registration] = []
    private var records: [String: StartupTaskRecord] = [:]
    private var pipeline: Task<Void, Never>?
    private let initStartedAt: TimeInterval
    private(set) var essentialMilliseconds: Double?
    private(set) var firstFrameMilliseconds: Double?
    private(set) var processLaunchMilliseconds: Double?
    private(set) var didReachFirstFrame = false
    var onStageFinished: (@MainActor (_ stage: StartupStage) -> Void)?

    init(
        scheduler: IntelligentTaskScheduler,
        clock: any PerformanceClock = SystemPerformanceClock(),
        safeMode: Bool = false,
        staggerInterval: TimeInterval = 0.15
    ) {
        self.scheduler = scheduler
        self.clock = clock
        self.safeMode = safeMode
        self.staggerInterval = staggerInterval
        initStartedAt = clock.now
    }

    var isSafeMode: Bool { safeMode }
    var taskRecords: [StartupTaskRecord] {
        registrations.compactMap { records[$0.id] }
    }

    func register(
        _ id: String,
        stage: StartupStage,
        dependsOn dependencies: [String] = [],
        optional: Bool = true,
        work: @escaping Work
    ) {
        guard !registrations.contains(where: { $0.id == id }) else { return }
        registrations.append(Registration(id: id, stage: stage, dependencies: dependencies, isOptional: optional, work: work))
        records[id] = StartupTaskRecord(id: id, stage: stage)
    }

    func markEssentialComplete() {
        guard essentialMilliseconds == nil else { return }
        essentialMilliseconds = (clock.now - initStartedAt) * 1_000
    }

    func markFirstFrame(processStart: Date? = ProcessLaunch.startDate(), prewarmed: Bool = ProcessLaunch.wasPrewarmed, now: Date = Date()) {
        guard !didReachFirstFrame else { return }
        didReachFirstFrame = true
        firstFrameMilliseconds = (clock.now - initStartedAt) * 1_000
        if let processStart, !prewarmed {
            let elapsed = now.timeIntervalSince(processStart) * 1_000
            if elapsed >= 0, elapsed < 60_000 { processLaunchMilliseconds = elapsed }
        }
        pipeline = Task { [weak self] in
            await self?.runStage(.firstUsableInterface, priority: .high)
            await self?.runStage(.deferred, priority: .low)
            await self?.runStage(.opportunistic, priority: .discretionary)
        }
    }

    func cancelPendingWork() {
        pipeline?.cancel()
        pipeline = nil
        for (id, record) in records where record.outcome == .pending {
            records[id]?.outcome = .cancelled
        }
    }

    func waitUntilFinished() async {
        await pipeline?.value
    }

    static func executionOrder(ids: [String], dependencies: [String: [String]]) -> [String] {
        let known = Set(ids)
        var ordered: [String] = []
        var placed: Set<String> = []
        var remaining = ids
        while !remaining.isEmpty {
            let ready = remaining.filter { id in
                (dependencies[id] ?? []).allSatisfy { !known.contains($0) || placed.contains($0) }
            }
            let batch = ready.isEmpty ? [remaining[0]] : ready
            for id in batch where placed.insert(id).inserted { ordered.append(id) }
            remaining.removeAll { placed.contains($0) }
        }
        return ordered
    }

    private func runStage(_ stage: StartupStage, priority: WorkloadPriority) async {
        let staged = registrations.filter { $0.stage == stage }
        let order = Self.executionOrder(
            ids: staged.map(\.id),
            dependencies: Dictionary(uniqueKeysWithValues: staged.map { ($0.id, $0.dependencies) })
        )
        for id in order {
            guard !Task.isCancelled, let registration = staged.first(where: { $0.id == id }) else { break }
            if safeMode && registration.isOptional {
                records[id]?.outcome = .skippedSafeMode
                continue
            }
            let started = clock.now
            let work = registration.work
            records[id]?.outcome = .running
            do {
                try await scheduler.run(priority: priority) { await work() }
                records[id]?.outcome = .completed
                records[id]?.milliseconds = (clock.now - started) * 1_000
            } catch {
                records[id]?.outcome = .cancelled
            }
            if stage >= .deferred, staggerInterval > 0 {
                try? await Task.sleep(for: .seconds(staggerInterval))
            }
        }
        if !Task.isCancelled { onStageFinished?(stage) }
    }
}
