import SwiftUI
import AudioExperienceKit

struct AudioExperienceOptimizationSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            Toggle("Background Optimization", isOn: $model.configuration.optimization.isSchedulerEnabled)
            Toggle("Optimize Downloads", isOn: $model.configuration.optimization.optimizeDownloads)
            Toggle("Background Processing", isOn: $model.configuration.optimization.backgroundProcessing)
            Toggle("Charging Only", isOn: $model.configuration.optimization.chargingOnly)

            Stepper(
                "Look-Ahead: \(model.configuration.optimization.lookaheadTracks) tracks",
                value: $model.configuration.optimization.lookaheadTracks,
                in: 0...20
            )

            Picker("Resource Usage", selection: $model.configuration.optimization.resourceTier) {
                ForEach(AEConfiguration.Optimization.ResourceTier.allCases, id: \.self) { tier in
                    Text(tier.displayName).tag(tier)
                }
            }

            Stepper(
                "Concurrent Jobs: \(model.configuration.optimization.maximumConcurrentJobs)",
                value: $model.configuration.optimization.maximumConcurrentJobs,
                in: 1...8
            )

            OptimizationQueueMonitorView(
                state: model.optimizationState,
                summary: "\(model.optimizationQueuedCount) queued · \(model.optimizationFailedCount) failed",
                thermalDescription: model.telemetry.map { telemetry in
                    telemetry.qualityShedLevel > 0
                        ? "Quality shedding level \(telemetry.qualityShedLevel)"
                        : "Nominal"
                } ?? "Nominal",
                onPause: model.onPauseOptimization,
                onResume: model.onResumeOptimization,
                onRetry: model.onRetryFailed
            )


            if let message = model.lastDiagnosticMessage {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Optimization")
        } footer: {
            Text(
                "The Listenify Optimized badge only appears after source integrity, analysis, profile checksum "
                    + "and transition metadata all pass."
            )
        }
    }
}
