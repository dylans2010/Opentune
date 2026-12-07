import SwiftUI
import AudioExperienceKit

struct AudioExperienceHardwareSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            LabeledContent("Output", value: model.routeDescription)
            LabeledContent("Sample Rate", value: model.signalPath.map {
                "\(Int($0.outputSampleRate)) Hz"
            } ?? "Unknown")
            LabeledContent("Fidelity", value: model.fidelityDescription)
            LabeledContent("Head Tracking", value: model.capabilities.headTracking ? "Available" : "Unavailable")
            LabeledContent("Rate Matching", value: model.capabilities.hardwareRateMatch ? "Available" : "Unavailable")
            LabeledContent(
                "Exclusive Access",
                value: model.capabilities.exclusiveHogMode ? "Available" : "Unavailable"
            )
            LabeledContent(
                "Remembered Devices",
                value: "\(model.configuration.hardware.rememberedProfiles.count)"
            )

            if let limitations = model.signalPath?.limitations, !limitations.isEmpty {
                DisclosureGroup("Current Limitations") {
                    ForEach(limitations, id: \.self) { limitation in
                        Text(limitation)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            #if os(macOS)
            Toggle("Match DAC Sample Rate", isOn: $model.configuration.hardware.isRateMatchingEnabled)
            Toggle("Exclusive DAC Access", isOn: $model.configuration.hardware.isHogModeEnabled)
            #endif
        } header: {
            Text("Hardware")
        } footer: {
            Text(
                "A bit-perfect hardware path is only reported when Original Audio is active, the wired DAC is "
                    + "exclusive and rate-matched, and no application DSP is running."
            )
        }
    }
}
