import Foundation
import OpenTuneCore

// MARK: - Spotify public artist statistics
//
// Resolves the metrics Spotify publishes on artist pages but its public Web
// API withholds without client credentials — monthly listeners, world rank
// and per-track play counts on the artist's top tracks.
//
// Two unauthenticated paths, tried in order:
//
//   1. The public artist page HTML (open.spotify.com/artist/<id>). The page
//      embeds the same artistUnion payload the SPA consumes — monthly
//      listeners and top-track playcounts appear as JSON literals in the
//      markup, so extraction is tolerant scanning rather than a schema bind.
//   2. Spotify's web-player GraphQL endpoint (api-partner.spotify.com
//      /pathfinder) behind an anonymous web-player access token from
//      open.spotify.com/get_access_token. Persisted-query hashes rotate with
//      the web build, so the hash is discovered from the live web-player
//      bundle before falling back to a bundled constant.
//
// Every failure path degrades to nil — caller omits the metrics entirely
// rather than fabricating. Results land on `ArtistMetadata`, so they inherit
// the manager's CacheStorage SWR (24 h / 7 d) and in-flight deduplication.
//
// Gated by FeatureFlags.spotifyArtistStats.

struct SpotifyTrackPlay: Codable, Hashable, Sendable {
    var title: String
    /// Title normalized for matching against catalog songs (lowercased,
    /// decorations stripped).
    var normalizedTitle: String
    var playcount: Int64
}

struct SpotifyArtistStats: Codable, Hashable, Sendable {
    var monthlyListeners: Int64?
    var followers: Int64?
    var worldRank: Int?
    /// Hi-res press photo from the artist page's avatar payload.
    var imageURL: String?
    var topTracks: [SpotifyTrackPlay]
}

actor SpotifyArtistStatsProvider {
    static let shared = SpotifyArtistStatsProvider()

    private struct Token: Sendable {
        var value: String
        var expiresAt: Date
    }

    private var token: Token?
    private var operationHash: (hash: String, fetchedAt: Date)?
    private var tokenTask: Task<String?, Never>?
    private var hashTask: Task<String?, Never>?

    /// Best-effort stats for a Spotify artist ID. Never throws — missing or
    /// malformed responses produce nil rather than partial guesses.
    func stats(forArtistID artistID: String) async -> SpotifyArtistStats? {
        guard FeatureFlags.isEnabled(FeatureFlags.spotifyArtistStats) else { return nil }
        if let page = await artistPageStats(artistID: artistID) { return page }
        return await graphQLStats(artistID: artistID)
    }

    // MARK: - Artist page HTML (no auth)

    private static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"

    private func artistPageStats(artistID: String) async -> SpotifyArtistStats? {
        guard let url = URL(string: "https://open.spotify.com/artist/\(artistID)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let html = String(data: data, encoding: .utf8), html.contains("monthlyListeners") || html.contains("playcount") else {
            return nil
        }

        var stats = SpotifyArtistStats(topTracks: [])
        stats.monthlyListeners = Self.firstInt(in: html, pattern: #""monthlyListeners"\s*:\s*([0-9]+)"#)
        stats.followers = Self.firstInt(in: html, pattern: #""followers"\s*:\s*([0-9]+)"#)
        stats.worldRank = Self.firstInt(in: html, pattern: #""worldRank"\s*:\s*([0-9]+)"#).map(Int.init)
        stats.imageURL = Self.firstString(in: html, pattern: #"<meta property="og:image" content="([^"]+)""#)
            ?? Self.firstString(in: html, pattern: #"<meta content="([^"]+)" property="og:image""#)
            ?? Self.firstString(in: html, pattern: #""avatarImage"[^[]*\[\s*\{[^}]*"url"\s*:\s*"([^"]+)""#)
        stats.topTracks = Self.trackPlays(in: html)
        guard stats.monthlyListeners != nil || !stats.topTracks.isEmpty else { return nil }
        return stats
    }

    private static func firstString(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              match.numberOfRanges > 1 else { return nil }
        let value = (text as NSString).substring(with: match.range(at: 1))
        return value.isEmpty ? nil : value.replacingOccurrences(of: "\\/", with: "/")
    }

    /// Pairs each `"playcount"` literal with the nearest preceding `"name"`
    /// inside a bounded window — tolerant of property ordering drift in the
    /// embedded artistUnion payload.
    private static func trackPlays(in text: String) -> [SpotifyTrackPlay] {
        guard let playcountRegex = try? NSRegularExpression(pattern: #""playcount"\s*:\s*"?([0-9]+)"?"#),
              let nameRegex = try? NSRegularExpression(pattern: #""name"\s*:\s*"((?:[^"\\]|\\.)*)""#) else {
            return []
        }
        let nsText = text as NSString
        let full = NSRange(location: 0, length: nsText.length)
        var plays: [SpotifyTrackPlay] = []
        var seen = Set<String>()
        for match in playcountRegex.matches(in: text, range: full) {
            guard let count = Int64(nsText.substring(with: match.range(at: 1))), count > 0 else { continue }
            // Look back for the track name inside the same JSON object window.
            let windowStart = max(0, match.range.location - 800)
            let window = NSRange(location: windowStart, length: match.range.location - windowStart)
            guard let nameMatch = nameRegex.matches(in: text, range: window).last else { continue }
            let rawName = nsText.substring(with: nameMatch.range(at: 1))
            let name = rawName.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\/", with: "/")
            let normalized = MotionArtworkPolicy.normalize(TrackNameCleaner.clean(title: name, artist: "").title)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            plays.append(SpotifyTrackPlay(title: name, normalizedTitle: normalized, playcount: count))
        }
        return plays
    }

    private static func firstInt(in text: String, pattern: String) -> Int64? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              match.numberOfRanges > 1 else { return nil }
        return Int64((text as NSString).substring(with: match.range(at: 1)))
    }

    // MARK: - GraphQL pathfinder (anonymous web-player token)

    /// Last known good `queryArtistOverview` hash; the live hash is
    /// discovered from the web-player bundle and this is the fallback.
    private static let fallbackOperationHash =
        "a646cfc84df51f83b193f8f1ed6f0caa9f56f6f0b203ab9ca2d9f47b30d4f3c7d"

    private func graphQLStats(artistID: String) async -> SpotifyArtistStats? {
        guard let bearer = await accessToken(),
              let hash = await queryArtistOverviewHash() else { return nil }
        guard let url = URL(string: "https://api-partner.spotify.com/pathfinder/v1/query") else { return nil }

        let body: [String: Any] = [
            "variables": ["uri": "spotify:artist:\(artistID)", "includePrerelease": true],
            "operationName": "queryArtistOverview",
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": hash]]
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("WebPlayer", forHTTPHeaderField: "app-platform")
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let root = JSON.parse(data) else { return nil }

        let union = root.o("data").o("artistUnion") ?? root.o("data")
        var stats = SpotifyArtistStats(topTracks: [])
        let statsNode = union.o("stats") ?? union?.collect("stats").first
        stats.monthlyListeners = Self.int64(statsNode?["monthlyListeners"])
        stats.followers = Self.int64(statsNode?["followers"])
        stats.worldRank = Self.int64(statsNode?["worldRank"]).map(Int.init)
        // Largest avatar source — Spotify lists sources biggest-first.
        stats.imageURL = union.o("visuals").o("avatarImage").a("sources")?.first?.s("url")

        // Top tracks: every node exposing both a name and a playcount.
        var seen = Set<String>()
        for node in union?.collect("track") ?? [] {
            let candidates: [JSON] = node.o("track").map { [$0] } ?? [node]
            for track in candidates {
                guard let name = track.s("name"),
                      let raw = track["playcount"].flatMap({ $0.stringValue ?? $0.doubleValue.map { String($0) } }),
                      let count = Int64(raw), count > 0 else { continue }
                let normalized = MotionArtworkPolicy.normalize(TrackNameCleaner.clean(title: name, artist: "").title)
                guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
                stats.topTracks.append(SpotifyTrackPlay(title: name, normalizedTitle: normalized, playcount: count))
            }
        }
        guard stats.monthlyListeners != nil || !stats.topTracks.isEmpty else { return nil }
        return stats
    }

    private static func int64(_ node: JSON?) -> Int64? {
        guard let node else { return nil }
        return node.doubleValue.map(Int64.init) ?? node.stringValue.flatMap { Int64($0) }
    }

    /// Anonymous web-player access token; memoized until ~1 min before expiry
    /// and deduplicated across concurrent callers.
    private func accessToken() async -> String? {
        if let token, token.expiresAt > Date().addingTimeInterval(60) {
            return token.value
        }
        if let running = tokenTask { return await running.value }
        let task = Task<String?, Never> { [self] in await self.fetchAccessToken() }
        tokenTask = task
        let value = await task.value
        tokenTask = nil
        return value
    }

    private func fetchAccessToken() async -> String? {
        var components = URLComponents(string: "https://open.spotify.com/get_access_token")
        components?.queryItems = [
            URLQueryItem(name: "reason", value: "transport"),
            URLQueryItem(name: "productType", value: "web_player")
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let root = JSON.parse(data),
              let value = root.s("accessToken"), !value.isEmpty else { return nil }
        let expiresAt = root["accessTokenExpirationTimestampMs"]
            .flatMap { $0.doubleValue ?? $0.stringValue.flatMap(Double.init) }
            .map { Date(timeIntervalSince1970: $0 / 1000) }
            ?? Date().addingTimeInterval(45 * 60)
        let fresh = Token(value: value, expiresAt: expiresAt)
        token = fresh
        return value
    }

    /// The persisted-query hash rotates with the web build — discover it from
    /// the live web-player bundle (cached ~12 h) rather than trusting a
    /// hardcoded value.
    private func queryArtistOverviewHash() async -> String? {
        if let cached = operationHash, Date().timeIntervalSince(cached.fetchedAt) < 12 * 3600 {
            return cached.hash
        }
        if let running = hashTask { return await running.value }
        let task = Task<String?, Never> { [self] in await self.discoverOperationHash() }
        hashTask = task
        let value = await task.value
        hashTask = nil
        return value ?? Self.fallbackOperationHash
    }

    private func discoverOperationHash() async -> String? {
        guard let home = URL(string: "https://open.spotify.com/") else { return nil }
        var request = URLRequest(url: home, timeoutInterval: 12)
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (htmlData, _) = try? await OpenTuneNetwork.apiSession.data(for: request),
              let html = String(data: htmlData, encoding: .utf8) else { return nil }

        // web-player.<hash>.js holds the persisted-query registry.
        guard let bundleRegex = try? NSRegularExpression(pattern: #"https://open\.spotifycdn\.com/cdn/build/web-player/web-player\.[0-9a-f]+\.js"#),
              let bundleMatch = bundleRegex.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)),
              let bundleURL = URL(string: (html as NSString).substring(with: bundleMatch.range)) else { return nil }

        var bundleRequest = URLRequest(url: bundleURL, timeoutInterval: 20)
        bundleRequest.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (jsData, _) = try? await OpenTuneNetwork.apiSession.data(for: bundleRequest),
              let js = String(data: jsData, encoding: .utf8) else { return nil }

        guard let hashRegex = try? NSRegularExpression(pattern: #"queryArtistOverview[^}]{0,400}?sha256Hash["']?\s*[:=]\s*["']([0-9a-f]{64})"#),
              let hashMatch = hashRegex.firstMatch(in: js, range: NSRange(location: 0, length: (js as NSString).length)) else { return nil }
        let hash = (js as NSString).substring(with: hashMatch.range(at: 1))
        operationHash = (hash, Date())
        return hash
    }
}
