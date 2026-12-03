import OpenTuneCore
import SwiftUI

struct LyricsSettingsView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player

    @AppStorage("lyrics.fontSize") private var lyricsSize = LyricsFontSize.medium.rawValue
    @AppStorage("player.lyricsPreview") private var lyricsPreview = true

    @AppStorage(LyricsTranslationManager.automaticTranslationDefaultsKey) private var automaticTranslation = true
    @AppStorage(LyricsTranslationManager.translationModeDefaultsKey) private var translationModeRaw = LyricsTranslationMode.originalAndTranslated.rawValue
    @AppStorage(LyricsTranslationManager.preferredTargetLanguageDefaultsKey) private var targetLanguageId = ""
    @AppStorage(LyricsTranslationManager.translationEngineDefaultsKey) private var translationEngineRaw = LyricsTranslationEngine.appleTranslation.rawValue

    @State private var availability: LyricsTranslationAvailability?
    @State private var cacheBytes: Int64 = 0
    @State private var cacheEntries = 0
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
            Section("Display") {
                Picker("Lyrics text size", selection: $lyricsSize) {
                    ForEach(LyricsFontSize.allCases) { size in
                        Text(size.displayName).tag(size.rawValue)
                    }
                }

                Toggle("Lyrics preview", isOn: $lyricsPreview)
            }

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
                .onChange(of: targetLanguageId) {
                    Task { await refreshAvailability() }
                }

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

            Section {
                LabeledContent("Stored translations") {
                    Text("\(cacheEntries)").foregroundStyle(AppTheme.subtle).monospacedDigit()
                }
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
                .disabled(cacheEntries == 0)
            } header: {
                Text("Translation cache")
            } footer: {
                Text("Translations are stored only on this device, next to the lyrics cache. Clearing them re-translates lyrics the next time they play.")
            }

            Section {
                LabeledContent("Waiting to translate") {
                    Text("\(preparation?.pending ?? 0)").foregroundStyle(AppTheme.subtle).monospacedDigit()
                }
                LabeledContent("Translating now") {
                    Text("\(preparation?.active ?? 0)").foregroundStyle(AppTheme.subtle).monospacedDigit()
                }
                LabeledContent("Translated") {
                    Text("\(preparation?.completedThisSession ?? 0)").foregroundStyle(AppTheme.subtle).monospacedDigit()
                }
                if let unavailable = preparation?.assetsUnavailable, unavailable > 0 {
                    Label(
                        "\(unavailable) song\(unavailable == 1 ? "" : "s") skipped — the translation language isn't installed on this device.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
                }

                if isTranslatingLibrary {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Translating library lyrics…")
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .accessibilityIdentifier("lyrics-translating-status")
                }

                Button {
                    isPreparingAll = true
                    let tiers = GlobalCacheManager.translationTiers(
                        library: library,
                        player: player,
                        includeAllLibrarySongs: true
                    )
                    LyricsTranslationManager.shared.scheduleLibraryTranslationBackgroundTask()
                    Task {
                        await LyricsTranslationManager.shared.translateAllLibraryLyrics(tiers)
                        isPreparingAll = false
                        await refreshPreparation()
                        await refreshCacheStats()
                    }
                } label: {
                    if isTranslatingLibrary {
                        Label("Translating library lyrics…", systemImage: "hourglass")
                    } else {
                        Label("Resume pending translations", systemImage: "play.circle")
                    }
                }
                .disabled(isTranslatingLibrary || (library.allLibrarySongs.isEmpty && (preparation?.pending ?? 0) == 0))
                .accessibilityIdentifier("lyrics-resume-translations")

                if isTranslatingLibrary {
                    Button(role: .destructive) {
                        LyricsTranslationManager.shared.cancelAllTranslations()
                        isPreparingAll = false
                        Task { await refreshPreparation() }
                    } label: {
                        Label("Cancel translations", systemImage: "stop.circle")
                    }
                    .accessibilityIdentifier("lyrics-cancel-translations")
                }
            } header: {
                Text("Library preparation")
            } footer: {
                Text("OpenTune prepares translations for your library in the background — current song first, then the queue, frequently played, Liked, recent, downloaded and recently added songs. Unfinished work resumes after a restart. Translations are stored on this device and work offline; songs whose lyrics are already in your language are never translated.")
            }
        }
        .navigationTitle("Lyrics")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await refreshAvailability()
            await refreshCacheStats()
            await refreshPreparation()
        }
        .onReceive(NotificationCenter.default.publisher(for: LyricsTranslationManager.preparationDidChangeNotification)) { _ in
            Task {
                await refreshPreparation()
                await refreshCacheStats()
            }
        }
        .confirmationDialog("Clear all stored translations?", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) {
                Task {
                    await LyricsTranslationManager.shared.clearCache()
                    await refreshCacheStats()
                }
            }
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
            return String(localized: "Fastest runs Apple Translation and the on-device model side by side and uses whichever finishes translating the song first.")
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
        cacheBytes = await LyricsTranslationManager.shared.cacheSizeBytes()
        cacheEntries = await LyricsTranslationManager.shared.cacheEntryCount()
    }

    private func refreshPreparation() async {
        preparation = LyricsTranslationManager.shared.preparationSnapshot()
    }
}
