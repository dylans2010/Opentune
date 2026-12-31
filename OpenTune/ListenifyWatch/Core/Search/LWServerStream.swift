import Foundation

/// Direct YouTube Music server access for the watch. Search and stream
/// resolution run on the watch itself, so it can play new music without the
/// paired iPhone.
actor LWServerStreamClient {
    static let shared = LWServerStreamClient()

    private static let webRemixVersion = "1.20260707.12.00"
    private static let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
    private static let musicBase = "https://music.youtube.com/youtubei/v1"
    private static let youtubeBase = "https://www.youtube.com/youtubei/v1"

    private struct Client: Sendable {
        let name: String
        let version: String
        let id: String
        let userAgent: String
        var osName: String?
        var osVersion: String?
        var deviceMake: String?
        var deviceModel: String?
        var androidSDKVersion: Int?
    }

    private static let clients: [Client] = [
        Client(
            name: "VISIONOS", version: "1.02", id: "101",
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            osName: "visionOS", osVersion: "26.5.23O471", deviceMake: "Apple", deviceModel: "RealityDevice17,1"
        ),
        Client(
            name: "IOS", version: "21.29.1", id: "5",
            userAgent: "com.google.ios.youtube/21.29.1 (iPhone16,2; U; CPU iOS 18_5 like Mac OS X;)",
            osName: "iPhone", osVersion: "18.5.22F70", deviceMake: "Apple", deviceModel: "iPhone16,2"
        ),
        Client(
            name: "IOS", version: "21.26.4", id: "5",
            userAgent: "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            osName: "iPhone", osVersion: "18.3.2.22D82", deviceMake: "Apple", deviceModel: "iPhone16,2"
        ),
        Client(
            name: "IOS", version: "20.10.4", id: "5",
            userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            osName: "iPhone", osVersion: "18.3.2.22D82", deviceMake: "Apple", deviceModel: "iPhone16,2"
        ),
        Client(
            name: "ANDROID_VR", version: "1.65.10", id: "28",
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            osName: "Android", osVersion: "12L", deviceMake: "Oculus", deviceModel: "Quest 3", androidSDKVersion: 32
        ),
        Client(
            name: "ANDROID", version: "20.10.38", id: "3",
            userAgent: "com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip",
            osName: "Android", osVersion: "14", androidSDKVersion: 34
        ),
    ]

    private static let visitorDataKey = "innertube.visitorData"

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 12
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// Visitor data YouTube requires for player requests. Without it most
    /// clients answer LOGIN_REQUIRED ("Sign in to confirm you're not a bot")
    /// and the song cannot be resolved. Persisted so later launches skip the
    /// extra visitor request.
    private var visitorData: String? = UserDefaults.standard.string(forKey: visitorDataKey)

    private func ensureVisitorData() async {
        guard visitorData == nil else { return }
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": Self.webRemixVersion,
                    "hl": Locale.current.language.languageCode?.identifier ?? "en",
                    "gl": Locale.current.region?.identifier ?? "US",
                ],
            ],
        ]
        let headers = [
            "Origin": "https://music.youtube.com",
            "Referer": "https://music.youtube.com/",
            "User-Agent": Self.webUserAgent,
            "X-YouTube-Client-Name": "67",
            "X-YouTube-Client-Version": Self.webRemixVersion,
        ]
        guard let json = await post("\(Self.musicBase)/visitor_id", body: body, headers: headers, timeout: 4),
              let value = (json["responseContext"] as? [String: Any])?["visitorData"] as? String,
              !value.isEmpty else { return }
        visitorData = value
        UserDefaults.standard.set(value, forKey: Self.visitorDataKey)
    }

    // MARK: Search

    func search(query: String) async -> [LCWLibraryTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        // Warm the visitor for the next stream request without delaying search.
        if visitorData == nil { Task { await self.ensureVisitorData() } }
        var client: [String: Any] = [
            "clientName": "WEB_REMIX",
            "clientVersion": Self.webRemixVersion,
            "hl": Locale.current.language.languageCode?.identifier ?? "en",
            "gl": Locale.current.region?.identifier ?? "US",
        ]
        if let visitorData { client["visitorData"] = visitorData }
        let body: [String: Any] = [
            "context": [
                "client": client,
                "user": ["lockedSafetyMode": false],
            ],
            "query": trimmed,
        ]
        var headers = [
            "Origin": "https://music.youtube.com",
            "Referer": "https://music.youtube.com/",
            "X-Origin": "https://music.youtube.com",
            "User-Agent": Self.webUserAgent,
            "X-YouTube-Client-Name": "67",
            "X-YouTube-Client-Version": Self.webRemixVersion,
        ]
        if let visitorData { headers["X-Goog-Visitor-Id"] = visitorData }
        guard let json = await post("\(Self.musicBase)/search", body: body, headers: headers, timeout: 5) else { return [] }
        return Self.parseSearch(json)
    }

    private static func parseSearch(_ root: [String: Any]) -> [LCWLibraryTrack] {
        var rows: [[String: Any]] = []
        collectRows(root, into: &rows)
        var seen = Set<String>()
        var out: [LCWLibraryTrack] = []
        for row in rows {
            guard let videoID = videoID(in: row), !videoID.isEmpty, seen.insert(videoID).inserted else { continue }
            let title = titleText(in: row).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let subtitle = subtitleText(in: row)
            let parts = subtitle.components(separatedBy: "•")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let typeWords: Set<String> = ["song", "video", "album", "single", "ep", "artist", "playlist", "podcast", "episode"]
            let rowType = parts.first { typeWords.contains($0.lowercased()) }?.lowercased()
            if let rowType, rowType != "song" { continue }
            let durationText = parts.last.flatMap { parseClock($0) != nil ? $0 : nil } ?? fixedDuration(in: row)
            let duration = durationText.flatMap(parseClock) ?? 0
            let durationPart = durationText ?? ""
            let artist = parts.first {
                let lower = $0.lowercased()
                return !typeWords.contains(lower) && !$0.isEmpty && $0 != durationPart && parseClock($0) == nil
            } ?? "Unknown artist"
            let album = parts.dropFirst(2).first {
                $0 != durationPart && parseClock($0) == nil && !$0.lowercased().contains("play")
            } ?? ""
            let track = LCWTrackSnapshot(
                id: videoID,
                title: title,
                artist: artist,
                album: album,
                duration: duration,
                artworkID: thumbnailURL(in: row),
                providerID: "server",
                isExplicit: false,
                isLocal: false,
                isAvailableOffline: false
            )
            out.append(LCWLibraryTrack(track: track))
        }
        return out
    }

    private static func collectRows(_ node: Any, into rows: inout [[String: Any]]) {
        if let array = node as? [Any] {
            for item in array { collectRows(item, into: &rows) }
            return
        }
        guard let dict = node as? [String: Any] else { return }
        if let row = dict["musicResponsiveListItemRenderer"] as? [String: Any] {
            rows.append(row)
        }
        // Walk the known ordered paths first so relevance order is kept.
        // Song rows sit under itemSectionRenderer, which search results use
        // for every shelf after the top card.
        let keys = [
            "contents", "tabs", "tabbedSearchResultsRenderer", "twoColumnSearchResultsRenderer",
            "primaryContents", "tabRenderer", "content", "sectionListRenderer", "itemSectionRenderer",
            "musicShelfRenderer", "musicCardShelfRenderer", "items",
        ]
        for key in keys {
            if let next = dict[key] { collectRows(next, into: &rows) }
        }
    }

    private static func videoID(in row: [String: Any]) -> String? {
        if let data = row["playlistItemData"] as? [String: Any], let id = data["videoId"] as? String {
            return id
        }
        if let overlay = row["overlay"] as? [String: Any],
           let thumb = overlay["musicItemThumbnailOverlayRenderer"] as? [String: Any],
           let content = thumb["content"] as? [String: Any],
           let play = content["musicPlayButtonRenderer"] as? [String: Any],
           let endpoint = play["playNavigationEndpoint"] as? [String: Any],
           let watch = endpoint["watchEndpoint"] as? [String: Any],
           let id = watch["videoId"] as? String {
            return id
        }
        if let navigation = row["navigationEndpoint"] as? [String: Any],
           let watch = navigation["watchEndpoint"] as? [String: Any],
           let id = watch["videoId"] as? String {
            return id
        }
        return nil
    }

    private static func titleText(in row: [String: Any]) -> String {
        guard let columns = row["flexColumns"] as? [Any], let first = columns.first as? [String: Any],
              let renderer = first["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = renderer["text"] as? [String: Any],
              let runs = text["runs"] as? [Any] else { return "" }
        return runs.compactMap { ($0 as? [String: Any])?["text"] as? String }.joined()
    }

    private static func subtitleText(in row: [String: Any]) -> String {
        guard let columns = row["flexColumns"] as? [Any], columns.count > 1,
              let second = columns[1] as? [String: Any],
              let renderer = second["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = renderer["text"] as? [String: Any],
              let runs = text["runs"] as? [Any] else { return "" }
        return runs.compactMap { ($0 as? [String: Any])?["text"] as? String }.joined()
    }

    private static func fixedDuration(in row: [String: Any]) -> String? {
        guard let columns = row["fixedColumns"] as? [Any] else { return nil }
        for column in columns {
            guard let dict = column as? [String: Any],
                  let renderer = dict["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any],
                  let text = renderer["text"] as? [String: Any],
                  let runs = text["runs"] as? [Any] else { continue }
            let value = runs.compactMap { ($0 as? [String: Any])?["text"] as? String }.joined()
            if parseClock(value) != nil { return value }
        }
        return nil
    }

    private static func thumbnailURL(in row: [String: Any]) -> String? {
        guard let thumbnail = row["thumbnail"] as? [String: Any],
              let renderer = thumbnail["musicThumbnailRenderer"] as? [String: Any],
              let inner = renderer["thumbnail"] as? [String: Any],
              let thumbnails = inner["thumbnails"] as? [Any],
              let last = thumbnails.last as? [String: Any],
              let url = last["url"] as? String else { return nil }
        return url
    }

    private static func parseClock(_ value: String) -> Double? {
        let pieces = value.split(separator: ":")
        guard !pieces.isEmpty, pieces.count <= 3 else { return nil }
        var total = 0.0
        for piece in pieces {
            guard let number = Double(piece) else { return nil }
            total = total * 60 + number
        }
        return total
    }

    // MARK: Stream resolution

    func streamResource(songID: String) async -> WPEStreamResource? {
        let videoID = songID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !videoID.isEmpty else { return nil }
        await ensureVisitorData()
        var fallbackHLS: WPEStreamResource?
        var fallbackUnprobed: WPEStreamResource?
        for client in Self.clients {
            if Task.isCancelled { return nil }
            var context: [String: Any] = [
                "clientName": client.name,
                "clientVersion": client.version,
                "hl": Locale.current.language.languageCode?.identifier ?? "en",
                "gl": Locale.current.region?.identifier ?? "US",
            ]
            if let osName = client.osName { context["osName"] = osName }
            if let osVersion = client.osVersion { context["osVersion"] = osVersion }
            if let deviceMake = client.deviceMake { context["deviceMake"] = deviceMake }
            if let deviceModel = client.deviceModel { context["deviceModel"] = deviceModel }
            if let sdk = client.androidSDKVersion { context["androidSdkVersion"] = sdk }
            if let visitorData { context["visitorData"] = visitorData }
            let body: [String: Any] = [
                "context": ["client": context],
                "videoId": videoID,
                "contentCheckOk": true,
                "racyCheckOk": true,
            ]
            var headers = [
                "User-Agent": client.userAgent,
                "X-YouTube-Client-Name": client.id,
                "X-YouTube-Client-Version": client.version,
            ]
            if let visitorData { headers["X-Goog-Visitor-Id"] = visitorData }
            guard let json = await post("\(Self.youtubeBase)/player", body: body, headers: headers, timeout: 8) else { continue }
            if let status = (json["playabilityStatus"] as? [String: Any])?["status"] as? String,
               status != "OK" { continue }
            if let candidate = Self.pickStream(json, userAgent: client.userAgent) {
                // VISIONOS is the trusted primary on the phone too; benchmarks
                // showed its direct streams always serve the whole file.
                if client.name == "VISIONOS" {
                    return candidate.resource
                }
                // Other clients return a URL that only serves the first minute.
                // Probe the end of the file before handing it to AVPlayer; a
                // 403 means this client is restricted, so try the next one.
                let whole = await servesWholeFile(candidate)
                if whole == true { return candidate.resource }
                if whole == false {
                    if fallbackHLS == nil, let hls = Self.pickHLS(json, userAgent: client.userAgent) {
                        fallbackHLS = hls
                    }
                    continue
                }
                if fallbackUnprobed == nil { fallbackUnprobed = candidate.resource }
                if fallbackHLS == nil, let hls = Self.pickHLS(json, userAgent: client.userAgent) {
                    fallbackHLS = hls
                }
            } else if fallbackHLS == nil, let hls = Self.pickHLS(json, userAgent: client.userAgent) {
                fallbackHLS = hls
            }
        }
        return fallbackUnprobed ?? fallbackHLS
    }

    private struct StreamCandidate {
        let resource: WPEStreamResource
        let contentLength: Int64?
        let isHLS: Bool
    }

    private static func pickStream(_ response: [String: Any], userAgent: String) -> StreamCandidate? {
        let streaming = response["streamingData"] as? [String: Any]
        let formats = (streaming?["adaptiveFormats"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        let audio = formats.filter { format in
            let mime = format["mimeType"] as? String ?? ""
            return (mime.hasPrefix("audio/mp4") || mime.hasPrefix("audio/webm"))
                && (format["url"] as? String) != nil
        }
        let mp4 = audio.filter { ($0["mimeType"] as? String ?? "").hasPrefix("audio/mp4") }
        let pool = mp4.isEmpty ? audio : mp4
        if let best = pool.max(by: { bitrate($0) < bitrate($1) }),
           let raw = best["url"] as? String,
           let url = URL(string: raw) {
            let length = (best["contentLength"] as? String).flatMap { Int64($0) }
                ?? (best["contentLength"] as? NSNumber)?.int64Value
            return StreamCandidate(
                resource: WPEStreamResource(url: url, headers: ["User-Agent": userAgent]),
                contentLength: length,
                isHLS: false
            )
        }
        return nil
    }

    private static func pickHLS(_ response: [String: Any], userAgent: String) -> WPEStreamResource? {
        guard let streaming = response["streamingData"] as? [String: Any],
              let hls = streaming["hlsManifestUrl"] as? String,
              let url = URL(string: hls) else { return nil }
        return WPEStreamResource(url: url, headers: ["User-Agent": userAgent])
    }

    private func servesWholeFile(_ candidate: StreamCandidate) async -> Bool? {
        guard !candidate.isHLS, let length = candidate.contentLength, length > 4 else { return nil }
        var request = URLRequest(url: candidate.resource.url, timeoutInterval: 2)
        for (key, value) in candidate.resource.headers { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("bytes=\(length - 2)-\(length - 1)", forHTTPHeaderField: "Range")
        guard let (_, response) = try? await session.data(for: request),
              let code = (response as? HTTPURLResponse)?.statusCode else { return nil }
        if code == 403 || code == 410 { return false }
        return (200..<300).contains(code) ? true : nil
    }

    private static func bitrate(_ format: [String: Any]) -> Double {
        if let value = format["bitrate"] as? Double { return value }
        if let value = format["bitrate"] as? NSNumber { return value.doubleValue }
        if let value = format["bitrate"] as? String { return Double(value) ?? 0 }
        return 0
    }

    // MARK: HTTP

    private func post(
        _ urlString: String,
        body: [String: Any],
        headers: [String: String],
        timeout: TimeInterval = 6
    ) async -> [String: Any]? {
        guard let url = URL(string: urlString),
              let payload = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("\(Locale.current.language.languageCode?.identifier ?? "en")-\(Locale.current.region?.identifier ?? "US"),\(Locale.current.language.languageCode?.identifier ?? "en");q=0.9", forHTTPHeaderField: "Accept-Language")
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.httpBody = payload
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }
}
