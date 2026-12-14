import Foundation

public enum SmartShuffleContextAnalysis {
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

    public static func lateNightAffinity(_ candidate: SmartShuffleCandidate, at now: Date, calendar: Calendar = .current) -> Double {
        let share = candidate.signals.lateNightShare
        guard share > 0 else { return 0 }
        let hour = calendar.component(.hour, from: now)
        if hour >= SmartShuffleConfiguration.lateNightStartHour || hour < SmartShuffleConfiguration.lateNightEndHour {
            return 0.18 * share
        }
        if hour >= 8 && hour < 18 && share > 0.6 {
            return -0.12 * share
        }
        return 0
    }

    public static func sessionContinuity(_ candidate: SmartShuffleCandidate, request: SmartShuffleRequest) -> Double {
        guard request.preferences.sessionAdaptation > 0, request.session.completedCount > 0 else { return 0 }
        let adaptation = request.preferences.sessionAdaptation
        var value = 0.0
        let artist = MusicMemorySnapshot.artistKey(for: candidate.song)
        if request.session.recentCompletedArtistKeys.contains(artist) { value += 0.10 }
        if let genre = candidate.song.genre, !genre.isEmpty,
           request.session.recentCompletedGenreKeys.contains(MusicMemorySnapshot.key(genre)) {
            value += 0.05
        }
        return value * adaptation
    }

    public static func titleTokens(_ text: String) -> Set<String> {
        let ignored: Set<String> = [
            "the", "and", "for", "with", "from", "official", "video", "audio", "lyrics", "lyric",
            "music", "song", "songs", "version", "edit", "remastered", "feat", "ft"
        ]
        return Set(
            IntelligenceText.normalized(text)
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count >= 3 && !ignored.contains($0) }
        )
    }

    public static func albumKey(_ album: String?) -> String? {
        guard let album else { return nil }
        let key = MusicMemorySnapshot.key(album)
        return key.isEmpty ? nil : key
    }

    private static func tokenOverlap(_ lhs: Set<String>?, _ rhs: Set<String>) -> Double? {
        guard let lhs, !lhs.isEmpty, !rhs.isEmpty else { return nil }
        let intersection = lhs.intersection(rhs).count
        guard intersection > 0 else { return 0 }
        let union = lhs.union(rhs).count
        return Double(intersection) / Double(max(1, union))
    }

    private static func audioFit(_ candidateAudio: SmartShuffleAudio?, seedAudio: SmartShuffleAudio?) -> Double? {
        guard let candidateAudio, let seedAudio else { return nil }
        var score = 0.0
        var weight = 0.0
        if let energy = candidateAudio.energy, let seedEnergy = seedAudio.energy {
            score += 0.65 * (1 - min(1, abs(energy - seedEnergy) / 0.55))
            weight += 0.65
        }
        if let bpm = candidateAudio.bpm, bpm > 0, let seedBPM = seedAudio.bpm, seedBPM > 0 {
            let ratio = min(bpm, seedBPM) / max(bpm, seedBPM)
            score += 0.35 * ratio
            weight += 0.35
        }
        guard weight > 0 else { return nil }
        return (score / weight).clamped01
    }

    /// Similarity to the exact seed plus cohesion with the surrounding playback
    /// context. Unlike raw artist/genre matching, nil metadata is treated as
    /// unknown instead of evidence of a mismatch.
    public static func seedFit(_ candidate: SmartShuffleCandidate, context: SmartShuffleContext) -> Double? {
        let song = candidate.song
        var directScore = 0.0
        var directWeight = 0.0
        let artistKey = MusicMemorySnapshot.artistKey(for: song)
        if let seedArtist = context.seedArtistKey, !seedArtist.isEmpty {
            directScore += 0.24 * (artistKey == seedArtist ? 1 : 0)
            directWeight += 0.24
        }
        if let seedGenre = context.seedGenreKey, !seedGenre.isEmpty {
            let value: Double
            if let genre = song.genre, !genre.isEmpty {
                value = MusicMemorySnapshot.key(genre) == seedGenre ? 1 : 0
            } else {
                value = 0.35
            }
            directScore += 0.24 * value
            directWeight += 0.24
        }
        if let seedAlbum = context.seedAlbumKey, !seedAlbum.isEmpty {
            let value: Double
            if let album = albumKey(song.albumName) {
                value = album == seedAlbum ? 1 : 0
            } else {
                value = 0.25
            }
            directScore += 0.14 * value
            directWeight += 0.14
        }
        let candidateTokens = titleTokens([song.title, song.albumName ?? ""].joined(separator: " "))
        if let overlap = tokenOverlap(context.seedTitleTokens, candidateTokens) {
            directScore += 0.14 * min(1, overlap * 3)
            directWeight += 0.14
        }
        if let audio = audioFit(candidate.signals.audio, seedAudio: context.seedAudio) {
            directScore += 0.24 * audio
            directWeight += 0.24
        }

        var aggregateScore = 0.0
        var aggregateWeight = 0.0
        if !context.contextArtistKeys.isEmpty {
            aggregateScore += 0.3 * (context.contextArtistKeys.contains(artistKey) ? 1 : 0)
            aggregateWeight += 0.3
        }
        if !context.contextGenreKeys.isEmpty {
            let value: Double
            if let genre = song.genre, !genre.isEmpty {
                value = context.contextGenreKeys.contains(MusicMemorySnapshot.key(genre)) ? 1 : 0
            } else {
                value = 0.3
            }
            aggregateScore += 0.3 * value
            aggregateWeight += 0.3
        }
        if let contextAlbums = context.contextAlbumKeys, !contextAlbums.isEmpty {
            let value: Double
            if let album = albumKey(song.albumName) {
                value = contextAlbums.contains(album) ? 1 : 0
            } else {
                value = 0.25
            }
            aggregateScore += 0.18 * value
            aggregateWeight += 0.18
        }
        if let overlap = tokenOverlap(context.contextTitleTokens, candidateTokens) {
            aggregateScore += 0.22 * min(1, overlap * 2.5)
            aggregateWeight += 0.22
        }

        let direct = directWeight > 0 ? directScore / directWeight : nil
        let aggregate = aggregateWeight > 0 ? aggregateScore / aggregateWeight : nil
        switch (direct, aggregate) {
        case let (direct?, aggregate?): return (direct * 0.68 + aggregate * 0.32).clamped01
        case let (direct?, nil): return direct.clamped01
        case let (nil, aggregate?): return aggregate.clamped01
        case (nil, nil): return nil
        }
    }

    private static func seedFitWeight(for source: SmartShufflePlaybackSource) -> Double {
        switch source {
        case .playlist, .search, .radio, .station, .mix: return 0.58
        case .album: return 0.64
        case .artist: return 0.6
        case .library, .favorites, .downloads, .recentlyPlayed: return 0.38
        case .other: return 0.45
        }
    }

    public static func score(
        _ candidate: SmartShuffleCandidate,
        request: SmartShuffleRequest,
        timeAffinity: Double
    ) -> Double {
        let song = candidate.song
        var score = 0.12 + 0.18 * timeAffinity
        let fit = seedFit(candidate, context: request.context)
        if let fit {
            score += seedFitWeight(for: request.context.source) * fit
        } else {
            let artistKey = MusicMemorySnapshot.artistKey(for: song)
            if request.context.contextArtistKeys.contains(artistKey) { score += 0.16 }
            if let genre = song.genre, !genre.isEmpty,
               request.context.contextGenreKeys.contains(MusicMemorySnapshot.key(genre)) {
                score += 0.1
            }
        }
        score += lateNightAffinity(candidate, at: request.now)
        score += sessionContinuity(candidate, request: request)
        if candidate.origin == .context { score += 0.08 }
        if candidate.origin == .recommendation {
            if let fit {
                score += (fit - 0.5) * 0.22
            } else {
                score -= 0.04
            }
        }
        if let energy = candidate.signals.audio?.energy {
            switch request.context.source {
            case .station, .radio:
                score += abs(energy - 0.5) * 0.1
            default:
                break
            }
        }
        return score.clamped01
    }
}
