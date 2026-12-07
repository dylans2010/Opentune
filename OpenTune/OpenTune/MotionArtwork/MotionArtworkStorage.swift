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

    private struct Variant {
        let url: URL
        let side: Int
        let isAVC: Bool
    }

    private struct Segment {
        let url: URL
        let offset: Int64?
        let length: Int64?
    }

    private struct PlaylistSegments {
        let initialization: Segment?
        let media: [Segment]
    }

    func asset(for request: MotionArtworkRequest) async -> MotionArtworkAsset? {
        guard let identifier = Self.cacheIdentifier(for: request) else { return nil }
        let key = MotionArtworkPolicy.cacheKey(source: .remote, identifier: identifier)
        let cache = MotionArtworkCache.shared
        if let cached = await cache.asset(forKey: key, source: .remote) { return cached }
        if await cache.isKnownMissing(key) { return nil }
        guard !Task.isCancelled else { return nil }

        let discovery = await Self.findAnimationPlaylist(for: request)
        let playlistURL: URL
        switch discovery {
        case .found(let url):
            playlistURL = url
        case .absent:
            // The album genuinely has no published animation.
            await cache.recordMissing(key)
            return nil
        case .failed:
            // A page that could not be read is not evidence about the album, so
            // it is never written to the negative cache.
            return nil
        }
        guard let downloaded = await Self.downloadAnimation(from: playlistURL) else {
            // A network or transport failure is not evidence that the album has
            // no animation, so it is never written to the negative cache.
            return nil
        }
        guard await MotionArtworkProcessor.isMotionVideo(downloaded.video) else {
            try? FileManager.default.removeItem(at: downloaded.video)
            try? FileManager.default.removeItem(at: downloaded.preview)
            await cache.recordMissing(key)
            return nil
        }
        return await cache.store(
            videoAt: downloaded.video,
            previewAt: downloaded.preview,
            forKey: key,
            source: .remote
        )
    }

    // MARK: - Discovery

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

    /// Resolves the album's published motion-artwork playlist.
    ///
    /// Apple exposes motion artwork for an album through the album page's own
    /// ambient-video element and its serialised artwork record. There is no
    /// public MusicKit property for it (see `ProviderLimitations` in the docs),
    /// so the page markup is the only authorised source; nothing is invented or
    /// constructed when the page does not publish one.
    private enum Discovery {
        case found(URL)
        /// The page was read, and it publishes no animation.
        case absent
        /// The page could not be read, or the answer was indeterminate.
        case failed
    }

    /// Resolves the album's published motion-artwork playlist.
    ///
    /// Apple exposes motion artwork for an album through the album page's own
    /// ambient-video element and its serialised artwork records. There is no
    /// public MusicKit property for it (see `ProviderLimitations` in the docs),
    /// so the page markup is the only authorised source; nothing is invented or
    /// constructed when the page does not publish one. A page that could not be
    /// read is reported as a failure, never as "this album has none".
    private static func findAnimationPlaylist(for request: MotionArtworkRequest) async -> Discovery {
        guard let albumPage = await findAppleMusicAlbumURL(for: request) else { return .absent }
        guard let html = await fetchAlbumPage(albumPage) else { return .failed }
        let candidates = candidatePlaylistStrings(in: html)
        guard !candidates.isEmpty else {
            // A page we can recognise, with no animation record on it.
            return html.contains("apple-music") || html.contains("schema.org") ? .absent : .failed
        }
        for raw in candidates {
            guard let url = URL(string: raw) else { continue }
            if !(await variants(in: url)).isEmpty { return .found(url) }
        }
        return .failed
    }

    private static func candidatePlaylistStrings(in rawHTML: String) -> [String] {
        // The serialised records escape slashes (`\/`) and sometimes ampersands.
        let html = rawHTML
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\u002f", with: "/")
            .replacingOccurrences(of: "\\u0026", with: "&")
            .replacingOccurrences(of: "&amp;", with: "&")
        var found: [String] = []

        func collect(_ pattern: String) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return }
            for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: html) else { continue }
                let raw = String(html[range])
                if !found.contains(raw) { found.append(raw) }
            }
        }

        // The element the page renders for the album cover's ambient video.
        collect(#"<amp-ambient-video[^>]+src="([^"]+\.m3u8[^"]*)""#)
        // The serialised square video artwork record.
        collect(#""squareVideoArtwork"[\s\S]{0,600}?"(https://mvod\.itunes\.apple\.com/[^"]+\.m3u8[^"]*)""#)
        // Any other ambient or motion artwork record on the page.
        collect(#""(?:ambientVideo|motionArtwork|videoArtwork)"[\s\S]{0,400}?"(https://mvod\.itunes\.apple\.com/[^"]+\.m3u8[^"]*)""#)
        // A social video card, when the album page publishes one.
        collect(#"<meta[^>]+property="og:video(?::url)?"[^>]+content="([^"]+\.m3u8[^"]*)""#)
        // Any remaining animation record on the page, in document order.
        collect(#""(https://mvod\.itunes\.apple\.com/[^"]+\.m3u8[^"]*)""#)
        return found
    }

    private static func findAppleMusicAlbumURL(for request: MotionArtworkRequest) async -> URL? {
        let artist = request.artist ?? ""
        let primaryArtist = MotionArtworkPolicy.primaryArtist(artist)
        guard !primaryArtist.isEmpty else { return nil }

        if let album = request.albumName {
            for term in [album, MotionArtworkPolicy.normalize(album)] where !MotionArtworkPolicy.normalize(term).isEmpty {
                if let url = await searchITunes(
                    term: "\(primaryArtist) \(term)",
                    entity: "album",
                    expectedArtist: primaryArtist,
                    expectedTitle: MotionArtworkPolicy.normalize(album),
                    titleKey: "collectionName"
                ) {
                    return url
                }
            }
        }

        if let title = request.title {
            let cleanTitle = TrackNameCleaner.clean(title: title, artist: artist).title
            let normTitle = MotionArtworkPolicy.normalize(cleanTitle)
            if !normTitle.isEmpty,
               let url = await searchITunes(
                term: "\(primaryArtist) \(cleanTitle)",
                entity: "song",
                expectedArtist: primaryArtist,
                expectedTitle: normTitle,
                titleKey: "trackName"
               ) {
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

    // MARK: - Playlists

    private static func variants(in masterURL: URL) async -> [Variant] {
        guard let text = await fetchText(masterURL) else { return [] }
        var variants: [Variant] = []
        let lines = text.components(separatedBy: .newlines)
        for index in lines.indices {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("#EXT-X-STREAM-INF:"), index + 1 < lines.count else { continue }
            let nextLine = lines[index + 1].trimmingCharacters(in: .whitespaces)
            guard !nextLine.isEmpty, !nextLine.hasPrefix("#"),
                  let url = URL(string: nextLine, relativeTo: masterURL)?.absoluteURL,
                  let side = squareResolution(in: line) else { continue }
            variants.append(Variant(url: url, side: side, isAVC: line.contains("avc1")))
        }
        if variants.isEmpty, text.contains("#EXTINF") {
            // The address already was the media playlist, so it is the one
            // rendition; its frames decide the size.
            variants.append(Variant(url: masterURL, side: MotionArtworkPolicy.maximumRenderSide, isAVC: true))
        }
        return variants
    }

    /// Picks the largest square variant that still renders within the policy
    /// limit, preferring H.264 so every supported device can decode it.
    private static func bestVariant(_ variants: [Variant]) -> Variant? {
        let capped = variants.filter { $0.side <= MotionArtworkPolicy.maximumRenderSide }
        let pool = capped.isEmpty ? variants : capped
        return pool.max { lhs, rhs in
            if lhs.side != rhs.side { return lhs.side < rhs.side }
            return !lhs.isAVC && rhs.isAVC
        }
    }

    private static func parseSegments(_ text: String, baseURL: URL) -> PlaylistSegments {
        var initialization: Segment?
        var media: [Segment] = []
        var pendingRange: (offset: Int64?, length: Int64?)?
        var pendingIsMap = false

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-MAP:") {
                let (uri, range) = attributes(in: line)
                guard let uri, let url = URL(string: uri, relativeTo: baseURL)?.absoluteURL else { continue }
                initialization = Segment(url: url, offset: range?.offset, length: range?.length)
                pendingIsMap = false
                continue
            }
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                // A nested media playlist is not expected here.
                continue
            }
            if line.hasPrefix("#EXT-X-BYTERANGE:") {
                pendingRange = byteRange(String(line.dropFirst("#EXT-X-BYTERANGE:".count)))
                continue
            }
            if line.hasPrefix("#") {
                pendingIsMap = false
                continue
            }
            guard !pendingIsMap, let url = URL(string: line, relativeTo: baseURL)?.absoluteURL else {
                pendingRange = nil
                continue
            }
            media.append(Segment(url: url, offset: pendingRange?.offset, length: pendingRange?.length))
            pendingRange = nil
        }
        return PlaylistSegments(initialization: initialization, media: media)
    }

    private static func attributes(in line: String) -> (uri: String?, range: (offset: Int64?, length: Int64?)?) {
        var uri: String?
        var range: (offset: Int64?, length: Int64?)?
        guard let regex = try? NSRegularExpression(pattern: #"([A-Z0-9-]+)=("[^"]*"|[^,]*)"#) else { return (nil, nil) }
        for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
            guard match.numberOfRanges > 2,
                  let keyRange = Range(match.range(at: 1), in: line),
                  let valueRange = Range(match.range(at: 2), in: line) else { continue }
            let key = String(line[keyRange])
            let value = String(line[valueRange]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if key == "URI" { uri = value }
            if key == "BYTERANGE" { range = byteRange(value) }
        }
        return (uri, range)
    }

    private static func byteRange(_ value: String) -> (offset: Int64?, length: Int64?)? {
        let parts = value.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        guard let length = Int64(parts[0].trimmingCharacters(in: .whitespaces)) else { return nil }
        let offset = parts.count > 1 ? Int64(parts[1].trimmingCharacters(in: .whitespaces)) : nil
        return (offset, length)
    }

    private static func squareResolution(in line: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"RESOLUTION=(\d+)x(\d+)"#),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let wRange = Range(match.range(at: 1), in: line),
              let hRange = Range(match.range(at: 2), in: line),
              let width = Int(line[wRange]),
              let height = Int(line[hRange]),
              abs(width - height) <= 1 else { return nil }
        return width
    }

    // MARK: - Download

    /// Fetches the selected variant in full. Apple's playlists point at one
    /// fragmented MP4 addressed by byte ranges, so the resource is fetched once
    /// when every part shares a file; otherwise the parts are appended in order.
    private static func downloadAnimation(from masterURL: URL) async -> (video: URL, preview: URL)? {
        guard let variant = bestVariant(await variants(in: masterURL)),
              let text = await fetchText(variant.url) else { return nil }
        let segments = parseSegments(text, baseURL: variant.url)
        guard !segments.media.isEmpty else { return nil }

        let token = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory
        let video = directory.appendingPathComponent("motion-hls-\(token).mp4")
        let preview = directory.appendingPathComponent("motion-hls-\(token).jpg")
        guard FileManager.default.createFile(atPath: video.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: video) else { return nil }

        do {
            let parts = ([segments.initialization].compactMap { $0 }) + segments.media
            let uniqueURLs = Set(parts.map(\.url))
            if uniqueURLs.count == 1, let url = uniqueURLs.first {
                guard let data = await fetchData(url) else { throw MotionArtworkError.unreadable }
                try handle.write(contentsOf: data)
            } else {
                for part in parts {
                    guard !Task.isCancelled else { throw CancellationError() }
                    guard let data = await fetchData(part.url, offset: part.offset, length: part.length) else {
                        throw MotionArtworkError.unreadable
                    }
                    try handle.write(contentsOf: data)
                }
            }
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: video)
            return nil
        }

        do {
            try await MotionArtworkProcessor.writePreview(of: video, to: preview)
        } catch {
            try? FileManager.default.removeItem(at: video)
            return nil
        }
        return (video, preview)
    }

    private static func fetchData(_ url: URL, offset: Int64? = nil, length: Int64? = nil) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        if let offset, let length {
            request.setValue("bytes=\(offset)-\(offset + length - 1)", forHTTPHeaderField: "Range")
        }
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              !data.isEmpty else { return nil }
        return data
    }

    private static func fetchText(_ url: URL) async -> String? {
        guard let data = await fetchData(url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Apple serves the album page's serialised artwork records to a normal
    /// browser request; the default URLSession agent is refused, so a Safari
    /// agent and HTML accept headers are used. A short or non-HTML body is a
    /// failure, not an album without animation.
    private static func fetchAlbumPage(_ url: URL) async -> String? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              data.count > 4_000,
              let html = String(data: data, encoding: .utf8) else { return nil }
        return html
    }
}
