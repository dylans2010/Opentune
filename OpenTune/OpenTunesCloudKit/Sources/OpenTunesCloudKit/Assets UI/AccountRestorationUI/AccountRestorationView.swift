#if canImport(SwiftUI)
import Observation
import SwiftUI

/// Drives restoration UI from real stage completion.
@Observable
@MainActor
public final class AccountRestorationModel {
    public private(set) var progress: RestorationProgress
    public private(set) var isRunning = false
    public private(set) var errorMessage: String?
    public private(set) var failedStage: RestorationStage?
    public private(set) var isComplete = false

    private let coordinator: AccountRestorationCoordinator

    public init(coordinator: AccountRestorationCoordinator) {
        self.coordinator = coordinator
        self.progress = RestorationProgress(
            currentStage: .connecting,
            completedStages: [],
            totalStages: RestorationStage.allCases.count
        )
    }

    public func refreshProgress() async {
        progress = await coordinator.progress()
        isComplete = progress.isComplete
    }

    public func start() async {
        guard !isRunning else { return }
        isRunning = true
        errorMessage = nil
        failedStage = nil
        defer { isRunning = false }
        let result = await coordinator.restore()
        progress = result.progress
        failedStage = result.failedStage
        errorMessage = result.errorMessage
        isComplete = result.outcome == .completed
    }

    public func retry() async {
        await start()
    }
}

/// Native restoration interface with genuine progress.
public struct AccountRestorationView: View {
    @State private var model: AccountRestorationModel

    public init(model: AccountRestorationModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)

            Image(systemName: model.isComplete ? "checkmark.circle.fill" : "icloud.and.arrow.down")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(model.isComplete ? .green : .accentColor)

            Text(model.isComplete ? "Your account is ready" : "Restoring your account")
                .font(.title2.weight(.semibold))

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(RestorationStage.allCases.enumerated()), id: \.element) { index, stage in
                    stageRow(stage, index: index)
                }
            }
            .frame(maxWidth: 420, alignment: .leading)

            ProgressView(value: model.progress.fraction)
                .frame(maxWidth: 420)

            if let error = model.errorMessage {
                VStack(spacing: 8) {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await model.retry() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isRunning)
                }
                .frame(maxWidth: 420)
            }

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await model.refreshProgress()
            if !model.isComplete {
                await model.start()
            }
        }
    }

    @ViewBuilder
    private func stageRow(_ stage: RestorationStage, index: Int) -> some View {
        let completed = model.progress.completedStages.contains(stage)
        let isCurrent = !completed && model.failedStage == stage
        HStack(spacing: 10) {
            Group {
                if completed {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else if isCurrent {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                } else if model.progress.currentStage == stage && model.isRunning {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 20)
            Text(stage.title)
                .foregroundStyle(completed ? .secondary : .primary)
            Spacer()
        }
    }
}
#endif
