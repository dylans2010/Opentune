import Foundation
import OpenTuneCore

/// Downloads the audio of songs added through "Add to Queue" into the
/// temporary stream cache and pins it, so the queued song can play straight
/// away even when the connection drops.
@MainActor
final class QueueAudioCache: ObservableObject {
    static let shared = QueueAudioCache()

    enum State: Equatable {
        case idle
        case caching
        case cached
        case failed
    }

    @Published private(set) var states: [String: State] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    private init() {}

    func state(for song: Song) -> State {
        if let known = states[song.videoId] { return known }
        if song.isLocalTrack || StreamAudioCache.shared.isComplete(song.videoId) { return .cached }
        return .idle
    }

    /// Starts caching the song's audio in the background. Repeated calls for
    /// the same song reuse the running download.
    func cache(_ song: Song) {
        let id = song.videoId
        guard !id.isEmpty, !song.isLocalTrack else {
            states[id] = .cached
            return
        }
        if StreamAudioCache.shared.isComplete(id) {
            StreamAudioCache.shared.pin(id)
            states[id] = .cached
            return
        }
        guard tasks[id] == nil else { return }
        StreamAudioCache.shared.pin(id)
        states[id] = .caching
        tasks[id] = Task { [weak self] in
            let ok = await Self.download(song)
            guard let self else { return }
            self.tasks[id] = nil
            self.states[id] = ok ? .cached : .failed
            if !ok { StreamAudioCache.shared.unpin(id) }
        }
    }

    func cancel(_ videoId: String) {
        tasks[videoId]?.cancel()
        tasks[videoId] = nil
        if states[videoId] == .caching { states[videoId] = .idle }
    }

    private nonisolated static func download(_ song: Song) async -> Bool {
        let id = song.videoId
        if StreamAudioCache.shared.isComplete(id) { return true }
        var picked: Innertube.Stream?
        if let direct = try? await Innertube.shared.stream(id, preferDirectFile: true), !direct.isHLS {
            picked = direct
        } else if let fallback = try? await Innertube.shared.stream(id), !fallback.isHLS {
            picked = fallback
        }
        guard let stream = picked else { return false }
        await StreamAudioCache.shared.prefetch(
            videoId: id,
            url: stream.url,
            headers: stream.headers,
            contentLength: stream.contentLength
        )
        return StreamAudioCache.shared.isComplete(id)
    }
}
