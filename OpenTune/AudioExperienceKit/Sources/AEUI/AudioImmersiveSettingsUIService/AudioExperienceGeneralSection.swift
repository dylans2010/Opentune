import SwiftUI
import AudioExperienceKit

struct AudioExperienceGeneralSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel
    @State private var showsMarketing = false

    var body: some View {
        Section {
            Toggle("Enable Audio Experience", isOn: $model.configuration.isEnabled)
            Toggle("Automatic Optimization", isOn: $model.configuration.autoOptimize)

            Picker("Processing Profile", selection: $model.configuration.profile) {
                ForEach(AEProcessingProfile.allCases, id: \.self) { profile in
                    Text(profile.displayName).tag(profile)
                }
            }

            Picker("Processing Mode", selection: $model.configuration.mode) {
                ForEach(AEProcessingMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Toggle("Original Audio", isOn: $model.configuration.quality.preferOriginalAudio)
            if model.isOriginalAudio {
                Label(
                    "Original Audio bypasses EQ, spatialization, acoustics and dynamics.",
                    systemImage: "info.circle"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Button("About Audio Experience") { showsMarketing = true }
        } header: {
            Text("General")
        } footer: {
            Text("Audio Experience analyses and processes eligible recordings locally. Nothing is uploaded.")
        }
        .sheet(isPresented: $showsMarketing) {
            NavigationStack {
                OAXImmersiveMarketingUI(variant: .expandedSheet, telemetry: model.telemetry)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsMarketing = false }
                        }
                    }
            }
        }
    }
}
