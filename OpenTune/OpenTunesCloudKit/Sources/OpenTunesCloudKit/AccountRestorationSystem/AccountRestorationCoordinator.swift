import Foundation

/// Ordered restoration stages. Progress is derived from stages actually
/// completed, never from a timer or a fixed percentage.
public enum RestorationStage: String, Codable, Sendable, CaseIterable {
    case connecting
    case profile
    case settings
    case library
    case playlists
    case musicIntelligence
    case listeningHistory
    case devicesAndPlayback
    case finishing

    public var title: String {
        switch self {
        case .connecting: return "Connecting to your account"
        case .profile: return "Restoring your profile"
        case .settings: return "Restoring your settings"
        case .library: return "Restoring your library"
        case .playlists: return "Restoring your playlists"
        case .musicIntelligence: return "Restoring your music intelligence"
        case .listeningHistory: return "Restoring your listening history"
        case .devicesAndPlayback: return "Connecting your devices"
        case .finishing: return "Finishing synchronization"
        }
    }

    /// Stages that must finish before the app is usable. Historical data keeps
    /// downloading after that, and the UI says so.
    public var isEssential: Bool {
        switch self {
        case .connecting, .profile, .settings, .library, .playlists, .musicIntelligence:
            return true
        case .listeningHistory, .devicesAndPlayback, .finishing:
            return false
        }
    }
}

/// Performs the work for one stage. The app wires each stage to the real
/// subsystem that owns that data.
public protocol RestorationStageRunning: Sendable {
    func run(stage: RestorationStage) async throws
}

public struct RestorationProgress: Sendable, Equatable {
    public var currentStage: RestorationStage
    public var completedStages: [RestorationStage]
    public var totalStages: Int

    public var fraction: Double {
        guard totalStages > 0 else { return 0 }
        return min(1, Double(completedStages.count) / Double(totalStages))
    }

    public var isComplete: Bool {
        completedStages.count == totalStages
    }

    public var isUsable: Bool {
        let essential = RestorationStage.allCases.filter(\.isEssential)
        return essential.allSatisfy { completedStages.contains($0) }
    }
}

public struct RestorationResult: Sendable {
    public enum Outcome: String, Sendable {
        case completed
        case partiallyCompleted
        case failed
        case cancelled
    }

    public var outcome: Outcome
    public var progress: RestorationProgress
    public var failedStage: RestorationStage?
    public var errorMessage: String?
    public var startedAt: Date
    public var finishedAt: Date

    public var duration: TimeInterval { finishedAt.timeIntervalSince(startedAt) }
}

/// Resumable, checkpointed account restoration.
///
/// Each completed stage is persisted. A network drop, termination or a failed
/// stage resumes from the first incomplete stage instead of starting over. The
/// coordinator never reports `.completed` while a stage is missing.
public actor AccountRestorationCoordinator {
    private struct Checkpoint: Codable, Sendable {
        var completedStages: [String]
        var startedAt: Date?
        var updatedAt: Date
    }

    private let accountID: OpenTunesUserID
    private let fileURL: URL
    private let runner: any RestorationStageRunning
    private var checkpoint: Checkpoint
    private var runningTask: Task<RestorationResult, Never>?

    public init(
        accountID: OpenTunesUserID,
        runner: any RestorationStageRunning,
        paths: CloudPaths = CloudPaths()
    ) {
        self.accountID = accountID
        self.runner = runner
        let directory = paths.accountDirectory(accountID)
        self.fileURL = paths.file("restoration.json", in: directory)
        self.checkpoint = (try? CloudFileStore.load(Checkpoint.self, from: fileURL))
            ?? Checkpoint(completedStages: [], startedAt: nil, updatedAt: Date())
    }

    public func progress() -> RestorationProgress {
        let completed = checkpoint.completedStages.compactMap(RestorationStage.init(rawValue:))
        let nextStage = RestorationStage.allCases.first { !completed.contains($0) } ?? .finishing
        return RestorationProgress(
            currentStage: nextStage,
            completedStages: completed,
            totalStages: RestorationStage.allCases.count
        )
    }

    /// Runs or resumes restoration. Concurrent callers share one run.
    @discardableResult
    public func restore() async -> RestorationResult {
        if let runningTask { return await runningTask.value }
        let task = Task<RestorationResult, Never> { [self] in
            await performRestore()
        }
        runningTask = task
        defer { runningTask = nil }
        return await task.value
    }

    public func reset() {
        checkpoint = Checkpoint(completedStages: [], startedAt: nil, updatedAt: Date())
        CloudFileStore.remove(at: fileURL)
    }

    private func performRestore() async -> RestorationResult {
        let startedAt = checkpoint.startedAt ?? Date()
        checkpoint.startedAt = startedAt
        var completed = Set(checkpoint.completedStages.compactMap(RestorationStage.init(rawValue:)))
        var result = RestorationResult(
            outcome: .failed,
            progress: RestorationProgress(
                currentStage: .connecting,
                completedStages: completed.sorted { order($0) < order($1) },
                totalStages: RestorationStage.allCases.count
            ),
            failedStage: nil,
            errorMessage: nil,
            startedAt: startedAt,
            finishedAt: Date()
        )

        for stage in RestorationStage.allCases where !completed.contains(stage) {
            if Task.isCancelled {
                result.outcome = .cancelled
                result.progress.currentStage = stage
                result.finishedAt = Date()
                return result
            }

            do {
                try await runner.run(stage: stage)
                completed.insert(stage)
                checkpoint.completedStages = completed.map(\.rawValue)
                checkpoint.updatedAt = Date()
                try? CloudFileStore.save(checkpoint, to: fileURL)
            } catch let error as CloudError {
                result.failedStage = stage
                result.errorMessage = error.localizedDescription
                result.outcome = completed.isEmpty ? .failed : .partiallyCompleted
                result.progress = RestorationProgress(
                    currentStage: stage,
                    completedStages: completed.sorted { order($0) < order($1) },
                    totalStages: RestorationStage.allCases.count
                )
                result.finishedAt = Date()
                return result
            } catch {
                result.failedStage = stage
                result.errorMessage = "Restoration stopped at “\(stage.title)”. You can retry."
                result.outcome = completed.isEmpty ? .failed : .partiallyCompleted
                result.progress = RestorationProgress(
                    currentStage: stage,
                    completedStages: completed.sorted { order($0) < order($1) },
                    totalStages: RestorationStage.allCases.count
                )
                result.finishedAt = Date()
                return result
            }
        }

        result.outcome = .completed
        result.progress = RestorationProgress(
            currentStage: .finishing,
            completedStages: completed.sorted { order($0) < order($1) },
            totalStages: RestorationStage.allCases.count
        )
        result.finishedAt = Date()
        try? CloudFileStore.save(checkpoint, to: fileURL)
        return result
    }

    private func order(_ stage: RestorationStage) -> Int {
        RestorationStage.allCases.firstIndex(of: stage) ?? 0
    }
}
