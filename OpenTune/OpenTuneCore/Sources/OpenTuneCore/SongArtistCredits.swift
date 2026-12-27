import Foundation
import os

public struct SongArtistCredit: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var browseId: String?

    public var id: String { browseId ?? "name:" + name.lowercased() }

    public init(name: String, browseId: String? = nil) {
        self.name = name
        self.browseId = browseId
    }
}

public extension Notification.Name {
    static let songArtistCreditsDidChange = Notification.Name("OpenTuneSongArtistCreditsDidChange")
}

public final class SongArtistCredits: Sendable {
    public static let shared = SongArtistCredits()

    private struct State {
        var loaded = false
        var credits: [String: [SongArtistCredit]] = [:]
        var dirty = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let fileURL: URL
    private static let entryLimit = 20_000

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? OpenTuneCacheLocations.disposableRoot.appendingPathComponent("artist-credits.json")
    }

    private func withLoaded<T: Sendable>(_ body: @Sendable (inout State) -> T) -> T {
        state.withLock { state in
            if !state.loaded {
                state.loaded = true
                if let data = try? Data(contentsOf: fileURL),
                   let decoded = try? JSONDecoder().decode([String: [SongArtistCredit]].self, from: data) {
                    state.credits = decoded
                }
            }
            return body(&state)
        }
    }

    public func credits(for videoId: String) -> [SongArtistCredit] {
        withLoaded { $0.credits[videoId] ?? [] }
    }

    public func isResolved(_ videoId: String) -> Bool {
        withLoaded { $0.credits[videoId] != nil }
    }

    public func line(for videoId: String) -> String? {
        let credits = credits(for: videoId)
        guard credits.count > 1 else { return nil }
        return Self.joined(credits.map(\.name))
    }

    public static func joined(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " & " + names[names.count - 1]
        }
    }

    @discardableResult
    public func store(_ credits: [SongArtistCredit], for videoId: String) -> Bool {
        withLoaded { state in
            guard state.credits[videoId] != credits else { return false }
            if state.credits.count >= Self.entryLimit { state.credits.removeAll(keepingCapacity: true) }
            state.credits[videoId] = credits
            state.dirty = true
            return true
        }
    }

    public func persistIfNeeded() {
        let snapshot: [String: [SongArtistCredit]]? = withLoaded { state in
            guard state.dirty else { return nil }
            state.dirty = false
            return state.credits
        }
        guard let snapshot, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

public actor SongArtistCreditsResolver {
    public static let shared = SongArtistCreditsResolver()

    private let store: SongArtistCredits
    private var queue: [String] = []
    private var queued = Set<String>()
    private var prioritizedIDs = Set<String>()
    private var running = 0
    private var failures: [String: Int] = [:]
    private var notifyTask: Task<Void, Never>?
    private var pendingChangedIDs = Set<String>()
    private static let concurrency = 2
    private static let queueLimit = 400

    public init(store: SongArtistCredits = .shared) {
        self.store = store
    }

    public static func isResolvable(_ song: Song) -> Bool {
        !song.isLocalTrack && song.videoId.count == 11
    }

    public func enqueue(_ songs: [Song], prioritized: Bool = false) {
        for song in songs where Self.isResolvable(song) && !store.isResolved(song.videoId) && (failures[song.videoId] ?? 0) < 2 {
            if prioritized { prioritizedIDs.insert(song.videoId) }
            if queued.insert(song.videoId).inserted {
                if prioritized { queue.insert(song.videoId, at: 0) } else { queue.append(song.videoId) }
            } else if prioritized, let position = queue.firstIndex(of: song.videoId) {
                queue.remove(at: position)
                queue.insert(song.videoId, at: 0)
            }
        }
        if queue.count > Self.queueLimit {
            for dropped in queue[Self.queueLimit...] { queued.remove(dropped) }
            queue.removeSubrange(Self.queueLimit...)
        }
        pump()
    }

    private func pump() {
        while running < Self.concurrency, !queue.isEmpty {
            let videoId = queue.removeFirst()
            running += 1
            Task { await self.resolve(videoId) }
        }
    }

    private func resolve(_ videoId: String) async {
        defer {
            running -= 1
            queued.remove(videoId)
            pump()
        }
        let wasPrioritized = prioritizedIDs.remove(videoId) != nil
        let network = await NetworkMonitor.shared.status
        guard network.isConnected else {
            failures[videoId, default: 0] += 1
            return
        }
        guard wasPrioritized || (network.isWiFi && !network.isConstrained) else { return }
        do {
            let json = try await Innertube.shared.next(videoId)
            let credits = InnertubeParser.parseWatchArtistCredits(json, videoId: videoId)
            if store.store(credits, for: videoId) {
                pendingChangedIDs.insert(videoId)
                scheduleNotification()
            }
        } catch {
            failures[videoId, default: 0] += 1
        }
    }

    private func scheduleNotification() {
        guard notifyTask == nil else { return }
        notifyTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            self.finishNotification()
        }
    }

    private func finishNotification() {
        notifyTask = nil
        store.persistIfNeeded()
        let changed = Array(pendingChangedIDs)
        pendingChangedIDs.removeAll()
        Task { @MainActor in
            NotificationCenter.default.post(
                name: .songArtistCreditsDidChange,
                object: nil,
                userInfo: changed.isEmpty ? nil : ["videoIds": changed]
            )
        }
    }
}
