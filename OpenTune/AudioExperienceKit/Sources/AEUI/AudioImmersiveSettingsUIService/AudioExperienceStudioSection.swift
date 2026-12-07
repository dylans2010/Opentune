#if canImport(SwiftUI)
import SwiftUI
import AEFoundation

struct AudioExperienceStudioSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            Toggle("Prefer Artist Stems", isOn: $model.configuration.studio.preferNativeStems)
                .disabled(!model.isProcessingEnabled)
            Toggle("Generate Estimated Stems Automatically", isOn: $model.configuration.studio.automaticEstimatedStems)
                .disabled(!model.isProcessingEnabled)
            AEControlCaption(
                text: "Estimated stems are produced by the host's on-device separation model and stay labelled as estimates."
            )
            Toggle("Background Stem Processing", isOn: $model.configuration.studio.backgroundStemProcessing)
                .disabled(!model.isProcessingEnabled)
            Toggle("Stem Playback", isOn: $model.configuration.studio.isStemPlaybackEnabled)
                .disabled(!model.isProcessingEnabled)

            LabeledContent("Separation Model", value: model.configuration.studio.stemModelIdentifier)
            Button("Clear Estimated Stem Cache") {
                model.onClearStemCache?()
            }
            .disabled(!model.isSDKAvailable)
            AEControlCaption(text: "Only estimated stem caches are deleted. Original recordings are never touched.")
        } header: {
            Text("Studio")
        }
        .opacity(model.isOriginalAudio ? 0.5 : 1)
    }
}
#endif
