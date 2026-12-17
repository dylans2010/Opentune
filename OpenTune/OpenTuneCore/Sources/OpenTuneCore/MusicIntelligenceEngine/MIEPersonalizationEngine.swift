import Foundation

/// Applies compatible personalization strictly inside the eligible candidate
/// pool. Personalization decides WHICH eligible songs are picked — it can never
/// introduce an artist or song that failed mandatory validation, and explicit
/// user instructions always outrank learned preferences.
public struct MIEPersonalizationEngine: Sendable {
    public var memory: MusicMemorySnapshot
    public var profile: ListeningTasteProfile
    public var context: MIEListeningContext
    public var intent: MIEGenerationIntent

    public init(memory: MusicMemorySnapshot, profile: ListeningTasteProfile, context: MIEListeningContext, intent: MIEGenerationIntent) {
        self.memory = memory
        self.profile = profile
        self.context = context
        self.intent = intent
    }

    /// Boosts candidates using on-device taste signals. Operates on the
    /// validated pool only; the caller must pass already-eligible candidates.
    public func adjust(_ candidates: [MIECandidate]) -> [MIECandidate] {
        guard memory.isEnabled || !profile.topArtists.isEmpty else { return candidates }
        let now = Date()
        return candidates.map { candidate in
            var adjusted = candidate
            var affinity: Double = 0

            // Music Memory per-track and per-artist preference (0...1 centred at 0.5).
            if memory.isEnabled {
                let pref = memory.preference(for: candidate.song, now: now)
                affinity += (pref - 0.5) * 0.5
            }

            // Store-derived artist/genre affinity.
            let artistKey = MusicMemorySnapshot.key(MusicMemorySnapshot.primaryArtist(candidate.song.artist))
            if let ranked = profile.topArtists.first(where: { MusicMemorySnapshot.key($0.artist) == artistKey }) {
                let maxScore = max(1, profile.topArtists.first?.score ?? 1)
                affinity += 0.3 * Double(ranked.score) / Double(maxScore)
            }
            if let genre = candidate.song.genre {
                let genreKey = MusicMemorySnapshot.key(genre)
                if let ranked = profile.topGenres.first(where: { MusicMemorySnapshot.key($0.genre) == genreKey }) {
                    let maxCount = max(1, profile.topGenres.first?.count ?? 1)
                    affinity += 0.2 * Double(ranked.count) / Double(maxCount)
                }
            }

            // Familiarity signals from the store profile.
            let plays = context.playedCount > 0 ? playScore(for: candidate.song) : 0
            switch intent.discoveryPreference {
            case .favorites:
                affinity += 0.35 * plays
            case .deepCuts, .newDiscovery:
                affinity -= 0.25 * plays
            case .trending:
                affinity += 0.15 * recencyScore(for: candidate.song)
            case .balanced:
                affinity += 0.1 * plays
            }

            // Time-of-day fit: late-night listening favours mellow energy.
            if context.isLateNight {
                let profile = MIESemanticAnalyzer.profile(for: candidate.song, intent: intent)
                if profile.energy < 0.45 { affinity += 0.08 }
            }

            // Clamp the personalization nudge to a sane band so it reorders
            // but never dominates hard correctness.
            let nudge = max(-0.35, min(0.45, affinity))
            adjusted.score += nudge
            adjusted.componentScores["personalAffinity"] = max(0, min(1, 0.5 + nudge))
            return adjusted
        }
    }

    private func playScore(for song: Song) -> Double {
        // 0 for never played → 1 for heavily played, using memory track data.
        guard let track = memory.tracks[song.videoId] else { return 0 }
        let total = Double(track.plays + track.skips)
        guard total > 0 else { return track.isLiked ? 0.4 : 0 }
        let positive = Double(track.completions) + 0.5 * Double(max(0, track.plays - track.completions))
        return min(1, max(0, (positive - Double(track.skips)) / (total + 1)))
    }

    private func recencyScore(for song: Song) -> Double {
        // Catalogue recency: newer releases score higher for "trending".
        guard let year = song.releaseYear else { return 0.3 }
        let nowYear = Calendar.current.component(.year, from: Date())
        return min(1, max(0, Double(year - (nowYear - 8)) / 8.0))
    }
}
