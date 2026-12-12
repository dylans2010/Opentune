import SwiftUI

// MARK: - Shared StyleKit editor components

/// Binding into the category-resolved value of the active style — writes go
/// through `editCategory` so mix-and-match category sources are honored.
@MainActor
func skBinding<T>(_ category: SKStyleCategory, _ keyPath: WritableKeyPath<SKStyleProfile, T>) -> Binding<T> {
    Binding(
        get: { SKStyleManager.shared.resolved.categoryValue(category) as? T ?? SKStyleProfile(name: "")[keyPath: keyPath] },
        set: { value in
            SKStyleManager.shared.editCategory(category) { $0[keyPath: keyPath] = value }
        }
    )
}

// MARK: Slider row

struct SKSliderRow: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double? = nil
    var format: String = "%.2f"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.subtle)
            }
            if let step {
                Slider(value: $value, in: range, step: step)
                    .tint(AppTheme.accent)
            } else {
                Slider(value: $value, in: range)
                    .tint(AppTheme.accent)
            }
        }
    }
}

// MARK: Color spec editor

/// Edits an SKColorSpec: kind (solid/gradient/artwork), swatch pickers, opacity.
struct SKColorSpecEditor: View {
    let title: String
    @Binding var spec: SKColorSpec

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Picker(title, selection: $spec.kind) {
                ForEach(SKColorSpec.Kind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            if spec.kind != .artworkAdaptive {
                ColorPicker(
                    spec.kind == .gradient ? "Start Color" : "Color",
                    selection: Binding(
                        get: { SKColorParser.color(from: spec.hex) },
                        set: { spec.hex = SKColorParser.hexString(from: $0) }
                    ),
                    supportsOpacity: false
                )
                if spec.kind == .gradient {
                    ColorPicker(
                        "End Color",
                        selection: Binding(
                            get: { SKColorParser.color(from: spec.hex2 ?? spec.hex) },
                            set: { spec.hex2 = SKColorParser.hexString(from: $0) }
                        ),
                        supportsOpacity: false
                    )
                    SKSliderRow(title: "Gradient Angle", value: $spec.gradientAngle, range: 0...360, format: "%.0f°")
                }
            }
            SKSliderRow(title: "Opacity", value: $spec.opacity, range: 0...1)
        }
    }
}

// MARK: Shadow / border / effect editors

struct SKShadowSpecEditor: View {
    @Binding var spec: SKShadowSpec

    var body: some View {
        Toggle("Shadow", isOn: $spec.enabled)
            .tint(AppTheme.accent)
        if spec.enabled {
            ColorPicker("Shadow Color", selection: Binding(
                get: { SKColorParser.color(from: spec.hex) },
                set: { spec.hex = SKColorParser.hexString(from: $0) }
            ), supportsOpacity: false)
            SKSliderRow(title: "Radius", value: $spec.radius, range: 0...40, format: "%.0f pt")
            SKSliderRow(title: "Vertical Offset", value: $spec.y, range: -20...20, format: "%.0f pt")
            SKSliderRow(title: "Opacity", value: $spec.opacity, range: 0...1)
        }
    }
}

struct SKBorderSpecEditor: View {
    @Binding var spec: SKBorderSpec

    var body: some View {
        Toggle("Border", isOn: $spec.enabled)
            .tint(AppTheme.accent)
        if spec.enabled {
            ColorPicker("Border Color", selection: Binding(
                get: { SKColorParser.color(from: spec.hex) },
                set: { spec.hex = SKColorParser.hexString(from: $0) }
            ), supportsOpacity: false)
            SKSliderRow(title: "Width", value: $spec.width, range: 0.5...8, format: "%.1f pt")
            SKSliderRow(title: "Opacity", value: $spec.opacity, range: 0...1)
        }
    }
}

struct SKEffectParamsEditor: View {
    let title: String
    @Binding var params: SKEffectParams

    var body: some View {
        Toggle(title, isOn: $params.enabled)
            .tint(AppTheme.accent)
        if params.enabled {
            SKSliderRow(title: "Intensity", value: $params.intensity, range: 0...1)
        }
    }
}

// MARK: Text style editor

struct SKTextStyleEditor: View {
    let title: String
    @Binding var style: SKTextStyle
    var showsCapitalization = true

    var body: some View {
        DisclosureGroup(title) {
            Picker("Typeface", selection: $style.design) {
                ForEach(SKFontDesign.allCases) { design in
                    Text(design.displayName).tag(design)
                }
            }
            if style.design == .custom {
                let fonts = SKStyleManager.shared.resolved.typography.customFonts
                Picker("Imported Font", selection: Binding(
                    get: { style.customFontName ?? fonts.first?.postScriptName ?? "" },
                    set: { style.customFontName = $0 }
                )) {
                    ForEach(fonts) { font in
                        Text(font.displayName).tag(font.postScriptName)
                    }
                }
            }
            Picker("Weight", selection: $style.weight) {
                ForEach(SKFontWeight.allCases) { weight in
                    Text(weight.displayName).tag(weight)
                }
            }
            SKSliderRow(title: "Size Scale", value: $style.sizeScale, range: 0.6...1.8)
            Toggle("Italic", isOn: $style.italic)
                .tint(AppTheme.accent)
            SKSliderRow(title: "Letter Spacing", value: $style.tracking, range: -2...8, format: "%.1f pt")
            SKSliderRow(title: "Line Spacing", value: $style.lineSpacing, range: 0.7...2.0)
            if showsCapitalization {
                Picker("Capitalization", selection: $style.capitalization) {
                    ForEach(SKTextCapitalization.allCases) { cap in
                        Text(cap.displayName).tag(cap)
                    }
                }
            }
        }
    }
}

// MARK: - Lyrics preview card

/// Renders representative lyric lines in the style's own typography/colors.
/// Used across Core Customization, the gallery and the editors.
struct SKLyricsPreviewCard: View {
    let style: SKLyricsStyle
    var artworkColor: Color? = nil

    @EnvironmentObject private var player: Player
    @EnvironmentObject private var progress: PlaybackProgress

    /// Live lyrics for the song that's actually playing; falls back to the
    /// generic sample when nothing is playing or the track has no lyrics.
    private var lines: [SKPreviewLine] {
        liveLines() ?? SKPreviewEngine.shared.lyricsPreview(style: style)
    }

    private func liveLines() -> [SKPreviewLine]? {
        switch player.lyrics {
        case let .synced(all, _):
            guard !all.isEmpty else { return nil }
            let active = all.activeIndex(Int64(progress.position * 1000))
            let first = max(0, min(active - 1, all.count - 1))
            let last = min(all.count - 1, first + 3)
            return (first...last).map { index in
                let state: SKLyricLineState = index < active ? .previous : (index == active ? .active : .upcoming)
                return SKPreviewLine(
                    index: index,
                    text: style.typography.primary.apply(to: all[index].text),
                    state: state
                )
            }
        case let .plain(text, _):
            let sample = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !sample.isEmpty else { return nil }
            return sample.prefix(4).enumerated().map { index, line in
                let state: SKLyricLineState = index == 0 ? .previous : (index == 1 ? .active : .upcoming)
                return SKPreviewLine(index: index, text: style.typography.primary.apply(to: line), state: state)
            }
        case nil:
            return nil
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.12), Color(white: 0.05)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(alignment: style.typography.alignment.horizontal, spacing: 8 * style.typography.paragraphSpacing) {
                ForEach(lines) { line in
                    previewText(line)
                }
            }
            .padding(.horizontal, 20 * style.layout.horizontalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lyrics style preview")
    }

    @ViewBuilder
    private func previewText(_ line: SKPreviewLine) -> some View {
        let spec = style.colorSpec(for: line.state)
        let size = 17.0 * style.sizeScale(for: line.state)
        let text = Text(line.text)
            .font(style.typography.primary.font(size: size))
            .tracking(style.typography.primary.tracking)

        switch spec.kind {
        case .gradient:
            text.foregroundStyle(
                LinearGradient(
                    colors: spec.gradientColors,
                    startPoint: .leading, endPoint: .trailing
                )
            )
        case .artworkAdaptive:
            text.foregroundStyle((artworkColor ?? spec.baseColor).opacity(spec.opacity))
        case .solid:
            text.foregroundStyle(spec.baseColor)
        }
    }
}

// MARK: - Category source picker

/// Row showing which profile supplies a category, with a mix-and-match menu.
struct SKCategorySourceRow: View {
    let category: SKStyleCategory
    private var manager: SKStyleManager { .shared }

    var body: some View {
        let currentSource = manager.document.categoryOverrides.sources[category]
        Menu {
            Button("Active Style") {
                manager.setCategorySource(category, profileID: nil)
            }
            Divider()
            ForEach(manager.profiles.filter { !$0.isArchived }) { profile in
                Button(profile.name) {
                    manager.setCategorySource(category, profileID: profile.id)
                }
            }
        } label: {
            HStack {
                Text("Style Source")
                Spacer()
                Text(currentSource.flatMap { manager.profile(id: $0)?.name } ?? "Active Style")
                    .foregroundStyle(AppTheme.subtle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .accessibilityIdentifier("stylekit-source-\(category.rawValue)")
    }
}

// MARK: - Category section scaffold

/// Standard scaffold for a category customization screen: source row, content,
/// reset footer.
struct SKCategoryScreen<Content: View>: View {
    let category: SKStyleCategory
    @ViewBuilder var content: Content

    var body: some View {
        List {
            Section {
                SKCategorySourceRow(category: category)
            } footer: {
                Text("This category can take its values from a different style — pick a source to mix and match.")
            }
            content
        }
        .navigationTitle(category.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}
