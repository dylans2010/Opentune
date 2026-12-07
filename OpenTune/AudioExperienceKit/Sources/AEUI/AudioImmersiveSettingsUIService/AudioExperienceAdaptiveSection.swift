import SwiftUI
import AudioExperienceKit

struct AudioExperienceAdaptiveSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            Toggle("Adaptive Sound", isOn: $model.configuration.adaptive.isEnabled)
            Toggle("Automatic Output Detection", isOn: $model.configuration.adaptive.automaticOutputDetection)
            Toggle("ISO 226 Loudness Compensation", isOn: $model.configuration.adaptive.iso226Compensation)
            Toggle("Dynamic Range Management", isOn: $model.configuration.adaptive.dynamicRangeManagement)
            Toggle("Low-Volume Enhancement", isOn: $model.configuration.adaptive.lowVolumeEnhancement)
            Toggle("Speaker Protection", isOn: $model.configuration.adaptive.speakerProtection)
            Toggle("Crossfeed", isOn: $model.configuration.adaptive.crossfeed)
            if model.configuration.adaptive.crossfeed {
                LabeledSlider(
                    title: "Crossfeed Amount",
                    value: $model.configuration.adaptive.crossfeedAmount,
                    range: 0...1
                )
            }

            Picker("Environment", selection: $model.configuration.adaptive.environmentPreset) {
                ForEach(AEConfiguration.Adaptive.EnvironmentPreset.allCases, id: \.self) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }

            Toggle("Linear-Phase EQ", isOn: $model.configuration.adaptive.isLinearPhaseEQ)

            NavigationLink {
                ParametricEQEditorView(bands: $model.configuration.adaptive.eqBands)
            } label: {
                Label("Parametric EQ", systemImage: "slider.vertical.3")
            }

            TextField(
                "Headphone target profile",
                text: Binding(
                    get: { model.configuration.adaptive.headphoneTargetProfileID ?? "" },
                    set: { model.configuration.adaptive.headphoneTargetProfileID = $0.isEmpty ? nil : $0 }
                )
            )

            Toggle("Hearing Personalization", isOn: $model.configuration.adaptive.hearingPersonalization)
            if model.configuration.adaptive.hearingPersonalization {
                Text(
                    model.configuration.adaptive.audiogramCompensationDB.isEmpty
                        ? "No audiogram imported. Import one in Hearing Personalization to apply gentle, capped compensation."
                        : "Audiogram compensation is applied with a \(String(format: "%.1f", model.configuration.adaptive.audiogramCompensationDB.min() ?? 0)) dB to \(String(format: "%.1f", model.configuration.adaptive.audiogramCompensationDB.max() ?? 0)) dB range."
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        } header: {
            Text("Adaptive")
        } footer: {
            Text(
                "Headphone correction is only claimed for a validated profile. Generic output profiles shift broadly "
                    + "and are labelled as such. Loudness changes gain only; dynamic range management is separate."
            )
        }
        .opacity(model.isOriginalAudio ? 0.45 : 1)
    }
}
