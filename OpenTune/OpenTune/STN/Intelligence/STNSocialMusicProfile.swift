import Foundation
import RecommendationKit

struct STNSocialMusicProfile: Codable, Sendable {
    struct STNWeight: Codable, Sendable {
        var sum = 0.0
        var count = 0.0
        var updated = Date.now

        func decayed(_ value: Double, at date: Date) -> Double {
            AffinityMath.decay(value, from: updated, to: date, halfLife: 60 * 86_400)
        }
    }

    var weights: [String: STNWeight] = [:]
    var interactions = 0

    func value(_ key: String, now: Date = .now) -> Double {
        guard let weight = weights[key] else { return 0 }
        let confidence = AffinityMath.confidence(observations: weight.decayed(weight.count, at: now), mass: 2)
        return tanh(weight.decayed(weight.sum, at: now)) * (0.65 + 0.35 * confidence)
    }

    mutating func learn(_ changes: [String: Double], at date: Date) {
        interactions += 1
        for (key, delta) in changes where delta != 0 {
            var item = weights[key] ?? STNWeight()
            item.sum = max(-4, min(4, item.decayed(item.sum, at: date) + delta))
            item.count = item.decayed(item.count, at: date) + 1
            item.updated = date
            weights[key] = item
        }
    }
}

enum STNPreferenceLearning {
    static func daypart(_ date: Date) -> Int { Calendar.current.component(.hour, from: date) / 6 }

    static func trackFeatures(_ track: STNTrack, language: String?, bpm: Double?, time: Int) -> [String: Double] {
        var result = ["song:" + track.id: 0.82, "artist:" + track.artist: 0.43,
                      "rotation:" + track.familiarity: 0.19, "context:\(time):" + track.artist: 0.18]
        if let popular = track.mainstream { result[popular ? "audience:large" : "audience:small"] = 0.32 }
        if let genre = track.song.genre?.lowercased() { result["genre:" + genre] = 0.24 }
        if let album = track.song.albumName { result["album:" + track.artist + ":" + album] = 0.12 }
        if let language { result["language:" + language] = 0.18 }
        if let bpm { result[bpm < 100 ? "tempo:slow" : "tempo:fast"] = 0.18 }
        return result
    }

    static func segmentFeatures(_ clip: STNSongSegment, id: String, time: Int) -> [String: Double] {
        var result = ["clip:\(id):\(clip.id)": 1.1, "section:" + clip.section.rawValue: 0.26]
        if let mood = clip.mood {
            result["mood:" + mood.rawValue] = 0.38
            result["context:\(time):" + mood.rawValue] = 0.22
        }
        for concept in clip.meaning?.concepts ?? [] { result["subject:" + concept] = 0.12 }
        if let subject = clip.subject { result["subject:" + subject] = 0.24 }
        if let intensity = clip.intensity { result[intensity >= 0.65 ? "energy:high" : "energy:low"] = 0.22 }
        if clip.excerpt != nil { result["type:lyrics"] = 0.19 }
        if clip.section == .instrumental { result["type:instrumental"] = 0.19 }
        return result
    }

    static func match(_ features: [String: Double], profile: STNSocialMusicProfile) -> Double {
        features.reduce(0) { $0 + $1.value * profile.value($1.key) }
    }

    static func changes(for pick: STNRecommendation, feedback: STNFeedback) -> [String: Double] {
        let time = daypart(feedback.date)
        let clip = pick.segment
        var changes = feedback.writtenAdjustments
        if [.accepted, .used, .more, .less].contains(feedback.vote) {
            let track = trackFeatures(pick.track, language: pick.language, bpm: pick.bpm, time: time)
            let passage = segmentFeatures(clip, id: pick.id, time: time)
            let strength = feedback.vote == .used ? 1.5 : (feedback.vote == .less ? -0.55 : 0.65)
            for key in track.keys { changes[key] = strength }
            for key in passage.keys { changes[key] = strength }
            if feedback.vote == .accepted || feedback.vote == .used {
                changes["swatch:" + pick.color.hex] = strength
            }
        }
        if feedback.vote == .sameMood, let mood = clip.mood { changes["mood:" + mood.rawValue] = 0.65 }
        for reason in feedback.reasons {
            switch reason {
            case .song: changes["song:" + pick.id] = -2
            case .artist: changes["artist:" + pick.track.artist] = -2
            case .part: changes["clip:\(pick.id):\(clip.id)"] = -2
            case .color: changes["swatch:" + pick.color.hex] = -2
            case .mood:
                if let mood = clip.mood { changes["mood:" + mood.rawValue] = -1.5 }
                else { changes["clip:\(pick.id):\(clip.id)"] = -1 }
            case .lyrics:
                changes["clip:\(pick.id):\(clip.id)"] = -1
                if let subject = clip.subject { changes["subject:" + subject] = -1 }
            case .mainstream:
                changes["audience:large"] = -1
                changes["audience:small"] = 1
                changes["rotation:rotation"] = -1
                changes["rotation:discovery"] = 1
            case .repetitive: changes["variety"] = 1
            case .energetic:
                changes["energy:high"] = -1
                changes["energy:low"] = 1
            case .slow:
                changes["tempo:slow"] = -1
                changes["tempo:fast"] = 1
            case .share: changes["song:" + pick.id] = -1.5
            case .different: changes["explore"] = 1
            case .other: break
            }
        }
        if feedback.vote == .rejected && changes.isEmpty {
            changes["clip:\(pick.id):\(clip.id)"] = -1
        }
        return changes
    }
}
