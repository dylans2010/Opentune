import Foundation

/// A mood a listener can name in a query.
enum SKQMood: String, Hashable, Sendable, CaseIterable {
    case happy, sad, calm, energetic, romantic, angry, nostalgic, focus, sleep, party, workout, dark
}

/// Maps mood words to a `SKQMood` so a query like "chill songs" can steer
/// ranking without a model.
struct SKQMoodVocabulary: Sendable {
    private static let table: [SKQMood: [String]] = [
        .happy: ["happy", "joyful", "upbeat", "cheerful", "sunny", "feel good"],
        .sad: ["sad", "melancholy", "heartbreak", "cry", "lonely", "blue"],
        .calm: ["calm", "chill", "relax", "mellow", "soft", "ambient", "peaceful"],
        .energetic: ["energetic", "hype", "fast", "pump", "adrenaline", "banger"],
        .romantic: ["romantic", "love", "date", "slow dance", "sensual"],
        .angry: ["angry", "rage", "heavy", "aggressive", "scream"],
        .nostalgic: ["nostalgic", "throwback", "memories", "old school", "retro"],
        .focus: ["focus", "study", "concentrate", "instrumental", "lofi", "lo-fi"],
        .sleep: ["sleep", "bedtime", "dreamy", "night", "lullaby"],
        .party: ["party", "club", "dance", "festival", "turn up"],
        .workout: ["workout", "gym", "run", "training", "cardio"],
        .dark: ["dark", "moody", "haunting", "eerie", "gloomy"]
    ]

    /// Every mood named in the text, strongest first.
    func moods(in text: String) -> [SKQMood] {
        let lower = text.lowercased()
        var hits: [(mood: SKQMood, weight: Int)] = []
        for (mood, words) in Self.table {
            let weight = words.reduce(0) { partial, word in
                partial + (lower.contains(word) ? (word.contains(" ") ? 2 : 1) : 0)
            }
            if weight > 0 { hits.append((mood, weight)) }
        }
        return hits.sorted { $0.weight > $1.weight }.map(\.mood)
    }

    /// The single best mood, or nil.
    func dominantMood(in text: String) -> SKQMood? {
        moods(in: text).first
    }

    /// Words that carry the mood signal, for stripping before title matching.
    func moodWords(in text: String) -> [String] {
        let lower = text.lowercased()
        return Self.table.values.flatMap { $0 }.filter { lower.contains($0) }
    }
}
