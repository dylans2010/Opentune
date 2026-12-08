import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct SemanticIntelligenceRefiner: Sendable {
    static let timeout: Duration = .milliseconds(2500)
    static let maximumAdditions = 2
    static let maximumPhraseLength = 60
    static let maximumPhraseWords = 6
    static let maximumPromptLength = 160

    func additionalQueries(for query: SearchAnalyzedQuery, existing: [String]) async -> [String] {
        let description = String(query.trimmed.prefix(Self.maximumPromptLength))
        guard !description.isEmpty, Self.isSystemReady else { return [] }
        let (stream, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let work = Task(priority: .userInitiated) {
            if let text = await Self.generate(for: description), !Task.isCancelled { continuation.yield(text) }
            continuation.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: Self.timeout)
            continuation.finish()
        }
        continuation.onTermination = { _ in
            work.cancel()
            timer.cancel()
        }
        var response: String?
        for await text in stream {
            response = text
            break
        }
        work.cancel()
        timer.cancel()
        guard let response, !Task.isCancelled else { return [] }
        return Self.sanitized(response, query: query, existing: existing)
    }

    private static var isSystemReady: Bool {
        let process = ProcessInfo.processInfo
        guard !process.isLowPowerModeEnabled else { return false }
        return process.thermalState == .nominal || process.thermalState == .fair
    }

    private static func generate(for description: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability, !Task.isCancelled else { return nil }
            let session = LanguageModelSession(
                instructions: """
                You help a music search engine. A listener describes the music they want. Reply with up to two short \
                search phrases of two to five lowercase words, one per line, built only from genres, moods, eras, \
                instruments or activities that the description implies. Never name artists, songs or albums. \
                No numbering and no commentary.
                """
            )
            do {
                let response = try await session.respond(
                    to: description, options: GenerationOptions(maximumResponseTokens: 48)
                )
                return response.content
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    static func sanitized(_ response: String, query: SearchAnalyzedQuery, existing: [String]) -> [String] {
        var seen = Set(existing.map(SearchText.normalizedKey))
        seen.insert(query.normalized)
        let latestYear = Calendar(identifier: .gregorian).component(.year, from: Date()) + 1
        let queryTokens = Set(query.tokens)
        var result: [String] = []
        for line in response.split(whereSeparator: \.isNewline) {
            guard result.count < maximumAdditions else { break }
            var stripped = line.drop { !$0.isLetter && !$0.isNumber }
            let marker = stripped.prefix { $0.isNumber }
            if !marker.isEmpty, let next = stripped.dropFirst(marker.count).first, next == "." || next == ")" {
                stripped = stripped.dropFirst(marker.count).drop { !$0.isLetter && !$0.isNumber }
            }
            guard stripped.count <= maximumPhraseLength, !stripped.contains(":") else { continue }
            let words = stripped.split(separator: " ")
            let hasProperNoun = words.dropFirst().contains { word in
                word.first?.isUppercase == true && !queryTokens.contains(SearchText.normalizedKey(String(word)))
            }
            guard !hasProperNoun else { continue }
            let tokens = SearchText.tokens(String(stripped))
            guard (2...maximumPhraseWords).contains(tokens.count) else { continue }
            let isClean = tokens.allSatisfy { token in
                if queryTokens.contains(token) { return true }
                if SearchQueryVocabulary.connector == token || SearchQueryVocabulary.featureMarkers.contains(token) { return false }
                guard token.contains(where: \.isNumber) else { return true }
                return SearchQueryVocabulary.decadeStart(for: token) != nil
                    || SearchQueryVocabulary.year(for: token, latest: latestYear) != nil
            }
            let phrase = tokens.joined(separator: " ")
            guard isClean, seen.insert(phrase).inserted else { continue }
            result.append(phrase)
        }
        return result
    }
}
