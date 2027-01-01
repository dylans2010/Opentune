import OpenTuneCore
import SwiftUI

struct TranslationLanguagesView: View {
    @AppStorage(LyricsTranslationManager.preferredTargetLanguageDefaultsKey) private var fallback = ""
    @State private var targets = LyricsTranslationManager.shared.languageTargets

    private static let languages = [
        "en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh-Hans", "ar", "nl", "hi",
        "id", "pl", "ru", "th", "tr", "uk", "vi"
    ]

    static func name(_ code: String) -> String {
        if code.isEmpty { return String(localized: "System language") }
        if code == "original" { return String(localized: "Keep original") }
        return Locale.current.localizedString(forIdentifier: code) ?? code
    }

    private var otherLanguages: Binding<String> {
        Binding(get: { targets["*"] ?? fallback }, set: { value in
            if value == "original" {
                targets["*"] = value
            } else {
                fallback = value
                targets["*"] = nil
            }
        })
    }

    private func selection(_ code: String) -> Binding<String> {
        let key = Locale.Language(identifier: code).languageCode?.identifier ?? code
        return Binding(get: { targets[key] ?? "" }, set: { value in
            targets[key] = value.isEmpty ? nil : value
        })
    }

    var body: some View {
        Form {
            Section {
                Picker("Other languages", selection: otherLanguages) {
                    Text("Keep original").tag("original")
                    Text("System language").tag("")
                    ForEach(Self.languages, id: \.self) { Text(Self.name($0)).tag($0) }
                }
            } footer: {
                Text("Choose Keep original to translate only the song languages you set below.")
            }
            Section {
                ForEach(Self.languages, id: \.self) { source in
                    Picker(Self.name(source), selection: selection(source)) {
                        Text("Use default").tag("")
                        ForEach(Self.languages.filter { $0 != source }, id: \.self) { target in
                            Text(Self.name(target)).tag(target)
                        }
                    }
                    .accessibilityIdentifier("lyrics-translate-from-\(source)")
                }
            } header: {
                Text("Song language → Translate to")
            } footer: {
                Text("Listenify detects the original lyrics. For example, choose Spanish for English songs and English for Spanish songs. Saved translations are reused.")
            }
        }
        .navigationTitle("Translation Languages")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: targets) { LyricsTranslationManager.shared.languageTargets = targets }
    }
}

struct LyricsSettingsView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player

    @AppStorage("lyrics.fontSize") private var lyricsSize = LyricsFontSize.medium.rawValue
    @AppStorage("player.lyricsPreview") private var lyricsPreview = true
    @ObservedObject private var lockScreenLyrics = LockScreenLyricsManager.shared

    @AppStorage(LyricsTranslationManager.automaticTranslationDefaultsKey) private var automaticTranslation = true
    @AppStorage(LyricsTranslationManager.translationModeDefaultsKey) private var translationModeRaw = LyricsTranslationMode.originalAndTranslated.rawValue
    @AppStorage(LyricsTranslationManager.preferredTargetLanguageDefaultsKey) private var targetLanguageId = ""
    @AppStorage(LyricsTranslationManager.translationEngineDefaultsKey) private var translationEngineRaw = LyricsTranslationManager.shared.translationEngine.rawValue

    @State private var targets = LyricsTranslationManager.shared.languageTargets
    @State private var cacheBytes: Int64 = 0
    @State private var cacheEntries = 0
    @State private var translatedIDs = Set<String>()
    @State private var libraryIDs = Set<String>()
    @State private var translatedLibrarySongs = 0
    @State private var originalIDs = Set<String>()
    @State private var coverageRevision = 0
    @State private var libraryComplete = false
    @State private var missingCount = 0
    @State private var preparation: TranslationPreparationSnapshot?
    @ObservedObject private var run = LibraryTranslationRun.shared
    @State private var confirmClearCache = false

    private var isTranslatingLibrary: Bool {
        run.mode != .idle || (preparation?.isRunning ?? false)
    }

    private var translationMode: Binding<LyricsTranslationMode> {
        Binding(
            get: { LyricsTranslationMode(rawValue: translationModeRaw) ?? .originalAndTranslated },
            set: { translationModeRaw = $0.rawValue }
        )
    }

    private var translatedSongs: Int { translatedIDs.count }

    var body: some View {
        Form {
            featureSection
            lockScreenLyricsSection
            displaySection
            customizationSection
            liveActivitySection
            sourcesSection
            translationSection
            translationCacheSection
            if (!libraryComplete && !libraryIDs.isEmpty) || isTranslatingLibrary || (preparation?.pending ?? 0) > 0 {
                libraryPreparationSection
            }
        }
        .navigationTitle("App Features")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refreshPreparation()
            targets = LyricsTranslationManager.shared.languageTargets
            libraryIDs = Set(library.allLibrarySongs.map(\.videoId))
        }
        .task(id: coverageRevision) {
            let coverage = await LyricsTranslationManager.shared.libraryCoverage()
            guard !Task.isCancelled else { return }
            translatedIDs = coverage.translated
            originalIDs = coverage.originals
            updateLibraryCounts()
        }
        .onChange(of: isTranslatingLibrary) { _, running in
            if !running {
                libraryComplete = false
                coverageRevision += 1
            }
        }
        .task(id: isTranslatingLibrary) {
            if !isTranslatingLibrary {
                await refreshCacheStats()
            }
        }
        .onChange(of: library.revision) {
            let ids = Set(library.allLibrarySongs.map(\.videoId))
            guard libraryIDs != ids else { return }
            libraryIDs = ids
            libraryComplete = false
            coverageRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: LyricsTranslationManager.didChangeTargetLanguageNotification)) { _ in
            targets = LyricsTranslationManager.shared.languageTargets
            libraryComplete = false
            coverageRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: LyricsTranslationManager.didUpdateTranslationNotification)) { note in
            guard let id = note.userInfo?[LyricsTranslationManager.notificationRecordingIdKey] as? String else { return }
            if translatedIDs.insert(id).inserted, libraryIDs.contains(id) {
                translatedLibrarySongs += 1
                if !isTranslatingLibrary { coverageRevision += 1 }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: LyricsTranslationManager.preparationDidChangeNotification)) { _ in
            refreshPreparation()
        }
        .confirmationDialog("Clear all stored translations?", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) {
                Task {
                    await LyricsTranslationManager.shared.clearCache()
                    coverageRevision += 1
                    await refreshCacheStats()
                }
            }
        }
    }

    @ViewBuilder
    private var featureSection: some View {
        Section("Features") {
            NavigationLink(value: SettingsDestination.sing) {
                FeatureTitleLabel("Sing", systemImage: InternalSymbol.sing.name, flag: FeatureFlags.sing)
            }
            NavigationLink(value: SettingsDestination.haptics) {
                FeatureTitleLabel("Music Haptics", systemImage: "waveform", flag: FeatureFlags.musicHaptics)
            }
            NavigationLink(value: SettingsDestination.lyricsCustomization) {
                Label("Lyrics Customization", systemImage: "text.quote")
            }
        }
    }

    @ViewBuilder
    private var lockScreenLyricsSection: some View {
        Section {
            Toggle("Show Lyrics on Lock Screen", isOn: Binding(
                get: { lockScreenLyrics.isEnabled },
                set: { lockScreenLyrics.setEnabled($0) }
            ))
            .accessibilityIdentifier("lyrics-lock-screen-toggle")
        } footer: {
            Text("Replaces the artist name in the system Now Playing controls with the current lyric line. The line updates as the song plays.")
        }
    }

    @ViewBuilder
    private var displaySection: some View {
        Section("Display") {
            Picker("Lyrics text size", selection: $lyricsSize) {
                ForEach(LyricsFontSize.allCases) { size in
                    Text(size.displayName).tag(size.rawValue)
                }
            }

            Toggle("Lyrics preview", isOn: $lyricsPreview)
        }
    }

    @ViewBuilder
    private var customizationSection: some View {
        Section {
            NavigationLink(value: SettingsDestination.lyricsCustomization) {
                Label("Customization", systemImage: "slider.horizontal.3")
            }
        } footer: {
            Text("Styles, word effects, spacing, layout, and background effects.")
        }
    }

    @ViewBuilder
    private var liveActivitySection: some View {
        Section {
            NavigationLink(value: SettingsDestination.lyricsLiveActivity) {
                Label("Live Activity", systemImage: "rectangle.on.rectangle.badge.play")
            }
        } footer: {
            Text("Show the current lyric on the Lock Screen and in the Dynamic Island.")
        }
    }

    @ViewBuilder
    private var sourcesSection: some View {
        Section {
            NavigationLink(value: SettingsDestination.lyricsSources) {
                Label("Sources", systemImage: "server.rack")
            }
        } footer: {
            let names = LyricsSourceSettings.enabledSources.map(\.displayName).formatted(.list(type: .and))
            Text("Lyrics come from \(names.isEmpty ? "LRCLIB" : names).")
        }
    }

    @ViewBuilder
    private var translationSection: some View {
        Section {
            Toggle("Translate lyrics automatically", isOn: $automaticTranslation)

            Picker("Show translation", selection: translationMode) {
                Text("Original only").tag(LyricsTranslationMode.original)
                Text("Original + translation").tag(LyricsTranslationMode.originalAndTranslated)
                Text("Translation only").tag(LyricsTranslationMode.translatedOnly)
            }
            .disabled(!automaticTranslation)

            Picker("Translate With", selection: $translationEngineRaw) {
                Text("Apple Translation").tag(LyricsTranslationEngine.appleTranslation.rawValue)
                Text("On Device Models").tag(LyricsTranslationEngine.onDeviceModels.rawValue)
                Text("Fastest").tag(LyricsTranslationEngine.fastest.rawValue)
            }
            .disabled(isTranslatingLibrary)
            .accessibilityIdentifier("lyrics-translate-with")

            if translationEngineRaw != LyricsTranslationEngine.appleTranslation.rawValue, !LyricsTranslationManager.isOnDeviceModelAvailable {
                Label("Apple Intelligence models aren't available on this device right now.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }

            NavigationLink(value: SettingsDestination.translationLanguages) {
                LabeledContent("Translation languages") {
                    let count = targets.keys.filter { $0 != "*" }.count
                    if count == 0 {
                        Text(TranslationLanguagesView.name(targets["*"] ?? targetLanguageId))
                    } else {
                        Text("\(count) custom")
                    }
                }
            }
            .disabled(isTranslatingLibrary)
            ForEach(targets.keys.filter { $0 != "*" }.sorted(), id: \.self) { source in
                LabeledContent(TranslationLanguagesView.name(source), value: TranslationLanguagesView.name(targets[source] ?? ""))
                    .font(.subheadline)
            }
        } header: {
            Text("Translation")
        } footer: {
            Text(engineFooter)
        }
    }

    @ViewBuilder
    private var translationCacheSection: some View {
        Section {
            LabeledContent("Stored translations") {
                Text("\(translatedSongs) song\(translatedSongs == 1 ? "" : "s")")
                    .foregroundStyle(AppTheme.subtle)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: translatedSongs)
            }
            .accessibilityIdentifier("lyrics-stored-translations")
            LabeledContent("Cache size") {
                Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                    .foregroundStyle(AppTheme.subtle)
                    .monospacedDigit()
            }

            Button(role: .destructive) {
                confirmClearCache = true
            } label: {
                Label("Clear translation cache", systemImage: "trash")
            }
            .disabled(isTranslatingLibrary || (cacheEntries == 0 && translatedSongs == 0))
        } header: {
            Text("Translation cache")
        } footer: {
            Text("Translations are stored only on this device, next to the lyrics cache. Clearing them re-translates lyrics the next time they play.")
        }
    }

    @ViewBuilder
    private var libraryPreparationSection: some View {
        Section {
            switch run.mode {
            case .continued:
                Label("Background translation active", systemImage: "checkmark.circle")
            case .foreground:
                Text("Keep Listenify open. Background processing isn’t available for this run.")
                    .font(.footnote)
            case .requesting:
                Text("Requesting background time…").font(.footnote)
            case .idle:
                if preparation?.isRunning == true {
                    Button { translateLibrary() } label: {
                        Label("Continue in background", systemImage: "livephoto")
                    }
                }
            }
            if let review = run.review {
                ProgressView(value: Double(review.checked), total: Double(review.total)) {
                    Text("Verifying saved translations")
                } currentValueLabel: {
                    Text("\(review.checked) of \(review.total) checked").monospacedDigit()
                }
                .accessibilityIdentifier("lyrics-verifying-library")
            } else if let preparation, preparation.batchTotal > preparation.batchProcessed {
                ProgressView(value: Double(preparation.batchProcessed), total: Double(preparation.batchTotal)) {
                    Text(isTranslatingLibrary ? "Checking songs" : "Paused")
                } currentValueLabel: {
                    Text("\(preparation.batchProcessed) of \(preparation.batchTotal) checked")
                        .monospacedDigit()
                }
                .accessibilityIdentifier("lyrics-translating-status")
            } else if isTranslatingLibrary, preparation?.songs.isEmpty != false {
                ProgressView("Preparing lyrics…")
                    .accessibilityIdentifier("lyrics-translating-status")
            } else if let preparation, preparation.batchTotal > 0 {
                LabeledContent("Songs checked", value: preparation.batchProcessed.formatted())
            }
            ForEach(preparation?.songs ?? []) { song in
                ProgressView(value: Double(song.completedLines), total: Double(song.totalLines)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).lineLimit(2)
                        Text(song.artist).font(.subheadline).foregroundStyle(AppTheme.subtle).lineLimit(1)
                    }
                } currentValueLabel: {
                    Text("\(song.completedLines) of \(song.totalLines) unique lines")
                        .monospacedDigit()
                }
                .accessibilityIdentifier("lyrics-song-progress")
            }
            if let title = preparation?.lastTranslatedTitle {
                LabeledContent("Last translated", value: title)
            }
            LabeledContent("Waiting to translate") {
                Text("\(preparation?.pending ?? 0)").foregroundStyle(AppTheme.subtle).monospacedDigit()
            }
            LabeledContent("Translating now") {
                Text("\(preparation?.active ?? 0)").foregroundStyle(AppTheme.subtle).monospacedDigit()
            }
            LabeledContent("Library songs translated") {
                Text("\(translatedLibrarySongs) of \(libraryIDs.count)")
                    .foregroundStyle(AppTheme.subtle)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: translatedLibrarySongs)
            }
            LabeledContent("Translated this session") {
                Text("\(preparation?.completedThisSession ?? 0)").foregroundStyle(AppTheme.subtle).monospacedDigit()
            }
            if let unavailable = preparation?.assetsUnavailable, unavailable > 0 {
                Label(
                    "\(unavailable) skipped because translation is unavailable for this language.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
            }
            if !isTranslatingLibrary, missingCount > 0, let unresolved = run.unresolved, unresolved > 0 {
                Label("\(missingCount) still need lyrics or a saved translation. Retry to check them again.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
            }

            if isTranslatingLibrary {
                Button(role: .destructive) {
                    run.pause()
                    refreshPreparation()
                } label: {
                    Label("Pause translations", systemImage: "pause.circle")
                }
                .accessibilityIdentifier("lyrics-cancel-translations")
            } else {
                Button {
                    translateLibrary()
                } label: {
                    if (preparation?.pending ?? 0) > 0 || LyricsTranslationManager.shared.isLibraryPaused {
                        Label("Resume translations", systemImage: "play.circle")
                    } else if missingCount > 0, (run.unresolved ?? 0) > 0 {
                        Label("Retry missing translations", systemImage: "arrow.clockwise")
                    } else {
                        Label("Translate Lyrics", systemImage: "translate")
                    }
                }
                .disabled(libraryIDs.isEmpty && (preparation?.pending ?? 0) == 0)
                .accessibilityIdentifier("lyrics-resume-translations")
            }
        } header: {
            Text("Library preparation")
        } footer: {
            Text("When background translation is active, you can switch apps. iOS can still pause the run. Return here to resume. Finished translations stay on this device. Songs without lyrics or already in your language count as checked, not translated.")
        }
    }

    private var engineFooter: String {
        switch LyricsTranslationEngine(rawValue: translationEngineRaw) ?? .appleTranslation {
        case .appleTranslation:
            return String(localized: "Apple Translation translates lyrics with the system's on-device translation languages.")
        case .onDeviceModels:
            return String(localized: "On Device Models translates lyrics with Apple Foundation Models (Apple Intelligence), entirely on this device.")
        case .fastest:
            return String(localized: "Fastest translates your library with Apple Translation, then refines the songs you play and your most played with the on-device model.")
        }
    }

    private func refreshCacheStats() async {
        let manager = LyricsTranslationManager.shared
        cacheBytes = await manager.cacheSizeBytes()
        cacheEntries = await manager.cacheEntryCount()
    }

    private func updateLibraryCounts() {
        translatedLibrarySongs = libraryIDs.intersection(translatedIDs).count
        missingCount = libraryIDs.subtracting(translatedIDs).subtracting(originalIDs).count
        libraryComplete = missingCount == 0
    }

    private func refreshPreparation() {
        preparation = LyricsTranslationManager.shared.preparationSnapshot()
    }

    private func translateLibrary() {
        let tiers = GlobalCacheManager.translationTiers(library: library, player: player, includeAllLibrarySongs: true)
        run.start(tiers, library: library)
    }

}
