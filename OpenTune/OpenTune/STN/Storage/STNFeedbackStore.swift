import Foundation
import OpenTuneCore

struct STNHistoryEntry: Codable, Sendable, Identifiable {
    let id: UUID
    let shownAt: Date
    let song: Song
    let segment: STNSongSegment
    var color: STNColor
    var feedback: STNFeedback?
}

/// A single atomic replacement commits a vote, its history entry and the learned
/// weights together. Derived analysis has its own independently disposable schema.
struct STNFeedbackStore: Codable, Sendable {
    var schema = 1
    var profile = STNSocialMusicProfile()
    var history = [STNHistoryEntry]()
    var revision = UUID()

    static func load(from directory: URL) throws -> Self {
        let file = directory.appendingPathComponent("STNProfile.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return Self() }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        guard value.schema == 1 else { throw CocoaError(.fileReadUnknown) }
        return value
    }

    mutating func record(_ pick: STNRecommendation, feedback: STNFeedback?, in directory: URL) throws {
        var next = self
        if let latest = history.first, latest.song.id == pick.id, latest.segment.id == pick.segment.id,
           latest.feedback == nil, Date.now.timeIntervalSince(latest.shownAt) < 3600 {
            if feedback == nil { return }
            next.history[0].color = pick.color
            next.history[0].feedback = feedback
        } else {
            next.history.insert(STNHistoryEntry(id: UUID(), shownAt: .now, song: pick.song, segment: pick.segment,
                                                color: pick.color, feedback: feedback), at: 0)
        }
        if let feedback {
            next.profile.learn(STNPreferenceLearning.changes(for: pick, feedback: feedback), at: feedback.date)
            next.revision = UUID()
        }
        if next.history.count > 500 { next.history.removeLast() }
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var protection = URLResourceValues()
        protection.isExcludedFromBackup = true
        try folder.setResourceValues(protection)
        try JSONEncoder().encode(next).write(to: folder.appendingPathComponent("STNProfile.json"),
                                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        self = next
    }
}
