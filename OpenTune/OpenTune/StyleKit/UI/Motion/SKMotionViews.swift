import SwiftUI

// MARK: - Motion & animations

struct SKMotionCustomizationView: View {
    private var manager: SKStyleManager { .shared }
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var motion: Binding<SKMotionStyle> {
        Binding(
            get: { manager.resolved.motion },
            set: { v in manager.editCategory(.motion) { $0.motion = v } }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .motion) {
            if systemReduceMotion {
                Section {
                    Label("Reduce Motion is on for this device — decorative animation is minimized no matter what is set here.", systemImage: "accessibility")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            Section("Preset") {
                ForEach(SKMotionPreset.allCases) { preset in
                    HStack {
                        Text(preset.displayName)
                        Spacer()
                        if motion.wrappedValue.preset == preset {
                            Image(systemName: "checkmark")
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        SKHapticsEngine.shared.perform(.styleSelection)
                        motion.wrappedValue.preset = preset
                    }
                }
            }

            Section("Timing") {
                SKSliderRow(title: "Speed", value: motion.speedMultiplier, range: 0.25...3)
                SKSliderRow(title: "Transition Length", value: motion.transitionDuration, range: 0.25...3)
                SKSliderRow(title: "Spring Response", value: motion.springResponse, range: 0.1...1.2)
                SKSliderRow(title: "Spring Damping", value: motion.springDamping, range: 0.3...1)
                SKSliderRow(title: "Gesture Response", value: motion.gestureResponse, range: 0.5...2)
            }

            Section("Surfaces") {
                Toggle("Sheet Transitions", isOn: motion.sheetTransitions)
                Toggle("Player Presentation", isOn: motion.playerPresentation)
                Toggle("Artwork Transitions", isOn: motion.artworkTransitions)
                Toggle("Lyrics Transitions", isOn: motion.lyricsTransitions)
                Toggle("Card Animations", isOn: motion.cardAnimations)
                Toggle("Button Feedback", isOn: motion.buttonFeedback)
                Toggle("Navigation Transitions", isOn: motion.navigationTransitions)
                Toggle("List Insertion", isOn: motion.listInsertion)
                Toggle("Scroll Effects", isOn: motion.scrollEffects)
                Toggle("Background Motion", isOn: motion.backgroundMotion)
                Toggle("Shared Element Transitions", isOn: motion.matchedGeometry)
            }
            .tint(AppTheme.accent)

            Section("Limits") {
                SKSliderRow(title: "Parallax Intensity", value: motion.parallaxIntensity, range: 0...1)
                Toggle("Reduced Animation Mode", isOn: motion.reducedAnimationMode)
                Toggle("Disable Optional Animations", isOn: motion.disableOptionalAnimations)
            }
            .tint(AppTheme.accent)
        }
    }
}

// MARK: - Shaders & effects

struct SKShaderCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    @State private var showAddLayer = false
    @State private var previewSeed = UUID()

    private var effects: Binding<SKEffectsStyle> {
        Binding(
            get: { manager.resolved.effects },
            set: { v in manager.editCategory(.effects) { $0.effects = v } }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .effects) {
            Section {
                effectsPreview
                    .frame(height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

                HStack {
                    Text("Quality Budget")
                    Spacer()
                    Text("\(Int(SKPerformanceEngine.shared.qualityBudget * 100))%")
                        .foregroundStyle(AppTheme.subtle)
                }
                SKSliderRow(title: "Style Quality Cap", value: effects.qualityCap, range: 0.3...1)
                Toggle("Audio-Reactive Layers", isOn: effects.audioReactiveEnabled)
                    .tint(AppTheme.accent)
            }

            Section {
                ForEach(effects.wrappedValue.layers) { layer in
                    NavigationLink {
                        SKEffectLayerEditor(layer: layerBinding(for: layer.id))
                    } label: {
                        HStack {
                            Image(systemName: layer.enabled ? "sparkles" : "sparkle")
                                .foregroundStyle(layer.enabled ? AppTheme.accent : AppTheme.subtle)
                            Text(layer.effect.displayName)
                            Spacer()
                            if !layer.effect.isSwiftUIRenderable {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .help("Not renderable on this device — skipped at render time")
                            }
                            Text("\(Int(layer.intensity * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }
                .onDelete { indexSet in
                    var layers = effects.wrappedValue.layers
                    layers.remove(atOffsets: indexSet)
                    effects.wrappedValue.layers = layers
                }
                .onMove { from, to in
                    var layers = effects.wrappedValue.layers
                    layers.move(fromOffsets: from, toOffset: to)
                    effects.wrappedValue.layers = layers
                }

                Button {
                    showAddLayer = true
                } label: {
                    Label("Add Effect Layer", systemImage: "plus")
                }
                .disabled(effects.wrappedValue.layers.count >= SKEffectsStyle.maxLayers)
            } header: {
                Text("Pipeline (\(effects.wrappedValue.layers.count)/\(SKEffectsStyle.maxLayers))")
            } footer: {
                let unsupported = SKVisualEffectsEngine.shared.unsupportedLayerIDs
                if !unsupported.isEmpty {
                    Text("Layers the current device can't render are skipped: \(unsupported.map(\.displayName).joined(separator: ", ")).")
                } else {
                    Text("Layers render top-to-bottom in the order shown. Reorder to change how effects composite.")
                }
            }
        }
        .sheet(isPresented: $showAddLayer) {
            NavigationStack {
                List(SKEffectID.allCases) { effect in
                    Button {
                        addLayer(effect)
                    } label: {
                        HStack {
                            Text(effect.displayName)
                            Spacer()
                            if !effect.isSwiftUIRenderable {
                                Text("Limited")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    .disabled(effects.wrappedValue.layers.contains { $0.effect == effect })
                }
                .navigationTitle("Add Effect")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showAddLayer = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var effectsPreview: some View {
        SKVisualEffectsEngine.shared.render(
            content: AnyView(
                ZStack {
                    LinearGradient(colors: [AppTheme.accent.opacity(0.5), .purple.opacity(0.4), Color(white: 0.08)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: 44, weight: .bold))
                        .foregroundStyle(.white)
                }
            ),
            quality: SKPerformanceEngine.shared.qualityBudget
        )
        .id(previewSeed)
    }

    private func layerBinding(for id: String) -> Binding<SKEffectLayer> {
        Binding(
            get: {
                effects.wrappedValue.layers.first { $0.id == id } ?? SKEffectLayer(effect: .bloom)
            },
            set: { value in
                var layers = effects.wrappedValue.layers
                if let index = layers.firstIndex(where: { $0.id == id }) {
                    layers[index] = value
                    effects.wrappedValue.layers = layers
                }
            }
        )
    }

    private func addLayer(_ effect: SKEffectID) {
        var layers = effects.wrappedValue.layers
        guard layers.count < SKEffectsStyle.maxLayers else { return }
        layers.append(SKEffectLayer(effect: effect))
        effects.wrappedValue.layers = layers
        previewSeed = UUID()
        showAddLayer = false
        SKHapticsEngine.shared.perform(.styleSelection)
    }
}

private struct SKEffectLayerEditor: View {
    @Binding var layer: SKEffectLayer

    var body: some View {
        List {
            Section {
                Toggle("Enabled", isOn: $layer.enabled)
                    .tint(AppTheme.accent)
            }
            Section("Parameters") {
                SKSliderRow(title: "Intensity", value: $layer.intensity, range: 0...1)
                SKSliderRow(title: "Speed", value: $layer.speed, range: 0...3)
                SKSliderRow(title: "Opacity", value: $layer.opacity, range: 0...1)
                SKSliderRow(title: "Scale", value: $layer.scale, range: 0.2...3)
                SKSliderRow(title: "Frequency", value: $layer.frequency, range: 0.1...4)
                SKSliderRow(title: "Quality Requirement", value: $layer.quality, range: 0...1)
                ColorPicker("Tint", selection: Binding(
                    get: { SKColorParser.color(from: layer.colorHex ?? "#4EF3FF") },
                    set: { layer.colorHex = SKColorParser.hexString(from: $0) }
                ), supportsOpacity: false)
                if layer.colorHex != nil {
                    Button("Clear Tint") { layer.colorHex = nil }
                }
            }
        }
        .navigationTitle(layer.effect.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Haptics

struct SKHapticsCustomizationView: View {
    private var manager: SKStyleManager { .shared }

    private var haptics: Binding<SKHapticsStyle> {
        Binding(
            get: { manager.resolved.haptics },
            set: { v in manager.editCategory(.haptics) { $0.haptics = v } }
        )
    }

    var body: some View {
        SKCategoryScreen(category: .haptics) {
            if !SKCompatibilityEngine.shared.supportsHapticEngine {
                Section {
                    Label("This device has no haptic engine — settings are saved but nothing will play.", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            Section {
                Toggle("Haptics", isOn: haptics.globalEnabled)
                    .tint(AppTheme.accent)
                Picker("Preset", selection: haptics.preset) {
                    ForEach(SKHapticsPreset.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                SKSliderRow(title: "Strength", value: haptics.intensity, range: 0.2...1.5)
                SKSliderRow(title: "Sharpness", value: haptics.sharpness, range: 0...1)
                Button {
                    SKHapticsEngine.shared.perform(.button, style: .medium)
                } label: {
                    Label("Test Feedback", systemImage: "hand.tap")
                }
            }

            Section("Actions") {
                ForEach(SKHapticAction.allCases) { action in
                    Toggle(action.displayName, isOn: Binding(
                        get: { !haptics.wrappedValue.disabledActions.contains(action) },
                        set: { enabled in
                            var disabled = haptics.wrappedValue.disabledActions
                            if enabled { disabled.removeAll { $0 == action } } else if !disabled.contains(action) { disabled.append(action) }
                            haptics.wrappedValue.disabledActions = disabled
                        }
                    ))
                }
            }
            .tint(AppTheme.accent)

            Section("Custom Sequences") {
                ForEach(SKHapticAction.allCases) { action in
                    if let sequence = haptics.wrappedValue.customSequences[action], !sequence.isEmpty {
                        HStack {
                            Text(action.displayName)
                            Spacer()
                            Text("\(sequence.count) events")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                            Button {
                                SKHapticsEngine.shared.perform(action)
                            } label: {
                                Image(systemName: "play.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(AppTheme.accent)
                        }
                    }
                }
                NavigationLink {
                    SKHapticSequenceBuilder()
                } label: {
                    Label("Build a Sequence…", systemImage: "waveform.path")
                }
            }
        }
    }
}

/// Sequence builder: declarative events only (delay + kind + intensity), the
/// same shape the validation engine accepts on import.
private struct SKHapticSequenceBuilder: View {
    @State private var action: SKHapticAction = .button
    @State private var events: [SKHapticEvent] = [SKHapticEvent()]

    private let kinds = ["impact", "selection", "success", "warning", "error"]

    var body: some View {
        List {
            Section {
                Picker("Action", selection: $action) {
                    ForEach(SKHapticAction.allCases) { a in
                        Text(a.displayName).tag(a)
                    }
                }
            }
            Section("Events") {
                ForEach(Array(events.enumerated()), id: \.offset) { index, _ in
                    VStack(spacing: 8) {
                        Picker("Kind", selection: $events[index].kind) {
                            ForEach(kinds, id: \.self) { kind in
                                Text(kind.capitalized).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        SKSliderRow(title: "Delay", value: $events[index].delay, range: 0...1.5, format: "%.2f s")
                        SKSliderRow(title: "Intensity", value: $events[index].intensity, range: 0.2...1.5)
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { events.remove(atOffsets: $0) }
                Button("Add Event") { events.append(SKHapticEvent()) }
                    .disabled(events.count >= 8)
            }
            Section {
                Button {
                    SKStyleManager.shared.editCategory(.haptics) {
                        $0.haptics.customSequences[action] = events
                    }
                    SKHapticsEngine.shared.perform(action)
                } label: {
                    Label("Save & Play", systemImage: "checkmark.circle")
                }
                Button("Clear Sequence for This Action", role: .destructive) {
                    SKStyleManager.shared.editCategory(.haptics) {
                        $0.haptics.customSequences[action] = nil
                    }
                }
            }
        }
        .navigationTitle("Haptic Sequence")
        .navigationBarTitleDisplayMode(.inline)
    }
}
