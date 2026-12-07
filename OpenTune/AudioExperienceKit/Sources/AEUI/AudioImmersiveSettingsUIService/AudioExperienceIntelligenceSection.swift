import SwiftUI
import AudioExperienceKit

struct AudioExperienceIntelligenceSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            Toggle("Automatic Analysis", isOn: $model.configuration.intelligence.automaticAnalysis)
            Toggle("Beat & Tempo Analysis", isOn: $model.configuration.intelligence.beatAnalysis)
            Toggle("Harmonic Analysis", isOn: $model.configuration.intelligence.harmonicAnalysis)
            Toggle("Structure Analysis", isOn: $model.configuration.intelligence.structureAnalysis)
            Toggle("Transition Optimization", isOn: $model.configuration.intelligence.transitionOptimization)
            Toggle("Share with Recommendations", isOn: $model.configuration.intelligence.shareWithRecommendations)
            Toggle(
                "Share with Intelligent Shuffle",
                isOn: $model.configuration.intelligence.shareWithIntelligentShuffle
            )

            Button {
                model.refreshAnalysis?()
            } label: {
                Label("Refresh Analysis", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(model.refreshAnalysis == nil)

            if let path = model.signalPath, let source = path.source {
                LabeledContent("Measured", value: source.summary)
            }
        } header: {
            Text("Intelligence")
        } footer: {
            Text(
                "Analysis runs on device and is shared with DJ, Shuffle, Transition Studio and smart collections "
                    + "from one cached record per recording."
            )
        }
    }
}
