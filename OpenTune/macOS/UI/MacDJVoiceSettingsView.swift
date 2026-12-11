import OpenTuneCore
import SwiftUI

struct MacDJVoiceSettingsView: View {
    @ObservedObject private var profileManager = DJVoiceProfileManager.shared

    @AppStorage("djvoice.enabled") private var djVoiceEnabled = true
    @AppStorage("djvoice.useVoiceModel") private var useVoiceModel = false
    @AppStorage("djvoice.automaticFallback") private var automaticFallback = true

    @State private var languageFilter = ""
    @State private var instructionsDraft = ""
    @State private var instructionsCommitTask: Task<Void, Never>?

    private var profile: DJVoiceProfile { profileManager.activeProfile }

    private var catalog: [DJVoiceCatalogEntry] { DJVoiceCatalog.all }

    private var languages: [String] {
        DJVoiceCatalog.languages
    }

    private var filteredVoices: [DJVoiceCatalogEntry] {
        catalog.filter { languageFilter.isEmpty || $0.language == languageFilter }
    }

    var body: some View {
        Form {
            Section("DJ Voice") {
                Toggle("DJ Voice", isOn: $djVoiceEnabled)
                Text(djVoiceEnabled
                    ? "The DJ speaks between songs using the voice below."
                    : "The DJ still picks music, but does not speak.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Language", selection: $languageFilter) {
                    Text("All Languages").tag("")
                    ForEach(languages, id: \.self) { language in
                        Text(DJVoiceCatalogEntry.languageDisplayName(for: language)).tag(language)
                    }
                }
                if profile.engine == .listenify {
                    Picker("Voice", selection: voiceBinding) {
                        ForEach(ListenifyVoiceCatalog.fallbackVoices) { voice in
                            Text(voice.title).tag(voice.id)
                        }
                    }
                } else {
                    Picker("Voice", selection: voiceBinding) {
                        ForEach(filteredVoices) { voice in
                            Text(voice.displayName).tag(voice.id)
                        }
                    }
                }
                Picker("Voice Engine", selection: engineBinding) {
                    ForEach([DJVoiceEngineKind.listenify, .kokoroCoreML], id: \.self) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Voice")
            } footer: {
                if profile.engine.usesNeuralModel {
                    Text("The neural voice needs the voice model. Until it is available on this Mac, the DJ speaks with Listenify.")
                } else {
                    Text("The DJ speaks with Listenify voices generated online. If you're offline it falls back to the system voice.")
                }
            }

            Section("Personality") {
                Picker("Personality", selection: binding(\.personality)) {
                    ForEach(DJPersonality.allCases, id: \.self) { personality in
                        Text(personality.title).tag(personality)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Custom Instructions")
                        Spacer()
                        Text("\(instructionsDraft.count)/1000")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    TextEditor(text: $instructionsDraft)
                        .frame(minHeight: 90)
                        .onChange(of: instructionsDraft) { _, newValue in
                            if newValue.count > 1000 {
                                instructionsDraft = String(newValue.prefix(1000))
                                return
                            }
                            instructionsCommitTask?.cancel()
                            instructionsCommitTask = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(0.6))
                                guard !Task.isCancelled else { return }
                                profileManager.updateActiveProfile { $0.customInstructions = instructionsDraft }
                            }
                        }
                }
            }

            Section("Speech") {
                HStack {
                    Text("Speaking Speed")
                    Spacer()
                    Text("\(profile.speechRate, format: .number.precision(.fractionLength(2)))×")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Slider(value: binding(\.speechRate), in: 0.5...2.0, step: 0.05)
                        .frame(width: 180)
                        .accessibilityLabel("Speaking speed")
                }
                HStack {
                    Text("Pitch")
                    Spacer()
                    Text(pitchText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Slider(value: processingBinding(\.pitchSemitones), in: -12...12, step: 1)
                        .frame(width: 180)
                        .accessibilityLabel("Pitch")
                }
            }

            Section("Commentary") {
                Picker("How Often", selection: binding(\.commentaryFrequency)) {
                    ForEach(DJCommentaryFrequency.allCases, id: \.self) { frequency in
                        Text(frequency.title).tag(frequency)
                    }
                }
                Picker("Commentary Length", selection: binding(\.commentaryLength)) {
                    ForEach(DJCommentaryLength.allCases, id: \.self) { length in
                        Text(length.title).tag(length)
                    }
                }
                ForEach(DJCommentaryCategory.allCases, id: \.self) { category in
                    Toggle(category.title, isOn: categoryBinding(category))
                }
                Toggle("Speak Before Songs", isOn: binding(\.speakBeforeSongs))
                Toggle("Speak Between Songs", isOn: binding(\.speakBetweenSongs))
                Toggle("Speak Over Intros", isOn: binding(\.speakOverIntros))
                Toggle("Session Greeting", isOn: binding(\.sessionGreeting))
                Toggle("Session Summary", isOn: binding(\.sessionSummary))
            }

            Section("Audio") {
                audioSliderRow("Voice Volume", value: binding(\.voiceVolume), text: "\(Int(profile.voiceVolume * 100))%")
                audioSliderRow("Music Ducking", value: binding(\.ducking), text: "\(Int(profile.ducking * 100))%")
                audioSliderRow("Duck Fade-In", value: binding(\.duckFadeIn), range: 0.1...3.0, step: 0.1, text: String(format: "%.1fs", profile.duckFadeIn))
                audioSliderRow("Restore Duration", value: binding(\.restoreDuration), range: 0.5...5.0, step: 0.1, text: String(format: "%.1fs", profile.restoreDuration))
                Picker("Processing Preset", selection: presetBinding) {
                    ForEach(DJVoiceProcessingPreset.allCases, id: \.self) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                Toggle("Normalize Volume", isOn: processingBinding(\.normalizationEnabled))
                if profile.processingPreset == .custom {
                    audioSliderRow("Gain", value: processingBinding(\.gainDb), range: -12...12, step: 0.5, text: String(format: "%.1f dB", profile.processing.gainDb))
                    audioSliderRow("Low EQ", value: processingBinding(\.eqLowDb), range: -12...12, step: 0.5, text: String(format: "%.1f dB", profile.processing.eqLowDb))
                    audioSliderRow("Mid EQ", value: processingBinding(\.eqMidDb), range: -12...12, step: 0.5, text: String(format: "%.1f dB", profile.processing.eqMidDb))
                    audioSliderRow("High EQ", value: processingBinding(\.eqHighDb), range: -12...12, step: 0.5, text: String(format: "%.1f dB", profile.processing.eqHighDb))
                    audioSliderRow("Compression", value: processingBinding(\.compressionRatio), range: 1...20, step: 0.5, text: String(format: "%.1f:1", profile.processing.compressionRatio))
                    audioSliderRow("Reverb", value: processingBinding(\.reverbMix), range: 0...1, step: 0.05, text: "\(Int(profile.processing.reverbMix * 100))%")
                    Toggle("Radio Style", isOn: processingBinding(\.radioStyle))
                } else {
                    Button("Customize Processing") {
                        profileManager.updateActiveProfile { $0.processingPreset = .custom }
                    }
                }
            }

            Section("Profiles") {
                Picker("Current Profile", selection: Binding(
                    get: { profileManager.activeProfile.id },
                    set: { id in profileManager.selectProfile(id) }
                )) {
                    ForEach(profileManager.profiles, id: \.id) { listed in
                        Text(listed.name).tag(listed.id)
                    }
                }
                Button("Reset Active Profile to Defaults", role: .destructive) {
                    profileManager.resetToDefaults()
                }
            }

            Section("Model") {
                Toggle("Use Voice Model for DJ", isOn: $useVoiceModel)
                Toggle("Automatic Fallback", isOn: $automaticFallback)
                Text("The voice model is optional and downloaded on demand. Without it the DJ speaks with Listenify — DJ is never broken without the model. Download progress and removal are not available in this Mac pane.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("DJ Voice")
        .onAppear {
            instructionsDraft = profile.customInstructions
        }
        .onChange(of: profile.customInstructions) { _, newValue in
            if instructionsDraft != newValue { instructionsDraft = newValue }
        }
    }

    private var engineBinding: Binding<DJVoiceEngineKind> {
        Binding(
            get: { profileManager.activeProfile.engine == .kokoroMLX ? .kokoroCoreML : profileManager.activeProfile.engine },
            set: { engine in
                profileManager.updateActiveProfile { profile in
                    profile.engine = engine
                    let listenifyVoice = DJVoiceCatalog.isListenifyVoiceId(profile.voiceId)
                    if engine == .listenify, !listenifyVoice {
                        profile.voiceId = DJVoiceCatalog.listenifyDefaultVoiceId
                    } else if engine.usesNeuralModel, listenifyVoice {
                        profile.voiceId = DJVoiceCatalog.defaultVoiceId
                    }
                }
            }
        )
    }

    private var voiceBinding: Binding<String> {
        Binding(
            get: { profileManager.activeProfile.voiceId },
            set: { voiceId in
                profileManager.updateActiveProfile { $0.voiceId = voiceId }
                profileManager.recordVoiceUse(voiceId)
            }
        )
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<DJVoiceProfile, Value>) -> Binding<Value> {
        Binding(
            get: { profileManager.activeProfile[keyPath: keyPath] },
            set: { newValue in
                profileManager.updateActiveProfile { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func processingBinding<Value>(_ keyPath: WritableKeyPath<DJVoiceProcessingConfig, Value>) -> Binding<Value> {
        Binding(
            get: { profileManager.activeProfile.processing[keyPath: keyPath] },
            set: { newValue in
                profileManager.updateActiveProfile {
                    $0.processing[keyPath: keyPath] = newValue
                    $0.processingPreset = .custom
                }
            }
        )
    }

    private var presetBinding: Binding<DJVoiceProcessingPreset> {
        Binding(
            get: { profileManager.activeProfile.processingPreset },
            set: { preset in
                profileManager.updateActiveProfile {
                    $0.processingPreset = preset
                    if let config = preset.config() { $0.processing = config }
                }
            }
        )
    }

    private func categoryBinding(_ category: DJCommentaryCategory) -> Binding<Bool> {
        Binding(
            get: { profileManager.activeProfile.enabledCategories.contains(category) },
            set: { enabled in
                profileManager.updateActiveProfile {
                    if enabled {
                        $0.enabledCategories.insert(category)
                    } else {
                        $0.enabledCategories.remove(category)
                    }
                }
            }
        )
    }

    private var pitchText: String {
        let semitones = profile.processing.pitchSemitones
        if semitones == 0 { return "Natural" }
        return semitones > 0 ? "+\(Int(semitones)) semitones" : "\(Int(semitones)) semitones"
    }

    private func audioSliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double> = 0...1,
        step: Double = 0.05,
        text: String
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(text)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Slider(value: value, in: range, step: step)
                .frame(width: 180)
                .accessibilityLabel(title)
        }
    }
}
