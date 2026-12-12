import Foundation
import OpenTuneCore

enum CleanMusicCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case generalProfanity
    case severeProfanity
    case vulgarLanguage
    case racialSlurs
    case ethnicSlurs
    case religiousDiscrimination
    case homophobicLanguage
    case genderDiscrimination
    case hatefulExpressions
    case derogatoryComments
    case personalInsults
    case harassment
    case bullying
    case threateningLanguage
    case abusiveStatements
    case sexuallyExplicitLanguage
    case graphicViolentLanguage
    case drugReferences
    case degradingExpressions
    case negativeComments
    case userDefined

    var title: String {
        switch self {
        case .generalProfanity: return String(localized: "General profanity")
        case .severeProfanity: return String(localized: "Severe profanity")
        case .vulgarLanguage: return String(localized: "Vulgar language")
        case .racialSlurs: return String(localized: "Racial slurs")
        case .ethnicSlurs: return String(localized: "Ethnic slurs")
        case .religiousDiscrimination: return String(localized: "Religious discrimination")
        case .homophobicLanguage: return String(localized: "Homophobic language")
        case .genderDiscrimination: return String(localized: "Gender-based discrimination")
        case .hatefulExpressions: return String(localized: "Hateful expressions")
        case .derogatoryComments: return String(localized: "Derogatory comments")
        case .personalInsults: return String(localized: "Personal insults")
        case .harassment: return String(localized: "Harassment")
        case .bullying: return String(localized: "Bullying")
        case .threateningLanguage: return String(localized: "Threatening language")
        case .abusiveStatements: return String(localized: "Abusive statements")
        case .sexuallyExplicitLanguage: return String(localized: "Sexually explicit language")
        case .graphicViolentLanguage: return String(localized: "Graphic violent language")
        case .drugReferences: return String(localized: "Explicit drug references")
        case .degradingExpressions: return String(localized: "Degrading expressions")
        case .negativeComments: return String(localized: "Negative comments")
        case .userDefined: return String(localized: "Custom blocked words")
        }
    }
}

enum CleanMusicSensitivity: String, Codable, CaseIterable, Hashable, Sendable {
    case minimal
    case balanced
    case strict
    case maximum
    case custom

    var title: String {
        switch self {
        case .minimal: return String(localized: "Minimal")
        case .balanced: return String(localized: "Balanced")
        case .strict: return String(localized: "Strict")
        case .maximum: return String(localized: "Maximum")
        case .custom: return String(localized: "Custom")
        }
    }

    var detail: String {
        switch self {
        case .minimal: return String(localized: "Severe profanity and discriminatory slurs")
        case .balanced: return String(localized: "Profanity, slurs, vulgar expressions and explicit sexual language")
        case .strict: return String(localized: "Also filters abuse, insults, harassment and threats")
        case .maximum: return String(localized: "Broader contextual filtering, including negative expressions")
        case .custom: return String(localized: "Choose every filtered category")
        }
    }

    var defaultCategories: Set<CleanMusicCategory> {
        switch self {
        case .minimal:
            return [.severeProfanity, .racialSlurs, .ethnicSlurs, .religiousDiscrimination, .homophobicLanguage]
        case .balanced:
            return CleanMusicSensitivity.minimal.defaultCategories.union([
                .generalProfanity, .vulgarLanguage, .sexuallyExplicitLanguage, .hatefulExpressions,
                .genderDiscrimination, .userDefined,
            ])
        case .strict:
            return CleanMusicSensitivity.balanced.defaultCategories.union([
                .derogatoryComments, .personalInsults, .harassment, .bullying,
                .threateningLanguage, .abusiveStatements, .degradingExpressions,
            ])
        case .maximum:
            return CleanMusicSensitivity.strict.defaultCategories.union([.graphicViolentLanguage, .drugReferences, .negativeComments])
        case .custom:
            return CleanMusicSensitivity.balanced.defaultCategories
        }
    }
}

enum CleanMusicProcessingMethod: String, Codable, CaseIterable, Hashable, Sendable {
    case adaptive
    case vocalRemoval
    case silence
    case beep

    /// Clean Music always mutes only the filtered word. The other cases stay decodable for
    /// configurations saved by earlier versions, and nothing can set them any more.
    static let fixed: CleanMusicProcessingMethod = .silence

    var title: String {
        switch self {
        case .adaptive: return String(localized: "Adaptive")
        case .vocalRemoval: return String(localized: "Vocal removal")
        case .silence: return String(localized: "Silence")
        case .beep: return String(localized: "Beep")
        }
    }

    var detail: String {
        switch self {
        case .adaptive: return String(localized: "Choose the safest supported method for each song")
        case .vocalRemoval: return String(localized: "Suppress vocals and keep the instrumental when separation is available")
        case .silence: return String(localized: "Mute the filtered word and keep every other word untouched")
        case .beep: return String(localized: "Cover the detected segment with a censorship tone")
        }
    }
}

enum CleanMusicMaskingStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case asterisks
    case dots
    case marker
    case hidden

    /// Lyrics always show a filtered word as one dot per character.
    static let fixed: CleanMusicMaskingStyle = .dots

    var title: String {
        switch self {
        case .asterisks: return String(localized: "Asterisks")
        case .dots: return String(localized: "Dots")
        case .marker: return String(localized: "[Censored]")
        case .hidden: return String(localized: "Hide words")
        }
    }
}

enum CleanMusicUnsupportedBehavior: String, Codable, CaseIterable, Hashable, Sendable {
    case preferCleanVersion
    case skipSong
    case askUser
    case allowUnfiltered

    var title: String {
        switch self {
        case .preferCleanVersion: return String(localized: "Prefer clean version")
        case .skipSong: return String(localized: "Skip song")
        case .askUser: return String(localized: "Ask me")
        case .allowUnfiltered: return String(localized: "Allow unfiltered playback")
        }
    }
}

struct CleanMusicCustomRule: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var text: String
    var caseSensitive: Bool
    var exactWords: Bool
    var phraseMatching: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        text: String,
        caseSensitive: Bool = false,
        exactWords: Bool = true,
        phraseMatching: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.caseSensitive = caseSensitive
        self.exactWords = exactWords
        self.phraseMatching = phraseMatching
        self.createdAt = createdAt
    }
}

private struct CleanMusicRuleFingerprintPayload: Codable {
    var text: String
    var caseSensitive: Bool
    var exactWords: Bool
    var phraseMatching: Bool

    init(_ rule: CleanMusicCustomRule) {
        text = rule.text
        caseSensitive = rule.caseSensitive
        exactWords = rule.exactWords
        phraseMatching = rule.phraseMatching
    }
}

private struct CleanMusicAnalysisFingerprintPayload: Codable {
    var sensitivity: String
    var categories: [String]
    var blockedRules: [CleanMusicRuleFingerprintPayload]
    var allowedRules: [CleanMusicRuleFingerprintPayload]
    var multilingualFiltering: Bool
    var filterNegativeExpressions: Bool
}

struct CleanMusicConfiguration: Codable, Equatable, Sendable {
    var enabled = false
    var sensitivity: CleanMusicSensitivity = .balanced
    var censorshipMethod: CleanMusicProcessingMethod = .fixed
    var maskingStyle: CleanMusicMaskingStyle = .fixed
    var customCategories: Set<CleanMusicCategory> = CleanMusicSensitivity.balanced.defaultCategories
    var blockedRules: [CleanMusicCustomRule] = []
    var allowedRules: [CleanMusicCustomRule] = []
    var unsupportedBehavior: CleanMusicUnsupportedBehavior = .preferCleanVersion
    var automaticallyPreprocess = true
    var analyzeDownloads = true
    var preferVocalOnly = true
    var preferVerifiedClean = true
    var multilingualFiltering = true
    var filterTranslatedLyrics = true
    var filterNegativeExpressions = false
    var filterDJAnnouncements = true
    var allowBackgroundPreprocessing = true
    var processOnlyWhileCharging = false

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        sensitivity = try container.decodeIfPresent(CleanMusicSensitivity.self, forKey: .sensitivity) ?? sensitivity
        // Silence and dots are the only allowed presentation. A saved method or mask is never restored.
        censorshipMethod = .fixed
        maskingStyle = .fixed
        customCategories = try container.decodeIfPresent(Set<CleanMusicCategory>.self, forKey: .customCategories) ?? customCategories
        blockedRules = try container.decodeIfPresent([CleanMusicCustomRule].self, forKey: .blockedRules) ?? blockedRules
        allowedRules = try container.decodeIfPresent([CleanMusicCustomRule].self, forKey: .allowedRules) ?? allowedRules
        unsupportedBehavior = try container.decodeIfPresent(CleanMusicUnsupportedBehavior.self, forKey: .unsupportedBehavior) ?? unsupportedBehavior
        automaticallyPreprocess = try container.decodeIfPresent(Bool.self, forKey: .automaticallyPreprocess) ?? automaticallyPreprocess
        analyzeDownloads = try container.decodeIfPresent(Bool.self, forKey: .analyzeDownloads) ?? analyzeDownloads
        preferVocalOnly = try container.decodeIfPresent(Bool.self, forKey: .preferVocalOnly) ?? preferVocalOnly
        preferVerifiedClean = try container.decodeIfPresent(Bool.self, forKey: .preferVerifiedClean) ?? preferVerifiedClean
        multilingualFiltering = try container.decodeIfPresent(Bool.self, forKey: .multilingualFiltering) ?? multilingualFiltering
        filterTranslatedLyrics = try container.decodeIfPresent(Bool.self, forKey: .filterTranslatedLyrics) ?? filterTranslatedLyrics
        filterNegativeExpressions = try container.decodeIfPresent(Bool.self, forKey: .filterNegativeExpressions) ?? filterNegativeExpressions
        filterDJAnnouncements = try container.decodeIfPresent(Bool.self, forKey: .filterDJAnnouncements) ?? filterDJAnnouncements
        allowBackgroundPreprocessing = try container.decodeIfPresent(Bool.self, forKey: .allowBackgroundPreprocessing) ?? allowBackgroundPreprocessing
        processOnlyWhileCharging = try container.decodeIfPresent(Bool.self, forKey: .processOnlyWhileCharging) ?? processOnlyWhileCharging
    }

    var effectiveCategories: Set<CleanMusicCategory> {
        var categories = sensitivity == .custom ? customCategories : sensitivity.defaultCategories
        if filterNegativeExpressions { categories.insert(.negativeComments) }
        if !blockedRules.isEmpty { categories.insert(.userDefined) }
        return categories
    }

    static let currentFormatVersion = 1

    var analysisFingerprint: String {
        func sortedRules(_ rules: [CleanMusicCustomRule]) -> [CleanMusicRuleFingerprintPayload] {
            rules.sorted { lhs, rhs in
                if lhs.text != rhs.text { return lhs.text < rhs.text }
                if lhs.caseSensitive != rhs.caseSensitive { return !lhs.caseSensitive }
                if lhs.exactWords != rhs.exactWords { return !lhs.exactWords }
                if lhs.phraseMatching != rhs.phraseMatching { return !lhs.phraseMatching }
                return false
            }.map(CleanMusicRuleFingerprintPayload.init)
        }
        let payload = CleanMusicAnalysisFingerprintPayload(
            sensitivity: sensitivity.rawValue,
            categories: effectiveCategories.map(\.rawValue).sorted(),
            blockedRules: sortedRules(blockedRules),
            allowedRules: sortedRules(allowedRules),
            multilingualFiltering: multilingualFiltering,
            filterNegativeExpressions: filterNegativeExpressions
        )
        guard let data = try? JSONEncoder.sortedCleanMusic.encode(payload) else { return "" }
        return SingSHA256.hash(data)
    }

    var processingFingerprint: String {
        let seed = [analysisFingerprint, censorshipMethod.rawValue, String(preferVocalOnly)].joined(separator: "#")
        return SingSHA256.hash(Data(seed.utf8))
    }

    var playbackFingerprint: String {
        let seed = [processingFingerprint, unsupportedBehavior.rawValue, String(preferVerifiedClean)].joined(separator: "#")
        return SingSHA256.hash(Data(seed.utf8))
    }

    var cacheFingerprint: String { processingFingerprint }
}

extension JSONEncoder {
    static var sortedCleanMusic: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }
}


struct CleanMusicUserPrompt: Equatable, Identifiable, Sendable {
    var song: Song
    var reason: String
    var id: String { song.videoId }
}

enum CleanMusicState: Equatable, Sendable {
    case disabled
    case idle
    case analyzing(trackID: String)
    case aligning(trackID: String)
    case preparing(trackID: String)
    case ready(trackID: String, segments: Int)
    case active(trackID: String, segments: Int)
    case unsupported(trackID: String, reason: String)
    case failed(reason: String)

    var isActiveFiltering: Bool {
        if case .active = self { return true }
        return false
    }

    var isPreparing: Bool {
        switch self {
        case .analyzing, .aligning, .preparing: return true
        default: return false
        }
    }

    func isPreparing(trackID: String) -> Bool {
        switch self {
        case let .analyzing(id), let .aligning(id), let .preparing(id): return id == trackID
        default: return false
        }
    }

    var badgeTitle: String? {
        switch self {
        case let .active(_, segments):
            return segments > 0 ? String(localized: "Clean Music Active") : String(localized: "Verified Clean Version")
        case let .ready(_, segments):
            return segments > 0 ? String(localized: "Clean Music Ready") : String(localized: "Verified Clean Version")
        case .preparing, .analyzing, .aligning:
            return String(localized: "Preparing Clean Music…")
        case .unsupported, .failed:
            return String(localized: "Filtering Unavailable")
        case .disabled, .idle:
            return nil
        }
    }
}

struct CleanMusicLibraryPreparation: Sendable, Equatable {
    var isRunning = false
    var completed = 0
    var total = 0
}

struct CleanMusicSegment: Codable, Hashable, Sendable {
    var trackID: String
    var audioVersionID: String
    var startTime: Double
    var endTime: Double
    var detectedText: String
    var category: CleanMusicCategory
    var classificationConfidence: Double
    var alignmentConfidence: Double
    var processingMethod: CleanMusicProcessingMethod
    var boundaryPadding: Double

    var paddedStart: Double { max(0, startTime - boundaryPadding) }
    var paddedEnd: Double { max(paddedStart, endTime + boundaryPadding) }
}

enum CleanMusicAlignmentMethod: String, Codable, Sendable {
    case wordTimestamps
    case lineTimestamps
    case transcription
    case vocalIsolatedTranscription
    case unavailable
}

struct CleanMusicAnalysis: Codable, Hashable, Sendable {
    var trackID: String
    var audioVersionID: String
    var lyricsHash: String
    var languageCode: String?
    var segments: [CleanMusicSegment]
    var alignmentMethod: CleanMusicAlignmentMethod
    var configurationFingerprint: String
    var classifierVersion: Int
    var lexiconVersion: Int
    var alignmentVersion: Int
    var processingVersion: Int
    var createdAt: Date
    var lyricsAvailable: Bool
    var wordLevelTiming: Bool
    var transcriptionOnly: Bool? = nil

    var hasCensorship: Bool { !segments.isEmpty }
}

struct CleanMusicPlaybackPreparation: Sendable, Equatable {
    enum Action: Sendable, Equatable {
        case unfiltered
        case useProcessed(URL)
        case substitute(Song)
        case skip(reason: String)
        case ask(reason: String)
    }

    var action: Action
    var analysis: CleanMusicAnalysis?
    var reason: String?
}

struct CleanMusicStatistics: Codable, Equatable, Sendable {
    var songsProcessed = 0
    var songsPlayedEnabled = 0
    var verifiedCleanPlayed = 0
    var detectedSegments = 0
    var censoredSegments = 0
    var filteredSeconds = 0.0
    var processingFailures = 0
    var unsupportedTracks = 0
    var cacheHits = 0
    var cacheMisses = 0
    var categoryCounts: [CleanMusicCategory: Int] = [:]
    var methodCounts: [CleanMusicProcessingMethod: Int] = [:]
    var lastUpdated = Date()
}

struct CleanMusicProcessingPreferencesSnapshot: Equatable, Sendable {
    var allowsHeavyWork: Bool
    var isLowPowerMode: Bool
    var thermalStateRaw: Int
    var isOnline: Bool
}

enum CleanMusicError: Error, Equatable, CustomStringConvertible, LocalizedError, Sendable {
    case featureDisabled
    case missingLyrics
    case missingTimestamps
    case unsupportedAudioSource
    case protectedOrUnavailableStream
    case audioDecodeFailed
    case audioRenderFailed
    case insufficientStorage
    case processingDeferred
    case cancelled

    var errorDescription: String? { description }

    var description: String {
        switch self {
        case .featureDisabled: return "Clean Music is off."
        case .missingLyrics: return "No lyrics are available for this song."
        case .missingTimestamps: return "This song has no synchronized lyric timestamps."
        case .unsupportedAudioSource: return "This audio source can't be processed."
        case .protectedOrUnavailableStream: return "This stream doesn't expose a processable audio file."
        case .audioDecodeFailed: return "The audio couldn't be decoded."
        case .audioRenderFailed: return "The clean audio couldn't be rendered."
        case .insufficientStorage: return "There isn't enough storage for clean audio processing."
        case .processingDeferred: return "Clean Music is waiting for the device to charge."
        case .cancelled: return "Processing was cancelled."
        }
    }
}
