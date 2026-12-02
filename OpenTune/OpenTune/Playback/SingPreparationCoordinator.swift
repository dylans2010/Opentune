import Foundation
import OpenTuneCore

/// Prepares Sing in the background so a downloaded song can be separated
/// before the user opens Sing. Work is intentionally serial (concurrency 1)
/// to keep Core ML memory bounded; promising candidates are ordered as the
/// current song, the up-next queue, then favourites, library regulars and
/// recent downloads. Playback is never interrupted, and the persistent
/// `SingStemCache` makes a completed pass available immediately after a
/// relaunch.
@MainActor
final class SingPreparationCoordinator {
    static let shared = SingPreparationCoordinator()
    static let autoPrepareKey = "sing.autoPrepare"
    static let prepareUpcomingKey = "sing.prepareUpcoming"
    static let offlinePreparationKey = "sing.prepareOffline"

    /// A short, bounded look-ahead keeps preparation useful without turning
    /// a large library into a permanent background job.
    private static let maxCandidates = 24

    private var task: Task<Void, Never>?
    private var scheduledKey = ""

    static var autoPrepareEnabled: Bool {
        UserDefaults.standard.object(forKey: autoPrepareKey) as? Bool ?? true
    }

    static var prepareUpcomingEnabled: Bool {
        UserDefaults.standard.object(forKey: prepareUpcomingKey) as? Bool ?? true
    }

    static var offlinePreparationEnabled: Bool {
        UserDefaults.standard.object(forKey: offlinePreparationKey) as? Bool ?? true
    }

    /// Schedules preparation for the current track and a bounded, prioritised
    /// set of likely next songs. Safe to call on every track change; repeats
    /// are ignored and a changed priority set cancels the previous pass.
    func schedule(current: Song?, upcoming: [Song], library: Library) {
        guard Self.autoPrepareEnabled else {
            cancel()
            return
        }
        guard let model = SingModelManager.shared.preferredReadyModel(), model.downloadable else {
            cancel()
            return
        }

        let ordered = Self.candidates(
            current: current,
            upcoming: Self.prepareUpcomingEnabled ? upcoming : [],
            library: library,
            includeLibrary: Self.offlinePreparationEnabled
        )
        let key = model.id.rawValue + "|" + ordered.map { $0.song.videoId }.joined(separator: ",")
        guard key != scheduledKey else { return }
        scheduledKey = key
        task?.cancel()

        guard !ordered.isEmpty else {
            task = nil
            return
        }

        task = Task(priority: .utility) { [weak self] in
            await VocalSeparationEngine.shared.prepareModelIfReady()
            for (index, candidate) in ordered.enumerated() {
                if Task.isCancelled { return }
                if await SingStemCache.shared.stems(
                    for: candidate.song.videoId,
                    sourceURL: candidate.url,
                    modelID: model.id
                ) != nil {
                    continue
                }
                // The current song is the one the listener is most likely to
                // open Sing for, so it may proceed even under mild pressure.
                // Everything else yields to playback and thermal limits.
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
        scheduledKey = ""
    }

    private static func candidates(
        current: Song?,
        upcoming: [Song],
        library: Library,
        includeLibrary: Bool
    ) -> [(song: Song, url: URL)] {
        var ordered: [Song] = []
        var seen = Set<String>()

        func add(_ song: Song) {
            guard ordered.count < maxCandidates, seen.insert(song.videoId).inserted else { return }
            ordered.append(song)
        }

        if let current { add(current) }
        for song in upcoming { add(song) }

        if includeLibrary {
            let favourites = library.liked.sorted {
                library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId)
            }
            for song in favourites.prefix(8) { add(song) }

            for downloaded in library.downloads.prefix(8) { add(downloaded.song) }

            let regulars = library.allLibrarySongs
                .filter { library.playCount(for: $0.videoId) > 0 }
                .sorted { library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId) }
            for song in regulars.prefix(8) { add(song) }
        }

        return ordered.compactMap { song in
            guard !song.isLocalTrack,
                  let offline = library.offline(song.videoId),
                  FileManager.default.fileExists(atPath: offline.url.path) else {
                return nil
            }
            return (song, offline.url)
        }
    }
}
