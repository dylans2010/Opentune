import SwiftUI
import AudioExperienceKit

struct AudioExperienceDownloadsSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            Toggle("Optimize Downloading Tracks", isOn: $model.configuration.optimization.optimizeDownloads)
            Toggle("Analyze Downloaded Files", isOn: $model.configuration.intelligence.automaticAnalysis)

            Picker("Native Container Policy", selection: $model.configuration.quality.containerPolicy) {
                ForEach(AEConfiguration.Quality.ContainerPolicy.allCases, id: \.self) { policy in
                    Text(policy.displayName).tag(policy)
                }
            }

            LabeledContent("Verified Pipeline", value: "12 stages")
            Text(
                "Downloads flow through integrity validation, format detection, analysis, profile compilation, "
                    + "transition cues, lyrics caching, optional stems, optional container export, verification and "
                    + "an atomic commit. Optional stages never fail the download."
            )
            .font(.caption2)
            .foregroundStyle(.secondary)

            Text(
                model.configuration.quality.containerPolicy == .sidecarForLossy
                    ? "Lossy downloads use compact sidecar metadata; they are never inflated into lossless containers automatically."
                    : "Check the container policy: automatically converting lossy downloads cannot restore lost audio."
            )
            .font(.caption2)
            .foregroundStyle(model.configuration.quality.containerPolicy == .always ? .orange : .secondary)
        } header: {
            Text("Optimization & Downloads")
        }
    }
}
