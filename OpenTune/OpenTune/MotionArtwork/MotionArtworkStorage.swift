import Foundation
import OpenTuneCore

struct MotionArtworkTarget: Hashable, Sendable {
    let keys: [String]
    let title: String

    static func album(browseId: String, title: String, songs: [Song]) -> MotionArtworkTarget {
        MotionArtworkTarget(keys: MotionArtworkPolicy.albumKeys(browseId: browseId, title: title, songs: songs), title: title)
    }

    static func song(_ song: Song) -> MotionArtworkTarget {
        MotionArtworkTarget(keys: MotionArtworkPolicy.songKey(song.videoId).map { [$0] } ?? [], title: song.title)
    }
}

struct MotionArtworkAsset: Hashable, Sendable {
    let id: String
    let source: MotionArtworkSource
    let videoURL: URL
    let previewURL: URL?

    var artworkID: String { MotionArtworkPolicy.artworkID(assetID: id) }
}

struct MotionArtworkRequest: Hashable, Sendable {
    let keys: [String]
    let localFileName: String?
    let title: String?
    let artist: String?
    let albumName: String?

    init(song: Song) {
        keys = MotionArtworkPolicy.lookupKeys(for: song)
        localFileName = song.localFileName
        title = song.title
        artist = song.artist
        albumName = song.albumName
    }

    init(albumKeys: [String], title: String? = nil, artist: String? = nil) {
        keys = albumKeys
        localFileName = nil
        self.title = nil
        self.artist = artist
        self.albumName = title
    }

    init(artistKeys: [String]) {
        keys = artistKeys
        localFileName = nil
        title = nil
        artist = nil
        albumName = nil
    }

    var id: String { (keys + [localFileName ?? ""]).joined(separator: "\u{1F}") }
}

protocol MotionArtworkProvider: Sendable {
    var source: MotionArtworkSource { get }
    var requiresNetwork: Bool { get }
    func asset(for request: MotionArtworkRequest) async -> MotionArtworkAsset?
}

extension Notification.Name {
    static let motionArtworkCacheCleared = Notification.Name("com.opentune.motionArtwork.cacheCleared")
}

actor MotionArtworkCache: FeatureCacheParticipant {
    static let shared = MotionArtworkCache()

    nonisolated let cacheID = "motionArtwork"
    nonisolated let cacheDisplayName = "Motion Artwork"

    private var directory: URL?
    private var negative: MotionArtworkNegativeCache?
    private var pinned: Set<String> = []

    func asset(forKey key: String, source: MotionArtworkSource = .embedded) -> MotionArtworkAsset? {
        let video = root().appendingPathComponent("\(key).mp4")
        guard FileManager.default.fileExists(atPath: video.path) else { return nil }
        let preview = root().appendingPathComponent("\(key).jpg")
        let now = Date()
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: video.path)
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: preview.path)
        return MotionArtworkAsset(
            id: key,
            source: source,
            videoURL: video,
            previewURL: FileManager.default.fileExists(atPath: preview.path) ? preview : nil
        )
    }

    func store(_ rendition: MotionArtworkRendition, forKey key: String) -> MotionArtworkAsset? {
        store(videoAt: rendition.videoURL, previewAt: rendition.previewURL, forKey: key, source: .embedded)
    }

    func store(videoAt tempVideoURL: URL, previewAt tempPreviewURL: URL, forKey key: String, source: MotionArtworkSource) -> MotionArtworkAsset? {
        let root = root()
        let video = root.appendingPathComponent("\(key).mp4")
        let preview = root.appendingPathComponent("\(key).jpg")
        try? FileManager.default.removeItem(at: video)
        try? FileManager.default.removeItem(at: preview)
        do {
            try FileManager.default.moveItem(at: tempVideoURL, to: video)
            try FileManager.default.moveItem(at: tempPreviewURL, to: preview)
        } catch {
            try? FileManager.default.removeItem(at: tempVideoURL)
            try? FileManager.default.removeItem(at: tempPreviewURL)
            try? FileManager.default.removeItem(at: video)
            try? FileManager.default.removeItem(at: preview)
            return nil
        }
        var entries = loadedNegative()
        if entries.entries[key] != nil {
            entries.forget(key)
            negative = entries
            persist(entries)
        }
        pruneFiles()
        return asset(forKey: key, source: source)
    }

    func isKnownMissing(_ key: String) -> Bool {
        loadedNegative().isKnownMissing(key)
    }

    func recordMissing(_ key: String) {
        var entries = loadedNegative()
        entries.record(key)
        negative = entries
        persist(entries)
    }

    func setPinned(_ keys: Set<String>) {
        pinned = keys
    }

    func cacheMetrics() -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: root())
        return FeatureCacheMetrics(
            id: cacheID, displayName: cacheDisplayName, diskBytes: usage.bytes,
            diskEntries: usage.entries, memoryEntries: negative?.entries.count ?? 0
        )
    }

    func purgeCacheMemory() {
        negative = nil
    }

    func clearCache() async {
        let root = root()
        for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: url)
        }
        negative = MotionArtworkNegativeCache()
        pinned = []
        await MainActor.run {
            NotificationCenter.default.post(name: .motionArtworkCacheCleared, object: nil)
        }
    }

    func pruneCache() {
        var entries = loadedNegative()
        let before = entries
        entries.prune()
        if entries != before {
            negative = entries
            persist(entries)
        }
        pruneFiles()
    }

    private func pruneFiles() {
        let root = root()
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys)) ?? []
        var groups: [String: (bytes: Int64, modified: Date, urls: [URL])] = [:]
        for url in files where url.lastPathComponent != "negative.json" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let key = url.deletingPathExtension().lastPathComponent
            var group = groups[key] ?? (0, .distantPast, [])
            group.bytes += Int64(values?.fileSize ?? 0)
            group.modified = max(group.modified, values?.contentModificationDate ?? .distantPast)
            group.urls.append(url)
            groups[key] = group
        }
        var total = groups.values.reduce(Int64(0)) { $0 + $1.bytes }
        for (key, group) in groups.sorted(by: { $0.value.modified < $1.value.modified }) {
            guard total > MotionArtworkPolicy.cacheByteLimit else { break }
            guard !pinned.contains(key) else { continue }
            group.urls.forEach { try? FileManager.default.removeItem(at: $0) }
            total -= group.bytes
        }
    }

    private func root() -> URL {
        if let directory { return directory }
        let url = FeatureCacheDirectory.url("MotionArtwork")
        directory = url
        return url
    }

    private func loadedNegative() -> MotionArtworkNegativeCache {
        if let negative { return negative }
        let url = root().appendingPathComponent("negative.json")
        let value = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(MotionArtworkNegativeCache.self, from: $0) } ?? MotionArtworkNegativeCache()
        negative = value
        return value
    }

    private func persist(_ value: MotionArtworkNegativeCache) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: root().appendingPathComponent("negative.json"), options: .atomic)
    }
}

struct MotionArtworkEmbeddedProvider: MotionArtworkProvider {
    let source = MotionArtworkSource.embedded
    let requiresNetwork = false

    func asset(for request: MotionArtworkRequest) async -> MotionArtworkAsset? {
        guard let name = request.localFileName else { return nil }
        let file = OpenTuneCacheLocations.authoritativeRoot
            .appendingPathComponent("Imported", isDirectory: true)
            .appendingPathComponent(name)
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let bytes = values.fileSize else { return nil }
        let key = MotionArtworkPolicy.cacheKey(
            source: .embedded,
            identifier: name,
            fingerprint: MotionArtworkPolicy.fingerprint(byteCount: Int64(bytes), modifiedAt: values.contentModificationDate)
        )
        let cache = MotionArtworkCache.shared
        if let cached = await cache.asset(forKey: key) { return cached }
        if await cache.isKnownMissing(key) { return nil }
        guard let hasVideo = await MotionArtworkProcessor.hasVideoTrack(file) else { return nil }
        guard hasVideo else {
            await cache.recordMissing(key)
            return nil
        }
        let conditions = await BackgroundWorkCoordinator.shared.currentConditions()
        guard MotionArtworkPolicy.canExtractEmbedded(
            lowPowerMode: conditions.isLowPowerModeEnabled,
            thermalStateRaw: conditions.thermalStateRaw,
            memoryPressured: conditions.isMemoryPressured
        ) else { return nil }
        do {
            let rendition = try await BackgroundWorkCoordinator.shared.run(lane: .artwork, priority: .visibleContent) {
                try await MotionArtworkProcessor.makeRendition(from: file)
            }
            return await cache.store(rendition, forKey: key)
        } catch is CancellationError {
            return nil
        } catch {
            if error is MotionArtworkError { await cache.recordMissing(key) }
            return nil
        }
    }
}

struct MotionArtworkRemoteProvider: MotionArtworkProvider {
    let source = MotionArtworkSource.remote
    let requiresNetwork = true

    func asset(for request: MotionArtworkRequest) async -> MotionArtworkAsset? {
        guard let identifier = Self.cacheIdentifier(for: request) else { return nil }
        let key = MotionArtworkPolicy.cacheKey(source: .remote, identifier: identifier)
        let cache = MotionArtworkCache.shared
        if let cached = await cache.asset(forKey: key, source: .remote) { return cached }
        if await cache.isKnownMissing(key) { return nil }

        guard let albumURL = await Self.findAppleMusicAlbumURL(for: request) else {
            await cache.recordMissing(key)
            return nil
        }
        guard let masterPlaylistURL = await Self.fetchSquareMotionPlaylistURL(from: albumURL) else {
            await cache.recordMissing(key)
            return nil
        }
        guard let mp4URL = await Self.resolveMP4URL(fromMasterPlaylist: masterPlaylistURL) else {
            return nil
        }

        return await Self.downloadAndCache(mp4URL: mp4URL, forKey: key, cache: cache)
    }

    private static func cacheIdentifier(for request: MotionArtworkRequest) -> String? {
        if let artist = request.artist, let album = request.albumName,
           let key = MotionArtworkPolicy.albumNameKey(artist: artist, album: album) {
            return key
        }
        if let artist = request.artist, let title = request.title {
            let cleanTitle = TrackNameCleaner.clean(title: title, artist: artist).title
            let normTitle = MotionArtworkPolicy.normalize(cleanTitle)
            let normArtist = MotionArtworkPolicy.primaryArtist(artist)
            if !normTitle.isEmpty, !normArtist.isEmpty {
                return "track:\(normArtist)|\(normTitle)"
            }
        }
        return request.keys.first(where: { $0.hasPrefix("albumname:") || $0.hasPrefix("album:") })
    }

    private static func findAppleMusicAlbumURL(for request: MotionArtworkRequest) async -> URL? {
        let artist = request.artist ?? ""
        let primaryArtist = MotionArtworkPolicy.primaryArtist(artist)
        guard !primaryArtist.isEmpty else { return nil }

        if let album = request.albumName {
            let normAlbum = MotionArtworkPolicy.normalize(album)
            if !normAlbum.isEmpty,
               let url = await searchITunes(term: "\(primaryArtist) \(normAlbum)", entity: "album", expectedArtist: primaryArtist, expectedTitle: normAlbum, titleKey: "collectionName") {
                return url
            }
        }

        if let title = request.title {
            let cleanTitle = TrackNameCleaner.clean(title: title, artist: artist).title
            let normTitle = MotionArtworkPolicy.normalize(cleanTitle)
            if !normTitle.isEmpty,
               let url = await searchITunes(term: "\(primaryArtist) \(normTitle)", entity: "song", expectedArtist: primaryArtist, expectedTitle: normTitle, titleKey: "trackName") {
                return url
            }
        }

        return nil
    }

    private static func searchITunes(
        term: String,
        entity: String,
        expectedArtist: String,
        expectedTitle: String,
        titleKey: String
    ) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = components?.url else { return nil }
        var urlRequest = URLRequest(url: url, timeoutInterval: 8)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: urlRequest),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = JSON.parse(data),
              let results = root.a("results") else { return nil }

        for candidate in results {
            let item = Optional(candidate)
            guard let candidateTitle = item.s(titleKey),
                  let candidateArtist = item.s("artistName"),
                  let viewString = item.s("collectionViewUrl"),
                  let viewURL = URL(string: viewString) else { continue }
            let normCandidateTitle = MotionArtworkPolicy.normalize(TrackNameCleaner.clean(title: candidateTitle, artist: candidateArtist).title)
            let normCandidateArtist = MotionArtworkPolicy.primaryArtist(candidateArtist)
            guard normCandidateArtist == expectedArtist || normCandidateArtist.contains(expectedArtist) || expectedArtist.contains(normCandidateArtist) else { continue }
            guard normCandidateTitle == expectedTitle || normCandidateTitle.contains(expectedTitle) || expectedTitle.contains(normCandidateTitle) else { continue }
            return viewURL
        }
        return nil
    }

    private static func fetchSquareMotionPlaylistURL(from albumURL: URL) async -> URL? {
        var urlRequest = URLRequest(url: albumURL, timeoutInterval: 10)
        urlRequest.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: urlRequest),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return nil }

        let patterns = [
            #"\"squareVideoArtwork\"[^}]*?\"video\":\"(https://mvod\.itunes\.apple\.com/[^\"]+\.m3u8)\""#,
            #"<amp-ambient-video[^>]+src=\"(https://mvod\.itunes\.apple\.com/[^\"]+\.m3u8)\""#,
            #"\"video\":\"(https://mvod\.itunes\.apple\.com/[^\"]+\.m3u8)\""#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                let raw = String(html[range]).replacingOccurrences(of: "\\/", with: "/")
                if let url = URL(string: raw) { return url }
            }
        }
        return nil
    }

    private static func resolveMP4URL(fromMasterPlaylist masterURL: URL) async -> URL? {
        var request = URLRequest(url: masterURL, timeoutInterval: 8)
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else { return nil }

        struct Variant {
            let side: Int
            let isAVC: Bool
            let url: URL
        }

        var variants: [Variant] = []
        let lines = text.components(separatedBy: .newlines)
        for index in lines.indices {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("#EXT-X-STREAM-INF:") else { continue }
            guard index + 1 < lines.count else { continue }
            let nextLine = lines[index + 1].trimmingCharacters(in: .whitespaces)
            guard !nextLine.isEmpty, !nextLine.hasPrefix("#"),
                  let variantURL = URL(string: nextLine, relativeTo: masterURL)?.absoluteURL else { continue }
            let side = parseSquareResolution(from: line) ?? 0
            let isAVC = line.contains("avc1")
            variants.append(Variant(side: side, isAVC: isAVC, url: variantURL))
        }

        let capped = variants.filter { $0.side > 0 && $0.side <= MotionArtworkPolicy.maximumRenderSide }
        let pool = capped.isEmpty ? variants : capped
        guard let chosen = pool.max(by: { lhs, rhs in
            if lhs.side != rhs.side { return lhs.side < rhs.side }
            return !lhs.isAVC && rhs.isAVC
        }) else { return nil }

        request = URLRequest(url: chosen.url, timeoutInterval: 8)
        guard let (variantData, variantResponse) = try? await OpenTuneNetwork.apiSession.data(for: request),
              (variantResponse as? HTTPURLResponse)?.statusCode == 200,
              let variantText = String(data: variantData, encoding: .utf8) else { return nil }

        if let regex = try? NSRegularExpression(pattern: #"#EXT-X-MAP:URI=\"([^\"]+)\""#),
           let match = regex.firstMatch(in: variantText, range: NSRange(variantText.startIndex..., in: variantText)),
           let range = Range(match.range(at: 1), in: variantText) {
            let uri = String(variantText[range])
            return URL(string: uri, relativeTo: chosen.url)?.absoluteURL
        }
        return nil
    }

    private static func parseSquareResolution(from line: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"RESOLUTION=(\d+)x(\d+)"#),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let wRange = Range(match.range(at: 1), in: line),
              let hRange = Range(match.range(at: 2), in: line),
              let width = Int(line[wRange]),
              let height = Int(line[hRange]),
              abs(width - height) <= 1 else { return nil }
        return width
    }

    private static func downloadAndCache(mp4URL: URL, forKey key: String, cache: MotionArtworkCache) async -> MotionArtworkAsset? {
        let request = URLRequest(url: mp4URL, timeoutInterval: 20)
        guard let (downloadedURL, response) = try? await OpenTuneNetwork.apiSession.download(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

        let token = UUID().uuidString
        let tempDir = FileManager.default.temporaryDirectory
        let tempVideo = tempDir.appendingPathComponent("motion-remote-\(token).mp4")
        let tempPreview = tempDir.appendingPathComponent("motion-remote-\(token).jpg")
        do {
            try FileManager.default.moveItem(at: downloadedURL, to: tempVideo)
            try await MotionArtworkProcessor.writePreview(of: tempVideo, to: tempPreview)
            return await cache.store(videoAt: tempVideo, previewAt: tempPreview, forKey: key, source: .remote)
        } catch {
            try? FileManager.default.removeItem(at: downloadedURL)
            try? FileManager.default.removeItem(at: tempVideo)
            try? FileManager.default.removeItem(at: tempPreview)
            return nil
        }
    }
}
