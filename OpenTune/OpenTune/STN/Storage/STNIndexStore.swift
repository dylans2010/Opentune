import Foundation
import OpenTuneCore

struct STNIndexEntry: Codable, Sendable {
    var track: STNTrack
    var analysis: STNAnalysis?
    var checkedAt: Date?
}

struct STNQueue: Codable, Sendable {
    let revision: UUID
    let generated: Date
    let picks: [STNRecommendation]
}

/// Stable buckets keep small edits and interrupted analysis checkpoints local.
struct STNIndexStore {
    let directory: URL
    private(set) var entries = [String: STNIndexEntry]()
    private var dirty = Set<Int>()
    private let count = 64
    var hasChanges: Bool { !dirty.isEmpty }

    init(directory: URL) {
        self.directory = directory
        for bucket in 0..<count {
            if let records = read([STNIndexEntry].self, "STNIndex1-\(bucket)") {
                for record in records { entries[record.track.id] = record }
            }
        }
    }

    private func bucket(_ id: String) -> Int {
        Int(truncatingIfNeeded: UInt64(CacheStorage.fnv1a(id), radix: 16) ?? 0) & (count - 1)
    }

    mutating func update(_ entry: STNIndexEntry) {
        entries[entry.track.id] = entry
        dirty.insert(bucket(entry.track.id))
    }

    mutating func reconcile(_ tracks: [String: STNTrack]) {
        for id in entries.keys where tracks[id] == nil {
            entries.removeValue(forKey: id)
            dirty.insert(bucket(id))
        }
        for (id, var track) in tracks {
            var entry = entries[id] ?? STNIndexEntry(track: track)
            if entry.track.song == track.song { track.mainstream = entry.track.mainstream }
            if entry.track.song != track.song || entry.track.downloadDate != track.downloadDate
                || entry.analysis?.version != STNSegmentAnalyzer.version {
                entry.analysis = nil
                entry.checkedAt = nil
            }
            entry.track = track
            if entries[id]?.track != track || entry.checkedAt != entries[id]?.checkedAt { update(entry) }
        }
    }

    mutating func checkpoint() throws {
        guard !dirty.isEmpty else { return }
        var buckets: [Int: [STNIndexEntry]] = [:]
        for (id, entry) in entries {
            let slot = bucket(id)
            if dirty.contains(slot) { buckets[slot, default: []].append(entry) }
        }
        for slot in dirty {
            try Task.checkCancellation()
            try write(buckets[slot] ?? [], "STNIndex1-\(slot)")
        }
        dirty.removeAll()
    }

    func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        return try? PropertyListDecoder().decode(type, from: data)
    }

    func write<T: Encodable>(_ value: T, _ name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListEncoder().encode(value).write(to: directory.appendingPathComponent(name),
                                                      options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
