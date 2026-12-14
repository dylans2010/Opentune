import Foundation
import OpenTuneCore
import UIKit

@MainActor
final class SingPreparationCoordinator {
    static let shared = SingPreparationCoordinator()
    static let autoPrepareKey = "sing.autoPrepare"
    static let prepareUpcomingKey = "sing.prepareUpcoming"
    static let offlinePreparationKey = "sing.prepareOffline"

    private static let maxCandidates = 24
    private static let ephemeralStreamCandidates = 3

    private var task: Task<Void, Never>?
    private var scheduledKey = ""

    static var autoPrepareEnabled: Bool {
        UserDefaults.standard.object(forKey: autoPrepareKey) as? Bool ?? true
    }

    static var prepareUpcomingEnabled: Bool {
        UserDefaults.standard.object(forKey: prepareUpcomingKey) as? Bool ?? true
    }

    static var offlinePreparationEnabled: Bool {
        UserDefaults.standard.object(forKey: offlinePreparationKey) as? Bool ?? false
    }

    private struct Candidate {
        let song: Song
        let offlineURL: URL?
    }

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
                guard await MainActor.run(body: { UIApplication.shared.applicationState == .active }) else { break }
                if candidate.song.videoId != current?.videoId,
                   !(await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI()) {
                    break
                }

                var ephemeralURL: URL?
                var sourceURL = candidate.offlineURL
                let usesEphemeralSource = sourceURL == nil
                if sourceURL == nil {
                    if await SingStemCache.shared.cachedStems(for: candidate.song.videoId, modelID: model.id) != nil {
                        continue
                    }
                    sourceURL = await Self.ephemeralSourceURL(for: candidate.song)
                    ephemeralURL = sourceURL
                }
                guard let sourceURL else { continue }
                defer {
                    if let ephemeralURL { try? FileManager.default.removeItem(at: ephemeralURL) }
                }

                if await SingStemCache.shared.stems(
                    for: candidate.song.videoId,
                    sourceURL: sourceURL,
                    modelID: model.id
                ) != nil {
                    continue
                }
                let started = ContinuousClock.now
                await VocalSeparationEngine.shared.prepareTrackInBackground(
                    sourceURL: sourceURL,
                    videoId: candidate.song.videoId,
                    priority: index == 0 ? .upcomingPlayback : .backgroundRefresh,
                    sourceIsEphemeral: usesEphemeralSource
                )
                if Task.isCancelled { return }
                try? await Task.sleep(for: max(.seconds(3), (ContinuousClock.now - started) * 1.5))
            }
            await MainActor.run { self?.task = nil }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        scheduledKey = ""
    }

    /// Downloads the playback stream into a temporary file used only while the
    /// model runs. It never becomes a user download and is removed immediately
    /// after separation; only the small compressed stem cache remains.
    static func ephemeralSourceURL(for song: Song) async -> URL? {
        guard !song.isLocalTrack, !song.isVideo, !song.videoId.isEmpty else { return nil }
        do {
            let stream = try await Innertube.shared.stream(song.videoId, preferDirectFile: true)
            guard !stream.isHLS, stream.mimeType?.hasPrefix("audio/mp4") == true else { return nil }
            if let length = stream.contentLength, length > 96 * 1024 * 1024 { return nil }

            var request = URLRequest(url: stream.url, timeoutInterval: 30)
            for (field, value) in stream.headers {
                request.setValue(value, forHTTPHeaderField: field)
            }
            let (downloadedURL, response) = try await URLSession.shared.download(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }

            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("ListenifySingStreams", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = directory.appendingPathComponent("\(song.videoId)-\(UUID().uuidString).m4a")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: downloadedURL, to: target)
            return target
        } catch {
            return nil
        }
    }

    private static func candidates(
        current: Song?,
        upcoming: [Song],
        library: Library,
        includeLibrary: Bool
    ) -> [Candidate] {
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

        return ordered.enumerated().compactMap { index, song in
            if let offline = library.offline(song.videoId),
               FileManager.default.fileExists(atPath: offline.url.path) {
                return Candidate(song: song, offlineURL: offline.url)
            }
            // Ephemeral stream preparation is deliberately limited to what is
            // playing now and the next few queue entries; library-wide passes
            // still require real downloaded files.
            guard index < ephemeralStreamCandidates, !song.isLocalTrack, !song.isVideo else { return nil }
            return Candidate(song: song, offlineURL: nil)
        }
    }
}
