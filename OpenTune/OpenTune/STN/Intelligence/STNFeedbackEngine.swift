import Foundation
import FoundationModels

enum STNReason: String, CaseIterable, Codable, Sendable {
    case song, artist, part, color, mood, lyrics, mainstream, repetitive, energetic, slow, share, different, other

    var title: String {
        switch self {
        case .song: String(localized: "I don’t like this song")
        case .artist: String(localized: "I don’t like this artist")
        case .part: String(localized: "Wrong part of the song")
        case .color: String(localized: "Wrong color")
        case .mood: String(localized: "Wrong mood")
        case .lyrics: String(localized: "Lyrics don’t fit")
        case .mainstream: String(localized: "Too mainstream")
        case .repetitive: String(localized: "Too repetitive")
        case .energetic: String(localized: "Too energetic")
        case .slow: String(localized: "Too slow")
        case .share: String(localized: "Not something I would share")
        case .different: String(localized: "I want something different")
        case .other: String(localized: "Other")
        }
    }
}

enum STNVote: String, Codable, Sendable, CaseIterable {
    case accepted, rejected, general, more, less, used, saved, sameMood
}

struct STNFeedback: Codable, Sendable {
    var eventID: UUID? = UUID()
    let vote: STNVote
    var reasons = Set<STNReason>()
    var text = ""
    var writtenAdjustments: [String: Double] = [:]
    var date = Date.now
}

enum STNFeedbackEngine {
    static let vocabulary = [
        "red": "color:red", "orange": "color:orange", "yellow": "color:yellow",
        "green": "color:green", "blue": "color:blue", "purple": "color:purple",
        "pink": "color:pink", "mint": "color:mint", "cyan": "color:cyan",
        "rose": "color:rose", "indigo": "color:indigo", "lime": "color:lime",
        "slow": "tempo:slow", "slower": "tempo:slow", "fast": "tempo:fast", "faster": "tempo:fast",
        "sad": "mood:melancholic", "calmer": "mood:calm", "chill": "mood:calm",
        "love": "subject:love", "night": "subject:night", "memories": "subject:memory",
        "loss": "subject:loss", "ambition": "subject:ambition", "celebration": "subject:celebration",
        "chorus": "section:chorus", "hook": "section:hook", "bridge": "section:bridge",
        "verse": "section:verse", "instrumental": "type:instrumental", "lyrics": "type:lyrics",
        "mainstream": "audience:large", "obscure": "audience:small", "different": "explore",
        "variety": "variety", "english": "language:en", "spanish": "language:es", "french": "language:fr"
    ].merging(Dictionary(uniqueKeysWithValues: STNMood.allCases.map { ($0.rawValue, "mood:" + $0.rawValue) })) { a, _ in a }

    static func interpret(_ feedback: STNFeedback, for pick: STNRecommendation) async -> STNFeedback {
        var result = feedback
        let text = feedback.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return result }
        var words = vocabulary
        words["artist"] = "artist:" + pick.track.artist
        words["song"] = "song:" + pick.id
        words["color"] = "swatch:" + pick.color.hex
        words["part"] = "clip:\(pick.id):\(pick.segment.id)"
        if let genre = pick.song.genre { words[genre.lowercased()] = "genre:" + genre.lowercased() }
        let fallback = parse(text, words: words)
        result.writtenAdjustments = fallback
        guard !Task.isCancelled, FeatureFlags.isEnabled(FeatureFlags.songToNote),
              !ProcessInfo.processInfo.isLowPowerModeEnabled,
              ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return result }
        guard #available(iOS 26.0, *) else { return result }
        guard SystemLanguageModel.default.isAvailable else { return result }
        let session = LanguageModelSession(instructions: """
            Classify a listener's feedback. Respond only with space-separated signed words.
            +word means requested, -word means disliked. Use only explicit preferences.
            Allowed words: \(words.keys.sorted().joined(separator: ", ")).
            """)
        if let response = try? await session.respond(to: String(text.prefix(500))) {
            for token in response.content.lowercased().split(whereSeparator: \.isWhitespace) {
                guard let sign = token.first, sign == "+" || sign == "-",
                      let key = words[String(token.dropFirst())] else { continue }
                result.writtenAdjustments[key] = sign == "+" ? 1 : -1
            }
        }
        return result
    }

    static func parse(_ text: String, words: [String: String]) -> [String: Double] {
        var changes: [String: Double] = [:]
        var direction = 1.0
        let tokens = text.lowercased().split { !$0.isLetter }.map(String.init)
        for (i, word) in tokens.enumerated() {
            if ["less", "hate", "no", "not", "avoid", "too", "dislike", "wrong", "never"].contains(word)
                || (word == "t" && i > 0 && tokens[i - 1] == "don") {
                direction = -1
            } else if ["more", "prefer", "but", "instead", "want"].contains(word) {
                if i > 0 && ["no", "not", "t", "never"].contains(tokens[i - 1]) { continue }
                direction = 1
            } else if let key = words[word] {
                changes[key] = direction
            }
        }
        return changes
    }
}
