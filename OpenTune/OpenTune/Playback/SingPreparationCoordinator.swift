import Foundation
import OpenTuneCore
import UIKit

@MainActor
final class SingPreparationCoordinator {
    static let shared = SingPreparationCoordinator()
    static let autoPrepareKey = "sing.autoPrepare"
    static let prepareUpcomingKey = "sing.prepareUpcoming"

    private var task: Task<Void, Never>?
    private var scheduledKey = ""

    static var autoPrepareEnabled: Bool {
        UserDefaults.standard.object(forKey: autoPrepareKey) as? Bool ?? true
    }

    static var prepareUpcomingEnabled: Bool {
        UserDefaults.standard.object(forKey: prepareUpcomingKey) as? Bool ?? true
    }

    private struct Candidate {
        let song: Song
        let offlineURL: URL?
    }

    /// Prepares every song in the library (current song and upcoming queue
    /// first) so Sing and Video Sing start without waiting. Runs only while
    /// Sing is enabled by the user, in the foreground, and yields to playback,
    /// Low Power Mode and thermal pressure.
    func schedule(current: Song?, upcoming: [Song], library: Library) {
        // Listenify Engine mode never prepares with the legacy separation model.
        guard SingBackendAuthorization.shared.allowsLegacyModelAccess("SingPreparationCoordinator.schedule") else {
            cancel()
            return
        }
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
            library: library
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
        guard !song.isLocalTrack, !song.videoId.isEmpty else { return nil }
        // The direct-file preference resolves the best audio-only stream. If the first client only
        // offers HLS, retry once with a forced refresh so another client can return a file.
        for attempt in 0..<2 {
            if Task.isCancelled { return nil }
            do {
                let stream = try await Innertube.shared.stream(
                    song.videoId,
                    forceRefresh: attempt > 0,
                    preferDirectFile: true
                )
                guard !stream.isHLS else { continue }
                if let length = stream.contentLength, length > 96 * 1024 * 1024 { return nil }
                let mime = stream.mimeType ?? ""
                let ext = mime.hasPrefix("audio/mp4") ? "m4a" : (mime.hasPrefix("audio/webm") ? "webm" : "audio")

                var request = URLRequest(url: stream.url, timeoutInterval: 30)
                for (field, value) in stream.headers {
                    request.setValue(value, forHTTPHeaderField: field)
                }
                let (downloadedURL, response) = try await URLSession.shared.download(for: request)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    try? FileManager.default.removeItem(at: downloadedURL)
                    continue
                }
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ListenifySingStreams", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let target = directory.appendingPathComponent("\(song.videoId)-\(UUID().uuidString).\(ext)")
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: downloadedURL, to: target)
                return target
            } catch {
                if Task.isCancelled { return nil }
                continue
            }
        }
        return nil
    }

    private static func candidates(
        current: Song?,
        upcoming: [Song],
        library: Library
    ) -> [Candidate] {
        var ordered: [Song] = []
        var seen = Set<String>()

        func add(_ song: Song) {
            guard !song.videoId.isEmpty, seen.insert(song.videoId).inserted else { return }
            ordered.append(song)
        }

        if let current { add(current) }
        for song in upcoming { add(song) }

        // Every song in the library is prepared, most likely picks first.
        for song in library.liked { add(song) }
        for downloaded in library.downloads { add(downloaded.song) }
        for song in library.recent { add(song) }
        for record in library.history { add(record.song) }
        for song in library.allLibrarySongs { add(song) }

        return ordered.map { song in
            if let offline = library.offline(song.videoId),
               FileManager.default.fileExists(atPath: offline.url.path) {
                return Candidate(song: song, offlineURL: offline.url)
            }
            return Candidate(song: song, offlineURL: nil)
        }
    }
}
