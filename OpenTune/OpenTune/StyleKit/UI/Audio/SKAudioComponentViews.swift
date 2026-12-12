import SwiftUI

// MARK: - Audio Experience customization
//
// Per spec: StyleKit integrates with AudioExperienceKit rather than building
// a second audio engine. This surface wraps the existing Audio Experience
// settings screen and adds the profile-level audio preferences a style can
// carry (applied through the host's player bridge).

struct SKAudioExperienceCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    private var audio: Binding<SKAudioExperienceStyle> {
        Binding(
            get: { manager.resolved.audioExperience },
            set: { v in manager.editCategory(.audioExperience) { $0.audioExperience = v } }
        )
    }

    var body: some View {
        List {
            Section {
                SKCategorySourceRow(category: .audioExperience)
            } footer: {
                Text("Style-level audio preferences apply through the player — Audio Experience remains the DSP engine.")
            }

            Section("Style Audio Preferences") {
                optionalSlider("Bass", value: audio.bass, range: -12...12, unit: "dB")
                optionalSlider("Treble", value: audio.treble, range: -12...12, unit: "dB")
                optionalSlider("Midrange", value: audio.midrange, range: -12...12, unit: "dB")
                optionalSlider("Pre-Amp", value: audio.preampGain, range: -12...12, unit: "dB")
                optionalSlider("Crossfade", value: audio.crossfadeSeconds, range: 0...12, unit: "s")
                optionalToggle("Loudness Normalization", value: audio.loudnessNormalization)
                optionalToggle("Gapless Playback", value: audio.gapless)
                optionalToggle("Bypass Effects", value: audio.effectsBypassed)
                optionalSlider("Stereo Width", value: audio.stereoWidth, range: 0...2, unit: "×")
                optionalSlider("Balance", value: audio.stereoBalance, range: -1...1, unit: "")
            }

            Section {
                NavigationLink(value: SettingsDestination.audioExperience) {
                    Label("Audio Experience Settings", systemImage: "waveform.and.mic")
                }
            } footer: {
                Text("The full Audio Experience engine (EQ, spatial audio, loudness analysis, optimization) lives here — styles can point at it but never replace it.")
            }
        }
        .navigationTitle("Audio Experience")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Slider for an optional Double preference. Off = leave untouched (nil).
    private func optionalSlider(_ title: String, value: Binding<Double?>, range: ClosedRange<Double>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: Binding(
                get: { value.wrappedValue != nil },
                set: { on in value.wrappedValue = on ? 0 : nil }
            ))
            .tint(AppTheme.accent)
            if value.wrappedValue != nil {
                SKSliderRow(
                    title: "",
                    value: Binding(get: { value.wrappedValue ?? 0 }, set: { value.wrappedValue = $0 }),
                    range: range,
                    format: unit.isEmpty ? "%.1f" : "%.1f \(unit)"
                )
            }
        }
    }

    private func optionalToggle(_ title: String, value: Binding<Bool?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Menu {
                Button("Not Set") { value.wrappedValue = nil }
                Button("On") { value.wrappedValue = true }
                Button("Off") { value.wrappedValue = false }
            } label: {
                Text(value.wrappedValue.map { $0 ? "On" : "Off" } ?? "Not Set")
                    .foregroundStyle(AppTheme.subtle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
    }
}

// MARK: - Components customization

struct SKComponentCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    private var components: Binding<SKComponentStyle> {
        Binding(
            get: { manager.resolved.components },
            set: { v in manager.editCategory(.components) { $0.components = v } }
        )
    }

    private let cardStyles = ["glass", "frosted", "solid", "minimal"]
    private let searchStyles = ["system", "prominent", "minimal"]
    private let indicators = ["accent", "underline", "capsule"]
    private let badgeStyles = ["capsule", "rounded", "minimal"]

    var body: some View {
        SKCategoryScreen(category: .components) {
            Section {
                componentPreview
                    .padding(.vertical, AppSpacing.xs)
            }

            Section("Cards") {
                Picker("Card Style", selection: components.cardStyle) {
                    ForEach(cardStyles, id: \.self) { s in
                        Text(s.capitalized).tag(s)
                    }
                }
                SKSliderRow(title: "Card Corners", value: components.cardCornerRadius, range: 0.2...2)
                SKSliderRow(title: "Artwork Corners", value: components.artworkCornerRadius, range: 0.2...2)
                SKSliderRow(title: "Border Opacity", value: components.borderOpacity, range: 0...0.6)
                Toggle("Separators", isOn: components.separatorVisible)
            }

            Section("Controls") {
                SKSliderRow(title: "Button Corners", value: components.buttonCornerRadius, range: 0.2...2)
                SKSliderRow(title: "Slider Thickness", value: components.sliderThickness, range: 0.5...2)
                Toggle("Button Shadows", isOn: components.buttonShadows)
                ColorPicker("Toggle Tint", selection: Binding(
                    get: { SKColorParser.color(from: components.wrappedValue.toggleTintHex ?? SKColorParser.hexString(from: AppTheme.accent)) },
                    set: { components.wrappedValue.toggleTintHex = SKColorParser.hexString(from: $0) }
                ), supportsOpacity: false)
                if components.wrappedValue.toggleTintHex != nil {
                    Button("Use Accent for Toggles") { components.wrappedValue.toggleTintHex = nil }
                }
                Picker("Search Field", selection: components.searchFieldStyle) {
                    ForEach(searchStyles, id: \.self) { s in
                        Text(s.capitalized).tag(s)
                    }
                }
                Picker("Selection Indicator", selection: components.selectionIndicator) {
                    ForEach(indicators, id: \.self) { s in
                        Text(s.capitalized).tag(s)
                    }
                }
                Picker("Badge Style", selection: components.badgeStyle) {
                    ForEach(badgeStyles, id: \.self) { s in
                        Text(s.capitalized).tag(s)
                    }
                }
            }
            .tint(AppTheme.accent)
        }
    }

    private var componentPreview: some View {
        let style = components.wrappedValue
        return VStack(spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                RoundedRectangle(cornerRadius: 10 * style.artworkCornerRadius, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.7))
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Song Title")
                        .font(.subheadline.weight(.semibold))
                    Text("Artist")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
            }
            .padding(AppSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: 14 * style.cardCornerRadius, style: .continuous)
                    .fill(style.cardStyle == "solid" ? AppTheme.elevatedSurface : AppTheme.secondaryBackground.opacity(style.cardStyle == "minimal" ? 0.4 : 1))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14 * style.cardCornerRadius, style: .continuous)
                            .strokeBorder(AppTheme.separator.opacity(style.borderOpacity))
                    }
            )
            HStack(spacing: AppSpacing.sm) {
                Capsule()
                    .fill(AppTheme.accent)
                    .frame(height: 4 * style.sliderThickness)
                Toggle("", isOn: .constant(true))
                    .labelsHidden()
                    .tint(style.toggleTintHex.map { SKColorParser.color(from: $0) } ?? AppTheme.accent)
            }
            .padding(.horizontal, AppSpacing.xs)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Component style preview")
    }
}
