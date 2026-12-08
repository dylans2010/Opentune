import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public struct LyricsExplanation: Codable, Hashable, Sendable {
    public struct LineNote: Codable, Hashable, Sendable, Identifiable {
        public var line: String
        public var meaning: String

        public var id: String { line + "\u{1F}" + meaning }

        public init(line: String, meaning: String) {
            self.line = line
            self.meaning = meaning
        }
    }

    public var summary: String
    public var mood: String?
    public var themes: [String]
    public var notes: [LineNote]
    public var story: String?
    public var perspective: String?
    public var message: String?
    public var imagery: [LineNote]?
    public var languageNote: String?
    public var tagline: String?
    public var arcStart: String?
    public var arcEnd: String?
    public var keywords: [String]?
    public var usedTranslation: Bool
    public var coveredWholeSong: Bool
    public var generatedAt: Date

    public init(
        summary: String, mood: String? = nil, themes: [String] = [], notes: [LineNote] = [],
        story: String? = nil, perspective: String? = nil, message: String? = nil, imagery: [LineNote]? = nil,
        languageNote: String? = nil, tagline: String? = nil, arcStart: String? = nil, arcEnd: String? = nil,
        keywords: [String]? = nil,
        usedTranslation: Bool = false, coveredWholeSong: Bool = true, generatedAt: Date = Date()
    ) {
        self.tagline = tagline
        self.arcStart = arcStart
        self.arcEnd = arcEnd
        self.keywords = keywords
        self.summary = summary
        self.mood = mood
        self.themes = themes
        self.notes = notes
        self.story = story
        self.perspective = perspective
        self.message = message
        self.imagery = imagery
        self.languageNote = languageNote
        self.usedTranslation = usedTranslation
        self.coveredWholeSong = coveredWholeSong
        self.generatedAt = generatedAt
    }
}

public enum LyricsExplainerError: Error, Equatable, Sendable {
    case noLyrics
    case modelUnavailable
    case declined
    case failed
}

public struct LyricsExplanationRequest: Sendable {
    public var videoId: String
    public var title: String
    public var artist: String
    public var lines: [String]
    public var translatedLines: [String]?
    public var responseLanguage: String

    public init(
        videoId: String, title: String, artist: String, lines: [String], translatedLines: [String]? = nil,
        responseLanguage: String = Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? "English"
    ) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.lines = lines
        self.translatedLines = translatedLines
        self.responseLanguage = responseLanguage
    }
}

public enum LyricsExplanationPrompt {
    public static let characterBudget = 2_600
    public static let version = 4
    public static let maximumKeywords = 6
    public static let maximumThemes = 5
    public static let maximumNotes = 6
    public static let maximumImages = 3

    public struct Parsed: Sendable, Equatable {
        public var summary: String
        public var mood: String?
        public var themes: [String] = []
        public var notes: [LyricsExplanation.LineNote] = []
        public var story: String?
        public var perspective: String?
        public var message: String?
        public var imagery: [LyricsExplanation.LineNote] = []
        public var languageNote: String?
        public var tagline: String?
        public var arcStart: String?
        public var arcEnd: String?
        public var keywords: [String] = []
    }

    public struct Prepared: Sendable, Equatable {
        public var text: String
        public var usedTranslation: Bool
        public var coveredWholeSong: Bool
    }

    public static func prepare(_ request: LyricsExplanationRequest) -> Prepared? {
        var seen = Set<String>()
        var rows: [String] = []
        var used = 0
        var usedTranslation = false
        var covered = true
        for (index, raw) in request.lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, seen.insert(line.lowercased()).inserted else { continue }
            var row = line
            if let translated = request.translatedLines, translated.indices.contains(index) {
                let meaning = translated[index].trimmingCharacters(in: .whitespacesAndNewlines)
                if !meaning.isEmpty, meaning.lowercased() != line.lowercased() {
                    row += " (" + meaning + ")"
                    usedTranslation = true
                }
            }
            guard used + row.count <= characterBudget else {
                covered = false
                break
            }
            used += row.count + 1
            rows.append(row)
        }
        guard rows.count >= 2 else { return nil }
        let header = "Song: \(request.title)\nArtist: \(request.artist)\nLyrics"
            + (usedTranslation ? " (each line is followed by its translation in brackets):" : ":")
        return Prepared(text: header + "\n" + rows.joined(separator: "\n"), usedTranslation: usedTranslation, coveredWholeSong: covered)
    }

    public static func instructions(responseLanguage: String) -> String {
        """
        You explain song lyrics to a listener. Use only the lyrics you are given. Never state facts about the artist, \
        the recording or events that the lyrics do not say. When a line has a translation in brackets, use it to understand \
        the line. Write in \(responseLanguage). Reply with one line per label, written as LABEL: text, and nothing else. Never put angle brackets, \
        square brackets or quotation marks around your text. The labels, and what to write after each:
        TAGLINE — the song in at most eight words
        SUMMARY — three or four sentences on what the song is about
        ARC — the feeling at the start, in two or three words then =>, then the feeling at the end, in two or three words
        KEYWORDS — up to \(maximumKeywords) single words that capture the song, separated by commas
        STORY — how the song moves from its beginning to its end, in two sentences
        VOICE — who is speaking and who they are speaking to, in one sentence
        MESSAGE — the main point the song leaves the listener with, in one sentence
        MOOD — two to four words
        THEME — a short theme
        IMAGE — an image, symbol or metaphor used in the lyrics then =>, then what it stands for
        LINE — a lyric line copied exactly then =>, then what it means in one sentence
        LANGUAGE — only when a translation was given: one sentence on wordplay or meaning the translation loses
        Write up to \(maximumThemes) THEME lines, up to \(maximumImages) IMAGE lines and up to \(maximumNotes) LINE lines. \
        Leave out any line you cannot support from the lyrics.
        """
    }

    public static func parse(_ response: String, sourceLines: [String]) -> Parsed? {
        var summary = ""
        var mood: String?
        var themes: [String] = []
        var notes: [LyricsExplanation.LineNote] = []
        var story: String?
        var perspective: String?
        var message: String?
        var imagery: [LyricsExplanation.LineNote] = []
        var languageNote: String?
        var tagline: String?
        var arcStart: String?
        var arcEnd: String?
        var keywords: [String] = []
        let known = Set(sourceLines.map { fold($0) })
        for raw in response.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if let dash = line.range(of: " — "), line.firstIndex(of: ":").map({ $0 > dash.lowerBound }) ?? true {
                line.replaceSubrange(dash, with: ": ")
            }
            guard let colon = line.firstIndex(of: ":") else {
                if !summary.isEmpty, themes.isEmpty, notes.isEmpty, mood == nil, !line.isEmpty { summary += " " + line }
                continue
            }
            let label = line[..<colon].uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "*#- "))
            let value = unbracketed(String(line[line.index(after: colon)...]))
            guard !value.isEmpty else { continue }
            if label.hasPrefix("SUMMARY") {
                summary = value
            } else if label.hasPrefix("TAGLINE") {
                tagline = value.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
            } else if label.hasPrefix("ARC"), let arrow = value.range(of: "=>") {
                let start = value[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
                let end = value[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
                if !start.isEmpty, !end.isEmpty {
                    arcStart = start
                    arcEnd = end
                }
            } else if label.hasPrefix("KEYWORD") {
                var seen = Set<String>()
                keywords = value.split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && $0.count <= 24 && seen.insert($0.lowercased()).inserted }
                keywords = Array(keywords.prefix(maximumKeywords))
            } else if label.hasPrefix("STORY") {
                story = value
            } else if label.hasPrefix("VOICE") {
                perspective = value
            } else if label.hasPrefix("MESSAGE") {
                message = value
            } else if label.hasPrefix("LANGUAGE") {
                languageNote = value
            } else if label.hasPrefix("IMAGE"), imagery.count < maximumImages, let arrow = value.range(of: "=>") {
                let image = value[..<arrow.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'"))
                let meaning = value[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
                if !image.isEmpty, !meaning.isEmpty { imagery.append(.init(line: image, meaning: meaning)) }
            } else if label.hasPrefix("MOOD") {
                mood = value
            } else if label.hasPrefix("THEME"), themes.count < maximumThemes {
                themes.append(value)
            } else if label.hasPrefix("LINE"), notes.count < maximumNotes, let arrow = value.range(of: "=>") {
                let quoted = value[..<arrow.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'"))
                let meaning = value[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
                let key = fold(quoted)
                guard !quoted.isEmpty, !meaning.isEmpty,
                      known.contains(key) || known.contains(where: { $0.contains(key) && key.count >= 8 }) else { continue }
                notes.append(.init(line: quoted, meaning: meaning))
            }
        }
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 else { return nil }
        return Parsed(
            summary: trimmed, mood: mood, themes: themes, notes: notes, story: story, perspective: perspective,
            message: message, imagery: imagery, languageNote: languageNote, tagline: tagline, arcStart: arcStart,
            arcEnd: arcEnd, keywords: keywords
        )
    }

    static func unbracketed(_ text: String) -> String {
        let arrow = "\u{1}"
        var cleaned = text.replacingOccurrences(of: "=>", with: arrow)
        cleaned.removeAll { $0 == "<" || $0 == ">" }
        cleaned = cleaned.replacingOccurrences(of: arrow, with: "=>")
        while cleaned.contains("  ") { cleaned = cleaned.replacingOccurrences(of: "  ", with: " ") }
        return cleaned.trimmingCharacters(in: .whitespaces)
    }

    private static func fold(_ text: String) -> String {
        var folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        if let bracket = folded.range(of: " (") { folded = String(folded[..<bracket.lowerBound]) }
        return folded.filter { $0.isLetter || $0.isNumber || $0 == " " }.trimmingCharacters(in: .whitespaces)
    }
}

public actor LyricsExplainer: FeatureCacheParticipant {
    public static let shared = LyricsExplainer()

    public nonisolated let cacheID = "LyricsExplanations"
    public nonisolated let cacheDisplayName = "Lyrics Explanations"

    private let directory: URL
    private var memory: [String: LyricsExplanation] = [:]
    private var inFlight: [String: Task<LyricsExplanation, Error>] = [:]

    public init(directory: URL? = nil) {
        self.directory = directory ?? FeatureCacheDirectory.url("LyricsExplanations")
    }

    public nonisolated static var isModelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    public func cached(for request: LyricsExplanationRequest) -> LyricsExplanation? {
        guard let prepared = LyricsExplanationPrompt.prepare(request) else { return nil }
        return load(key(for: request, prepared: prepared))
    }

    public func explanation(for request: LyricsExplanationRequest, regenerate: Bool = false) async throws -> LyricsExplanation {
        guard let prepared = LyricsExplanationPrompt.prepare(request) else { throw LyricsExplainerError.noLyrics }
        let key = key(for: request, prepared: prepared)
        if !regenerate, let hit = load(key) { return hit }
        if let running = inFlight[key] { return try await running.value }
        let task = Task<LyricsExplanation, Error> {
            try await Self.generate(request, prepared: prepared)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let result = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        store(result, key: key)
        return result
    }

    private static func generate(_ request: LyricsExplanationRequest, prepared: LyricsExplanationPrompt.Prepared) async throws -> LyricsExplanation {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            let session = LanguageModelSession(instructions: LyricsExplanationPrompt.instructions(responseLanguage: request.responseLanguage))
            let content: String
            do {
                content = try await session.respond(to: prepared.text).content
            } catch let error as LanguageModelSession.GenerationError {
                if case .guardrailViolation = error { throw LyricsExplainerError.declined }
                if case .refusal = error { throw LyricsExplainerError.declined }
                throw LyricsExplainerError.failed
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw LyricsExplainerError.failed
            }
            try Task.checkCancellation()
            guard let parsed = LyricsExplanationPrompt.parse(content, sourceLines: request.lines) else {
                throw LyricsExplainerError.failed
            }
            return LyricsExplanation(
                summary: parsed.summary, mood: parsed.mood, themes: parsed.themes, notes: parsed.notes,
                story: parsed.story, perspective: parsed.perspective, message: parsed.message,
                imagery: parsed.imagery.isEmpty ? nil : parsed.imagery,
                languageNote: prepared.usedTranslation ? parsed.languageNote : nil,
                tagline: parsed.tagline, arcStart: parsed.arcStart, arcEnd: parsed.arcEnd,
                keywords: parsed.keywords.isEmpty ? nil : parsed.keywords,
                usedTranslation: prepared.usedTranslation, coveredWholeSong: prepared.coveredWholeSong
            )
        }
        #endif
        throw LyricsExplainerError.modelUnavailable
    }

    private func key(for request: LyricsExplanationRequest, prepared: LyricsExplanationPrompt.Prepared) -> String {
        let safeID = request.videoId.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        return String(safeID.prefix(64)) + "-" + Lyrics.contentHash(for: "v\(LyricsExplanationPrompt.version)\u{1F}" + prepared.text + "\u{1F}" + request.responseLanguage)
    }

    private func fileURL(_ key: String) -> URL {
        directory.appendingPathComponent(key + ".json")
    }

    private func load(_ key: String) -> LyricsExplanation? {
        if let hit = memory[key] { return hit }
        guard let data = try? Data(contentsOf: fileURL(key)),
              let value = try? JSONDecoder().decode(LyricsExplanation.self, from: data) else { return nil }
        remember(value, key: key)
        return value
    }

    private func store(_ value: LyricsExplanation, key: String) {
        remember(value, key: key)
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: fileURL(key), options: .atomic)
        }
    }

    private func remember(_ value: LyricsExplanation, key: String) {
        if memory.count >= 24 { memory.removeAll(keepingCapacity: true) }
        memory[key] = value
    }

    public func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: directory)
        return FeatureCacheMetrics(
            id: cacheID, displayName: cacheDisplayName, diskBytes: usage.bytes, diskEntries: usage.entries, memoryEntries: memory.count
        )
    }

    public func purgeCacheMemory() async {
        memory.removeAll()
    }

    public func clearCache() async {
        memory.removeAll()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    public func pruneCache() async {
        FeatureCacheDirectory.prune(directory, maxBytes: 2 * 1024 * 1024, maxAge: 180 * 24 * 3600)
    }
}
