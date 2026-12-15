import OpenTuneCore
import SwiftUI
import Translation

struct LyricsSettingsView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player

    @AppStorage("lyrics.fontSize") private var lyricsSize = LyricsFontSize.medium.rawValue
    @AppStorage("player.lyricsPreview") private var lyricsPreview = true

    @AppStorage(LyricsTranslationManager.automaticTranslationDefaultsKey) private var automaticTranslation = true
    @AppStorage(LyricsTranslationManager.translationModeDefaultsKey) private var translationModeRaw = LyricsTranslationMode.originalAndTranslated.rawValue
    @AppStorage(LyricsTranslationManager.preferredTargetLanguageDefaultsKey) private var targetLanguageId = ""
    @AppStorage(LyricsTranslationManager.translationEngineDefaultsKey) private var translationEngineRaw = LyricsTranslationManager.shared.translationEngine.rawValue

    @State private var availability: LyricsTranslationAvailability?
    @State private var cacheBytes: Int64 = 0
    @State private var cacheEntries = 0
    @State private var translatedSongs = 0
    @State private var translatedLibrarySongs = 0
    @State private var languagesToDownload: [Locale.Language] = []
    @State private var downloadConfiguration: TranslationSession.Configuration?
    @State private var downloadQueue: [Locale.Language] = []
    @State private var preparation: TranslationPreparationSnapshot?
    @State private var isPreparingAll = false
    @State private var confirmClearCache = false

    private var isTranslatingLibrary: Bool {
        isPreparingAll || (preparation?.isRunning ?? false) || (preparation?.active ?? 0) > 0
    }

    private var translationMode: Binding<LyricsTranslationMode> {
        Binding(
            get: { LyricsTranslationMode(rawValue: translationModeRaw) ?? .originalAndTranslated },
            set: { translationModeRaw = $0.rawValue }
        )
    }

    private var effectiveTarget: Locale.Language {
        if targetLanguageId.isEmpty {
            return Locale.Language(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
        }
        return Locale.Language(identifier: targetLanguageId)
    }

    private let languages: [(code: String, name: String)] = [
        ("", "System language"),
        ("en", "English"),
        ("es", "Español"),
        ("fr", "Français"),
        ("de", "Deutsch"),
        ("it", "Italiano"),
        ("pt", "Português"),
        ("ja", "日本語"),
        ("ko", "한국어"),
        ("zh-Hans", "中文 (Simplified)")
    ]

    var body: some View {
        Form {
            displaySection
            customizationSection
            liveActivitySection
            sourcesSection
            translationSection
            translationCacheSection
            libraryPreparationSection
        }
        .navigationTitle("Lyrics")
        .navigationBarTitleDisplayMode(.inline)
        .translationTask(downloadConfiguration) { session in
            nonisolated(unsafe) let session = session
            try? await session.prepareTranslation()
            advanceLanguageDownload()
        }
        .task(id: targetLanguageId) {
            refreshPreparation()
            refreshTranslatedCounts()
            await refreshAvailability()
        }
        .task(id: isTranslatingLibrary) {
            if !isTranslatingLibrary { await refreshCacheStats() }
        }
        .onChange(of: library.revision) { refreshTranslatedCounts() }
        .onReceive(NotificationCenter.default.publisher(for: LyricsTranslationManager.preparationDidChangeNotification)) { _ in
            refreshPreparation()
        }
        .confirmationDialog("Clear all stored translations?", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) {
                Task {
                    await LyricsTranslationManager.shared.clearCache()
                    refreshTranslatedCounts()
                    await refreshCacheStats()
                }
            }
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
            .disabled(!automaticTranslation)
            .onChange(of: translationEngineRaw) {
                Task { await refreshAvailability() }
            }
            .accessibilityIdentifier("lyrics-translate-with")

            if translationEngineRaw != LyricsTranslationEngine.appleTranslation.rawValue, !LyricsTranslationManager.isOnDeviceModelAvailable {
                Label("Apple Intelligence models aren't available on this device right now.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }

            Picker("Translate to", selection: $targetLanguageId) {
                ForEach(languages, id: \.code) { item in
                    Text(item.name).tag(item.code)
                }
            }
            .disabled(!automaticTranslation)

            if let availability {
                LabeledContent("Language support") {
                    Text(availabilityText(availability))
                        .foregroundStyle(AppTheme.subtle)
                }
            }
        } header: {
            Text("Translation")
        } footer: {
            Text(availabilityFooter(availability))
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
            .disabled(cacheEntries == 0 && translatedSongs == 0)
        } header: {
            Text("Translation cache")
        } footer: {
            Text("Translations are stored only on this device, next to the lyrics cache. Clearing them re-translates lyrics the next time they play.")
        }
    }

    @ViewBuilder
    private var libraryPreparationSection: some View {
        Section {
            if let preparation, preparation.batchTotal > preparation.batchProcessed {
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
                Text("\(translatedLibrarySongs) of \(library.allLibrarySongs.count)")
                    .foregroundStyle(AppTheme.subtle)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: translatedLibrarySongs)
            }
            LabeledContent("Translated this session") {
                Text("\(preparation?.completedThisSession ?? 0)").foregroundStyle(AppTheme.subtle).monospacedDigit()
            }
            if !languagesToDownload.isEmpty {
                Button {
                    startLanguageDownload()
                } label: {
                    Label(
                        "Download \(languagesToDownload.map(languageName).formatted(.list(type: .and))) for Translation",
                        systemImage: "arrow.down.circle"
                    )
                }
                .disabled(downloadConfiguration != nil)
                .accessibilityIdentifier("lyrics-download-languages")
            }
            if let unavailable = preparation?.assetsUnavailable, unavailable > 0 {
                Label(
                    "\(unavailable) song\(unavailable == 1 ? "" : "s") skipped — the translation language isn't downloaded on this device yet.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
            }

            if isTranslatingLibrary {
                Button(role: .destructive) {
                    LyricsTranslationManager.shared.cancelAllTranslations()
                    isPreparingAll = false
                    refreshPreparation()
                } label: {
                    Label("Cancel translations", systemImage: "stop.circle")
                }
                .accessibilityIdentifier("lyrics-cancel-translations")
            } else {
                Button {
                    translateLibrary()
                } label: {
                    if (preparation?.pending ?? 0) > 0 {
                        Label("Resume translations", systemImage: "play.circle")
                    } else {
                        Label("Translate Lyrics", systemImage: "translate")
                    }
                }
                .disabled(library.allLibrarySongs.isEmpty && (preparation?.pending ?? 0) == 0)
                .accessibilityIdentifier("lyrics-resume-translations")
            }
        } header: {
            Text("Library preparation")
        } footer: {
            Text("Listenify checks the current song and queue first. Songs without lyrics or already in your language count as checked, not translated. Repeated lines are translated once. Finished translations are saved on this device for offline use.")
        }
    }

    private func availabilityText(_ availability: LyricsTranslationAvailability) -> String {
        switch availability {
        case .supported: return String(localized: "Supported")
        case .unsupported: return String(localized: "Not supported for this language")
        case .unavailable: return String(localized: "Unavailable on this device")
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

    private func availabilityFooter(_ availability: LyricsTranslationAvailability?) -> String {
        let status: String
        switch availability {
        case .supported:
            status = String(localized: "Lyrics are translated on-device as they play, starting with the current song, the queue, downloads and recent plays.")
        case .unsupported:
            status = String(localized: "This language pair cannot be translated on-device. Pick another target language.")
        case .unavailable:
            status = String(localized: "Translation is unavailable here — it needs a supported device and does not run in the simulator.")
        case nil:
            status = String(localized: "Checking language support…")
        }
        return engineFooter + " " + status
    }

    private func refreshAvailability() async {
        availability = await LyricsTranslationManager.shared.availability(
            for: nil, target: effectiveTarget, sample: "Hello, how are you?"
        )
    }

    private func refreshCacheStats() async {
        let manager = LyricsTranslationManager.shared
        cacheBytes = await manager.cacheSizeBytes()
        cacheEntries = await manager.cacheEntryCount()
    }

    private func refreshTranslatedCounts() {
        let translated = LyricsTranslationManager.shared.translatedSongIds(target: effectiveTarget)
        translatedSongs = translated.count
        translatedLibrarySongs = library.allLibrarySongs.reduce(0) { $0 + (translated.contains($1.videoId) ? 1 : 0) }
    }

    private func refreshPreparation() {
        let manager = LyricsTranslationManager.shared
        let snapshot = manager.preparationSnapshot()
        if let preparation, snapshot.completedThisSession != preparation.completedThisSession {
            refreshTranslatedCounts()
        }
        preparation = snapshot
        languagesToDownload = manager.languagesNeedingDownload(target: effectiveTarget)
    }

    private func translateLibrary() {
        isPreparingAll = true
        let tiers = GlobalCacheManager.translationTiers(library: library, player: player, includeAllLibrarySongs: true)
        LyricsTranslationManager.shared.scheduleLibraryTranslationBackgroundTask()
        Task {
            await LyricsTranslationManager.shared.translateAllLibraryLyrics(tiers)
            isPreparingAll = false
            refreshPreparation()
        }
    }

    private func languageName(_ language: Locale.Language) -> String {
        Locale.current.localizedString(forIdentifier: language.maximalIdentifier)
            ?? Locale.current.localizedString(forLanguageCode: language.minimalIdentifier)
            ?? language.minimalIdentifier
    }

    private func startLanguageDownload() {
        downloadQueue = languagesToDownload
        advanceLanguageDownload()
    }

    private func advanceLanguageDownload() {
        let target = LyricsTranslationManager.shared.effectiveTargetLanguage()
        guard !downloadQueue.isEmpty else {
            downloadConfiguration = nil
            LyricsTranslationManager.shared.retryMissingLanguageJobs(target: target)
            translateLibrary()
            return
        }
        let source = downloadQueue.removeFirst()
        downloadConfiguration = TranslationSession.Configuration(source: source, target: target)
    }
}
