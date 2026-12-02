import Foundation
import OpenTuneCore

/// Prepares Sing in the background so a downloaded song can be separated
/// before the user opens the Sing pane. Work is serialised, prioritises the
/// song that is actually playing, then the next queue items, and yields to
/// playback / low-power / thermal pressure through BackgroundWorkCoordinator.
///
/// Nothing here downloads a separation model: preparation only starts when a
/// model is already installed. When no stems are cached, playback is never
/// interrupted; the user sees normal separation progress if they open Sing
/// before the background pass finishes.
@MainActor
final class SingPreparationCoordinator {
    static let shared = SingPreparationCoordinator()
    static let autoPrepareKey = "sing.autoPrepare"

    private var task: Task<Void, Never>?
    private var scheduledVideoIds: [String] = []

    static var autoPrepareEnabled: Bool {
        UserDefaults.standard.object(forKey: autoPrepareKey) as? Bool ?? true
    }

    /// Schedules preparation for the current track and (bounded) upcoming
    /// tracks. Safe to call on every track change; repeats are ignored.
    func schedule(current: Song?, upcoming: [Song], library: Library) {
        guard Self.autoPrepareEnabled else {
            cancel()
            return
        }
        guard SingModelManager.shared.preferredReadyModel()?.downloadable == true else { return }

        var candidates: [(song: Song, url: URL)] = []
        var seen = Set<String>()
        for song in ([current].compactMap { $0 } + upcoming.prefix(2)) {
            guard seen.insert(song.videoId).inserted, !song.isLocalTrack else { continue }
            guard let offline = library.offline(song.videoId) else { continue }
            guard FileManager.default.fileExists(atPath: offline.url.path) else { continue }
            candidates.append((song, offline.url))
        }
        let ids = candidates.map { $0.song.videoId }
        guard !ids.isEmpty else {
            cancel()
            return
        }
        guard ids != scheduledVideoIds else { return }
        scheduledVideoIds = ids
        task?.cancel()
        task = Task(priority: .utility) { [weak self] in
            await VocalSeparationEngine.shared.prepareModelIfReady()
            for (index, candidate) in candidates.enumerated() {
                if Task.isCancelled { return }
                let alreadyPrepared = await SingStemCache.shared.stems(
                    for: candidate.song.videoId,
                    sourceURL: candidate.url
                ) != nil
                if alreadyPrepared { continue }
                if candidate.song.videoId != current?.videoId,
                   !(await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI()) {
                    break
                }
                await VocalSeparationEngine.shared.prepareTrackInBackground(
                    sourceURL: candidate.url,
                    videoId: candidate.song.videoId,
                    priority: index == 0 ? .upcomingPlayback : .backgroundRefresh
                )
                if Task.isCancelled { return }
            }
            await MainActor.run { self?.task = nil }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        scheduledVideoIds = []
    }
}
