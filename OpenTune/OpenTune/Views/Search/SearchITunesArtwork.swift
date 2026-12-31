import OpenTuneCore
import SwiftUI

enum SearchITunesArtworkKind: String, Hashable, Sendable {
    case song
    case album
    case artist
    case playlist
}

/// One artwork lookup against the public iTunes Search API. Every Search view
/// uses this instead of the catalogue's own thumbnail URLs.
struct SearchITunesArtworkRequest: Hashable, Sendable {
    let kind: SearchITunesArtworkKind
    let title: String
    let artist: String
    let country: String
    /// Provider image used while the cover lookup runs and as the final
    /// fallback when every cover source has no match.
    let fallbackURL: String?

    init(
        kind: SearchITunesArtworkKind,
        title: String,
        artist: String,
        country: String? = nil,
        fallbackURL: String? = nil
    ) {
        self.kind = kind
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.country = (country ?? Locale.current.region?.identifier ?? "US").uppercased()
        self.fallbackURL = fallbackURL
    }

    var cacheKey: String {
        [kind.rawValue, title.lowercased(), artist.lowercased(), country].joined(separator: "|")
    }
}

extension SearchEntity {
    /// The cover lookup for this entity, or nil for kinds that have no cover
    /// (radio stations, metadata records).
    var itunesArtworkRequest: SearchITunesArtworkRequest? {
        let providerImage: String? = {
            guard let artworkURL, !artworkURL.isEmpty else { return nil }
            if kind == .artist { return artworkURL }
            return ArtistArtworkRegistry.isArtistArtwork(artworkURL) ? nil : artworkURL
        }()
        switch kind {
        case .song:
            return SearchITunesArtworkRequest(kind: .song, title: title, artist: artistName, fallbackURL: providerImage)
        case .album:
            return SearchITunesArtworkRequest(kind: .album, title: albumName ?? title, artist: artistName, fallbackURL: providerImage)
        case .artist:
            return SearchITunesArtworkRequest(kind: .artist, title: title, artist: title, fallbackURL: providerImage)
        case .playlist:
            return SearchITunesArtworkRequest(kind: .playlist, title: title, artist: artistName, fallbackURL: providerImage)
        case .radioStation, .musicMetadata:
            return nil
        }
    }
}

/// Resolves search covers from several public sources so a missing iTunes
/// match never leaves a placeholder:
/// 1. iTunes Search API (best title and artist match)
/// 2. Deezer Search API (song, album, artist and playlist images)
/// 3. MusicBrainz release search + Cover Art Archive front cover
/// 4. The provider image passed in `fallbackURL`
/// Results are cached in memory and on disk; misses expire so they can retry.
actor SearchITunesArtworkStore {
    static let shared = SearchITunesArtworkStore()

    private var cache: [String: String] = [:]
    private var missingUntil: [String: Date] = [:]
    private var inflight: [String: Task<String?, Never>] = [:]
    private var didLoadDisk = false
    private static let missTTL: TimeInterval = 600
    private static let diskURL: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("search-artwork-urls.json")
    }()

    func cachedURL(for request: SearchITunesArtworkRequest) -> String? {
        loadDiskIfNeeded()
        return cache[request.cacheKey]
    }

    func resolve(_ request: SearchITunesArtworkRequest) async -> String? {
        loadDiskIfNeeded()
        let key = request.cacheKey
        if let cached = cache[key] { return cached }
        if let until = missingUntil[key], until > Date() {
            return request.fallbackURL
        }
        if let task = inflight[key] {
            if let value = await task.value { return value }
            return request.fallbackURL
        }
        let task = Task { await Self.fetchURL(for: request) }
        inflight[key] = task
        let value = await task.value
        inflight[key] = nil
        if let value {
            cache[key] = value
            missingUntil.removeValue(forKey: key)
            persist()
            return value
        }
        missingUntil[key] = Date().addingTimeInterval(Self.missTTL)
        return request.fallbackURL
    }

    /// Warms covers for the results a Search screen is about to show so the
    /// images appear with the rows instead of after a delay.
    func prewarm(_ requests: [SearchITunesArtworkRequest]) async {
        guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
        var unique: [SearchITunesArtworkRequest] = []
        var seen = Set<String>()
        for request in requests where !request.title.isEmpty {
            if seen.insert(request.cacheKey).inserted { unique.append(request) }
            if unique.count >= 16 { break }
        }
        guard !unique.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for request in unique {
                group.addTask {
                    _ = await self.resolve(request)
                }
            }
        }
    }

    private func loadDiskIfNeeded() {
        guard !didLoadDisk else { return }
        didLoadDisk = true
        guard let data = try? Data(contentsOf: Self.diskURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        for (key, value) in decoded where cache[key] == nil {
            cache[key] = value
        }
    }

    private func persist() {
        let snapshot = cache
        let url = Self.diskURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func fetchURL(for request: SearchITunesArtworkRequest) async -> String? {
        guard !request.title.isEmpty else { return nil }
        if let primary = await raceProviders(for: request) { return primary }
        if request.kind != .artist, let archive = await coverArtArchiveURL(for: request) {
            return archive
        }
        return nil
    }

    /// Runs iTunes and Deezer at the same time and takes the first image
    /// that arrives. Both sources filter by title and artist before matching.
    private static func raceProviders(for request: SearchITunesArtworkRequest) async -> String? {
        await withTaskGroup(of: String?.self, returning: String?.self) { group in
            group.addTask { await lookupITunes(request) }
            group.addTask { await lookupDeezer(request) }
            while let candidate = await group.next() {
                if let url = candidate {
                    group.cancelAll()
                    return url
                }
            }
            return nil
        }
    }

    private static func lookupITunes(_ request: SearchITunesArtworkRequest) async -> String? {
        if request.kind == .artist {
            // Only an iTunes artist portrait is allowed here. Never fall back
            // to an album cover, which would show the wrong kind of image.
            return await lookup(request, entity: "musicArtist", titleKey: nil)
        }
        let entity: String
        let titleKey: String
        switch request.kind {
        case .song, .playlist:
            entity = "song"
            titleKey = "trackName"
        case .album:
            entity = "album"
            titleKey = "collectionName"
        case .artist:
            entity = "musicArtist"
            titleKey = "artistName"
        }
        return await lookup(request, entity: entity, titleKey: titleKey)
    }

    private static func lookupDeezer(_ request: SearchITunesArtworkRequest) async -> String? {
        let wantedTitle = normalized(request.title)
        let wantedArtist = normalized(request.artist)
        guard !wantedTitle.isEmpty else { return nil }
        let term: String
        let endpoint: String
        switch request.kind {
        case .artist:
            term = request.title
            endpoint = "https://api.deezer.com/search/artist"
        case .album:
            term = [request.title, request.artist].filter { !$0.isEmpty }.joined(separator: " ")
            endpoint = "https://api.deezer.com/search/album"
        case .playlist:
            term = [request.title, request.artist].filter { !$0.isEmpty }.joined(separator: " ")
            endpoint = "https://api.deezer.com/search/playlist"
        case .song:
            term = [request.title, request.artist].filter { !$0.isEmpty }.joined(separator: " ")
            endpoint = "https://api.deezer.com/search"
        }
        var components = URLComponents(string: endpoint)
        components?.queryItems = [
            URLQueryItem(name: "q", value: term),
            URLQueryItem(name: "limit", value: "6"),
        ]
        guard let url = components?.url else { return nil }
        var urlRequest = URLRequest(url: url, timeoutInterval: 5)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: urlRequest),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["data"] as? [[String: Any]] else {
            return nil
        }
        var best: (score: Int, url: String)?
        for result in results {
            var rawURL: String?
            var candidateTitle = ""
            var candidateArtist = ""
            switch request.kind {
            case .artist:
                candidateTitle = (result["name"] as? String) ?? ""
                rawURL = (result["picture_xl"] as? String) ?? (result["picture_big"] as? String)
            case .playlist:
                candidateTitle = (result["title"] as? String) ?? ""
                candidateArtist = ((result["user"] as? [String: Any])?["name"] as? String) ?? ""
                rawURL = (result["picture_xl"] as? String) ?? (result["picture_big"] as? String)
            case .album:
                candidateTitle = (result["title"] as? String) ?? ""
                candidateArtist = ((result["artist"] as? [String: Any])?["name"] as? String) ?? ""
                rawURL = (result["cover_xl"] as? String) ?? (result["cover_big"] as? String)
            case .song:
                candidateTitle = (result["title"] as? String) ?? ""
                candidateArtist = ((result["artist"] as? [String: Any])?["name"] as? String) ?? ""
                let album = result["album"] as? [String: Any]
                rawURL = (album?["cover_xl"] as? String) ?? (album?["cover_big"] as? String)
            }
            guard let raw = rawURL, let artwork = validHTTPS(raw) else { continue }
            let candidateNormalizedTitle = normalized(candidateTitle)
            guard !candidateNormalizedTitle.isEmpty else { continue }
            var score = 0
            if candidateNormalizedTitle == wantedTitle {
                score += 3
            } else if candidateNormalizedTitle.contains(wantedTitle) || wantedTitle.contains(candidateNormalizedTitle) {
                score += 1
            } else {
                continue
            }
            if request.kind != .artist, !wantedArtist.isEmpty, !candidateArtist.isEmpty {
                let candidateNormalizedArtist = normalized(candidateArtist)
                if candidateNormalizedArtist == wantedArtist {
                    score += 2
                } else if candidateNormalizedArtist.contains(wantedArtist) || wantedArtist.contains(candidateNormalizedArtist) {
                    score += 1
                } else {
                    continue
                }
            }
            if best == nil || score > (best?.score ?? 0) {
                best = (score, artwork)
            }
        }
        guard let match = best?.url else { return nil }
        if request.kind != .artist, ArtistArtworkRegistry.isArtistArtwork(match) { return nil }
        return match
    }

    /// Last cover source: MusicBrainz release search and the Cover Art Archive
    /// front image. Only used for songs, albums and playlists.
    private static func coverArtArchiveURL(for request: SearchITunesArtworkRequest) async -> String? {
        let title = request.title.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let artist = request.artist.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        var query = "release:\"\(title)\""
        if !artist.isEmpty { query += " AND artist:\"\(artist)\"" }
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release/")
        components?.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "3"),
        ]
        guard let url = components?.url else { return nil }
        var urlRequest = URLRequest(url: url, timeoutInterval: 5)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("Listenify/1.0 (https://listenify.app)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: urlRequest),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let releases = root["releases"] as? [[String: Any]] else {
            return nil
        }
        for release in releases.prefix(3) {
            guard let id = release["id"] as? String, !id.isEmpty,
                  let artURL = URL(string: "https://coverartarchive.org/release/\(id)") else { continue }
            var artRequest = URLRequest(url: artURL, timeoutInterval: 4)
            artRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            artRequest.setValue("Listenify/1.0 (https://listenify.app)", forHTTPHeaderField: "User-Agent")
            guard let (artData, artResponse) = try? await OpenTuneNetwork.apiSession.data(for: artRequest),
                  (artResponse as? HTTPURLResponse)?.statusCode == 200,
                  let artRoot = try? JSONSerialization.jsonObject(with: artData) as? [String: Any],
                  let images = artRoot["images"] as? [[String: Any]] else { continue }
            let front = images.filter { ($0["front"] as? Bool) == true }
            let ordered = front + images.filter { ($0["front"] as? Bool) != true }
            for image in ordered {
                let thumbnails = image["thumbnails"] as? [String: Any]
                let raw = (thumbnails?["large"] as? String)
                    ?? (thumbnails?["500"] as? String)
                    ?? (image["image"] as? String)
                if let raw, let valid = validHTTPS(raw), !ArtistArtworkRegistry.isArtistArtwork(valid) {
                    return valid
                }
            }
        }
        return nil
    }

    private static func validHTTPS(_ raw: String) -> String? {
        let value = raw.replacingOccurrences(of: "http://", with: "https://")
        guard let url = URL(string: value), url.scheme?.lowercased() == "https" else { return nil }
        return value
    }

    private static func lookup(
        _ request: SearchITunesArtworkRequest,
        entity: String,
        titleKey: String?
    ) async -> String? {
        let term = [request.title, request.artist]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "country", value: request.country),
        ]
        guard let url = components?.url else { return nil }
        var urlRequest = URLRequest(url: url, timeoutInterval: 8)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: urlRequest),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return nil
        }

        let wantedTitle = normalized(request.title)
        let wantedArtist = normalized(request.artist)
        var best: (score: Int, url: String)?
        for result in results {
            guard let raw = result["artworkUrl100"] as? String,
                  let artwork = upgradedArtworkURL(raw) else { continue }
            var score = 0
            if let titleKey, let candidateTitle = (result[titleKey] as? String).map(normalized) {
                if !wantedTitle.isEmpty {
                    if candidateTitle == wantedTitle { score += 3 }
                    else if candidateTitle.contains(wantedTitle) || wantedTitle.contains(candidateTitle) { score += 1 }
                    else { continue }
                }
            }
            if !wantedArtist.isEmpty, let candidateArtist = (result["artistName"] as? String).map(normalized) {
                if candidateArtist == wantedArtist { score += 2 }
                else if candidateArtist.contains(wantedArtist) || wantedArtist.contains(candidateArtist) { score += 1 }
                else if request.kind != .artist { continue }
            }
            if best == nil || score > (best?.score ?? 0) {
                best = (score, artwork)
            }
        }
        guard let match = best?.url else { return nil }
        if request.kind != .artist, ArtistArtworkRegistry.isArtistArtwork(match) { return nil }
        return match
    }

    private static func upgradedArtworkURL(_ raw: String) -> String? {
        let upgraded = raw.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        guard let url = URL(string: upgraded), url.scheme?.lowercased() == "https" else { return nil }
        return upgraded
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }
}

/// Square cover made only from iTunes-resolved song artwork. Used for mixes,
/// playlists and saved collections in Search, where the source songs exist but
/// their provider thumbnails must not be shown.
struct SearchITunesMixCover: View {
    let songs: [Song]
    var corner: CGFloat = AppRadius.sm

    private var tiles: [SearchITunesArtworkRequest?] {
        let unique = songs.reduce(into: [Song]()) { result, song in
            guard !result.contains(where: { $0.videoId == song.videoId }) else { return }
            result.append(song)
        }
        return (0..<4).map { index in
            guard index < unique.count else { return nil }
            let song = unique[index]
            let title = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            return SearchITunesArtworkRequest(kind: .song, title: title, artist: artist)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let cell = side / 2
            let tiles = tiles
            ZStack {
                AppTheme.card
                VStack(spacing: 0) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<2, id: \.self) { column in
                                tile(tiles[row * 2 + column], side: cell)
                            }
                        }
                    }
                }
                if tiles.allSatisfy({ $0 == nil }) {
                    Image(systemName: "music.note.list")
                        .font(.body)
                        .foregroundStyle(AppTheme.tertiaryText)
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func tile(_ request: SearchITunesArtworkRequest?, side: CGFloat) -> some View {
        if let request {
            SearchITunesArtwork(request: request, size: Int(side), corner: 0)
                .frame(width: side, height: side)
        } else {
            ZStack {
                AppTheme.card
                Image(systemName: "music.note")
                    .font(.caption)
                    .foregroundStyle(AppTheme.tertiaryText)
            }
            .frame(width: side, height: side)
        }
    }
}

/// Plain placeholder shown while an iTunes cover resolves or when iTunes has
/// no match. Search never fills this with the catalogue's thumbnail.
struct SearchArtworkPlaceholder: View {
    var symbol: String = "music.note"
    var corner: CGFloat = AppRadius.sm
    var circle = false

    var body: some View {
        ZStack {
            AppTheme.card
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(AppTheme.tertiaryText)
        }
        .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: corner, style: .continuous)))
        .accessibilityHidden(true)
    }
}

/// Artwork resolved from several public cover sources. The provider image is
/// shown at once and kept as a last-resort fallback, so a row never shows a
/// placeholder when any source has the cover.
struct SearchITunesArtwork: View {
    let request: SearchITunesArtworkRequest
    var size: Int = Art.row
    var corner: CGFloat = AppRadius.sm
    var circle = false

    @State private var resolvedURL: String?

    var body: some View {
        let primaryURL = resolvedURL ?? request.fallbackURL
        let alternativeURL: String? = {
            guard let fallback = request.fallbackURL, primaryURL != fallback else { return nil }
            return fallback
        }()
        Artwork(
            url: primaryURL,
            size: size,
            corner: corner,
            circle: circle,
            fallbackURL: alternativeURL
        )
        .task(id: request) {
            resolvedURL = nil
            if let cached = await SearchITunesArtworkStore.shared.cachedURL(for: request) {
                resolvedURL = cached
                return
            }
            let url = await SearchITunesArtworkStore.shared.resolve(request)
            guard !Task.isCancelled else { return }
            if let url {
                resolvedURL = url
            } else {
                resolvedURL = request.fallbackURL
            }
        }
    }
}
