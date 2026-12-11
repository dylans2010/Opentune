import Foundation
import MusicIntelligenceCXX

/// Session-level state: the anchor, momentum, skip streak and intent changes.
///
/// The anchor is the rule that stops a song played from Search from turning a
/// session into unrelated historical favourites.
final class SessionIntelligenceEngine {
    struct Anchor: Sendable, Equatable {
        var itemID: String
        var artistKey: String?
        var genreKey: String?
        var origin: String?
        var setAt: Date
        var strength: Double
    }

    private(set) var sessionID = UUID()
    private(set) var startedAt = Date()
    private(set) var eventCount = 0
    private(set) var completedCount = 0
    private(set) var earlySkipCount = 0
    private(set) var skipStreak = 0
    private(set) var energyEMA = 0.5
    private(set) var anchor: Anchor?
    private(set) var manualSelections = 0
    private var recentSkipTimes: [Date] = []

    func begin(at date: Date = Date()) {
        sessionID = UUID()
        startedAt = date
        eventCount = 0
        completedCount = 0
        earlySkipCount = 0
        skipStreak = 0
        energyEMA = 0.5
        anchor = nil
        manualSelections = 0
        recentSkipTimes.removeAll()
    }

    func apply(_ event: MIEvent, energy: Double? = nil) {
        eventCount += 1
        switch event.kind {
        case .playbackStarted:
            if let id = event.itemID {
                if let origin = event.origin, origin == "search" || origin == "manual" || origin == "siri" {
                    manualSelections += 1
                    anchor = Anchor(
                        itemID: id, artistKey: event.artistKey, genreKey: event.genreKey,
                        origin: origin, setAt: event.at,
                        strength: min(0.95, 0.7 + 0.1 * Double(manualSelections))
                    )
                } else if anchor == nil {
                    anchor = Anchor(
                        itemID: id, artistKey: event.artistKey, genreKey: event.genreKey,
                        origin: event.origin, setAt: event.at, strength: 0.55
                    )
                } else if var current = anchor, current.itemID != id {
                    // A non-manual pick follows the anchor rather than replacing it.
                    current.strength = max(0.35, current.strength - 0.05)
                    anchor = current
                }
            }
            if let energy {
                energyEMA = energyEMA * 0.6 + energy * 0.4
            }
        case .playbackCompleted:
            completedCount += 1
            skipStreak = 0
        case .playbackSkippedEarly:
            earlySkipCount += 1
            skipStreak += 1
            recentSkipTimes.append(event.at)
        case .playbackSkippedLate:
            recentSkipTimes.append(event.at)
        case .recommendationDismissed:
            skipStreak += 1
        case .privateSessionEnded:
            break
        default:
            break
        }
        if recentSkipTimes.count > 12 { recentSkipTimes.removeFirst(recentSkipTimes.count - 12) }
    }

    func setAnchor(_ item: MIMusicItem, origin: String, at date: Date = Date()) {
        anchor = Anchor(
            itemID: item.id, artistKey: item.artistKey, genreKey: item.genreKey,
            origin: origin, setAt: date, strength: 0.9
        )
    }

    /// Anchor influence decays with time and with explicit intent changes.
    func anchorBoost(for item: MIMusicItem, now: Date = Date()) -> Double {
        guard let anchor else { return 0 }
        let age = max(0, now.timeIntervalSince(anchor.setAt))
        let freshness = exp(-age / (2.5 * 3_600))
        let strength = anchor.strength * freshness
        guard strength > 0.12 else { return 0 }
        var score = 0.0
        if item.id == anchor.itemID { score = 0.35 }
        if let artist = anchor.artistKey, item.artistKey == artist { score = max(score, 0.55) }
        if let genre = anchor.genreKey, item.genreKey == genre { score = max(score, 0.3) }
        return score * strength
    }

    /// True when the listener keeps skipping: change direction, but not on one skip.
    var shouldChangeDirection: Bool {
        guard skipStreak >= 3 else { return false }
        guard let last = recentSkipTimes.last else { return skipStreak >= 3 }
        let window = last.timeIntervalSince(recentSkipTimes.first ?? last)
        return window <= 15 * 60 || skipStreak >= 4
    }

    var momentum: Double {
        let attempts = completedCount + earlySkipCount
        guard attempts > 0 else { return 0.5 }
        return min(1, max(0, Double(completedCount) / Double(attempts)))
    }

    var isFresh: Bool { eventCount <= 3 }
}

/// Markov transition model over track sequences, built from real hand-overs.
///
/// The counting, decay and normalisation live in C (`mi_seq_*`), so the model
/// stays bounded and cheap even after months of listening.
final class ListeningPatternEngine {
    private let model = SequenceModelEngine()
    private var lastItem: String?
    private var lastAt: Date?
    private let freshnessWindow: TimeInterval = 30 * 60

    func observeStart(itemID: String, at date: Date) {
        defer { lastItem = itemID; lastAt = date }
        guard let previous = lastItem, previous != itemID else { return }
        if let lastAt, date.timeIntervalSince(lastAt) > freshnessWindow { return }
        model.observe(from: previous, to: itemID, at: date)
    }

    func distribution(after itemID: String, now: Date = Date()) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: model.distribution(after: itemID, now: now, limit: 16).map { ($0.itemID, $0.probability) })
    }

    func probability(from itemID: String, to nextID: String, now: Date = Date()) -> Double {
        model.probability(from: itemID, to: nextID, now: now)
    }

    func predict(after itemID: String, limit: Int) -> [(itemID: String, probability: Double)] {
        model.distribution(after: itemID, limit: limit)
    }

    func edgeCount() -> Int { model.edgeCount }

    func exportEdges() -> [SequenceModelEngine.Edge] { model.exportEdges() }

    func restore(_ edges: [SequenceModelEngine.Edge]) { model.restore(edges) }

    func reset() { model.reset() }
}

/// Repeated (time slot, genre/artist) patterns with a minimum support.
final class HabitRecognitionEngine {
    private var counts: [String: Int] = [:]
    private let minimumSupport = 3

    func observe(_ event: MIEvent) {
        guard event.reward != nil else { return }
        let slot = "t\(event.context.timeBucket)-w\(event.context.weekday)"
        if let genre = event.genreKey { counts["\(slot)|genre:\(genre)", default: 0] += 1 }
        if let artist = event.artistKey { counts["\(slot)|artist:\(artist)", default: 0] += 1 }
    }

    func habits(limit: Int) -> [(pattern: String, support: Int)] {
        counts.filter { $0.value >= minimumSupport }
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .map { ($0.key, $0.value) }
    }

    /// Bonus when a candidate fits a recognised habit in this context.
    func bonus(context: MIContext, item: MIMusicItem) -> Double {
        let slot = "t\(context.timeBucket)-w\(context.weekday)"
        var total = 0.0
        if let genre = item.genreKey, let count = counts["\(slot)|genre:\(genre)"] {
            total += min(0.12, Double(count) * 0.015)
        }
        if let count = counts["\(slot)|artist:\(item.artistKey)"] {
            total += min(0.16, Double(count) * 0.02)
        }
        return total
    }
}

/// Structured intent for a natural-language music request. Pure and local.
public struct MINaturalLanguageIntent: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case similarToCurrent
        case usedToPlay
        case notHeardRecently
        case highEnergyLibrary
        case calmNow
        case frequentlyReplayed
        case newArtists
        case seasonRecall
        case unknown
    }

    public var kind: Kind
    public var season: String?
    public var targetEnergy: Double?
    public var originalQuery: String

    public init(kind: Kind, season: String? = nil, targetEnergy: Double? = nil, originalQuery: String = "") {
        self.kind = kind
        self.season = season
        self.targetEnergy = targetEnergy
        self.originalQuery = originalQuery
    }

    public var isActionable: Bool { kind != .unknown }
}

final class IntentPredictionEngine {
    private static let seasons = ["summer", "winter", "spring", "autumn", "fall"]

    func parse(_ query: String) -> MINaturalLanguageIntent {
        let text = MIKey.normalize(query)
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }

        if has(["similar to this", "like this song", "more like this", "sounds like this", "similar songs"]) {
            return MINaturalLanguageIntent(kind: .similarToCurrent, originalQuery: query)
        }
        if has(["used to play", "used to listen", "i used to", "back in the day", "childhood"]) {
            let season = Self.seasons.first { text.contains($0) }
            return MINaturalLanguageIntent(kind: .usedToPlay, season: season, originalQuery: query)
        }
        if has(["haven t heard", "havent heard", "not heard in", "in a while", "forgot", "forgotten", "rediscover"]) {
            return MINaturalLanguageIntent(kind: .notHeardRecently, originalQuery: query)
        }
        if has(["high energy", "energetic", "pump", "workout", "hype", "upbeat"]) {
            return MINaturalLanguageIntent(kind: .highEnergyLibrary, targetEnergy: 0.78, originalQuery: query)
        }
        if has(["calm", "chill", "relax", "sleep", "quiet", "mellow", "tonight"]) {
            return MINaturalLanguageIntent(kind: .calmNow, targetEnergy: 0.32, originalQuery: query)
        }
        if has(["replay", "on repeat", "frequently", "most played", "always play"]) {
            return MINaturalLanguageIntent(kind: .frequentlyReplayed, originalQuery: query)
        }
        if has(["new artists", "something new", "discover", "artists i don t know"]) {
            return MINaturalLanguageIntent(kind: .newArtists, originalQuery: query)
        }
        if let season = Self.seasons.first(where: { text.contains($0) }) {
            return MINaturalLanguageIntent(kind: .seasonRecall, season: season, originalQuery: query)
        }
        return MINaturalLanguageIntent(kind: .unknown, originalQuery: query)
    }

    /// A short, honest prediction of what the next query will be about.
    func predictNext(query: String, history: [String]) -> String? {
        let tokens = MIKey.tokens(query)
        guard let last = tokens.last, last.count >= 3 else { return nil }
        let previousQueries = history.filter { $0.lowercased().hasPrefix(last.lowercased()) && $0.count > last.count }
        guard let best = previousQueries.max(by: { $0.count < $1.count }) else { return nil }
        // Only echo a phrase the listener already typed before.
        return best.count > last.count + 1 ? best : nil
    }
}
