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
    nonisolated static let unsupportedFingerprintsKey = "lyrics.wordTiming.unsupportedFingerprints.v1"
    nonisolated static let analysisFailureAttemptsKey = "lyrics.wordTiming.analysisFailureAttempts.v1"
    nonisolated static let validatedProviderKeysKey = "lyrics.wordTiming.validatedProviderKeys.v1"

    /// The engine is a backend capability, not a configurable feature. These
    /// values are deliberately internal constants: no user setting can disable
    /// synchronization accuracy or make it depend on manual configuration.
    nonisolated static let automaticSettings = LWTSettings(
        enhancedSynchronization: true,
        automaticallyGenerateMissing: true,
        prepareUpcomingSongs: true,
        prepareDownloadedSongs: true,
        prepareFrequentlyPlayed: true,
        prepareEligibleLibrary: true,
        preferProviderTiming: true,
        preferValidatedLocalTiming: true,
        automaticallyRepairInvalidTiming: true,
        advancedVocalAnalysis: true,
        syllableAlignment: false,
        phonemeAlignment: false,
        allowBackgroundPreparation: true,
        prepareWhileCharging: false,
        pauseInLowPowerMode: true,
        quality: .high,
        priority: .eligibleLibrary
    )

    private var settings: LWTSettings { Self.automaticSettings }

    @Published private(set) var statusByRecordingID: [String: LWTTrackStatus] = [:]
    @Published private(set) var cacheMetrics = LWTTimingCacheMetrics()
    @Published private(set) var activePreparationCount = 0
    @Published private(set) var lastPreparationSummary = LWTPreparationSummary.empty

    private struct PreparationJob: Sendable {
        var song: Song
        var priority: Int
        var sequence: UInt64
        var notBefore: Date
    }

    private struct FailureState: Sendable {
        var attempts: Int
        var nextRetry: Date
        var terminal: Bool
    }

    private var generationTasks: [String: Task<Lyrics?, Never>] = [:]
    private var preparationTask: Task<Void, Never>?
    private var preparationWakeupTask: Task<Void, Never>?
    private var pendingPreparationJobs: [String: PreparationJob] = [:]
    private var activePreparationIDs: Set<String> = []
    private var failureStates: [String: FailureState] = [:]
    private var preparationSequence: UInt64 = 0
    private weak var preparationLibrary: Library?
    private var fingerprintCache: [String: String] = [:]
    private var acousticallyValidatedProviderKeys: Set<String> = []

    private init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        Task { await refreshCacheMetrics() }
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
        workPriority: BackgroundWorkPriority = .visibleContent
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
        guard let fingerprint = await audioFingerprint(for: audioURL) else {
            setStatus(LWTTrackStatus(
                phase: .unsupported,
                detail: "This audio file could not be fingerprinted for recording-specific timing."
            ), for: recordingID)
            return nil
        }
        if unsupportedFingerprint(fingerprint) {
            setStatus(LWTTrackStatus(
                phase: .unsupported,
                detail: "This recording is not decodable for timing analysis."
            ), for: recordingID)
            return nil
        }
        guard let decodedDurationMs = Self.decodedDurationMs(for: audioURL) else {
            markUnsupportedFingerprint(fingerprint)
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

        let lyricsHash = lyrics.contentHash
        if let cached = await LWTTimingCache.shared.record(
            recordingID: recordingID,
            lyricsHash: lyricsHash,
            durationMs: effectiveDurationMs,
            audioFingerprint: fingerprint
        ) {
            // Manual corrections already present in legacy user data are never
            // overwritten by automatic regeneration. Otherwise the mandated
            // hierarchy keeps validated provider timing ahead of generated local timing.
            if cached.source == .manual
                || (cached.source == .provider && cached.validationStatus == .corrected)
                || !hasProviderWordTiming {
                setStatus(status(for: cached, phase: .cachedTiming), for: recordingID)
                let enhanced = LWTTimingValidator.applying(record: cached, to: lyrics, repairInvalid: settings.automaticallyRepairInvalidTiming)
                return enhanced == lyrics ? nil : enhanced
            }
        }

        if hasProviderWordTiming {
            let validationKey = "\(fingerprint)|\(lyricsHash)"
            if !acousticallyValidatedProviderKeys.contains(validationKey), !validatedProviderKey(validationKey) {
                let validationDurationMs = effectiveDurationMs
                let corrected = await BackgroundWorkCoordinator.shared.run(lane: .lyrics, priority: workPriority) {
                    await Self.acousticallyCorrectedProviderRecord(
                        lyrics: lyrics,
                        sourceAudioURL: audioURL,
                        recordingID: recordingID,
                        lyricsHash: lyricsHash,
                        audioFingerprint: fingerprint,
                        durationMs: validationDurationMs
                    )
                }
                if let corrected {
                    try? await LWTTimingCache.shared.store(corrected)
                    await refreshCacheMetrics()
                    setStatus(status(for: corrected, phase: .cachedTiming), for: recordingID)
                    let enhanced = LWTTimingValidator.applying(record: corrected, to: lyrics, repairInvalid: settings.automaticallyRepairInvalidTiming)
                    if enhanced != lyrics { return enhanced }
                }
                acousticallyValidatedProviderKeys.insert(validationKey)
                markValidatedProviderKey(validationKey)
                if acousticallyValidatedProviderKeys.count > 256 {
                    acousticallyValidatedProviderKeys.removeAll()
                }
            }
            setStatus(LWTTrackStatus(
                phase: .providerTiming,
                detail: "Validated provider word timing",
                source: .provider,
                granularity: .word,
                validationStatus: .validated
            ), for: recordingID)
            return nil
        }

        if let existing = generationTasks[recordingID] {
            return await existing.value
        }

        let constraint = preparationConstraint(manual: false)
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
                durationMs: effectiveDurationMs,
                workPriority: workPriority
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
        durationMs: Int64,
        workPriority: BackgroundWorkPriority
    ) async -> Lyrics? {
        let recordingID = song.videoId
        activePreparationCount += 1
        setStatus(LWTTrackStatus(phase: .analyzing, detail: "Analyzing accessible audio on device…"), for: recordingID)
        defer { activePreparationCount = max(0, activePreparationCount - 1) }

        let automaticSettings = Self.automaticSettings
        do {
            let outcome = try await BackgroundWorkCoordinator.shared.run(lane: .lyrics, priority: workPriority) {
                try await Self.generate(
                    song: song,
                    lyrics: lyrics,
                    sourceAudioURL: audioURL,
                    audioFingerprint: fingerprint,
                    durationMs: durationMs,
                    settings: automaticSettings
                )
            }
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
            if let transcriptionError = error as? CleanMusicTranscriptionError {
                noteAnalysisFailure(transcriptionError, fingerprint: fingerprint)
            }
            setStatus(LWTTrackStatus(
                phase: .failed,
                detail: "\(error.localizedDescription) [\(String(describing: error))]"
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
        // The automatic lyrics engine must never interrupt music with a
        // permission prompt. It uses speech transcription only when Speech
        // access has already been authorized through an explicit feature.
        let transcription = try await CleanMusicTranscriber().transcribe(
            sourceURL: analysisURL,
            languageHint: languageHint,
            requestAuthorization: false
        )
        try Task.checkCancellation()
        let recognizedWords = settings.advancedVocalAnalysis
            ? await LWTAcousticBoundaryAnalyzer.refineRecognizedWords(transcription.words, audioURL: analysisURL)
            : transcription.words
        let lastAuthoritativeEnd = authoritativeLines.compactMap(\.endMs).max() ?? 0
        let timingOverrunsRecording = durationMs > 0
            && lastAuthoritativeEnd > durationMs + 2_500
            && Double(lastAuthoritativeEnd) > Double(durationMs) * 1.12
        // Existing line synchronization is a useful alignment prior only when
        // it belongs to this recording. If it materially overruns the decoded
        // file, treating it as authoritative would clamp real vocal evidence
        // into impossible boundaries and preserve a wrong-recording match.
        let alignmentInput = timingOverrunsRecording
            ? authoritativeLines.map { LWTAuthoritativeLine(index: $0.index, text: $0.text) }
            : authoritativeLines
        let result = await Task.detached(priority: .utility) {
            LWTAlignmentEngine().align(
                authoritativeLines: alignmentInput,
                recognizedWords: recognizedWords,
                durationMs: durationMs,
                languageCode: transcription.languageCode ?? languageHint,
                recordingID: song.videoId
            )
        }.value
        return GenerationOutcome(result: result, languageCode: transcription.languageCode ?? languageHint)
    }

    /// Uses bounded acoustic evidence to correct provider boundaries that are
    /// structurally valid but early/late for this exact recording. If evidence
    /// is absent the original provider timing remains authoritative; if only a
    /// few isolated boundaries move, the provider timing is also treated as
    /// reliable. Persistent correction requires a broad correction pattern so
    /// one noisy onset cannot override a good provider transcript.
    private nonisolated static func acousticallyCorrectedProviderRecord(
        lyrics: Lyrics,
        sourceAudioURL: URL,
        recordingID: String,
        lyricsHash: String,
        audioFingerprint: String,
        durationMs: Int64
    ) async -> LWTTimingRecord? {
        guard case let .synced(lines, _) = lyrics else { return nil }
        var originals: [LyricWord] = []
        var owners: [(lineIndex: Int, wordIndex: Int)] = []
        for (lineIndex, line) in lines.enumerated() {
            guard let words = line.words else { continue }
            for (wordIndex, word) in words.enumerated() {
                originals.append(word)
                owners.append((lineIndex, wordIndex))
            }
        }
        guard originals.count >= 6 else { return nil }

        let analysisURL: URL
        if let stems = await SingStemCache.shared.stems(for: recordingID, sourceURL: sourceAudioURL) {
            analysisURL = stems.vocalsURL
        } else {
            analysisURL = sourceAudioURL
        }
        let refined = await LWTAcousticBoundaryAnalyzer.refineRecognizedWords(originals, audioURL: analysisURL)
        guard refined.count == originals.count else { return nil }

        var significantlyAdjusted = 0
        var totalAdjustment: Int64 = 0
        for (original, corrected) in zip(originals, refined) {
            let adjustment = abs(corrected.startMs - original.startMs) + abs(corrected.endMs - original.endMs)
            totalAdjustment += adjustment
            if adjustment >= 45 { significantlyAdjusted += 1 }
        }
        let correctionRatio = Double(significantlyAdjusted) / Double(originals.count)
        guard significantlyAdjusted >= 2, correctionRatio >= 0.14 else { return nil }

        var correctedByOwner: [Int: [Int: LyricWord]] = [:]
        for (index, owner) in owners.enumerated() {
            correctedByOwner[owner.lineIndex, default: [:]][owner.wordIndex] = refined[index]
        }

        let alignedLines: [LWTAlignedLine] = lines.enumerated().compactMap { lineIndex, line in
            guard let words = line.words, !words.isEmpty else { return nil }
            let lineID = "\(recordingID)-line-\(lineIndex)-\(Lyrics.contentHash(for: line.text))"
            let alignedWords: [LWTAlignedWord] = words.enumerated().map { wordIndex, providerWord in
                let corrected = correctedByOwner[lineIndex]?[wordIndex] ?? providerWord
                let moved = corrected.startMs != providerWord.startMs || corrected.endMs != providerWord.endMs
                return LWTAlignedWord(
                    id: "\(lineID)-w\(wordIndex)",
                    originalText: providerWord.text,
                    normalizedText: LWTTextNormalizer.normalize(providerWord.text),
                    startMs: corrected.startMs,
                    endMs: corrected.endMs,
                    lineIndex: lineIndex,
                    lineID: lineID,
                    confidence: moved ? 0.76 : 0.88,
                    source: .provider,
                    validationStatus: moved ? .corrected : .validated,
                    acousticallyAligned: true
                )
            }
            return LWTAlignedLine(
                id: lineID,
                index: lineIndex,
                originalText: line.text,
                startMs: line.startMs,
                endMs: line.endMs,
                words: alignedWords,
                confidence: alignedWords.map(\.confidence).reduce(0, +) / Double(max(1, alignedWords.count)),
                validationStatus: .corrected
            )
        }
        guard !alignedLines.isEmpty else { return nil }
        let averageAdjustment = Double(totalAdjustment) / Double(max(1, originals.count)) / 1000
        let confidence = max(0.52, min(0.9, 0.82 - averageAdjustment * 0.03 + correctionRatio * 0.08))
        return LWTTimingRecord(
            recordingID: recordingID,
            lyricsHash: lyricsHash,
            durationMs: durationMs,
            audioFingerprint: audioFingerprint,
            source: .provider,
            granularity: .word,
            confidence: confidence,
            acousticCoverage: 1,
            validationStatus: .corrected,
            languageCode: nil,
            lines: alignedLines
        )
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

    /// Uses an existing vocal stem when available. When no validated timing
    /// exists, the resource-scheduled generation path may invoke Listenify's
    /// existing Sing separation pipeline because vocal isolation materially
    /// improves sung-word transcription and acoustic boundary evidence.
    private nonisolated static func analysisAudioURL(
        for song: Song,
        sourceAudioURL: URL,
        settings: LWTSettings
    ) async throws -> URL {
        // Listenify Engine mode never uses third-party separation models or their cached stems.
        guard SingBackendAuthorization.shared.allowsLegacyModelAccess("LyricsWordTiming.analysisAudioURL") else {
            return sourceAudioURL
        }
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

    private func validatedProviderKey(_ key: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.validatedProviderKeysKey) ?? []).contains(key)
    }

    private func markValidatedProviderKey(_ key: String) {
        var values = UserDefaults.standard.stringArray(forKey: Self.validatedProviderKeysKey) ?? []
        guard !values.contains(key) else { return }
        values.append(key)
        if values.count > 384 { values.removeFirst(values.count - 384) }
        UserDefaults.standard.set(values, forKey: Self.validatedProviderKeysKey)
    }

    private func noteAnalysisFailure(_ error: CleanMusicTranscriptionError, fingerprint: String) {
        // Permission is environmental and can later be granted deliberately;
        // do not turn a private silent fallback denial into a permanent audio
        // capability verdict. Decode and persistent recognition failures are
        // recording/device specific, bounded, and remembered across launches.
        if case .notAuthorized = error { return }
        var attempts = analysisFailureAttempts()
        let next = (attempts[fingerprint] ?? 0) + 1
        attempts[fingerprint] = next
        if attempts.count > 384 {
            attempts = Dictionary(attempts.sorted { $0.value < $1.value }.suffix(256), uniquingKeysWith: { lhs, _ in lhs })
        }
        UserDefaults.standard.set(attempts, forKey: Self.analysisFailureAttemptsKey)

        let terminal: Bool
        switch error {
        case .emptyAudio, .noDecodableAudio:
            terminal = true
        case .noSpeechRecognized:
            terminal = next >= 2
        case .unavailable, .recognizerUnavailable, .timedOut, .failed:
            terminal = next >= 3
        case .notAuthorized:
            terminal = false
        }
        if terminal { markUnsupportedFingerprint(fingerprint) }
    }

    private func analysisFailureAttempts() -> [String: Int] {
        UserDefaults.standard.dictionary(forKey: Self.analysisFailureAttemptsKey) as? [String: Int] ?? [:]
    }

    private func unsupportedFingerprint(_ fingerprint: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.unsupportedFingerprintsKey) ?? []).contains(fingerprint)
    }

    private func markUnsupportedFingerprint(_ fingerprint: String) {
        var values = UserDefaults.standard.stringArray(forKey: Self.unsupportedFingerprintsKey) ?? []
        guard !values.contains(fingerprint) else { return }
        values.append(fingerprint)
        if values.count > 256 { values.removeFirst(values.count - 256) }
        UserDefaults.standard.set(values, forKey: Self.unsupportedFingerprintsKey)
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
        Self.logEvent(status: status, recordingID: recordingID)
    }

    /// Internal diagnostics only. These records are intentionally not rendered
    /// anywhere in the user interface; they exist so synchronization failures
    /// can be investigated without exposing engine state to users.
    private nonisolated static func logEvent(status: LWTTrackStatus, recordingID: String) {
        let directory = OpenTuneCacheLocations.authoritativeRoot.appendingPathComponent("LyricsWordTiming", isDirectory: true)
        let url = directory.appendingPathComponent("engine-events.jsonl")
        let object: [String: Any] = [
            "timestamp": Date().timeIntervalSince1970,
            "recordingID": recordingID,
            "phase": String(describing: status.phase),
            "detail": status.detail,
            "confidence": status.confidence ?? 0,
            "coverage": status.acousticCoverage ?? 0,
            "validation": status.validationStatus.map { String(describing: $0) } ?? "none"
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: Data(line.utf8))
                } else {
                    try Data(line.utf8).write(to: url, options: .atomic)
                }
            } catch {
                // Diagnostics must never affect playback or lyrics rendering.
            }
        }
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

    /// Automatically prepares songs whose audio Listenify already possesses.
    /// Jobs are unique, prioritized, cancellable, and processed through the
    /// shared resource coordinator; no user action starts or manages them.
    func prepareDownloadedMusic(library: Library, limit: Int = 40) {
        let candidates = prioritizedLocalCandidates(library: library, limit: limit)
        schedulePreparation(candidates, library: library)
    }

    /// Downloads and imports call this as soon as authorized audio exists; the
    /// songs are eligible immediately but still yield to playback resources.
    func prepareNewlyAvailable(_ songs: [Song], library: Library) {
        schedulePreparation(Array(songs.enumerated()).map { ($0.element, 6 + $0.offset) }, library: library)
    }

    func prepareUpcoming(_ upcoming: [Song], library: Library) {
        var jobs = Array(upcoming.prefix(4).enumerated()).map { ($0.element, 4 + $0.offset) }
        let upcomingIDs = Set(jobs.map { $0.0.videoId })
        jobs.append(contentsOf: prioritizedLocalCandidates(library: library, limit: 32)
            .filter { !upcomingIDs.contains($0.0.videoId) }
            .map { ($0.0, $0.1 + 10) })
        schedulePreparation(jobs, library: library)
    }

    func prepareFrequentlyPlayed(library: Library, limit: Int = 30) {
        let candidates = prioritizedLocalCandidates(library: library, limit: limit)
            .filter { library.playCount(for: $0.0.videoId) > 0 }
        schedulePreparation(candidates, library: library)
    }

    /// Library intelligence ordering: favorites and frequently/recently played
    /// recordings precede other downloaded or imported eligible content. Only
    /// local authorized audio enters the queue; streaming DRM is never touched.
    private func prioritizedLocalCandidates(library: Library, limit: Int) -> [(Song, Int)] {
        let local = (library.downloads.map(\.song) + library.importedTracks).uniquedByVideoID()
        var recentOrder: [String: Int] = [:]
        for (offset, song) in library.recent.enumerated() where recentOrder[song.videoId] == nil {
            recentOrder[song.videoId] = offset
        }
        func priority(for song: Song) -> Int {
            let plays = library.playCount(for: song.videoId)
            if library.isLiked(song), plays > 0 { return 12 }
            if plays >= 8 { return 16 }
            if plays > 0 { return 22 }
            if let recent = recentOrder[song.videoId] { return 28 + min(recent, 10) }
            if library.isLiked(song) { return 34 }
            return library.downloadedIds.contains(song.videoId) ? 42 : 50
        }
        let pairs: [(Song, Int)] = local.map { song in
            (song, priority(for: song))
        }
        let ordered = pairs.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            return lhs.0.title.localizedCaseInsensitiveCompare(rhs.0.title) == .orderedAscending
        }
        return Array(ordered.prefix(limit))
    }

    private func schedulePreparation(_ candidates: [(Song, Int)], library: Library) {
        guard !candidates.isEmpty else { return }
        preparationLibrary = library
        var added = 0
        for (song, priority) in candidates {
            let id = song.videoId
            guard !activePreparationIDs.contains(id), generationTasks[id] == nil else { continue }
            if let phase = statusByRecordingID[id]?.phase,
               [.providerTiming, .cachedTiming, .generatedTiming].contains(phase) { continue }
            if library.offline(id) != nil, statusByRecordingID[id]?.phase == .missingAudio {
                failureStates.removeValue(forKey: id)
            }
            if let failure = failureStates[id], failure.terminal || failure.nextRetry > Date() { continue }
            if var existing = pendingPreparationJobs[id] {
                existing.priority = min(existing.priority, priority)
                pendingPreparationJobs[id] = existing
                continue
            }
            preparationSequence &+= 1
            pendingPreparationJobs[id] = PreparationJob(
                song: song,
                priority: priority,
                sequence: preparationSequence,
                notBefore: .distantPast
            )
            added += 1
        }
        guard added > 0 || !pendingPreparationJobs.isEmpty else { return }
        lastPreparationSummary.eligible = max(lastPreparationSummary.eligible, pendingPreparationJobs.count)
        ensurePreparationWorker()
    }

    private func ensurePreparationWorker() {
        guard preparationTask == nil else { return }
        preparationWakeupTask?.cancel()
        preparationWakeupTask = nil
        preparationTask = Task { [weak self] in
            guard let self else { return }
            await self.runPreparationWorker()
        }
    }

    private func runPreparationWorker() async {
        defer { preparationTask = nil }
        var summary = lastPreparationSummary
        while !Task.isCancelled {
            guard let library = preparationLibrary else { break }
            let now = Date()
            let due = pendingPreparationJobs.values
                .filter { $0.notBefore <= now }
                .sorted { $0.priority != $1.priority ? $0.priority < $1.priority : $0.sequence < $1.sequence }
            guard let job = due.first else {
                if let next = pendingPreparationJobs.values.map(\.notBefore).min() {
                    schedulePreparationWakeup(at: next)
                }
                break
            }
            pendingPreparationJobs.removeValue(forKey: job.song.videoId)
            activePreparationIDs.insert(job.song.videoId)
            summary.eligible = max(summary.eligible, pendingPreparationJobs.count + activePreparationIDs.count)
            await processPreparationJob(job, library: library, summary: &summary)
            activePreparationIDs.remove(job.song.videoId)
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        summary.pending += pendingPreparationJobs.count
        lastPreparationSummary = summary
    }

    private func processPreparationJob(_ inputJob: PreparationJob, library: Library, summary: inout LWTPreparationSummary) async {
        var job = inputJob
        let id = job.song.videoId
        let constraint = preparationConstraint(manual: false)
        guard constraint.allowed else {
            job.notBefore = Date().addingTimeInterval(5 * 60)
            pendingPreparationJobs[id] = job
            schedulePreparationWakeup(at: job.notBefore)
            summary.pending += 1
            return
        }
        guard let audioURL = library.offline(id)?.url else {
            setStatus(LWTTrackStatus(
                phase: .missingAudio,
                detail: "Timing preparation is waiting for an authorized local copy."
            ), for: id)
            noteRetry(for: job, after: 15 * 60, terminal: false)
            summary.unsupported += 1
            return
        }
        do {
            let lyrics = try await lyricsForPreparation(song: job.song)
            guard let lyrics else {
                setStatus(LWTTrackStatus(phase: .missingLyrics, detail: "No authoritative lyrics are available."), for: id)
                noteRetry(for: job, after: 6 * 3_600, terminal: false)
                summary.unsupported += 1
                return
            }
            let hadProvider = providerWordTimingIsUsable(in: lyrics, durationMs: job.song.durationMs)
            let enhanced = await enhancedLyrics(
                for: job.song,
                lyrics: lyrics,
                audioURL: audioURL,
                durationMs: job.song.durationMs,
                workPriority: job.priority <= 12 ? .upcomingPlayback : .aiAndTranslation
            )
            let phase = statusByRecordingID[id]?.phase
            if enhanced != nil {
                failureStates.removeValue(forKey: id)
                summary.prepared += 1
            } else if hadProvider || phase == .cachedTiming || phase == .generatedTiming || phase == .providerTiming {
                failureStates.removeValue(forKey: id)
                summary.alreadyReady += 1
            } else if phase == .deferred {
                noteRetry(for: job, after: 10 * 60, terminal: false)
                summary.pending += 1
            } else if phase == .failed {
                noteRetry(for: job, after: failureStates[id].map { $0.attempts >= 1 ? 3_600 : 600 } ?? 600, terminal: false)
                summary.failed += 1
            } else if phase == .unsupported {
                noteRetry(for: job, after: .infinity, terminal: true)
                summary.unsupported += 1
            } else {
                summary.unsupported += 1
            }
        } catch is CancellationError {
            job.notBefore = Date().addingTimeInterval(60)
            pendingPreparationJobs[id] = job
        } catch {
            noteRetry(for: job, after: 600, terminal: false)
            summary.failed += 1
        }
    }

    private func noteRetry(for job: PreparationJob, after: TimeInterval, terminal: Bool) {
        let id = job.song.videoId
        let attempts = (failureStates[id]?.attempts ?? 0) + 1
        let permanentlyTerminal = terminal || attempts >= 3
        let retryDate = permanentlyTerminal ? .distantFuture : Date().addingTimeInterval(after)
        failureStates[id] = FailureState(attempts: attempts, nextRetry: retryDate, terminal: permanentlyTerminal)
        guard !permanentlyTerminal else { return }
        var copy = job
        copy.notBefore = retryDate
        pendingPreparationJobs[id] = copy
        schedulePreparationWakeup(at: retryDate)
    }

    private func schedulePreparationWakeup(at date: Date) {
        guard date < .distantFuture else { return }
        guard preparationWakeupTask == nil else { return }
        preparationWakeupTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, date.timeIntervalSinceNow) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.preparationWakeupTask = nil
            self.ensurePreparationWorker()
        }
    }

    func cancelPreparation() {
        preparationTask?.cancel()
        preparationTask = nil
        preparationWakeupTask?.cancel()
        preparationWakeupTask = nil
        pendingPreparationJobs.removeAll()
        activePreparationIDs.removeAll()
        activePreparationCount = 0
    }

    private func lyricsForPreparation(song: Song) async throws -> Lyrics? {
        if let cached = await LyricsCache.shared.get(videoId: song.videoId) {
            return cached
        }
        return try await LyricsCache.shared.fetch(
            videoId: song.videoId,
            title: song.title,
            artist: song.artist,
            durationMs: song.durationMs
        )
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
