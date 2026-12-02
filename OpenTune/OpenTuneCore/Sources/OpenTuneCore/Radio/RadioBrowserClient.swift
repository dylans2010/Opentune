import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Thin, defensive client for the Radio Browser public directory.
///
/// Every call runs off the main actor, validates the HTTP status, caps the
/// response size and keeps an unknown number of malformed stations from
/// failing the whole response.
public actor RadioBrowserClient {
    public static let defaultUserAgent = "OpenTune/0.2 (https://github.com/opentune)"

    public static let defaultHosts: [URL] = [
        "https://de1.api.radio-browser.info",
        "https://nl1.api.radio-browser.info",
    ].compactMap(URL.init(string:))

    private let session: URLSession
    private let hosts: [URL]
    private let userAgent: String
    private let requestTimeout: TimeInterval
    private let probeTimeout: TimeInterval
    private let maxResponseBytes: Int
    private var preferredHostIndex = 0

    public init(
        session: URLSession = RadioBrowserClient.makeSession(),
        hosts: [URL] = RadioBrowserClient.defaultHosts,
        userAgent: String = RadioBrowserClient.defaultUserAgent
    ) {
        self.session = session
        self.hosts = hosts.isEmpty ? RadioBrowserClient.defaultHosts : hosts
        self.userAgent = userAgent
        self.requestTimeout = 20
        self.probeTimeout = 12
        self.maxResponseBytes = 6 * 1_024 * 1_024
    }

    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": defaultUserAgent]
        return URLSession(configuration: configuration)
    }

    // MARK: Stations

    public func search(_ filter: RadioFilter) async throws -> [RadioStation] {
        let data = try await get("/json/stations/search", query: filter.queryItems)
        return try RadioStation.decodeStations(from: data)
    }

    public func topStations(limit: Int = 50) async throws -> [RadioStation] {
        let value = Self.clampLimit(limit, maximum: 250)
        let data = try await get("/json/stations/topclick/\(value)")
        return try RadioStation.decodeStations(from: data)
    }

    public func stations(byTag tag: String, limit: Int = 24, offset: Int = 0) async throws -> [RadioStation] {
        guard !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return try await search(RadioFilter(tag: tag, limit: limit, offset: offset))
    }

    public func stations(byCountry country: String, limit: Int = 24, offset: Int = 0) async throws -> [RadioStation] {
        guard !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return try await search(RadioFilter(country: country, limit: limit, offset: offset))
    }

    public func stations(byLanguage language: String, limit: Int = 24, offset: Int = 0) async throws -> [RadioStation] {
        guard !language.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return try await search(RadioFilter(language: language, limit: limit, offset: offset))
    }

    public func station(id: String) async throws -> RadioStation {
        guard let path = Self.stationPath("/json/stations/byuuid/", id) else {
            throw RadioCatalogError.invalidResponse
        }
        let data = try await get(path)
        let stations = try RadioStation.decodeStations(from: data)
        guard let station = stations.first else { throw RadioCatalogError.noStations }
        return station
    }

    // MARK: Facets

    public func tags(limit: Int = 50) async throws -> [RadioFacet] {
        let value = Self.clampLimit(limit, maximum: 500)
        let query = [
            URLQueryItem(name: "limit", value: String(value)),
            URLQueryItem(name: "order", value: "stationcount"),
            URLQueryItem(name: "reverse", value: "true"),
            URLQueryItem(name: "hidebroken", value: "true"),
        ]
        let data = try await get("/json/tags", query: query)
        return try RadioFacet.decodeFacets(from: data)
    }

    public func countries() async throws -> [RadioFacet] {
        let data = try await get("/json/countries", query: [URLQueryItem(name: "hidebroken", value: "true")])
        return try RadioFacet.decodeFacets(from: data)
    }

    public func languages() async throws -> [RadioFacet] {
        let data = try await get("/json/languages", query: [URLQueryItem(name: "hidebroken", value: "true")])
        return try RadioFacet.decodeFacets(from: data)
    }

    // MARK: Anonymous statistics (best effort)

    /// Reports a click to the directory. Failures are ignored on purpose.
    public func reportClick(stationID: String) async {
        guard let path = Self.stationPath("/json/url/", stationID) else { return }
        await postIgnoringErrors(path)
    }

    /// Votes for a station. Failures are ignored on purpose.
    public func vote(stationID: String) async {
        guard let path = Self.stationPath("/json/vote/", stationID) else { return }
        await postIgnoringErrors(path)
    }

    // MARK: Stream probe

    /// Checks that a stream answers and speaks a playable content type without
    /// downloading the stream. Uses a ranged GET so servers that reject HEAD
    /// still reply, and only reads the response headers.
    public func probeStream(_ url: URL) async -> RadioStreamProbe {
        guard RadioStation.supportedStreamURL(url.absoluteString) != nil else {
            return .failed("Unsupported stream URL")
        }
        var request = URLRequest(url: url, timeoutInterval: probeTimeout)
        request.httpMethod = "GET"
        request.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (bytes, response) = try await session.bytes(for: request)
            bytes.task.cancel()
            guard let http = response as? HTTPURLResponse else {
                return .failed("Invalid response")
            }
            guard http.statusCode == 200 || http.statusCode == 206 else {
                return .failed("HTTP \(http.statusCode)")
            }
            let rawType = http.value(forHTTPHeaderField: "Content-Type")
            guard RadioStreamContentType.isValid(rawType) else {
                return .failed("Unsupported content type: \(rawType ?? "unknown")")
            }
            return .reachable(contentType: RadioStreamContentType.normalized(rawType))
        } catch is CancellationError {
            return .failed("Cancelled")
        } catch let error as URLError {
            if error.code == .cancelled { return .failed("Cancelled") }
            return .failed(error.localizedDescription)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Transport

    private func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        try await send(path: path, query: query, method: "GET")
    }

    private func postIgnoringErrors(_ path: String) async {
        guard !Task.isCancelled else { return }
        _ = try? await send(path: path, query: [], method: "POST")
    }

    /// Sends a request, falling back to the next host only for transport
    /// failures (HTTP errors are reported as they are).
    private func send(path: String, query: [URLQueryItem], method: String) async throws -> Data {
        guard !hosts.isEmpty else { throw RadioCatalogError.offline }
        let start = preferredHostIndex % hosts.count
        var lastTransportError: URLError?
        for step in 0..<hosts.count {
            if Task.isCancelled { throw CancellationError() }
            let index = (start + step) % hosts.count
            do {
                let data = try await fetch(host: hosts[index], path: path, query: query, method: method)
                preferredHostIndex = index
                return data
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError {
                if Task.isCancelled { throw CancellationError() }
                lastTransportError = error
            } catch {
                throw error
            }
        }
        if lastTransportError != nil { throw RadioCatalogError.offline }
        throw RadioCatalogError.offline
    }

    private func fetch(host: URL, path: String, query: [URLQueryItem], method: String) async throws -> Data {
        guard let url = Self.makeURL(host: host, path: path, query: query) else {
            throw RadioCatalogError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = method
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw RadioCatalogError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw RadioCatalogError.server(http.statusCode)
        }
        if http.expectedContentLength > Int64(maxResponseBytes) {
            throw RadioCatalogError.invalidResponse
        }
        guard data.count <= maxResponseBytes else {
            throw RadioCatalogError.invalidResponse
        }
        return data
    }

    private static func makeURL(host: URL, path: String, query: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(url: host, resolvingAgainstBaseURL: false) else { return nil }
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        return components.url
    }

    private static func stationPath(_ prefix: String, _ id: String) -> String? {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let component = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return prefix + component
    }

    private static func clampLimit(_ limit: Int, maximum: Int) -> Int {
        min(max(limit, 1), maximum)
    }
}
