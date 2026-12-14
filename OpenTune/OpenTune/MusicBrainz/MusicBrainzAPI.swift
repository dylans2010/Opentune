import CryptoKit
import Foundation
import OpenTuneCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum MusicBrainzAPIError: LocalizedError, Sendable {
    case featureDisabled
    case invalidURL
    case offline
    case httpStatus(Int)
    case decodingFailed
    case circuitOpen
    case rateLimited
    case invalidResponse
    case unauthorized

    var errorDescription: String? {
        switch self {
        case .featureDisabled: return String(localized: "Music metadata is unavailable.")
        case .invalidURL: return String(localized: "The music metadata request could not be constructed.")
        case .offline: return String(localized: "You're offline. Reconnect to load music metadata.")
        case let .httpStatus(status): return String(localized: "The music metadata service returned HTTP \(status).")
        case .decodingFailed: return String(localized: "The music metadata service sent a response Listenify couldn't read.")
        case .circuitOpen: return String(localized: "Music metadata is temporarily unavailable. Try again shortly.")
        case .rateLimited: return String(localized: "The music metadata service asked Listenify to slow down. Try again shortly.")
        case .invalidResponse: return String(localized: "This operation needs complete metadata that is not available.")
        case .unauthorized: return String(localized: "Permission was not granted.")
        }
    }
}

enum MusicBrainzRequestPriority: Int, Comparable, Sendable {
    case userInitiated = 0
    case visibleContent = 1
    case prefetch = 2
    case background = 3

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct MusicBrainzHTTPResponse: @unchecked Sendable {
    var data: Data
    var statusCode: Int
    var retryAfter: TimeInterval?
}

actor MusicBrainzRequestScheduler {
    static let shared = MusicBrainzRequestScheduler()

    private struct Pending {
        var priority: MusicBrainzRequestPriority
        var sequence: Int
        var continuation: CheckedContinuation<Void, Error>
    }

    private var gateBusy = false
    private var pending: [Pending] = []
    private var sequence = 0
    private var lastNetworkStart: Date?
    private var inFlight: [String: Task<MusicBrainzHTTPResponse, Error>] = [:]
    private var consecutiveFailures = 0
    private var circuitOpenUntil: Date?
    private let minimumInterval: TimeInterval = 1.05
    private let retryPolicy = RetryPolicy(maxRetries: 2, baseDelay: 1.2, maxDelay: 6, jitter: 0.25, maxRetryAfter: 20)

    private func acquire(priority: MusicBrainzRequestPriority) async throws {
        if !gateBusy {
            gateBusy = true
            return
        }
        sequence += 1
        let ticket = sequence
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                pending.append(Pending(priority: priority, sequence: ticket, continuation: continuation))
                pending.sort {
                    if $0.priority != $1.priority { return $0.priority < $1.priority }
                    return $0.sequence < $1.sequence
                }
            }
        } onCancel: {
            Task { await self.cancelPending(ticket) }
        }
    }

    private func cancelPending(_ ticket: Int) {
        guard let index = pending.firstIndex(where: { $0.sequence == ticket }) else { return }
        let request = pending.remove(at: index)
        request.continuation.resume(throwing: CancellationError())
    }

    private func release() {
        if let next = pending.first {
            pending.removeFirst()
            gateBusy = true
            next.continuation.resume()
        } else {
            gateBusy = false
        }
    }

    private func waitForNetworkSlot() async {
        if let lastNetworkStart {
            let wait = minimumInterval - Date().timeIntervalSince(lastNetworkStart)
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
            }
        }
        lastNetworkStart = Date()
    }

    func data(
        for request: URLRequest,
        key: String,
        priority: MusicBrainzRequestPriority,
        session: URLSession = OpenTuneNetwork.apiSession
    ) async throws -> MusicBrainzHTTPResponse {
        try Task.checkCancellation()
        if let existing = inFlight[key] {
            return try await existing.value
        }

        let task = Task<MusicBrainzHTTPResponse, Error> {
            try await acquire(priority: priority)
            defer { release() }
            try Task.checkCancellation()

            if let circuitOpenUntil, Date() < circuitOpenUntil {
                throw MusicBrainzAPIError.circuitOpen
            }

            var lastError: Error?
            for attempt in 0...retryPolicy.maxRetries {
                try Task.checkCancellation()
                await waitForNetworkSlot()
                do {
                    let (data, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw MusicBrainzAPIError.decodingFailed
                    }
                    if (200..<300).contains(http.statusCode) {
                        consecutiveFailures = 0
                        return MusicBrainzHTTPResponse(
                            data: data,
                            statusCode: http.statusCode,
                            retryAfter: RetryPolicy.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"))
                        )
                    }
                    if http.statusCode == 429 {
                        consecutiveFailures += 1
                        lastError = MusicBrainzAPIError.rateLimited
                    } else if retryPolicy.isRetryable(status: http.statusCode) {
                        consecutiveFailures += 1
                        lastError = MusicBrainzAPIError.httpStatus(http.statusCode)
                    } else {
                        consecutiveFailures = 0
                        throw MusicBrainzAPIError.httpStatus(http.statusCode)
                    }

                    if consecutiveFailures >= 3 {
                        circuitOpenUntil = Date().addingTimeInterval(120)
                    }
                    guard attempt < retryPolicy.maxRetries,
                          let delay = retryPolicy.delay(
                            forAttempt: attempt + 1,
                            retryAfter: RetryPolicy.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"))
                          ) else {
                        break
                    }
                    try await Task.sleep(for: .seconds(delay))
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as URLError {
                    if error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                        throw MusicBrainzAPIError.offline
                    }
                    if retryPolicy.isRetryable(error: error), attempt < retryPolicy.maxRetries,
                       let delay = retryPolicy.delay(forAttempt: attempt + 1) {
                        try await Task.sleep(for: .seconds(delay))
                        continue
                    }
                    lastError = error
                    break
                } catch {
                    throw error
                }
            }
            throw lastError ?? MusicBrainzAPIError.requestFailed
        }

        inFlight[key] = task
        do {
            let value = try await task.value
            inFlight.removeValue(forKey: key)
            return value
        } catch {
            inFlight.removeValue(forKey: key)
            throw error
        }
    }

    func cancelAll() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        for request in pending { request.continuation.resume(throwing: CancellationError()) }
        pending.removeAll()
    }
}

private extension MusicBrainzAPIError {
    static var requestFailed: MusicBrainzAPIError { .httpStatus(0) }
}

actor MusicBrainzCache: FeatureCacheParticipant {
    nonisolated let cacheID = "musicbrainz"
    nonisolated let cacheDisplayName = String(localized: "Music Metadata")

    private struct Entry: Codable, Sendable {
        var data: Data
        var storedAt: Date
        var ttl: TimeInterval
        var negative: Bool
        var key: String?
    }

    private let directory: URL
    private var memory: [String: Entry] = [:]
    private let memoryLimit = 96

    init(directory: URL? = nil) {
        self.directory = directory ?? FeatureCacheDirectory.url("MusicBrainz")
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    func data(forKey key: String, allowStale: Bool = false) -> Data? {
        let now = Date()
        if let entry = memory[key], entryIsUsable(entry, now: now, allowStale: allowStale) {
            return entry.negative ? nil : entry.data
        }
        let url = fileURL(forKey: key)
        guard let encoded = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry.self, from: encoded),
              entryIsUsable(entry, now: now, allowStale: allowStale) else {
            return nil
        }
        remember(entry, forKey: key)
        return entry.negative ? nil : entry.data
    }

    func isNegativeCached(forKey key: String) -> Bool {
        let now = Date()
        if let entry = memory[key] { return entry.negative && entryIsUsable(entry, now: now, allowStale: false) }
        guard let encoded = try? Data(contentsOf: fileURL(forKey: key)),
              let entry = try? JSONDecoder().decode(Entry.self, from: encoded) else { return false }
        return entry.negative && entryIsUsable(entry, now: now, allowStale: false)
    }

    func store(_ data: Data?, forKey key: String, ttl: TimeInterval, negative: Bool = false) {
        let entry = Entry(data: data ?? Data(), storedAt: Date(), ttl: ttl, negative: negative || data == nil, key: key)
        remember(entry, forKey: key)
        guard let encoded = try? JSONEncoder().encode(entry) else { return }
        try? encoded.write(to: fileURL(forKey: key), options: .atomic)
    }

    func removeAll() {
        memory.removeAll()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func removeMatching(_ needle: String) {
        for key in memory.keys where key.contains(needle) {
            memory.removeValue(forKey: key)
            try? FileManager.default.removeItem(at: fileURL(forKey: key))
        }
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files {
            guard let data = try? Data(contentsOf: file),
                  let entry = try? JSONDecoder().decode(Entry.self, from: data),
                  entry.key?.contains(needle) == true else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func entryIsUsable(_ entry: Entry, now: Date, allowStale: Bool) -> Bool {
        let age = now.timeIntervalSince(entry.storedAt)
        return age < entry.ttl || (allowStale && age < entry.ttl * 4)
    }

    private func remember(_ entry: Entry, forKey key: String) {
        if memory.count >= memoryLimit { memory.removeAll(keepingCapacity: true) }
        memory[key] = entry
    }

    private func fileURL(forKey key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).json")
    }

    func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: directory)
        return FeatureCacheMetrics(
            id: cacheID,
            displayName: cacheDisplayName,
            diskBytes: usage.bytes,
            diskEntries: usage.entries,
            memoryEntries: memory.count
        )
    }

    func purgeCacheMemory() async {
        memory.removeAll()
    }

    func clearCache() async {
        removeAll()
    }

    func pruneCache() async {
        FeatureCacheDirectory.prune(directory, maxBytes: 24 * 1024 * 1024, maxAge: 45 * 86_400)
    }
}

struct MusicBrainzAPIClient: Sendable {
    var scheduler: MusicBrainzRequestScheduler
    var cache: MusicBrainzCache

    static let baseURL = URL(string: "https://musicbrainz.org/ws/2/")!
    static let coverArtBaseURL = URL(string: "https://coverartarchive.org/")!
    static let userAgent = "Listenify/2.0 (https://github.com/dylans2010/Opentune; dylans2010/Opentune)"

    init(scheduler: MusicBrainzRequestScheduler = .shared, cache: MusicBrainzCache) {
        self.scheduler = scheduler
        self.cache = cache
    }

    private func data(
        path: String,
        query: [URLQueryItem],
        ttl: TimeInterval,
        priority: MusicBrainzRequestPriority,
        allowStale: Bool
    ) async throws -> Data {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents) else { throw MusicBrainzAPIError.featureDisabled }
        guard var components = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw MusicBrainzAPIError.invalidURL
        }
        components.queryItems = query + [URLQueryItem(name: "fmt", value: "json")]
        guard let url = components.url else { throw MusicBrainzAPIError.invalidURL }
        let cacheKey = "mb:" + url.absoluteString
        if await cache.isNegativeCached(forKey: cacheKey) { throw MusicBrainzAPIError.httpStatus(404) }
        if let cached = await cache.data(forKey: cacheKey, allowStale: allowStale) {
            return cached
        }

        var request = URLRequest(url: url, timeoutInterval: 18)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let response = try await scheduler.data(for: request, key: cacheKey, priority: priority)
            await cache.store(response.data, forKey: cacheKey, ttl: ttl)
            return response.data
        } catch let error as MusicBrainzAPIError {
            if case let .httpStatus(status) = error, status == 404 {
                await cache.store(nil, forKey: cacheKey, ttl: 6 * 3_600, negative: true)
            }
            if let stale = await cache.data(forKey: cacheKey, allowStale: true) { return stale }
            throw error
        } catch {
            if let stale = await cache.data(forKey: cacheKey, allowStale: true) { return stale }
            throw error
        }
    }

    private func decode<Value: Decodable>(
        _ type: Value.Type,
        path: String,
        query: [URLQueryItem] = [],
        ttl: TimeInterval = 86_400,
        priority: MusicBrainzRequestPriority = .visibleContent,
        allowStale: Bool = true
    ) async throws -> Value {
        let data = try await data(path: path, query: query, ttl: ttl, priority: priority, allowStale: allowStale)
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw MusicBrainzAPIError.decodingFailed
        }
    }

    func lookupArtist(_ id: String, inc: [String] = ["aliases", "tags", "artist-rels", "url-rels", "release-groups", "recording-rels", "work-rels"], priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzArtist {
        try await decode(MusicBrainzArtist.self, path: "artist/\(id)", query: [URLQueryItem(name: "inc", value: inc.joined(separator: " "))], ttl: 7 * 86_400, priority: priority)
    }

    func lookupArea(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzAreaDetail {
        try await decode(MusicBrainzAreaDetail.self, path: "area/\(id)", query: [URLQueryItem(name: "inc", value: "aliases url-rels artist-rels label-rels place-rels event-rels")], ttl: 14 * 86_400, priority: priority)
    }

    func lookupPlace(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzPlace {
        try await decode(MusicBrainzPlace.self, path: "place/\(id)", query: [URLQueryItem(name: "inc", value: "aliases url-rels artist-rels area-rels event-rels")], ttl: 14 * 86_400, priority: priority)
    }

    func lookupEvent(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzEvent {
        try await decode(MusicBrainzEvent.self, path: "event/\(id)", query: [URLQueryItem(name: "inc", value: "aliases url-rels artist-rels place-rels event-rels")], ttl: 3 * 86_400, priority: priority)
    }

    func lookupInstrument(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzInstrument {
        try await decode(MusicBrainzInstrument.self, path: "instrument/\(id)", query: [URLQueryItem(name: "inc", value: "aliases url-rels artist-rels")], ttl: 14 * 86_400, priority: priority)
    }

    func lookupSeries(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzSeries {
        try await decode(MusicBrainzSeries.self, path: "series/\(id)", query: [URLQueryItem(name: "inc", value: "aliases url-rels artist-rels release-group-rels release-rels work-rels")], ttl: 14 * 86_400, priority: priority)
    }

    func lookupURL(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzURLEntity {
        try await decode(MusicBrainzURLEntity.self, path: "url/\(id)", query: [URLQueryItem(name: "inc", value: "artist-rels release-rels release-group-rels recording-rels work-rels label-rels")], ttl: 14 * 86_400, priority: priority)
    }

    func lookupReleaseGroup(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzReleaseGroup {
        try await decode(MusicBrainzReleaseGroup.self, path: "release-group/\(id)", query: [URLQueryItem(name: "inc", value: "artists releases tags url-rels")], ttl: 7 * 86_400, priority: priority)
    }

    func lookupRelease(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzRelease {
        try await decode(MusicBrainzRelease.self, path: "release/\(id)", query: [URLQueryItem(name: "inc", value: "artists labels recordings release-groups artist-rels label-rels tags url-rels")], ttl: 7 * 86_400, priority: priority)
    }

    func lookupRecording(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzRecording {
        try await decode(MusicBrainzRecording.self, path: "recording/\(id)", query: [URLQueryItem(name: "inc", value: "artists releases work-rels artist-rels recording-rels place-rels area-rels url-rels tags isrcs")], ttl: 7 * 86_400, priority: priority)
    }

    func lookupWork(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzWork {
        try await decode(MusicBrainzWork.self, path: "work/\(id)", query: [URLQueryItem(name: "inc", value: "artist-rels work-rels recording-rels url-rels tags aliases")], ttl: 14 * 86_400, priority: priority)
    }

    func lookupLabel(_ id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzLabel {
        try await decode(MusicBrainzLabel.self, path: "label/\(id)", query: [URLQueryItem(name: "inc", value: "aliases tags url-rels label-rels artist-rels")], ttl: 14 * 86_400, priority: priority)
    }

    func browseReleaseGroups(artistID: String, type: String? = nil, limit: Int = 100, offset: Int = 0, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzSearchResponse<MusicBrainzReleaseGroup> {
        var query = [
            URLQueryItem(name: "artist", value: artistID),
            URLQueryItem(name: "inc", value: "artist-credits tags"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if let type { query.append(URLQueryItem(name: "type", value: type)) }
        return try await decode(MusicBrainzSearchResponse<MusicBrainzReleaseGroup>.self, path: "release-group", query: query, ttl: 86_400, priority: priority)
    }

    func browseReleases(releaseGroupID: String? = nil, artistID: String? = nil, labelID: String? = nil, limit: Int = 100, offset: Int = 0, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzSearchResponse<MusicBrainzRelease> {
        var query = [
            URLQueryItem(name: "inc", value: "artist-credits labels release-groups media"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if let releaseGroupID { query.append(URLQueryItem(name: "release-group", value: releaseGroupID)) }
        if let artistID { query.append(URLQueryItem(name: "artist", value: artistID)) }
        if let labelID { query.append(URLQueryItem(name: "label", value: labelID)) }
        return try await decode(MusicBrainzSearchResponse<MusicBrainzRelease>.self, path: "release", query: query, ttl: 86_400, priority: priority)
    }

    func browseRecordings(workID: String? = nil, artistID: String? = nil, limit: Int = 100, offset: Int = 0, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzSearchResponse<MusicBrainzRecording> {
        var query = [
            URLQueryItem(name: "inc", value: "artist-credits work-rels isrcs"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if let workID { query.append(URLQueryItem(name: "work", value: workID)) }
        if let artistID { query.append(URLQueryItem(name: "artist", value: artistID)) }
        return try await decode(MusicBrainzSearchResponse<MusicBrainzRecording>.self, path: "recording", query: query, ttl: 7 * 86_400, priority: priority)
    }

    func search<Payload: Codable & Sendable>(
        _ type: MusicBrainzEntityType,
        query: String,
        payload: Payload.Type,
        limit: Int = 25,
        offset: Int = 0,
        priority: MusicBrainzRequestPriority = .userInitiated
    ) async throws -> MusicBrainzSearchResponse<Payload> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return MusicBrainzSearchResponse(count: 0, offset: 0, results: []) }
        return try await decode(
            MusicBrainzSearchResponse<Payload>.self,
            path: type.rawValue,
            query: [
                URLQueryItem(name: "query", value: trimmed),
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
            ],
            ttl: 15 * 60,
            priority: priority,
            allowStale: true
        )
    }

    func rawGET(url: URL, key: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzHTTPResponse {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents) else { throw MusicBrainzAPIError.featureDisabled }
        var request = URLRequest(url: url, timeoutInterval: 18)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return try await scheduler.data(for: request, key: key, priority: priority)
    }

    func coverArt(releaseID: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzCoverArtResponse {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents) else { throw MusicBrainzAPIError.featureDisabled }
        let url = Self.coverArtBaseURL.appendingPathComponent("release/\(releaseID)")
        let cacheKey = "caa:" + url.absoluteString
        if await cache.isNegativeCached(forKey: cacheKey) { throw MusicBrainzAPIError.httpStatus(404) }
        if let cached = await cache.data(forKey: cacheKey, allowStale: true) {
            return try JSONDecoder().decode(MusicBrainzCoverArtResponse.self, from: cached)
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let response = try await scheduler.data(for: request, key: cacheKey, priority: priority)
            await cache.store(response.data, forKey: cacheKey, ttl: 7 * 86_400)
            do {
                return try JSONDecoder().decode(MusicBrainzCoverArtResponse.self, from: response.data)
            } catch {
                throw MusicBrainzAPIError.decodingFailed
            }
        } catch let error as MusicBrainzAPIError {
            if case let .httpStatus(status) = error, status == 404 {
                await cache.store(nil, forKey: cacheKey, ttl: 6 * 3_600, negative: true)
            }
            throw error
        }
    }

    func coverArtReleaseGroup(releaseGroupID: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzCoverArtResponse {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents) else { throw MusicBrainzAPIError.featureDisabled }
        let url = Self.coverArtBaseURL.appendingPathComponent("release-group/\(releaseGroupID)")
        let cacheKey = "caa:" + url.absoluteString
        if await cache.isNegativeCached(forKey: cacheKey) { throw MusicBrainzAPIError.httpStatus(404) }
        if let cached = await cache.data(forKey: cacheKey, allowStale: true) {
            return try JSONDecoder().decode(MusicBrainzCoverArtResponse.self, from: cached)
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let response = try await scheduler.data(for: request, key: cacheKey, priority: priority)
            await cache.store(response.data, forKey: cacheKey, ttl: 7 * 86_400)
            do {
                return try JSONDecoder().decode(MusicBrainzCoverArtResponse.self, from: response.data)
            } catch {
                throw MusicBrainzAPIError.decodingFailed
            }
        } catch let error as MusicBrainzAPIError {
            if case let .httpStatus(status) = error, status == 404 {
                await cache.store(nil, forKey: cacheKey, ttl: 6 * 3_600, negative: true)
            }
            throw error
        }
    }
}
