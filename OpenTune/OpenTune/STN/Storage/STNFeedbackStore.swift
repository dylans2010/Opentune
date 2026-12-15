import Foundation
import OpenTuneCore

struct STNHistoryEntry: Codable, Sendable, Identifiable {
    let id: UUID
    let shownAt: Date
    let song: Song
    let segment: STNSongSegment
    var color: STNColor
    var feedback: STNFeedback?
    var language: String?
    var discovery: Bool?
    var expressionContext: String?
    var request: String?
    var key: String { "\(song.id):\(segment.id)" }
}

/// A single atomic replacement commits a vote, its history entry and the learned
/// weights together. Derived analysis has its own independently disposable schema.
struct STNFeedbackStore: Codable, Sendable {
    var schema = 2
    var memory: STNMemoryEngine?
    var profile = STNSocialMusicProfile()
    var history = [STNHistoryEntry]()
    var revision = UUID()

    static func load(from directory: URL) throws -> Self {
        let file = directory.appendingPathComponent("STNProfile.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return Self() }
        var value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        if value.schema == 1 { value.schema = 2; value.memory = STNMemoryEngine() }
        guard value.schema == 2 else { throw CocoaError(.fileReadUnknown) }
        return value
    }

    mutating func record(_ pick: STNRecommendation, feedback: STNFeedback?, in directory: URL) throws {
        if let feedback, let recent = history.first, recent.key == pick.momentID,
           recent.color == pick.color, recent.expressionContext == pick.expression?.context, let prior = recent.feedback, prior.vote == feedback.vote,
           prior.reasons == feedback.reasons, prior.text == feedback.text,
           abs(feedback.date.timeIntervalSince(prior.date)) < 5 { return }
        if let event = feedback?.eventID, history.contains(where: { $0.feedback?.eventID == event }) { return }
        if feedback?.vote == .saved && social.saved[pick.momentID] != nil { return }
        var next = self
        if let latest = history.first, latest.song.id == pick.id, latest.segment.id == pick.segment.id,
           latest.feedback == nil, STNColorEngine.supported.contains(latest.color),
           Date.now.timeIntervalSince(latest.shownAt) < 3600 {
            if feedback == nil && latest.color == pick.color && latest.expressionContext == pick.expression?.context { return }
            next.history[0].color = pick.color
            next.history[0].feedback = feedback
        } else {
            next.history.insert(STNHistoryEntry(id: UUID(), shownAt: .now, song: pick.song, segment: pick.segment,
                                                color: pick.color, feedback: feedback), at: 0)
        }
        next.history[0].expressionContext = pick.expression?.context
        next.history[0].discovery = pick.track.artistPlays == 0
        next.history[0].language = pick.language
        if let feedback {
            var state = social
            let entry = next.history[0]
            state.undo = STNUndo(profile: profile, previous: history.first?.id == entry.id ? history.first : nil,
                                 id: entry.id, saved: state.saved[entry.key],
                                 implicit: [.saved, .more].contains(feedback.vote) ? state.implicit : nil)
            var changes = STNPreferenceLearning.changes(for: pick, feedback: feedback)
            if let intent = pick.expression {
                next.history[0].request = intent.request
                changes = Dictionary(uniqueKeysWithValues: changes.map { ("expression:" + intent.context + ":" + $0.key, $0.value) })
            }
            if feedback.vote == .saved {
                state.saved[entry.key] = next.history[0]
                state.implicit.observe(.saved, pick: pick)
            }
            if feedback.vote == .more { state.implicit.observe(.similar, pick: pick) }
            next.memory = state
            if !changes.isEmpty { next.profile.learn(changes, at: feedback.date) }
            next.revision = UUID()
        }
        if next.history.count > 500 { next.history.removeLast() }
        try next.persist(in: directory)
        self = next
    }

    func persist(in directory: URL) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var protection = URLResourceValues()
        protection.isExcludedFromBackup = true
        try folder.setResourceValues(protection)
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent("STNProfile.json"),
                                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
