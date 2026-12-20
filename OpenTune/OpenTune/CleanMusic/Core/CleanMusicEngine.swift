import AVFoundation
import Combine
import Foundation
import OpenTuneCore
import SwiftUI
import UIKit
#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

extension Notification.Name {
    static let cleanMusicConfigurationDidChange = Notification.Name("com.opentune.cleanMusicConfigurationDidChange")
    static let cleanMusicStateDidChange = Notification.Name("com.opentune.cleanMusicStateDidChange")
}

@MainActor
final class CleanMusicEngine: ObservableObject {
    static let shared = CleanMusicEngine()
    static let configurationDefaultsKey = "cleanMusic.configuration.v1"
    nonisolated static let backgroundTaskIdentifier = "com.opentune.cleanmusic.prepare"
    static let didChangeConfigurationNotification = Notification.Name.cleanMusicConfigurationDidChange
    static let didChangeStateNotification = Notification.Name.cleanMusicStateDidChange

    @Published var configuration: CleanMusicConfiguration {
        didSet {
            persistConfiguration()
            let playbackChanged = oldValue.playbackFingerprint != configuration.playbackFingerprint
            if playbackChanged {
                decisionGeneration += 1
                playbackDecisions.removeAll()
                for task in inFlight.values { task.cancel() }
                inFlight.removeAll()
                preprocessingTask?.cancel()
                preprocessingTask = nil
                searchPreparationTask?.cancel()
                searchPreparationTask = nil
                supplementalPreparations.removeAll()
            }
            if !configuration.enabled {
                state = .disabled
            } else if state == .disabled {
                state = .idle
            }
            NotificationCenter.default.post(
                name: .cleanMusicConfigurationDidChange,
                object: configuration,
                userInfo: ["requiresPlaybackReload": playbackChanged]
            )
        }
    }
    @Published private(set) var state: CleanMusicState = .idle {
        didSet {
            guard state != oldValue else { return }
            NotificationCenter.default.post(name: .cleanMusicStateDidChange, object: state)
        }
    }
    @Published private(set) var statistics = CleanMusicStatistics()
    @Published private(set) var currentAnalysis: CleanMusicAnalysis?
    @Published private(set) var libraryPreparation = CleanMusicLibraryPreparation()

    let cache = CleanMusicCacheManager.shared
    private var playbackDecisions: [String: CleanMusicPlaybackPreparation] = [:]
    private var inFlight: [String: Task<CleanMusicPlaybackPreparation, Never>] = [:]
    private var supplementalPreparations: [String: (song: Song, offlineURL: URL?)] = [:]
    private var preprocessingTask: Task<Void, Never>?
    private var libraryPreparationTask: Task<Void, Never>?
    private var searchPreparationTask: Task<Void, Never>?
    private var preprocessingFingerprint = ""
    private var searchPreparationFingerprint = ""
    private var decisionGeneration = 0
    private var countedCurrentPlayback = false
    private var oneTimeUnfilteredKeys: Set<String> = []
    private weak var library: Library?

    var isFeatureAvailable: Bool {
        FeatureFlags.isEnabled(FeatureFlags.musicCleanMode)
    }

    var isActive: Bool {
        isFeatureAvailable && configuration.enabled
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.configurationDefaultsKey),
           var restored = try? JSONDecoder.cleanMusic.decode(CleanMusicConfiguration.self, from: data) {
            if restored.sensitivity != .custom {
                restored.customCategories = restored.customCategories.isEmpty ? restored.sensitivity.defaultCategories : restored.customCategories
            }
            restored.censorshipMethod = .fixed
            restored.maskingStyle = .fixed
            configuration = restored
        } else {
            configuration = CleanMusicConfiguration()
        }
        state = configuration.enabled ? .idle : .disabled
        Self.registerBackgroundPreparation()
        Task { [weak self] in
            guard let self else { return }
            let snapshot = await self.cache.statisticsSnapshot()
            await MainActor.run { self.statistics = snapshot }
        }
    }

    func attach(player: Player, library: Library) {
        // The player reads the engine directly while loading. This hook exists so startup performs
        // cache registration once without creating a second playback or cache owner.
        self.library = library
        GlobalCacheManager.shared.register(cache)
        if configuration.enabled {
            prepareEntireLibrary()
            scheduleBackgroundPreparation()
        }
    }

    func setEnabled(_ enabled: Bool) {
        configuration.enabled = enabled
        if enabled {
            Task { _ = await CleanMusicTranscriber.requestAuthorizationIfNeeded() }
            // Turning the switch on settles the whole library, so no song waits in a loading state later.
            prepareEntireLibrary()
            scheduleBackgroundPreparation()
        } else {
            preprocessingTask?.cancel()
            preprocessingTask = nil
            searchPreparationTask?.cancel()
            searchPreparationTask = nil
            supplementalPreparations.removeAll()
            libraryPreparationTask?.cancel()
            libraryPreparationTask = nil
            libraryPreparation = CleanMusicLibraryPreparation()
            cancelBackgroundPreparation()
        }
    }

    /// Prepares every song in the library in the foreground, several at a time, so a whole library
    /// settles quickly. Each song reaches exactly the state a played song reaches, so Clean Music is
    /// never partial, and `BackgroundWorkCoordinator` still caps the download and render lanes.
    func prepareEntireLibrary() {
        guard isActive, libraryPreparationTask == nil, let library = library else { return }
        guard UIApplication.shared.applicationState != .background else { return }
        let songs = library.allLibrarySongs.filter { !$0.isVideo }
        guard !songs.isEmpty else { return }
        libraryPreparation = CleanMusicLibraryPreparation(isRunning: true, completed: 0, total: songs.count)
        libraryPreparationTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.runLibraryPreparation(songs)
            self.libraryPreparation.isRunning = false
            self.libraryPreparationTask = nil
        }
    }

    private func runLibraryPreparation(_ songs: [Song]) async {
        let concurrency = 6
        var next = 0
        var completed = 0
        await withTaskGroup(of: Bool.self) { group in
            func addNext() {
                guard next < songs.count else { return }
                let song = songs[next]
                next += 1
                group.addTask { [weak self] in
                    guard let self else { return false }
                    return await self.prepareForLibrary(song)
                }
            }
            for _ in 0..<min(concurrency, songs.count) { addNext() }
            while let done = await group.next() {
                if done {
                    completed += 1
                    libraryPreparation.completed = completed
                }
                if !Task.isCancelled, isActive { addNext() }
            }
        }
    }

    private func prepareForLibrary(_ song: Song) async -> Bool {
        guard isActive, !Task.isCancelled else { return false }
        let offline = library?.offline(song.videoId)?.url
        _ = await prepareForPlayback(song, offlineURL: offline, interactive: false)
        return !Task.isCancelled
    }

    // MARK: Background preparation

    private static func registerBackgroundPreparation() {
        #if canImport(BackgroundTasks)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: backgroundTaskIdentifier, using: nil) { @Sendable task in
            let box = CleanMusicBackgroundTaskBox(task)
            let work = Task { @MainActor in
                guard BackgroundTaskPolicy.isEnabled, CleanMusicEngine.shared.isActive else {
                    box.complete(true)
                    return
                }
                await CleanMusicEngine.shared.runBackgroundPreparation(budget: 240)
                box.complete(!Task.isCancelled)
            }
            task.expirationHandler = { @Sendable in
                work.cancel()
                box.complete(false)
            }
        }
        #endif
    }

    func handleAppBackground() {
        guard isActive else { return }
        scheduleBackgroundPreparation()
        guard libraryPreparation.isRunning || !inFlight.isEmpty else { return }
        let name = "cleanmusic.prepare.continue"
        guard !AppPerformanceSystem.shared.background.activeNames.contains(name) else { return }
        AppPerformanceSystem.shared.background.perform(name, timeout: 20) { [weak self] in
            guard let self else { return }
            while !Task.isCancelled, self.isActive, self.libraryPreparation.isRunning || !self.inFlight.isEmpty {
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func scheduleBackgroundPreparation() {
        #if canImport(BackgroundTasks)
        guard BackgroundTaskPolicy.isEnabled, isActive, let library = library else { return }
        let libraryPending = library.allLibrarySongs.contains { song in
            !song.isVideo && decision(for: song, offlineURL: library.offline(song.videoId)?.url) == nil
        }
        let supplementalPending = supplementalPreparations.keys.contains { playbackDecisions[$0] == nil }
        let pending = libraryPending || supplementalPending
        guard pending else {
            cancelBackgroundPreparation()
            return
        }
        let request = BGProcessingTaskRequest(identifier: Self.backgroundTaskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 5)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    private func cancelBackgroundPreparation() {
        #if canImport(BackgroundTasks)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundTaskIdentifier)
        #endif
    }

    /// Continues the library pass while the system allows it, then schedules the rest.
    func runBackgroundPreparation(budget: TimeInterval) async {
        guard isActive, BackgroundTaskPolicy.isEnabled, let library = library else { return }
        let deadline = Date().addingTimeInterval(budget)
        var items = supplementalPreparations.values.map { (song: $0.song, offlineURL: $0.offlineURL) }
        var seen = Set(items.map { $0.song.videoId })
        for song in library.allLibrarySongs where !song.isVideo && seen.insert(song.videoId).inserted {
            items.append((song: song, offlineURL: library.offline(song.videoId)?.url))
        }
        for item in items {
            if Task.isCancelled || Date() >= deadline { break }
            guard isActive, BackgroundTaskPolicy.isEnabled else { break }
            if decision(for: item.song, offlineURL: item.offlineURL) != nil { continue }
            _ = await prepareForPlayback(item.song, offlineURL: item.offlineURL, interactive: false)
        }
        scheduleBackgroundPreparation()
    }

    func setSensitivity(_ sensitivity: CleanMusicSensitivity) {
        configuration.sensitivity = sensitivity
        if sensitivity != .custom {
            configuration.customCategories = sensitivity.defaultCategories
        }
    }

    func refreshStatistics() async {
        let snapshot = await cache.statisticsSnapshot()
        statistics = snapshot
    }

    func clearCache() async {
        playbackDecisions.removeAll()
        await cache.clearCache()
        await refreshStatistics()
    }

    func resetStatistics() async {
        await cache.resetStatistics()
        await refreshStatistics()
    }


    func allowUnfilteredOnce(for song: Song, offlineURL: URL?) {
        let key = decisionKey(for: song, offlineURL: offlineURL)
        oneTimeUnfilteredKeys.insert(key)
        playbackDecisions[key] = CleanMusicPlaybackPreparation(
            action: .unfiltered,
            analysis: playbackDecisions[key]?.analysis,
            reason: String(localized: "The user explicitly allowed this unfiltered once.")
        )
    }

    func maskedLyrics(_ lyrics: Lyrics?) -> Lyrics? {
        CleanMusicLyricsProcessor(configuration: configuration).process(lyrics)
    }

    func maskText(_ text: String) -> String {
        CleanMusicLyricsProcessor(configuration: configuration).masker.mask(text: text)
    }

    func filterTranslatedText(_ text: String) -> String {
        CleanMusicLyricsProcessor(configuration: configuration).processTranslatedLine(text)
    }

    func filterDJAnnouncement(_ text: String) -> String {
        CleanMusicLyricsProcessor(configuration: configuration).processDJAnnouncement(text)
    }

    func shouldGatePlayback(for song: Song) -> Bool {
        guard isActive else { return false }
        return decision(for: song) == nil
    }

    func decision(for song: Song, offlineURL: URL? = nil) -> CleanMusicPlaybackPreparation? {
        playbackDecisions[decisionKey(for: song, offlineURL: offlineURL)]
    }

    func invalidateDecision(for song: Song, offlineURL: URL? = nil) {
        playbackDecisions.removeValue(forKey: decisionKey(for: song, offlineURL: offlineURL))
    }

    func prepareForPlayback(_ song: Song, offlineURL: URL?, interactive: Bool = true) async -> CleanMusicPlaybackPreparation {
        guard isFeatureAvailable, configuration.enabled else {
            return CleanMusicPlaybackPreparation(action: .unfiltered, analysis: nil, reason: nil)
        }
        let key = decisionKey(for: song, offlineURL: offlineURL)
        if let cached = playbackDecisions[key] { return cached }
        if !song.isVideo { supplementalPreparations[key] = (song, offlineURL) }
        if let running = inFlight[key] { return await running.value }
        let generation = decisionGeneration
        let priority: TaskPriority = interactive ? .userInitiated : .utility
        let task = Task(priority: priority) { [weak self] in
            guard let self else {
                return CleanMusicPlaybackPreparation(action: .unfiltered, analysis: nil, reason: nil)
            }
            return await self.performPreparation(for: song, offlineURL: offlineURL, interactive: interactive)
        }
        inFlight[key] = task
        let decision = await task.value
        inFlight.removeValue(forKey: key)
        if generation == decisionGeneration, decision.reason != CleanMusicError.cancelled.description {
            playbackDecisions[key] = decision
            supplementalPreparations.removeValue(forKey: key)
        }
        return decision
    }

    private func performPreparation(for song: Song, offlineURL: URL?, interactive: Bool) async -> CleanMusicPlaybackPreparation {
        if interactive { state = .analyzing(trackID: song.videoId) }
        var preparationAnalysis: CleanMusicAnalysis?
        do {
            try Task.checkCancellation()
            let originalAnalysis = try await analyze(song: song)
            var analysis = originalAnalysis
            preparationAnalysis = analysis
            currentAnalysis = analysis

            var hasUsableTimedLyrics = analysis.lyricsAvailable && analysis.alignmentMethod != .unavailable
            if hasUsableTimedLyrics && !analysis.hasCensorship && analysis.transcriptionOnly != true {
                if interactive { state = .ready(trackID: song.videoId, segments: 0) }
                return CleanMusicPlaybackPreparation(action: .unfiltered, analysis: analysis, reason: nil)
            }
            if interactive { state = .preparing(trackID: song.videoId) }
            if configuration.processOnlyWhileCharging,
               !Self.isCharging,
               offlineURL == nil,
               await cache.validCachedStream(for: song) == nil {
                return await unsupported(song, analysis: analysis, reason: CleanMusicError.processingDeferred.description, interactive: interactive)
            }
            guard let sourceURL = try await sourceURL(for: song, offlineURL: offlineURL, interactive: interactive) else {
                await cache.noteUnsupported()
                return await unsupported(song, analysis: analysis, reason: CleanMusicError.protectedOrUnavailableStream.description, interactive: interactive)
            }
            try Task.checkCancellation()
            guard let actualAudioDuration = try validateAudioVersion(sourceURL: sourceURL, song: song) else {
                await cache.noteUnsupported()
                return await unsupported(song, analysis: analysis, reason: String(localized: "The audio version does not match the synchronized lyrics closely enough."), interactive: interactive)
            }
            let metadataDuration = Double(song.durationMs) / 1000
            if song.durationMs <= 0 || abs(actualAudioDuration - metadataDuration) > 0.5 {
                analysis = try await analyze(
                    song: song,
                    durationMsOverride: Int64((actualAudioDuration * 1000).rounded())
                )
                preparationAnalysis = analysis
                currentAnalysis = analysis
                hasUsableTimedLyrics = analysis.lyricsAvailable && analysis.alignmentMethod != .unavailable
            }

            let stems = try await vocalStems(for: song, sourceURL: sourceURL, interactive: interactive)
            let shouldTryTranscription = !hasUsableTimedLyrics || analysis.alignmentMethod == .lineTimestamps
            if shouldTryTranscription,
               let transcribed = try await transcribedAnalysis(
                   base: analysis,
                   song: song,
                   sourceURL: stems?.vocalsURL ?? sourceURL,
                   usedVocalIsolation: stems != nil
               ),
               transcribed.hasCensorship || !hasUsableTimedLyrics {
                // Transcription hears some words wrong, so a word the provider lyrics found is kept
                // even when the transcript missed it. Exact word timings win where both agree.
                var combined = transcribed
                if transcribed.hasCensorship, analysis.hasCensorship {
                    combined.segments = CleanMusicLyricsAligner().combinedSegments(
                        primary: transcribed.segments,
                        secondary: analysis.segments
                    )
                }
                analysis = combined
                preparationAnalysis = combined
                currentAnalysis = combined
                await cache.storeAnalysis(combined, configuration: configuration)
            }

            guard analysis.lyricsAvailable else {
                await cache.noteUnsupported()
                return await unsupported(song, analysis: analysis, reason: CleanMusicError.missingLyrics.description, interactive: interactive)
            }
            guard analysis.alignmentMethod != .unavailable else {
                await cache.noteUnsupported()
                return await unsupported(song, analysis: analysis, reason: CleanMusicError.missingTimestamps.description, interactive: interactive)
            }
            guard analysis.hasCensorship else {
                if analysis.transcriptionOnly == true, song.isExplicit != false {
                    await cache.noteUnsupported()
                    return await unsupported(
                        song,
                        analysis: analysis,
                        reason: String(localized: "On-device transcription did not provide enough confidence to verify this song as clean."),
                        interactive: interactive
                    )
                }
                if interactive { state = .ready(trackID: song.videoId, segments: 0) }
                return CleanMusicPlaybackPreparation(action: .unfiltered, analysis: analysis, reason: nil)
            }

            let finalAnalysis = analysis
            let processor = CleanMusicAudioProcessor(cache: cache)
            let allowRender = !(configuration.processOnlyWhileCharging && !Self.isCharging)
            let asset = try await BackgroundWorkCoordinator.shared.run(
                lane: .playback,
                priority: interactive ? .activePlayback : .upcomingPlayback
            ) {
                try await processor.processedAsset(
                    for: finalAnalysis,
                    sourceURL: sourceURL,
                    configuration: configuration,
                    allowRender: allowRender,
                    vocalReferenceURL: stems?.vocalsURL
                )
            }
            if interactive { state = .ready(trackID: song.videoId, segments: finalAnalysis.segments.count) }
            return CleanMusicPlaybackPreparation(action: .useProcessed(asset.url), analysis: finalAnalysis, reason: nil)
        } catch is CancellationError {
            if interactive { state = .idle }
            return CleanMusicPlaybackPreparation(action: .skip(reason: CleanMusicError.cancelled.description), analysis: preparationAnalysis, reason: CleanMusicError.cancelled.description)
        } catch {
            await cache.noteFailure()
            if interactive { state = .failed(reason: error.localizedDescription) }
            OpenTuneLog.playback.error("Clean Music preparation failed: \(OpenTuneLog.redact(error.localizedDescription), privacy: .public)")
            return await unsupported(song, analysis: preparationAnalysis, reason: error.localizedDescription, interactive: interactive)
        }
    }

    private func vocalStems(for song: Song, sourceURL: URL, interactive: Bool) async throws -> SingSeparatedStems? {
        // Listenify Engine mode never uses third-party separation models or their cached stems.
        guard SingBackendAuthorization.shared.allowsLegacyModelAccess("CleanMusic.vocalStems") else { return nil }
        guard configuration.preferVocalOnly, VocalSeparationEngine.shared.isSupportedOnThisPlatform else { return nil }
        if let cached = await SingStemCache.shared.stems(for: song.videoId, sourceURL: sourceURL) {
            return cached
        }
        guard Player.singUserEnabled else { return nil }
        guard interactive || configuration.allowBackgroundPreprocessing else { return nil }

        let modelManager = SingModelManager.shared
        var model = modelManager.preferredReadyModel()
        if model == nil {
            let conditions = await BackgroundWorkCoordinator.shared.currentConditions()
            guard conditions.isOnline,
                  !conditions.isConstrainedNetwork,
                  interactive || !conditions.shouldThrottleBackgroundWork,
                  let downloadable = modelManager.preferredDownloadableModel() else { return nil }
            do {
                try await modelManager.download(downloadable)
                model = modelManager.preferredReadyModel()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return nil
            }
        }
        guard let model else { return nil }
        if !interactive,
           !(await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI()) {
            return nil
        }
        do {
            return try await VocalSeparationEngine.shared.separate(
                sourceURL: sourceURL,
                videoId: song.videoId,
                model: model
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            OpenTuneLog.playback.info("Clean Music vocal separation unavailable: \(OpenTuneLog.redact(error.localizedDescription), privacy: .public)")
            return nil
        }
    }

    private func transcribedAnalysis(
        base: CleanMusicAnalysis,
        song: Song,
        sourceURL: URL,
        usedVocalIsolation: Bool
    ) async throws -> CleanMusicAnalysis? {
        do {
            let result = try await CleanMusicTranscriber().transcribe(sourceURL: sourceURL, languageHint: base.languageCode)
            try Task.checkCancellation()
            let words = result.words.sorted { $0.startMs < $1.startMs }
            guard let first = words.first, let last = words.max(by: { $0.endMs < $1.endMs }) else { return nil }
            let line = LyricLine(
                startMs: first.startMs,
                endMs: max(last.endMs, Int64(song.durationMs)),
                text: result.text,
                words: words
            )
            let pseudoLyrics = Lyrics.synced([line], source: "on-device transcription")
            let audioFile = try? AVAudioFile(forReading: sourceURL)
            let decodedDuration = audioFile.map { Double($0.length) / max(1, $0.processingFormat.sampleRate) } ?? 0
            let durationSeconds = max(1, decodedDuration)
            let configurationSnapshot = configuration
            var aligned = await Task.detached(priority: .utility) {
                CleanMusicLyricsAligner().segments(
                    for: pseudoLyrics,
                    track: song,
                    configuration: configurationSnapshot,
                    audioVersionID: base.audioVersionID,
                    durationSeconds: durationSeconds
                )
            }.value
            guard aligned.method == .wordTimestamps else { return nil }
            aligned.segments = aligned.segments.map { segment in
                var segment = segment
                segment.alignmentConfidence = min(segment.alignmentConfidence, usedVocalIsolation ? 0.68 : 0.62)
                segment.boundaryPadding += 0.06
                return segment
            }
            return CleanMusicAnalysis(
                trackID: song.videoId,
                audioVersionID: base.audioVersionID,
                lyricsHash: base.lyricsHash,
                languageCode: result.languageCode ?? aligned.language ?? base.languageCode,
                segments: aligned.segments,
                alignmentMethod: usedVocalIsolation ? .vocalIsolatedTranscription : .transcription,
                configurationFingerprint: configuration.analysisFingerprint,
                classifierVersion: CleanMusicClassifier.classifierVersion,
                lexiconVersion: CleanMusicLexicon.version,
                alignmentVersion: CleanMusicLyricsAligner.alignmentVersion + CleanMusicTranscriber.transcriptionVersion,
                processingVersion: CleanMusicAudioRenderer.processingVersion,
                createdAt: Date(),
                lyricsAvailable: true,
                wordLevelTiming: true,
                transcriptionOnly: true
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            OpenTuneLog.playback.info("Clean Music transcription fallback unavailable: \(OpenTuneLog.redact(error.localizedDescription), privacy: .public)")
            return nil
        }
    }

    private func analyze(song: Song, durationMsOverride: Int64? = nil) async throws -> CleanMusicAnalysis {
        // Synchronization is owned by the recording timeline. Legacy manual
        // lyric shifts are never applied to censorship analysis or display.
        let lyricOffset: Int64 = 0
        let configurationSnapshot = configuration
        let analysisTask = Task.detached(priority: .utility) {
            try await Self.analyzeOffMain(song: song, configuration: configurationSnapshot, lyricOffset: lyricOffset, durationMsOverride: durationMsOverride)
        }
        return try await withTaskCancellationHandler {
            try await analysisTask.value
        } onCancel: {
            analysisTask.cancel()
        }
    }

    private nonisolated static func analyzeOffMain(
        song: Song,
        configuration: CleanMusicConfiguration,
        lyricOffset: Int64,
        durationMsOverride: Int64? = nil
    ) async throws -> CleanMusicAnalysis {
        let effectiveDurationMs = durationMsOverride ?? song.durationMs
        func audioVersionID(for song: Song, lyricsHash: String) -> String {
            SingSHA256.hash(Data("\(song.videoId)|\(effectiveDurationMs)|\(lyricsHash)".utf8))
        }

        let authoritative = await AuthoritativeLyricsStore.shared.lyrics(for: song.videoId)
        let lyrics: Lyrics?
        if let authoritative {
            lyrics = authoritative
        } else {
            lyrics = try await LyricsCache.shared.fetch(
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                durationMs: song.durationMs
            )
        }
        try Task.checkCancellation()
        let timedLyrics = lyricOffset == 0 ? lyrics : lyrics?.applyingOffset(lyricOffset)
        let lyricsHash = (lyrics?.contentHash ?? "none") + "|offset:\(lyricOffset)"
        if effectiveDurationMs > 0,
           let cached = await CleanMusicCacheManager.shared.analysis(for: song, lyricsHash: lyricsHash, audioVersionID: audioVersionID(for: song, lyricsHash: lyricsHash), configuration: configuration) {
            return cached
        }
        guard let timedLyrics else {
            let analysis = CleanMusicAnalysis(
                trackID: song.videoId,
                audioVersionID: audioVersionID(for: song, lyricsHash: lyricsHash),
                lyricsHash: lyricsHash,
                languageCode: nil,
                segments: [],
                alignmentMethod: .unavailable,
                configurationFingerprint: configuration.analysisFingerprint,
                classifierVersion: CleanMusicClassifier.classifierVersion,
                lexiconVersion: CleanMusicLexicon.version,
                alignmentVersion: CleanMusicLyricsAligner.alignmentVersion,
                processingVersion: CleanMusicAudioRenderer.processingVersion,
                createdAt: Date(),
                lyricsAvailable: false,
                wordLevelTiming: false
            )
            if effectiveDurationMs > 0 {
                await CleanMusicCacheManager.shared.storeAnalysis(analysis, configuration: configuration)
            }
            return analysis
        }

        let durationSeconds = max(1, Double(effectiveDurationMs) / 1000)
        let aligned = CleanMusicLyricsAligner().segments(
            for: timedLyrics,
            track: song,
            configuration: configuration,
            audioVersionID: audioVersionID(for: song, lyricsHash: lyricsHash),
            durationSeconds: durationSeconds
        )
        let analysis = CleanMusicAnalysis(
            trackID: song.videoId,
            audioVersionID: audioVersionID(for: song, lyricsHash: lyricsHash),
            lyricsHash: lyricsHash,
            languageCode: aligned.language,
            segments: aligned.segments,
            alignmentMethod: aligned.method,
            configurationFingerprint: configuration.analysisFingerprint,
            classifierVersion: CleanMusicClassifier.classifierVersion,
            lexiconVersion: CleanMusicLexicon.version,
            alignmentVersion: CleanMusicLyricsAligner.alignmentVersion,
            processingVersion: CleanMusicAudioRenderer.processingVersion,
            createdAt: Date(),
            lyricsAvailable: true,
            wordLevelTiming: aligned.wordLevel
        )
        if effectiveDurationMs > 0 {
            await CleanMusicCacheManager.shared.storeAnalysis(analysis, configuration: configuration)
        }
        return analysis
    }

    private func sourceURL(for song: Song, offlineURL: URL?, interactive: Bool) async throws -> URL? {
        if let offlineURL, FileManager.default.fileExists(atPath: offlineURL.path) { return offlineURL }
        guard !song.isVideo else { return nil }
        if let cached = await cache.validCachedStream(for: song) { return cached }
        let stream = try await Innertube.shared.stream(song.videoId, forceRefresh: false)
        guard !stream.isHLS else { return nil }
        let target = await cache.streamURL(for: song, stream: stream)
        let expectedBytes = SongDownloader.resolvedContentLength(for: stream)
        if await cache.validateCachedStream(target, expectedBytes: expectedBytes) { return target }
        let conditions = await BackgroundWorkCoordinator.shared.currentConditions()
        guard !(configuration.processOnlyWhileCharging && !Self.isCharging) else { return nil }
        guard interactive || (configuration.allowBackgroundPreprocessing && !conditions.isConstrainedNetwork && conditions.isOnline) else { return nil }
        return try await BackgroundWorkCoordinator.shared.run(lane: .downloads, priority: interactive ? .activePlayback : .upcomingPlayback) {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = try await SongDownloader.fetch(stream, to: target) { _ in } transferProgress: { _ in
                if Task.isCancelled { }
            } resolveFreshStream: {
                try await Innertube.shared.stream(song.videoId, forceRefresh: true)
            }
            guard await self.cache.validateCachedStream(target, expectedBytes: expectedBytes) else { return nil }
            return target
        }
    }

    private func validateAudioVersion(sourceURL: URL, song: Song) throws -> Double? {
        let file = try AVAudioFile(forReading: sourceURL)
        guard file.length > 0, file.processingFormat.sampleRate > 0 else { throw CleanMusicError.audioDecodeFailed }
        let actual = Double(file.length) / file.processingFormat.sampleRate
        let expected = Double(song.durationMs) / 1000
        guard expected > 1 else { return actual }
        return abs(actual - expected) <= 8 ? actual : nil
    }

    private func unsupported(
        _ song: Song,
        analysis: CleanMusicAnalysis? = nil,
        reason: String,
        interactive: Bool
    ) async -> CleanMusicPlaybackPreparation {
        if interactive { state = .unsupported(trackID: song.videoId, reason: reason) }
        switch configuration.unsupportedBehavior {
        case .allowUnfiltered:
            return CleanMusicPlaybackPreparation(action: .unfiltered, analysis: analysis, reason: reason)
        case .askUser:
            return CleanMusicPlaybackPreparation(action: .ask(reason: reason), analysis: analysis, reason: reason)
        case .skipSong:
            return CleanMusicPlaybackPreparation(action: .skip(reason: reason), analysis: analysis, reason: reason)
        case .preferCleanVersion:
            if configuration.preferVerifiedClean,
               let replacement = await verifiedCleanAlternative(for: song) {
                return CleanMusicPlaybackPreparation(action: .substitute(replacement), analysis: analysis, reason: reason)
            }
            return CleanMusicPlaybackPreparation(action: .skip(reason: reason), analysis: analysis, reason: reason)
        }
    }

    func verifiedCleanAlternative(for song: Song) async -> Song? {
        guard !song.isLocalTrack else { return nil }
        let base = TrackNameCleaner.clean(title: song.title, artist: song.artist)
        let query = "\(base.artist) \(base.title) clean"
        guard let candidates = try? await MusicCatalogSearch.shared.songs(query) else { return nil }
        let expectedTitle = normalizedVersionText(base.title)
        let expectedArtist = normalizedVersionText(base.artist)
        let matches = candidates.filter { candidate in
            guard candidate.videoId != song.videoId, !candidate.isLocalTrack, candidate.isExplicit != true else { return false }
            let cleaned = TrackNameCleaner.clean(title: candidate.title, artist: candidate.artist)
            let title = normalizedVersionText(cleaned.title)
            let artist = normalizedVersionText(cleaned.artist)
            let titleMatches = title == expectedTitle || title.contains(expectedTitle) || expectedTitle.contains(title)
            let artistMatches = expectedArtist.isEmpty || artist.contains(expectedArtist) || expectedArtist.contains(artist)
            let durationMatches: Bool = {
                let expected = song.durationMs
                let actual = candidate.durationMs
                guard expected > 0, actual > 0 else { return true }
                return abs(actual - expected) <= 5_000
            }()
            return titleMatches && artistMatches && durationMatches
        }
        for candidate in matches.prefix(4) {
            guard let analysis = try? await analyze(song: candidate),
                  analysis.lyricsAvailable,
                  analysis.alignmentMethod != .unavailable,
                  analysis.transcriptionOnly != true,
                  !analysis.hasCensorship else { continue }
            return candidate
        }
        return nil
    }

    private func normalizedVersionText(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private func audioVersionID(for song: Song, lyricsHash: String) -> String {
        SingSHA256.hash(Data("\(song.videoId)|\(song.durationMs)|\(lyricsHash)".utf8))
    }

    private func decisionKey(for song: Song, offlineURL: URL?) -> String {
        let source = offlineURL?.path ?? (song.isLocalTrack ? "local-missing" : "stream")
        return SingSHA256.hash(Data("\(song.videoId)|\(song.durationMs)|\(source)|\(configuration.playbackFingerprint)".utf8))
    }

    private func persistConfiguration() {
        guard let data = try? JSONEncoder.sortedCleanMusic.encode(configuration) else { return }
        UserDefaults.standard.set(data, forKey: Self.configurationDefaultsKey)
    }

    private static var isCharging: Bool {
        UIDevice.current.isBatteryMonitoringEnabled = true
        switch UIDevice.current.batteryState {
        case .charging, .full: return true
        case .unplugged, .unknown: return false
        @unknown default: return false
        }
    }

    func prepareSearchedSongs(_ songs: [Song]) {
        guard isActive, configuration.automaticallyPreprocess else { return }
        var seen = Set<String>()
        let candidates = songs.filter { !$0.isVideo && seen.insert($0.videoId).inserted }.prefix(6)
        let selected = Array(candidates)
        guard !selected.isEmpty else { return }
        let fingerprint = selected.map(\.videoId).joined(separator: ",") + configuration.playbackFingerprint
        guard fingerprint != searchPreparationFingerprint else { return }
        searchPreparationFingerprint = fingerprint
        searchPreparationTask?.cancel()
        searchPreparationTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            for (index, song) in selected.enumerated() {
                if Task.isCancelled || !self.isActive { return }
                let offline = self.library?.offline(song.videoId)?.url
                _ = await self.prepareForPlayback(song, offlineURL: offline, interactive: false)
                if index > 0 { try? await Task.sleep(for: .milliseconds(400)) }
            }
        }
    }

    func scheduleQueuePreprocessing(current: Song?, upcoming: [Song], library: Library) {
        guard isActive, configuration.automaticallyPreprocess, configuration.allowBackgroundPreprocessing else { return }
        var songs: [Song] = []
        var seen = Set<String>()
        func add(_ song: Song?) {
            guard let song, seen.insert(song.videoId).inserted else { return }
            songs.append(song)
        }
        add(current)
        for song in upcoming.prefix(5) { add(song) }
        if configuration.analyzeDownloads {
            for downloaded in library.downloads.prefix(3) where seen.insert(downloaded.song.videoId).inserted {
                songs.append(downloaded.song)
            }
        }
        for song in library.recent.prefix(3) { add(song) }
        let frequent = library.allLibrarySongs
            .filter { library.playCount(for: $0.videoId) >= 2 }
            .sorted { library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId) }
            .prefix(3)
        for song in frequent { add(song) }
        for song in library.recommendedSongs.prefix(3) { add(song) }
        songs = Array(songs.prefix(12))
        let fingerprint = songs.map(\.videoId).joined(separator: ",") + configuration.playbackFingerprint
        guard fingerprint != preprocessingFingerprint else { return }
        preprocessingFingerprint = fingerprint
        preprocessingTask?.cancel()
        preprocessingTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            for (index, song) in songs.enumerated() {
                if Task.isCancelled { return }
                let offline = await MainActor.run { library.offline(song.videoId)?.url }
                _ = await self.prepareForPlayback(song, offlineURL: offline, interactive: false)
                if Task.isCancelled { return }
                if index > 0 { try? await Task.sleep(for: .milliseconds(700)) }
            }
        }
    }

    func playbackDidStart(song: Song, offlineURL: URL?, analysis: CleanMusicAnalysis?, censored: Bool) async {
        countedCurrentPlayback = false
        guard isActive else { return }
        let key = decisionKey(for: song, offlineURL: offlineURL)
        if oneTimeUnfilteredKeys.remove(key) != nil {
            playbackDecisions.removeValue(forKey: key)
        }
        if censored, let analysis {
            state = .ready(trackID: song.videoId, segments: analysis.segments.count)
        } else if analysis?.hasCensorship == true || !isVerifiedClean(song: song, analysis: analysis) {
            state = .unsupported(trackID: song.videoId, reason: String(localized: "This song is playing unfiltered."))
        } else {
            state = .ready(trackID: song.videoId, segments: 0)
        }
    }

    func playbackDidProgress(song: Song, analysis: CleanMusicAnalysis?, censored: Bool) async {
        guard isActive else { return }
        // Clean Music is on or off: a song that plays with the feature on is fully filtered or
        // not played at all, so this state is never "partly filtered".
        if censored, let analysis {
            state = .active(trackID: song.videoId, segments: analysis.segments.count)
        } else if analysis?.hasCensorship == true || !isVerifiedClean(song: song, analysis: analysis) {
            state = .unsupported(trackID: song.videoId, reason: String(localized: "This song is playing unfiltered."))
        } else {
            state = .ready(trackID: song.videoId, segments: 0)
        }
        guard !countedCurrentPlayback else { return }
        countedCurrentPlayback = true
        await cache.notePlayed(song: song, analysis: analysis, censored: censored)
        await refreshStatistics()
    }

    private func isVerifiedClean(song _: Song, analysis: CleanMusicAnalysis?) -> Bool {
        analysis?.lyricsAvailable == true && analysis?.alignmentMethod != .unavailable
    }

    func playbackDidStop() {
        countedCurrentPlayback = false
        switch state {
        case .active, .ready:
            state = configuration.enabled ? .idle : .disabled
        case .disabled, .idle, .analyzing, .aligning, .preparing, .unsupported, .failed:
            break
        }
    }
}

struct CleanMusicRecommendationPostprocessor: MusicRecommendationPostprocessor {
    func process(_ songs: [Song], context: RecommendationContext) async -> [Song] {
        let engine = await MainActor.run { CleanMusicEngine.shared }
        let active = await MainActor.run { engine.isActive && engine.configuration.preferVerifiedClean }
        guard active else { return songs }
        let explicitCandidates = songs.filter { $0.isExplicit == true }.prefix(8)
        var substitutions: [String: Song] = [:]
        await withTaskGroup(of: (String, Song?).self) { group in
            for song in explicitCandidates {
                group.addTask {
                    let replacement = await engine.verifiedCleanAlternative(for: song)
                    return (song.videoId, replacement)
                }
            }
            for await (videoId, replacement) in group {
                if let replacement { substitutions[videoId] = replacement }
            }
        }
        guard !substitutions.isEmpty else { return songs }
        var result: [Song] = []
        var seen = Set<String>()
        for song in songs {
            let candidate = substitutions[song.videoId] ?? song
            guard seen.insert(candidate.videoId).inserted else { continue }
            result.append(candidate)
        }
        return result
    }
}

#if canImport(BackgroundTasks)
private final class CleanMusicBackgroundTaskBox: @unchecked Sendable {
    private let task: BGTask

    init(_ task: BGTask) {
        self.task = task
    }

    func complete(_ success: Bool) {
        task.setTaskCompleted(success: success)
    }
}
#endif
