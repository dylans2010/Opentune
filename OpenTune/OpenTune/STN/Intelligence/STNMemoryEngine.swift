import Foundation

struct STNCollection: Codable, Sendable, Identifiable {
    var id = UUID()
    var name: String
    var members = Set<String>()
}

enum STNInteraction: String, Codable, Sendable {
    case preview, completed, skipped, revisited, segment, color, song, saved, similar, request
}

struct STNImplicitEvent: Codable, Sendable {
    let moment: String
    let action: STNInteraction
    let date: Date
}

struct STNImplicitLearningEngine: Codable, Sendable {
    var recent = [STNImplicitEvent]()
    var profile = STNSocialMusicProfile()

    mutating func observe(_ action: STNInteraction, pick: STNRecommendation, now: Date = .now) {
        var key = action == .color ? pick.selectionID : pick.momentID
        if let context = pick.expression?.context {
            key = action == .request ? context : context + ":" + key
        }
        let repeats = recent.prefix(100).filter {
            $0.moment == key && $0.action == action && now.timeIntervalSince($0.date) < 86400
        }
        guard repeats.count < 3, repeats.first.map({ now.timeIntervalSince($0.date) > 3 }) ?? true else { return }
        recent.insert(STNImplicitEvent(moment: key, action: action, date: now), at: 0)
        recent = Array(recent.prefix(250))
        let clip = "clip:" + pick.momentID
        let deltas: [String: Double]
        switch action {
        case .preview:
            guard !repeats.isEmpty else { return }
            deltas = [clip: 0.12]
        case .completed: deltas = [clip: 0.15, "section:" + pick.segment.section.rawValue: 0.05]
        case .skipped:
            guard !repeats.isEmpty else { return }
            deltas = [clip: -0.06]
        case .revisited: deltas = [clip: 0.09]
        case .segment: deltas = [clip: 0.09, "section:" + pick.segment.section.rawValue: 0.04]
        case .color: deltas = ["swatch:" + pick.color.hex: 0.16]
        case .song:
            var changes = ["artist:" + pick.track.artist: 0.07, "song:" + pick.id: 0.09]
            if let language = pick.language { changes["language:" + language] = 0.04 }
            deltas = changes
        case .similar:
            deltas = ["artist:" + pick.track.artist: 0.09, "section:" + pick.segment.section.rawValue: 0.05]
        case .request:
            guard let expression = pick.expression, !repeats.isEmpty else { return }
            var changes = [String: Double]()
            for mood in expression.moods { changes["mood:" + mood] = 0.05 }
            for topic in expression.topics { changes["subject:" + topic] = 0.04 }
            deltas = changes
        case .saved: deltas = [clip: 0.25, "song:" + pick.id: 0.15]
        }
        if let session = pick.expression {
            let contextual = Dictionary(uniqueKeysWithValues: deltas.map { ("expression:" + session.context + ":" + $0.key, $0.value) })
            profile.learn(contextual, at: now)
        } else {
            profile.learn(deltas, at: now)
        }
    }
}

struct STNUndo: Codable, Sendable {
    let profile: STNSocialMusicProfile
    let previous: STNHistoryEntry?
    let id: UUID
    let saved: STNHistoryEntry?
    let implicit: STNImplicitLearningEngine?
}

struct STNMemoryEngine: Codable, Sendable {
    var saved = [String: STNHistoryEntry]()
    var collections = [STNCollection]()
    var implicit = STNImplicitLearningEngine()
    var undo: STNUndo?
    var resetAt: Date?

    func suggested(for entry: STNHistoryEntry) -> [STNCollection] {
        collections.filter { !$0.members.contains(entry.key) }.compactMap { collection -> (STNCollection, Int)? in
            let score = collection.members.compactMap { saved[$0] }.reduce(0) { count, item in
                var value = count
                if item.song.artist == entry.song.artist { value += 2 }
                if let mood = item.segment.mood, mood == entry.segment.mood { value += 1 }
                if let genre = item.song.genre, genre == entry.song.genre { value += 1 }
                return value
            }
            return score > 0 ? (collection, score) : nil
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

enum STNMutation: Sendable {
    case observe(STNInteraction, STNRecommendation)
    case undo, reset, clear
    case create(String), rename(UUID, String), delete(UUID), toggle(UUID, String), unsave(String)
}

extension STNFeedbackStore {
    var social: STNMemoryEngine { memory ?? STNMemoryEngine() }

    func combined(for intent: STNExpressionSession?) -> STNSocialMusicProfile {
        var result = profile
        let prefix = intent.map { "expression:" + $0.context + ":" }
        let now = Date.now
        for (key, item) in social.implicit.profile.weights {
            var weight = result.weights[key] ?? .init()
            weight.sum = weight.decayed(weight.sum, at: now) + max(-0.35, min(0.35, item.decayed(item.sum, at: now)))
            weight.count = weight.decayed(weight.count, at: now) + 0.25 * item.decayed(item.count, at: now)
            weight.updated = now
            result.weights[key] = weight
        }
        if let prefix {
            for (key, item) in result.weights where key.hasPrefix(prefix) {
                result.weights[String(key.dropFirst(prefix.count))] = item
            }
        }
        return result
    }

    mutating func apply(_ mutation: STNMutation, in directory: URL) throws {
        var next = self
        var state = social
        switch mutation {
        case let .observe(action, pick):
            let previous = state.implicit.recent.first?.date
            state.implicit.observe(action, pick: pick)
            if previous == state.implicit.recent.first?.date { return }
        case .undo:
            guard let undo = state.undo, let index = next.history.firstIndex(where: { $0.id == undo.id }) else { return }
            let entry = next.history[index]
            if let prior = undo.previous { next.history[index] = prior }
            else { next.history.remove(at: index) }
            next.profile = undo.profile
            if let implicit = undo.implicit {
                state.implicit = implicit
            }
            if entry.feedback?.vote == .saved {
                state.saved[entry.key] = undo.saved
                if undo.saved == nil {
                    for i in state.collections.indices { state.collections[i].members.remove(entry.key) }
                }
            }
            state.undo = nil
        case .reset:
            next.profile = STNSocialMusicProfile()
            state.implicit = STNImplicitLearningEngine()
            state.resetAt = .now
            state.undo = nil
        case .clear:
            next.history = []
            state.implicit.recent = []
            state.undo = nil
        case let .create(name):
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            state.collections.append(STNCollection(name: name))
        case let .rename(id, name):
            guard let i = state.collections.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
            state.collections[i].name = name
        case let .delete(id): state.collections.removeAll { $0.id == id }
        case let .toggle(id, key):
            guard let i = state.collections.firstIndex(where: { $0.id == id }), state.saved[key] != nil else { return }
            if !state.collections[i].members.insert(key).inserted { state.collections[i].members.remove(key) }
        case let .unsave(key):
            state.saved.removeValue(forKey: key)
            for i in state.collections.indices { state.collections[i].members.remove(key) }
            state.undo = nil
        }
        next.memory = state
        switch mutation {
        case .reset, .undo, .clear: next.revision = UUID()
        default: break
        }
        try next.persist(in: directory)
        self = next
    }
}
