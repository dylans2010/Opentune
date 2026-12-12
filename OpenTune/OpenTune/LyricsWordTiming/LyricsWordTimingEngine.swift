import AVFoundation
import Foundation
import OpenTuneCore
import SwiftUI
import UIKit

// MARK: - Lyrics Word Timing production coordinator
//
// Lightweight lyrics-only subsystem. It deliberately does not instantiate or
// reference StyleKit. Audio analysis is limited to local/imported/downloaded
// files Listenify can already decode; streaming DRM and remote playback are
// never bypassed.

enum LWTTrackPhase: String, Codable, Sendable {
    case providerTiming
    case cachedTiming
    case generatedTiming
    case analyzing
    case missingAudio
    case missingLyrics
    case deferred
    case unsupported
    case failed
}

struct LWTTrackStatus: Equatable, Sendable {
    var phase: LWTTrackPhase
    var detail: String
    var source: LWTTimingSource?
    var granularity: LWTSynchronizationGranularity?
    var confidence: Double?
    var acousticCoverage: Double?
    var validationStatus: LWTValidationStatus?
    var updatedAt: Date

    init(
        phase: LWTTrackPhase,
        detail: String,
        source: LWTTimingSource? = nil,
        granularity: LWTSynchronizationGranularity? = nil,
        confidence: Double? = nil,
        acousticCoverage: Double? = nil,
        validationStatus: LWTValidationStatus? = nil,
        updatedAt: Date = Date()
    ) {
        self.phase = phase
        self.detail = detail
        self.source = source
        self.granularity = granularity
        self.confidence = confidence
        self.acousticCoverage = acousticCoverage
        self.validationStatus = validationStatus
        self.updatedAt = updatedAt
    }
}

struct LWTPreparationSummary: Equatable, Sendable {
    var eligible = 0
    var prepared = 0
    var alreadyReady = 0
    var pending = 0
    var failed = 0
    var unsupported = 0

    static let empty = LWTPreparationSummary()
}

@MainActor
final class LyricsWordTimingEngine: ObservableObject {
    static let shared = LyricsWordTimingEngine()
    static let didGenerateTimingNotification = Notification.Name("com.opentune.lyricsWordTiming.didGenerate")
    static let notificationRecordingIDKey = "recordingID"

    nonisolated static let settingsKey = "lyrics.wordTiming.settings.v1"

    @Published var settings: LWTSettings {
        didSet {
            persistSettings()
            if !settings.enhancedSynchronization {
                cancelPreparation()
                for task in generationTasks.values { task.cancel() }
                generationTasks.removeAll()
            }
        }
    }
    @Published private(set) var statusByRecordingID: [String: LWTTrackStatus] = [:]
    @Published private(set) var cacheMetrics = LWTTimingCacheMetrics()
    @Published private(set) var activePreparationCount = 0
    @Published private(set) var lastPreparationSummary = LWTPreparationSummary.empty

    private var generationTasks: [String: Task<Lyrics?, Never>] = [:]
    private var preparationTask: Task<Void, Never>?
    private var fingerprintCache: [String: String] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(LWTSettings.self, from: data) {
            settings = decoded
        } else {
            settings = LWTSettings()
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        Task { await refreshCacheMetrics() }
    }

    private func persistSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Self.settingsKey)
    }

    func status(for recordingID: String?) -> LWTTrackStatus? {
        guard let recordingID else { return nil }
        return statusByRecordingID[recordingID]
    }

    func refreshCacheMetrics() async {
        cacheMetrics = await LWTTimingCache.shared.metrics()
    }

    // MARK: - Production enhancement

    /// Returns enhanced lyrics when validated local/generated timing is
    /// immediately available or a generation job completes. Provider timing is
    /// preferred by default and never regenerated. The caller applies the
    /// result only if the same song is still current.
    func enhancedLyrics(
        for song: Song,
        lyrics: Lyrics,
        audioURL: URL?,
        durationMs: Int64,
        force: Bool = false
    ) async -> Lyrics? {
        guard settings.enhancedSynchronization else { return nil }
        let recordingID = song.videoId
        var effectiveDurationMs = max(durationMs, song.durationMs)
        var hasProviderWordTiming = providerWordTimingIsUsable(in: lyrics, durationMs: effectiveDurationMs)

        guard let audioURL else {
            if hasProviderWordTiming {
                setStatus(LWTTrackStatus(
                    phase: .providerTiming,
                    detail: "Validated provider word timing",
                    source: .provider,
                    granularity: .word,
                    validationStatus: .validated
                ), for: recordingID)
            } else {
                setStatus(LWTTrackStatus(
                    phase: .missingAudio,
                    detail: "Word timing can be generated after this song is downloaded or imported."
                ), for: recordingID)
            }
            return nil
        }
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            setStatus(LWTTrackStatus(
                phase: .missingAudio,
                detail: "The local audio file is not available on this device."
            ), for: recordingID)
            return nil
        }
        guard let decodedDurationMs = Self.decodedDurationMs(for: audioURL) else {
            setStatus(LWTTrackStatus(
                phase: .unsupported,
                detail: "This audio file cannot be decoded by Listenify."
            ), for: recordingID)
            return nil
        }
        // Container metadata and provider catalog durations can differ by a
        // few seconds; validation and cache agreement use the actual decoded
        // recording whenever it is available.
        effectiveDurationMs = decodedDurationMs
        hasProviderWordTiming = providerWordTimingIsUsable(in: lyrics, durationMs: effectiveDurationMs)
        guard let fingerprint = await audioFingerprint(for: audioURL) else {
            setStatus(LWTTrackStatus(
                phase: .unsupported,
                detail: "This audio file could not be fingerprinted for recording-specific timing."
            ), for: recordingID)
            return nil
        }

        let lyricsHash = lyrics.contentHash
        if let cached = await LWTTimingCache.shared.record(
            recordingID: recordingID,
            lyricsHash: lyricsHash,
            durationMs: effectiveDurationMs,
            audioFingerprint: fingerprint
        ) {
            // Manual corrections are explicit user overrides and are never
            // overwritten by automatic regeneration. Otherwise the mandated
            // hierarchy keeps validated provider timing ahead of generated
            // local timing; force bypasses generated/provider cache reuse.
            if cached.source == .manual || (!force && !hasProviderWordTiming) {
                setStatus(status(for: cached, phase: .cachedTiming), for: recordingID)
                let enhanced = LWTTimingValidator.applying(record: cached, to: lyrics, repairInvalid: settings.automaticallyRepairInvalidTiming)
                return enhanced == lyrics ? nil : enhanced
            }
        }

        if hasProviderWordTiming, !force {
            setStatus(LWTTrackStatus(
                phase: .providerTiming,
                detail: "Validated provider word timing",
                source: .provider,
                granularity: .word,
                validationStatus: .validated
            ), for: recordingID)
            return nil
        }

        guard settings.automaticallyGenerateMissing || force else {
            setStatus(LWTTrackStatus(
                phase: .deferred,
                detail: "Automatic generation is off. Use Reanalyze Song to create timing manually."
            ), for: recordingID)
            return nil
        }

        if let existing = generationTasks[recordingID], !force {
            return await existing.value
        }

        let constraint = preparationConstraint(manual: force)
        guard constraint.allowed else {
            setStatus(LWTTrackStatus(phase: .deferred, detail: constraint.reason), for: recordingID)
            return nil
        }

        let task = Task<Lyrics?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.generateAndApply(
                song: song,
                lyrics: lyrics,
                audioURL: audioURL,
                fingerprint: fingerprint,
                durationMs: effectiveDurationMs
            )
        }
        generationTasks[recordingID] = task
        defer { generationTasks.removeValue(forKey: recordingID) }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func generateAndApply(
        song: Song,
        lyrics: Lyrics,
        audioURL: URL,
        fingerprint: String,
        durationMs: Int64
    ) async -> Lyrics? {
        let recordingID = song.videoId
        activePreparationCount += 1
        setStatus(LWTTrackStatus(phase: .analyzing, detail: "Analyzing accessible audio on device…"), for: recordingID)
        defer { activePreparationCount = max(0, activePreparationCount - 1) }

        do {
            let outcome = try await Self.generate(
                song: song,
                lyrics: lyrics,
                sourceAudioURL: audioURL,
                audioFingerprint: fingerprint,
                durationMs: durationMs,
                settings: settings
            )
            guard outcome.result.publishable else {
                let reason = outcome.result.failureReason ?? "The vocal alignment did not reach publishable confidence."
                setStatus(LWTTrackStatus(
                    phase: .failed,
                    detail: reason,
                    granularity: outcome.result.granularity,
                    confidence: outcome.result.confidence,
                    acousticCoverage: outcome.result.acousticCoverage,
                    validationStatus: outcome.result.validationStatus
                ), for: recordingID)
                return nil
            }

            let record = LWTTimingRecord(
                recordingID: recordingID,
                lyricsHash: lyrics.contentHash,
                durationMs: durationMs,
                audioFingerprint: fingerprint,
                source: .generatedOnDevice,
                granularity: outcome.result.granularity,
                confidence: outcome.result.confidence,
                acousticCoverage: outcome.result.acousticCoverage,
                validationStatus: outcome.result.validationStatus,
                languageCode: outcome.languageCode,
                lines: outcome.result.lines
            )
            try await LWTTimingCache.shared.store(record)
            await refreshCacheMetrics()
            setStatus(status(for: record, phase: .generatedTiming), for: recordingID)
            NotificationCenter.default.post(
                name: Self.didGenerateTimingNotification,
                object: nil,
                userInfo: [Self.notificationRecordingIDKey: recordingID]
            )
            let enhanced = LWTTimingValidator.applying(record: record, to: lyrics, repairInvalid: settings.automaticallyRepairInvalidTiming)
            return enhanced == lyrics ? nil : enhanced
        } catch is CancellationError {
            setStatus(LWTTrackStatus(phase: .deferred, detail: "Timing preparation was cancelled."), for: recordingID)
            return nil
        } catch {
            setStatus(LWTTrackStatus(
                phase: .failed,
                detail: error.localizedDescription
            ), for: recordingID)
            return nil
        }
    }

    private struct GenerationOutcome: Sendable {
        var result: LWTAlignmentResult
        var languageCode: String?
    }

    private nonisolated static func generate(
        song: Song,
        lyrics: Lyrics,
        sourceAudioURL: URL,
        audioFingerprint: String,
        durationMs: Int64,
        settings: LWTSettings
    ) async throws -> GenerationOutcome {
        let authoritativeLines = authoritativeLines(from: lyrics)
        guard !authoritativeLines.isEmpty else {
            throw LWTGenerationError.missingLyrics
        }

        let languageHint = CleanMusicClassifier.shared.language(for: authoritativeLines.prefix(12).map(\.text).joined(separator: "\n"))
        let analysisURL = try await analysisAudioURL(
            for: song,
            sourceAudioURL: sourceAudioURL,
            settings: settings
        )
        let transcription = try await CleanMusicTranscriber().transcribe(
            sourceURL: analysisURL,
            languageHint: languageHint
        )
        try Task.checkCancellation()
        let result = await Task.detached(priority: .utility) {
            LWTAlignmentEngine().align(
                authoritativeLines: authoritativeLines,
                recognizedWords: transcription.words,
                durationMs: durationMs,
                languageCode: transcription.languageCode ?? languageHint,
                recordingID: song.videoId
            )
        }.value
        return GenerationOutcome(result: result, languageCode: transcription.languageCode ?? languageHint)
    }

    private nonisolated static func authoritativeLines(from lyrics: Lyrics) -> [LWTAuthoritativeLine] {
        switch lyrics {
        case let .synced(lines, _):
            return lines.enumerated().map { index, line in
                LWTAuthoritativeLine(index: index, text: line.text, startMs: line.startMs, endMs: line.endMs)
            }
        case let .plain(text, _):
            return text.components(separatedBy: .newlines).enumerated().compactMap { index, line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : LWTAuthoritativeLine(index: index, text: trimmed)
            }
        }
    }

    /// Uses an existing vocal stem when available. High-quality manual runs may
    /// invoke the existing Sing separation pipeline; automatic balanced runs do
    /// not surprise the user with an additional heavy model job.
    private nonisolated static func analysisAudioURL(
        for song: Song,
        sourceAudioURL: URL,
        settings: LWTSettings
    ) async throws -> URL {
        if settings.advancedVocalAnalysis,
           let cached = await SingStemCache.shared.stems(for: song.videoId, sourceURL: sourceAudioURL) {
            return cached.vocalsURL
        }
        guard settings.advancedVocalAnalysis, settings.quality == .high,
              VocalSeparationEngine.shared.isSupportedOnThisPlatform,
              let model = SingModelManager.shared.preferredReadyModel() else {
            return sourceAudioURL
        }
        do {
            let stems = try await VocalSeparationEngine.shared.separate(
                sourceURL: sourceAudioURL,
                videoId: song.videoId,
                model: model
            )
            return stems.vocalsURL
        } catch {
            // Separation improves recognition but is not a hard dependency; the
            // original accessible recording remains a lawful analysis input.
            return sourceAudioURL
        }
    }

    private nonisolated static func decodedDurationMs(for url: URL) -> Int64? {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return nil }
        return Int64((Double(file.length) / file.processingFormat.sampleRate) * 1000)
    }

    private func audioFingerprint(for url: URL) async -> String? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.standardizedFileURL.path)|\(size)|\(modified)"
        if let cached = fingerprintCache[key] { return cached }
        let fingerprint = await Task.detached(priority: .utility) {
            SingSHA256.hashFile(at: url)
        }.value
        if let fingerprint {
            if fingerprintCache.count > 64 { fingerprintCache.removeAll() }
            fingerprintCache[key] = fingerprint
        }
        return fingerprint
    }

    private func providerWordTimingIsUsable(in lyrics: Lyrics, durationMs: Int64) -> Bool {
        guard case let .synced(lines, source) = lyrics,
              !source.contains("Listenify Word Timing") else { return false }
        return LWTTimingValidator.validatedProviderWordTiming(in: lines, durationMs: durationMs)
    }

    private func status(for record: LWTTimingRecord, phase: LWTTrackPhase) -> LWTTrackStatus {
        let percent = Int((record.confidence * 100).rounded())
        let coverage = Int((record.acousticCoverage * 100).rounded())
        return LWTTrackStatus(
            phase: phase,
            detail: "\(percent)% confidence · \(coverage)% acoustically aligned",
            source: record.source,
            granularity: record.granularity,
            confidence: record.confidence,
            acousticCoverage: record.acousticCoverage,
            validationStatus: record.validationStatus
        )
    }

    private func setStatus(_ status: LWTTrackStatus, for recordingID: String) {
        statusByRecordingID[recordingID] = status
    }

    private func preparationConstraint(manual: Bool) -> (allowed: Bool, reason: String) {
        if settings.pauseInLowPowerMode, ProcessInfo.processInfo.isLowPowerModeEnabled {
            return (false, "Preparation is paused while Low Power Mode is on.")
        }
        if AppPerformanceSystem.shared.coordinator.state.thermal >= .serious {
            return (false, "Preparation is deferred until the device cools down.")
        }
        if settings.prepareWhileCharging, !manual {
            let state = UIDevice.current.batteryState
            if state != .charging && state != .full {
                return (false, "Preparation is waiting for the device to charge.")
            }
        }
        return (true, "")
    }

    // MARK: - Preparation

    /// Sequentially prepares songs whose audio Listenify already possesses.
    /// Lyrics are first read from the persistent cache; absent lyrics are then
    /// resolved through the normal provider path. The job is cancellable and
    /// yields between tracks, so playback is never blocked.
    func prepareDownloadedMusic(library: Library, limit: Int = 40) {
        guard settings.enhancedSynchronization else { return }
        startPreparation(songs: Array((library.downloads.map(\.song) + library.importedTracks).uniquedByVideoID().prefix(limit)), library: library)
    }

    func prepareUpcoming(_ upcoming: [Song], library: Library) {
        guard settings.enhancedSynchronization,
              settings.prepareUpcomingSongs,
              settings.priority != .currentSongOnly,
              settings.priority != .manual else { return }
        var songs = Array(upcoming.prefix(4))
        var localCandidates = (library.downloads.map(\.song) + library.importedTracks).uniquedByVideoID()
        if settings.prepareFrequentlyPlayed {
            localCandidates.sort {
                library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId)
            }
        }
        if settings.prepareDownloadedSongs || settings.prepareFrequentlyPlayed || settings.prepareEligibleLibrary {
            let existing = Set(songs.map(\.videoId))
            let limit: Int
            if settings.prepareEligibleLibrary || settings.priority == .eligibleLibrary {
                limit = 32
            } else if settings.prepareFrequentlyPlayed {
                limit = 18
            } else {
                limit = 12
            }
            songs.append(contentsOf: localCandidates
                .filter { !existing.contains($0.videoId) }
                .filter { !settings.prepareFrequentlyPlayed || settings.prepareEligibleLibrary || library.playCount(for: $0.videoId) > 0 }
                .prefix(limit))
        }
        startPreparation(songs: songs, library: library, replaceExisting: false)
    }

    func prepareFrequentlyPlayed(library: Library, limit: Int = 30) {
        guard settings.enhancedSynchronization else { return }
        let candidates = (library.downloads.map(\.song) + library.importedTracks)
            .uniquedByVideoID()
            .filter { library.playCount(for: $0.videoId) > 0 }
            .sorted { library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId) }
        startPreparation(songs: Array(candidates.prefix(limit)), library: library)
    }

    private func startPreparation(songs: [Song], library: Library, replaceExisting: Bool = true) {
        guard !songs.isEmpty else { return }
        if replaceExisting { preparationTask?.cancel() }
        else if preparationTask != nil { return }
        lastPreparationSummary = LWTPreparationSummary(eligible: songs.count)
        preparationTask = Task { [weak self] in
            guard let self else { return }
            var summary = LWTPreparationSummary(eligible: songs.count)
            for song in songs {
                guard !Task.isCancelled else { break }
                let constraint = preparationConstraint(manual: false)
                guard constraint.allowed else {
                    summary.pending += 1
                    continue
                }
                guard let audioURL = library.offline(song.videoId)?.url else {
                    summary.unsupported += 1
                    continue
                }
                do {
                    let lyrics = try await lyricsForPreparation(song: song)
                    guard let lyrics else {
                        summary.unsupported += 1
                        setStatus(LWTTrackStatus(phase: .missingLyrics, detail: "No authoritative lyrics are available."), for: song.videoId)
                        continue
                    }
                    let hadProvider = providerWordTimingIsUsable(in: lyrics, durationMs: song.durationMs)
                    let enhanced = await enhancedLyrics(
                        for: song,
                        lyrics: lyrics,
                        audioURL: audioURL,
                        durationMs: song.durationMs
                    )
                    if enhanced != nil || hadProvider {
                        summary.prepared += enhanced == nil ? 0 : 1
                        summary.alreadyReady += enhanced == nil ? 1 : 0
                    } else if statusByRecordingID[song.videoId]?.phase == .deferred {
                        summary.pending += 1
                    } else if statusByRecordingID[song.videoId]?.phase == .failed {
                        summary.failed += 1
                    } else {
                        summary.unsupported += 1
                    }
                } catch {
                    summary.failed += 1
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            lastPreparationSummary = summary
            preparationTask = nil
        }
    }

    func cancelPreparation() {
        preparationTask?.cancel()
        preparationTask = nil
        activePreparationCount = 0
    }

    private func lyricsForPreparation(song: Song) async throws -> Lyrics? {
        if let cached = await LyricsCache.shared.get(videoId: song.videoId) {
            return cached
        }
        guard !song.isLocalTrack else { return nil }
        return try await LyricsCache.shared.fetch(
            videoId: song.videoId,
            title: song.title,
            artist: song.artist,
            durationMs: song.durationMs
        )
    }

    // MARK: - Manual timing correction

    func editableRecord(
        for song: Song,
        lyrics: Lyrics,
        audioURL: URL?,
        durationMs: Int64
    ) async -> LWTTimingRecord? {
        guard let audioURL,
              let fingerprint = await audioFingerprint(for: audioURL) else { return nil }
        let effectiveDurationMs = Self.decodedDurationMs(for: audioURL) ?? max(durationMs, song.durationMs)
        if let cached = await LWTTimingCache.shared.record(
            recordingID: song.videoId,
            lyricsHash: lyrics.contentHash,
            durationMs: effectiveDurationMs,
            audioFingerprint: fingerprint
        ) {
            return cached
        }

        // Provider-supplied word timing can be corrected manually even before
        // an on-device generated record exists. The editable copy remains a
        // timing representation only; lyric display text is never edited.
        guard case let .synced(lines, _) = lyrics else { return nil }
        var alignedLines: [LWTAlignedLine] = []
        var alignedWordCount = 0
        var authoritativeWordCount = 0
        for (lineIndex, line) in lines.enumerated() {
            let lineID = "\(song.videoId)-provider-line-\(lineIndex)-\(Lyrics.contentHash(for: line.text))"
            authoritativeWordCount += LWTTextNormalizer.wordTokens(in: line.text).count
            let words = (line.words ?? []).enumerated().map { wordIndex, word in
                LWTAlignedWord(
                    id: "\(lineID)-w\(wordIndex)",
                    originalText: word.text,
                    normalizedText: LWTTextNormalizer.normalize(word.text),
                    startMs: word.startMs,
                    endMs: word.endMs,
                    lineIndex: lineIndex,
                    lineID: lineID,
                    confidence: 0.92,
                    source: .provider,
                    validationStatus: .validated,
                    acousticallyAligned: true
                )
            }
            alignedWordCount += words.count
            alignedLines.append(LWTAlignedLine(
                id: lineID,
                index: lineIndex,
                originalText: line.text,
                startMs: line.startMs,
                endMs: line.endMs,
                words: words,
                confidence: words.isEmpty ? 0 : 0.92,
                validationStatus: words.isEmpty ? .unsupported : .validated
            ))
        }
        guard alignedWordCount > 0 else { return nil }
        return LWTTimingRecord(
            recordingID: song.videoId,
            lyricsHash: lyrics.contentHash,
            durationMs: effectiveDurationMs,
            audioFingerprint: fingerprint,
            source: .provider,
            granularity: .word,
            confidence: 0.92,
            acousticCoverage: Double(alignedWordCount) / Double(max(1, authoritativeWordCount)),
            validationStatus: .validated,
            lines: alignedLines
        )
    }

    /// Stores a user-corrected copy without altering the authoritative lyric
    /// text. Corrections retain measured word boundaries and only change timing.
    func saveManualCorrection(_ input: LWTTimingRecord) async throws {
        var record = input
        record.source = .manual
        record.manuallyCorrected = true
        record.validationStatus = .corrected
        record.lastAccessedAt = Date()
        for lineIndex in record.lines.indices {
            record.lines[lineIndex].validationStatus = record.lines[lineIndex].words.isEmpty ? .unsupported : .corrected
            for wordIndex in record.lines[lineIndex].words.indices {
                record.lines[lineIndex].words[wordIndex].source = .manual
                record.lines[lineIndex].words[wordIndex].manuallyCorrected = true
                if record.lines[lineIndex].words[wordIndex].validationStatus != .unsupported {
                    record.lines[lineIndex].words[wordIndex].validationStatus = .corrected
                }
            }
        }
        try await LWTTimingCache.shared.store(record)
        await refreshCacheMetrics()
        setStatus(status(for: record, phase: .cachedTiming), for: record.recordingID)
    }

    // MARK: - Cache management / manual actions

    func clearGeneratedTimingCache() async {
        await LWTTimingCache.shared.removeAll()
        statusByRecordingID = statusByRecordingID.filter { $0.value.phase == .providerTiming }
        await refreshCacheMetrics()
    }

    func resetTiming(for recordingID: String) async {
        generationTasks[recordingID]?.cancel()
        generationTasks.removeValue(forKey: recordingID)
        await LWTTimingCache.shared.remove(recordingID: recordingID)
        statusByRecordingID.removeValue(forKey: recordingID)
        await refreshCacheMetrics()
    }

    func storageUsageText() -> String {
        ByteCountFormatter.string(fromByteCount: cacheMetrics.storageBytes, countStyle: .file)
    }
}

enum LWTGenerationError: Error, LocalizedError {
    case missingLyrics
    case unavailableAudio

    var errorDescription: String? {
        switch self {
        case .missingLyrics: return "Authoritative lyrics are required before word timing can be generated."
        case .unavailableAudio: return "Listenify does not have a decodable local copy of this recording."
        }
    }
}

private extension Array where Element == Song {
    func uniquedByVideoID() -> [Song] {
        var seen = Set<String>()
        return filter { seen.insert($0.videoId).inserted }
    }
}
