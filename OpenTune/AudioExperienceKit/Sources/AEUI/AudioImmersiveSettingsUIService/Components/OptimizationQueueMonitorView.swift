import SwiftUI
import AudioExperienceKit

/// Live queue and verification state for background optimization.
public struct OptimizationQueueMonitorView: View {
    private let state: AEOptimizationState
    private let summary: String
    private let thermalDescription: String
    private let onPause: (() -> Void)?
    private let onResume: (() -> Void)?
    private let onRetry: (() -> Void)?

    public init(
        state: AEOptimizationState,
        summary: String,
        thermalDescription: String,
        onPause: (() -> Void)? = nil,
        onResume: (() -> Void)? = nil,
        onRetry: (() -> Void)? = nil
    ) {
        self.state = state
        self.summary = summary
        self.thermalDescription = thermalDescription
        self.onPause = onPause
        self.onResume = onResume
        self.onRetry = onRetry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(state.displayName)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(thermalDescription)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(summary)
                .font(.caption2)
                .foregroundStyle(.secondary)

            if let reason = reason(for: state) {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Pause") { onPause?() }
                    .disabled(onPause == nil || !state.isInFlight)
                Button("Resume") { onResume?() }
                    .disabled(onResume == nil || state.isInFlight)
                Button("Retry") { onRetry?() }
                    .disabled(onRetry == nil || !(state.isTerminalFailure))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var color: Color {
        switch state {
        case .optimized: .green
        case .partiallySupported: .yellow
        case .failed, .unsupported: .red
        case .outdated: .orange
        case .queued, .analyzing, .optimizing: .blue
        case .notAnalyzed: .secondary
        }
    }

    private func reason(for state: AEOptimizationState) -> String? {
        switch state {
        case .partiallySupported(let reason), .unsupported(let reason), .failed(let reason):
            reason
        default:
            nil
        }
    }
}
