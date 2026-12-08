import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Deezer playlists and albums through Deezer's public, key-free API (`api.deezer.com`), which
/// returns the full song list with durations, explicit flags and album titles, page by page.
public final class DeezerProvider: OpenShareProvider {
    public let id: OpenShareProviderID = .deezer
    public let capabilities: OpenShareProviderCapabilities = [.publicPlaylists, .albums, .artwork, .descriptions, .explicitFlags, .summaries, .shortLinks]
    public let authorizationRequirement: OpenShareAuthorizationRequirement = .none

    static let apiHost = "api.deezer.com"
    static let maxResponseBytes = 4 * 1024 * 1024
    static let maxPages = 100

    private let fetcher: OpenSharePublicPageFetcher
    private var service: OpenShareService { OpenShareServiceCatalog.service(for: .deezer)! }

    public init(session: URLSession? = nil) {
        fetcher = OpenSharePublicPageFetcher(session: session)
    }

    public var urlPatterns: [OpenShareURLPattern] {
        [OpenShareURLPattern(hosts: service.allHosts, example: service.example)]
    }

    public func recognize(_ input: String) -> OpenShareLinkRecognition {
        guard case let .success(link) = OpenShareLinkSyntax.parseHTTPS(input, bareHosts: Set(service.hosts)),
              service.owns(host: link.host) else { return .notRecognized }
        if service.isShortLink(host: link.host) { return .shortLink(link.url) }
        return Self.reference(from: link.pathSegments).map { .playlist($0) }
            ?? .rejected(.notAPlaylist(reason: "That Deezer link isn't a playlist or an album."))
    }

    static func reference(from segments: [String]) -> OpenSharePlaylistReference? {
        for (index, segment) in segments.enumerated() where index + 1 < segments.count {
            let id = segments[index + 1]
            guard !id.isEmpty, id.allSatisfy(\.isNumber) else { continue }
            switch segment.lowercased() {
            case "playlist":
                return OpenSharePlaylistReference(provider: .deezer, kind: .playlist, id: id, canonicalURL: URL(string: "https://www.deezer.com/playlist/\(id)"))
            case "album":
                return OpenSharePlaylistReference(provider: .deezer, kind: .album, id: id, canonicalURL: URL(string: "https://www.deezer.com/album/\(id)"))
            default:
                continue
            }
        }
        return nil
    }

    public func summary(for reference: OpenSharePlaylistReference) async throws -> OpenSharePlaylistSummary {
        let root = try await object(at: endpoint(reference))
        return OpenSharePlaylistSummary(
            title: Self.string(root["title"]) ?? "Untitled playlist", description: Self.string(root["description"]),
            source: source(reference, root: root), artwork: Self.artwork(root),
            trackCount: (root["nb_tracks"] as? NSNumber)?.intValue
        )
    }

    public func playlist(
        for reference: OpenSharePlaylistReference, progress: (@Sendable (OpenShareRetrievalProgress) -> Void)?
    ) async throws -> OpenSharePlaylist {
        let root = try await object(at: endpoint(reference))
        let total = (root["nb_tracks"] as? NSNumber)?.intValue
        let albumTitle = reference.kind == .album ? Self.string(root["title"]) : nil
        var items = ((root["tracks"] as? [String: Any])?["data"] as? [[String: Any]]) ?? []
        var next = ((root["tracks"] as? [String: Any])?["next"] as? String).flatMap(URL.init(string:))
        var pages = 0
        while let url = next, pages < Self.maxPages {
            try Task.checkCancellation()
            progress?(OpenShareRetrievalProgress(loadedTracks: items.count, totalTracks: total))
            let page = try await object(at: url)
            items += page["data"] as? [[String: Any]] ?? []
            next = (page["next"] as? String).flatMap(URL.init(string:))
            pages += 1
        }
        let tracks = items.enumerated().compactMap { index, item -> OpenShareTrack? in
            guard let title = Self.string(item["title"]) else { return nil }
            let artist = Self.string((item["artist"] as? [String: Any])?["name"])
            let album = Self.string((item["album"] as? [String: Any])?["title"]) ?? albumTitle
            let seconds = (item["duration"] as? NSNumber)?.int64Value
            let explicit = (item["explicit_lyrics"] as? NSNumber)?.boolValue
            let trackID = (item["id"] as? NSNumber).map { "\($0)" }
            return OpenShareTrack(
                id: "deezer:\(trackID ?? "\(index)")", title: title, artists: artist.map { [OpenShareArtist(name: $0)] } ?? [],
                album: album.map { OpenShareAlbum(title: $0) }, durationMs: seconds.flatMap { $0 > 0 ? $0 * 1000 : nil },
                isrc: Self.string(item["isrc"]), sourceID: trackID, sourceURL: Self.string(item["link"]).flatMap(URL.init(string:)),
                isExplicit: explicit, recordingVersion: explicit == true ? [.explicit] : nil, position: index,
                identifiers: trackID.map { [OpenShareIdentifier(provider: .deezer, value: $0)] }
            )
        }
        guard !tracks.isEmpty else { throw OpenShareError.notFound("Songs in this Deezer playlist") }
        progress?(OpenShareRetrievalProgress(loadedTracks: tracks.count, totalTracks: total))
        return OpenSharePlaylist(
            id: "deezer:\(reference.kind.rawValue):\(reference.id)", title: Self.string(root["title"]) ?? "Untitled playlist",
            description: Self.string(root["description"]), source: source(reference, root: root), artwork: Self.artwork(root), tracks: tracks
        )
    }

    private func endpoint(_ reference: OpenSharePlaylistReference) throws -> URL {
        guard reference.provider == .deezer, reference.id.allSatisfy(\.isNumber), !reference.id.isEmpty,
              let url = URL(string: "https://\(Self.apiHost)/\(reference.kind == .album ? "album" : "playlist")/\(reference.id)") else {
            throw OpenShareError.invalidURL(reason: "That Deezer link is incomplete.")
        }
        return url
    }

    private func object(at url: URL) async throws -> [String: Any] {
        guard OpenShareLinkSyntax.normalizedHost(url) == Self.apiHost else {
            throw OpenShareError.invalidURL(reason: "Deezer pointed to an unexpected address, so it wasn't followed.")
        }
        let data = try await fetcher.data(for: url, maxBytes: Self.maxResponseBytes, headers: ["Accept": "application/json"])
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OpenShareError.unsupportedFormat("Deezer sent a reply Open Share couldn't read.")
        }
        if let error = object["error"] as? [String: Any] {
            let code = (error["code"] as? NSNumber)?.intValue
            if code == 800 { throw OpenShareError.notFound("This Deezer playlist") }
            if code == 4 { throw OpenShareError.rateLimited(retryAfterSeconds: 5) }
            throw OpenShareError.privateOrInaccessible("This Deezer playlist")
        }
        return object
    }

    private func source(_ reference: OpenSharePlaylistReference, root: [String: Any]) -> OpenShareSource {
        OpenShareSource(
            provider: .deezer, playlistID: reference.id, url: reference.canonicalURL,
            ownerName: Self.string((root["creator"] as? [String: Any])?["name"]) ?? Self.string((root["artist"] as? [String: Any])?["name"])
        )
    }

    static func artwork(_ root: [String: Any]) -> OpenShareArtwork? {
        (string(root["picture_xl"]) ?? string(root["cover_xl"]) ?? string(root["picture_big"]) ?? string(root["cover_big"]))
            .flatMap(URL.init(string:)).filter { $0.scheme == "https" }.map { OpenShareArtwork(url: $0) }
    }

    static func string(_ value: Any?) -> String? {
        (value as? String).flatMap { OpenShareProviderText.clean($0) }
    }
}

private extension Optional where Wrapped == URL {
    func filter(_ predicate: (URL) -> Bool) -> URL? { flatMap { predicate($0) ? $0 : nil } }
}
