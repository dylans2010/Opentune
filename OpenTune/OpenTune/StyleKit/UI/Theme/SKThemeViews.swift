import SwiftUI

// MARK: - App Themes customization

struct SKThemeCustomizationView: View {
    private var manager: SKStyleManager { .shared }
    @Environment(\.colorScheme) private var colorScheme

    private var theme: Binding<SKThemeStyle> {
        Binding(
            get: { manager.resolved.theme },
            set: { v in manager.editCategory(.theme) { $0.theme = v } }
        )
    }

    private var activeTokens: Binding<SKThemeTokens> {
        Binding(
            get: { manager.resolved.theme.tokens(for: colorScheme == .dark ? .dark : .light) },
            set: { value in
                if colorScheme == .dark {
                    theme.wrappedValue.darkTokens = value
                } else {
                    theme.wrappedValue.tokens = value
                }
            }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .theme) {
            Section("Preset") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.sm) {
                        ForEach(SKThemePreset.allCases) { preset in
                            presetChip(preset)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

                Picker("Appearance", selection: theme.darkMode) {
                    Text("System").tag(AppearanceStore.ThemeMode.system)
                    Text("Light").tag(AppearanceStore.ThemeMode.light)
                    Text("Dark").tag(AppearanceStore.ThemeMode.dark)
                }
                Toggle("Auto-Switch With System", isOn: theme.autoSwitch)
                    .tint(AppTheme.accent)
            }

            Section("Accent") {
                Toggle("Match Current Artwork", isOn: Binding(
                    get: { activeTokens.wrappedValue.artworkDerived },
                    set: { activeTokens.wrappedValue.artworkDerived = $0 }
                ))
                .tint(AppTheme.accent)

                if !activeTokens.wrappedValue.artworkDerived {
                    accentPresetGrid
                    ColorPicker("Custom Accent", selection: Binding(
                        get: { SKColorParser.color(from: activeTokens.wrappedValue.accentHex ?? "#FF5A65") },
                        set: { activeTokens.wrappedValue.accentHex = SKColorParser.hexString(from: $0) }
                    ), supportsOpacity: false)
                    if activeTokens.wrappedValue.accentHex != nil {
                        Button("Clear Custom Accent") {
                            activeTokens.wrappedValue.accentHex = nil
                        }
                    }
                }
            }

            Section("Colors (\(colorScheme == .dark ? "Dark" : "Light") Mode)") {
                tokenColorRow("Background", keyPath: \.backgroundHex, fallback: "#000000")
                tokenColorRow("Cards & Surfaces", keyPath: \.surfaceHex, fallback: "#1C1C1E")
                tokenColorRow("Primary Text", keyPath: \.primaryTextHex, fallback: "#FFFFFF")
                tokenColorRow("Secondary Text", keyPath: \.secondaryTextHex, fallback: "#8E8E93")
                tokenColorRow("Secondary Accent", keyPath: \.secondaryAccentHex, fallback: "#4EF3FF")
            }

            Section("Surfaces") {
                SKSliderRow(title: "Corner Radius", value: activeTokens.cornerRadiusScale, range: 0.5...1.5)
                SKSliderRow(title: "Material Intensity", value: activeTokens.materialIntensity, range: 0...2)
                SKSliderRow(title: "Transparency", value: activeTokens.transparency, range: 0...1)
                SKSliderRow(title: "Shadow Intensity", value: activeTokens.shadowIntensity, range: 0...2)
                Toggle("Gradient Background", isOn: activeTokens.gradientBackground)
                    .tint(AppTheme.accent)
                if activeTokens.wrappedValue.gradientBackground {
                    ColorPicker("Gradient Start", selection: Binding(
                        get: { SKColorParser.color(from: activeTokens.wrappedValue.gradientStartHex) },
                        set: { activeTokens.wrappedValue.gradientStartHex = SKColorParser.hexString(from: $0) }
                    ), supportsOpacity: false)
                    ColorPicker("Gradient End", selection: Binding(
                        get: { SKColorParser.color(from: activeTokens.wrappedValue.gradientEndHex) },
                        set: { activeTokens.wrappedValue.gradientEndHex = SKColorParser.hexString(from: $0) }
                    ), supportsOpacity: false)
                }
            }
        }
    }

    private func presetChip(_ preset: SKThemePreset) -> some View {
        let active = manager.resolved.theme.preset == preset
        return Button {
            SKHapticsEngine.shared.perform(.styleSelection)
            theme.wrappedValue.preset = preset
        } label: {
            Text(preset.displayName)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule().fill(active ? AppTheme.accent : AppTheme.secondaryBackground)
                )
                .foregroundStyle(active ? AppTheme.textAccent : AppTheme.primaryText)
        }
        .buttonStyle(.plain)
    }

    private var accentPresetGrid: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
                ForEach(AppTheme.AccentPreset.allCases) { preset in
                    let active = activeTokens.wrappedValue.accentPreset == preset.rawValue
                        || (activeTokens.wrappedValue.accentPreset == nil && AccentStore.shared.preset == preset && activeTokens.wrappedValue.accentHex == nil)
                    Button {
                        activeTokens.wrappedValue.accentPreset = preset.rawValue
                        activeTokens.wrappedValue.accentHex = nil
                        activeTokens.wrappedValue.artworkDerived = false
                    } label: {
                        Circle()
                            .fill(preset.color)
                            .frame(width: 30, height: 30)
                            .overlay {
                                if active {
                                    Image(systemName: "checkmark")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(preset.displayName)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func tokenColorRow(_ title: String, keyPath: WritableKeyPath<SKThemeTokens, String?>, fallback: String) -> some View {
        HStack {
            ColorPicker(title, selection: Binding(
                get: { SKColorParser.color(from: activeTokens.wrappedValue[keyPath: keyPath] ?? fallback) },
                set: { activeTokens.wrappedValue[keyPath: keyPath] = SKColorParser.hexString(from: $0) }
            ), supportsOpacity: false)
            if activeTokens.wrappedValue[keyPath: keyPath] != nil {
                Button {
                    activeTokens.wrappedValue[keyPath: keyPath] = nil
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset \(title)")
            }
        }
    }
}

// MARK: - Artwork customization

struct SKArtworkCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    private var artwork: Binding<SKArtworkStyle> {
        Binding(
            get: { manager.resolved.artwork },
            set: { v in manager.editCategory(.artwork) { $0.artwork = v } }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .artwork) {
            Section("Presentation") {
                Picker("Backdrop", selection: artwork.presentation) {
                    ForEach(SKArtworkPresentation.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                Picker("Track Change Transition", selection: artwork.transition) {
                    ForEach(SKArtworkTransitionStyle.allCases) { t in
                        Text(t.displayName).tag(t)
                    }
                }
            }

            Section("Color & Light") {
                SKSliderRow(title: "Saturation", value: artwork.saturation, range: 0...2)
                SKSliderRow(title: "Brightness", value: artwork.brightness, range: -0.5...0.5)
                SKSliderRow(title: "Contrast", value: artwork.contrast, range: 0.5...1.8)
                SKSliderRow(title: "Vibrance", value: artwork.vibrance, range: -1...1)
                SKSliderRow(title: "Backdrop Blur", value: artwork.blurRadius, range: 0...80, format: "%.0f pt")
                SKSliderRow(title: "Backdrop Dimming", value: artwork.backgroundDimming, range: 0...1)
                Toggle("Adaptive Contrast", isOn: artwork.adaptiveContrast)
                    .tint(AppTheme.accent)
            }

            Section("Backdrop Gradient") {
                Toggle("Custom Gradient Overlay", isOn: artwork.gradientOverlay)
                    .tint(AppTheme.accent)
                if artwork.wrappedValue.gradientOverlay {
                    ColorPicker("Top", selection: Binding(
                        get: { SKColorParser.color(from: artwork.wrappedValue.gradientTopHex) },
                        set: { artwork.wrappedValue.gradientTopHex = SKColorParser.hexString(from: $0) }
                    ), supportsOpacity: false)
                    ColorPicker("Bottom", selection: Binding(
                        get: { SKColorParser.color(from: artwork.wrappedValue.gradientBottomHex) },
                        set: { artwork.wrappedValue.gradientBottomHex = SKColorParser.hexString(from: $0) }
                    ), supportsOpacity: false)
                }
                ColorPicker("Custom Backdrop", selection: Binding(
                    get: { SKColorParser.color(from: artwork.wrappedValue.customBackgroundHex ?? "#000000") },
                    set: { artwork.wrappedValue.customBackgroundHex = SKColorParser.hexString(from: $0) }
                ), supportsOpacity: false)
                if artwork.wrappedValue.customBackgroundHex != nil {
                    Button("Use Artwork Colors Again") {
                        artwork.wrappedValue.customBackgroundHex = nil
                        artwork.wrappedValue.customBackgroundHex2 = nil
                    }
                }
            }

            Section("Effects") {
                SKEffectParamsEditor(title: "Vignette", params: artwork.vignette)
                SKEffectParamsEditor(title: "Film Grain", params: artwork.grain)
                SKEffectParamsEditor(title: "Parallax", params: artwork.parallax)
                SKEffectParamsEditor(title: "Motion Effects", params: artwork.motionEffects)
                Toggle("Reflections", isOn: artwork.reflections)
                Toggle("Dynamic Shadows", isOn: artwork.dynamicShadows)
            }
            .tint(AppTheme.accent)

            Section {
                SKBorderSpecEditor(spec: artwork.border)
            }
        }
    }
}
