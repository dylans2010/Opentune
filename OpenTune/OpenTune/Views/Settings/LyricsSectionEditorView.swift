import OpenTuneCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Section registry

enum LyricEditorSection: String, Identifiable, CaseIterable {
    case typography, textStates, colors, layout, sync, animation, background, effects
    case translation, vocals, interactions, cleanMusic, adaptive, wordEffects

    var id: String { rawValue }

    static let all: [LyricEditorSection] = [
        .typography, .textStates, .colors, .layout, .sync, .animation, .background,
        .effects, .translation, .vocals, .interactions, .cleanMusic
    ]

    var title: String {
        switch self {
        case .typography: return "Typography"
        case .textStates: return "Text States"
        case .colors: return "Colors"
        case .layout: return "Layout"
        case .sync: return "Synchronization"
        case .animation: return "Animations"
        case .background: return "Background"
        case .effects: return "Visual Effects"
        case .translation: return "Translations"
        case .vocals: return "Background Vocals"
        case .interactions: return "Interactions"
        case .cleanMusic: return "Clean Music"
        case .adaptive: return "Adaptive Styles"
        case .wordEffects: return "Word Effects"
        }
    }

    var icon: String {
        switch self {
        case .typography: return "textformat"
        case .textStates: return "rectangle.3.group"
        case .colors: return "paintpalette"
        case .layout: return "rectangle.split.3x1"
        case .sync: return "waveform"
        case .animation: return "sparkles"
        case .background: return "photo"
        case .effects: return "wand.and.stars"
        case .translation: return "translate"
        case .vocals: return "person.2.wave.2"
        case .interactions: return "hand.tap"
        case .cleanMusic: return "eye.slash"
        case .adaptive: return "sparkles.rectangle.stack"
        case .wordEffects: return "slider.horizontal.3"
        }
    }

    /// Terms used by the hub's search field.
    var keywords: [String] {
        switch self {
        case .typography: return ["font", "weight", "italic", "size", "spacing", "tracking", "capitalization"]
        case .textStates: return ["active", "previous", "upcoming", "completed word", "opacity", "scale", "blur", "offset"]
        case .colors: return ["color", "gradient", "opacity", "highlight", "artwork"]
        case .layout: return ["alignment", "padding", "mode", "subtitle", "focus", "reading", "duet", "scroll anchor", "fade"]
        case .sync: return ["word timing", "scroll", "offset", "return", "auto"]
        case .animation: return ["fade", "spring", "bounce", "slide", "typewriter", "wave", "glow", "cinematic", "speed", "intensity"]
        case .background: return ["artwork", "gradient", "mesh", "black", "image", "vignette", "grain", "dim"]
        case .effects: return ["glow", "outline", "capsule", "bloom", "chromatic", "scanlines", "particles", "shadow"]
        case .translation: return ["translation", "placement", "spacing", "language"]
        case .vocals: return ["background vocals", "duet", "italic", "scale"]
        case .interactions: return ["tap", "seek", "haptics", "attribution"]
        case .cleanMusic: return ["censor", "marker", "asterisk", "bullet", "block", "clean"]
        case .adaptive: return ["song", "artist", "album", "playlist", "appearance", "time of day", "genre"]
        case .wordEffects: return ["text size", "glow", "wave", "blur", "smoothness", "word lift", "cascade", "line spacing"]
        }
    }

    static func matching(_ query: String) -> [LyricEditorSection] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let candidates = all + [.adaptive, .wordEffects]
        return candidates.filter { section in
            section.title.lowercased().contains(q) ||
            section.keywords.contains { $0.contains(q) }
        }
    }
}

// MARK: - Hex color helpers

enum LyricHex {
    static func color(_ hex: String) -> Color {
        LyricColorResolver.color(from: hex)
    }

    static func string(from color: Color) -> String {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

// MARK: - Routed section editor

struct LyricsSectionEditorView: View {
    let section: String
    @ObservedObject private var store = LyricCustomizationStore.shared

    /// Editing always targets the effective style the renderer shows.
    private var style: Binding<LyricCustomization> {
        Binding(
            get: { store.value },
            set: { next in store.update { $0 = next } }
        )
    }

    var body: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }

    private var title: String {
        if section.hasPrefix("custom-"),
           let custom = customStyle {
            return custom.name
        }
        return LyricEditorSection(rawValue: section)?.title ?? "Customize"
    }

    private var customStyle: CustomLyricStyle? {
        guard section.hasPrefix("custom-") else { return nil }
        let id = String(section.dropFirst("custom-".count))
        return store.customStyles.first { $0.id == id }
    }

    @ViewBuilder
    private var content: some View {
        if let custom = customStyle {
            LyricCustomStyleEditor(style: custom)
        } else {
            switch LyricEditorSection(rawValue: section) {
            case .typography: LyricTypographyEditor(style: style)
            case .textStates: LyricTextStatesEditor(style: style)
            case .colors: LyricColorsEditor(style: style)
            case .layout: LyricLayoutEditor(style: style)
            case .sync: LyricSyncEditor(style: style)
            case .animation: LyricAnimationEditor(style: style)
            case .background: LyricBackgroundEditor(style: style)
            case .effects: LyricEffectsEditor(style: style)
            case .translation: LyricTranslationEditor(style: style)
            case .vocals: LyricVocalsEditor(style: style)
            case .interactions: LyricInteractionsEditor(style: style)
            case .cleanMusic: LyricCleanMusicEditor(style: style)
            case .adaptive: LyricAdaptiveEditor()
            case .wordEffects: LyricWordEffectsEditor(style: style)
            case nil:
                ContentUnavailableView("Unknown section", systemImage: "questionmark.circle")
            }
        }
    }
}

// MARK: - Shared controls

/// Slider bound into the style being edited, with a footer caption.
struct LyricSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0.01
    var caption: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(value, format: .number.precision(.fractionLength(2)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.subtle)
            }
            Slider(value: $value, in: range, step: step)
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
    }
}

/// One color-spec editor: kind picker, color pickers, opacity, angle.
struct LyricColorSpecEditor: View {
    let title: String
    @Binding var spec: LyricColorSpec

    var body: some View {
        Section {
            Picker(title, selection: $spec.kind) {
                ForEach(LyricColorKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            switch spec.kind {
            case .automatic:
                EmptyView()
            case .solid, .artwork:
                ColorPicker("Color", selection: Binding(
                    get: { LyricHex.color(spec.hex) },
                    set: { spec.hex = LyricHex.string(from: $0) }
                ), supportsOpacity: false)
            case .gradient:
                ColorPicker("Start", selection: Binding(
                    get: { LyricHex.color(spec.hex) },
                    set: { spec.hex = LyricHex.string(from: $0) }
                ), supportsOpacity: false)
                ColorPicker("End", selection: Binding(
                    get: { LyricHex.color(spec.hex2) },
                    set: { spec.hex2 = LyricHex.string(from: $0) }
                ), supportsOpacity: false)
                LyricSlider(title: "Direction", value: $spec.angle, range: 0...360, step: 5,
                            caption: "Gradient angle in degrees")
            }
            LyricSlider(title: "Opacity", value: $spec.opacity, range: 0.15...1)
        }
    }
}

/// Style picker used by adaptive rules — built-ins then customs.
private struct LyricStyleChoice: View {
    let title: String
    @Binding var selection: String?
    @ObservedObject private var store = LyricCustomizationStore.shared

    var body: some View {
        Picker(title, selection: $selection) {
            Text("None").tag(String?.none)
            ForEach(LyricStyleLibrary.builtIns) { definition in
                Text(definition.name).tag(String?.some(definition.id))
            }
            ForEach(store.customStyles) { style in
                Text(style.name).tag(String?.some("custom-\(style.id)"))
            }
        }
    }
}

// MARK: - Typography

private struct LyricTypographyEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section("Font") {
                Picker("Design", selection: $style.typography.design) {
                    ForEach(LyricFontDesign.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Active Line Weight", selection: $style.typography.activeWeight) {
                    ForEach(LyricFontWeight.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Other Lines Weight", selection: $style.typography.inactiveWeight) {
                    ForEach(LyricFontWeight.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Italic", isOn: $style.typography.italic)
                Picker("Capitalization", selection: $style.typography.capitalization) {
                    ForEach(LyricCapitalization.allCases) { Text($0.displayName).tag($0) }
                }
            }
            Section("Sizing & Spacing") {
                LyricSlider(title: "Text Size", value: $style.textSize, range: 0.6...1.6)
                LyricSlider(title: "Active Line Scale", value: $style.typography.activeScale, range: 0.8...1.4,
                            caption: "How much bigger the line being sung is")
                LyricSlider(title: "Tracking", value: $style.typography.tracking, range: -2...6, step: 0.1,
                            caption: "Space between letters")
                LyricSlider(title: "Word Spacing", value: $style.typography.wordSpacing, range: 0...14, step: 0.5)
            }
            Section("Translation & Romanization") {
                LyricSlider(title: "Size Relative to Lyric", value: $style.typography.translationScale, range: 0.4...1.1)
                Picker("Weight", selection: $style.typography.translationWeight) {
                    ForEach(LyricFontWeight.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Italic", isOn: $style.typography.translationItalic)
            }
            Section {
                Button(role: .destructive) { style.typography = LyricTypography() } label: {
                    Label("Reset Typography", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}


// MARK: - Text states

private struct LyricLineStateEditor: View {
    let title: String
    @Binding var state: LyricLineStateVisual
    var minimumOpacity: Double = 0.15
    var minimumScale: Double = 0.7

    var body: some View {
        Section(title) {
            LyricSlider(title: "Opacity", value: $state.opacity, range: minimumOpacity...1)
            LyricSlider(title: "Scale", value: $state.scale, range: minimumScale...1.35)
            LyricSlider(title: "Blur", value: $state.blur, range: 0...12)
            LyricSlider(title: "Vertical Offset", value: $state.offsetY, range: -40...40, step: 1)
        }
    }
}

private struct LyricTextStatesEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section {
                Toggle("Link Inactive Lines", isOn: $style.textStates.linkInactiveLines)
            } footer: {
                Text("When linked, previous, next, and distant lines share the previous-line treatment. Word-state controls apply only when real word synchronization exists.")
            }

            LyricLineStateEditor(title: "Current Line", state: $style.textStates.currentLine, minimumOpacity: 0.45, minimumScale: 0.85)
            LyricLineStateEditor(title: "Previous Lines", state: $style.textStates.previousLine)

            if !style.textStates.linkInactiveLines {
                LyricLineStateEditor(title: "Next Line", state: $style.textStates.nextLine)
                LyricLineStateEditor(title: "Distant Upcoming Lines", state: $style.textStates.distantUpcomingLine)
            }

            Section("Word States") {
                LyricSlider(title: "Completed Opacity", value: $style.textStates.words.completedOpacity, range: 0.25...1)
                LyricSlider(title: "Completed Scale", value: $style.textStates.words.completedScale, range: 0.75...1.3)
                LyricSlider(title: "Active Opacity", value: $style.textStates.words.activeOpacity, range: 0.35...1)
                LyricSlider(title: "Active Scale", value: $style.textStates.words.activeScale, range: 0.75...1.4)
                LyricSlider(title: "Upcoming Opacity", value: $style.textStates.words.upcomingOpacity, range: 0.25...1)
                LyricSlider(title: "Upcoming Scale", value: $style.textStates.words.upcomingScale, range: 0.75...1.3)
            }

            Section {
                Button("Reset Text States", role: .destructive) {
                    style.textStates = LyricTextStates()
                }
            }
        }
        .navigationTitle("Text States")
    }
}

// MARK: - Colors

private struct LyricColorsEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            LyricColorSpecEditor(title: "Active Line", spec: $style.colors.active)
            LyricColorSpecEditor(title: "Completed Line", spec: $style.colors.previous)
            LyricColorSpecEditor(title: "Upcoming Line", spec: $style.colors.upcoming)
            LyricColorSpecEditor(title: "Sung Word", spec: $style.colors.sungWord)
            LyricColorSpecEditor(title: "Translation", spec: $style.colors.translation)
            LyricColorSpecEditor(title: "Background Vocal", spec: $style.colors.vocal)
            LyricColorSpecEditor(title: "Highlight Capsule", spec: $style.colors.capsule)
            LyricColorSpecEditor(title: "Text Outline", spec: $style.colors.outline)
            Section {
                Toggle("Readability Safeguard", isOn: $style.colors.readabilitySafeguard)
            } footer: {
                Text("Keeps the sung word and active line at a readable opacity even when dimmed.")
            }
            Section {
                Button(role: .destructive) { style.colors = LyricColors() } label: {
                    Label("Reset Colors", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

// MARK: - Layout

private struct LyricLayoutEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section("Mode") {
                Picker("Layout", selection: $style.layout.mode) {
                    ForEach(LyricLayoutMode.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Alignment", selection: $style.alignment) {
                    ForEach(LyricTextAlignment.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Alternate Vocal Alignment", isOn: $style.layout.alternateVocalAlignment)
                Toggle("Instrumental Breaks", isOn: $style.layout.showInstrumentalBreaks)
            }
            Section("Positioning") {
                LyricSlider(title: "Horizontal Padding", value: $style.layout.horizontalPadding, range: 0...64, step: 1)
                LyricSlider(title: "Top Padding", value: $style.layout.topPadding, range: 0...160, step: 1)
                LyricSlider(title: "Bottom Padding", value: $style.layout.bottomPadding, range: 0...200, step: 1)
                LyricSlider(title: "Scroll Anchor", value: $style.layout.scrollAnchor, range: 0.15...0.85,
                            caption: "Where the active line sits — 0 top, 1 bottom")
                LyricSlider(title: "Edge Fading", value: $style.layout.edgeFade, range: 0...1.5,
                            caption: "Top and bottom fade of the lyrics list")
            }
            Section("Visibility") {
                LyricSlider(title: "Completed Lines", value: $style.layout.previousVisibility, range: 0.15...1)
                LyricSlider(title: "Upcoming Lines", value: $style.layout.upcomingVisibility, range: 0.15...1)
                LyricSlider(title: "Fade with Distance", value: $style.fadeWithDistance, range: 0...1.2,
                            caption: "Lines further from the active one dim more")
                LyricSlider(title: "Line Spacing", value: $style.lineSpacing, range: 0.6...1.6)
            }
            Section {
                Button(role: .destructive) { style.layout = LyricLayout() } label: {
                    Label("Reset Layout", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

// MARK: - Synchronization

private struct LyricSyncEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section("Word Timing") {
                Toggle("Word-by-Word Highlight", isOn: $style.sync.wordTiming)
                LyricSlider(title: "Fill Softness", value: $style.fillSoftness, range: 0...1,
                            caption: "The edge of the color moving through a word")
                LyricSlider(title: "Unsung Brightness", value: $style.unsungBrightness, range: 0.15...0.9)
            }
            Section("Scrolling") {
                Toggle("Automatic Scrolling", isOn: $style.sync.autoScroll)
                LyricSlider(title: "Scroll Duration", value: $style.sync.scrollDuration, range: 0.1...1.5)
                LyricSlider(title: "Return After", value: $style.sync.returnAfterSeconds, range: 0...15, step: 0.5,
                            caption: "Seconds of idle before returning to the active line — 0 keeps your place")
            }
            Section {
                LyricSlider(title: "Display Offset", value: $style.sync.displayOffsetMs, range: -2000...2000, step: 50,
                            caption: "Shift lyric presentation early (negative) or late (positive), in milliseconds")
            } header: {
                Text("Timing")
            } footer: {
                Text("Only changes how lyrics display — never affects playback or Clean Music.")
            }
            Section {
                Button(role: .destructive) { style.sync = LyricSync() } label: {
                    Label("Reset Synchronization", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

// MARK: - Animations

private struct LyricAnimationEditor: View {
    @Binding var style: LyricCustomization

    /// `Binding.animation` is a real member, so `$style.animation` can't use
    /// dynamic member lookup — bind through `wrappedValue` instead.
    private var animation: Binding<LyricAnimation> {
        Binding(get: { style.animation }, set: { style.animation = $0 })
    }

    var body: some View {
        Form {
            Section("Style") {
                Picker("Animation", selection: animation.style) {
                    ForEach(LyricAnimationStyle.allCases) { Text($0.displayName).tag($0) }
                }
            } footer: {
                Text("Progressive styles reveal each line over its own duration when only line timing exists.")
            }
            Section("Tuning") {
                LyricSlider(title: "Speed", value: animation.speed, range: 0.25...2.5)
                LyricSlider(title: "Intensity", value: animation.intensity, range: 0...1)
                LyricSlider(title: "Delay", value: animation.delay, range: 0...1.5,
                            caption: "Extra delay before lines arrive")
                LyricSlider(title: "Spring Damping", value: animation.damping, range: 0.3...1)
            }
            Section {
                Button(role: .destructive) { style.animation = LyricAnimation() } label: {
                    Label("Reset Animations", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

// MARK: - Background

private struct LyricBackgroundEditor: View {
    @Binding var style: LyricCustomization
    @State private var isImportingImage = false

    var body: some View {
        Form {
            Section("Type") {
                Picker("Background", selection: $style.background.kind) {
                    ForEach(LyricBackgroundKind.allCases) { Text($0.displayName).tag($0) }
                }
                if style.background.kind == .customImage {
                    Button {
                        isImportingImage = true
                    } label: {
                        Label(style.background.customImageFile == nil ? "Choose Image" : "Change Image",
                              systemImage: "photo.badge.plus")
                    }
                    if style.background.customImageFile != nil {
                        Label("Custom image selected", systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
            }
            Section("Colors") {
                ColorPicker("Primary", selection: Binding(
                    get: { LyricHex.color(style.background.hex) },
                    set: { style.background.hex = LyricHex.string(from: $0) }
                ), supportsOpacity: false)
                ColorPicker("Secondary", selection: Binding(
                    get: { LyricHex.color(style.background.hex2) },
                    set: { style.background.hex2 = LyricHex.string(from: $0) }
                ), supportsOpacity: false)
                ColorPicker("Accent", selection: Binding(
                    get: { LyricHex.color(style.background.hex3) },
                    set: { style.background.hex3 = LyricHex.string(from: $0) }
                ), supportsOpacity: false)
            }
            Section("Adjust") {
                LyricSlider(title: "Opacity", value: $style.background.opacity, range: 0.2...1)
                LyricSlider(title: "Dimming", value: $style.background.dim, range: 0...0.9)
                LyricSlider(title: "Vignette", value: $style.background.vignette, range: 0...1)
                LyricSlider(title: "Grain", value: $style.background.grain, range: 0...1)
                if style.background.kind == .animatedGradient {
                    LyricSlider(title: "Animation Speed", value: $style.background.animationSpeed, range: 0.1...3)
                }
                LyricSlider(title: "Ambient Glow Size", value: $style.backgroundSize, range: 0.2...1.6,
                            caption: "The wash of color behind the active line")
                LyricSlider(title: "Ambient Glow Brightness", value: $style.backgroundBrightness, range: 0...1.4)
            }
            Section {
                Button(role: .destructive) { style.background = LyricBackground() } label: {
                    Label("Reset Background", systemImage: "arrow.counterclockwise")
                }
            }
        }
        .fileImporter(isPresented: $isImportingImage, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            if case let .success(urls) = result, let url = urls.first,
               let file = LyricBackgroundStore.shared.importImage(from: url) {
                style.background.customImageFile = file
            }
        }
    }
}

// MARK: - Visual effects

private struct LyricEffectsEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section("Active Line") {
                Toggle("Highlight Capsule", isOn: $style.effects.highlightCapsule)
                LyricSlider(title: "Text Glow", value: $style.glow, range: 0...1)
                LyricSlider(title: "Glow Spread", value: $style.glowSpread, range: 0...30)
                LyricSlider(title: "Bloom", value: $style.effects.bloom, range: 0...1)
                LyricSlider(title: "Outline Width", value: $style.effects.outlineWidth, range: 0...5, step: 0.25)
            }
            Section("Atmosphere") {
                LyricSlider(title: "Chromatic Separation", value: $style.effects.chromatic, range: 0...1)
                LyricSlider(title: "Soft Focus", value: $style.effects.softFocus, range: 0...1,
                            caption: "Extra blur on lines away from the active one")
                LyricSlider(title: "Scanlines", value: $style.effects.scanlines, range: 0...0.5)
                LyricSlider(title: "Particles", value: $style.effects.particles, range: 0...1)
            }
            Section("Text Shadow") {
                Toggle("Enabled", isOn: $style.effects.shadow.enabled)
                ColorPicker("Color", selection: Binding(
                    get: { LyricHex.color(style.effects.shadow.hex) },
                    set: { style.effects.shadow.hex = LyricHex.string(from: $0) }
                ), supportsOpacity: false)
                LyricSlider(title: "Radius", value: $style.effects.shadow.radius, range: 0...24)
                LyricSlider(title: "Opacity", value: $style.effects.shadow.opacity, range: 0...1)
                LyricSlider(title: "Offset X", value: $style.effects.shadow.x, range: -10...10, step: 0.5)
                LyricSlider(title: "Offset Y", value: $style.effects.shadow.y, range: -10...10, step: 0.5)
            }
            Section {
                Button(role: .destructive) { style.effects = LyricEffects() } label: {
                    Label("Reset Effects", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

// MARK: - Translations

private struct LyricTranslationEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section("Placement") {
                Picker("Translation Position", selection: $style.translation.placement) {
                    ForEach(LyricAuxPlacement.allCases) { Text($0.displayName).tag($0) }
                }
                LyricSlider(title: "Gap", value: $style.translation.spacing, range: 0.4...2,
                            caption: "Space between the lyric and its translation")
            }
            Section("Typography") {
                LyricSlider(title: "Size Relative to Lyric", value: $style.typography.translationScale, range: 0.4...1.1)
                Picker("Weight", selection: $style.typography.translationWeight) {
                    ForEach(LyricFontWeight.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Italic", isOn: $style.typography.translationItalic)
            }
            LyricColorSpecEditor(title: "Translation Color", spec: $style.colors.translation)
            Section {
                Button(role: .destructive) { style.translation = LyricTranslationStyle() } label: {
                    Label("Reset Translations", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

// MARK: - Background vocals

private struct LyricVocalsEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section {
                Toggle("Show Background Vocals", isOn: $style.vocals.showBackgroundVocals)
            } footer: {
                Text("Lines written in parentheses are treated as background vocals.")
            }
            Section("Style") {
                Toggle("Italic", isOn: $style.vocals.italic)
                LyricSlider(title: "Scale", value: $style.vocals.scale, range: 0.5...1.1)
                Toggle("Opposite Alignment", isOn: $style.layout.alternateVocalAlignment)
            }
            LyricColorSpecEditor(title: "Vocal Color", spec: $style.colors.vocal)
            Section {
                Button(role: .destructive) { style.vocals = LyricVocalStyle() } label: {
                    Label("Reset Vocals", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

// MARK: - Interactions

private struct LyricInteractionsEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section {
                Toggle("Tap a Line to Seek", isOn: $style.interactions.tapToSeek)
                Toggle("Haptic Feedback", isOn: $style.interactions.haptics)
                Toggle("Lyrics Attribution", isOn: $style.interactions.showAttribution)
            } footer: {
                Text("Tap-to-seek jumps playback to the line you touch.")
            }
            Section {
                Button(role: .destructive) { style.interactions = LyricInteractions() } label: {
                    Label("Reset Interactions", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

// MARK: - Clean Music

private struct LyricCleanMusicEditor: View {
    @Binding var style: LyricCustomization
    @State private var customMarker = ""

    var body: some View {
        Form {
            Section {
                Picker("Censored Text Marker", selection: $style.censorship.appearance) {
                    ForEach(LyricCensorAppearance.allCases) { Text($0.displayName).tag($0) }
                }
                if style.censorship.appearance == .custom {
                    TextField("Marker (up to 4 characters)", text: $customMarker)
                        .onAppear { customMarker = style.censorship.customMarker }
                        .onChange(of: customMarker) { _, new in
                            style.censorship.customMarker = String(new.prefix(4))
                        }
                }
            } header: {
                Text("Clean Music")
            } footer: {
                Text("Filtered words are replaced with this marker everywhere lyrics appear — synced view, translations, previews and shares. It never affects the audio censorship timeline.")
            }
            Section("Preview") {
                Text("you're my \(String(repeating: markerGlyph, count: 5)) star")
                    .font(.body)
            }
            Section {
                Button(role: .destructive) { style.censorship = LyricCensorship() } label: {
                    Label("Reset Clean Music", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }

    private var markerGlyph: String {
        style.censorship.resolvedMarker
    }
}

// MARK: - Adaptive styles

private struct LyricAdaptiveEditor: View {
    @ObservedObject private var store = LyricCustomizationStore.shared
    @EnvironmentObject private var player: Player

    var body: some View {
        Form {
            Section {
                Toggle("Adaptive Styles", isOn: $store.adaptive.enabled)
            } footer: {
                Text("Automatically switch styles based on what's playing. Your manual choice always wins when no rule matches.")
            }

            if store.adaptive.enabled {
                Section("This Song") {
                    if let song = player.current {
                        LyricStyleChoice(
                            title: song.title,
                            selection: binding(for: song.videoId, in: \.bySong)
                        )
                        Text("Applies only to \"\(song.title)\".")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    } else {
                        Text("Play a song to assign it a style.")
                            .foregroundStyle(AppTheme.subtle)
                    }
                }

                Section("This Artist & Album") {
                    if let artist = player.current?.artist {
                        LyricStyleChoice(
                            title: artist,
                            selection: binding(for: artist.lowercased(), in: \.byArtist)
                        )
                    }
                    if let album = player.current?.albumName, !album.isEmpty {
                        LyricStyleChoice(
                            title: album,
                            selection: binding(for: album.lowercased(), in: \.byAlbum)
                        )
                    }
                    if player.current == nil {
                        Text("Play a song to assign artist and album styles.")
                            .foregroundStyle(AppTheme.subtle)
                    }
                }

                Section("Playlist & Genre") {
                    if let playlist = player.playbackSource?.title, !playlist.isEmpty, playlist != "Now Playing" {
                        LyricStyleChoice(
                            title: playlist,
                            selection: binding(for: playlist.lowercased(), in: \.byPlaylist)
                        )
                    }
                    if let genre = player.current?.genre, !genre.isEmpty {
                        LyricStyleChoice(
                            title: genre,
                            selection: binding(for: genre.lowercased(), in: \.byGenre)
                        )
                    }
                    Text("Rules you set here apply from the next song onward.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }

                Section("Appearance") {
                    LyricStyleChoice(title: "In Dark Mode", selection: $store.adaptive.darkStyle)
                    LyricStyleChoice(title: "In Light Mode", selection: $store.adaptive.lightStyle)
                }

                Section("Time of Day") {
                    LyricStyleChoice(title: "Morning (5–12)", selection: binding(for: "morning", in: \.byTimeOfDay))
                    LyricStyleChoice(title: "Afternoon (12–17)", selection: binding(for: "afternoon", in: \.byTimeOfDay))
                    LyricStyleChoice(title: "Evening (17–22)", selection: binding(for: "evening", in: \.byTimeOfDay))
                    LyricStyleChoice(title: "Night (22–5)", selection: binding(for: "night", in: \.byTimeOfDay))
                }
            }
        }
    }

    private func binding(for key: String, in map: WritableKeyPath<LyricAdaptiveRules, [String: String]>) -> Binding<String?> {
        Binding(
            get: { store.adaptive[keyPath: map][key] },
            set: { newValue in
                store.adaptive[keyPath: map][key] = newValue
            }
        )
    }
}

// MARK: - Word effects (legacy fine-tuning)

private struct LyricWordEffectsEditor: View {
    @Binding var style: LyricCustomization

    var body: some View {
        Form {
            Section("Motion") {
                LyricSlider(title: "Glow", value: $style.glow, range: 0...1)
                LyricSlider(title: "Letter Wave", value: $style.letterWave, range: 0...1,
                            caption: "Held words lift letter by letter")
                LyricSlider(title: "Word Lift", value: $style.wordLift, range: 0...14,
                            caption: "How far a sung word floats up")
                LyricSlider(title: "Smoothness", value: $style.smoothness, range: 0...1,
                            caption: "How slowly lines glide")
                LyricSlider(title: "Cascade", value: $style.cascade, range: 0...1,
                            caption: "Lines below arrive a beat later")
            }
            Section("Focus") {
                LyricSlider(title: "Blur", value: $style.blur, range: 0...1,
                            caption: "Lines further from the one sung")
                LyricSlider(title: "Other Line Sizes", value: $style.otherLineSizes, range: 0.8...1.05)
            }
            Section {
                Button(role: .destructive) {
                    let fresh = LyricCustomization()
                    style.textSize = fresh.textSize
                    style.glow = fresh.glow
                    style.letterWave = fresh.letterWave
                    style.blur = fresh.blur
                    style.smoothness = fresh.smoothness
                    style.glowSpread = fresh.glowSpread
                    style.fillSoftness = fresh.fillSoftness
                    style.wordLift = fresh.wordLift
                    style.unsungBrightness = fresh.unsungBrightness
                    style.otherLineSizes = fresh.otherLineSizes
                    style.fadeWithDistance = fresh.fadeWithDistance
                    style.cascade = fresh.cascade
                    style.lineSpacing = fresh.lineSpacing
                    style.backgroundSize = fresh.backgroundSize
                    style.backgroundBrightness = fresh.backgroundBrightness
                } label: {
                    Label("Reset Word Effects", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }
}

/// Hosts a section editor bound to a draft style (used by the custom-style
/// editor so edits land in the draft, not the live configuration).
struct LyricDraftSectionEditor: View {
    let section: LyricEditorSection
    @Binding var style: LyricCustomization
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch section {
                case .typography: LyricTypographyEditor(style: $style)
                case .textStates: LyricTextStatesEditor(style: $style)
                case .colors: LyricColorsEditor(style: $style)
                case .layout: LyricLayoutEditor(style: $style)
                case .sync: LyricSyncEditor(style: $style)
                case .animation: LyricAnimationEditor(style: $style)
                case .background: LyricBackgroundEditor(style: $style)
                case .effects: LyricEffectsEditor(style: $style)
                case .translation: LyricTranslationEditor(style: $style)
                case .vocals: LyricVocalsEditor(style: $style)
                case .interactions: LyricInteractionsEditor(style: $style)
                case .cleanMusic: LyricCleanMusicEditor(style: $style)
                case .adaptive, .wordEffects: LyricWordEffectsEditor(style: $style)
                }
            }
            .navigationTitle(section.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Custom style editor

struct LyricCustomStyleEditor: View {
    /// nil = creating a new style from the current configuration.
    let style: CustomLyricStyle?

    @ObservedObject private var store = LyricCustomizationStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var detail: String
    @State private var draft: LyricCustomization
    @State private var comparing = false
    @State private var editingSection: LyricEditorSection?

    init(style: CustomLyricStyle?) {
        self.style = style
        let base = style?.style ?? LyricCustomizationStore.shared.value
        _draft = State(initialValue: base)
        _name = State(initialValue: style?.name ?? "")
        _detail = State(initialValue: style?.detail ?? "")
    }

    var body: some View {
        Form {
            Section {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.85))
                    LyricsCustomizationPreview(style: draft, pointSize: 20)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 16)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

                if comparing, let base = baseStyle {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Before — \(baseName)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.black.opacity(0.85))
                            LyricsCustomizationPreview(style: base, animated: false, pointSize: 20)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 16)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                }

                Toggle("Compare with \(baseName)", isOn: $comparing)
            } header: {
                Text("Preview")
            }

            Section("Style") {
                TextField("Name", text: $name)
                TextField("Description (optional)", text: $detail)
                if style == nil {
                    Picker("Start From", selection: Binding(
                        get: { draft.activeStyleId },
                        set: { newId in
                            if let definition = LyricStyleLibrary.definition(for: newId) {
                                draft = definition.style
                            }
                        }
                    )) {
                        ForEach(LyricStyleLibrary.builtIns) { definition in
                            Text(definition.name).tag(definition.id)
                        }
                    }
                }
            }

            Section("Customize") {
                ForEach(LyricEditorSection.all) { section in
                    Button {
                        editingSection = section
                    } label: {
                        Label(section.title, systemImage: section.icon)
                            .foregroundStyle(AppTheme.primaryText)
                    }
                }
            }

            Section {
                Button {
                    applyDraft()
                } label: {
                    Label(style == nil ? "Save & Apply" : "Save Changes", systemImage: "checkmark.circle.fill")
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty && style == nil)

                if let existing = style {
                    ShareLink(item: exportData(for: existing), preview: SharePreview(existing.name)) {
                        Label("Export Style", systemImage: "square.and.arrow.up")
                    }
                }

                Button(role: .destructive) {
                    draft = LyricCustomization()
                } label: {
                    Label("Reset to Default", systemImage: "arrow.counterclockwise")
                }

                Button(role: .cancel) {
                    dismiss()
                } label: {
                    Label("Discard Changes", systemImage: "xmark.circle")
                }
            }
        }
        .navigationTitle(style == nil ? "New Style" : "Edit Style")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingSection) { section in
            LyricDraftSectionEditor(section: section, style: $draft)
        }
    }

    private var baseStyle: LyricCustomization? {
        if let style { return style.style }
        return LyricStyleLibrary.definition(for: draft.activeStyleId)?.style
    }

    private var baseName: String {
        if let style { return "Saved \(style.name)" }
        return LyricStyleLibrary.name(for: draft.activeStyleId)
    }

    private func exportData(for existing: CustomLyricStyle) -> Data {
        var payload = existing
        payload.style = draft.sanitized()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(payload)) ?? Data()
    }

    private func applyDraft() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = draft
        next.sanitize()
        if let existing = style {
            store.updateCustomStyle(id: existing.id, style: next)
            if let updated = store.customStyles.first(where: { $0.id == existing.id }) {
                store.applyCustomStyle(updated)
            }
        } else {
            let created = store.saveAsCustomStyle(name: trimmed.isEmpty ? "My Style" : trimmed, detail: detail)
            store.updateCustomStyle(id: created.id, style: next)
            if let updated = store.customStyles.first(where: { $0.id == created.id }) {
                store.applyCustomStyle(updated)
            }
        }
        Haptics.notification(.success)
        dismiss()
    }
}
