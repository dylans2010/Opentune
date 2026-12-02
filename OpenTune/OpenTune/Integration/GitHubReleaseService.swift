import Foundation
import OpenTuneCore

struct AppVersionInfo: Sendable, Equatable {
    let shortVersion: String
    let buildNumber: String

    static var current: AppVersionInfo {
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let build = (info?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AppVersionInfo(
            shortVersion: (short?.isEmpty == false ? short : nil) ?? "0.1.0",
            buildNumber: (build?.isEmpty == false ? build : nil) ?? "1"
        )
    }

    var displayString: String {
        "\(shortVersion) (\(buildNumber))"
    }
}

struct GitHubRelease: Codable, Sendable, Identifiable, Equatable {
    struct Asset: Codable, Sendable, Identifiable, Equatable {
        let id: Int
        let name: String
        let browserDownloadURL: String
        let size: Int

        enum CodingKeys: String, CodingKey {
            case id
            case name
            case browserDownloadURL = "browser_download_url"
            case size
        }

        var downloadURL: URL? {
            URL(string: browserDownloadURL)
        }
    }

    let id: Int
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let publishedAt: String?
    let prerelease: Bool
    let draft: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case id
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case prerelease
        case draft
        case assets
    }

    var displayTitle: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? tagName : trimmed
    }

    var releaseNotes: String {
        body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var webURL: URL? {
        URL(string: htmlURL)
    }

    var publishedDate: Date? {
        guard let publishedAt else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: publishedAt) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: publishedAt)
    }
}

enum UpdateCheckResult: Sendable, Equatable {
    case upToDate(current: AppVersionInfo, latest: GitHubRelease?)
    case updateAvailable(current: AppVersionInfo, latest: GitHubRelease)
}

enum GitHubReleaseError: LocalizedError, Sendable {
    case invalidResponse
    case httpError(statusCode: Int)
    case rateLimited
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Received an invalid response from GitHub."
        case .httpError(let statusCode):
            return "GitHub returned HTTP \(statusCode)."
        case .rateLimited:
            return "GitHub API rate limit reached. Please try again later."
        case .decodingFailed:
            return "Could not read release information from GitHub."
        }
    }
}

actor GitHubReleaseService {
    static let shared = GitHubReleaseService()

    static let repositoryOwner = "dylans2010"
    static let repositoryName = "Opentune"

    static var releasesPageURL: URL {
        URL(string: "https://github.com/\(repositoryOwner)/\(repositoryName)/releases")!
    }

    private let session: URLSession
    private var cachedReleases: [GitHubRelease]?
    private var lastFetchDate: Date?
    private let cacheTTL: TimeInterval = 300

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchReleases(forceRefresh: Bool = false) async throws -> [GitHubRelease] {
        if !forceRefresh,
           let cached = cachedReleases,
           let lastFetch = lastFetchDate,
           Date().timeIntervalSince(lastFetch) < cacheTTL {
            return cached
        }

        let url = URL(string: "https://api.github.com/repos/\(Self.repositoryOwner)/\(Self.repositoryName)/releases")!
        let data = try await performRequest(url: url, allowNotFoundAsEmpty: true)
        guard !data.isEmpty else {
            cachedReleases = []
            lastFetchDate = Date()
            return []
        }

        do {
            let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
                .filter { !$0.draft }
            cachedReleases = releases
            lastFetchDate = Date()
            return releases
        } catch {
            OpenTuneLog.ui.error("Failed to decode GitHub releases: \(error.localizedDescription, privacy: .public)")
            throw GitHubReleaseError.decodingFailed
        }
    }

    func fetchLatestRelease(forceRefresh: Bool = false) async throws -> GitHubRelease? {
        if !forceRefresh,
           let cached = cachedReleases,
           let lastFetch = lastFetchDate,
           Date().timeIntervalSince(lastFetch) < cacheTTL {
            return cached.first(where: { !$0.prerelease }) ?? cached.first
        }

        let latestURL = URL(string: "https://api.github.com/repos/\(Self.repositoryOwner)/\(Self.repositoryName)/releases/latest")!
        let data = try await performRequest(url: latestURL, allowNotFoundAsEmpty: true)
        if !data.isEmpty {
            do {
                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                return release
            } catch {
                OpenTuneLog.ui.error("Failed to decode latest GitHub release: \(error.localizedDescription, privacy: .public)")
                throw GitHubReleaseError.decodingFailed
            }
        }

        // `/releases/latest` returns 404 when only prereleases exist or no releases exist yet.
        let releases = try await fetchReleases(forceRefresh: true)
        return releases.first
    }

    func checkForUpdates(
        current: AppVersionInfo = .current,
        forceRefresh: Bool = true
    ) async throws -> UpdateCheckResult {
        let latest = try await fetchLatestRelease(forceRefresh: forceRefresh)
        guard let latest else {
            return .upToDate(current: current, latest: nil)
        }

        if Self.isRelease(latest, newerThan: current) {
            return .updateAvailable(current: current, latest: latest)
        }
        return .upToDate(current: current, latest: latest)
    }

    nonisolated static func isRelease(_ release: GitHubRelease, newerThan current: AppVersionInfo) -> Bool {
        let remote = parseVersion(release.tagName)
        let local = parseVersion(current.shortVersion)

        let maxCount = max(remote.components.count, local.components.count)
        for index in 0..<maxCount {
            let r = index < remote.components.count ? remote.components[index] : 0
            let l = index < local.components.count ? local.components[index] : 0
            if r != l {
                return r > l
            }
        }

        // If semantic versions match, compare build numbers if the tag carries one (e.g. v0.2.0+3 or v0.2.0-3).
        if let remoteBuild = remote.build, let localBuild = Int(current.buildNumber) {
            return remoteBuild > localBuild
        }

        // A stable release is newer than a prerelease of the same version.
        if local.isPrerelease && !remote.isPrerelease && !release.prerelease {
            return true
        }

        return false
    }

    private struct ParsedVersion {
        let components: [Int]
        let build: Int?
        let isPrerelease: Bool
    }

    private nonisolated static func parseVersion(_ raw: String) -> ParsedVersion {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }

        var build: Int?
        if let plusIndex = trimmed.firstIndex(of: "+") {
            let buildPart = String(trimmed[trimmed.index(after: plusIndex)...])
            build = Int(buildPart.filter(\.isNumber))
            trimmed = String(trimmed[..<plusIndex])
        }

        let isPrerelease = trimmed.contains("-")
        let corePart = trimmed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? trimmed
        let components = corePart
            .split(separator: ".")
            .map { Int($0.filter(\.isNumber)) ?? 0 }

        return ParsedVersion(components: components, build: build, isPrerelease: isPrerelease)
    }

    private func performRequest(url: URL, allowNotFoundAsEmpty: Bool) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("OpenTune-iOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubReleaseError.invalidResponse
        }

        switch http.statusCode {
        case 200..<300:
            return data
        case 404 where allowNotFoundAsEmpty:
            return Data()
        case 403, 429:
            throw GitHubReleaseError.rateLimited
        default:
            throw GitHubReleaseError.httpError(statusCode: http.statusCode)
        }
    }
}
