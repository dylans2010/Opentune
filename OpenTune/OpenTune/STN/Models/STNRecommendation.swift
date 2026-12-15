import Foundation
import OpenTuneCore

enum STNSection: String, Codable, Sendable {
    case chorus, hook, verse, bridge, instrumental, transition, passage

    var title: String {
        switch self {
        case .chorus: String(localized: "Chorus")
        case .hook: String(localized: "Hook")
        case .verse: String(localized: "Verse")
        case .bridge: String(localized: "Bridge")
        case .instrumental: String(localized: "Instrumental")
        case .transition: String(localized: "Energy shift")
        case .passage: String(localized: "Audio highlight")
        }
    }
}

enum STNMood: String, Codable, Sendable, CaseIterable {
    case romantic, nostalgic, confident, mysterious, energetic, melancholic, calm

    var title: String {
        switch self {
        case .romantic: String(localized: "Romantic")
        case .nostalgic: String(localized: "Nostalgic")
        case .confident: String(localized: "Confident")
        case .mysterious: String(localized: "Mysterious")
        case .energetic: String(localized: "Energetic")
        case .melancholic: String(localized: "Melancholic")
        case .calm: String(localized: "Calm")
        }
    }
}

struct STNSongSegment: Codable, Sendable, Identifiable {
    let start: Double
    let end: Double
    let section: STNSection
    let mood: STNMood?
    let subject: String?
    let excerpt: String?
    let intensity: Double?
    let waveform: [Float]
    let score: Double
    let confidence: Double
    var meaning: STNSemantics?

    var id: Int { Int((start * 1_000).rounded()) }
    var length: Double { end - start }
    var range: String { "\(Self.time(start)) – \(Self.time(end))" }

    static func time(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }
}

struct STNTrack: Codable, Sendable, Equatable {
    let song: Song
    var favorite: Bool
    var playlists = 0
    var plays = 0
    var completions = 0
    var measured = 0
    var skips = 0
    var lastPlayed: Date?
    var dayparts = [0, 0, 0, 0]
    var downloadDate: Date?
    var inRotation = false
    var mainstream: Bool?
    var memoryAffinity = 0.0
    var added: Date?
    var recentPlays: Int?
    var previousPlays: Int?
    var weekdayPlays: [Int]?
    var seasonalPlays: [Int]?
    var artistPlays: Int?

    var id: String { song.videoId }
    var artist: String { song.artist.lowercased() }
    var familiarity: String { inRotation ? "rotation" : "discovery" }
    var forgotten: Bool {
        guard favorite, let lastPlayed else { return false }
        return Date.now.timeIntervalSince(lastPlayed) > 45 * 86_400
    }
}

struct STNAnalysis: Codable, Sendable {
    var version = STNSegmentAnalyzer.version
    var lyricsHash: String?
    var audioDate: Date?
    var language: String?
    var bpm: Double?
    var artwork: STNColor?
    var segments: [STNSongSegment] = []
}

struct STNRecommendation: Identifiable, Codable, Sendable {
    let track: STNTrack
    let language: String?
    let bpm: Double?
    let artwork: STNColor?
    let segments: [STNSongSegment]
    var segment: STNSongSegment
    var colors: [STNColor]
    var color: STNColor
    let personalMatch: Bool
    let contextualPlays: Int
    var confidence: Double?
    var expression: STNExpressionSession?
    var unavailableOriginalColor: STNColor?

    var id: String { track.id }
    var song: Song { track.song }
    var momentID: String { "\(id):\(segment.id)" }
    var selectionID: String { "\(momentID):\(color.hex)" }

    var explanation: String {
        var facts: [String] = []
        if let expression {
            var matches: [String] = []
            if let mood = segment.mood, expression.moods.contains(mood.rawValue) {
                matches.append(mood.title)
            }
            if let meaning = segment.meaning {
                let themes = meaning.concepts.intersection(expression.topics).sorted().compactMap { STNSemanticEngine.title($0) }
                matches.append(contentsOf: themes)
                if expression.subtlety > 0 && meaning.subtlety > 0.7 {
                    facts.append(String(localized: "The surrounding lines use imagery to suggest the feeling indirectly."))
                }
                if expression.clean && !meaning.explicit { facts.append(String(localized: "No explicit words detected in this passage.")) }
            }
            if let language, language == expression.language, let name = Locale.current.localizedString(forLanguageCode: language) {
                matches.append(name)
            }
            if !matches.isEmpty { facts.insert(matches.joined(separator: " · ") + ".", at: 0) }
        }
        if personalMatch {
            facts.append(String(localized: "This matches your past Note feedback."))
        } else if track.forgotten {
            facts.append(String(localized: "A favorite you haven’t played in over 45 days."))
        } else if contextualPlays > 1 {
            facts.append(String(localized: "You’ve played this \(contextualPlays) times around this time of day."))
        } else if track.completions > 1 {
            facts.append(String(localized: "You’ve listened to the end \(track.completions) times."))
        } else if track.favorite {
            facts.append(String(localized: "From your liked songs."))
        } else if track.playlists > 0 {
            facts.append(String(localized: "In \(track.playlists) of your playlists."))
        } else if track.plays > 1 {
            facts.append(String(localized: "You’ve played this \(track.plays) times."))
        } else if track.downloadDate != nil {
            facts.append(String(localized: "From your downloads."))
        }
        if let excerpt = segment.excerpt {
            facts.append("\(segment.section.title) · “\(excerpt)”")
        } else if let bpm {
            facts.append(String(localized: "\(segment.section.title) · \(Int(bpm.rounded())) BPM"))
        } else if let intensity = segment.intensity {
            facts.append(String(localized: "\(segment.section.title) · \(Int((intensity * 100).rounded()))% energy"))
        }
        return facts.joined(separator: " ")
    }
}
