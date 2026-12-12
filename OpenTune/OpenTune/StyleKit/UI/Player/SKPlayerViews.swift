import SwiftUI

// MARK: - Now Playing customization

struct SKPlayerCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    private var player: Binding<SKPlayerStyle> {
        Binding(
            get: { manager.resolved.player },
            set: { v in manager.editCategory(.player) { $0.player = v } }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .player) {
            Section {
                SKPlayerPreviewCard(style: manager.resolved.player)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

                NavigationLink(value: SKDestination.playerLayoutEditor) {
                    Label("Layout Gallery", systemImage: "rectangle.3.group")
                }
            }

            Section("Artwork") {
                SKSliderRow(title: "Size", value: player.artwork.sizeScale, range: 0.6...1.3)
                SKSliderRow(
                    title: "Corner Radius",
                    value: Binding(
                        get: { player.wrappedValue.artwork.cornerRadius ?? 12 },
                        set: { player.wrappedValue.artwork.cornerRadius = $0 }
                    ),
                    range: 0...32, format: "%.0f pt"
                )
                Picker("Shape", selection: player.artwork.aspect) {
                    ForEach(SKArtworkAspect.allCases) { a in
                        Text(a.displayName).tag(a)
                    }
                }
                SKSliderRow(title: "Paused Scale", value: player.artwork.pausedScale, range: 0.7...1)
                Toggle("Vinyl Look", isOn: player.artwork.vinyl)
                    .tint(AppTheme.accent)
                Toggle("Rotate While Playing", isOn: player.artwork.rotation)
                    .tint(AppTheme.accent)
                .disabled(!player.wrappedValue.artwork.vinyl)
                Toggle("Animated Artwork", isOn: player.artwork.animatedArtwork)
                    .tint(AppTheme.accent)
                Toggle("Reflection", isOn: player.artwork.reflection)
                    .tint(AppTheme.accent)
                SKShadowSpecEditor(spec: player.artwork.shadow)
                SKBorderSpecEditor(spec: player.artwork.border)
            }

            Section("Controls") {
                SKSliderRow(title: "Control Size", value: player.controls.sizeScale, range: 0.7...1.4)
                SKSliderRow(title: "Control Spacing", value: player.controls.spacingScale, range: 0.6...1.5)
                Picker("Button Style", selection: player.controls.buttonStyle) {
                    ForEach(SKControlButtonStyle.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                Picker("Symbol Weight", selection: player.controls.symbolWeight) {
                    ForEach(SKFontWeight.allCases) { w in
                        Text(w.displayName).tag(w)
                    }
                }
                Picker("Progress Style", selection: player.controls.progressStyle) {
                    ForEach(SKProgressStyle.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                SKSliderRow(title: "Slider Thickness", value: player.controls.sliderThickness, range: 0.5...2)
                Picker("Time Display", selection: player.controls.timeFormat) {
                    ForEach(SKTimeFormat.allCases) { f in
                        Text(f.displayName).tag(f)
                    }
                }
            }

            Section("Visible Elements") {
                Toggle("Playback Source Header", isOn: player.controls.showHeaderSource)
                Toggle("Like Button", isOn: player.controls.showLikeButton)
                Toggle("Lyrics Button", isOn: player.controls.showLyricsButton)
                Toggle("Queue Button", isOn: player.controls.showQueueButton)
                Toggle("Output Button", isOn: player.controls.showOutputButton)
                Toggle("DJ Chip", isOn: player.controls.showDJChip)
                Toggle("Volume Slider", isOn: player.controls.showVolumeSlider)
            }
            .tint(AppTheme.accent)
        }
    }
}

// MARK: - Player preview card

struct SKPlayerPreviewCard: View {
    let style: SKPlayerStyle
    var isPlaying: Bool = true

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.14), Color(white: 0.06)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(spacing: 14 * style.controls.spacingScale) {
                RoundedRectangle(cornerRadius: style.artwork.vinyl ? 999 : (style.artwork.cornerRadius ?? 12), style: .continuous)
                    .fill(
                        LinearGradient(colors: [AppTheme.accent.opacity(0.7), .purple.opacity(0.5)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .aspectRatio(style.artwork.aspect.ratio, contentMode: .fit)
                    .frame(maxHeight: 92)
                    .scaleEffect((isPlaying ? style.artwork.playingScale : style.artwork.pausedScale) * style.artwork.sizeScale)
                    .shadow(
                        color: style.artwork.shadow.enabled ? style.artwork.shadow.color : .clear,
                        radius: style.artwork.shadow.radius,
                        y: style.artwork.shadow.y
                    )
                    .overlay {
                        if style.artwork.border.enabled {
                            RoundedRectangle(cornerRadius: style.artwork.vinyl ? 999 : (style.artwork.cornerRadius ?? 12), style: .continuous)
                                .strokeBorder(style.artwork.border.color, lineWidth: style.artwork.border.width)
                        }
                    }

                HStack(spacing: 22 * style.controls.spacingScale) {
                    Image(systemName: "backward.fill")
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22))
                    Image(systemName: "forward.fill")
                }
                .font(.system(size: 15 * style.controls.sizeScale, weight: style.controls.symbolWeight.weight))
                .foregroundStyle(.white.opacity(0.85))
            }
            .padding(AppSpacing.md)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now Playing layout preview")
    }
}

// MARK: - Player layout gallery

struct SKPlayerLayoutEditorView: View {
    private var manager: SKStyleManager { .shared }
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: AppSpacing.md),
        GridItem(.flexible(), spacing: AppSpacing.md),
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: AppSpacing.md) {
                ForEach(SKPlayerLayoutPreset.allCases) { preset in
                    Button {
                        select(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: AppSpacing.xs) {
                            SKPlayerPreviewCard(style: previewStyle(for: preset))
                                .frame(height: 150)
                                .clipShape(RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
                            Text(preset.displayName)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                            if manager.resolved.player.layout == preset {
                                Label("Active", systemImage: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("stylekit-player-layout-\(preset.rawValue)")
                }
            }
            .padding(AppSpacing.md)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Player Layouts")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func previewStyle(for preset: SKPlayerLayoutPreset) -> SKPlayerStyle {
        var style = SKPlayerStyle()
        SKPlayerEngine.presetAdjustments(preset, into: &style)
        return style
    }

    private func select(_ preset: SKPlayerLayoutPreset) {
        SKHapticsEngine.shared.perform(.styleSelection)
        manager.editCategory(.player) { profile in
            SKPlayerEngine.presetAdjustments(preset, into: &profile.player)
        }
        dismiss()
    }
}
