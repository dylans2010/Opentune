import SwiftUI
import WatchFaceKitCore

/// Stage C: colors, artwork adjustments, typography and clock options. Options
/// the template does not support are hidden; unavailable native customization
/// is never offered.
struct WFKColorEditorView: View {
    @ObservedObject var engine: WFKCreationEngine
    @ObservedObject private var manager = WFKManager.shared

    private var template: WFKFaceTemplate { engine.template }
    private var palette: WFKColorPalette { engine.draft.style.palette }

    var body: some View {
        Form {
            colorsSection
            if template.artworkCapabilities.supportsArtwork {
                artworkSection
            }
            if template.supports(option: .typographyPresets) || template.supports(option: .clockStyles) || template.supports(option: .clockPositioning) {
                clockSection
            }
            if template.supports(option: .complicationVisibility) {
                Section("Complications") {
                    Toggle(
                        "Show Complications",
                        isOn: Binding(
                            get: { engine.draft.style.showsComplications },
                            set: { value in engine.updateStyle { $0.showsComplications = value } }
                        )
                    )
                }
            }
            Section {
                Text(template.nativeCapability.isValidated
                     ? "These options change the Listenify in-app design and Watch Face Mode. A native Apple Watch face keeps its own system customization; Listenify never rewrites .watchface contents."
                     : "These options apply to the Listenify in-app design and Watch Face Mode. This preset has no validated .watchface template, so it is not offered as a native Apple Watch face.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Colors

    @ViewBuilder
    private var colorsSection: some View {
        Section {
            if template.supports(option: .primaryColor) {
                ColorPicker("Primary", selection: colorBinding(\.primary), supportsOpacity: false)
            }
            if template.supports(option: .secondaryColor) {
                ColorPicker("Secondary", selection: colorBinding(\.secondary), supportsOpacity: false)
            }
            if template.supports(option: .accentColor) {
                ColorPicker("Accent", selection: colorBinding(\.accent), supportsOpacity: false)
            }
            if template.supports(option: .backgroundColor) {
                ColorPicker("Background", selection: colorBinding(\.background, isBackground: true), supportsOpacity: false)
            }
            contrastRow(title: "Text contrast", value: palette.textContrastRatio, minimum: WFKValidationEngine.minimumTextContrast)
            contrastRow(title: "Accent contrast", value: palette.primaryContrastRatio, minimum: WFKValidationEngine.minimumAccentContrast)
            Button {
                let engine = self.engine
                Task { await engine.regeneratePaletteFromArtwork() }
            } label: {
                Label("Extract Colors from Artwork", systemImage: "eyedropper.halffull")
            }
            .disabled(engine.draft.style.artwork.reference?.localFileName == nil)
            Button("Reset to Template Colors") {
                engine.updateStyle { $0.palette = template.preview.style.palette.ensuringContrast() }
            }
        } header: {
            Text("Colors")
        } footer: {
            Text("Text and accent colors are adjusted automatically to stay readable on the background.")
        }

        Section {
            Toggle(
                "Automatic Artwork Color Extraction",
                isOn: Binding(
                    get: { manager.configuration.preferences.automaticArtworkColorExtraction },
                    set: { newValue in
                        Task { await manager.updateConfiguration { $0.preferences.automaticArtworkColorExtraction = newValue } }
                    }
                )
            )
        }
    }

    private func contrastRow(title: String, value: Double, minimum: Double) -> some View {
        let passes = value + 0.0001 >= minimum
        return HStack {
            Text(title)
            Spacer()
            Text(String(format: "%.1f:1", value))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Image(systemName: passes ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(passes ? .green : .orange)
                .accessibilityLabel(passes ? "Readable" : "Low contrast")
        }
    }

    private func colorBinding(_ keyPath: WritableKeyPath<WFKColorPalette, WFKColorComponents>, isBackground: Bool = false) -> Binding<Color> {
        Binding(
            get: { engine.draft.style.palette[keyPath: keyPath].color },
            set: { newValue in
                var updated = engine.draft.style.palette
                updated[keyPath: keyPath] = WFKColorComponents(color: newValue)
                updated.isAutomatic = false
                if isBackground {
                    updated.text = WFKColorPalette.readableText(on: updated.background)
                }
                updated = updated.ensuringContrast()
                engine.updateStyle { $0.palette = updated }
            }
        )
    }

    // MARK: Artwork

    @ViewBuilder
    private var artworkSection: some View {
        Section {
            if template.supports(option: .artworkCropping) {
                let crop = engine.draft.style.artwork.crop
                Picker(
                    "Crop",
                    selection: Binding(
                        get: {
                            if crop.isFull { return 0 }
                            if abs(crop.width - 0.8) < 0.02 && abs(crop.x - 0.1) < 0.03 && abs(crop.y - 0.1) < 0.03 { return 1 }
                            return 2
                        },
                        set: { value in
                            engine.updateStyle { style in
                                switch value {
                                case 0: style.artwork.crop = .full
                                case 1: style.artwork.crop = WFKArtworkCrop(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
                                default: style.artwork.crop = WFKArtworkCrop(x: 0.15, y: 0.15, width: 0.7, height: 0.7)
                                }
                            }
                        }
                    )
                ) {
                    Text("Full Image").tag(0)
                    Text("Square Center").tag(1)
                    Text("Close Crop").tag(2)
                }
                .pickerStyle(.segmented)
            }
            if template.supports(option: .artworkPosition) {
                sliderRow(
                    title: "Horizontal Position",
                    value: Binding(
                        get: { engine.draft.style.artwork.position.x },
                        set: { value in engine.updateStyle { $0.artwork.position.x = value } }
                    ),
                    range: 0...1
                )
                sliderRow(
                    title: "Vertical Position",
                    value: Binding(
                        get: { engine.draft.style.artwork.position.y },
                        set: { value in engine.updateStyle { $0.artwork.position.y = value } }
                    ),
                    range: 0...1
                )
            }
            if template.supports(option: .imageBrightness) {
                sliderRow(
                    title: "Brightness",
                    value: Binding(
                        get: { engine.draft.style.artwork.brightness },
                        set: { value in engine.updateStyle { $0.artwork.brightness = value } }
                    ),
                    range: WFKValidationEngine.brightnessRange,
                    reset: { engine.updateStyle { $0.artwork.brightness = 0 } }
                )
            }
            if template.supports(option: .imageContrast) {
                sliderRow(
                    title: "Contrast",
                    value: Binding(
                        get: { engine.draft.style.artwork.contrast },
                        set: { value in engine.updateStyle { $0.artwork.contrast = value } }
                    ),
                    range: WFKValidationEngine.contrastRange,
                    reset: { engine.updateStyle { $0.artwork.contrast = 1 } }
                )
            }
            if template.supports(option: .blurIntensity) {
                sliderRow(
                    title: "Blur",
                    value: Binding(
                        get: { engine.draft.style.artwork.blur },
                        set: { value in engine.updateStyle { $0.artwork.blur = value } }
                    ),
                    range: WFKValidationEngine.blurRange,
                    reset: { engine.updateStyle { $0.artwork.blur = 0 } }
                )
            }
        } header: {
            Text("Artwork")
        } footer: {
            Text("Crop and adjustments are baked into the watch-size image when you leave this tab. Moving the artwork updates the in-app preview immediately.")
        }

        if template.supports(option: .gradientAppearance) || template.supports(option: .backgroundOverlays) || template.supports(option: .dynamicArtwork) {
            Section("Background") {
                if template.supports(option: .gradientAppearance) {
                    Picker(
                        "Gradient",
                        selection: Binding(
                            get: { engine.draft.style.artwork.gradient },
                            set: { value in engine.updateStyle { $0.artwork.gradient = value } }
                        )
                    ) {
                        ForEach(WFKArtworkGradientStyle.allCases, id: \.self) { style in
                            Text(style.title).tag(style)
                        }
                    }
                }
                if template.supports(option: .backgroundOverlays) {
                    Picker(
                        "Overlay",
                        selection: Binding(
                            get: { engine.draft.style.artwork.overlay },
                            set: { value in engine.updateStyle { $0.artwork.overlay = value } }
                        )
                    ) {
                        ForEach(WFKBackgroundOverlay.allCases, id: \.self) { overlay in
                            Text(overlay.title).tag(overlay)
                        }
                    }
                }
                if template.supports(option: .dynamicArtwork), template.artworkCapabilities.supportsDynamicArtwork {
                    Toggle(
                        "Music-Reactive Artwork",
                        isOn: Binding(
                            get: { engine.draft.style.artwork.dynamicArtwork },
                            set: { value in engine.updateStyle { $0.artwork.dynamicArtwork = value } }
                        )
                    )
                    Text("Updates in Listenify's Watch Face Mode and preview when the song, album artwork, colors or playback state change. Native Apple Watch faces do not follow the current song automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, reset: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let reset {
                    Button("Reset", action: reset)
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
            }
            Slider(value: value, in: range)
                .accessibilityLabel(title)
        }
    }

    // MARK: Clock & typography

    @ViewBuilder
    private var clockSection: some View {
        Section("Clock & Type") {
            Toggle(
                "Show Clock",
                isOn: Binding(
                    get: { engine.draft.style.showsClock },
                    set: { value in engine.updateStyle { $0.showsClock = value } }
                )
            )
            if template.supports(option: .clockStyles) {
                Picker(
                    "Clock Style",
                    selection: Binding(
                        get: { engine.draft.style.clockStyle },
                        set: { value in engine.updateStyle { $0.clockStyle = value } }
                    )
                ) {
                    ForEach(WFKClockStyle.allCases, id: \.self) { style in
                        Text(style.title).tag(style)
                    }
                }
            }
            if template.supports(option: .clockPositioning) {
                Picker(
                    "Clock Position",
                    selection: Binding(
                        get: { engine.draft.style.clockPosition },
                        set: { value in engine.updateStyle { $0.clockPosition = value } }
                    )
                ) {
                    ForEach(WFKClockPosition.allCases, id: \.self) { position in
                        Text(position.title).tag(position)
                    }
                }
            }
            if template.supports(option: .typographyPresets) {
                Picker(
                    "Typography",
                    selection: Binding(
                        get: { engine.draft.style.typography },
                        set: { value in engine.updateStyle { $0.typography = value } }
                    )
                ) {
                    ForEach(WFKTypographyPreset.allCases, id: \.self) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
            }
        }
    }
}
