import Foundation

/// Where a playback request will get its audio. A verified local file always
/// wins; an offline player never silently delegates to the iPhone.
public enum WLREPlaybackSource: Sendable, Equatable {
    case verifiedLocalFile(URL)
    case authorizedIndependentStream(URL)
    case explicitlyRequestedRemotePlayback
    case unavailable
}

public struct WLREPlaybackResolution: Sendable, Equatable {
    public var source: WLREPlaybackSource
    public var trackID: String
    public var assetID: String?
    public var reason: String

    public var isLocal: Bool {
        if case .verifiedLocalFile = source { return true }
        return false
    }
}

/// One verified audio asset installed in permanent watch storage. Several
/// logical tracks may reference the same asset; content deduplication shares
/// the physical file while every trackID resolves to it.
public struct WLREInstalledAsset: Sendable, Equatable {
    public var assetID: String
    public var assetVersion: String
    public var sha256: String
    public var byteCount: Int64
    public var fileURL: URL
    public var trackIDs: [String]
    public var isVerified: Bool

    public init(
        assetID: String,
        assetVersion: String,
        sha256: String,
        byteCount: Int64,
        fileURL: URL,
        trackIDs: [String],
        isVerified: Bool = true
    ) {
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.sha256 = sha256
        self.byteCount = byteCount
        self.fileURL = fileURL
        self.trackIDs = trackIDs
        self.isVerified = isVerified
    }
}

/// In-memory availability index rebuilt from persisted verified storage
/// records. Lookups are O(1); the index holds file URLs only, never audio.
public final class WLREOfflineAvailabilityIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var fileURLByTrack: [String: URL] = [:]
    private var assetByTrack: [String: WLREInstalledAsset] = [:]
    private var assetByID: [String: WLREInstalledAsset] = [:]
    public private(set) var installedCount: Int = 0
    public private(set) var verifiedCount: Int = 0

    public init(assets: [WLREInstalledAsset] = []) {
        replace(with: assets)
    }

    public func replace(with assets: [WLREInstalledAsset]) {
        lock.lock()
        defer { lock.unlock() }
        fileURLByTrack = [:]
        assetByTrack = [:]
        assetByID = [:]
        installedCount = 0
        verifiedCount = 0
        for asset in assets {
            guard asset.isVerified else { continue }
            assetByID[asset.assetID] = asset
            installedCount += 1
            verifiedCount += 1
            for trackID in asset.trackIDs {
                fileURLByTrack[trackID] = asset.fileURL
                assetByTrack[trackID] = asset
            }
        }
    }

    public func fileURL(forTrack trackID: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return fileURLByTrack[trackID]
    }

    public func asset(forTrack trackID: String) -> WLREInstalledAsset? {
        lock.lock()
        defer { lock.unlock() }
        return assetByTrack[trackID]
    }

    public func asset(forAssetID assetID: String) -> WLREInstalledAsset? {
        lock.lock()
        defer { lock.unlock() }
        return assetByID[assetID]
    }

    public var trackIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(fileURLByTrack.keys).sorted()
    }

    public var fileURLs: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return Array(Set(assetByID.values.map(\.fileURL))).sorted { $0.path < $1.path }
    }
}

/// Playback source resolution with strict offline-first ordering.
public enum WLREOfflinePlaybackResolver {
    /// Resolves the source for a track. When a verified local file exists it is
    /// returned and no remote URL is requested, even if the watch is online or
    /// the iPhone is reachable.
    public static func resolve(
        trackID: String,
        index: WLREOfflineAvailabilityIndex,
        networkAvailable: Bool,
        phoneReachable: Bool,
        allowIndependentStreaming: Bool,
        remotePlaybackExplicitlyRequested: Bool,
        streamURL: URL? = nil
    ) -> WLREPlaybackResolution {
        if let url = index.fileURL(forTrack: trackID), FileManager.default.fileExists(atPath: url.path) {
            let asset = index.asset(forTrack: trackID)
            return WLREPlaybackResolution(
                source: .verifiedLocalFile(url),
                trackID: trackID,
                assetID: asset?.assetID,
                reason: "Verified local file."
            )
        }
        if remotePlaybackExplicitlyRequested, phoneReachable {
            return WLREPlaybackResolution(
                source: .explicitlyRequestedRemotePlayback,
                trackID: trackID,
                assetID: nil,
                reason: "Remote playback was explicitly requested by the user."
            )
        }
        if allowIndependentStreaming, networkAvailable, let streamURL {
            return WLREPlaybackResolution(
                source: .authorizedIndependentStream(streamURL),
                trackID: trackID,
                assetID: nil,
                reason: "No local file; authorized independent stream."
            )
        }
        let reason: String
        if !FileManager.default.fileExists(atPath: index.fileURL(forTrack: trackID)?.path ?? "") {
            reason = "This song is not downloaded to Apple Watch."
        } else {
            reason = "Playback source is unavailable."
        }
        return WLREPlaybackResolution(source: .unavailable, trackID: trackID, assetID: nil, reason: reason)
    }
}

/// Validates a local asset before a player item is constructed: file exists,
/// size matches, and the verified digest recorded at installation still holds
/// when a full check is requested.
public enum WLREOfflinePlaybackValidator {
    public enum ValidationResult: Sendable, Equatable {
        case valid
        case missingFile
        case sizeMismatch(expected: Int64, actual: Int64)
        case digestMismatch
        case unsupportedFormat(String)
    }

    public static let supportedExtensions: Set<String> = ["m4a", "mp3", "aac", "wav", "aif", "aiff", "flac", "caf", "mp4"]

    public static func validate(
        _ asset: WLREInstalledAsset,
        verifyDigest: Bool = false
    ) -> ValidationResult {
        let url = asset.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return .missingFile }
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard size > 0 else { return .missingFile }
        if asset.byteCount > 0, size != asset.byteCount {
            return .sizeMismatch(expected: asset.byteCount, actual: size)
        }
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty, !supportedExtensions.contains(ext) {
            return .unsupportedFormat(ext)
        }
        if verifyDigest {
            guard let digest = try? WLREDigest.sha256Hex(ofFileAt: url), digest == asset.sha256 else {
                return .digestMismatch
            }
        }
        return .valid
    }
}

/// Protects audio files that are currently playing from replacement or
/// deletion. Leases are in-memory on purpose: playback cannot survive process
/// termination, so no stale lease can outlive the player.
public final class WLREPlaybackAssetLeaseManager: @unchecked Sendable {
    public struct Lease: Sendable, Equatable {
        public let token: UUID
        public let assetID: String
        public let owner: String
    }

    private let lock = NSLock()
    private var leasesByToken: [UUID: Lease] = [:]
    private var tokensByAsset: [String: Set<UUID>] = [:]

    public init() {}

    @discardableResult
    public func acquire(assetID: String, owner: String) -> UUID {
        lock.lock()
        defer { lock.unlock() }
        let token = UUID()
        let lease = Lease(token: token, assetID: assetID, owner: owner)
        leasesByToken[token] = lease
        tokensByAsset[assetID, default: []].insert(token)
        return token
    }

    public func release(_ token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard let lease = leasesByToken.removeValue(forKey: token) else { return }
        tokensByAsset[lease.assetID]?.remove(token)
        if tokensByAsset[lease.assetID]?.isEmpty == true {
            tokensByAsset.removeValue(forKey: lease.assetID)
        }
    }

    public func releaseAll(owner: String) {
        lock.lock()
        defer { lock.unlock() }
        let tokens = leasesByToken.values.filter { $0.owner == owner }.map(\.token)
        for token in tokens {
            guard let lease = leasesByToken.removeValue(forKey: token) else { continue }
            tokensByAsset[lease.assetID]?.remove(token)
            if tokensByAsset[lease.assetID]?.isEmpty == true {
                tokensByAsset.removeValue(forKey: lease.assetID)
            }
        }
    }

    public func isLeased(assetID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !(tokensByAsset[assetID]?.isEmpty ?? true)
    }

    public func leasedAssetIDs() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(tokensByAsset.keys)
    }

    public func activeLeases() -> [Lease] {
        lock.lock()
        defer { lock.unlock() }
        return Array(leasesByToken.values)
    }
}
