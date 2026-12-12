import Foundation

// MARK: - Lyrics Word Timing (LWT)
//
// Foundation-only timing model, validation, sequence alignment and persistent
// catalog used by the lightweight production lyrics system. The app target
// supplies the actual audio transcription; this file deliberately contains no
// Speech, AVFoundation, SwiftUI, or StyleKit dependencies.

public enum LWTTimingSource: String, Codable, CaseIterable, Sendable {
    case provider
    case generatedOnDevice
    case manual
    case unknown
}

public enum LWTSynchronizationGranularity: String, Codable, CaseIterable, Sendable {
    case track
    case section
    case line
    case phrase
    case word
    case syllable
    case phoneme
}

public enum LWTValidationStatus: String, Codable, CaseIterable, Sendable {
    case validated
    case corrected
    case estimated
    case unsupported
    case failed
}

public enum LWTPreparationQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case fast
    case balanced
    case high

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fast: return "Fast"
        case .balanced: return "Balanced"
        case .high: return "High Quality"
        }
    }
}

public enum LWTPreparationPriority: String, Codable, CaseIterable, Identifiable, Sendable {
    case currentSongOnly
    case currentAndUpcoming
    case downloadedMusic
    case frequentlyPlayed
    case eligibleLibrary
    case manual

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .currentSongOnly: return "Current Song Only"
        case .currentAndUpcoming: return "Current + Upcoming"
        case .downloadedMusic: return "Downloaded Music"
        case .frequentlyPlayed: return "Frequently Played"
        case .eligibleLibrary: return "Eligible Library"
        case .manual: return "Manual Only"
        }
    }
}

public struct LWTSettings: Codable, Hashable, Sendable {
    public var enhancedSynchronization: Bool
    public var automaticallyGenerateMissing: Bool
    public var prepareUpcomingSongs: Bool
    public var prepareDownloadedSongs: Bool
    public var prepareFrequentlyPlayed: Bool
    public var prepareEligibleLibrary: Bool
    public var preferProviderTiming: Bool
    public var preferValidatedLocalTiming: Bool
    public var automaticallyRepairInvalidTiming: Bool
    public var advancedVocalAnalysis: Bool
    public var syllableAlignment: Bool
    public var phonemeAlignment: Bool
    public var allowBackgroundPreparation: Bool
    public var prepareWhileCharging: Bool
    public var pauseInLowPowerMode: Bool
    public var quality: LWTPreparationQuality
    public var priority: LWTPreparationPriority

    public init(
        enhancedSynchronization: Bool = true,
        automaticallyGenerateMissing: Bool = true,
        prepareUpcomingSongs: Bool = true,
        prepareDownloadedSongs: Bool = false,
        prepareFrequentlyPlayed: Bool = false,
        prepareEligibleLibrary: Bool = false,
        preferProviderTiming: Bool = true,
        preferValidatedLocalTiming: Bool = false,
        automaticallyRepairInvalidTiming: Bool = true,
        advancedVocalAnalysis: Bool = true,
        syllableAlignment: Bool = false,
        phonemeAlignment: Bool = false,
        allowBackgroundPreparation: Bool = false,
        prepareWhileCharging: Bool = false,
        pauseInLowPowerMode: Bool = true,
        quality: LWTPreparationQuality = .balanced,
        priority: LWTPreparationPriority = .currentAndUpcoming
    ) {
        self.enhancedSynchronization = enhancedSynchronization
        self.automaticallyGenerateMissing = automaticallyGenerateMissing
        self.prepareUpcomingSongs = prepareUpcomingSongs
        self.prepareDownloadedSongs = prepareDownloadedSongs
        self.prepareFrequentlyPlayed = prepareFrequentlyPlayed
        self.prepareEligibleLibrary = prepareEligibleLibrary
        self.preferProviderTiming = preferProviderTiming
        self.preferValidatedLocalTiming = preferValidatedLocalTiming
        self.automaticallyRepairInvalidTiming = automaticallyRepairInvalidTiming
        self.advancedVocalAnalysis = advancedVocalAnalysis
        self.syllableAlignment = syllableAlignment
        self.phonemeAlignment = phonemeAlignment
        self.allowBackgroundPreparation = allowBackgroundPreparation
        self.prepareWhileCharging = prepareWhileCharging
        self.pauseInLowPowerMode = pauseInLowPowerMode
        self.quality = quality
        self.priority = priority
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = LWTSettings()
        enhancedSynchronization = try c.decodeIfPresent(Bool.self, forKey: .enhancedSynchronization) ?? base.enhancedSynchronization
        automaticallyGenerateMissing = try c.decodeIfPresent(Bool.self, forKey: .automaticallyGenerateMissing) ?? base.automaticallyGenerateMissing
        prepareUpcomingSongs = try c.decodeIfPresent(Bool.self, forKey: .prepareUpcomingSongs) ?? base.prepareUpcomingSongs
        prepareDownloadedSongs = try c.decodeIfPresent(Bool.self, forKey: .prepareDownloadedSongs) ?? base.prepareDownloadedSongs
        prepareFrequentlyPlayed = try c.decodeIfPresent(Bool.self, forKey: .prepareFrequentlyPlayed) ?? base.prepareFrequentlyPlayed
        prepareEligibleLibrary = try c.decodeIfPresent(Bool.self, forKey: .prepareEligibleLibrary) ?? base.prepareEligibleLibrary
        preferProviderTiming = try c.decodeIfPresent(Bool.self, forKey: .preferProviderTiming) ?? base.preferProviderTiming
        preferValidatedLocalTiming = try c.decodeIfPresent(Bool.self, forKey: .preferValidatedLocalTiming) ?? base.preferValidatedLocalTiming
        automaticallyRepairInvalidTiming = try c.decodeIfPresent(Bool.self, forKey: .automaticallyRepairInvalidTiming) ?? base.automaticallyRepairInvalidTiming
        advancedVocalAnalysis = try c.decodeIfPresent(Bool.self, forKey: .advancedVocalAnalysis) ?? base.advancedVocalAnalysis
        syllableAlignment = try c.decodeIfPresent(Bool.self, forKey: .syllableAlignment) ?? base.syllableAlignment
        phonemeAlignment = try c.decodeIfPresent(Bool.self, forKey: .phonemeAlignment) ?? base.phonemeAlignment
        allowBackgroundPreparation = try c.decodeIfPresent(Bool.self, forKey: .allowBackgroundPreparation) ?? base.allowBackgroundPreparation
        prepareWhileCharging = try c.decodeIfPresent(Bool.self, forKey: .prepareWhileCharging) ?? base.prepareWhileCharging
        pauseInLowPowerMode = try c.decodeIfPresent(Bool.self, forKey: .pauseInLowPowerMode) ?? base.pauseInLowPowerMode
        quality = try c.decodeIfPresent(LWTPreparationQuality.self, forKey: .quality) ?? base.quality
        priority = try c.decodeIfPresent(LWTPreparationPriority.self, forKey: .priority) ?? base.priority
    }
}

public struct LWTTimingSpan: Codable, Hashable, Sendable {
    public var startMs: Int64
    public var endMs: Int64
    public var text: String
    public var confidence: Double

    public init(startMs: Int64, endMs: Int64, text: String, confidence: Double) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.confidence = confidence
    }
}

public struct LWTAlignedWord: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var originalText: String
    public var normalizedText: String
    public var startMs: Int64
    public var endMs: Int64
    public var lineIndex: Int
    public var lineID: String
    public var sectionID: String?
    public var languageCode: String?
    public var performerID: String?
    public var confidence: Double
    public var source: LWTTimingSource
    public var syllables: [LWTTimingSpan]?
    public var phonemes: [LWTTimingSpan]?
    public var validationStatus: LWTValidationStatus
    public var manuallyCorrected: Bool
    /// True when this boundary came from a recognized acoustically-timed word;
    /// false when it was interpolated inside validated surrounding boundaries.
    public var acousticallyAligned: Bool

    public init(
        id: String,
        originalText: String,
        normalizedText: String,
        startMs: Int64,
        endMs: Int64,
        lineIndex: Int,
        lineID: String,
        sectionID: String? = nil,
        languageCode: String? = nil,
        performerID: String? = nil,
        confidence: Double,
        source: LWTTimingSource,
        syllables: [LWTTimingSpan]? = nil,
        phonemes: [LWTTimingSpan]? = nil,
        validationStatus: LWTValidationStatus,
        manuallyCorrected: Bool = false,
        acousticallyAligned: Bool
    ) {
        self.id = id
        self.originalText = originalText
        self.normalizedText = normalizedText
        self.startMs = startMs
        self.endMs = endMs
        self.lineIndex = lineIndex
        self.lineID = lineID
        self.sectionID = sectionID
        self.languageCode = languageCode
        self.performerID = performerID
        self.confidence = confidence
        self.source = source
        self.syllables = syllables
        self.phonemes = phonemes
        self.validationStatus = validationStatus
        self.manuallyCorrected = manuallyCorrected
        self.acousticallyAligned = acousticallyAligned
    }

    public var durationMs: Int64 { endMs - startMs }
}

public struct LWTAuthoritativeLine: Codable, Hashable, Sendable {
    public var index: Int
    public var text: String
    public var startMs: Int64?
    public var endMs: Int64?

    public init(index: Int, text: String, startMs: Int64? = nil, endMs: Int64? = nil) {
        self.index = index
        self.text = text
        self.startMs = startMs
        self.endMs = endMs
    }

    public var hasTiming: Bool {
        guard let startMs, let endMs else { return false }
        return startMs >= 0 && endMs > startMs
    }
}

public struct LWTAlignedLine: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var index: Int
    public var originalText: String
    public var startMs: Int64?
    public var endMs: Int64?
    public var words: [LWTAlignedWord]
    public var confidence: Double
    public var validationStatus: LWTValidationStatus

    public init(
        id: String,
        index: Int,
        originalText: String,
        startMs: Int64?,
        endMs: Int64?,
        words: [LWTAlignedWord],
        confidence: Double,
        validationStatus: LWTValidationStatus
    ) {
        self.id = id
        self.index = index
        self.originalText = originalText
        self.startMs = startMs
        self.endMs = endMs
        self.words = words
        self.confidence = confidence
        self.validationStatus = validationStatus
    }

    public var acousticCoverage: Double {
        guard !words.isEmpty else { return 0 }
        return Double(words.filter(\.acousticallyAligned).count) / Double(words.count)
    }
}

public struct LWTAlignmentResult: Codable, Hashable, Sendable {
    public var lines: [LWTAlignedLine]
    public var granularity: LWTSynchronizationGranularity
    public var confidence: Double
    public var acousticCoverage: Double
    public var validationStatus: LWTValidationStatus
    public var failureReason: String?
    public var alignedWordCount: Int
    public var authoritativeWordCount: Int
    public var processingSeconds: Double

    public init(
        lines: [LWTAlignedLine],
        granularity: LWTSynchronizationGranularity,
        confidence: Double,
        acousticCoverage: Double,
        validationStatus: LWTValidationStatus,
        failureReason: String? = nil,
        alignedWordCount: Int,
        authoritativeWordCount: Int,
        processingSeconds: Double
    ) {
        self.lines = lines
        self.granularity = granularity
        self.confidence = confidence
        self.acousticCoverage = acousticCoverage
        self.validationStatus = validationStatus
        self.failureReason = failureReason
        self.alignedWordCount = alignedWordCount
        self.authoritativeWordCount = authoritativeWordCount
        self.processingSeconds = processingSeconds
    }

    public var publishable: Bool {
        validationStatus != .failed && validationStatus != .unsupported
            && acousticCoverage >= 0.28
            && confidence >= 0.32
            && lines.contains { !$0.words.isEmpty }
    }
}

public struct LWTTimingRecord: Codable, Hashable, Sendable {
    public static let currentAlignmentVersion = 3

    public var recordingID: String
    public var lyricsHash: String
    public var durationMs: Int64
    public var audioFingerprint: String
    public var alignmentVersion: Int
    public var createdAt: Date
    public var lastAccessedAt: Date
    public var source: LWTTimingSource
    public var granularity: LWTSynchronizationGranularity
    public var confidence: Double
    public var acousticCoverage: Double
    public var validationStatus: LWTValidationStatus
    public var languageCode: String?
    public var lines: [LWTAlignedLine]
    public var manuallyCorrected: Bool

    public init(
        recordingID: String,
        lyricsHash: String,
        durationMs: Int64,
        audioFingerprint: String,
        alignmentVersion: Int = LWTTimingRecord.currentAlignmentVersion,
        createdAt: Date = Date(),
        lastAccessedAt: Date = Date(),
        source: LWTTimingSource,
        granularity: LWTSynchronizationGranularity,
        confidence: Double,
        acousticCoverage: Double,
        validationStatus: LWTValidationStatus,
        languageCode: String? = nil,
        lines: [LWTAlignedLine],
        manuallyCorrected: Bool = false
    ) {
        self.recordingID = recordingID
        self.lyricsHash = lyricsHash
        self.durationMs = durationMs
        self.audioFingerprint = audioFingerprint
        self.alignmentVersion = alignmentVersion
        self.createdAt = createdAt
        self.lastAccessedAt = lastAccessedAt
        self.source = source
        self.granularity = granularity
        self.confidence = confidence
        self.acousticCoverage = acousticCoverage
        self.validationStatus = validationStatus
        self.languageCode = languageCode
        self.lines = lines
        self.manuallyCorrected = manuallyCorrected
    }

    public var cacheKey: String {
        LWTTimingCache.key(recordingID: recordingID, lyricsHash: lyricsHash, durationMs: durationMs, audioFingerprint: audioFingerprint)
    }

    public func valid(forLyricsHash lyricsHash: String, durationMs: Int64, audioFingerprint: String) -> Bool {
        guard alignmentVersion == Self.currentAlignmentVersion else { return false }
        guard self.lyricsHash == lyricsHash, self.audioFingerprint == audioFingerprint else { return false }
        // Duration metadata is not an invalidation input: the cache key and
        // fingerprint identify the actual decoded recording, while catalog or
        // player duration metadata may legitimately differ by several seconds.
        _ = durationMs
        return validationStatus == .validated || validationStatus == .corrected || validationStatus == .estimated
    }
}

public struct LWTTimingCacheMetrics: Codable, Hashable, Sendable {
    public var entryCount: Int
    public var storageBytes: Int64
    public var validatedCount: Int
    public var correctedCount: Int
    public var estimatedCount: Int

    public init(entryCount: Int = 0, storageBytes: Int64 = 0, validatedCount: Int = 0, correctedCount: Int = 0, estimatedCount: Int = 0) {
        self.entryCount = entryCount
        self.storageBytes = storageBytes
        self.validatedCount = validatedCount
        self.correctedCount = correctedCount
        self.estimatedCount = estimatedCount
    }
}

// MARK: - Timing normalization and alignment

public enum LWTTextNormalizer {
    public static func wordTokens(in text: String) -> [String] {
        text.components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let scalarText = String(folded.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar)
        })
        return scalarText.lowercased()
    }

    public static func lexicalSimilarity(_ lhs: String, _ rhs: String) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        if lhs == rhs { return 1 }
        if lhs.count > 3, rhs.count > 3, (lhs.hasPrefix(rhs) || rhs.hasPrefix(lhs)) {
            let ratio = Double(min(lhs.count, rhs.count)) / Double(max(lhs.count, rhs.count))
            return ratio >= 0.65 ? 0.62 * ratio : 0
        }
        let distance = editDistance(lhs, rhs)
        let longest = max(lhs.count, rhs.count)
        if longest >= 5, distance <= 1 { return 0.76 }
        if longest >= 7, distance <= 2 { return 0.62 }
        return 0
    }

    private static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        if abs(a.count - b.count) > 2 { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(substitution, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}

public struct LWTAlignmentEngine: Sendable {
    public init() {}

    private struct Token: Sendable {
        var globalIndex: Int
        var lineIndex: Int
        var wordIndex: Int
        var original: String
        var normalized: String
    }

    private struct Pairing: Sendable {
        var tokenIndex: Int
        var recognizedIndex: Int
        var similarity: Double
    }

    /// Aligns authoritative lyric words to acoustically-timed recognized words.
    /// Recognized timestamps are treated as measurements; unmatched lyric words
    /// are interpolated only inside surrounding validated boundaries and are
    /// explicitly marked `acousticallyAligned == false` / `.estimated`.
    public func align(
        authoritativeLines: [LWTAuthoritativeLine],
        recognizedWords: [LyricWord],
        durationMs: Int64,
        languageCode: String?,
        recordingID: String
    ) -> LWTAlignmentResult {
        let started = Date()
        var tokens: [Token] = []
        tokens.reserveCapacity(600)
        var tokenCountByLine: [Int: Int] = [:]
        for line in authoritativeLines {
            for (wordIndex, original) in LWTTextNormalizer.wordTokens(in: line.text).enumerated() {
                let normalized = LWTTextNormalizer.normalize(original)
                guard !normalized.isEmpty else { continue }
                tokenCountByLine[line.index, default: 0] += 1
                tokens.append(Token(
                    globalIndex: tokens.count,
                    lineIndex: line.index,
                    wordIndex: wordIndex,
                    original: original,
                    normalized: normalized
                ))
            }
        }

        let recognized = recognizedWords
            .filter { $0.endMs > $0.startMs && $0.startMs >= 0 }
            .sorted { $0.startMs < $1.startMs }
        let recognizedNormalized = recognized.map { LWTTextNormalizer.normalize($0.text) }
        guard !tokens.isEmpty else {
            return failure("The lyrics contain no alignable words.", started: started)
        }
        guard !recognized.isEmpty else {
            return failure("No acoustically timed vocals were recognized.", started: started)
        }
        guard tokens.count <= 2_500, recognized.count <= 3_000, tokens.count * recognized.count <= 4_500_000 else {
            return greedyFallback(
                authoritativeLines: authoritativeLines,
                tokens: tokens,
                recognizedWords: recognized,
                recognizedNormalized: recognizedNormalized,
                durationMs: durationMs,
                languageCode: languageCode,
                recordingID: recordingID,
                started: started
            )
        }

        let pairings = globalPairings(tokens: tokens, recognizedNormalized: recognizedNormalized)
        return makeResult(
            authoritativeLines: authoritativeLines,
            tokens: tokens,
            pairings: pairings,
            recognizedWords: recognized,
            durationMs: durationMs,
            languageCode: languageCode,
            recordingID: recordingID,
            started: started
        )
    }

    private func failure(_ reason: String, started: Date) -> LWTAlignmentResult {
        LWTAlignmentResult(
            lines: [], granularity: .line, confidence: 0, acousticCoverage: 0,
            validationStatus: .failed, failureReason: reason,
            alignedWordCount: 0, authoritativeWordCount: 0,
            processingSeconds: Date().timeIntervalSince(started)
        )
    }

    private func globalPairings(tokens: [Token], recognizedNormalized: [String]) -> [Pairing] {
        let n = tokens.count
        let m = recognizedNormalized.count
        let width = m + 1
        var scores = [Int32](repeating: 0, count: (n + 1) * (m + 1))
        var back = [UInt8](repeating: 0, count: (n + 1) * (m + 1)) // 1 diag, 2 up, 3 left
        let match = 4
        let similar = 2
        let mismatch = -4
        let gap = -1

        for i in 1...n {
            scores[i * width] = Int32(i * gap)
            back[i * width] = 2
        }
        for j in 1...m {
            scores[j] = Int32(j * gap)
            back[j] = 3
        }

        for i in 1...n {
            let token = tokens[i - 1].normalized
            for j in 1...m {
                let similarity = LWTTextNormalizer.lexicalSimilarity(token, recognizedNormalized[j - 1])
                let pairScore = similarity >= 1 ? match : (similarity > 0 ? similar : mismatch)
                let diagonal = scores[(i - 1) * width + (j - 1)] + Int32(pairScore)
                let up = scores[(i - 1) * width + j] + Int32(gap)
                let left = scores[i * width + (j - 1)] + Int32(gap)
                let index = i * width + j
                if diagonal >= up && diagonal >= left {
                    scores[index] = Int32(diagonal)
                    back[index] = 1
                } else if up >= left {
                    scores[index] = Int32(up)
                    back[index] = 2
                } else {
                    scores[index] = Int32(left)
                    back[index] = 3
                }
            }
        }

        var raw: [(tokenIndex: Int, recognizedIndex: Int)] = []
        var i = n
        var j = m
        while i > 0 || j > 0 {
            let direction = back[i * width + j]
            if direction == 1, i > 0, j > 0 {
                raw.append((i - 1, j - 1))
                i -= 1
                j -= 1
            } else if direction == 2, i > 0 {
                i -= 1
            } else if direction == 3, j > 0 {
                j -= 1
            } else if i > 0 {
                i -= 1
            } else {
                j -= 1
            }
        }

        return raw.reversed().compactMap { pair in
            let similarity = LWTTextNormalizer.lexicalSimilarity(tokens[pair.tokenIndex].normalized, recognizedNormalized[pair.recognizedIndex])
            guard similarity > 0 else { return nil }
            return Pairing(tokenIndex: pair.tokenIndex, recognizedIndex: pair.recognizedIndex, similarity: similarity)
        }
    }

    /// Very large documents use a conservative ordered zipper rather than an
    /// enormous dynamic-programming matrix. It is still sequence-aware and only
    /// accepts lexical matches; the lower confidence is reflected downstream.
    private func greedyFallback(
        authoritativeLines: [LWTAuthoritativeLine],
        tokens: [Token],
        recognizedWords: [LyricWord],
        recognizedNormalized: [String],
        durationMs: Int64,
        languageCode: String?,
        recordingID: String,
        started: Date
    ) -> LWTAlignmentResult {
        var pairings: [Pairing] = []
        var recognizedIndex = 0
        var searchWindow = 0
        for token in tokens {
            let start = max(0, recognizedIndex - 2)
            var best: (index: Int, similarity: Double)?
            var cursor = start
            while cursor < recognizedNormalized.count, cursor < start + 160 {
                let similarity = LWTTextNormalizer.lexicalSimilarity(token.normalized, recognizedNormalized[cursor])
                if similarity > (best?.similarity ?? 0) {
                    best = (cursor, similarity)
                }
                if similarity == 1 { break }
                cursor += 1
            }
            if let best {
                pairings.append(Pairing(tokenIndex: token.globalIndex, recognizedIndex: best.index, similarity: best.similarity))
                recognizedIndex = best.index + 1
                searchWindow = 0
            } else {
                searchWindow += 1
                if searchWindow > 80 { break }
            }
        }
        var result = makeResult(
            authoritativeLines: authoritativeLines,
            tokens: tokens,
            pairings: pairings,
            recognizedWords: recognizedWords,
            durationMs: durationMs,
            languageCode: languageCode,
            recordingID: recordingID,
            started: started
        )
        result.confidence *= 0.82
        if result.failureReason == nil, result.acousticCoverage < 0.28 {
            result.failureReason = "The lyrics are too long for a complete high-confidence alignment on this device."
        }
        return result
    }

    private func makeResult(
        authoritativeLines: [LWTAuthoritativeLine],
        tokens: [Token],
        pairings: [Pairing],
        recognizedWords: [LyricWord],
        durationMs: Int64,
        languageCode: String?,
        recordingID: String,
        started: Date
    ) -> LWTAlignmentResult {
        var pairByToken: [Int: Pairing] = [:]
        for pairing in pairings { pairByToken[pairing.tokenIndex] = pairing }
        let duplicateCounts = Dictionary(grouping: tokens, by: \.normalized).mapValues(\.count)
        var alignedLines: [LWTAlignedLine] = []
        var acousticCount = 0
        var confidenceSum = 0.0
        var confidenceCount = 0
        var correctedAny = false

        let tokensByLine = Dictionary(grouping: tokens, by: \.lineIndex)
        for authoritative in authoritativeLines {
            guard let lineTokens = tokensByLine[authoritative.index], !lineTokens.isEmpty else {
                alignedLines.append(LWTAlignedLine(
                    id: lineID(recordingID: recordingID, lineIndex: authoritative.index, text: authoritative.text),
                    index: authoritative.index,
                    originalText: authoritative.text,
                    startMs: authoritative.startMs,
                    endMs: authoritative.endMs,
                    words: [], confidence: 0, validationStatus: .unsupported
                ))
                continue
            }

            var words: [LWTAlignedWord] = []
            words.reserveCapacity(lineTokens.count)
            for (position, token) in lineTokens.enumerated() {
                var startMs: Int64 = 0
                var endMs: Int64 = 0
                var confidence: Double = 0.2
                var acoustic = false
                if let pairing = pairByToken[token.globalIndex], recognizedWords.indices.contains(pairing.recognizedIndex) {
                    let recognized = recognizedWords[pairing.recognizedIndex]
                    startMs = recognized.startMs
                    endMs = recognized.endMs
                    confidence = 0.55 + pairing.similarity * 0.38
                    acoustic = true
                } else {
                    let interpolation = interpolate(
                        tokenIndex: token.globalIndex,
                        positionInLine: position,
                        lineTokens: lineTokens,
                        pairByToken: pairByToken,
                        recognizedWords: recognizedWords,
                        authoritative: authoritative,
                        durationMs: durationMs
                    )
                    startMs = interpolation.startMs
                    endMs = interpolation.endMs
                    confidence = interpolation.confidence
                }

                if (duplicateCounts[token.normalized] ?? 1) > 4 {
                    confidence *= 0.86
                }
                if authoritative.hasTiming, let lineStart = authoritative.startMs, let lineEnd = authoritative.endMs {
                    // Existing synchronized lines constrain the search and repair
                    // small recognition-boundary spillover; large disagreement is
                    // reflected as lower confidence rather than silently trusted.
                    if startMs < lineStart - 350 || endMs > lineEnd + 350 {
                        confidence *= 0.72
                    }
                    if acoustic {
                        let clampedStart = min(max(startMs, lineStart - 120), lineEnd)
                        let clampedEnd = min(max(endMs, clampedStart + 30), lineEnd + 120)
                        if clampedStart != startMs || clampedEnd != endMs {
                            correctedAny = true
                            startMs = clampedStart
                            endMs = clampedEnd
                        }
                    }
                }
                if durationMs > 0 {
                    startMs = min(max(0, startMs), durationMs)
                    endMs = min(max(startMs + 25, endMs), durationMs)
                }
                if endMs <= startMs {
                    endMs = startMs + 80
                    correctedAny = true
                }
                let normalized = token.normalized
                words.append(LWTAlignedWord(
                    id: "\(recordingID)-l\(authoritative.index)-w\(token.wordIndex)-\(Lyrics.contentHash(for: token.original))",
                    originalText: token.original,
                    normalizedText: normalized,
                    startMs: startMs,
                    endMs: endMs,
                    lineIndex: authoritative.index,
                    lineID: lineID(recordingID: recordingID, lineIndex: authoritative.index, text: authoritative.text),
                    languageCode: languageCode,
                    confidence: min(0.98, max(0.05, confidence)),
                    source: .generatedOnDevice,
                    validationStatus: acoustic ? .validated : .estimated,
                    acousticallyAligned: acoustic
                ))
                if acoustic { acousticCount += 1 }
                confidenceSum += min(0.98, max(0.05, confidence))
                confidenceCount += 1
            }

            let unrepairedWords = words
            words = repairLineOrdering(words, durationMs: durationMs)
            if words != unrepairedWords { correctedAny = true }
            let acousticLineCount = lineTokens.count(where: { pairByToken[$0.globalIndex] != nil })
            let coverage = Double(acousticLineCount) / Double(max(1, lineTokens.count))
            let usable = coverage >= 0.28 && words.contains(where: \.acousticallyAligned)
            if !usable { words = [] }
            let lineConfidence = usable ? words.reduce(0) { $0 + $1.confidence } / Double(max(1, words.count)) : coverage * 0.35
            let acousticallyTimedWords = words.filter(\.acousticallyAligned)
            let acousticStart = acousticallyTimedWords.map(\.startMs).min()
            let acousticEnd = acousticallyTimedWords.map(\.endMs).max()
            let useAcousticLineBounds = usable && coverage >= 0.55 && acousticStart != nil && acousticEnd != nil
            let inferredStart = useAcousticLineBounds ? acousticStart : (authoritative.startMs ?? words.first?.startMs)
            let inferredEnd = useAcousticLineBounds ? acousticEnd : (authoritative.endMs ?? words.last?.endMs)
            alignedLines.append(LWTAlignedLine(
                id: lineID(recordingID: recordingID, lineIndex: authoritative.index, text: authoritative.text),
                index: authoritative.index,
                originalText: authoritative.text,
                startMs: inferredStart,
                endMs: inferredEnd,
                words: words,
                confidence: lineConfidence,
                validationStatus: usable ? (coverage > 0.82 ? .validated : .estimated) : .unsupported
            ))
        }

        let totalConfidence = confidenceCount > 0 ? confidenceSum / Double(confidenceCount) : 0
        let acousticCoverage = tokens.isEmpty ? 0 : Double(acousticCount) / Double(tokens.count)
        let acousticWords = alignedLines.flatMap(\.words).filter(\.acousticallyAligned)
        var duplicateBoundaryCount = 0
        if acousticWords.count > 1 {
            let boundaryCounts = Dictionary(grouping: acousticWords) { "\($0.startMs):\($0.endMs)" }.mapValues(\.count)
            duplicateBoundaryCount = boundaryCounts.values.reduce(0) { partial, count in
                partial + max(0, count - 1)
            }
        }
        let duplicateBoundaryRatio = acousticWords.isEmpty ? 0 : Double(duplicateBoundaryCount) / Double(acousticWords.count)
        // Sequential lyric words cannot independently occupy exactly the same
        // acoustic interval. Recognizers sometimes expose phrase segments as
        // several zero-width pseudo-word segments; accepting those as measured
        // word timing would fabricate precision the audio evidence does not have.
        let temporallyImplausible = acousticWords.count >= 8 && duplicateBoundaryRatio > 0.22
        var result = LWTAlignmentResult(
            lines: alignedLines,
            granularity: .word,
            confidence: min(0.98, max(0, totalConfidence)),
            acousticCoverage: acousticCoverage,
            validationStatus: .validated,
            alignedWordCount: acousticCount,
            authoritativeWordCount: tokens.count,
            processingSeconds: Date().timeIntervalSince(started)
        )
        if temporallyImplausible {
            result.validationStatus = .failed
            result.failureReason = "The recognizer did not expose temporally distinct word measurements."
        } else if acousticCoverage < 0.18 || totalConfidence < 0.24 {
            result.validationStatus = .failed
            result.failureReason = "Recognized vocals did not match the authoritative lyrics closely enough."
        } else if acousticCoverage < 0.38 || totalConfidence < 0.44 {
            result.validationStatus = .estimated
        } else if correctedAny {
            result.validationStatus = .corrected
        }
        return result
    }

    private func interpolate(
        tokenIndex: Int,
        positionInLine: Int,
        lineTokens: [Token],
        pairByToken: [Int: Pairing],
        recognizedWords: [LyricWord],
        authoritative: LWTAuthoritativeLine,
        durationMs: Int64
    ) -> (startMs: Int64, endMs: Int64, confidence: Double) {
        var previous: (tokenPosition: Int, pairing: Pairing)?
        var next: (tokenPosition: Int, pairing: Pairing)?
        if positionInLine > 0 {
            for position in stride(from: positionInLine - 1, through: 0, by: -1) {
                let token = lineTokens[position]
                if let pairing = pairByToken[token.globalIndex] {
                    previous = (position, pairing)
                    break
                }
            }
        }
        if positionInLine + 1 < lineTokens.count {
            for position in (positionInLine + 1)..<lineTokens.count {
                let token = lineTokens[position]
                if let pairing = pairByToken[token.globalIndex] {
                    next = (position, pairing)
                    break
                }
            }
        }

        if let previous, let next,
           recognizedWords.indices.contains(previous.pairing.recognizedIndex),
           recognizedWords.indices.contains(next.pairing.recognizedIndex) {
            let previousEnd = recognizedWords[previous.pairing.recognizedIndex].endMs
            let nextStart = max(previousEnd + 20, recognizedWords[next.pairing.recognizedIndex].startMs)
            let gapPositions = max(1, next.tokenPosition - previous.tokenPosition)
            let step = max(30, (nextStart - previousEnd) / Int64(gapPositions))
            let offset = positionInLine - previous.tokenPosition
            let start = previousEnd + step * Int64(offset - 1)
            return (start, max(start + 30, start + step - 12), 0.34)
        }

        if let lineStart = authoritative.startMs, let lineEnd = authoritative.endMs, lineEnd > lineStart {
            let count = max(1, lineTokens.count)
            let span = lineEnd - lineStart
            let start = lineStart + Int64((Double(positionInLine) / Double(count)) * Double(span))
            let end = lineStart + Int64((Double(positionInLine + 1) / Double(count)) * Double(span))
            return (start, max(start + 30, end), 0.22)
        }

        // Plain-text fallback: use the nearest recognized anchor globally only as
        // a low-confidence estimate. This is never represented as measured timing.
        let anchor = pairByToken.values.sorted { abs($0.tokenIndex - tokenIndex) < abs($1.tokenIndex - tokenIndex) }.first
        if let anchor, recognizedWords.indices.contains(anchor.recognizedIndex) {
            let base = recognizedWords[anchor.recognizedIndex].startMs
            let distance = Int64(abs(anchor.tokenIndex - tokenIndex)) * 280
            let start = max(0, base + (anchor.tokenIndex < tokenIndex ? distance : -distance))
            return (start, start + 260, 0.16)
        }
        let fallbackEnd = max(500, min(durationMs > 0 ? durationMs : 5_000, 5_000))
        return (0, fallbackEnd, 0.05)
    }

    private func repairLineOrdering(_ input: [LWTAlignedWord], durationMs: Int64) -> [LWTAlignedWord] {
        var output: [LWTAlignedWord] = []
        output.reserveCapacity(input.count)
        var previousStart: Int64 = 0
        for original in input {
            var word = original
            if word.startMs < previousStart {
                word.startMs = previousStart
                word.endMs = max(word.endMs, word.startMs + 40)
                word.validationStatus = .corrected
            }
            if word.endMs <= word.startMs {
                word.endMs = word.startMs + 40
                word.validationStatus = .corrected
            }
            if durationMs > 0 {
                word.endMs = min(word.endMs, durationMs)
                word.startMs = min(word.startMs, max(0, durationMs - 25))
            }
            if word.endMs - word.startMs > 15_000 {
                word.endMs = word.startMs + 15_000
                word.validationStatus = .corrected
                word.confidence *= 0.72
            }
            if word.startMs != original.startMs || word.endMs != original.endMs {
                if word.validationStatus == .validated { word.validationStatus = .corrected }
            }
            previousStart = max(previousStart, word.startMs)
            output.append(word)
        }
        return output
    }

    private func lineID(recordingID: String, lineIndex: Int, text: String) -> String {
        "\(recordingID)-line-\(lineIndex)-\(Lyrics.contentHash(for: text))"
    }
}

// MARK: - Validation and production conversion

public enum LWTTimingValidator {
    /// A synchronized lyric document cannot end materially after the end of
    /// the exact recording. Long instrumental openings and outros are valid,
    /// so only overrunning timing is treated as evidence of a wrong recording
    /// association; shorter timing is not penalized.
    public static func lineTimingMatchesRecordingDuration(
        lines: [LyricLine],
        durationMs: Int64,
        toleranceMs: Int64 = 2_500,
        overrunRatio: Double = 1.12
    ) -> Bool {
        guard durationMs > 0 else { return true }
        let lastTimedEnd = lines.map(\.endMs).max() ?? 0
        guard lastTimedEnd > durationMs + toleranceMs else { return true }
        return Double(lastTimedEnd) <= Double(durationMs) * overrunRatio
    }

    public static func validatedProviderWordTiming(in lines: [LyricLine], durationMs: Int64) -> Bool {
        let timedLines = lines.filter { $0.words?.isEmpty == false }
        guard !timedLines.isEmpty else { return false }
        guard lineTimingMatchesRecordingDuration(lines: lines, durationMs: durationMs) else { return false }
        var validLines = 0
        for line in timedLines {
            guard let words = line.words, isValidWordSequence(words, durationMs: durationMs, lineStart: line.startMs, lineEnd: line.endMs) else { continue }
            validLines += 1
        }
        return Double(validLines) / Double(timedLines.count) >= 0.65
    }

    public static func isValidWordSequence(_ words: [LyricWord], durationMs: Int64, lineStart: Int64, lineEnd: Int64) -> Bool {
        guard !words.isEmpty else { return false }
        var previousStart: Int64 = 0
        var invalid = 0
        for word in words {
            guard word.startMs >= 0, word.endMs > word.startMs else { invalid += 1; continue }
            if durationMs > 0, word.startMs > durationMs + 1_000 { invalid += 1; continue }
            if word.endMs - word.startMs > 20_000 { invalid += 1; continue }
            if lineEnd > lineStart,
               (word.startMs < lineStart - 1_000 || word.endMs > lineEnd + 1_000) { invalid += 1; continue }
            // Overlapping ends are valid for intentional overlapping vocals;
            // ordering is defined by non-decreasing word starts.
            if word.startMs < previousStart { invalid += 1; continue }
            previousStart = max(previousStart, word.startMs)
        }
        return invalid == 0
    }

    public static func lyricWords(from alignedWords: [LWTAlignedWord]) -> [LyricWord] {
        alignedWords
            .filter { $0.endMs > $0.startMs && $0.startMs >= 0 }
            .map {
                LyricWord(
                    startMs: $0.startMs,
                    endMs: $0.endMs,
                    text: $0.originalText,
                    confidence: $0.confidence,
                    acousticallyMeasured: $0.acousticallyAligned
                )
            }
    }

    /// Converts validated aligned words into the production `LyricWord`
    /// shape. When a persisted record is damaged, automatic repair clamps only
    /// impossible ordering/duration values; it never creates timing for a word
    /// that is absent or changes display text/order. If repair is disabled the
    /// line simply keeps its trustworthy line-level synchronization.
    public static func productionWords(
        from alignedWords: [LWTAlignedWord],
        durationMs: Int64,
        lineStart: Int64,
        lineEnd: Int64,
        repairInvalid: Bool
    ) -> [LyricWord]? {
        let original = lyricWords(from: alignedWords)
        guard !original.isEmpty else { return nil }
        if isValidWordSequence(original, durationMs: durationMs, lineStart: lineStart, lineEnd: lineEnd) {
            return original
        }
        guard repairInvalid else { return nil }
        var repaired: [LyricWord] = []
        var previousStart: Int64 = 0
        for word in original {
            var start = max(0, word.startMs)
            var end = max(start + 25, word.endMs)
            if durationMs > 0 {
                start = min(start, max(0, durationMs - 25))
                end = min(max(start + 25, end), durationMs)
            }
            if start < previousStart {
                start = previousStart
                end = max(start + 25, end)
            }
            if end - start > 20_000 { end = start + 20_000 }
            let candidate = LyricWord(
                startMs: start,
                endMs: end,
                text: word.text,
                confidence: word.confidence,
                acousticallyMeasured: word.acousticallyMeasured
            )
            repaired.append(candidate)
            previousStart = max(previousStart, start)
        }
        return isValidWordSequence(repaired, durationMs: durationMs, lineStart: lineStart, lineEnd: lineEnd) ? repaired : nil
    }

    public static func applying(record: LWTTimingRecord, to lyrics: Lyrics, repairInvalid: Bool = true) -> Lyrics {
        switch lyrics {
        case let .synced(lines, source):
            let byIndex = Dictionary(uniqueKeysWithValues: record.lines.map { ($0.index, $0) })
            let merged = lines.enumerated().map { index, line in
                guard let aligned = byIndex[index], !aligned.words.isEmpty else { return line }
                let useMeasuredLineBounds = record.source == .generatedOnDevice || record.validationStatus == .corrected
                let production = productionWords(
                    from: aligned.words,
                    durationMs: record.durationMs,
                    lineStart: useMeasuredLineBounds ? (aligned.startMs ?? line.startMs) : line.startMs,
                    lineEnd: useMeasuredLineBounds ? (aligned.endMs ?? line.endMs) : line.endMs,
                    repairInvalid: repairInvalid
                )
                let measuredStart = useMeasuredLineBounds ? production?.map(\.startMs).min() : nil
                let measuredEnd = useMeasuredLineBounds ? production?.map(\.endMs).max() : nil
                return LyricLine(
                    startMs: measuredStart ?? line.startMs,
                    endMs: measuredEnd ?? line.endMs,
                    text: line.text,
                    words: production
                )
            }
            // The timing representation is internal. Production attribution keeps
            // naming the lyric provider rather than exposing synchronization
            // provenance as a user-facing timing label.
            return .synced(merged, source: source)
        case let .plain(text, source):
            let plainLines = text.components(separatedBy: .newlines)
            let byIndex = Dictionary(uniqueKeysWithValues: record.lines.map { ($0.index, $0) })
            var synced: [LyricLine] = []
            for (index, textLine) in plainLines.enumerated() {
                guard let aligned = byIndex[index], !aligned.words.isEmpty,
                      let start = aligned.startMs, let end = aligned.endMs, end > start else { continue }
                synced.append(LyricLine(
                    startMs: start,
                    endMs: end,
                    text: textLine,
                    words: productionWords(
                        from: aligned.words,
                        durationMs: record.durationMs,
                        lineStart: start,
                        lineEnd: end,
                        repairInvalid: repairInvalid
                    )
                ))
            }
            let authoritativeLineCount = plainLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            let requiredLineCount = authoritativeLineCount <= 2 ? authoritativeLineCount : max(2, authoritativeLineCount / 2)
            guard synced.count >= requiredLineCount else {
                return lyrics
            }
            return .synced(synced, source: source)
        }
    }
}

// MARK: - Persistent local timing catalog

public actor LWTTimingCache {
    public static let shared = LWTTimingCache()

    private static let maxEntries = 250
    private static let maxBytes: Int64 = 32 * 1024 * 1024

    private let directory: URL
    private var loaded = false
    private var metadata: [String: (file: URL, lastAccessedAt: Date, bytes: Int64)] = [:]

    public init(baseDirectory: URL? = nil) {
        directory = (baseDirectory ?? OpenTuneCacheLocations.authoritativeRoot)
            .appendingPathComponent("LyricsWordTiming", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func key(recordingID: String, lyricsHash: String, durationMs: Int64, audioFingerprint: String) -> String {
        Lyrics.contentHash(for: "\(recordingID)\n\(lyricsHash)\n\(audioFingerprint)")
    }

    public func record(
        recordingID: String,
        lyricsHash: String,
        durationMs: Int64,
        audioFingerprint: String
    ) -> LWTTimingRecord? {
        let key = Self.key(recordingID: recordingID, lyricsHash: lyricsHash, durationMs: durationMs, audioFingerprint: audioFingerprint)
        loadMetadataIfNeeded()
        guard let item = metadata[key] else { return nil }
        guard let data = try? Data(contentsOf: item.file),
              var record = try? JSONDecoder().decode(LWTTimingRecord.self, from: data),
              record.valid(forLyricsHash: lyricsHash, durationMs: durationMs, audioFingerprint: audioFingerprint) else {
            if FileManager.default.fileExists(atPath: item.file.path) {
                try? FileManager.default.removeItem(at: item.file)
            }
            metadata.removeValue(forKey: key)
            return nil
        }
        record.lastAccessedAt = Date()
        try? write(record)
        metadata[key] = (item.file, record.lastAccessedAt, item.bytes)
        return record
    }

    public func store(_ record: LWTTimingRecord) throws {
        guard record.validationStatus != .failed, !record.lines.isEmpty else { return }
        try write(record)
        loadMetadataIfNeeded()
        let file = fileURL(for: record.cacheKey)
        let bytes = Int64((try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0)
        metadata[record.cacheKey] = (file, record.lastAccessedAt, bytes)
        try pruneIfNeeded()
    }

    public func remove(recordingID: String) {
        loadMetadataIfNeeded()
        for (key, item) in metadata where keyHasRecording(key: key, file: item.file, recordingID: recordingID) {
            try? FileManager.default.removeItem(at: item.file)
            metadata.removeValue(forKey: key)
        }
    }

    public func removeAll() {
        if let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for entry in entries where entry.pathExtension == "json" {
                try? FileManager.default.removeItem(at: entry)
            }
        }
        metadata.removeAll()
    }

    public func metrics() -> LWTTimingCacheMetrics {
        loadMetadataIfNeeded()
        var result = LWTTimingCacheMetrics()
        for item in metadata.values {
            guard let data = try? Data(contentsOf: item.file),
                  let record = try? JSONDecoder().decode(LWTTimingRecord.self, from: data) else { continue }
            result.entryCount += 1
            result.storageBytes += Int64(data.count)
            switch record.validationStatus {
            case .validated: result.validatedCount += 1
            case .corrected: result.correctedCount += 1
            case .estimated: result.estimatedCount += 1
            case .unsupported, .failed: break
            }
        }
        return result
    }

    public func records() -> [LWTTimingRecord] {
        loadMetadataIfNeeded()
        return metadata.values.compactMap { item in
            guard let data = try? Data(contentsOf: item.file) else { return nil }
            return try? JSONDecoder().decode(LWTTimingRecord.self, from: data)
        }
    }

    private func write(_ record: LWTTimingRecord) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(record)
        try data.write(to: fileURL(for: record.cacheKey), options: .atomic)
    }

    private func fileURL(for key: String) -> URL {
        directory.appendingPathComponent("lwt-\(key).json")
    }

    private func loadMetadataIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return }
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let record = try? JSONDecoder().decode(LWTTimingRecord.self, from: data) else {
                // Corrupt entries are disposable derived data. Remove them during
                // catalog load so a damaged file cannot shadow a regenerated record.
                try? FileManager.default.removeItem(at: file)
                continue
            }
            guard file.deletingPathExtension().lastPathComponent == "lwt-\(record.cacheKey)" else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            metadata[record.cacheKey] = (file, record.lastAccessedAt, Int64(data.count))
        }
    }

    private func keyHasRecording(key: String, file: URL, recordingID: String) -> Bool {
        guard let data = try? Data(contentsOf: file),
              let record = try? JSONDecoder().decode(LWTTimingRecord.self, from: data) else { return false }
        return record.recordingID == recordingID
    }

    private func pruneIfNeeded() throws {
        loadMetadataIfNeeded()
        let entries = metadata.sorted { $0.value.lastAccessedAt < $1.value.lastAccessedAt }
        var bytes = entries.reduce(Int64(0)) { $0 + $1.value.bytes }
        var index = 0
        while (entries.count - index > Self.maxEntries || bytes > Self.maxBytes), index < entries.count {
            let victim = entries[index]
            index += 1
            try? FileManager.default.removeItem(at: victim.value.file)
            metadata.removeValue(forKey: victim.key)
            bytes -= victim.value.bytes
        }
    }
}
