import Foundation
import OpenTuneCore
import UIKit

// MARK: - Artist metadata manager
//
// Enriches the catalog's ArtistPage with cross-provider identity and media:
//
//   - Innertube (artist page): name, photography, monthly listeners, top songs.
//   - MusicBrainz: MBID, canonical name, disambiguation, official URL
//     relations (streaming / social / homepage) — resolved through the existing
//     `MusicBrainzEngine` entity resolver, never name-equality alone.
//   - Spotify's public oEmbed endpoint (official, no auth): hi-res artist
//     imagery and canonical title when MusicBrainz publishes a Spotify link.
//
// Spotify's public Web API does not expose monthly listener counts or
// per-track stream counts, and no client credentials exist in the app — those
// metrics are omitted rather than fabricated. Monthly listeners come from the
// artist page itself (real provider data).
//
// Persistence: `CacheStorage` (catalog policy, 24 h fresh / 7 d stale) under
// the shared catalog cache directory — offline access, request deduplication
// via an in-flight task map, and stale-while-revalidate semantics. Artwork is
// prefetched through the memory-pressure-aware `ArtworkCache`.

struct ArtistExternalLink: Codable, Hashable, Sendable {
    var title: String
    var url: String
    var systemImage: String
}

struct ArtistMetadata: Codable, Hashable, Sendable {
    var browseId: String
    var name: String?
    /// MusicBrainz/Spotify-verified display name when resolved.
    var canonicalName: String?
    /// Best available hi-res photography (Spotify oEmbed → catalog thumbnail).
    var imageURL: String?
    var musicBrainzID: String?
    var spotifyArtistID: String?
    var spotifyArtistURL: String?
    /// e.g. MusicBrainz disambiguation for identically named artists.
    var disambiguation: String?
    var externalLinks: [ArtistExternalLink]
    var resolvedAt: Date
}

actor ArtistMetadataManager {
    static let shared = ArtistMetadataManager()

    private let storage: CacheStorage
    private var inFlight: [String: Task<ArtistMetadata?, Never>] = [:]

    init(storage: CacheStorage? = nil) {
        self.storage = storage ?? CacheStorage(
            policy: CachePolicy(
                category: .catalog,
                ttl: 86_400,
                staleTTL: 7 * 86_400,
                maxMemoryEntries: 128,
                maxMemoryBytes: 2 * 1024 * 1024,
                maxDiskEntries: 400,
                maxDiskBytes: 4 * 1024 * 1024,
                defaultMode: .staleWhileRevalidate
            ),
            directory: OpenTuneCacheLocations.directory(for: .catalog)
                .appendingPathComponent("ArtistMetadata", isDirectory: true)
        )
    }

    /// Last-known cached metadata — no network. For immediate display while a
    /// fresh `metadata(for:)` call resolves.
    func cached(for browseId: String) async -> ArtistMetadata? {
        await storage.load(ArtistMetadata.self, forKey: browseId, allowStale: true)?.value
    }

    /// Fresh metadata with stale-while-revalidate semantics: a fresh cache hit
    /// returns immediately; otherwise providers resolve concurrently and the
    /// result is persisted. Failures fall back to the stale cache.
    func metadata(for browseId: String, name: String?, thumbnailUrl: String?) async -> ArtistMetadata? {
        // Flag off: no resolution, no provider requests — ArtistView uses the
        // catalog page alone. Cached entries stay readable so the flag can be
        // toggled without data loss.
        guard FeatureFlags.isEnabled(FeatureFlags.artistMetadata) else { return nil }
        if let cached = await storage.load(ArtistMetadata.self, forKey: browseId, allowStale: false) {
            return cached.value
        }
        if let running = inFlight[browseId] {
            return await running.value
        }
        let task = Task<ArtistMetadata?, Never> { [self] in
            await self.resolve(browseId: browseId, name: name, thumbnailUrl: thumbnailUrl)
        }
        inFlight[browseId] = task
        let resolved = await task.value
        inFlight.removeValue(forKey: browseId)
        if let resolved {
            await storage.store(resolved, forKey: browseId)
            return resolved
        }
        return await storage.load(ArtistMetadata.self, forKey: browseId, allowStale: true)?.value
    }

    func invalidate(_ browseId: String) async {
        await storage.remove(forKey: browseId)
    }

    // MARK: - Resolution

    private func resolve(browseId: String, name: String?, thumbnailUrl: String?) async -> ArtistMetadata? {
        var metadata = ArtistMetadata(
            browseId: browseId,
            name: name,
            imageURL: thumbnailUrl,
            externalLinks: [],
            resolvedAt: Date()
        )
        var enriched = false

        // MusicBrainz: identity resolution via the entity resolver (link store
        // persists verified browseId↔MBID pairs for 30 days — no name guessing).
        let artistName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !artistName.isEmpty,
           let engine = await MusicBrainzRuntime.shared.engine,
           let resolution = try? await engine.resolver.resolveArtist(
               name: artistName, localID: browseId, priority: .visibleContent
           ),
           !resolution.ambiguous {
            metadata.musicBrainzID = resolution.artist.id
            metadata.canonicalName = resolution.artist.name
            metadata.disambiguation = resolution.artist.disambiguation
            enriched = true
            if let full = try? await engine.client.lookupArtist(resolution.artist.id, priority: .visibleContent) {
                metadata.externalLinks = Self.externalLinks(from: full)
                if let spotify = Self.spotifyArtistURL(from: full) {
                    metadata.spotifyArtistURL = spotify
                    metadata.spotifyArtistID = Self.spotifyArtistID(from: spotify)
                }
            }
        }

        // Spotify oEmbed: documented public endpoint — canonical title and a
        // hi-res press image for artists MusicBrainz links to Spotify.
        if let spotifyURL = metadata.spotifyArtistURL,
           let embed = await Self.spotifyOEmbed(artistURL: spotifyURL) {
            if let image = embed.thumbnailURL, !image.isEmpty {
                metadata.imageURL = image
            }
            if metadata.canonicalName == nil, let title = embed.title, !title.isEmpty {
                metadata.canonicalName = title
            }
            enriched = true
        }

        // Prefetch the chosen hero image so the header paints without a fetch.
        if let imageURL = metadata.imageURL {
            await ArtworkCache.shared.prefetch(urlStrings: [imageURL], pixelSize: Art.player)
        }

        guard enriched || metadata.name != nil else { return nil }
        return metadata
    }

    // MARK: - MusicBrainz link extraction

    private static func spotifyArtistURL(from artist: MusicBrainzArtist) -> String? {
        artist.relations?.lazy
            .compactMap { $0.url?.resource }
            .first { $0.contains("open.spotify.com/artist/") }
    }

    private static func spotifyArtistID(from url: String) -> String? {
        guard let range = url.range(of: "open.spotify.com/artist/") else { return nil }
        var id = String(url[range.upperBound...])
        if let query = id.firstIndex(of: "?") { id = String(id[..<query]) }
        if let slash = id.firstIndex(of: "/") { id = String(id[..<slash]) }
        return id.isEmpty ? nil : id
    }

    private static func externalLinks(from artist: MusicBrainzArtist) -> [ArtistExternalLink] {
        let resources = artist.relations?.compactMap { $0.url?.resource } ?? []
        var seen = Set<String>()
        var links: [ArtistExternalLink] = []
        for resource in resources {
            guard seen.insert(resource).inserted,
                  let (title, icon) = linkPresentation(for: resource) else { continue }
            links.append(ArtistExternalLink(title: title, url: resource, systemImage: icon))
        }
        return links
    }

    /// Human-facing label + SF Symbol for a relation URL, by provider domain.
    private static func linkPresentation(for urlString: String) -> (String, String)? {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return nil }
        let table: [(match: String, title: String, icon: String)] = [
            ("open.spotify.com", "Spotify", "dot.radiowaves.left.and.right"),
            ("music.apple.com", "Apple Music", "applelogo"),
            ("soundcloud.com", "SoundCloud", "cloud.fill"),
            ("bandcamp.com", "Bandcamp", "bag.fill"),
            ("youtube.com", "YouTube", "play.rectangle.fill"),
            ("youtu.be", "YouTube", "play.rectangle.fill"),
            ("instagram.com", "Instagram", "camera.fill"),
            ("facebook.com", "Facebook", "person.2.fill"),
            ("twitter.com", "X", "at"),
            ("x.com", "X", "at"),
            ("tiktok.com", "TikTok", "music.note"),
            ("wikipedia.org", "Wikipedia", "book.fill"),
            ("wikidata.org", "Wikidata", "link"),
            ("discogs.com", "Discogs", "opticaldisc"),
            ("last.fm", "Last.fm", "dot.radiowaves.right"),
            ("deezer.com", "Deezer", "waveform"),
            ("tidal.com", "TIDAL", "waveform"),
        ]
        for entry in table where host == entry.match || host.hasSuffix(".\(entry.match)") {
            return (entry.title, entry.icon)
        }
        if urlString.hasPrefix("http") {
            return ("Website", "link")
        }
        return nil
    }

    // MARK: - Spotify oEmbed (public, unauthenticated)

    private struct SpotifyOEmbedResponse: Decodable {
        var title: String?
        var thumbnail_url: String?
    }

    /// `open.spotify.com/oembed` — Spotify's officially supported public
    /// endpoint for provider metadata; one bounded retry honors `Retry-After`.
    private static func spotifyOEmbed(artistURL: String) async -> (title: String?, thumbnailURL: String?)? {
        var components = URLComponents(string: "https://open.spotify.com/oembed")
        components?.queryItems = [URLQueryItem(name: "url", value: artistURL)]
        guard let url = components?.url else { return nil }

        var delayNs: UInt64 = 500_000_000
        for _ in 0..<3 {
            if Task.isCancelled { return nil }
            do {
                var request = URLRequest(url: url, timeoutInterval: 12)
                request.setValue("Listenify iOS", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await OpenTuneNetwork.apiSession.data(for: request)
                guard let http = response as? HTTPURLResponse else { return nil }
                switch http.statusCode {
                case 200..<300:
                    guard let decoded = try? JSONDecoder().decode(SpotifyOEmbedResponse.self, from: data) else {
                        return nil
                    }
                    return (decoded.title, decoded.thumbnail_url)
                case 429:
                    let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                    let wait = retryAfter.map { UInt64(min($0, 8) * 1_000_000_000) } ?? delayNs
                    try? await Task.sleep(nanoseconds: wait)
                    delayNs *= 3
                case 500..<600:
                    try? await Task.sleep(nanoseconds: delayNs)
                    delayNs *= 3
                default:
                    return nil
                }
            } catch {
                if Task.isCancelled { return nil }
                try? await Task.sleep(nanoseconds: delayNs)
                delayNs *= 3
            }
        }
        return nil
    }
}
