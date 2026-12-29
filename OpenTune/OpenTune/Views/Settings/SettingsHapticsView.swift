import SwiftUI

/// Settings → Music Haptics. The layout follows the reference hierarchy:
/// master toggle and explanation, Play Sample, Customize, Intensity.
struct HapticsSettingsView: View {
    @EnvironmentObject private var haptics: MusicHapticsManager

    var body: some View {
        HapticsSettingsSection(haptics: haptics)
            .navigationTitle("Music Haptics")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                // Leaving the page restores the pre-sample queue and playback.
                if haptics.sampleState != .idle { haptics.stopSample() }
            }
    }
}
