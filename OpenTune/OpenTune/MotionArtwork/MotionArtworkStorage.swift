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
    /// A full-screen backdrop takes the 3:4 tall rendition, a square tile takes
    /// the 1:1 one. The choice is part of the request identity so both
    /// renditions cache side by side instead of overwriting each other.
    var prefersTall: Bool = false

    init(song: Song, prefersTall: Bool = false) {
        keys = MotionArtworkPolicy.lookupKeys(for: song)
        localFileName = song.localFileName
        title = song.title
        artist = song.artist
        albumName = song.albumName
        self.prefersTall = prefersTall
    }

    init(albumKeys: [String], title: String? = nil, artist: String? = nil, prefersTall: Bool = false) {
        keys = albumKeys
        localFileName = nil
        self.title = nil
        self.artist = artist
        self.albumName = title
        self.prefersTall = prefersTall
    }

    init(artistKeys: [String], prefersTall: Bool = false) {
        keys = artistKeys
        localFileName = nil
        title = nil
        artist = nil
        albumName = nil
        self.prefersTall = prefersTall
    }

    var id: String {
        (keys + [localFileName ?? "", prefersTall ? "tall" : "sq"]).joined(separator: "\u{1F}")
    }

    /// The artist name an Apple Music record has to agree with, normalized.
    var normalizedArtist: String? {
        guard let artist else { return nil }
        let value = MotionArtworkPolicy.primaryArtist(artist)
        return value.isEmpty ? nil : value
    }

    /// The artist name as written, without the featured credits, for queries.
    var queryArtist: String? {
        guard let artist else { return nil }
        var name = artist
        for separator in [",", "&", " feat.", " feat ", " ft.", " ft ", " featuring ", " x ", ";", "•"] {
            if let range = name.range(of: separator, options: .caseInsensitive) {
                let head = String(name[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !head.isEmpty { name = head }
            }
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The artist name carried by an artist-level request's own keys.
    var artistRequestName: String? {
        for key in keys where key.hasPrefix("artistname:") {
            let name = String(key.dropFirst("artistname:".count)).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { return name }
        }
        return nil
    }

    /// The album title a record has to agree with, normalized.
    func normalizedTitle(cleanSongTitle: String?) -> String {
        if let albumName {
            let value = MotionArtworkPolicy.normalize(albumName)
            if !value.isEmpty { return value }
        }
        guard let cleanSongTitle else { return "" }
        return MotionArtworkPolicy.normalize(cleanSongTitle)
    }
}

protocol MotionArtworkProvider: Sendable {
    var source: MotionArtworkSource { get }
    var requiresNetwork: Bool { get }
    func asset(for request: MotionArtworkRequest) async -> MotionArtworkAsset?
    /// True only when the provider confirmed the request has no artwork at all.
    /// A lookup that was skipped or failed must answer false so nothing is
    /// remembered as missing while the answer is still unknown.
    func isConfirmedAbsent(_ request: MotionArtworkRequest) async -> Bool
}

extension MotionArtworkProvider {
    func isConfirmedAbsent(_ request: MotionArtworkRequest) async -> Bool { false }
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
        guard let file = Self.file(for: request), let key = Self.cacheKey(for: file) else { return nil }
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

    func isConfirmedAbsent(_ request: MotionArtworkRequest) async -> Bool {
        guard let file = Self.file(for: request), let key = Self.cacheKey(for: file) else { return false }
        return await MotionArtworkCache.shared.isKnownMissing(key)
    }

    private static func file(for request: MotionArtworkRequest) -> URL? {
        guard let name = request.localFileName else { return nil }
        let file = OpenTuneCacheLocations.authoritativeRoot
            .appendingPathComponent("Imported", isDirectory: true)
            .appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    private static func cacheKey(for file: URL) -> String? {
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let bytes = values.fileSize else { return nil }
        return MotionArtworkPolicy.cacheKey(
            source: .embedded,
            identifier: file.lastPathComponent,
            fingerprint: MotionArtworkPolicy.fingerprint(byteCount: Int64(bytes), modifiedAt: values.contentModificationDate)
        )
    }
}

/// Apple Music's anonymous web bearer token and catalog search.
///
/// The catalog API is the only public endpoint that reports `editorialVideo`,
/// which is where album and artist motion artwork lives. It asks for the same
/// anonymous token the web player uses; that token is read from the web
/// player's own browse page and assets, kept in memory, and refreshed once if
/// the API rejects it.
actor AppleMusicCatalogAPI {
    static let shared = AppleMusicCatalogAPI()

    /// One resource collection of a catalog search (`albums`, `songs`, `artists`).
    struct Group: Sendable {
        let type: String
        let data: [JSON]
    }

    enum Outcome {
        case results([Group])
        /// The API answered and there was nothing to match.
        case absent
        /// The token could not be read, or the transport failed.
        case transportFailure
    }

    private enum Attempt {
        case results([Group])
        case empty
        case rejected
    }

    private var token: String?
    private var tokenTask: Task<String?, Never>?

    func search(term: String, types: String) async -> Outcome {
        var storefronts = [Self.preferredStorefront]
        if storefronts[0] != "us" { storefronts.append("us") }

        var rejected = false
        for storefront in storefronts {
            switch await perform(term: term, types: types, storefront: storefront, canRefreshToken: true) {
            case .results(let payload):
                return .results(payload)
            case .empty:
                // A storefront without a hit is not a failure: the next one,
                // usually the US catalog, is tried.
                continue
            case .rejected:
                rejected = true
            }
        }
        return rejected ? .transportFailure : .absent
    }

    // MARK: - Requests

    private func perform(term: String, types: String, storefront: String, canRefreshToken: Bool) async -> Attempt {
        guard let bearer = await bearerToken() else { return .rejected }
        var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/search")
        var items = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "types", value: types),
            URLQueryItem(name: "limit", value: "15"),
            URLQueryItem(name: "extend", value: "editorialVideo")
        ]
        if types.contains("songs") {
            items.append(URLQueryItem(name: "include[songs]", value: "albums"))
        }
        components?.queryItems = items
        guard let url = components?.url else { return .rejected }

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.apple.com/", forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: request),
              let http = response as? HTTPURLResponse else { return .rejected }

        if http.statusCode == 401 || http.statusCode == 403 {
            guard canRefreshToken else { return .rejected }
            invalidateToken()
            return await perform(term: term, types: types, storefront: storefront, canRefreshToken: false)
        }
        if http.statusCode == 404 { return .empty }
        guard http.statusCode == 200,
              let root = JSON.parse(data),
              let results = root["results"] else { return .rejected }
        return .results(Self.groups(from: results))
    }

    /// The search endpoint answers with `results` keyed by type
    /// (`{"albums": {"data": […]}, "songs": …}`); a flat array is accepted too
    /// so a shape change never reads as a transport failure.
    private static func groups(from results: JSON) -> [Group] {
        if let array = results.arrayValue {
            return array.compactMap { node in
                guard let type = Optional(node).s("type") else { return nil }
                return Group(type: type, data: node.a("data") ?? [])
            }
        }
        guard case let .object(dictionary, order) = results else { return [] }
        return order.compactMap { key in
            guard let node = dictionary[key] else { return nil }
            return Group(type: key, data: node.a("data") ?? [])
        }
    }

    // MARK: - Token

    private func bearerToken() async -> String? {
        if let token { return token }
        if let tokenTask { return await tokenTask.value }
        let task = Task<String?, Never> { await Self.fetchToken() }
        tokenTask = task
        let value = await task.value
        tokenTask = nil
        if let value { token = value }
        return value
    }

    private func invalidateToken() {
        token = nil
        tokenTask?.cancel()
        tokenTask = nil
    }

    private static var preferredStorefront: String {
        guard let region = Locale.current.region?.identifier.lowercased(),
              region.count == 2,
              region.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.lowercaseLetters.contains($0) }) else {
            return "us"
        }
        return region
    }

    private static let webUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"

    private static let tokenPatterns = [
        #"eyJ0eXAiOiJKV1QiLCJhbGciOiJFUzI1NiIsImtpZCI6[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#,
        #"eyJhbGciOiJFUzI1NiIsInR5cCI6IkpXVCIsImtpZCI6[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#
    ]

    /// Reads the token from the web player: first the browse page itself, then
    /// the scripts it loads. Nothing is invented when the page changes shape.
    private static func fetchToken() async -> String? {
        guard let html = await fetch("https://music.apple.com/us/browse") else { return nil }
        if let inline = jwt(in: html) { return inline }
        for script in scriptURLs(in: html) {
            guard !Task.isCancelled else { return nil }
            if let bundle = await fetch(script.absoluteString), let value = jwt(in: bundle) { return value }
        }
        return nil
    }

    private static func fetch(_ urlString: String) async -> String? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func jwt(in text: String) -> String? {
        for pattern in tokenPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range, in: text) else { continue }
            return String(text[range])
        }
        return nil
    }

    private static func scriptURLs(in html: String) -> [URL] {
        guard let regex = try? NSRegularExpression(pattern: #"<script[^>]+src="([^"]+\.js[^"]*)""#) else { return [] }
        let base = URL(string: "https://music.apple.com/")
        var urls: [URL] = []
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(match.range(at: 1), in: html),
                  let url = URL(string: String(html[range]), relativeTo: base)?.absoluteURL,
                  !urls.contains(url) else { continue }
            urls.append(url)
        }
        let assets = urls.filter { $0.path.contains("/assets/") }
        return Array((assets.isEmpty ? urls : assets).prefix(4))
    }
}

struct MotionArtworkRemoteProvider: MotionArtworkProvider {
    let source = MotionArtworkSource.remote
    let requiresNetwork = true

    private struct Variant {
        let url: URL
        let width: Int
        let height: Int
        let bandwidth: Int
        let isAVC: Bool

        var shortSide: Int { min(width, height) }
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

    private enum Discovery {
        case found(URL)
        /// Apple confirmed there is no motion artwork for this request.
        case absent
        /// The catalog or the album page could not be read.
        case transportFailure
    }

    func asset(for request: MotionArtworkRequest) async -> MotionArtworkAsset? {
        guard let identifier = Self.cacheIdentifier(for: request) else { return nil }
        let key = MotionArtworkPolicy.cacheKey(source: .remote, identifier: identifier)
        let cache = MotionArtworkCache.shared
        if let cached = await cache.asset(forKey: key, source: .remote) { return cached }
        if await cache.isKnownMissing(key) { return nil }
        guard !Task.isCancelled else { return nil }

        let playlistURL: URL
        switch await Self.discoverAnimation(for: request) {
        case .found(let url):
            playlistURL = url
        case .absent:
            // Apple answered and publishes no animation for this request.
            await cache.recordMissing(key)
            return nil
        case .transportFailure:
            // A token or transport failure says nothing about the album, so it
            // is never written to the negative cache.
            return nil
        }
        guard let downloaded = await Self.downloadAnimation(from: playlistURL) else {
            // A failed download is not evidence that the album has no
            // animation, so it is never written to the negative cache either.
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

    func isConfirmedAbsent(_ request: MotionArtworkRequest) async -> Bool {
        guard let identifier = Self.cacheIdentifier(for: request) else { return false }
        let key = MotionArtworkPolicy.cacheKey(source: .remote, identifier: identifier)
        return await MotionArtworkCache.shared.isKnownMissing(key)
    }

    // MARK: - Identity

    /// The cache identity carries the rendition and a `v2:` generation, so a
    /// negative entry written by the old search-and-scrape discovery can never
    /// hide a rendition the catalog API now resolves.
    private static func cacheIdentifier(for request: MotionArtworkRequest) -> String? {
        let rendition = request.prefersTall ? "tall" : "sq"
        let base: String?
        if let artist = request.artist, let album = request.albumName,
           let key = MotionArtworkPolicy.albumNameKey(artist: artist, album: album) {
            base = key
        } else if let artist = request.artist, let title = request.title {
            let cleanTitle = TrackNameCleaner.clean(title: title, artist: artist).title
            let normTitle = MotionArtworkPolicy.normalize(cleanTitle)
            let normArtist = MotionArtworkPolicy.primaryArtist(artist)
            base = (!normTitle.isEmpty && !normArtist.isEmpty) ? "track:\(normArtist)|\(normTitle)" : nil
        } else {
            base = request.keys.first {
                $0.hasPrefix("albumname:") || $0.hasPrefix("album:") || $0.hasPrefix("artistname:") || $0.hasPrefix("artist:")
            }
        }
        guard let base else { return nil }
        return "v2:\(rendition):\(base)"
    }

    // MARK: - Discovery

    private static func discoverAnimation(for request: MotionArtworkRequest) async -> Discovery {
        switch await catalogAnimation(for: request) {
        case .found(let url):
            return .found(url)
        case .absent:
            return .absent
        case .transportFailure:
            // The catalog API never answered: the album page markup is the only
            // remaining authorised source.
            return await pageAnimation(for: request)
        }
    }

    private static func catalogAnimation(for request: MotionArtworkRequest) async -> Discovery {
        let api = AppleMusicCatalogAPI.shared

        // An artist-level request (an immersive artist header) is answered from
        // the artist's own motion artwork; a song request never is, or a cover
        // would replace the album's own editorial video.
        if let name = request.artistRequestName {
            if let outcome = await catalogArtistAnimation(name: name, prefersTall: request.prefersTall) {
                return outcome
            }
        }

        guard let artist = request.artist else { return .absent }
        let expectedArtist = MotionArtworkPolicy.primaryArtist(artist)
        let queryArtist = request.queryArtist ?? artist
        guard !expectedArtist.isEmpty, !queryArtist.isEmpty else { return .absent }

        let cleanTitle = request.title.map { TrackNameCleaner.clean(title: $0, artist: artist).title }
        var searches: [(term: String, title: String)] = []
        if let album = request.albumName, !MotionArtworkPolicy.normalize(album).isEmpty {
            searches.append(("\(queryArtist) \(album)", MotionArtworkPolicy.normalize(album)))
        }
        if let cleanTitle, !MotionArtworkPolicy.normalize(cleanTitle).isEmpty {
            let normalized = MotionArtworkPolicy.normalize(cleanTitle)
            if !searches.contains(where: { $0.title == normalized }) {
                searches.append(("\(queryArtist) \(cleanTitle)", normalized))
            }
        }
        guard !searches.isEmpty else { return .absent }

        for search in searches {
            switch await api.search(term: search.term, types: "songs,albums") {
            case .transportFailure:
                return .transportFailure
            case .absent:
                continue
            case .results(let results):
                if let url = animatedPlaylist(
                    in: results,
                    expectedArtist: expectedArtist,
                    expectedTitle: search.title,
                    prefersTall: request.prefersTall
                ) {
                    return .found(url)
                }
            }
        }
        return .absent
    }

    private static func catalogArtistAnimation(name: String, prefersTall: Bool) async -> Discovery? {
        let expectedArtist = MotionArtworkPolicy.normalize(name)
        guard !expectedArtist.isEmpty else { return nil }
        switch await AppleMusicCatalogAPI.shared.search(term: name, types: "artists") {
        case .transportFailure:
            return .transportFailure
        case .absent:
            return .absent
        case .results(let groups):
            let artists = groups.filter { $0.type == "artists" }.flatMap(\.data)
            for artist in artists {
                guard let attributes = artist["attributes"],
                      let candidate = attributes.s("name"),
                      matchesArtistName(candidate, expected: expectedArtist),
                      let url = editorialVideoURL(attributes, prefersTall: prefersTall, artistLevel: true) else { continue }
                return .found(url)
            }
            return .absent
        }
    }

    /// Every matching candidate is inspected, not just the first: a single's
    /// record often carries no `editorialVideo` while the album it belongs to
    /// does, and stopping at the first hit is what poisoned the cache before.
    private static func animatedPlaylist(
        in groups: [AppleMusicCatalogAPI.Group],
        expectedArtist: String,
        expectedTitle: String,
        prefersTall: Bool
    ) -> URL? {
        let albums = groups.filter { $0.type == "albums" }.flatMap(\.data)
        let songs = groups.filter { $0.type == "songs" }.flatMap(\.data)

        for song in songs {
            guard let attributes = song["attributes"],
                  let name = attributes.s("artistName"),
                  matchesArtistName(name, expected: expectedArtist),
                  matchesTitle(attributes.s("name") ?? "", expected: expectedTitle) else { continue }
            if let url = editorialVideoURL(attributes, prefersTall: prefersTall, artistLevel: false) { return url }
            // The song already matched by title, so its album is accepted on the
            // artist alone: a single and the album it belongs to do not share a
            // name, and the animated cover lives on the album.
            for album in song["relationships"]?["albums"]?.a("data") ?? [] {
                guard let albumAttributes = album["attributes"],
                      let albumArtist = albumAttributes.s("artistName"),
                      matchesArtistName(albumArtist, expected: expectedArtist),
                      let url = editorialVideoURL(albumAttributes, prefersTall: prefersTall, artistLevel: false) else { continue }
                return url
            }
        }

        for album in albums {
            guard let attributes = album["attributes"],
                  let name = attributes.s("artistName"),
                  matchesArtistName(name, expected: expectedArtist),
                  matchesTitle(attributes.s("name") ?? "", expected: expectedTitle),
                  let url = editorialVideoURL(attributes, prefersTall: prefersTall, artistLevel: false) else { continue }
            return url
        }
        return nil
    }

    private static func editorialVideoKeys(prefersTall: Bool, artistLevel: Bool) -> [String] {
        if artistLevel {
            return prefersTall
                ? ["motionArtistWide16x9", "motionArtistFullscreen16x9", "motionArtistSquare1x1"]
                : ["motionArtistSquare1x1", "motionArtistFullscreen16x9", "motionArtistWide16x9"]
        }
        return prefersTall
            ? ["motionDetailTall", "motionTallVideo3x4", "motionDetailSquare", "motionSquareVideo1x1"]
            : ["motionDetailSquare", "motionSquareVideo1x1", "motionDetailTall", "motionTallVideo3x4"]
    }

    private static func editorialVideoURL(_ attributes: JSON?, prefersTall: Bool, artistLevel: Bool) -> URL? {
        guard let editorial = attributes?["editorialVideo"] else { return nil }
        for key in editorialVideoKeys(prefersTall: prefersTall, artistLevel: artistLevel) {
            guard let entry = editorial[key] else { continue }
            let raw = Optional(entry).s("video") ?? Optional(entry).s("previewUrl") ?? Optional(entry).s("url")
            guard let raw, raw.contains(".m3u8"), let url = URL(string: raw) else { continue }
            return url
        }
        return nil
    }

    private static func matchesArtistName(_ name: String, expected: String) -> Bool {
        let normalized = MotionArtworkPolicy.primaryArtist(name)
        guard !normalized.isEmpty, !expected.isEmpty else { return false }
        return normalized == expected || normalized.contains(expected) || expected.contains(normalized)
    }

    private static func matchesTitle(_ title: String, expected: String) -> Bool {
        let normalized = MotionArtworkPolicy.normalize(TrackNameCleaner.clean(title: title, artist: "").title)
        guard !normalized.isEmpty, !expected.isEmpty else { return false }
        return normalized == expected || normalized.contains(expected) || expected.contains(normalized)
    }

    // MARK: - Album page fallback

    private static func pageAnimation(for request: MotionArtworkRequest) async -> Discovery {
        guard let albumPage = await findAppleMusicAlbumURL(for: request) else { return .absent }
        guard let html = await fetchAlbumPage(albumPage) else { return .transportFailure }
        let candidates = candidatePlaylistStrings(in: html)
        guard !candidates.isEmpty else {
            // A page we can recognise, with no animation record on it.
            return html.contains("apple-music") || html.contains("schema.org") ? .absent : .transportFailure
        }
        for raw in candidates {
            guard let url = URL(string: raw) else { continue }
            if !(await variants(in: url)).isEmpty { return .found(url) }
        }
        return .transportFailure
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
                  let resolution = videoResolution(in: line) else { continue }
            variants.append(Variant(
                url: url,
                width: resolution.width,
                height: resolution.height,
                bandwidth: bandwidth(in: line),
                isAVC: line.contains("avc1")
            ))
        }
        if variants.isEmpty, text.contains("#EXTINF") {
            // The address already was the media playlist, so it is the one
            // rendition; its frames decide the size once downloaded.
            let side = 900
            variants.append(Variant(url: masterURL, width: side, height: side, bandwidth: 0, isAVC: true))
        }
        return variants
    }

    /// Any aspect ratio is accepted: Apple publishes motion artwork as 1:1
    /// square and 3:4 portrait tall clips, and the tall ones used to be thrown
    /// away by the old square-only check.
    private static func videoResolution(in line: String) -> (width: Int, height: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"RESOLUTION=(\d+)x(\d+)"#),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let wRange = Range(match.range(at: 1), in: line),
              let hRange = Range(match.range(at: 2), in: line),
              let width = Int(line[wRange]),
              let height = Int(line[hRange]),
              min(width, height) >= MotionArtworkPolicy.minimumRenderSide else { return nil }
        return (width, height)
    }

    private static func bandwidth(in line: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: #"BANDWIDTH=(\d+)"#),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line),
              let value = Int(line[range]) else { return 0 }
        return value
    }

    /// Picks the most useful rendition: H.264 first, close to 900px on the
    /// short side, then the cheaper stream, so a loop is on screen quickly.
    private static func bestVariant(_ variants: [Variant]) -> Variant? {
        let playable = variants.filter { $0.shortSide >= MotionArtworkPolicy.minimumRenderSide }
        guard !playable.isEmpty else { return nil }
        let capped = playable.filter { $0.shortSide <= MotionArtworkPolicy.maximumRenderSide }
        let pool = capped.isEmpty ? playable : capped
        let target = 900
        return pool.sorted { lhs, rhs in
            if lhs.isAVC != rhs.isAVC { return lhs.isAVC }
            let lhsDistance = abs(lhs.shortSide - target)
            let rhsDistance = abs(rhs.shortSide - target)
            if lhsDistance != rhsDistance { return lhsDistance < rhsDistance }
            return lhs.bandwidth < rhs.bandwidth
        }.first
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
