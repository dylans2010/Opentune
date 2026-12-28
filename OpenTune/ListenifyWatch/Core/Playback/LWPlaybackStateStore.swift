import Foundation

/// Keeps the last playback and queue state on disk so a relaunch shows what was
/// playing instead of an empty screen. It never claims playback continued.
struct LWPlaybackStateStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func save(snapshot: LCWPlaybackSnapshot?, queue: LCWQueueSnapshot?) {
        if let snapshot, let data = try? LCWCodec.encode(snapshot) {
            defaults.set(data, forKey: Keys.snapshot)
        }
        if let queue, let data = try? LCWCodec.encode(queue) {
            defaults.set(data, forKey: Keys.queue)
        }
    }

    func loadSnapshot() -> LCWPlaybackSnapshot? {
        guard let data = defaults.data(forKey: Keys.snapshot) else { return nil }
        return try? LCWCodec.decode(LCWPlaybackSnapshot.self, from: data)
    }

    func loadQueue() -> LCWQueueSnapshot? {
        guard let data = defaults.data(forKey: Keys.queue) else { return nil }
        return try? LCWCodec.decode(LCWQueueSnapshot.self, from: data)
    }

    func clear() {
        defaults.removeObject(forKey: Keys.snapshot)
        defaults.removeObject(forKey: Keys.queue)
    }

    /// The restored snapshot is never playing: the iPhone is the owner, and a
    /// cold start cannot know what it is doing.
    func restoreAsPaused(_ snapshot: LCWPlaybackSnapshot) -> LCWPlaybackSnapshot {
        var restored = snapshot
        restored.isPlaying = false
        restored.position = 0
        restored.timestamp = Date()
        return restored
    }

    private enum Keys {
        static let snapshot = "lcw.playback.lastSnapshot"
        static let queue = "lcw.playback.lastQueue"
    }
}
