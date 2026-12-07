import SwiftUI
import AudioExperienceKit

/// One-tap access to the mode, immersive, Original Audio and room settings.
public struct AEQuickControlsPopover: View {
    @Binding private var mode: AEProcessingMode
    @Binding private var isImmersiveEnabled: Bool
    @Binding private var isOriginalAudio: Bool
    @Binding private var acousticsPreset: AEConfiguration.Acoustics.Preset
    @Binding private var adaptiveEnabled: Bool

    public init(
        mode: Binding<AEProcessingMode>,
        isImmersiveEnabled: Binding<Bool>,
        isOriginalAudio: Binding<Bool>,
        acousticsPreset: Binding<AEConfiguration.Acoustics.Preset>,
        adaptiveEnabled: Binding<Bool>
    ) {
        self._mode = mode
        self._isImmersiveEnabled = isImmersiveEnabled
        self._isOriginalAudio = isOriginalAudio
        self._acousticsPreset = acousticsPreset
        self._adaptiveEnabled = adaptiveEnabled
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Audio Experience")
                .font(.headline)

            Picker("Mode", selection: $mode) {
                ForEach(AEProcessingMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Toggle("Original Audio", isOn: $isOriginalAudio)
            Toggle("Immersive", isOn: $isImmersiveEnabled)
            Toggle("Adaptive", isOn: $adaptiveEnabled)

            Picker("Room", selection: $acousticsPreset) {
                ForEach(AEConfiguration.Acoustics.Preset.allCases, id: \.self) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }

            if isOriginalAudio {
                Text("Original Audio bypasses EQ, spatialization, acoustics and dynamics.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(minWidth: 260)
    }
}
