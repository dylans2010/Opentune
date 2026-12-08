import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Reads a playlist or album from any music service's public share page.
///
/// One instance serves one catalogued service (`OpenShareServiceCatalog`), and `generic()` serves
/// every other host. The songs come only from what the page itself publishes — schema.org JSON-LD,
/// microdata, or the `music:song` links services add for link previews (each followed on the same
/// host). A page that publishes no song list is reported as such; nothing is guessed.
public final class OpenShareWebPlaylistProvider: OpenShareProvider {
    public let id: OpenShareProviderID
    public let service: OpenShareService?
    public let capabilities: OpenShareProviderCapabilities = [.publicPlaylists, .albums, .artwork, .descriptions, .summaries, .shortLinks]
    public let authorizationRequirement: OpenShareAuthorizationRequirement = .none

    static let maxPageBytes = 4 * 1024 * 1024
    static let maxSongPages = 200
    static let songPageConcurrency = 4

    private let fetcher: OpenSharePublicPageFetcher

    public init(service: OpenShareService, session: URLSession? = nil) {
        id = service.id
        self.service = service
        fetcher = OpenSharePublicPageFetcher(session: session)
    }

    private init(session: URLSession?) {
        id = .web
        service = nil
        fetcher = OpenSharePublicPageFetcher(session: session)
    }

    /// The fallback for every host Open Share doesn't know by name.
    public static func generic(session: URLSession? = nil) -> OpenShareWebPlaylistProvider {
        OpenShareWebPlaylistProvider(session: session)
    }

    public var displayName: String { service?.name ?? "Web Link" }

    public var urlPatterns: [OpenShareURLPattern] {
        guard let service else { return [] }
        return [OpenShareURLPattern(hosts: service.allHosts, example: service.example)]
    }

    static let blockedHostSuffixes = ["localhost", ".local", ".localhost", ".internal", ".lan", ".home.arpa", ".intranet", ".corp", ".test", ".invalid"]

    static func isPrivateHost(_ host: String) -> Bool {
        let host = host.lowercased()
        return blockedHostSuffixes.contains { $0.hasPrefix(".") ? host.hasSuffix($0) : host == $0 } || !host.contains(".")
    }

    public func recognize(_ input: String) -> OpenShareLinkRecognition {
        let bare = Set(service?.hosts ?? [])
        guard case let .success(link) = OpenShareLinkSyntax.parseHTTPS(input, bareHosts: bare) else { return .notRecognized }
        if let service {
            guard service.owns(host: link.host) else { return .notRecognized }
            if service.isShortLink(host: link.host) { return .shortLink(link.url) }
        } else {
            guard OpenShareServiceCatalog.service(forHost: link.host) == nil else { return .notRecognized }
            guard !Self.isPrivateHost(link.host) else {
                return .rejected(.invalidURL(reason: "Links to private or local network addresses aren't opened."))
            }
        }
        guard !link.pathSegments.isEmpty || !link.queryItems.isEmpty else {
            return .rejected(.notAPlaylist(reason: "That's the \(displayName) home page. Open the playlist or album and share its link."))
        }
        let canonical = OpenSharePlaylistResolver.strippingTracking(link.url)
        let lowered = link.pathSegments.map { $0.lowercased() }
        let kind: OpenSharePlaylistReference.Kind = lowered.contains { $0 == "album" || $0 == "albums" || $0 == "release" } ? .album : .playlist
        return .playlist(OpenSharePlaylistReference(provider: id, kind: kind, id: canonical.absoluteString, storefront: link.host, canonicalURL: canonical))
    }

    public func summary(for reference: OpenSharePlaylistReference) async throws -> OpenSharePlaylistSummary {
        let (page, url) = try await page(for: reference)
        let count = page.tracks.isEmpty ? (page.declaredTrackCount ?? (page.songURLs.isEmpty ? nil : page.songURLs.count)) : page.tracks.count
        guard count != nil || page.single != nil else { throw noSongs }
        return OpenSharePlaylistSummary(
            title: page.title ?? "Untitled playlist", description: page.description,
            source: source(reference, url: url), artwork: page.artworkURL.map { OpenShareArtwork(url: $0) }, trackCount: count ?? 1
        )
    }

    public func playlist(
        for reference: OpenSharePlaylistReference, progress: (@Sendable (OpenShareRetrievalProgress) -> Void)?
    ) async throws -> OpenSharePlaylist {
        let (page, url) = try await page(for: reference)
        var webTracks = page.tracks
        if webTracks.isEmpty, !page.songURLs.isEmpty {
            webTracks = try await songPages(Array(page.songURLs.prefix(Self.maxSongPages)), host: url.host ?? "", progress: progress)
        }
        if webTracks.isEmpty, let single = page.single { webTracks = [single] }
        guard !webTracks.isEmpty else { throw noSongs }
        let tracks = webTracks.enumerated().map { index, track in
            OpenShareTrack(
                id: "\(id.rawValue):web:\(index)", title: track.title, artists: track.artists.map { OpenShareArtist(name: $0) },
                album: track.album.map { OpenShareAlbum(title: $0) }, durationMs: track.durationMs, isrc: track.isrc,
                sourceURL: track.url, isExplicit: track.isExplicit, position: index
            )
        }
        progress?(OpenShareRetrievalProgress(loadedTracks: tracks.count, totalTracks: page.declaredTrackCount ?? tracks.count))
        var metadata: OpenShareMetadata?
        if let total = page.declaredTrackCount, total > tracks.count {
            metadata = ["expectedTotal": .number(Double(total))]
        }
        return OpenSharePlaylist(
            id: "\(id.rawValue):\(reference.kind.rawValue):\(reference.id)", title: page.title ?? "Untitled playlist",
            description: page.description, source: source(reference, url: url),
            artwork: page.artworkURL.map { OpenShareArtwork(url: $0) }, tracks: tracks, metadata: metadata
        )
    }

    private var noSongs: OpenShareError {
        .unsupportedFormat(
            "\(displayName) doesn't publish this playlist's songs on its share page, so it can't be read from the link. Export it as a file from \(displayName), or paste its track list, and import that instead."
        )
    }

    private func source(_ reference: OpenSharePlaylistReference, url: URL) -> OpenShareSource {
        OpenShareSource(provider: id, playlistID: reference.id, url: url, ownerName: service == nil ? url.host : nil)
    }

    private func page(for reference: OpenSharePlaylistReference) async throws -> (OpenShareWebPage, URL) {
        guard reference.provider == id, let url = reference.canonicalURL ?? URL(string: reference.id) else {
            throw OpenShareError.invalidURL(reason: "That \(displayName) link isn't complete.")
        }
        let data = try await fetcher.data(for: url, maxBytes: Self.maxPageBytes, headers: ["Accept": "text/html,application/xhtml+xml", "Accept-Language": "en"])
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw noSongs }
        return (OpenShareWebPageParser.parse(html, baseURL: url), url)
    }

    private func songPages(
        _ urls: [URL], host: String, progress: (@Sendable (OpenShareRetrievalProgress) -> Void)?
    ) async throws -> [OpenShareWebTrack] {
        let sameHost = urls.filter { $0.host?.lowercased() == host.lowercased() || service?.owns(host: $0.host ?? "") == true }
        var results = [OpenShareWebTrack?](repeating: nil, count: sameHost.count)
        let fetcher = fetcher
        try await withThrowingTaskGroup(of: (Int, OpenShareWebTrack?).self) { group in
            var next = 0
            var loaded = 0
            func add() {
                guard next < sameHost.count else { return }
                let index = next
                let url = sameHost[index]
                next += 1
                group.addTask {
                    guard let data = try? await fetcher.data(for: url, maxBytes: Self.maxPageBytes),
                          let html = String(data: data, encoding: .utf8) else { return (index, nil) }
                    let page = OpenShareWebPageParser.parse(html, baseURL: url)
                    if let single = page.single { return (index, single) }
                    guard let title = page.title else { return (index, nil) }
                    let split = OpenShareWebPageParser.splitTitle(title, siteName: page.siteName)
                    return (index, OpenShareWebTrack(title: split.title, artists: split.artist.map { [$0] } ?? [], url: url))
                }
            }
            for _ in 0..<Self.songPageConcurrency { add() }
            while let (index, track) = try await group.next() {
                try Task.checkCancellation()
                results[index] = track
                loaded += 1
                progress?(OpenShareRetrievalProgress(loadedTracks: loaded, totalTracks: sameHost.count))
                add()
            }
        }
        return results.compactMap { $0 }
    }
}
