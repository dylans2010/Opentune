import CryptoKit
import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Lightweight description of a library song for artwork recovery. Kept free of
/// app-specific model types so iOS, watchOS and macOS can share this manager.
public struct LSSongworkTrack: Sendable, Hashable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var durationSeconds: Double
    public var isLocal: Bool
    public var hasArtwork: Bool

    public init(
        id: String,
        title: String,
        artist: String,
        album: String = "",
        durationSeconds: Double = 0,
        isLocal: Bool = false,
        hasArtwork: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.isLocal = isLocal
        self.hasArtwork = hasArtwork
    }
}

/// Recovers missing artwork for library songs from the public iTunes Search
/// API, downloads the largest available cover and caches it on disk. Local
/// imported files are never sent here when they have no artwork of their own.
public final class LSSongworkElement: @unchecked Sendable {
    public static let shared = LSSongworkElement()

    private struct iTunesResponse: Decodable, Sendable {
        let results: [iTunesTrack]
    }

    private struct iTunesTrack: Decodable, Sendable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let artworkUrl100: String?
        let trackTimeMillis: Int?
    }

    private struct CachedSong: Codable, Sendable {
        let artworkURL: String
    }

    private let directory: URL
    private let bySongDirectory: URL
    private let byArtworkDirectory: URL
    private let missDirectory: URL
    private let lock = NSLock()
    private var inFlight: Set<String> = []
    private let session: URLSession

    public init(directory: URL? = nil) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let root = directory ?? caches
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("SongworkElements", isDirectory: true)
        self.directory = root
        self.bySongDirectory = root.appendingPathComponent("bySong", isDirectory: true)
        self.byArtworkDirectory = root.appendingPathComponent("byArtwork", isDirectory: true)
        self.missDirectory = root.appendingPathComponent("miss", isDirectory: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Listenify/2.0 (SongworkElement)",
            "Accept": "application/json,image/*",
        ]
        self.session = URLSession(configuration: configuration)
        for url in [root, bySongDirectory, byArtworkDirectory, missDirectory] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    // MARK: Cache lookup

    /// Cached artwork bytes for a remote artwork URL. Callers use this to show
    /// recovered covers offline and to avoid fetching the same image twice.
    public func cachedData(forArtworkKey key: String) -> Data? {
        guard !key.isEmpty else { return nil }
        let file = artworkFileURL(for: key)
        guard let data = try? Data(contentsOf: file), !data.isEmpty else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return data
    }

    public func cachedFileURL(forArtworkKey key: String) -> URL? {
        guard !key.isEmpty else { return nil }
        let file = artworkFileURL(for: key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    // MARK: Public entry point

    /// Resolves missing artwork for the supplied tracks and returns a mapping
    /// of song id to remote artwork URL. Local tracks are always skipped.
    @discardableResult
    public func songworkFetchElement(for tracks: [LSSongworkTrack]) async -> [String: String] {
        let missing = tracks.filter { track in
            !track.isLocal
                && !track.hasArtwork
                && !track.id.isEmpty
                && !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !missing.isEmpty else { return [:] }

        var resolved: [String: String] = [:]
        var pending: [LSSongworkTrack] = []
        for track in missing {
            if let cachedURL = cachedArtworkURL(forSongID: track.id),
               cachedData(forArtworkKey: cachedURL) != nil {
                resolved[track.id] = cachedURL
            } else if !isRecentMiss(songID: track.id) {
                pending.append(track)
            }
        }
        guard !pending.isEmpty else { return resolved }

        let workerCount = min(4, pending.count)
        var iterator = pending.makeIterator()
        await withTaskGroup(of: (String, String?).self) { group in
            for _ in 0..<workerCount {
                if let track = iterator.next() {
                    group.addTask { [weak self] in
                        guard let self else { return (track.id, nil) }
                        let url = await self.resolve(track)
                        return (track.id, url)
                    }
                }
            }
            while let result = await group.next() {
                if let url = result.1 {
                    resolved[result.0] = url
                }
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        guard let self else { return (next.id, nil) }
                        let url = await self.resolve(next)
                        return (next.id, url)
                    }
                }
            }
        }
        return resolved
    }

    // MARK: Resolution

    private func beginInFlight(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !inFlight.contains(key) else { return false }
        inFlight.insert(key)
        return true
    }

    private func endInFlight(_ key: String) {
        lock.lock()
        inFlight.remove(key)
        lock.unlock()
    }

    private func resolve(_ track: LSSongworkTrack) async -> String? {
        let songKey = cacheKey(track.id)
        guard beginInFlight(songKey) else { return nil }
        defer { endInFlight(songKey) }

        if let cachedURL = cachedArtworkURL(forSongID: track.id),
           cachedData(forArtworkKey: cachedURL) != nil {
            return cachedURL
        }

        guard let artworkURL = await searchArtworkURL(for: track) else {
            markMiss(songID: track.id)
            return nil
        }
        guard let data = await downloadImage(urlString: artworkURL), isValidImage(data) else {
            return nil
        }
        do {
            let file = artworkFileURL(for: artworkURL)
            try FileManager.default.createDirectory(at: byArtworkDirectory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            let meta = CachedSong(artworkURL: artworkURL)
            let metaData = try JSONEncoder().encode(meta)
            try FileManager.default.createDirectory(at: bySongDirectory, withIntermediateDirectories: true)
            try metaData.write(to: metaFileURL(forSongID: track.id), options: .atomic)
            clearMiss(songID: track.id)
            return artworkURL
        } catch {
            return nil
        }
    }

    private func searchArtworkURL(for track: LSSongworkTrack) async -> String? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        let term = "\(track.title) \(track.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "10"),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(iTunesResponse.self, from: data) else {
            return nil
        }
        let candidates = decoded.results.compactMap { candidate -> (iTunesTrack, Double)? in
            guard let title = candidate.trackName,
                  let artist = candidate.artistName,
                  let artwork = candidate.artworkUrl100,
                  !artwork.isEmpty else { return nil }
            let titleScore = Self.titleSimilarity(track.title, title)
            let artistScore = Self.artistSimilarity(track.artist, artist)
            guard titleScore >= 0.8, artistScore >= 0.5 else { return nil }
            var score = titleScore * 2.0 + artistScore * 1.5
            if track.durationSeconds > 0, let millis = candidate.trackTimeMillis {
                let delta = abs(Double(millis) / 1000.0 - track.durationSeconds)
                if delta <= 12 { score += 0.75 } else if delta <= 30 { score += 0.2 }
            }
            if let album = track.album.nonEmpty,
               let candidateAlbum = candidate.collectionName,
               Self.normalized(album) == Self.normalized(candidateAlbum) {
                score += 0.3
            }
            return (candidate, score)
        }
        guard let best = candidates.max(by: { $0.1 < $1.1 }) else { return nil }
        guard let raw = best.0.artworkUrl100 else { return nil }
        return Self.highResolutionArtworkURL(raw)
    }

    private func downloadImage(urlString: String) async -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty else {
            return nil
        }
        return data
    }

    private func isValidImage(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(4))
        let jpeg = bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF
        let png = bytes.count >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
        return jpeg || png
    }

    // MARK: Matching helpers

    static func highResolutionArtworkURL(_ raw: String) -> String {
        if raw.contains("100x100bb") {
            return raw.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        }
        if raw.contains("/100x100") {
            return raw.replacingOccurrences(of: "/100x100", with: "/600x600")
        }
        return raw
    }

    private static let ignoredTokens: Set<String> = [
        "feat", "ft", "featuring", "with", "the", "a", "an", "and", "of",
        "remastered", "remaster", "version", "edit", "explicit", "deluxe",
    ]

    private static func normalized(_ value: String) -> String {
        let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let scalars = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        let tokens = String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .map { String($0).lowercased() }
            .filter { !$0.isEmpty }
        return tokens.joined(separator: " ")
    }

    private static func tokens(_ value: String) -> Set<String> {
        let all = normalized(value).split(separator: " ").map(String.init)
        let filtered = all.filter { !ignoredTokens.contains($0) }
        return Set(filtered.isEmpty ? all : filtered)
    }

    private static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let left = tokens(lhs)
        let right = tokens(rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        if normalized(lhs) == normalized(rhs) { return 1 }
        let intersection = left.intersection(right).count
        let union = left.union(right).count
        let jaccard = Double(intersection) / Double(max(1, union))
        let containment = Double(intersection) / Double(max(1, min(left.count, right.count)))
        let leftJoined = normalized(lhs)
        let rightJoined = normalized(rhs)
        let prefix = leftJoined.hasPrefix(rightJoined) || rightJoined.hasPrefix(leftJoined)
        return max(jaccard, containment * 0.95) + (prefix ? 0.05 : 0)
    }

    private static func titleSimilarity(_ libraryTitle: String, _ candidateTitle: String) -> Double {
        let left = normalized(libraryTitle)
        let right = normalized(candidateTitle)
        if left == right { return 1 }
        let leftTokens = tokens(libraryTitle)
        let rightTokens = tokens(candidateTitle)
        guard !leftTokens.isEmpty, !rightTokens.isEmpty else { return 0 }
        let shared = leftTokens.intersection(rightTokens).count
        let coverage = Double(shared) / Double(max(1, leftTokens.count))
        let candidateCoverage = Double(shared) / Double(max(1, rightTokens.count))
        if leftTokens.isSubset(of: rightTokens), candidateCoverage >= 0.5 { return 0.95 }
        if rightTokens.isSubset(of: leftTokens), coverage >= 0.9 { return 0.9 }
        return max(coverage * 0.9, candidateCoverage * 0.75)
    }

    private static func artistSimilarity(_ libraryArtist: String, _ candidateArtist: String) -> Double {
        let left = normalized(libraryArtist)
        let right = normalized(candidateArtist)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        if left == right { return 1 }
        if right.contains(left) || left.contains(right) { return 0.95 }
        let leftTokens = tokens(libraryArtist)
        let rightTokens = tokens(candidateArtist)
        let shared = leftTokens.intersection(rightTokens).count
        guard shared > 0 else { return 0 }
        return Double(shared) / Double(max(1, min(leftTokens.count, rightTokens.count)))
    }

    // MARK: Disk layout

    private func cacheKey(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func artworkFileURL(for artworkKey: String) -> URL {
        byArtworkDirectory.appendingPathComponent(cacheKey(artworkKey) + ".img")
    }

    private func metaFileURL(forSongID songID: String) -> URL {
        bySongDirectory.appendingPathComponent(cacheKey(songID) + ".json")
    }

    private func missFileURL(forSongID songID: String) -> URL {
        missDirectory.appendingPathComponent(cacheKey(songID) + ".miss")
    }

    private func cachedArtworkURL(forSongID songID: String) -> String? {
        guard let data = try? Data(contentsOf: metaFileURL(forSongID: songID)),
              let meta = try? JSONDecoder().decode(CachedSong.self, from: data),
              !meta.artworkURL.isEmpty else { return nil }
        return meta.artworkURL
    }

    private func isRecentMiss(songID: String) -> Bool {
        let url = missFileURL(forSongID: songID)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
              let date = values.contentModificationDate else { return false }
        return Date().timeIntervalSince(date) < 6 * 60 * 60
    }

    private func markMiss(songID: String) {
        let url = missFileURL(forSongID: songID)
        try? FileManager.default.createDirectory(at: missDirectory, withIntermediateDirectories: true)
        try? Data("miss".utf8).write(to: url, options: .atomic)
    }

    private func clearMiss(songID: String) {
        try? FileManager.default.removeItem(at: missFileURL(forSongID: songID))
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
