import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// YouTube and YouTube Music playlists, read from the public playlist page's own data
/// (`ytInitialData`). YouTube Music links use the same playlist identifiers, so both read the
/// same page. Mixes ("RD…") are generated per listener and are refused rather than guessed.
public final class YouTubePlaylistProvider: OpenShareProvider {
    public let id: OpenShareProviderID
    public let capabilities: OpenShareProviderCapabilities = [.publicPlaylists, .artwork, .descriptions, .summaries, .shortLinks]
    public let authorizationRequirement: OpenShareAuthorizationRequirement = .none

    static let maxPageBytes = 6 * 1024 * 1024
    private let fetcher: OpenSharePublicPageFetcher

    public init(music: Bool = false, session: URLSession? = nil) {
        id = music ? .youTubeMusic : .youTube
        fetcher = OpenSharePublicPageFetcher(session: session)
    }

    private var service: OpenShareService { OpenShareServiceCatalog.service(for: id)! }

    public var urlPatterns: [OpenShareURLPattern] {
        [OpenShareURLPattern(hosts: service.allHosts + ["www.youtube.com"], example: service.example)]
    }

    public func recognize(_ input: String) -> OpenShareLinkRecognition {
        guard case let .success(link) = OpenShareLinkSyntax.parseHTTPS(input, bareHosts: Set(service.hosts)),
              service.owns(host: link.host) else { return .notRecognized }
        guard let list = link.queryItems.first(where: { $0.name == "list" })?.value, Self.isPlaylistID(list) else {
            if service.isShortLink(host: link.host) { return .notRecognized }
            return .rejected(.notAPlaylist(reason: "That \(service.name) link isn't a playlist. Open the playlist and share its link."))
        }
        if list.hasPrefix("RD") {
            return .rejected(.notAPlaylist(reason: "\(service.name) Mixes are made for each listener and can't be shared. Save the songs to a playlist and share that."))
        }
        let canonical = URL(string: "https://\(id == .youTubeMusic ? "music.youtube.com" : "www.youtube.com")/playlist?list=\(list)")
        return .playlist(OpenSharePlaylistReference(provider: id, kind: .playlist, id: list, canonicalURL: canonical))
    }

    static func isPlaylistID(_ id: String) -> Bool {
        id.count >= 10 && id.count <= 64 && id.unicodeScalars.allSatisfy {
            OpenShareLinkSyntax.isASCIILetter($0) || OpenShareLinkSyntax.isASCIIDigit($0) || $0 == "-" || $0 == "_"
        }
    }

    public func summary(for reference: OpenSharePlaylistReference) async throws -> OpenSharePlaylistSummary {
        let page = try await read(reference)
        return OpenSharePlaylistSummary(
            title: page.title, description: page.description, source: source(reference),
            artwork: page.artwork, trackCount: page.total ?? page.tracks.count
        )
    }

    public func playlist(
        for reference: OpenSharePlaylistReference, progress: (@Sendable (OpenShareRetrievalProgress) -> Void)?
    ) async throws -> OpenSharePlaylist {
        let page = try await read(reference)
        guard !page.tracks.isEmpty else { throw OpenShareError.notFound("Songs in this playlist") }
        progress?(OpenShareRetrievalProgress(loadedTracks: page.tracks.count, totalTracks: page.total))
        var metadata: OpenShareMetadata?
        if let total = page.total, total > page.tracks.count { metadata = ["expectedTotal": .number(Double(total))] }
        return OpenSharePlaylist(
            id: "\(id.rawValue):playlist:\(reference.id)", title: page.title, description: page.description,
            source: source(reference), artwork: page.artwork, tracks: page.tracks, metadata: metadata
        )
    }

    private func source(_ reference: OpenSharePlaylistReference) -> OpenShareSource {
        OpenShareSource(provider: id, playlistID: reference.id, url: reference.canonicalURL)
    }

    struct Page {
        var title: String
        var description: String?
        var artwork: OpenShareArtwork?
        var tracks: [OpenShareTrack]
        var total: Int?
    }

    private func read(_ reference: OpenSharePlaylistReference) async throws -> Page {
        guard Self.isPlaylistID(reference.id), let url = URL(string: "https://www.youtube.com/playlist?list=\(reference.id)&hl=en") else {
            throw OpenShareError.invalidURL(reason: "That playlist link is incomplete.")
        }
        let data = try await fetcher.data(for: url, maxBytes: Self.maxPageBytes, headers: ["Accept-Language": "en-US,en;q=0.8", "Cookie": "CONSENT=YES+1"])
        guard let html = String(data: data, encoding: .utf8) else { throw Self.unreadable }
        return try Self.parse(html, provider: id, baseURL: url)
    }

    static let unreadable = OpenShareError.unsupportedFormat("YouTube changed the way its playlist pages are written, so this link can't be read. Import a playlist file instead.")

    static func parse(_ html: String, provider: OpenShareProviderID, baseURL: URL) throws -> Page {
        let page = OpenShareWebPageParser.parse(html, baseURL: baseURL)
        guard let json = initialData(html) else {
            if html.contains("This playlist is private") || html.contains("playlist does not exist") {
                throw OpenShareError.privateOrInaccessible("This playlist")
            }
            throw unreadable
        }
        var renderers: [[String: Any]] = []
        collect("playlistVideoRenderer", in: json, into: &renderers)
        var entries = renderers.compactMap { renderer -> Entry? in
            guard let title = text(renderer["title"]), let videoID = renderer["videoId"] as? String else { return nil }
            return Entry(videoID: videoID, title: title, channel: text(renderer["shortBylineText"]),
                         seconds: (renderer["lengthSeconds"] as? String).flatMap { Int64($0) })
        }
        if entries.isEmpty {
            var lockups: [[String: Any]] = []
            collect("lockupViewModel", in: json, into: &lockups)
            entries = lockups.compactMap(lockupEntry)
        }
        let tracks = entries.enumerated().map { index, entry -> OpenShareTrack in
            let (title, artist) = split(title: entry.title, channel: entry.channel)
            return OpenShareTrack(
                id: "\(provider.rawValue):\(entry.videoID)", title: title, artists: artist.map { [OpenShareArtist(name: $0)] } ?? [],
                durationMs: entry.seconds.map { $0 * 1000 }, sourceID: entry.videoID,
                sourceURL: URL(string: "https://www.youtube.com/watch?v=\(entry.videoID)"), position: index,
                identifiers: [OpenShareIdentifier(provider: .youTube, value: entry.videoID)]
            )
        }
        var totals: [[String: Any]] = []
        collect("playlistSidebarPrimaryInfoRenderer", in: json, into: &totals)
        let statText = totals.first.flatMap { ($0["stats"] as? [Any])?.compactMap(text).first }
        let total = statText.flatMap { Int($0.filter(\.isNumber)) }
        let title = page.title.map { $0.hasSuffix(" - YouTube") ? String($0.dropLast(10)) : $0 } ?? "YouTube playlist"
        return Page(title: title, description: page.description, artwork: page.artworkURL.map { OpenShareArtwork(url: $0) }, tracks: tracks, total: total)
    }

    struct Entry {
        var videoID: String
        var title: String
        var channel: String?
        var seconds: Int64?
    }

    /// The current playlist layout: one `lockupViewModel` per video, with the title, the channel
    /// as the first metadata part and the duration as the thumbnail badge.
    static func lockupEntry(_ lockup: [String: Any]) -> Entry? {
        guard (lockup["contentType"] as? String) == "LOCKUP_CONTENT_TYPE_VIDEO", let videoID = lockup["contentId"] as? String,
              let metadata = (lockup["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any],
              let title = ((metadata["title"] as? [String: Any])?["content"] as? String).flatMap({ OpenShareProviderText.clean($0) }) else { return nil }
        let rows = ((metadata["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any])?["metadataRows"] as? [[String: Any]]
        let channel = ((rows?.first?["metadataParts"] as? [[String: Any]])?.first?["text"] as? [String: Any])?["content"] as? String
        var badges: [[String: Any]] = []
        collect("thumbnailBadgeViewModel", in: lockup["contentImage"] ?? [:], into: &badges)
        let seconds = badges.lazy.compactMap { ($0["text"] as? String).flatMap(clockSeconds) }.first
        return Entry(videoID: videoID, title: title, channel: channel.flatMap { OpenShareProviderText.clean($0) }, seconds: seconds)
    }

    static func clockSeconds(_ text: String) -> Int64? {
        let parts = text.split(separator: ":").map { Int64($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// "Artist - Topic" channels carry the artist and a clean title. A title with a dash names its
    /// artist on whichever side matches the channel ("Song - Artist" or "Artist - Song"), and
    /// "Artist - Song" when neither side does; a plain title is credited to its channel.
    static func split(title: String, channel: String?) -> (String, String?) {
        if let channel, channel.hasSuffix(" - Topic") { return (title, String(channel.dropLast(8))) }
        let channelKey = channel.map(channelKey)
        for separator in [" - ", " – ", " — "] {
            if let range = title.range(of: separator) {
                let left = title[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let right = title[range.upperBound...].trimmingCharacters(in: .whitespaces)
                guard !left.isEmpty, !right.isEmpty else { continue }
                if let channelKey, !channelKey.isEmpty, !Self.channelKey(left).contains(channelKey), Self.channelKey(right).contains(channelKey) {
                    return (left, right)
                }
                return (right, left)
            }
        }
        return (title, channel)
    }

    private static func channelKey(_ text: String) -> String {
        var key = text.lowercased()
        for noise in ["vevo", "official", "music", " - topic"] { key = key.replacingOccurrences(of: noise, with: "") }
        return key.filter { $0.isLetter || $0.isNumber }
    }

    static func text(_ value: Any?) -> String? {
        guard let object = value as? [String: Any] else { return nil }
        if let simple = object["simpleText"] as? String { return OpenShareProviderText.clean(simple) }
        let runs = (object["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
        return runs.flatMap { OpenShareProviderText.clean($0) }
    }

    static func collect(_ key: String, in value: Any, into result: inout [[String: Any]]) {
        if let object = value as? [String: Any] {
            if let found = object[key] as? [String: Any] { result.append(found) }
            for (name, child) in object where name != key { collect(key, in: child, into: &result) }
        } else if let list = value as? [Any] {
            for child in list { collect(key, in: child, into: &result) }
        }
    }

    /// The JSON object assigned to `ytInitialData`, cut out by matching braces outside strings.
    static func initialData(_ html: String) -> Any? {
        guard let marker = html.range(of: "ytInitialData") else { return nil }
        let bytes = Array(html.utf8[marker.upperBound...].prefix(maxPageBytes))
        guard let start = bytes.firstIndex(of: UInt8(ascii: "{")) else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        for index in start..<bytes.count {
            let byte = bytes[index]
            if inString {
                if escaped { escaped = false } else if byte == UInt8(ascii: "\\") { escaped = true } else if byte == UInt8(ascii: "\"") { inString = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "{"): depth += 1
            case UInt8(ascii: "}"):
                depth -= 1
                if depth == 0 {
                    return try? JSONSerialization.jsonObject(with: Data(bytes[start...index]))
                }
            default: break
            }
        }
        return nil
    }
}
