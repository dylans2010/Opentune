import Foundation

/// Contextual shaping from information the app already owns: the clock, the
/// current playback source and the list the listener chose. No location,
/// motion or microphone permission is involved.
public enum SmartShuffleContextAnalysis {
    /// How strongly the listener usually plays music at this hour and weekday.
    /// A flat history contributes nothing (0.5).
    public static func timeAffinity(memory: MusicMemorySnapshot, at now: Date, calendar: Calendar = .current) -> Double {
        guard memory.isEnabled else { return 0.5 }
        let hour = calendar.component(.hour, from: now)
        let weekday = max(0, min(6, calendar.component(.weekday, from: now) - 1))
        let hourValues = memory.hourlyPlays
        let dayValues = memory.weekdayPlays
        guard hourValues.indices.contains(hour), dayValues.indices.contains(weekday) else { return 0.5 }
        let hourTotal = hourValues.reduce(0, +)
        let dayTotal = dayValues.reduce(0, +)
        var score = 0.5
        if hourTotal > 0 {
            let share = Double(hourValues[hour]) / Double(hourTotal)
            let even = 1.0 / 24.0
            score += min(0.25, max(-0.25, (share - even) * 6))
        }
        if dayTotal > 0 {
            let share = Double(dayValues[weekday]) / Double(dayTotal)
            let even = 1.0 / 7.0
            score += min(0.15, max(-0.15, (share - even) * 3))
        }
        return score.clamped01
    }

    public static func score(
        _ candidate: SmartShuffleCandidate,
        request: SmartShuffleRequest,
        timeAffinity: Double
    ) -> Double {
        let song = candidate.song
        var score = 0.35 + 0.5 * timeAffinity
        let artistKey = MusicMemorySnapshot.artistKey(for: song)
        if request.context.contextArtistKeys.contains(artistKey) { score += 0.18 }
        if let genre = song.genre, !genre.isEmpty,
           request.context.contextGenreKeys.contains(MusicMemorySnapshot.key(genre)) {
            score += 0.12
        }
        // A context song sits slightly ahead of an unrelated library song when
        // the user explicitly started that list.
        if candidate.origin == .context { score += 0.08 }
        if candidate.origin == .recommendation { score -= 0.04 }
        if let energy = candidate.signals.audio?.energy {
            switch request.context.source {
            case .station, .radio:
                // Station playback keeps its energy rather than drifting.
                score += abs(energy - 0.5) * 0.1
            default:
                break
            }
        }
        return score.clamped01
    }
}
