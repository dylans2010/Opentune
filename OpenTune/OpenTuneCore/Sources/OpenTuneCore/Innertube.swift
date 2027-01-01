import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public actor Innertube {
    public static let shared = Innertube()

    public struct PlayerClient: Sendable {
        let name: String
        let version: String
        let id: String
        let userAgent: String
        var osName: String?
        var osVersion: String?
        var deviceMake: String?
        var deviceModel: String?
        var androidSdkVersion: Int?

        var tag: String { "\(name)/\(version)" }

        static let visionOS = PlayerClient(
            name: "VISIONOS", version: "1.02", id: "101",
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            osName: "visionOS", osVersion: "26.5.23O471", deviceMake: "Apple", deviceModel: "RealityDevice17,1"
        )
        static let iosLegacy = PlayerClient(
            name: "IOS", version: "20.10.4", id: "5",
            userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            osName: "iPhone", osVersion: "18.3.2.22D82", deviceMake: "Apple", deviceModel: "iPhone16,2"
        )
        static let ios = PlayerClient(
            name: "IOS", version: "21.26.4", id: "5",
            userAgent: "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            osName: "iPhone", osVersion: "18.3.2.22D82", deviceMake: "Apple", deviceModel: "iPhone16,2"
        )
        static let iosRecent = PlayerClient(
            name: "IOS", version: "21.29.1", id: "5",
            userAgent: "com.google.ios.youtube/21.29.1 (iPhone16,2; U; CPU iOS 18_5 like Mac OS X;)",
            osName: "iPhone", osVersion: "18.5.22F70", deviceMake: "Apple", deviceModel: "iPhone16,2"
        )
        static let androidVR = PlayerClient(
            name: "ANDROID_VR", version: "1.65.10", id: "28",
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            osName: "Android", osVersion: "12L", deviceMake: "Oculus", deviceModel: "Quest 3", androidSdkVersion: 32
        )
        static let android = PlayerClient(
            name: "ANDROID", version: "20.10.38", id: "3",
            userAgent: "com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip",
            osName: "Android", osVersion: "14", androidSdkVersion: 34
        )
        /// which carry label, copyright and contributor credits. It is never
        static let web = PlayerClient(
            name: "WEB", version: "2.20260701.00.00", id: "1",
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        )
    }

    public struct Stream: Sendable {
        public let url: URL
        public let headers: [String: String]
        public let isHLS: Bool
        public let mimeType: String?
        public let bitrate: Int?
        public let loudnessDb: Double?
        public let durationMs: Int64?
        public var contentLength: Int64? = nil
        public let resolvedAt: Date
        public var clientName: String? = nil
        public var servesWholeFile: Bool = false

        public init(
            url: URL,
            headers: [String: String],
            isHLS: Bool,
            mimeType: String?,
            bitrate: Int?,
            loudnessDb: Double?,
            durationMs: Int64?,
            contentLength: Int64? = nil,
            resolvedAt: Date = Date()
        ) {
            self.url = url
            self.headers = headers
            self.isHLS = isHLS
            self.mimeType = mimeType
            self.bitrate = bitrate
            self.loudnessDb = loudnessDb
            self.durationMs = durationMs
            self.contentLength = contentLength
            self.resolvedAt = resolvedAt
        }

        public var expirationDate: Date? {
            if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
               let raw = items.first(where: { $0.name == "expire" })?.value,
               let epoch = TimeInterval(raw), epoch > 0 {
                return Date(timeIntervalSince1970: epoch)
            }
            let path = url.path
            if let range = path.range(of: "/expire/") {
                let tail = path[range.upperBound...]
                let digits = tail.prefix { $0.isNumber }
                if let epoch = TimeInterval(digits), epoch > 0 {
                    return Date(timeIntervalSince1970: epoch)
                }
            }
            return nil
        }

        public func isUsable(at now: Date = Date(), safetyMargin: TimeInterval = 90, maxAge: TimeInterval = 1_800) -> Bool {
            if now.timeIntervalSince(resolvedAt) > maxAge {
                return false
            }
            if let exp = expirationDate {
                return exp.timeIntervalSince(now) > safetyMargin
            }
            return now.timeIntervalSince(resolvedAt) < 600
        }
    }

    public enum Failure: Error, CustomStringConvertible, Sendable {
        case unplayable(String)
        case badResponse(Int)
        case noStream
        case rateLimited(retryAfterSeconds: Int?)

        public var description: String {
            switch self {
            case let .unplayable(r): return r
            case let .rateLimited(seconds): return seconds.map { "YouTube asked to wait \($0) seconds" } ?? "YouTube is limiting requests"
            case let .badResponse(code): return "YouTube answered \(code)"
            case .noStream: return "No stream this phone can play"
            }
        }
    }

    static let webRemixVersion = "1.20260707.12.00"
    static let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
    static let musicBase = "https://music.youtube.com/youtubei/v1"
    static let youtubeBase = "https://www.youtube.com/youtubei/v1"

    private static let primaryPlayerClient: PlayerClient = .visionOS
    private static let allPlayerClients: [PlayerClient] = [.visionOS, .iosRecent, .ios, .iosLegacy, .androidVR, .android]
    private static let restrictedClientCooldown: TimeInterval = 1_800
    private static let streamRequests = AsyncRequestDeduplicator<String, Stream>()
    private static let visitorDataKey = "innertube.visitorData"

    private let session: URLSession
    private var visitorData: String?
    private var visitorTask: Task<Void, Never>?
    private var restrictedClients: [String: Date] = [:]
    private var streamCache: [String: Stream] = [:]
    private var streamOrder: [String] = []
    private var descriptionCache: [String: String] = [:]
    private var descriptionOrder: [String] = []
    private static let maxCachedDescriptions = 24
    private static let maxCachedStreams = 48
    public var language = "en"
    public var region = "US"

    public init(session: URLSession = OpenTuneNetwork.apiSession) {
        self.session = session
        self.visitorData = UserDefaults.standard.string(forKey: Self.visitorDataKey)
    }

    private func storeVisitorData(_ value: String) {
        guard !value.isEmpty else { return }
        visitorData = value
        UserDefaults.standard.set(value, forKey: Self.visitorDataKey)
    }

    public var localeKey: String { "\(language)-\(region)" }

    public func setLocale(language: String, region: String) {
        self.language = language
        self.region = region
    }

    /// Fetches and stores the visitor session early (app launch / cache
    /// warmup) so the first search or stream request does not wait for it.
    public func prepare() async {
        await ensureVisitorData()
    }

    public func invalidateStream(_ videoId: String) {
        streamCache.removeValue(forKey: videoId)
        streamOrder.removeAll { $0 == videoId }
    }

    public func reportStreamBlocked(_ videoId: String) {
        if let stream = streamCache[videoId], !stream.isHLS, stream.isUsable(),
           let client = stream.clientName,
           !stream.servesWholeFile || client == Self.primaryPlayerClient.tag {
            restrictedClients[client] = Date().addingTimeInterval(Self.restrictedClientCooldown)
        }
        invalidateStream(videoId)
    }

    private func isRestricted(_ client: PlayerClient, at now: Date = Date()) -> Bool {
        guard let until = restrictedClients[client.tag] else { return false }
        if until > now { return true }
        restrictedClients[client.tag] = nil
        return false
    }

    public func clearStreamCache() {
        streamCache.removeAll()
        streamOrder.removeAll()
    }

    public func cachedStream(_ videoId: String, requireDownloadable: Bool = false) -> Stream? {
        guard let cached = streamCache[videoId] else { return nil }
        if !cached.isUsable() {
            invalidateStream(videoId)
            return nil
        }
        if requireDownloadable && cached.isHLS {
            return nil
        }
        return cached
    }

    private func rememberStream(_ stream: Stream, for videoId: String) {
        streamCache[videoId] = stream
        streamOrder.removeAll { $0 == videoId }
        streamOrder.append(videoId)
        while streamOrder.count > Self.maxCachedStreams {
            let evicted = streamOrder.removeFirst()
            streamCache.removeValue(forKey: evicted)
        }
    }

    public func home() async throws -> JSON { try await postMusic("browse", ["browseId": "FEmusic_home"]) }

    public func browse(_ browseId: String, params: String? = nil) async throws -> JSON {
        var body: [String: Any] = ["browseId": browseId]
        if let params { body["params"] = params }
        return try await postMusic("browse", body)
    }

    public func continuation(_ token: String) async throws -> JSON {
        try await postMusic("browse", ["continuation": token], query: ["ctoken": token, "continuation": token, "type": "next"])
    }

    public func search(_ query: String, params: String? = nil, retry: RetryPolicy = .default) async throws -> JSON {
        var body: [String: Any] = ["query": query]
        if let params { body["params"] = params }
        return try await postMusic("search", body, retry: retry, interactive: true)
    }

    public func searchContinuation(_ token: String, retry: RetryPolicy = .default) async throws -> JSON {
        try await postMusic("search", [:], query: ["ctoken": token, "continuation": token, "type": "next"], retry: retry, interactive: true)
    }

    public func searchSuggestions(_ input: String) async throws -> JSON {
        try await postMusic("music/get_search_suggestions", ["input": input], interactive: true)
    }

    public func next(_ videoId: String) async throws -> JSON {
        try await postMusic("next", ["videoId": videoId, "playlistId": "RDAMVM\(videoId)", "isAudioOnly": true])
    }

    /// Resolves the release (album / single / EP) containing `videoId` from its
    /// watch-next response, so the player can navigate to the correct release
    /// without a text search. Nil when the catalog doesn't publish one.
    public func releaseBrowse(for videoId: String) async -> (browseId: String, title: String?)? {
        guard let response = try? await next(videoId) else { return nil }
        return InnertubeParser.releaseCredit(inNextResponse: response, for: videoId)
    }

    /// label, copyright and contributor lines YouTube publishes on art tracks.
    public func videoDescription(_ videoId: String) async -> String? {
        if let cached = descriptionCache[videoId] { return cached.isEmpty ? nil : cached }
        let text = try? await postPlayer(videoId, Self.PlayerClient.web)
        let raw = text?.o("videoDetails").s("shortDescription")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        descriptionCache[videoId] = raw
        descriptionOrder.removeAll { $0 == videoId }
        descriptionOrder.append(videoId)
        while descriptionOrder.count > Self.maxCachedDescriptions {
            descriptionCache.removeValue(forKey: descriptionOrder.removeFirst())
        }
        return raw.isEmpty ? nil : raw
    }

    public func alternateDownloadableStream(_ videoId: String, excluding current: Stream) async throws -> Stream {
        var candidates: [Stream] = []
        for client in Self.allPlayerClients {
            let response = try? await postPlayer(videoId, client)
            guard let response else { continue }
            let responseStreams = Self.pickDownloadableAudioStreams(response, client: client)
            for picked in responseStreams where picked.url != current.url {
                if !candidates.contains(where: { $0.url == picked.url }) {
                    candidates.append(picked)
                }
            }
        }
        if let match = candidates.first(where: { candidate in
            candidate.mimeType != current.mimeType && (candidate.bitrate ?? 0) > 0
        }) {
            return match
        }
        if let differentEncoding = candidates.first(where: { $0.mimeType != current.mimeType }) {
            return differentEncoding
        }
        if let lowerBitrate = candidates.first(where: { stream in
            guard let currentBitrate = current.bitrate, let candidateBitrate = stream.bitrate else { return false }
            return candidateBitrate < currentBitrate
        }) {
            return lowerBitrate
        }
        guard let fallback = candidates.first else { throw Failure.noStream }
        return fallback
    }

    public func stream(_ videoId: String, forceRefresh: Bool = false, preferDirectFile: Bool = false) async throws -> Stream {
        if forceRefresh || preferDirectFile {
            invalidateStream(videoId)
        } else if let cached = cachedStream(videoId, requireDownloadable: false) {
            return cached
        }
        let dedupKey = "\(videoId)|\(preferDirectFile ? "file" : "any")|\(forceRefresh ? "fresh" : "std")"
        return try await Self.streamRequests.execute(key: dedupKey) { [self] in
            try await self.resolveStream(videoId, preferDirectFile: preferDirectFile)
        }
    }

    #if DEBUG
    public struct ClientBenchmarkRow: Codable, Sendable {
        public let client: String
        public let song: String
        public let postMs: Double?
        public let postStatus: String?
        public let probeMs: Double?
        public let probeResult: Bool?
        public let firstChunkMs: Double?
        public let totalMs: Double
        public let error: String?
    }

    /// Debug-only timing harness. Tests every player client on the same songs
    /// so we can keep the fastest client as the primary stream resolver.
    public func benchmarkPlayerClients(videoIds: [String]) async -> [ClientBenchmarkRow] {
        await ensureVisitorData()
        var rows: [ClientBenchmarkRow] = []
        let clock = ContinuousClock()
        func elapsedMs(_ duration: Duration) -> Double {
            let parts = duration.components
            return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        }
        for videoId in videoIds {
            for client in Self.allPlayerClients {
                let totalStart = clock.now
                var postMs: Double?
                var status: String?
                var probeMs: Double?
                var probeResult: Bool?
                var firstChunkMs: Double?
                var failure: String?
                do {
                    let postStart = clock.now
                    let response = try await postPlayer(videoId, client)
                    postMs = elapsedMs(clock.now - postStart)
                    let playability = response.o("playabilityStatus").s("status") ?? "missing"
                    status = playability
                    guard playability == "OK" else {
                        failure = response.o("playabilityStatus").s("reason") ?? playability
                        rows.append(ClientBenchmarkRow(client: client.tag, song: videoId, postMs: postMs, postStatus: status, probeMs: nil, probeResult: nil, firstChunkMs: nil, totalMs: elapsedMs(clock.now - totalStart), error: failure))
                        continue
                    }
                    if let picked = Self.pickStream(response, client: client) {
                        if picked.isHLS {
                            status = "OK/HLS"
                        } else {
                            let chunkStart = clock.now
                            var request = URLRequest(url: picked.url, timeoutInterval: 5)
                            for (key, value) in picked.headers { request.setValue(value, forHTTPHeaderField: key) }
                            request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
                            if let (data, response) = try? await OpenTuneNetwork.mediaSession.data(for: request),
                               let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty {
                                firstChunkMs = elapsedMs(clock.now - chunkStart)
                            } else {
                                firstChunkMs = nil
                            }
                            let probeStart = clock.now
                            probeResult = await servesWholeFile(picked)
                            probeMs = elapsedMs(clock.now - probeStart)
                        }
                    } else {
                        status = "OK/noStream"
                    }
                } catch {
                    failure = "\(error)"
                }
                let row = ClientBenchmarkRow(
                    client: client.tag,
                    song: videoId,
                    postMs: postMs,
                    postStatus: status,
                    probeMs: probeMs,
                    probeResult: probeResult,
                    firstChunkMs: firstChunkMs,
                    totalMs: elapsedMs(clock.now - totalStart),
                    error: failure
                )
                rows.append(row)
            }
        }
        return rows
    }
    #endif

    private enum ResolveAttempt: Sendable {
        case direct(Stream, clientTag: String)
        case partial(Stream, hls: Stream?, clientTag: String)
        case unprobed(Stream)
        case hls(Stream)
        case empty
        case failed(Failure?)
        case hedge
        case hlsGrace
    }

    /// Runs one player request and validates its stream. Non-primary clients
    /// must pass the whole-file range probe before their stream is trusted.
    private func attemptStream(videoId: String, client: PlayerClient) async -> ResolveAttempt {
        do {
            let response = try await postPlayer(videoId, client)
            let status = response.o("playabilityStatus").s("status")
            if let status, status != "OK" {
                return .failed(.unplayable(response.o("playabilityStatus").s("reason") ?? status))
            }
            guard let picked = Self.pickStream(response, client: client) else {
                return .empty
            }
            if picked.isHLS {
                return .hls(picked)
            }
            if client.tag == Self.primaryPlayerClient.tag {
                // Measured reliable on every tested song: VISIONOS returns a
                // whole-file direct stream, so skip the extra range probe.
                var stream = picked
                stream.servesWholeFile = true
                return .direct(stream, clientTag: client.tag)
            }
            let whole = await servesWholeFile(picked)
            if whole == true {
                var stream = picked
                stream.servesWholeFile = true
                return .direct(stream, clientTag: client.tag)
            }
            if whole == false {
                return .partial(picked, hls: Self.pickHLS(response, client: client), clientTag: client.tag)
            }
            // Range probe inconclusive: keep it as a fallback, not a winner.
            return .unprobed(picked)
        } catch let error as Failure {
            return .failed(error)
        } catch {
            return .failed(nil)
        }
    }

    private func resolveStream(_ videoId: String, preferDirectFile: Bool) async throws -> Stream {
        // Start the visitor session fetch in the background so it never delays
        // playback. Cache warmup calls prepare() so it is usually ready already.
        startVisitorFetchIfNeeded()
        let clients = Self.allPlayerClients
        var orderedClients: [PlayerClient] = []
        if !isRestricted(Self.primaryPlayerClient) { orderedClients.append(Self.primaryPlayerClient) }
        for client in clients where client.tag != Self.primaryPlayerClient.tag && !isRestricted(client) {
            orderedClients.append(client)
        }
        for client in clients where !orderedClients.contains(where: { $0.tag == client.tag }) {
            orderedClients.append(client)
        }

        var fallbackHLS: Stream?
        var fallbackPartial: Stream?
        var fallbackUnprobed: Stream?
        var lastError: Error = Failure.noStream
        var rateLimitFailure: Failure?
        let startedAt = Date()
        let hedgeDelayMs = 260
        let hlsGraceMs = 420

        var nextClientIndex = 0
        var inFlight = 0
        var hlsGraceScheduled = false

        // Race the player clients instead of waiting on each one in turn. The
        // primary client starts first, the next ones are hedged in after a
        // short delay, and the first verified whole-file direct stream wins.
        // An HLS manifest is held for a short grace period so a fast direct
        // stream can still beat it; otherwise playback starts without a wait.
        let outcome: Stream? = await withTaskGroup(of: ResolveAttempt.self, returning: Stream?.self) { group in
            func launchNext() {
                guard nextClientIndex < orderedClients.count else { return }
                let client = orderedClients[nextClientIndex]
                nextClientIndex += 1
                inFlight += 1
                group.addTask { [self] in await self.attemptStream(videoId: videoId, client: client) }
            }
            func scheduleTick(_ milliseconds: Int) {
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(milliseconds))
                    return .hedge
                }
            }
            func finish(_ stream: Stream) -> Stream? {
                group.cancelAll()
                return stream
            }

            launchNext()
            if nextClientIndex < orderedClients.count { scheduleTick(hedgeDelayMs) }

            while inFlight > 0 {
                guard let attempt = await group.next() else { break }
                switch attempt {
                case .direct(let stream, let tag):
                    restrictedClients[tag] = nil
                    return finish(stream)
                case .partial(let stream, let hls, let tag):
                    restrictedClients[tag] = Date().addingTimeInterval(Self.restrictedClientCooldown)
                    if fallbackPartial == nil { fallbackPartial = stream }
                    if fallbackHLS == nil, let hls { fallbackHLS = hls }
                    lastError = Failure.badResponse(403)
                    inFlight -= 1
                    if nextClientIndex < orderedClients.count { launchNext() }
                case .unprobed(let stream):
                    if fallbackUnprobed == nil { fallbackUnprobed = stream }
                    inFlight -= 1
                    if nextClientIndex < orderedClients.count { launchNext() }
                case .hls(let stream):
                    if fallbackHLS == nil { fallbackHLS = stream }
                    inFlight -= 1
                    if !preferDirectFile, !hlsGraceScheduled {
                        hlsGraceScheduled = true
                        group.addTask {
                            try? await Task.sleep(for: .milliseconds(hlsGraceMs))
                            return .hlsGrace
                        }
                    }
                    if nextClientIndex < orderedClients.count { launchNext() }
                case .failed(let failure):
                    if case .some(.rateLimited) = failure { rateLimitFailure = failure }
                    inFlight -= 1
                    if nextClientIndex < orderedClients.count { launchNext() }
                case .empty:
                    lastError = Failure.noStream
                    inFlight -= 1
                    if nextClientIndex < orderedClients.count { launchNext() }
                case .hedge:
                    if inFlight > 0, inFlight < 3, nextClientIndex < orderedClients.count {
                        launchNext()
                        if nextClientIndex < orderedClients.count, inFlight < 3 {
                            scheduleTick(hedgeDelayMs)
                        }
                    } else if inFlight > 0, nextClientIndex < orderedClients.count {
                        scheduleTick(400)
                    }
                case .hlsGrace:
                    if let hls = fallbackHLS {
                        return finish(hls)
                    }
                }
            }
            group.cancelAll()
            return nil
        }

        if let outcome {
            if !outcome.isHLS {
                // HLS streams are not restricted and need no extra bookkeeping.
                restrictedClients[outcome.clientName ?? ""] = nil
            }
            rememberStream(outcome, for: videoId)
            #if DEBUG
            let totalMs = Int(Date().timeIntervalSince(startedAt) * 1000)
            NSLog("INNERTUBE_STREAM song=%@ client=%@ totalMs=%d isHLS=%d", videoId, outcome.clientName ?? "?", totalMs, outcome.isHLS ? 1 : 0)
            #endif
            return outcome
        }
        if preferDirectFile {
            if fallbackPartial != nil { throw Failure.badResponse(403) }
            if let fallbackHLS {
                rememberStream(fallbackHLS, for: videoId)
                return fallbackHLS
            }
            if let fallbackUnprobed {
                rememberStream(fallbackUnprobed, for: videoId)
                return fallbackUnprobed
            }
        } else if let fallback = fallbackHLS ?? fallbackUnprobed ?? fallbackPartial {
            rememberStream(fallback, for: videoId)
            return fallback
        }
        if let rateLimitFailure { throw rateLimitFailure }
        try Task.checkCancellation()
        throw lastError
    }

    private func servesWholeFile(_ stream: Stream) async -> Bool? {
        guard !stream.isHLS, let length = stream.contentLength, length > 4 else { return nil }
        var request = URLRequest(url: stream.url, timeoutInterval: 2)
        for (key, value) in stream.headers { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("bytes=\(length - 2)-\(length - 1)", forHTTPHeaderField: "Range")
        guard let (_, response) = try? await OpenTuneNetwork.mediaSession.data(for: request),
              let code = (response as? HTTPURLResponse)?.statusCode else { return nil }
        if code == 403 || code == 410 { return false }
        return (200..<300).contains(code) ? true : nil
    }

    /// Single-flight visitor session fetch. The actor keeps one task so a
    /// search and a stream request never start two visitor requests at once.
    private func startVisitorFetchIfNeeded() {
        guard visitorData == nil, visitorTask == nil else { return }
        visitorTask = Task { [weak self] in
            guard let self else { return }
            await self.fetchVisitorData()
            await self.finishVisitorFetch()
        }
    }

    private func finishVisitorFetch() async {
        visitorTask = nil
    }

    private func ensureVisitorData() async {
        guard visitorData == nil else { return }
        startVisitorFetchIfNeeded()
        guard let task = visitorTask else { return }
        await task.value
    }

    private func fetchVisitorData() async {
        guard visitorData == nil else { return }
        let body: [String: Any] = ["context": ["client": ["clientName": "WEB_REMIX", "clientVersion": Self.webRemixVersion, "hl": language, "gl": region]]]
        let headers = [
            "Origin": "https://music.youtube.com",
            "Referer": "https://music.youtube.com/",
            "User-Agent": Self.webUserAgent,
            "X-YouTube-Client-Name": "67",
            "X-YouTube-Client-Version": Self.webRemixVersion,
        ]
        guard let json = try? await post("\(Self.musicBase)/visitor_id", body: body, headers: headers, query: [:], timeout: 3, interactive: true, retry: .none) else { return }
        if visitorData == nil, let value = json.o("responseContext").s("visitorData") { storeVisitorData(value) }
    }

    static func pickStream(_ response: JSON, client: PlayerClient) -> Stream? {
        let data = response.o("streamingData")
        let loudness = response.o("playerConfig").o("audioConfig")?["loudnessDb"]?.doubleValue
        let durationMs = response.o("videoDetails").s("lengthSeconds").flatMap { Int64($0) }.map { $0 * 1000 }
        let headers = ["User-Agent": client.userAgent]
        let audio = (data.a("adaptiveFormats") ?? []).filter { f in
            let mime = Optional(f).s("mimeType") ?? ""
            return (mime.hasPrefix("audio/mp4") || mime.hasPrefix("audio/webm")) && Optional(f).s("url") != nil
        }
        let mp4Audio = audio.filter { (Optional($0).s("mimeType") ?? "").hasPrefix("audio/mp4") }
        let pool = mp4Audio.isEmpty ? audio : mp4Audio
        if let best = pool.max(by: { ($0["bitrate"]?.doubleValue ?? 0) < ($1["bitrate"]?.doubleValue ?? 0) }),
           let s = Optional(best).s("url"), let url = URL(string: s) {
            var stream = Stream(url: url, headers: headers, isHLS: false, mimeType: Optional(best).s("mimeType"),
                                bitrate: best["bitrate"]?.doubleValue.map { Int($0) }, loudnessDb: loudness, durationMs: durationMs,
                                contentLength: Optional(best).s("contentLength").flatMap { Int64($0) })
            stream.clientName = client.tag
            return stream
        }
        return pickHLS(response, client: client)
    }

    static func pickDownloadableAudioStream(_ response: JSON, client: PlayerClient) -> Stream? {
        pickDownloadableAudioStreams(response, client: client).first
    }

    static func pickDownloadableAudioStreams(_ response: JSON, client: PlayerClient) -> [Stream] {
        let data = response.o("streamingData")
        let loudness = response.o("playerConfig").o("audioConfig")?["loudnessDb"]?.doubleValue
        let durationMs = response.o("videoDetails").s("lengthSeconds").flatMap { Int64($0) }.map { $0 * 1000 }
        let headers = ["User-Agent": client.userAgent]
        let audio = (data.a("adaptiveFormats") ?? []).filter { format in
            guard let mime = Optional(format).s("mimeType") else { return false }
            return (mime.hasPrefix("audio/mp4") || mime.hasPrefix("audio/webm")) && Optional(format).s("url") != nil
        }
        let ordered = audio.sorted {
            let lhs = (Optional($0).s("mimeType") ?? "").hasPrefix("audio/mp4") ? 1 : 0
            let rhs = (Optional($1).s("mimeType") ?? "").hasPrefix("audio/mp4") ? 1 : 0
            if lhs != rhs { return lhs > rhs }
            return ($0["bitrate"]?.doubleValue ?? 0) > ($1["bitrate"]?.doubleValue ?? 0)
        }
        return ordered.compactMap { candidate in
            guard let raw = Optional(candidate).s("url"), let url = URL(string: raw) else { return nil }
            var stream = Stream(
                url: url,
                headers: headers,
                isHLS: false,
                mimeType: Optional(candidate).s("mimeType"),
                bitrate: candidate["bitrate"]?.doubleValue.map { Int($0) },
                loudnessDb: loudness,
                durationMs: durationMs,
                contentLength: Optional(candidate).s("contentLength").flatMap { Int64($0) }
            )
            stream.clientName = client.tag
            return stream
        }
    }

    static func pickHLS(_ response: JSON, client: PlayerClient) -> Stream? {
        let data = response.o("streamingData")
        guard let hls = data.s("hlsManifestUrl"), let url = URL(string: hls) else { return nil }
        let loudness = response.o("playerConfig").o("audioConfig")?["loudnessDb"]?.doubleValue
        let durationMs = response.o("videoDetails").s("lengthSeconds").flatMap { Int64($0) }.map { $0 * 1000 }
        var stream = Stream(url: url, headers: ["User-Agent": client.userAgent], isHLS: true, mimeType: "application/x-mpegURL",
                            bitrate: nil, loudnessDb: loudness, durationMs: durationMs)
        stream.clientName = client.tag
        return stream
    }

    private func postMusic(
        _ endpoint: String, _ extras: [String: Any], query: [String: String] = [:], retry: RetryPolicy = .default, interactive: Bool = false
    ) async throws -> JSON {
        var client: [String: Any] = ["clientName": "WEB_REMIX", "clientVersion": Self.webRemixVersion, "hl": language, "gl": region]
        if let visitorData { client["visitorData"] = visitorData }
        var body = extras
        body["context"] = ["client": client, "user": ["lockedSafetyMode": false]]
        var headers = [
            "Origin": "https://music.youtube.com",
            "Referer": "https://music.youtube.com/",
            "X-Origin": "https://music.youtube.com",
            "User-Agent": Self.webUserAgent,
            "X-YouTube-Client-Name": "67",
            "X-YouTube-Client-Version": Self.webRemixVersion,
        ]
        if let visitorData { headers["X-Goog-Visitor-Id"] = visitorData }
        let json = try await post("\(Self.musicBase)/\(endpoint)", body: body, headers: headers, query: query, interactive: interactive, retry: retry)
        if visitorData == nil, let value = json.o("responseContext").s("visitorData") { storeVisitorData(value) }
        return json
    }

    private func postPlayer(_ videoId: String, _ c: PlayerClient) async throws -> JSON {
        var client: [String: Any] = ["clientName": c.name, "clientVersion": c.version, "hl": language, "gl": region]
        if let v = c.osName { client["osName"] = v }
        if let v = c.osVersion { client["osVersion"] = v }
        if let v = c.deviceMake { client["deviceMake"] = v }
        if let v = c.deviceModel { client["deviceModel"] = v }
        if let v = c.androidSdkVersion { client["androidSdkVersion"] = v }
        if let visitorData { client["visitorData"] = visitorData }
        let body: [String: Any] = ["context": ["client": client], "videoId": videoId, "contentCheckOk": true, "racyCheckOk": true]
        var headers = ["User-Agent": c.userAgent, "X-YouTube-Client-Name": c.id, "X-YouTube-Client-Version": c.version]
        if let visitorData { headers["X-Goog-Visitor-Id"] = visitorData }
        return try await post("\(Self.youtubeBase)/player", body: body, headers: headers, query: [:], timeout: 3, interactive: true, retry: .none)
    }

    private func post(
        _ url: String,
        body: [String: Any],
        headers: [String: String],
        query: [String: String],
        timeout: TimeInterval = 15,
        interactive: Bool = false,
        retry: RetryPolicy = .default
    ) async throws -> JSON {
        guard var components = URLComponents(string: url) else { throw Failure.badResponse(0) }
        components.queryItems = [URLQueryItem(name: "prettyPrint", value: "false")] + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let requestURL = components.url else { throw Failure.badResponse(0) }
        var request = URLRequest(url: requestURL, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("\(language)-\(region),\(language);q=0.9", forHTTPHeaderField: "Accept-Language")
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        var attempt = 0
        while true {
            try Task.checkCancellation()
            try await ProviderRateLimiter.innertube.acquire(interactive: interactive)
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                attempt += 1
                guard retry.isRetryable(error: error), let wait = retry.delay(forAttempt: attempt) else { throw error }
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if retry.isRetryable(status: code) {
                attempt += 1
                let retryAfter = RetryPolicy.parseRetryAfter(http?.value(forHTTPHeaderField: "Retry-After"))
                if code == 429 {
                    await ProviderRateLimiter.innertube.noteRateLimited(retryAfter: retryAfter)
                }
                if let wait = retry.delay(forAttempt: attempt, retryAfter: retryAfter) {
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    continue
                }
                if code == 429 { throw Failure.rateLimited(retryAfterSeconds: retryAfter.map { Int($0.rounded(.up)) }) }
            }
            guard (200..<300).contains(code) else { throw Failure.badResponse(code) }
            guard let json = JSON.parse(data) else { throw Failure.badResponse(code) }
            return json
        }
    }
}

/// Remembers artist profile pictures (header images, avatars, saved artist
/// photos) so album and single views can reject them at any size. Album and
/// song views must only ever show real cover art.
public enum ArtistArtworkRegistry {
    private final class Storage: @unchecked Sendable {
        private let lock = NSLock()
        private var keys = Set<String>()

        func register(_ key: String) {
            lock.lock()
            defer { lock.unlock() }
            if keys.count > 6000 { keys.removeAll(keepingCapacity: true) }
            keys.insert(key)
        }

        func contains(_ key: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return keys.contains(key)
        }
    }

    private static let storage = Storage()

    public static func register(_ urlString: String?) {
        guard let key = normalizedKey(urlString) else { return }
        storage.register(key)
    }

    public static func isArtistArtwork(_ urlString: String?) -> Bool {
        guard let key = normalizedKey(urlString) else { return false }
        return storage.contains(key)
    }

    private static func normalizedKey(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.hasPrefix("//") { value = "https:" + value }
        if value.hasPrefix("http://") { value = "https://" + value.dropFirst("http://".count) }
        if let hash = value.firstIndex(of: "#") { value = String(value[..<hash]) }
        if let query = value.firstIndex(of: "?") { value = String(value[..<query]) }
        if let equals = value.lastIndex(of: "="), let slash = value.lastIndex(of: "/"), equals > slash {
            value = String(value[..<equals])
        }
        return value.lowercased()
    }
}

public enum MusicRepository {
    private static let homeRequests = AsyncRequestDeduplicator<String, HomeFeedPayload>()
    private static let collectionRequests = AsyncRequestDeduplicator<String, CollectionPage>()
    private static let artistRequests = AsyncRequestDeduplicator<String, ArtistPage>()
    private static let searchRequests = AsyncRequestDeduplicator<String, [SearchResult]>()
    private static let suggestionRequests = AsyncRequestDeduplicator<String, [String]>()
    private static let radioRequests = AsyncRequestDeduplicator<String, [Song]>()
    private static let playlistTrackRequests = AsyncRequestDeduplicator<String, (page: CollectionPage, songs: [Song])>()

    public static func clearCaches() async {
        await CatalogCache.shared.purgeMemory()
        await SearchCache.shared.purgeMemory()
        await PlaylistCache.shared.purgeMemory()
    }

    public static func cachedHome(allowStale: Bool = true) async -> (shelves: [HomeShelf], continuation: String?, isFresh: Bool)? {
        let localeKey = await Innertube.shared.localeKey
        guard let cached = await CatalogCache.shared.cachedHome(localeKey: localeKey, allowStale: allowStale) else { return nil }
        return (cached.payload.shelves, cached.payload.continuation, cached.isFresh)
    }

    public static func home(forceRefresh: Bool = false) async throws -> (shelves: [HomeShelf], continuation: String?) {
        let localeKey = await Innertube.shared.localeKey
        if !forceRefresh, let cached = await CatalogCache.shared.cachedHome(localeKey: localeKey, allowStale: false) {
            return (cached.payload.shelves, cached.payload.continuation)
        }
        do {
            let payload = try await homeRequests.execute(key: localeKey) {
                let json = try await Innertube.shared.home()
                let built = HomeFeedPayload(
                    shelves: InnertubeParser.parseHome(json),
                    continuation: InnertubeParser.sectionListContinuation(json)
                )
                if !built.shelves.isEmpty {
                    await CatalogCache.shared.storeHome(built, localeKey: localeKey)
                }
                return built
            }
            return (payload.shelves, payload.continuation)
        } catch {
            if !forceRefresh, let stale = await CatalogCache.shared.cachedHome(localeKey: localeKey, allowStale: true) {
                return (stale.payload.shelves, stale.payload.continuation)
            }
            throw error
        }
    }

    public static func moreHome(_ token: String) async throws -> (shelves: [HomeShelf], continuation: String?) {
        let json = try await Innertube.shared.continuation(token)
        return (InnertubeParser.parseHomeContinuation(json), InnertubeParser.sectionListContinuation(json))
    }

    public static func cachedSearch(_ query: String, allowStale: Bool = true) async -> [SearchResult]? {
        await SearchCache.shared.cachedResults(for: query, allowStale: allowStale)?.results
    }

    public static func search(_ query: String, retry: RetryPolicy = .default, forceRefresh: Bool = false) async throws -> [SearchResult] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return [] }
        if !forceRefresh, let hit = await SearchCache.shared.cachedResults(for: key, allowStale: false) {
            return hit.results
        }
        do {
            return try await searchRequests.execute(key: key) {
                let results = InnertubeParser.parseSearch(try await Innertube.shared.search(query, retry: retry))
                await SearchCache.shared.storeResults(results, for: key)
                return results
            }
        } catch {
            if !forceRefresh, let stale = await SearchCache.shared.cachedResults(for: key, allowStale: true) {
                return stale.results
            }
            throw error
        }
    }

    public static func searchPage(_ query: String, params: String, retry: RetryPolicy = .default) async throws -> (results: [SearchResult], continuation: String?) {
        let json = try await Innertube.shared.search(query, params: params, retry: retry)
        return (InnertubeParser.parseSearch(json), InnertubeParser.searchContinuation(json))
    }

    public static func moreSearch(_ token: String, retry: RetryPolicy = .default) async throws -> (results: [SearchResult], continuation: String?) {
        let json = try await Innertube.shared.searchContinuation(token, retry: retry)
        return (InnertubeParser.parseSearch(json), InnertubeParser.searchContinuation(json))
    }

    public static func suggestions(_ input: String) async throws -> [String] {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return [] }
        if let hit = await SearchCache.shared.cachedSuggestions(for: key, allowStale: false) {
            return hit.suggestions
        }
        return try await suggestionRequests.execute(key: key) {
            let list = InnertubeParser.parseSearchSuggestions(try await Innertube.shared.searchSuggestions(input))
            await SearchCache.shared.storeSuggestions(list, for: key)
            return list
        }
    }

    public static func cachedCollection(_ browseId: String, allowStale: Bool = true) async -> (page: CollectionPage, isFresh: Bool)? {
        await CatalogCache.shared.cachedCollection(browseId, allowStale: allowStale)
    }

    public static func collection(_ browseId: String, forceRefresh: Bool = false) async throws -> CollectionPage {
        if !forceRefresh, let hit = await CatalogCache.shared.cachedCollection(browseId, allowStale: false) {
            return hit.page
        }
        do {
            return try await collectionRequests.execute(key: browseId) {
                let page = InnertubeParser.parseCollection(try await Innertube.shared.browse(browseId))
                await CatalogCache.shared.storeCollection(page, browseId: browseId)
                return page
            }
        } catch {
            if !forceRefresh, let stale = await CatalogCache.shared.cachedCollection(browseId, allowStale: true) {
                return stale.page
            }
            throw error
        }
    }

    public static func playlistAllTracks(_ browseId: String, limit: Int = 20_000, forceRefresh: Bool = false) async throws -> (page: CollectionPage, songs: [Song]) {
        if !forceRefresh, let cached = await PlaylistCache.shared.cachedPlaylistTracks(browseId: browseId, allowStale: false) {
            return (cached.page, Array(cached.songs.prefix(limit)))
        }
        let resolved = try await playlistTrackRequests.execute(key: "\(browseId)|\(limit)") {
            let first = try await Innertube.shared.browse(browseId)
            let page = InnertubeParser.parseCollection(first)
            let credit = InnertubeParser.pageCredit(first)
            var (songs, token) = InnertubeParser.playlistTrackPage(first, credit: credit)
            if songs.isEmpty { songs = page.songs }
            var seenTokens = Set<String>()
            while let next = token, songs.count < limit, seenTokens.insert(next).inserted {
                try Task.checkCancellation()
                let json = try await Innertube.shared.continuation(next)
                let more = InnertubeParser.playlistTrackPage(json, credit: credit)
                guard !more.songs.isEmpty else { break }
                songs.append(contentsOf: more.songs)
                token = more.continuation
            }
            let capped = Array(songs.prefix(limit))
            await PlaylistCache.shared.storePlaylistTracks(page: page, songs: capped, browseId: browseId)
            return (page: page, songs: capped)
        }
        return resolved
    }

    public static func browseItems(_ browseId: String) async throws -> [ShelfItem] {
        InnertubeParser.parseBrowseItems(try await Innertube.shared.browse(browseId))
    }

    public static func cachedArtist(_ browseId: String, allowStale: Bool = true) async -> (page: ArtistPage, isFresh: Bool)? {
        await CatalogCache.shared.cachedArtist(browseId, allowStale: allowStale)
    }

    public static func artist(_ browseId: String, forceRefresh: Bool = false) async throws -> ArtistPage {
        if !forceRefresh, let hit = await CatalogCache.shared.cachedArtist(browseId, allowStale: false) {
            ArtistArtworkRegistry.register(hit.page.thumbnailUrl)
            return hit.page
        }
        do {
            return try await artistRequests.execute(key: browseId) {
                let page = InnertubeParser.parseArtist(try await Innertube.shared.browse(browseId))
                ArtistArtworkRegistry.register(page.thumbnailUrl)
                await CatalogCache.shared.storeArtist(page, browseId: browseId)
                return page
            }
        } catch {
            if !forceRefresh, let stale = await CatalogCache.shared.cachedArtist(browseId, allowStale: true) {
                ArtistArtworkRegistry.register(stale.page.thumbnailUrl)
                return stale.page
            }
            throw error
        }
    }

    public static func radio(after song: Song, forceRefresh: Bool = false) async throws -> [Song] {
        if !forceRefresh, let hit = await CatalogCache.shared.cachedRadio(videoId: song.videoId, allowStale: false) {
            return hit.songs
        }
        return try await radioRequests.execute(key: song.videoId) {
            let queue = InnertubeParser.parseWatchQueue(try await Innertube.shared.next(song.videoId))
            let music = queue.filter { !$0.isVideo || song.isVideo }
            let resolved = music.isEmpty ? queue : music
            if !resolved.isEmpty {
                await CatalogCache.shared.storeRadio(resolved, videoId: song.videoId)
            }
            return resolved
        }
    }

    @discardableResult
    public static func prefetchStream(for song: Song) async -> Bool {
        guard !song.videoId.isEmpty else { return false }
        guard !song.isLocalTrack else { return true }
        if await Innertube.shared.cachedStream(song.videoId) != nil { return true }
        guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return false }
        do {
            _ = try await BackgroundWorkCoordinator.shared.run(lane: .playback, priority: .upcomingPlayback) {
                try await Innertube.shared.stream(song.videoId)
            }
            return true
        } catch {
            return false
        }
    }
}
