import SwiftUI

// MARK: - Lyrics Customization (destination)

struct SKLyricsCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    private var lyrics: Binding<SKLyricsStyle> {
        Binding(
            get: { manager.resolved.lyrics },
            set: { v in manager.editCategory(.lyrics) { $0.lyrics = v } }
        )
    }

    /// `Binding.animation(_:)` shadows the style's `animation` member, so the
    /// sub-binding is written out explicitly.
    private var lyricAnimation: Binding<SKLyricsAnimation> {
        Binding(
            get: { lyrics.wrappedValue.animation },
            set: { lyrics.wrappedValue.animation = $0 }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .lyrics) {
            Section {
                SKLyricsPreviewCard(
                    style: manager.resolved.lyrics,
                    artworkColor: manager.artworkColor
                )
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

                NavigationLink(value: SKDestination.lyricsGallery) {
                    Label("Style Gallery", systemImage: "square.grid.2x2")
                }
            }

            typographySection
            colorsSection
            layoutSection
            animationSection
            effectsSection
            translationSection
            censorshipSection
        }
    }

    private var typographySection: some View {
        Section("Typography") {
            SKTextStyleEditor(title: "Primary Text", style: lyrics.typography.primary)
            SKTextStyleEditor(title: "Background Vocals", style: lyrics.typography.backgroundVocal)
            Picker("Alignment", selection: lyrics.typography.alignment) {
                ForEach(SKHorizontalAlignment.allCases) { a in
                    Text(a.displayName).tag(a)
                }
            }
            SKSliderRow(title: "Active Size", value: lyrics.typography.activeSizeScale, range: 0.7...1.6)
            SKSliderRow(title: "Other Lines Size", value: lyrics.typography.inactiveSizeScale, range: 0.5...1.2)
            SKSliderRow(title: "Line Spacing", value: lyrics.typography.paragraphSpacing, range: 0.5...2.0)
        }
    }

    private var colorsSection: some View {
        Section("Colors") {
            SKColorSpecEditor(title: "Sung Line", spec: lyrics.colors.active)
            SKColorSpecEditor(title: "Unsung Lines", spec: lyrics.colors.inactive)
            SKColorSpecEditor(title: "Highlight", spec: lyrics.colors.highlightBackground)
            Toggle("Dynamic Contrast", isOn: lyrics.colors.dynamicContrast)
                .tint(AppTheme.accent)
            Toggle("Match Artwork Colors", isOn: Binding(
                get: { lyrics.wrappedValue.colors.active.kind == .artworkAdaptive },
                set: { newValue in
                    var s = lyrics.wrappedValue
                    s.colors.active.kind = newValue ? .artworkAdaptive : .solid
                    lyrics.wrappedValue = s
                }
            ))
            .tint(AppTheme.accent)
            SKShadowSpecEditor(spec: lyrics.colors.textShadow)
        }
    }

    private var layoutSection: some View {
        Section("Layout") {
            Picker("Presentation", selection: lyrics.layout.presentation) {
                ForEach(SKLyricsPresentation.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }
            Picker("Position", selection: lyrics.layout.verticalPosition) {
                ForEach(SKLyricVerticalPosition.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }
            Picker("Auto-Scroll", selection: lyrics.layout.autoScroll) {
                ForEach(SKLyricAutoScroll.allCases) { s in
                    Text(s.displayName).tag(s)
                }
            }
            SKSliderRow(title: "Focus Position", value: lyrics.layout.focusPosition, range: 0...1)
            SKSliderRow(title: "Horizontal Padding", value: lyrics.layout.horizontalPadding, range: 0.5...2)
            SKSliderRow(title: "Inactive Blur", value: lyrics.layout.inactiveBlur, range: 0...1)
            Toggle("Edge Fading", isOn: lyrics.layout.edgeFading)
                .tint(AppTheme.accent)
            Toggle("Alternating Alignment", isOn: lyrics.layout.alternatingAlignment)
                .tint(AppTheme.accent)
            Toggle("Duet Layout", isOn: lyrics.layout.duetLayout)
                .tint(AppTheme.accent)
        }
    }

    private var animationSection: some View {
        Section("Animation") {
            Picker("Style", selection: lyricAnimation.style) {
                ForEach(SKLyricAnimationStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            if lyrics.wrappedValue.animation.style.needsWordTiming {
                Label("Falls back to line reveal when a song has no word timing.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            SKSliderRow(title: "Speed", value: lyricAnimation.speed, range: 0.25...3)
            SKSliderRow(title: "Duration", value: lyricAnimation.duration, range: 0.05...1.5, format: "%.2f s")
            SKSliderRow(title: "Intensity", value: lyricAnimation.intensity, range: 0...1)
            SKSliderRow(title: "Spring Damping", value: lyricAnimation.damping, range: 0.3...1)
            SKSliderRow(title: "Entrance Delay", value: lyricAnimation.delay, range: 0...0.8, format: "%.2f s")
            SKSliderRow(title: "Movement", value: lyricAnimation.movementDistance, range: 0...40, format: "%.0f pt")
            Picker("Easing", selection: lyricAnimation.easing) {
                ForEach(SKAnimationEasing.allCases) { e in
                    Text(e.displayName).tag(e)
                }
            }
            Toggle("Animate Background Vocals", isOn: lyricAnimation.animateBackgroundVocals)
                .tint(AppTheme.accent)
        }
    }

    private var effectsSection: some View {
        Section("Effects") {
            SKEffectParamsEditor(title: "Neon Glow", params: lyrics.effects.neonGlow)
            SKEffectParamsEditor(title: "Bloom", params: lyrics.effects.bloom)
            SKEffectParamsEditor(title: "Highlight Capsule", params: lyrics.effects.highlightCapsule)
            SKEffectParamsEditor(title: "Glass Background", params: lyrics.effects.glassBackground)
            SKEffectParamsEditor(title: "Animated Gradient", params: lyrics.effects.animatedGradient)
            SKEffectParamsEditor(title: "Spotlight", params: lyrics.effects.spotlight)
            SKEffectParamsEditor(title: "Particles", params: lyrics.effects.particles)
            SKEffectParamsEditor(title: "Chromatic Aberration", params: lyrics.effects.chromaticAberration)
        }
    }

    private var translationSection: some View {
        Section("Translation & Romanization") {
            Picker("Show", selection: lyrics.translation.presentation) {
                ForEach(SKTranslationPresentation.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }
            SKSliderRow(title: "Translation Opacity", value: lyrics.translation.opacity, range: 0.2...1)
            SKTextStyleEditor(title: "Translation Font", style: lyrics.translation.font, showsCapitalization: false)
            Picker("Placement", selection: lyrics.layout.translationPlacement) {
                ForEach(SKAuxiliaryPlacement.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }
        }
    }

    private var censorshipSection: some View {
        Section("Censorship") {
            Picker("Masked Words Look", selection: lyrics.censorship.appearance) {
                ForEach(SKCensorshipAppearance.allCases) { a in
                    Text(a.displayName).tag(a)
                }
            }
            if lyrics.wrappedValue.censorship.appearance == .custom {
                TextField("Custom Marker", text: lyrics.censorship.customMarker)
            }
            Toggle("Animated Masking", isOn: lyrics.censorship.animated)
                .tint(AppTheme.accent)
        }
    }
}

// MARK: - Lyrics style gallery

struct SKLyricsStyleGalleryView: View {
    private var manager: SKStyleManager { .shared }
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: AppSpacing.md),
        GridItem(.flexible(), spacing: AppSpacing.md),
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: AppSpacing.md) {
                ForEach(SKLyricsPresets.all) { preset in
                    Button {
                        apply(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: AppSpacing.xs) {
                            SKLyricsPreviewCard(style: preset.style)
                                .frame(height: 120)
                                .clipShape(RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
                            Text(preset.displayName)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                            if manager.resolved.lyrics.presetID == preset.id {
                                Label("Active", systemImage: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("stylekit-lyric-preset-\(preset.id)")
                }
            }
            .padding(AppSpacing.md)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Lyrics Styles")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func apply(_ preset: SKLyricPreset) {
        SKHapticsEngine.shared.perform(.styleSelection)
        manager.editCategory(.lyrics) { profile in
            profile.lyrics = preset.style
        }
        dismiss()
    }
}

// MARK: - Lyrics style editor (per-profile, reachable from My Styles)

struct SKLyricsStyleEditorView: View {
    let profileID: String
    private var manager: SKStyleManager { .shared }

    var body: some View {
        Group {
            if let profile = manager.profile(id: profileID) {
                List {
                    Section {
                        SKLyricsPreviewCard(style: profile.lyrics, artworkColor: manager.artworkColor)
                            .frame(height: 160)
                            .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                    }

                    Section("Edit") {
                        NavigationLink {
                            SKLyricsProfileEditorDetail(profileID: profileID)
                        } label: {
                            Label("Full Lyrics Editor", systemImage: "slider.horizontal.3")
                        }
                    }
                }
                .navigationTitle(profile.name)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView("Style Not Found", systemImage: "questionmark.square")
            }
        }
    }
}

/// The full editor writing into a specific profile's lyrics (not necessarily active).
private struct SKLyricsProfileEditorDetail: View {
    let profileID: String
    private var manager: SKStyleManager { .shared }

    private var lyrics: Binding<SKLyricsStyle> {
        Binding(
            get: { manager.profile(id: profileID)?.lyrics ?? SKLyricsStyle() },
            set: { value in
                manager.editProfile(id: profileID) { $0.lyrics = value }
            }
        )
    }

    private var lyricAnimation: Binding<SKLyricsAnimation> {
        Binding(
            get: { lyrics.wrappedValue.animation },
            set: { lyrics.wrappedValue.animation = $0 }
        )
    }

    var body: some View {
        List {
            Section("Animation") {
                Picker("Style", selection: lyricAnimation.style) {
                    ForEach(SKLyricAnimationStyle.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                SKSliderRow(title: "Speed", value: lyricAnimation.speed, range: 0.25...3)
                SKSliderRow(title: "Intensity", value: lyricAnimation.intensity, range: 0...1)
            }
            Section("Colors") {
                SKColorSpecEditor(title: "Sung Line", spec: lyrics.colors.active)
                SKColorSpecEditor(title: "Unsung Lines", spec: lyrics.colors.inactive)
            }
            Section("Typography") {
                SKTextStyleEditor(title: "Primary Text", style: lyrics.typography.primary)
                Picker("Alignment", selection: lyrics.typography.alignment) {
                    ForEach(SKHorizontalAlignment.allCases) { a in
                        Text(a.displayName).tag(a)
                    }
                }
            }
        }
        .navigationTitle("Edit Lyrics")
        .navigationBarTitleDisplayMode(.inline)
    }
}
