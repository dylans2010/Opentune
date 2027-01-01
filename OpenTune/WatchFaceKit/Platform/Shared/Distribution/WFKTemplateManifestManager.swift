import Foundation
import WatchFaceKitCore

/// Public, read-only configuration for Listenify's template distribution
/// service. It reads the existing `PKSUPABASEURL` and `PKSUPABASEANONKEY`
/// Info.plist values (publishable key only). No service-role credential is
/// ever stored or used by the app.
public struct WFKTemplateDistributionConfiguration: Equatable, Sendable {
    public var supabaseURL: URL?
    public var anonKey: String?
    public var functionName: String
    public var apiVersion: String
    public var channel: String

    public init(
        supabaseURL: URL?,
        anonKey: String?,
        functionName: String = WFKConstants.templateDistributionFunction,
        apiVersion: String = WFKConstants.templateDistributionAPIVersion,
        channel: String = WFKConstants.templateDistributionChannel
    ) {
        self.supabaseURL = supabaseURL
        self.anonKey = anonKey
        self.functionName = functionName
        self.apiVersion = apiVersion
        self.channel = channel
    }

    public static let unconfigured = WFKTemplateDistributionConfiguration(supabaseURL: nil, anonKey: nil)

    public static func fromInfoDictionary(_ info: [String: Any]?) -> WFKTemplateDistributionConfiguration {
        guard let info else { return .unconfigured }
        let rawURL = (info["PKSUPABASEURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = (info["PKSUPABASEANONKEY"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = rawURL.flatMap { URL(string: $0) }
        let key = (rawKey?.isEmpty == false) ? rawKey : nil
        return WFKTemplateDistributionConfiguration(supabaseURL: url, anonKey: key)
    }

    public static func live(bundle: Bundle = .main) -> WFKTemplateDistributionConfiguration {
        fromInfoDictionary(bundle.infoDictionary)
    }

    /// Distribution is usable only with an HTTPS base URL and a publishable
    /// key. Anything else disables remote templates and falls back to bundled,
    /// cached and imported templates.
    public var isConfigured: Bool {
        guard let url = supabaseURL,
              let key = anonKey, !key.isEmpty,
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            return false
        }
        return true
    }

    /// Only this host is trusted for template and manifest downloads.
    public func isTrusted(_ url: URL) -> Bool {
        guard let base = supabaseURL,
              let baseHost = base.host?.lowercased(),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == baseHost,
              url.user == nil, url.password == nil,
              url.port == base.port else {
            return false
        }
        return true
    }

    public func catalogURL() -> URL? {
        guard let base = functionsBaseURL else { return nil }
        guard var components = URLComponents(url: base.appendingPathComponent("catalog"), resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.queryItems = [URLQueryItem(name: "channel", value: channel)]
        return components.url
    }

    public func downloadURL(templateID: String, version: Int) -> URL? {
        guard let base = functionsBaseURL, let safeID = Self.pathSafe(templateID), version > 0 else { return nil }
        return base
            .appendingPathComponent("templates")
            .appendingPathComponent(safeID)
            .appendingPathComponent("v\(version)")
            .appendingPathComponent("download")
    }

    public func previewURL(templateID: String, version: Int) -> URL? {
        guard let base = functionsBaseURL, let safeID = Self.pathSafe(templateID), version > 0 else { return nil }
        return base
            .appendingPathComponent("templates")
            .appendingPathComponent(safeID)
            .appendingPathComponent("v\(version)")
            .appendingPathComponent("preview")
    }

    private var functionsBaseURL: URL? {
        guard isConfigured, let supabaseURL else { return nil }
        return supabaseURL
            .appendingPathComponent("functions", isDirectory: true)
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent(functionName, isDirectory: true)
            .appendingPathComponent(apiVersion, isDirectory: true)
    }

    /// Identifiers are restricted to characters that are safe in a URL path.
    public static func pathSafe(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 96 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return trimmed
    }
}

/// Fetches and caches the trusted remote template catalog. The manifest carries
/// metadata and checksums only; every download URL is built from the trusted
/// configuration, never from a URL supplied by the manifest body.
public actor WFKTemplateManifestManager {
    public let configuration: WFKTemplateDistributionConfiguration
    private let session: URLSession
    private let cacheFileURL: URL
    private let freshness: TimeInterval
    private let now: @Sendable () -> Date

    public init(
        configuration: WFKTemplateDistributionConfiguration = .live(),
        session: URLSession = .shared,
        cacheFileURL: URL? = nil,
        freshness: TimeInterval = WFKConstants.templateManifestFreshness,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.configuration = configuration
        self.session = session
        self.cacheFileURL = cacheFileURL ?? WFKTemplateManifestManager.defaultCacheFileURL()
        self.freshness = freshness
        self.now = now
    }

    public nonisolated static func defaultCacheFileURL() -> URL {
        WFKStorageManager.defaultRoot()
            .appendingPathComponent(WFKConstants.templateCacheFolder, isDirectory: true)
            .appendingPathComponent(WFKConstants.templateManifestCacheFile)
    }

    /// Returns a fresh catalog when possible, a cached catalog while it is
    /// still fresh, or a stale cached catalog when the network is unavailable.
    public func fetchManifest(forceRefresh: Bool = false) async throws -> WFKNativeTemplateManifest {
        let cached = loadCachedManifest()
        if !forceRefresh, let cached, isFresh(cached) {
            return cached
        }
        guard configuration.isConfigured,
              let catalogURL = configuration.catalogURL(),
              configuration.isTrusted(catalogURL),
              let anonKey = configuration.anonKey else {
            if let cached { return cached }
            throw WFKError.templateUnavailable("Watch face template downloads are not available in this build.")
        }

        do {
            let manifest = try await downloadManifest(from: catalogURL, anonKey: anonKey)
            try? persistCache(manifest)
            return manifest
        } catch {
            if let cached { return cached }
            throw error
        }
    }

    /// Cached catalog without a network request (offline reuse).
    public func cachedManifest() -> WFKNativeTemplateManifest? {
        loadCachedManifest()
    }

    public func clearCache() {
        try? FileManager.default.removeItem(at: cacheFileURL)
    }

    // MARK: Private

    private func downloadManifest(from url: URL, anonKey: String) async throws -> WFKNativeTemplateManifest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(anonKey)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            throw error
        } catch {
            throw WFKError.templateDownloadFailed("The template catalog could not be reached.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw WFKError.templateDownloadFailed("The template catalog returned an invalid response.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw WFKError.templateDownloadFailed("The template catalog returned HTTP \(http.statusCode).")
        }
        let decoded = try WFKNativeTemplateManifestCodec.decode(data)
        guard decoded.schemaVersion <= WFKNativeTemplateManifest.currentSchemaVersion else {
            throw WFKError.templateUnavailable("The template catalog was made by a newer version of Listenify.")
        }
        return normalize(decoded)
    }

    private func normalize(_ manifest: WFKNativeTemplateManifest) -> WFKNativeTemplateManifest {
        var copy = manifest
        copy.channel = configuration.channel
        copy.templates = manifest.templates.compactMap { descriptor in
            guard descriptor.releaseStatus.isOffered, !descriptor.id.isEmpty else { return nil }
            var item = descriptor
            item.distributionSource = .remote
            item.origin = .downloaded
            item.validationStatus = .unvalidated
            return item
        }
        return copy
    }

    private func isFresh(_ manifest: WFKNativeTemplateManifest) -> Bool {
        guard let generatedAt = manifest.generatedAt else { return false }
        return now().timeIntervalSince(generatedAt) < freshness && now().timeIntervalSince(generatedAt) > -300
    }

    private func loadCachedManifest() -> WFKNativeTemplateManifest? {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let manifest = try? WFKNativeTemplateManifestCodec.decode(data) else {
            return nil
        }
        return normalize(manifest)
    }

    private func persistCache(_ manifest: WFKNativeTemplateManifest) throws {
        let directory = cacheFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try WFKNativeTemplateManifestCodec.encode(manifest)
        try data.write(to: cacheFileURL, options: .atomic)
    }
}
