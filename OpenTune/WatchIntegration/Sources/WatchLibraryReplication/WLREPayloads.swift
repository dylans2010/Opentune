import Foundation

/// Watch -> iPhone report sent after a manifest revision is fully received,
/// validated and committed to the watch's independent library database.
public struct WLREWatchCommitReport: Codable, Sendable, Equatable {
    public var manifestID: UUID
    public var libraryRevision: Int64
    public var committedAt: Date
    public var entityCount: Int
    public var desiredAssetCount: Int
    public var inventoryDigest: String
    public var inventoryEntryCount: Int
    public var status: String
    public var storage: WLREStorageReport?

    public init(
        manifestID: UUID,
        libraryRevision: Int64,
        committedAt: Date = Date(),
        entityCount: Int,
        desiredAssetCount: Int,
        inventoryDigest: String,
        inventoryEntryCount: Int,
        status: String = "committed",
        storage: WLREStorageReport? = nil
    ) {
        self.manifestID = manifestID
        self.libraryRevision = libraryRevision
        self.committedAt = committedAt
        self.entityCount = entityCount
        self.desiredAssetCount = desiredAssetCount
        self.inventoryDigest = inventoryDigest
        self.inventoryEntryCount = inventoryEntryCount
        self.status = status
        self.storage = storage
    }
}

/// Final completion receipt produced by the watch when every eligible asset of
/// a committed revision is verified offline.
public struct WLREWatchCompletionReceipt: Codable, Sendable, Equatable {
    public var manifestID: UUID
    public var libraryRevision: Int64
    public var inventoryDigest: String
    public var eligibleCount: Int
    public var verifiedCount: Int
    public var committedAt: Date
    public var status: WLRECompletionStatus

    public init(
        manifestID: UUID,
        libraryRevision: Int64,
        inventoryDigest: String,
        eligibleCount: Int,
        verifiedCount: Int,
        committedAt: Date = Date(),
        status: WLRECompletionStatus
    ) {
        self.manifestID = manifestID
        self.libraryRevision = libraryRevision
        self.inventoryDigest = inventoryDigest
        self.eligibleCount = eligibleCount
        self.verifiedCount = verifiedCount
        self.committedAt = committedAt
        self.status = status
    }
}

/// Receiver asks for specific missing manifest pages. Never re-sends the whole
/// manifest for one missing page.
public struct WLREPageRequestBody: Codable, Sendable, Equatable {
    public var manifestID: UUID
    public var pageIndices: [Int]

    public init(manifestID: UUID, pageIndices: [Int]) {
        self.manifestID = manifestID
        self.pageIndices = pageIndices
    }
}

/// Sender asks the watch for its inventory pages (after a digest mismatch or
/// lost acknowledgement). `pageIndices == nil` means every page.
public struct WLREInventoryRequest: Codable, Sendable, Equatable {
    public var inventoryDigest: String?
    public var pageIndices: [Int]?
    public var requestedAt: Date

    public init(inventoryDigest: String? = nil, pageIndices: [Int]? = nil, requestedAt: Date = Date()) {
        self.inventoryDigest = inventoryDigest
        self.pageIndices = pageIndices
        self.requestedAt = requestedAt
    }
}

/// Control actions from the iPhone to the watch. They are durable user-info
/// messages, never application-context state, because removal and pause must
/// be accounted for.
public struct WLREControlMessage: Codable, Sendable, Equatable {
    public enum Action: String, Codable, Sendable {
        case removeDownloadedMusic
        case pauseDownloads
        case resumeDownloads
        case reportStorage
        case refreshInventory
        case verifyDownloadedLibrary
        case pruneUnreferencedAssets
    }

    public var action: Action
    public var manifestID: UUID?
    public var issuedAt: Date

    public init(action: Action, manifestID: UUID? = nil, issuedAt: Date = Date()) {
        self.action = action
        self.manifestID = manifestID
        self.issuedAt = issuedAt
    }
}

/// Watch -> iPhone confirmation after a destructive control action completed.
public struct WLREWatchControlReport: Codable, Sendable, Equatable {
    public var action: WLREControlMessage.Action
    public var completedAt: Date
    public var removedAssetCount: Int
    public var remainingInstalledAssetCount: Int
    public var deferredByPlaybackLease: Int
    public var inventoryDigest: String

    public init(
        action: WLREControlMessage.Action,
        completedAt: Date = Date(),
        removedAssetCount: Int,
        remainingInstalledAssetCount: Int,
        deferredByPlaybackLease: Int = 0,
        inventoryDigest: String
    ) {
        self.action = action
        self.completedAt = completedAt
        self.removedAssetCount = removedAssetCount
        self.remainingInstalledAssetCount = remainingInstalledAssetCount
        self.deferredByPlaybackLease = deferredByPlaybackLease
        self.inventoryDigest = inventoryDigest
    }
}

/// Non-fatal failure report from either node. Contains no URLs or tokens.
public struct WLREFailureReport: Codable, Sendable, Equatable {
    public var category: WLREFailureCategory
    public var code: String
    public var assetID: String?
    public var manifestID: UUID?
    public var pageIndex: Int?
    public var occurredAt: Date

    public init(
        category: WLREFailureCategory,
        code: String,
        assetID: String? = nil,
        manifestID: UUID? = nil,
        pageIndex: Int? = nil,
        occurredAt: Date = Date()
    ) {
        self.category = category
        self.code = code
        self.assetID = assetID
        self.manifestID = manifestID
        self.pageIndex = pageIndex
        self.occurredAt = occurredAt
    }
}

/// Small payload used by the sender to request an inventory digest or tell
/// the watch which manifest revision is current.
public struct WLREManifestAnnouncement: Codable, Sendable, Equatable {
    public var manifestID: UUID
    public var libraryRevision: Int64
    public var expectedPageCount: Int
    public var expectedEntityCount: Int
    public var expectedAssetCount: Int

    public init(manifestID: UUID, libraryRevision: Int64, expectedPageCount: Int, expectedEntityCount: Int, expectedAssetCount: Int) {
        self.manifestID = manifestID
        self.libraryRevision = libraryRevision
        self.expectedPageCount = expectedPageCount
        self.expectedEntityCount = expectedEntityCount
        self.expectedAssetCount = expectedAssetCount
    }
}
