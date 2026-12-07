import SwiftUI
import AudioExperienceKit

struct AudioExperienceImmersiveSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel
    @State private var showsCalibration = false

    var body: some View {
        Section {
            Toggle("Immersive Listening", isOn: $model.configuration.immersive.isEnabled)
            Toggle("Stereo Immersive Rendering", isOn: $model.configuration.immersive.stereoImmersive)
            Toggle("Head Tracking", isOn: $model.configuration.immersive.headTracking)

            Button {
                model.onRecenterHeadTracking?()
            } label: {
                Label("Recenter Orientation", systemImage: "location.north.line")
            }
            .disabled(model.onRecenterHeadTracking == nil || !model.configuration.immersive.headTracking)

            if !model.headTrackingAvailable {
                Text("Head tracking is unavailable on this route or device.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            LabeledSlider(
                title: "Soundstage Width",
                value: $model.configuration.immersive.soundstageWidth,
                range: 0...2
            )
            LabeledSlider(
                title: "Spatial Intensity",
                value: $model.configuration.immersive.spatialIntensity,
                range: 0...1
            )
            LabeledSlider(
                title: "Height Intensity",
                value: $model.configuration.immersive.heightIntensity,
                range: 0...1
            )
            LabeledSlider(
                title: "Distance Perception",
                value: $model.configuration.immersive.distanceScale,
                range: 0.5...2
            )
            LabeledSlider(
                title: "Vocal Anchoring",
                value: $model.configuration.immersive.vocalAnchor,
                range: 0...1
            )
            LabeledSlider(
                title: "Bass Anchoring",
                value: $model.configuration.immersive.bassAnchor,
                range: 0...1
            )

            Stepper(
                "Ambisonic Order: \(model.configuration.immersive.hoaOrder)",
                value: $model.configuration.immersive.hoaOrder,
                in: 1...3
            )

            TextField(
                "HRTF / SOFA profile",
                text: Binding(
                    get: { model.configuration.immersive.hrtfProfileID ?? "" },
                    set: { model.configuration.immersive.hrtfProfileID = $0.isEmpty ? nil : $0 }
                )
            )

            Button {
                showsCalibration = true
            } label: {
                Label("Perceptual Calibration", systemImage: "ear.and.waveform")
            }
        } header: {
            Text("Immersive")
        } footer: {
            Text(
                "Stereo material is rendered immersively from a direct/ambient decomposition. It is never presented "
                    + "as native studio objects. Head tracking requires supported headphones."
            )
        }
        .opacity(model.isOriginalAudio ? 0.45 : 1)
        .sheet(isPresented: $showsCalibration) {
            NavigationStack {
                HeadphoneCalibrationWizardView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showsCalibration = false }
                        }
                    }
            }
        }
    }
}

/// A labelled slider with a stable, readable value.
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.2f", value))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
        }
        .accessibilityElement(children: .combine)
    }
}
