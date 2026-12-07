#if canImport(SwiftUI)
import SwiftUI
import AEFoundation

struct AudioExperienceQualitySection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            Toggle("Prefer Original Audio", isOn: $model.configuration.quality.preferOriginalAudio)
            Toggle("High-Resolution Preference", isOn: $model.configuration.quality.highResolutionPreferred)
                .disabled(!model.isProcessingEnabled)

            if model.platform.supportsHardwareRateMatch {
                Toggle("Match Hardware Sample Rate", isOn: $model.configuration.quality.hardwareRateMatch)
                Toggle("Exclusive DAC Access (Hog Mode)", isOn: $model.configuration.quality.hogMode)
                AEControlCaption(text: "Exclusive access is released on pause, sleep, unplug and termination.")
            } else {
                AEUnavailableRow(
                    title: "Sample-Rate Matching",
                    symbol: "waveform",
                    reason: "Hardware rate switching requires macOS Core Audio."
                )
                AEUnavailableRow(
                    title: "Exclusive DAC Access",
                    symbol: "lock",
                    reason: "Hog Mode is a macOS Core Audio feature."
                )
            }

            Picker("Native Container Policy", selection: $model.configuration.quality.containerPolicy) {
                ForEach(AEConfiguration.Quality.ContainerPolicy.allCases, id: \.self) { policy in
                    Text(policy.displayName).tag(policy)
                }
            }
            AEControlCaption(text: "Lossy downloads are never expanded into large lossless containers automatically.")

            Picker("Lossless Profile", selection: $model.configuration.quality.codecProfile) {
                ForEach(AEConfiguration.Quality.CodecProfile.allCases, id: \.self) { profile in
                    Text(profile.displayName).tag(profile)
                }
            }

            Picker("Internal Precision", selection: $model.configuration.quality.precision) {
                ForEach(AEDSPConfiguration.Precision.allCases, id: \.self) { precision in
                    Text(precision.displayName).tag(precision)
                }
            }

            Picker("Dithering", selection: $model.configuration.quality.dither) {
                ForEach(AEDSPConfiguration.DitherMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("Loudness Normalization", selection: $model.configuration.quality.loudnessMode) {
                ForEach(AEDSPConfiguration.LoudnessMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            if model.configuration.quality.loudnessMode != .off {
                VStack(alignment: .leading) {
                    Text(String(format: "Target: %.0f LUFS", model.configuration.quality.targetLUFS))
                    Slider(value: $model.configuration.quality.targetLUFS, in: -24...(-9), step: 1)
                }
                AEControlCaption(text: "Loudness normalization applies linear gain only; it never compresses dynamics.")
            }
        } header: {
            Text("Audio Quality")
        }
        .opacity(model.isOriginalAudio ? 0.5 : 1)
    }
}
#endif
