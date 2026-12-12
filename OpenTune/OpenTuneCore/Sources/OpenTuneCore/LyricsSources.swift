import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

public enum LyricsSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case lrclib
    case unison
    case netease
    case binilyrics
    case spicyLyrics
    case musixmatch

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lrclib: return "LRCLIB"
        case .unison: return "Unison"
        case .netease: return "NetEase"
        case .binilyrics: return "BiniLyrics"
        case .spicyLyrics: return "Spicy Lyrics"
        case .musixmatch: return "Musixmatch"
        }
    }

    public var summary: String {
        switch self {
        case .lrclib:
            return "Free community database of synced lyrics."
        case .unison:
            return "Community-synced, often word-by-word lyrics keyed on YouTube videos."
        case .netease:
            return "NetEase Cloud Music lyric catalogue."
        case .binilyrics:
            return "Apple Music-style word timing from the lrc.red catalogue."
        case .spicyLyrics:
            return "Syllable-level karaoke lyrics. Needs an API key."
        case .musixmatch:
            return "Musixmatch catalogue with synced and word-timed lyrics. Needs an API key."
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .spicyLyrics, .musixmatch: return true
        default: return false
        }
    }

    public var supportsKeyRequest: Bool { self == .musixmatch }

    public var defaultBaseURL: String {
        switch self {
        case .lrclib: return "https://lrclib.net/api"
        case .unison: return "https://unison.betterlyrics.org"
        case .netease: return "https://music.163.com"
        case .binilyrics: return "https://lrc.red"
        case .spicyLyrics: return "https://api.spicylyrics.org"
        case .musixmatch: return "https://apic-desktop.musixmatch.com/ws/1.1"
        }
    }

    public var websiteURL: URL? {
        switch self {
        case .lrclib: return URL(string: "https://lrclib.net")
        case .unison: return URL(string: "https://unison.betterlyrics.org")
        case .netease: return URL(string: "https://music.163.com")
        case .binilyrics: return URL(string: "https://lrc.red")
        case .spicyLyrics: return URL(string: "https://spicylyrics.org")
        case .musixmatch: return URL(string: "https://www.musixmatch.com")
        }
    }
}

public extension Notification.Name {
    /// Posted when the enabled sources, their order, base URLs or API keys
    /// change — listeners refetch lyrics through the new configuration.
    static let lyricsSourcesDidChange = Notification.Name("com.opentune.lyricsSourcesDidChange")
}

public enum LyricsSourceSettings {
    public static let enabledKey = "lyrics.sources.enabled"

    private static var defaults: UserDefaults { .standard }

    private static func postChange() {
        NotificationCenter.default.post(name: .lyricsSourcesDidChange, object: nil)
    }

    public static var enabledSources: [LyricsSource] {
        guard let data = defaults.data(forKey: enabledKey),
              let raws = try? JSONDecoder().decode([String].self, from: data) else {
            return [.lrclib]
        }
        return raws.compactMap(LyricsSource.init(rawValue:))
    }

    public static func isEnabled(_ source: LyricsSource) -> Bool {
        enabledSources.contains(source)
    }

    public static func setEnabled(_ enabled: Bool, for source: LyricsSource) {
        var order = enabledSources
        if enabled {
            if !order.contains(source) {
                let target = LyricsSource.allCases.firstIndex(of: source) ?? order.count
                var inserted = false
                for (index, existing) in order.enumerated() {
                    if (LyricsSource.allCases.firstIndex(of: existing) ?? 0) > target {
                        order.insert(source, at: index)
                        inserted = true
                        break
                    }
                }
                if !inserted { order.append(source) }
            }
        } else {
            order.removeAll { $0 == source }
        }
        if let data = try? JSONEncoder().encode(order.map(\.rawValue)) {
            defaults.set(data, forKey: enabledKey)
            postChange()
        }
    }

    public static func move(fromOffsets: IndexSet, toOffset: Int) {
        var order = enabledSources
        let moved = fromOffsets.sorted().map { order[$0] }
        for index in fromOffsets.sorted().reversed() {
            order.remove(at: index)
        }
        var destination = toOffset
        for index in fromOffsets.sorted() where index < destination {
            destination -= 1
        }
        order.insert(contentsOf: moved, at: min(max(destination, 0), order.count))
        if let data = try? JSONEncoder().encode(order.map(\.rawValue)) {
            defaults.set(data, forKey: enabledKey)
            postChange()
        }
    }

    private static func baseURLKey(for source: LyricsSource) -> String {
        "lyrics.source.\(source.rawValue).baseURL"
    }

    public static func baseURL(for source: LyricsSource) -> String {
        let stored = defaults.string(forKey: baseURLKey(for: source))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? source.defaultBaseURL : stored
    }

    public static func setBaseURL(_ url: String?, for source: LyricsSource) {
        let trimmed = url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == source.defaultBaseURL {
            defaults.removeObject(forKey: baseURLKey(for: source))
        } else {
            defaults.set(trimmed, forKey: baseURLKey(for: source))
        }
        postChange()
    }
}

public enum LyricsSourceKeychain {
    private static let service = "com.opentune.lyrics"

    private static func account(for source: LyricsSource) -> String {
        "apikey.\(source.rawValue)"
    }

    public static func apiKey(for source: LyricsSource) -> String? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(for: source),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else {
            return nil
        }
        return value
        #else
        return nil
        #endif
    }

    @discardableResult
    public static func setAPIKey(_ key: String?, for source: LyricsSource) -> Bool {
        #if canImport(Security)
        let account = account(for: source)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        guard let key, !key.isEmpty else {
            SecItemDelete(base as CFDictionary)
            NotificationCenter.default.post(name: .lyricsSourcesDidChange, object: nil)
            return true
        }
        guard let data = key.data(using: .utf8) else { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        if SecItemUpdate(base as CFDictionary, attributes as CFDictionary) == errSecSuccess {
            NotificationCenter.default.post(name: .lyricsSourcesDidChange, object: nil)
            return true
        }
        var add = base
        for (k, v) in attributes { add[k] = v }
        let added = SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        if added {
            NotificationCenter.default.post(name: .lyricsSourcesDidChange, object: nil)
        }
        return added
        #else
        return false
        #endif
    }
}

public protocol LyricsSourceProvider: Sendable {
    var source: LyricsSource { get }
    func lyrics(title: String, artist: String, durationMs: Int64, videoId: String?) async throws -> Lyrics?
}

public struct LyricsSourceResolver: LyricsProvider {
    public nonisolated let id = "lyricsSources"
    public nonisolated let displayName = "Lyrics"

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public static func makeProvider(
        for source: LyricsSource,
        session: URLSession = .shared
    ) -> (any LyricsSourceProvider)? {
        switch source {
        case .lrclib:
            return LrclibSourceProvider(session: session)
        case .unison:
            return UnisonLyricsProvider(baseURL: LyricsSourceSettings.baseURL(for: source), session: session)
        case .netease:
            return NetEaseLyricsProvider(baseURL: LyricsSourceSettings.baseURL(for: source), session: session)
        case .binilyrics:
            return BiniLyricsProvider(baseURL: LyricsSourceSettings.baseURL(for: source), session: session)
        case .spicyLyrics:
            guard let key = LyricsSourceKeychain.apiKey(for: source), !key.isEmpty else { return nil }
            return SpicyLyricsProvider(apiKey: key, baseURL: LyricsSourceSettings.baseURL(for: source), session: session)
        case .musixmatch:
            guard let key = LyricsSourceKeychain.apiKey(for: source), !key.isEmpty else { return nil }
            return MusixmatchLyricsProvider(userToken: key, baseURL: LyricsSourceSettings.baseURL(for: source), session: session)
        }
    }

    public func lyrics(title: String, artist: String, durationMs: Int64, videoId: String?) async throws -> Lyrics? {
        var order = LyricsSourceSettings.enabledSources
        if order.isEmpty { order = [.lrclib] }
        for source in order {
            try Task.checkCancellation()
            guard let provider = Self.makeProvider(for: source, session: session) else { continue }
            if let hit = try? await provider.lyrics(title: title, artist: artist, durationMs: durationMs, videoId: videoId) {
                return hit
            }
        }
        return nil
    }
}

enum LyricsHTTP {
    static let userAgent = "Listenify iOS (https://github.com/justshivv/Opentune)"

    static func request(
        _ url: URL,
        session: URLSession,
        limiter: ProviderRateLimiter,
        headers: [String: String] = [:],
        retries: Int = 2
    ) async throws -> (Data, HTTPURLResponse?) {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        for attempt in 0...max(0, retries) {
            try Task.checkCancellation()
            try await limiter.acquire(interactive: attempt == 0)
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if code == 429 || code >= 500 {
                if code == 429 {
                    await limiter.noteRateLimited(
                        retryAfter: RetryPolicy.parseRetryAfter(http?.value(forHTTPHeaderField: "Retry-After"))
                    )
                }
                if attempt == retries { throw Innertube.Failure.badResponse(code) }
                try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 900_000_000)
                continue
            }
            return (data, http)
        }
        throw Innertube.Failure.badResponse(-1)
    }
}

enum LyricsRateLimits {
    static let unison = ProviderRateLimiter(maxBurst: 6, refillPerSecond: 4)
    static let netease = ProviderRateLimiter(maxBurst: 4, refillPerSecond: 2)
    static let binilyrics = ProviderRateLimiter(maxBurst: 4, refillPerSecond: 2)
    static let spicyLyrics = ProviderRateLimiter(maxBurst: 4, refillPerSecond: 2)
    static let musixmatch = ProviderRateLimiter(maxBurst: 4, refillPerSecond: 2)
}

struct LrclibSourceProvider: LyricsSourceProvider {
    let source: LyricsSource = .lrclib
    let session: URLSession

    func lyrics(title: String, artist: String, durationMs: Int64, videoId: String?) async throws -> Lyrics? {
        try await Lrclib.lookup(title: title, artist: artist, durationMs: durationMs, session: session)
    }
}

public struct UnisonLyricsProvider: LyricsSourceProvider {
    public let source: LyricsSource = .unison
    private let baseURL: String
    private let session: URLSession

    public init(baseURL: String = LyricsSource.unison.defaultBaseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    public func lyrics(title: String, artist: String, durationMs: Int64, videoId: String?) async throws -> Lyrics? {
        let cleaned = TrackNameCleaner.clean(title: title, artist: artist)
        var params: [String: String]
        if let videoId, !videoId.isEmpty {
            params = ["v": videoId]
        } else {
            params = ["song": cleaned.title, "artist": cleaned.artist]
            if durationMs > 0 { params["duration"] = String(format: "%.0f", Double(durationMs) / 1000) }
        }
        var components = URLComponents(string: "\(baseURL)/lyrics")
        components?.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else { return nil }
        let (data, http) = try await LyricsHTTP.request(url, session: session, limiter: LyricsRateLimits.unison)
        if http?.statusCode == 404 { return nil }
        guard let json = JSON.parse(data), json["success"]?.boolValue == true,
              let record = json["data"] else { return nil }
        let lyricsText = record.s("lyrics") ?? ""
        guard !lyricsText.isEmpty else { return nil }
        var credit = "Unison"
        if let submitter = record["submitter"]?.s("displayName"), !submitter.isEmpty {
            credit += " · \(submitter)"
        }
        return Self.render(lyricsText, format: record.s("format") ?? "", durationMs: durationMs, credit: credit)
    }

    static func render(_ text: String, format: String, durationMs: Int64, credit: String) -> Lyrics? {
        switch format.lowercased() {
        case "ttml":
            let lines = TtmlParser.parse(text)
            if !lines.isEmpty { return .synced(lines, source: credit) }
            let stripped = TtmlParser.plainText(text)
            return stripped.isEmpty ? nil : .plain(stripped, source: credit)
        case "lrc":
            let lines = LrcParser.parse(text, durationMs: durationMs)
            if !lines.isEmpty { return .synced(lines, source: credit) }
            return .plain(text, source: credit)
        default:
            return .plain(text, source: credit)
        }
    }
}

public struct NetEaseLyricsProvider: LyricsSourceProvider {
    public let source: LyricsSource = .netease
    private let baseURL: String
    private let session: URLSession

    public init(baseURL: String = LyricsSource.netease.defaultBaseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    public func lyrics(title: String, artist: String, durationMs: Int64, videoId: String?) async throws -> Lyrics? {
        let cleaned = TrackNameCleaner.clean(title: title, artist: artist)
        var searchComponents = URLComponents(string: "\(baseURL)/api/search/get")
        searchComponents?.queryItems = [
            URLQueryItem(name: "s", value: "\(cleaned.artist) \(cleaned.title)".trimmingCharacters(in: .whitespaces)),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        guard let searchURL = searchComponents?.url else { return nil }
        let (searchData, _) = try await LyricsHTTP.request(searchURL, session: session, limiter: LyricsRateLimits.netease)
        guard let songs = JSON.parse(searchData)?["result"]?["songs"]?.arrayValue, !songs.isEmpty else { return nil }

        let durationS = Double(durationMs) / 1000
        let ranked = songs.sorted { lhs, rhs in
            let lGap = durationS > 0 ? abs((lhs["duration"]?.doubleValue ?? 0) / 1000 - durationS) : 0
            let rGap = durationS > 0 ? abs((rhs["duration"]?.doubleValue ?? 0) / 1000 - durationS) : 0
            return lGap < rGap
        }
        let wantArtist = loose(cleaned.artist)
        let match = ranked.first { song in
            guard durationS > 0 else { return true }
            let gap = abs((song["duration"]?.doubleValue ?? 0) / 1000 - durationS)
            guard gap <= 6 else { return false }
            let names = (song["artists"]?.arrayValue ?? []).compactMap { $0.s("name") }.joined(separator: " ")
            let got = loose(names)
            return wantArtist.count < 2 || got.contains(wantArtist) || wantArtist.contains(got) || got.isEmpty
        } ?? ranked.first
        guard let songId = match?["id"]?.doubleValue.map({ Int64($0) }) else { return nil }

        var lyricComponents = URLComponents(string: "\(baseURL)/api/song/lyric")
        lyricComponents?.queryItems = [
            URLQueryItem(name: "id", value: String(songId)),
            URLQueryItem(name: "lv", value: "1"),
            URLQueryItem(name: "kv", value: "1"),
            URLQueryItem(name: "tv", value: "-1"),
        ]
        guard let lyricURL = lyricComponents?.url else { return nil }
        let (lyricData, _) = try await LyricsHTTP.request(lyricURL, session: session, limiter: LyricsRateLimits.netease)
        let root = JSON.parse(lyricData)
        if let lrc = root?["lrc"]?.s("lyric"), !lrc.isEmpty {
            let lines = LrcParser.parse(lrc, durationMs: durationMs)
            if !lines.isEmpty { return .synced(lines, source: "NetEase") }
        }
        if let tlyric = root?["tlyric"]?.s("lyric"), !tlyric.isEmpty {
            let lines = LrcParser.parse(tlyric, durationMs: durationMs)
            if !lines.isEmpty { return .synced(lines, source: "NetEase") }
            let stripped = tlyric.trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty { return .plain(stripped, source: "NetEase") }
        }
        return nil
    }

    private func loose(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

public struct BiniLyricsProvider: LyricsSourceProvider {
    public let source: LyricsSource = .binilyrics
    private let baseURL: String
    private let session: URLSession

    public init(baseURL: String = LyricsSource.binilyrics.defaultBaseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    public func lyrics(title: String, artist: String, durationMs: Int64, videoId: String?) async throws -> Lyrics? {
        let cleaned = TrackNameCleaner.clean(title: title, artist: artist)
        var components = URLComponents(string: "\(baseURL)/api/v1")
        components?.queryItems = [URLQueryItem(name: "q", value: "\(cleaned.artist) \(cleaned.title)".trimmingCharacters(in: .whitespaces))]
        guard let url = components?.url else { return nil }
        let (data, _) = try await LyricsHTTP.request(url, session: session, limiter: LyricsRateLimits.binilyrics)
        guard let results = JSON.parse(data)?["results"]?.arrayValue, !results.isEmpty else { return nil }

        let durationS = Double(durationMs) / 1000
        func timingRank(_ o: JSON) -> Int {
            switch o.s("timing_type") {
            case "word": return 0
            case "line": return 1
            default: return 2
            }
        }
        func gap(_ o: JSON) -> Double {
            guard durationS > 0, let d = o["duration"]?.doubleValue, d > 0 else { return 0 }
            return abs(d - durationS)
        }
        let wantArtist = loose(cleaned.artist)
        let artistMatched = results.filter { o in
            let got = loose(o.s("artist_name") ?? "")
            return wantArtist.count < 2 || got.contains(wantArtist) || wantArtist.contains(got)
        }
        let pool = artistMatched.isEmpty ? results : artistMatched
        let sorted = pool.sorted { lhs, rhs in
            timingRank(lhs) != timingRank(rhs) ? timingRank(lhs) < timingRank(rhs) : gap(lhs) < gap(rhs)
        }
        for candidate in sorted.prefix(3) {
            guard let raw = candidate.s("lyricsUrl"), !raw.isEmpty else { continue }
            guard let lyricURL = URL(string: raw.hasPrefix("http") ? raw : "\(baseURL)\(raw.hasPrefix("/") ? "" : "/")\(raw)") else { continue }
            guard let (lyricData, _) = try? await LyricsHTTP.request(lyricURL, session: session, limiter: LyricsRateLimits.binilyrics),
                  let text = String(data: lyricData, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let credit = "BiniLyrics"
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("<") {
                let lines = TtmlParser.parse(trimmed)
                if !lines.isEmpty { return .synced(lines, source: credit) }
                continue
            }
            let lines = LrcParser.parse(trimmed, durationMs: durationMs)
            if !lines.isEmpty { return .synced(lines, source: credit) }
            return .plain(trimmed, source: credit)
        }
        return nil
    }

    private func loose(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

public struct SpicyLyricsProvider: LyricsSourceProvider {
    public let source: LyricsSource = .spicyLyrics
    private let apiKey: String
    private let baseURL: String
    private let session: URLSession

    public init(apiKey: String, baseURL: String = LyricsSource.spicyLyrics.defaultBaseURL, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.session = session
    }

    public func lyrics(title: String, artist: String, durationMs: Int64, videoId: String?) async throws -> Lyrics? {
        let cleaned = TrackNameCleaner.clean(title: title, artist: artist)
        var components = URLComponents(string: "\(baseURL)/v1/tracks/search")
        var items = [URLQueryItem(name: "title", value: cleaned.title), URLQueryItem(name: "artist", value: cleaned.artist)]
        if durationMs > 0 { items.append(URLQueryItem(name: "duration", value: String(format: "%.3f", Double(durationMs) / 1000))) }
        components?.queryItems = items
        guard let searchURL = components?.url else { return nil }
        let headers = ["Authorization": "Bearer \(apiKey)", "Accept": "application/json"]
        let (searchData, _) = try await LyricsHTTP.request(searchURL, session: session, limiter: LyricsRateLimits.spicyLyrics, headers: headers)
        let searchRoot = JSON.parse(searchData)
        guard let results = searchRoot?["Body"]?["results"]?.arrayValue ?? searchRoot?["results"]?.arrayValue,
              let first = results.first else { return nil }
        guard let trackId = first["ids"]?["spotify"]?.stringValue ?? first.s("id") else { return nil }
        guard let lyricURL = URL(string: "\(baseURL)/v1/lyrics/\(trackId)") else { return nil }
        let (lyricData, http) = try await LyricsHTTP.request(lyricURL, session: session, limiter: LyricsRateLimits.spicyLyrics, headers: headers)
        guard http?.statusCode == 200, let root = JSON.parse(lyricData) else { return nil }
        let body = root["Body"] ?? root
        guard let type = body.s("Type") else { return nil }
        switch type {
        case "Syllable":
            return parseSyllables(body)
        case "Line":
            return parseLines(body)
        case "Static":
            return parseStatic(body)
        default:
            return nil
        }
    }

    private func parseSyllables(_ body: JSON) -> Lyrics? {
        guard let content = body["Content"]?.arrayValue else { return nil }
        var lines: [LyricLine] = []
        for entry in content where entry.s("Type") == "Vocal" {
            guard let lead = entry["Lead"] else { continue }
            let startMs = Int64((lead["StartTime"]?.doubleValue ?? 0) * 1000)
            var words: [LyricWord] = []
            var lineTextParts: [String] = []
            if let syllables = lead["Syllables"]?.arrayValue, !syllables.isEmpty {
                var pending = ""
                var pendingStart: Int64 = 0
                var pendingEnd: Int64 = 0
                var hasPending = false
                for s in syllables {
                    guard let text = s.s("Text"), !text.isEmpty else { continue }
                    let sMs = Int64((s["StartTime"]?.doubleValue ?? 0) * 1000)
                    let eMs = Int64((s["EndTime"]?.doubleValue ?? 0) * 1000)
                    if !hasPending {
                        pendingStart = sMs
                        hasPending = true
                    }
                    pending += text
                    pendingEnd = eMs
                    let isPart = s["IsPartOfWord"]?.boolValue ?? false
                    let endsWithSpace = text.hasSuffix(" ")
                    if !isPart {
                        let word = pending.trimmingCharacters(in: .whitespaces)
                        if !word.isEmpty {
                            words.append(LyricWord(startMs: pendingStart, endMs: max(pendingEnd, pendingStart), text: word))
                            lineTextParts.append(word)
                        }
                        pending = ""
                        hasPending = false
                    } else if endsWithSpace {
                        let word = pending.trimmingCharacters(in: .whitespaces)
                        if !word.isEmpty {
                            words.append(LyricWord(startMs: pendingStart, endMs: max(pendingEnd, pendingStart), text: word))
                            lineTextParts.append(word)
                        }
                        pending = ""
                        hasPending = false
                    }
                }
                if hasPending, !pending.trimmingCharacters(in: .whitespaces).isEmpty {
                    words.append(LyricWord(startMs: pendingStart, endMs: max(pendingEnd, pendingStart), text: pending.trimmingCharacters(in: .whitespaces)))
                    lineTextParts.append(pending.trimmingCharacters(in: .whitespaces))
                }
            } else if let text = lead.s("Text"), !text.isEmpty {
                lineTextParts.append(text)
            }
            guard !lineTextParts.isEmpty else { continue }
            let endMs = Int64((lead["EndTime"]?.doubleValue ?? 0) * 1000)
            let lineEnd = max(endMs, words.last?.endMs ?? 0, startMs)
            lines.append(LyricLine(startMs: startMs, endMs: lineEnd, text: lineTextParts.joined(separator: " "), words: words.isEmpty ? nil : words))
        }
        guard !lines.isEmpty else { return nil }
        return .synced(lines, source: "Spicy Lyrics")
    }

    private func parseLines(_ body: JSON) -> Lyrics? {
        guard let content = body["Content"]?.arrayValue else { return nil }
        var lines: [LyricLine] = []
        for entry in content where entry.s("Type") == "Vocal" {
            let lead = entry["Lead"] ?? entry
            guard let text = lead.s("Text"), !text.isEmpty else { continue }
            let startMs = Int64((lead["StartTime"]?.doubleValue ?? 0) * 1000)
            let endMs = Int64((lead["EndTime"]?.doubleValue ?? 0) * 1000)
            lines.append(LyricLine(startMs: startMs, endMs: max(endMs, startMs), text: text))
        }
        guard !lines.isEmpty else { return nil }
        return .synced(lines, source: "Spicy Lyrics")
    }

    private func parseStatic(_ body: JSON) -> Lyrics? {
        let texts: [String]
        if let rawLines = body["Lines"]?.arrayValue {
            texts = rawLines.compactMap { $0.s("Text") }
        } else {
            texts = (body["Content"]?.arrayValue ?? [])
                .filter { $0.s("Type") == "Vocal" }
                .compactMap { ($0["Lead"] ?? $0).s("Text") }
        }
        let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return nil }
        return .plain(joined, source: "Spicy Lyrics")
    }
}

public struct MusixmatchLyricsProvider: LyricsSourceProvider {
    public let source: LyricsSource = .musixmatch
    private let userToken: String
    private let baseURL: String
    private let session: URLSession
    private static let appId = "web-desktop-app-v1.0"

    public init(userToken: String, baseURL: String = LyricsSource.musixmatch.defaultBaseURL, session: URLSession = .shared) {
        self.userToken = userToken
        self.baseURL = baseURL
        self.session = session
    }

    private func url(_ method: String, _ extra: [String: String]) -> URL? {
        var components = URLComponents(string: "\(baseURL)/\(method)")
        var items = [
            URLQueryItem(name: "app_id", value: Self.appId),
            URLQueryItem(name: "usertoken", value: userToken),
            URLQueryItem(name: "format", value: "json"),
        ]
        for (key, value) in extra {
            items.append(URLQueryItem(name: key, value: value))
        }
        components?.queryItems = items
        return components?.url
    }

    public func lyrics(title: String, artist: String, durationMs: Int64, videoId: String?) async throws -> Lyrics? {
        let cleaned = TrackNameCleaner.clean(title: title, artist: artist)
        guard let searchURL = url("track.search", [
            "q_track": cleaned.title,
            "q_artist": cleaned.artist,
            "page_size": "3",
            "page": "1",
            "s_track_rating": "desc",
        ]) else { return nil }
        let (searchData, _) = try await LyricsHTTP.request(searchURL, session: session, limiter: LyricsRateLimits.musixmatch)
        guard let tracks = JSON.parse(searchData)?["message"]?["body"]?["track_list"]?.arrayValue,
              !tracks.isEmpty else { return nil }

        let ranked = tracks.compactMap { $0["track"] }
        let withRich = ranked.first { ($0["has_richsync"]?.doubleValue ?? 0) > 0 }
            ?? ranked.first { ($0["has_subtitles"]?.doubleValue ?? 0) > 0 }
            ?? ranked.first
        guard let track = withRich,
              let commontrackId = track["commontrack_id"]?.doubleValue.map({ Int64($0) }) else { return nil }

        if (track["has_richsync"]?.doubleValue ?? 0) > 0,
           let rich = try? await fetchRichsync(commontrackId: commontrackId) {
            return rich
        }
        return try await fetchSubtitle(commontrackId: commontrackId, durationMs: durationMs)
    }

    private func fetchRichsync(commontrackId: Int64) async throws -> Lyrics? {
        guard let url = url("track.richsync.get", ["commontrack_id": String(commontrackId)]) else { return nil }
        let (data, _) = try await LyricsHTTP.request(url, session: session, limiter: LyricsRateLimits.musixmatch)
        guard let body = JSON.parse(data)?["message"]?["body"]?["richsync"]?.s("richsync_body"),
              let richData = body.data(using: .utf8),
              let lineEntries = JSON.parse(richData)?["l"]?.arrayValue,
              !lineEntries.isEmpty else { return nil }

        var lines: [LyricLine] = []
        for entry in lineEntries {
            let startMs = Int64((entry["ts"]?.doubleValue ?? 0) * 1000)
            let endMs = Int64((entry["te"]?.doubleValue ?? 0) * 1000)
            let chunks = (entry["c"]?.arrayValue ?? []).compactMap { $0.s("t") }
            let starts = (entry["xts"]?.arrayValue ?? []).compactMap { $0.doubleValue }
            var words: [LyricWord] = []
            var parts: [String] = []
            for (index, chunk) in chunks.enumerated() {
                let word = chunk.trimmingCharacters(in: .whitespaces)
                guard !word.isEmpty else { continue }
                let wStart = index < starts.count ? Int64(starts[index] * 1000) : startMs
                let wEnd = index + 1 < starts.count ? Int64(starts[index + 1] * 1000) : max(endMs, wStart)
                words.append(LyricWord(startMs: wStart, endMs: max(wEnd, wStart), text: word))
                parts.append(word)
            }
            let text = parts.isEmpty ? (entry.s("tc") ?? "").trimmingCharacters(in: .whitespaces) : parts.joined(separator: " ")
            guard !text.isEmpty else { continue }
            lines.append(LyricLine(startMs: startMs, endMs: max(endMs, startMs), text: text, words: words.isEmpty ? nil : words))
        }
        guard !lines.isEmpty else { return nil }
        return .synced(lines, source: "Musixmatch")
    }

    private func fetchSubtitle(commontrackId: Int64, durationMs: Int64) async throws -> Lyrics? {
        guard let url = url("track.subtitle.get", ["commontrack_id": String(commontrackId), "subtitle_format": "lrc"]) else { return nil }
        let (data, _) = try await LyricsHTTP.request(url, session: session, limiter: LyricsRateLimits.musixmatch)
        guard let body = JSON.parse(data)?["message"]?["body"]?["subtitle"]?.s("subtitle_body"),
              !body.isEmpty else { return nil }
        let lines = LrcParser.parse(body, durationMs: durationMs)
        if !lines.isEmpty { return .synced(lines, source: "Musixmatch") }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : .plain(trimmed, source: "Musixmatch")
    }
}

public enum MusixmatchTokenService {
    public enum TokenError: Error, LocalizedError {
        case rejected
        case invalidResponse

        public var errorDescription: String? {
            switch self {
            case .rejected:
                return "Musixmatch didn't return a usable key. Add one manually instead."
            case .invalidResponse:
                return "Musixmatch returned an unexpected response."
            }
        }
    }

    public static func requestToken(session: URLSession = .shared) async throws -> String {
        var components = URLComponents(string: "\(LyricsSource.musixmatch.defaultBaseURL)/token.get")
        components?.queryItems = [
            URLQueryItem(name: "app_id", value: "web-desktop-app-v1.0"),
            URLQueryItem(name: "guid", value: UUID().uuidString.lowercased()),
        ]
        guard let url = components?.url else { throw TokenError.invalidResponse }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(LyricsHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await session.data(for: request)
        guard let token = JSON.parse(data)?["message"]?["body"]?["user_token"]?.stringValue,
              !token.isEmpty else { throw TokenError.invalidResponse }
        if token.trimmingCharacters(in: CharacterSet(charactersIn: "0")).isEmpty {
            throw TokenError.rejected
        }
        return token
    }
}

public enum TtmlParser {
    private static let paragraph = try! NSRegularExpression(
        pattern: #"<p\b([^>]*)>(.*?)</p>"#, options: [.dotMatchesLineSeparators])
    private static let span = try! NSRegularExpression(
        pattern: #"<span\b([^>]*)>(.*?)</span>"#, options: [.dotMatchesLineSeparators])
    private static let tagStrip = try! NSRegularExpression(pattern: #"<[^>]+>"#)
    private static let beginAttr = try! NSRegularExpression(pattern: #"\bbegin="([^"]+)""#)
    private static let endAttr = try! NSRegularExpression(pattern: #"\bend="([^"]+)""#)
    private static let backgroundRole = try! NSRegularExpression(pattern: #"role="x-bg""#)

    public static func parse(_ ttml: String) -> [LyricLine] {
        let ns = ttml as NSString
        let full = NSRange(location: 0, length: ns.length)
        var lines: [LyricLine] = []
        for match in paragraph.matches(in: ttml, range: full) {
            let attrs = ns.substring(with: match.range(at: 1))
            if backgroundRole.firstMatch(in: attrs, range: NSRange(location: 0, length: (attrs as NSString).length)) != nil {
                continue
            }
            guard let startMs = attr(beginAttr, in: attrs).flatMap(timeMs) else { continue }
            let endMs = attr(endAttr, in: attrs).flatMap(timeMs) ?? startMs
            let body = ns.substring(with: match.range(at: 2))
            let bodyNs = body as NSString
            var words: [LyricWord] = []
            var sawTimedSpan = false
            for spanMatch in span.matches(in: body, range: NSRange(location: 0, length: bodyNs.length)) {
                let sAttrs = bodyNs.substring(with: spanMatch.range(at: 1))
                if backgroundRole.firstMatch(in: sAttrs, range: NSRange(location: 0, length: (sAttrs as NSString).length)) != nil {
                    continue
                }
                let text = decodeEntities(tagStrip.stringByReplacingMatches(
                    in: bodyNs.substring(with: spanMatch.range(at: 2)),
                    range: NSRange(location: 0, length: (bodyNs.substring(with: spanMatch.range(at: 2)) as NSString).length),
                    withTemplate: ""
                ))
                let word = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
                guard !word.isEmpty else { continue }
                let wStart = attr(beginAttr, in: sAttrs).flatMap(timeMs)
                let wEnd = attr(endAttr, in: sAttrs).flatMap(timeMs)
                if let wStart {
                    sawTimedSpan = true
                    words.append(LyricWord(startMs: wStart, endMs: max(wEnd ?? wStart, wStart), text: word))
                }
            }
            var text = decodeEntities(tagStrip.stringByReplacingMatches(
                in: body,
                range: NSRange(location: 0, length: bodyNs.length),
                withTemplate: ""
            ))
            text = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            if text.isEmpty, !words.isEmpty {
                text = words.map(\.text).joined(separator: " ")
            }
            guard !text.isEmpty else { continue }
            let resolvedWords = sawTimedSpan ? normalize(words, lineEnd: endMs) : nil
            lines.append(LyricLine(startMs: startMs, endMs: max(endMs, startMs), text: text, words: resolvedWords))
        }
        return lines
    }

    private static func normalize(_ words: [LyricWord], lineEnd: Int64) -> [LyricWord]? {
        guard !words.isEmpty else { return nil }
        var out: [LyricWord] = []
        out.reserveCapacity(words.count)
        for (index, word) in words.enumerated() {
            let nextStart = index + 1 < words.count ? words[index + 1].startMs : lineEnd
            out.append(LyricWord(startMs: word.startMs, endMs: max(word.endMs > word.startMs ? word.endMs : nextStart, word.startMs), text: word.text))
        }
        return out
    }

    private static func attr(_ re: NSRegularExpression, in attrs: String) -> String? {
        let range = NSRange(location: 0, length: (attrs as NSString).length)
        guard let match = re.firstMatch(in: attrs, range: range), match.range(at: 1).location != NSNotFound else { return nil }
        return (attrs as NSString).substring(with: match.range(at: 1))
    }

    static func timeMs(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix("s"), let seconds = Double(trimmed.dropLast()) {
            return Int64(seconds * 1000)
        }
        let parts = trimmed.split(separator: ":")
        guard let last = parts.last, let seconds = Double(last) else { return nil }
        switch parts.count {
        case 1:
            return Int64(seconds * 1000)
        case 2:
            return Int64((Double(parts[0]) ?? 0) * 60_000 + seconds * 1000)
        case 3:
            return Int64((Double(parts[0]) ?? 0) * 3_600_000 + (Double(parts[1]) ?? 0) * 60_000 + seconds * 1000)
        default:
            return nil
        }
    }

    static func decodeEntities(_ text: String) -> String {
        var out = text
        let entities: [(String, String)] = [
            ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"),
            ("&#x27;", "'"), ("&#x2019;", "’"), ("&#x201C;", "“"), ("&#x201D;", "”"),
        ]
        for (entity, replacement) in entities {
            out = out.replacingOccurrences(of: entity, with: replacement)
        }
        return out
    }

    public static func plainText(_ ttml: String) -> String {
        let lines = parse(ttml).map(\.text)
        if !lines.isEmpty { return lines.joined(separator: "\n") }
        let stripped = tagStrip.stringByReplacingMatches(
            in: ttml,
            range: NSRange(location: 0, length: (ttml as NSString).length),
            withTemplate: "\n"
        )
        return decodeEntities(stripped)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
