import OpenTuneCore
import SwiftUI

struct LyricsCustomizationView: View {
    @ObservedObject private var store = LyricCustomizationStore.shared
    @State private var showAdjust = false

    var body: some View {
        Form {
            Section {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.85))
                    LyricsCustomizationPreview()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 18)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Text("Preview")
            } footer: {
                Text("Check preview to see how the lyrics will look with your current settings.")
            }

            Section {
                Picker("Style", selection: Binding(
                    get: { store.value.preset },
                    set: { store.apply($0) }
                )) {
                    ForEach(LyricStylePreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Alignment", selection: Binding(
                    get: { store.value.alignment },
                    set: { newAlignment in store.update { $0.alignment = newAlignment } }
                )) {
                    ForEach(LyricTextAlignment.allCases) { alignment in
                        Text(alignment.displayName).tag(alignment)
                    }
                }
            } header: {
                Text("Style")
            }

            Section {
                Button {
                    showAdjust = true
                } label: {
                    Label("Adjust", systemImage: "slider.horizontal.3")
                }
                .accessibilityIdentifier("lyrics-adjust")

                Button(role: .destructive) {
                    store.reset()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                }
                .accessibilityIdentifier("lyrics-reset")
            } footer: {
                Text("Reset restores the Default style.")
            }
        }
        .navigationTitle("Customization")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAdjust) {
            LyricsAdjustSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }
}

private struct LyricsAdjustSheet: View {
    @ObservedObject private var store = LyricCustomizationStore.shared

    private func slider(
        _ title: String,
        keyPath: WritableKeyPath<LyricCustomization, Double>,
        range: ClosedRange<Double>,
        caption: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            } else {
                Text(title)
            }
            Slider(
                value: Binding(
                    get: { store.value[keyPath: keyPath] },
                    set: { newValue in store.update { $0[keyPath: keyPath] = newValue } }
                ),
                in: range
            )
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    slider("Text Size", keyPath: \.textSize, range: 0.7...1.5)
                    slider("Glow", keyPath: \.glow, range: 0...1)
                    slider("Letter Wave", keyPath: \.letterWave, range: 0...1,
                           caption: "Held words lift letter by letter")
                    slider("Blur", keyPath: \.blur, range: 0...1,
                           caption: "Lines further from the one sung")
                    slider("Smoothness", keyPath: \.smoothness, range: 0...1,
                           caption: "How slowly the lines glide")
                }

                Section("Fine Tuning") {
                    slider("Glow Spread", keyPath: \.glowSpread, range: 0...30)
                    slider("Fill Softness", keyPath: \.fillSoftness, range: 0...1,
                           caption: "The edge of the color moving through a word")
                    slider("Word Lift", keyPath: \.wordLift, range: 0...14,
                           caption: "How far a sung word floats up")
                    slider("Unsung Brightness", keyPath: \.unsungBrightness, range: 0...0.9)
                    slider("Other Line Sizes", keyPath: \.otherLineSizes, range: 0.8...1.05)
                    slider("Fade with Distance", keyPath: \.fadeWithDistance, range: 0...1.2)
                    slider("Cascade", keyPath: \.cascade, range: 0...1,
                           caption: "Lines below arrive a beat later")
                    slider("Line Spacing", keyPath: \.lineSpacing, range: 0.6...1.6)
                }

                Section("Background Effects") {
                    slider("Size", keyPath: \.backgroundSize, range: 0.2...1.6)
                    slider("Brightness", keyPath: \.backgroundBrightness, range: 0...1.4)
                }

                Section {
                    Button(role: .destructive) {
                        store.reset()
                    } label: {
                        Label("Reset", systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .navigationTitle("Adjust")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
