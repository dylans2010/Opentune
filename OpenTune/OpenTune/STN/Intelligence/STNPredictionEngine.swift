import Foundation
import RecommendationKit

enum STNStrategy: String, CaseIterable, Sendable, Identifiable {
    case daily, now, hidden, rediscover, trending, seasonal, night, mix, surprise, artist, favorites, meaningful, added
    var id: Self { self }
    var title: String {
        switch self {
        case .daily: String(localized: "Daily Note")
        case .now: String(localized: "Note for Right Now")
        case .hidden: String(localized: "Hidden Gems")
        case .rediscover: String(localized: "Rediscover Notes")
        case .trending: String(localized: "Trending in Your Library")
        case .seasonal: String(localized: "Seasonal Notes")
        case .night: String(localized: "Late Night Notes")
        case .mix: String(localized: "Note Mix")
        case .surprise: String(localized: "Surprise Me")
        case .artist: String(localized: "Artist Discovery")
        case .favorites: String(localized: "Forgotten Favorites")
        case .meaningful: String(localized: "Meaningful Moments")
        case .added: String(localized: "Recently Added")
        }
    }
}

struct STNContextEngine {
    let date: Date
    let daypart: Int
    let weekday: Int
    let quarter: Int
    static func season(_ date: Date) -> Int { Calendar.current.component(.month, from: date) % 12 / 3 }
    init(_ date: Date) {
        self.date = date
        daypart = STNPreferenceLearning.daypart(date)
        weekday = Calendar.current.component(.weekday, from: date) - 1
        quarter = Self.season(date)
    }
    func relevance(_ track: STNTrack) -> Double {
        let samples = Double(max(3, track.plays))
        let day = Double(track.weekdayPlays?[weekday] ?? 0)
        let hour = Double(track.dayparts[daypart])
        return (day * 0.3 + hour * 0.7) / samples
    }
}

enum STNConfidenceEngine {
    static func estimate(_ track: STNTrack, clip: STNSongSegment, match: Double) -> Double {
        let evidence = min(1, Double(track.measured + track.playlists + (track.favorite ? 2 : 0)) / 6)
        let coherence = clip.meaning?.coherence ?? clip.confidence
        return min(1, clip.confidence * 0.55 + evidence * 0.15 + coherence * 0.2 + min(0.1, max(0, match)))
    }
}

enum STNExplorationEngine {
    static func novelty(_ track: STNTrack, affinity: Double) -> Double {
        let distance = 1 / (1 + abs(affinity) * 2)
        return distance * 0.4 + 0.3 / sqrt(Double(1 + track.plays)) + 0.3 / sqrt(Double(1 + (track.artistPlays ?? 0)))
    }
}

struct STNPredictionEngine {
    let strategy: STNStrategy
    let context: STNContextEngine

    func weight(_ track: STNTrack, clip: STNSongSegment, affinity: Double, lastShown: Date?) -> Double? {
        let since = track.lastPlayed.map { context.date.timeIntervalSince($0) / 86400 }
        let age = track.added.map { context.date.timeIntervalSince($0) / 86400 }
        let season = track.seasonalPlays?[context.quarter] ?? 0
        let trend = (track.recentPlays ?? 0) - (track.previousPlays ?? 0)
        let novelty = STNExplorationEngine.novelty(track, affinity: affinity)
        switch strategy {
        case .daily:
            let today = lastShown.map { Calendar.current.isDate($0, inSameDayAs: context.date) } ?? false
            let seasonalAffinity = Double(season) / Double(max(1, track.plays))
            let newAddition = age.map { (0..<2).contains($0) } ?? false
            return context.relevance(track) * 0.25 + (today ? -0.25 : 0)
                + (newAddition ? 0.12 : 0) + seasonalAffinity * 0.08
        case .now:
            return context.relevance(track) + 0.5 * AffinityMath.recency(lastPlayed: track.lastPlayed, now: context.date, halfLife: 7200)
        case .hidden:
            guard !track.inRotation, track.plays <= 3 else { return nil }
            return novelty + clip.confidence * 0.3
        case .rediscover:
            guard let since, since > 21 else { return nil }
            return min(1, since / 120) + Double(track.completions) / Double(max(2, track.plays))
        case .trending:
            guard trend > 0, (track.recentPlays ?? 0) >= 2 else { return nil }
            return log1p(Double(trend))
        case .seasonal:
            guard season > 0 else { return nil }
            return Double(season) / Double(max(1, track.plays)) + affinity * 0.2
        case .night:
            let atmospheric = [.calm, .mysterious, .nostalgic, .melancholic].contains(clip.mood)
            guard atmospheric || clip.meaning?.concepts.contains("night") == true || track.dayparts[0] > 0 else { return nil }
            return (atmospheric ? 0.5 : 0) + 0.25 * Double(track.dayparts[0]) / Double(max(1, track.plays)) + (clip.meaning?.impact ?? 0)
        case .mix: return novelty * 0.25
        case .surprise: return novelty * 1.4 - max(0, affinity) + (lastShown == nil ? 0.35 : 0)
        case .artist:
            guard let plays = track.artistPlays, plays <= 4 else { return nil }
            return 1 / Double(1 + plays)
        case .favorites: return track.forgotten ? min(1, (since ?? 0) / 150) : nil
        case .meaningful:
            guard let meaning = clip.meaning, meaning.impact > 0.42 else { return nil }
            return meaning.impact + abs(meaning.progression) * 0.2
        case .added:
            guard let age, (0...30).contains(age) else { return nil }
            return 1 - age / 30
        }
    }
}
