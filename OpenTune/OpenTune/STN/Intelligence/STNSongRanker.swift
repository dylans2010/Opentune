import Foundation
import OpenTuneCore
import RecommendationKit

struct STNSongRanker {
    let prediction: STNPredictionEngine
    let intent: STNExpressionSession?
    let profile: STNSocialMusicProfile
    let time: Int
    let now: Date
    private var seen = [String: Date]()
    private var playedSegments = [String: Date]()
    private let variety: Double
    private let explore: Double

    init(store: STNFeedbackStore, now: Date = .now, strategy: STNStrategy = .daily,
         intent: STNExpressionSession? = nil) {
        prediction = STNPredictionEngine(strategy: strategy, context: STNContextEngine(now))
        self.intent = intent
        self.now = now
        time = STNPreferenceLearning.daypart(now)
        profile = store.combined(for: intent)
        variety = profile.value("variety")
        explore = profile.value("explore")
        for entry in store.history.prefix(80).reversed() {
            if let reset = store.social.resetAt, entry.shownAt < reset { continue }
            if let context = entry.expressionContext, context != intent?.context { continue }
            let id = entry.song.id
            let reasons = entry.feedback?.reasons ?? []
            let edits = entry.feedback?.writtenAdjustments.keys.map { $0 } ?? []
            let colorOnly = reasons.isSubset(of: [.color, .other]) && edits.allSatisfy { $0.hasPrefix("color:") || $0.hasPrefix("swatch:") }
                && (reasons.contains(.color) || !edits.isEmpty)
            if colorOnly || reasons == [.artist] { continue }
            playedSegments["\(id):\(entry.segment.id)"] = entry.shownAt
            if !reasons.contains(.part) && !reasons.contains(.artist) { seen[id] = entry.shownAt }
        }
    }

    private func affinity(_ entry: STNIndexEntry) -> Double {
        let features = STNPreferenceLearning.trackFeatures(entry.track, language: entry.analysis?.language,
                                                            bpm: entry.analysis?.bpm, time: time)
        return STNPreferenceLearning.match(features, profile: profile)
    }

    func score(_ entry: STNIndexEntry) -> Double {
        let track = entry.track
        let frequency = AffinityMath.playScore(track.plays)
        let completion = Double(track.completions) / Double(max(1, track.measured))
        let skip = AffinityMath.skipRate(plays: track.plays, skips: track.skips, minimumSamples: 1)
        let context = Double(track.dayparts[time]) / Double(max(2, track.plays))
        let recency = AffinityMath.recency(lastPlayed: track.lastPlayed, now: now)
        let fatigue = AffinityMath.recency(lastPlayed: seen[track.id], now: now, halfLife: 24 * 3600)
        let familiarity = frequency * 0.12 + completion * 0.09 + track.memoryAffinity * 0.12 - skip * 0.19
        let library = (track.favorite ? 0.08 : 0) + min(0.06, Double(track.playlists) * 0.02)
        let discovery = (track.forgotten ? 0.09 : 0) + (1 - frequency) * (0.05 + explore * 0.2)
        return familiarity + library + discovery + context * 0.08 + recency * 0.04
            + affinity(entry) - fatigue * (0.38 + variety * 0.28)
    }

    private func segmentScore(_ clip: STNSongSegment, id: String) -> Double {
        let features = STNPreferenceLearning.segmentFeatures(clip, id: id, time: time)
        let prior = playedSegments["\(id):\(clip.id)"]
        let repeatCost = AffinityMath.recency(lastPlayed: prior, now: now, halfLife: 3 * 86_400)
        return clip.score * clip.confidence + STNPreferenceLearning.match(features, profile: profile) - 0.26 * repeatCost
    }

    func queue(from entries: [String: STNIndexEntry]) -> [STNRecommendation] {
        var candidates: [(entry: STNIndexEntry, segments: [STNSongSegment], score: Double)] = []
        for entry in entries.values {
            if Task.isCancelled { return [] }
            guard !entry.track.song.isLocalTrack, entry.analysis?.version == STNSegmentAnalyzer.version,
                  let clips = entry.analysis?.segments, !clips.isEmpty else { continue }
            let affinity = affinity(entry)
            let ranked = clips.compactMap { clip -> (STNSongSegment, Double, Double)? in
                guard let weight = prediction.weight(entry.track, clip: clip, affinity: affinity, lastShown: seen[entry.track.id]),
                      let match = intent?.match(entry, clip) ?? (intent == nil ? 0.0 : nil) else { return nil }
                let certainty = STNConfidenceEngine.estimate(entry.track, clip: clip, match: match)
                let quality = segmentScore(clip, id: entry.track.id) + certainty * 0.15
                return (clip, quality, match + weight)
            }.sorted { $0.1 + $0.2 > $1.1 + $1.2 }
            guard let top = ranked.first else { continue }
            let bonus = max(0, top.1) * 0.4 + top.2
            candidates.append((entry, ranked.map(\.0), score(entry) + bonus))
        }
        candidates.sort { $0.score == $1.score ? $0.entry.track.id < $1.entry.track.id : $0.score > $1.score }
        var queue = [STNRecommendation]()
        var identities = Set<String>()
        var artists = Set<String>()
        var moods = Set<STNMood>()
        var themes = Set<String>()
        let interval = prediction.strategy == .mix || explore > 0.3 ? 2 : 4
        while queue.count < 10 && !candidates.isEmpty {
            let discoverySlot = (queue.count + 2).isMultiple(of: interval) && !queue.isEmpty
            func diverseScore(_ i: Int) -> Double {
                let item = candidates[i]
                var adjusted = item.score
                if artists.contains(item.entry.track.artist) { adjusted -= 0.24 + variety * 0.3 }
                if let mood = item.segments.first?.mood, moods.contains(mood) { adjusted -= 0.09 }
                if let concepts = item.segments.first?.meaning?.concepts, !concepts.isEmpty {
                    let overlap = Double(themes.intersection(concepts).count) / Double(concepts.count)
                    adjusted -= overlap * (prediction.strategy == .mix ? 0.24 : 0.08)
                }
                if discoverySlot && !item.entry.track.inRotation && seen[item.entry.track.id] == nil { adjusted += 0.35 }
                return adjusted
            }
            guard let best = candidates.indices.max(by: { diverseScore($0) < diverseScore($1) }) else { break }
            let item = candidates.remove(at: best)
            let track = item.entry.track
            guard identities.insert(LibraryDuplicates.key(for: track.song)).inserted,
                  let segment = item.segments.first, let analysis = item.entry.analysis else { continue }
            let colors = STNColorEngine.palette(for: segment, artwork: analysis.artwork, profile: profile)
            guard let color = colors.first else { continue }
            let match = intent?.match(item.entry, segment) ?? 0
            queue.append(STNRecommendation(track: track, language: analysis.language, bpm: analysis.bpm,
                                           artwork: analysis.artwork, segments: item.segments, segment: segment,
                                           colors: colors, color: color, personalMatch: affinity(item.entry) > 0.12,
                                           contextualPlays: track.dayparts[time],
                                           confidence: STNConfidenceEngine.estimate(track, clip: segment, match: match),
                                           expression: intent))
            themes.formUnion(segment.meaning?.concepts ?? [])
            artists.insert(track.artist)
            if let mood = segment.mood { moods.insert(mood) }
        }
        return queue
    }
}
