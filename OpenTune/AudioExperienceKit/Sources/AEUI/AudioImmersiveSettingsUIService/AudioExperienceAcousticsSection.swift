#if canImport(SwiftUI)
import SwiftUI
import AEFoundation

struct AudioExperienceAcousticsSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            Toggle("Acoustic Environment", isOn: $model.configuration.acoustics.isEnabled)
                .disabled(!model.isProcessingEnabled)

            Picker("Room", selection: $model.configuration.acoustics.preset) {
                ForEach(AEConfiguration.Acoustics.Preset.allCases, id: \.self) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }
            .disabled(!model.isProcessingEnabled || !model.configuration.acoustics.isEnabled)

            Toggle("BRIR Convolution Mode", isOn: $model.configuration.acoustics.isConvolutionMode)
                .disabled(!model.configuration.acoustics.isEnabled)

            VStack(alignment: .leading) {
                Text(String(format: "Wet Level: %.0f%%", model.configuration.acoustics.wetLevel * 100))
                Slider(value: $model.configuration.acoustics.wetLevel, in: 0...1)
            }
            .disabled(!model.configuration.acoustics.isEnabled)

            VStack(alignment: .leading) {
                Text(String(format: "Pre-Delay: %.0f ms", model.configuration.acoustics.preDelayMilliseconds))
                Slider(value: $model.configuration.acoustics.preDelayMilliseconds, in: 0...120, step: 1)
            }
            .disabled(!model.configuration.acoustics.isEnabled)

            VStack(alignment: .leading) {
                Text(String(format: "RT60: %.1f s", model.configuration.acoustics.rt60Seconds))
                Slider(value: $model.configuration.acoustics.rt60Seconds, in: 0.2...6, step: 0.1)
            }
            .disabled(!model.configuration.acoustics.isEnabled)

            VStack(alignment: .leading) {
                Text(String(format: "Room Size: %.1f × %.1f × %.1f m",
                            model.configuration.acoustics.roomSizeMeters.width,
                            model.configuration.acoustics.roomSizeMeters.depth,
                            model.configuration.acoustics.roomSizeMeters.height))
                Slider(value: $model.configuration.acoustics.roomSizeMeters.width, in: 4...40, step: 0.5)
                Slider(value: $model.configuration.acoustics.roomSizeMeters.depth, in: 4...60, step: 0.5)
            }
            .disabled(!model.configuration.acoustics.isEnabled)

            VStack(alignment: .leading) {
                Text(String(format: "Vocal Clarity: %.2f", model.configuration.acoustics.vocalClarity))
                Slider(value: $model.configuration.acoustics.vocalClarity, in: 0...1)
            }
            .disabled(!model.configuration.acoustics.isEnabled)

            Button("Reset to Original") {
                model.configuration.acoustics.isEnabled = false
                model.configuration.acoustics.preset = .original
            }
            .disabled(!model.configuration.acoustics.isEnabled)
        } header: {
            Text("Acoustics")
        } footer: {
            Text("Acoustic environments are optional and never presented as improving the master recording.")
                .font(.caption2)
        }
        .opacity(model.isOriginalAudio ? 0.5 : 1)
    }
}
#endif
