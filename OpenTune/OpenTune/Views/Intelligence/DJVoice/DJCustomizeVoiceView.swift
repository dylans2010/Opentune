import OpenTuneCore
import SwiftUI

struct DJCustomizeVoiceView: View {
    @ObservedObject private var profileManager = DJVoiceProfileManager.shared
    @ObservedObject private var voiceManager = DJVoiceManager.shared
    @ObservedObject private var coordinator = DJVoicePlaybackCoordinator.shared

    @AppStorage("djvoice.enabled") private var djVoiceEnabled = true
    @AppStorage("djvoice.useVoiceModel") private var useVoiceModel = false
    @AppStorage("djvoice.automaticFallback") private var automaticFallback = true

    @State private var showingVoiceSelection = false
    @State private var showingProfiles = false
    @State private var showingPreview = false
    @State private var confirmingRemoveModel = false
    @State private var confirmingReset = false
    @State private var confirmingClearCache = false
    @State private var instructionsDraft = ""
    @State private var instructionsCommitTask: Task<Void, Never>?
    @State private var commentaryExpanded = false
    @State private var audioExpanded = false
    @State private var profilesExpanded = false
    @State private var modelExpanded = false
    @State private var playbackExpanded = false
    @State private var temporaryCacheBytes: Int64 = 0
    @AppStorage("djvoice.narrationCaptions") private var narrationCaptions = true
    @AppStorage("djvoice.voiceVisualization") private var voiceVisualization = true
    @AppStorage("djvoice.cellularPreparation") private var cellularPreparation = true
    @ObservedObject private var privacyController = AXPrivacyController.shared

    private var profile: DJVoiceProfile { profileManager.activeProfile }

    private var catalog: [DJVoiceCatalogEntry] { DJVoiceCatalog.all }

    private var listenifyVoiceSelected: Bool {
        DJVoiceCatalog.isListenifyVoiceId(profile.voiceId)
    }

    private var selectedVoice: DJVoiceCatalogEntry? {
        DJVoiceCatalog.entry(for: profile.voiceId)
    }

    private var selectedVoiceName: String {
        if listenifyVoiceSelected {
            return ListenifyVoiceService.shared.displayName(for: profile.voiceId)
        }
        return selectedVoice?.displayName ?? profile.voiceId
    }

    private var isModelInstalled: Bool {
        if case .installed = voiceManager.modelStatus { return true }
        return false
    }

    private var isModelDownloading: Bool {
        if case .downloading = voiceManager.modelStatus { return true }
        return false
    }

    private var isModelUnavailable: Bool {
        if case .unavailable = voiceManager.modelStatus { return true }
        return false
    }

    private var availableEngines: [DJVoiceEngineKind] {
        voiceManager.availableEngines.isEmpty ? [.listenify] : voiceManager.availableEngines
    }

    private var neuralEngineSelected: Bool {
        profile.engine.usesNeuralModel
    }

    var body: some View {
        Form {
            djVoiceSection
            voiceSection
            personalitySection
            speechSection
            commentarySection
            audioSection
            playbackSection
            profilesSection
            modelSection
        }
        .navigationTitle("Customize Voice")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            instructionsDraft = profile.customInstructions
        }
        .onChange(of: profile.customInstructions) { _, newValue in
            if instructionsDraft != newValue { instructionsDraft = newValue }
        }
        .sheet(isPresented: $showingVoiceSelection) {
            NavigationStack {
                if profile.engine == .listenify {
                    ListenifyVoiceSelectionView()
                } else {
                    DJVoiceSelectionView()
                }
            }
        }
        .sheet(isPresented: $showingProfiles) {
            NavigationStack { DJVoiceProfilesView() }
        }
        .sheet(isPresented: $showingPreview) {
            NavigationStack { DJVoicePreviewView() }
        }
        .confirmationDialog(
            "Remove Voice Model?",
            isPresented: $confirmingRemoveModel,
            titleVisibility: .visible
        ) {
            Button("Remove Model", role: .destructive) {
                voiceManager.removeModel()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The downloaded voice model is deleted from this device. DJ keeps working with the system voice, and you can download the model again any time.")
        }
        .confirmationDialog(
            "Clear DJ Temporary Cache?",
            isPresented: $confirmingClearCache,
            titleVisibility: .visible
        ) {
            Button("Clear Cache", role: .destructive) {
                Task {
                    await AXTemporaryCacheManager.shared.clearCache()
                    await DJVoiceCacheManager().clear()
                    temporaryCacheBytes = 0
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pre-loaded songs and narration are removed. Your downloaded music and DJ preferences are kept.")
        }
        .confirmationDialog(
            "Reset Active Profile?",
            isPresented: $confirmingReset,
            titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) {
                profileManager.resetToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The active profile's voice, personality, speech, commentary and audio settings return to their defaults.")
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

    private var paceBinding: Binding<Double> {
        Binding(
            get: {
                let rate = profileManager.activeProfile.speechRate
                if abs(rate - 0.85) < 0.03 { return 0.85 }
                if abs(rate - 1.3) < 0.03 { return 1.3 }
                return 1.0
            },
            set: { newValue in
                profileManager.updateActiveProfile { $0.speechRate = newValue }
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

    private var djVoiceSection: some View {
        Section {
            Toggle("DJ Voice", isOn: $djVoiceEnabled)
        } footer: {
            Text(djVoiceEnabled
                ? "The DJ speaks between songs using the voice below."
                : "The DJ still picks music, but does not speak. Turn DJ Voice back on to hear commentary again.")
        }
    }

    private var voiceSection: some View {
        Section("Voice") {
            Picker("Voice Engine", selection: engineBinding) {
                ForEach(availableEngines, id: \.self) { engine in
                    Text(engine.displayName).tag(engine)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Voice engine")

            Button {
                showingVoiceSelection = true
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedVoiceName)
                            .foregroundStyle(AppTheme.primaryText)
                        Text(voiceSubtitle)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose a voice, currently \(selectedVoiceName)")

            Button {
                showingPreview = true
            } label: {
                Label("Preview Voice", systemImage: "play.fill")
            }
            .disabled(!djVoiceEnabled)
            .accessibilityLabel("Preview voice")
        } footer: {
            if neuralEngineSelected && !isModelInstalled {
                Text(useVoiceModel
                    ? "The voice model is not downloaded yet, so the DJ speaks with Listenify until the download finishes."
                    : "The neural voice needs the voice model. Turn on “Use Voice Model for DJ” below to download it — until then the DJ speaks with Listenify.")
            } else if profile.engine == .listenify {
                Text("The DJ speaks with Listenify voices generated online. If you're offline it falls back to the system voice.")
            }
        }
    }

    private var voiceSubtitle: String {
        if listenifyVoiceSelected {
            let voice = ListenifyVoiceService.shared.voice(for: profile.voiceId)
            var seen = Set<String>()
            let names = (voice?.languages ?? [])
                .map(ListenifyVoiceCatalog.normalizedLanguageCode)
                .filter { seen.insert($0).inserted }
                .map(ListenifyVoiceCatalog.languageDisplayName)
            return names.isEmpty
                ? DJVoiceCatalogEntry.languageDisplayName(for: profile.language)
                : names.prefix(3).joined(separator: " · ")
        }
        guard let voice = selectedVoice else {
            return DJVoiceCatalogEntry.languageDisplayName(for: profile.language)
        }
        var parts = [DJVoiceCatalogEntry.languageDisplayName(for: voice.language)]
        if let accent = voice.accent { parts.append(accent.title) }
        return parts.joined(separator: " · ")
    }

    private var personalitySection: some View {
        Section("Personality") {
            Picker("Personality", selection: binding(\.personality)) {
                ForEach(DJPersonality.allCases, id: \.self) { personality in
                    Text(personality.title).tag(personality)
                }
            }
            .pickerStyle(.menu)

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Custom Instructions")
                    Spacer(minLength: 0)
                    Text("\(instructionsDraft.count)/1000")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                        .accessibilityLabel("\(instructionsDraft.count) of 1000 characters")
                }
                TextEditor(text: $instructionsDraft)
                    .frame(minHeight: 110)
                    .accessibilityLabel("Custom instructions for the DJ voice")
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
        } footer: {
            Text("Personality, your instructions, and commentary length below are what shape how the DJ sounds. There are no separate energy or enthusiasm sliders — they have no backing setting.")
        }
    }

    private var speechLanguages: [String] {
        var seen = Set(DJVoiceCatalog.languages)
        var languages = DJVoiceCatalog.languages
        for language in ListenifyVoiceService.shared.catalog.flatMap(\.languages) where seen.insert(language).inserted {
            languages.append(language)
        }
        if !languages.contains(profile.language) { languages.append(profile.language) }
        return languages.sorted {
            DJVoiceCatalogEntry.languageDisplayName(for: $0)
                .localizedCaseInsensitiveCompare(DJVoiceCatalogEntry.languageDisplayName(for: $1)) == .orderedAscending
        }
    }

    private var speechSection: some View {
        Section("Speech") {
            Picker("Language", selection: binding(\.language)) {
                ForEach(speechLanguages, id: \.self) { language in
                    Text(DJVoiceCatalogEntry.languageDisplayName(for: language)).tag(language)
                }
            }
            .pickerStyle(.menu)
            .accessibilityLabel("DJ narration language")

            Picker("Pace", selection: paceBinding) {
                Text("Relaxed").tag(0.85)
                Text("Natural").tag(1.0)
                Text("Brisk").tag(1.3)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Speaking pace")

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Speaking Speed")
                    Spacer(minLength: 0)
                    Text("\(profile.speechRate, format: .number.precision(.fractionLength(2)))×")
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                        .accessibilityHidden(true)
                }
                Slider(value: binding(\.speechRate), in: 0.5...2.0, step: 0.05)
                    .tint(AppTheme.accent)
                    .accessibilityLabel("Speaking speed")
                    .accessibilityValue("\(profile.speechRate, format: .number.precision(.fractionLength(2))) times")
            }

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Pitch")
                    Spacer(minLength: 0)
                    Text(pitchText)
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                        .accessibilityHidden(true)
                }
                Slider(value: processingBinding(\.pitchSemitones), in: -12...12, step: 1)
                    .tint(AppTheme.accent)
                    .accessibilityLabel("Pitch")
                    .accessibilityValue(pitchText)
            }
        }
    }

    private var pitchText: String {
        let semitones = profile.processing.pitchSemitones
        if semitones == 0 { return "Natural" }
        return semitones > 0 ? "+\(Int(semitones)) semitones" : "\(Int(semitones)) semitones"
    }

    private var commentarySection: some View {
        Section {
            DisclosureGroup(isExpanded: $commentaryExpanded) {
                commentaryContent
            } label: {
                Text("Commentary")
            }
        } footer: {
            Text("Commentary never talks over a song's vocals — it speaks before songs, between them, or over intros, as you allow here.")
        }
    }

    private var commentaryContent: some View {
        Group {
            Picker("How Often", selection: binding(\.commentaryFrequency)) {
                ForEach(DJCommentaryFrequency.allCases, id: \.self) { frequency in
                    Text(frequency.title).tag(frequency)
                }
            }
            .pickerStyle(.menu)

            Picker("Commentary Length", selection: binding(\.commentaryLength)) {
                ForEach(DJCommentaryLength.allCases, id: \.self) { length in
                    Text(length.title).tag(length)
                }
            }
            .pickerStyle(.menu)

            ForEach(DJCommentaryCategory.allCases, id: \.self) { category in
                Toggle(category.title, isOn: categoryBinding(category))
            }

            Toggle("Speak Before Songs", isOn: binding(\.speakBeforeSongs))
            Toggle("Speak Between Songs", isOn: binding(\.speakBetweenSongs))
            Toggle("Speak Over Intros", isOn: binding(\.speakOverIntros))
            Toggle("Session Greeting", isOn: binding(\.sessionGreeting))
            Toggle("Session Summary", isOn: binding(\.sessionSummary))
        }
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

    private var audioSection: some View {
        Section {
            DisclosureGroup(isExpanded: $audioExpanded) {
                audioContent
            } label: {
                Text("Audio")
            }
        } footer: {
            Text("Ducking lowers the music while the DJ speaks, then restores it over the restore duration. Customizing any processing value switches the preset to Custom.")
        }
    }

    private var audioContent: some View {
        Group {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Voice Volume")
                    Spacer(minLength: 0)
                    Text("\(Int(profile.voiceVolume * 100))%")
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                        .accessibilityHidden(true)
                }
                Slider(value: binding(\.voiceVolume), in: 0...1, step: 0.05)
                    .tint(AppTheme.accent)
                    .accessibilityLabel("Voice volume")
                    .accessibilityValue("\(Int(profile.voiceVolume * 100)) percent")
            }

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Music Ducking")
                    Spacer(minLength: 0)
                    Text("\(Int(profile.ducking * 100))%")
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                        .accessibilityHidden(true)
                }
                Slider(value: binding(\.ducking), in: 0...1, step: 0.05)
                    .tint(AppTheme.accent)
                    .accessibilityLabel("Music ducking")
                    .accessibilityValue("\(Int(profile.ducking * 100)) percent")
            }

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Duck Fade-In")
                    Spacer(minLength: 0)
                    Text("\(profile.duckFadeIn, format: .number.precision(.fractionLength(1)))s")
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                        .accessibilityHidden(true)
                }
                Slider(value: binding(\.duckFadeIn), in: 0.1...3.0, step: 0.1)
                    .tint(AppTheme.accent)
                    .accessibilityLabel("Duck fade-in")
                    .accessibilityValue("\(profile.duckFadeIn, format: .number.precision(.fractionLength(1))) seconds")
            }

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Text("Restore Duration")
                    Spacer(minLength: 0)
                    Text("\(profile.restoreDuration, format: .number.precision(.fractionLength(1)))s")
                        .foregroundStyle(AppTheme.subtle)
                        .monospacedDigit()
                        .accessibilityHidden(true)
                }
                Slider(value: binding(\.restoreDuration), in: 0.5...5.0, step: 0.1)
                    .tint(AppTheme.accent)
                    .accessibilityLabel("Restore duration")
                    .accessibilityValue("\(profile.restoreDuration, format: .number.precision(.fractionLength(1))) seconds")
            }

            Picker("Processing Preset", selection: presetBinding) {
                ForEach(DJVoiceProcessingPreset.allCases, id: \.self) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .pickerStyle(.menu)

            Toggle("Normalize Volume", isOn: processingBinding(\.normalizationEnabled))

            if profile.processingPreset == .custom {
                processingEditors
            } else {
                Button("Customize Processing") {
                    profileManager.updateActiveProfile { $0.processingPreset = .custom }
                }
            }
        }
    }

    private var processingEditors: some View {
        Group {
            processingSliderRow("Gain", value: processingBinding(\.gainDb), range: -12...12, text: "\(profile.processing.gainDb.formatted(.number.precision(.fractionLength(1)))) dB")
            processingSliderRow("Low EQ", value: processingBinding(\.eqLowDb), range: -12...12, text: "\(profile.processing.eqLowDb.formatted(.number.precision(.fractionLength(1)))) dB")
            processingSliderRow("Mid EQ", value: processingBinding(\.eqMidDb), range: -12...12, text: "\(profile.processing.eqMidDb.formatted(.number.precision(.fractionLength(1)))) dB")
            processingSliderRow("High EQ", value: processingBinding(\.eqHighDb), range: -12...12, text: "\(profile.processing.eqHighDb.formatted(.number.precision(.fractionLength(1)))) dB")
            processingSliderRow("Compression", value: processingBinding(\.compressionRatio), range: 1...20, step: 0.5, text: "\(profile.processing.compressionRatio.formatted(.number.precision(.fractionLength(1)))):1")
            processingSliderRow("Reverb", value: processingBinding(\.reverbMix), range: 0...1, text: "\(Int(profile.processing.reverbMix * 100))%")
            Toggle("Radio Style", isOn: processingBinding(\.radioStyle))
        }
    }

    private func processingSliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double = 0.5,
        text: String
    ) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack {
                Text(title)
                Spacer(minLength: 0)
                Text(text)
                    .foregroundStyle(AppTheme.subtle)
                    .monospacedDigit()
                    .accessibilityHidden(true)
            }
            Slider(value: value, in: range, step: step)
                .tint(AppTheme.accent)
                .accessibilityLabel(title)
                .accessibilityValue(text)
        }
    }

    private var profilesSection: some View {
        Section {
            DisclosureGroup(isExpanded: $profilesExpanded) {
                profilesContent
            } label: {
                Text("Profiles")
            }
        } footer: {
            Text("Profiles hold a voice, personality, speech, commentary and audio setup together. Built-in presets are listed alongside profiles you create.")
        }
    }

    private var playbackSection: some View {
        Section {
            DisclosureGroup(isExpanded: $playbackExpanded) {
                Toggle("Narration Captions", isOn: $narrationCaptions)
                Toggle("Speaking Visualization", isOn: $voiceVisualization)
                Toggle("Private DJ Sessions", isOn: privacyBinding)
                Toggle("Prepare Tracks on Cellular", isOn: $cellularPreparation)
                LabeledContent("Temporary Cache", value: temporaryCacheBytes.formatted(.byteCount(style: .file)))
                Button("Clear DJ Temporary Cache", role: .destructive) {
                    confirmingClearCache = true
                }
            } label: {
                Text("Playback & Cache")
            }
        } footer: {
            Text("Private sessions stop the DJ from learning from this listening — nothing is saved to Music Memory or personalization. The temporary cache pre-loads upcoming songs and narration so the next track starts instantly; it is separate from your downloads.")
        }
        .task(id: playbackExpanded) {
            guard playbackExpanded else { return }
            let sessionBytes = await AXTemporaryCacheManager.shared.storageBytes()
            let voiceBytes = await DJVoiceCacheManager().storageBytes()
            temporaryCacheBytes = sessionBytes + voiceBytes
        }
    }

    private var privacyBinding: Binding<Bool> {
        Binding(
            get: { privacyController.isPrivateSessionEnabled },
            set: { privacyController.isPrivateSessionEnabled = $0 }
        )
    }

    private var profilesContent: some View {
        Group {
            Picker("Current Profile", selection: Binding(
                get: { profileManager.activeProfile.id },
                set: { id in profileManager.selectProfile(id) }
            )) {
                ForEach(profileManager.profiles, id: \.id) { listed in
                    Text(listed.name).tag(listed.id)
                }
            }
            .pickerStyle(.menu)

            Button {
                showingProfiles = true
            } label: {
                Label("Manage Profiles", systemImage: "person.2")
            }

            Button("Reset Active Profile to Defaults", role: .destructive) {
                confirmingReset = true
            }
        }
    }

    private var modelSection: some View {
        Section {
            DisclosureGroup(isExpanded: $modelExpanded) {
                modelContent
            } label: {
                Text("Model")
            }
        } footer: {
            Text("The voice model is optional and downloaded on demand. Without it the DJ speaks with Listenify — DJ is never broken without the model. Turning the model off does not delete the download; removal is the separate action above. Automatic fallback switches to the system voice whenever a voice engine is unavailable.")
        }
    }

    private var modelContent: some View {
        Group {
            Toggle("Use Voice Model for DJ", isOn: $useVoiceModel)
                .onChange(of: useVoiceModel) { _, enabled in
                    if enabled {
                        voiceManager.ensureModelInstalled()
                    }
                }

            LabeledContent("Voice Model", value: modelStatusText)

            if !isModelInstalled && !isModelDownloading && !isModelUnavailable {
                Button {
                    useVoiceModel = true
                    voiceManager.ensureModelInstalled()
                } label: {
                    Label("Install Model", systemImage: "arrow.down.circle")
                }
                .accessibilityIdentifier("dj-voice-install-model")
            }

            if case let .downloading(progress) = voiceManager.modelStatus {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    HStack {
                        Text("Downloading")
                        Spacer(minLength: 0)
                        Text("\(Int(progress * 100))%")
                            .foregroundStyle(AppTheme.subtle)
                            .monospacedDigit()
                    }
                    ProgressView(value: progress)
                        .tint(AppTheme.accent)
                        .accessibilityLabel("Voice model download, \(Int(progress * 100)) percent")
                    Button("Cancel Download") {
                        voiceManager.cancelDownload()
                    }
                    .font(.subheadline)
                }
            }

            if case let .failed(message) = voiceManager.modelStatus {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.destructive)
            }

            Toggle("Automatic Fallback", isOn: $automaticFallback)

            Button("Remove Voice Model", role: .destructive) {
                confirmingRemoveModel = true
            }
            .disabled(!isModelInstalled)
        }
    }

    private var modelStatusText: String {
        switch voiceManager.modelStatus {
        case .unknown: return "Checking…"
        case .notInstalled: return "Not Downloaded"
        case .downloading: return "Downloading…"
        case let .installed(version): return "Downloaded · \(version)"
        case .failed: return "Download Failed"
        case .unavailable: return "Unavailable on This Device"
        }
    }
}
