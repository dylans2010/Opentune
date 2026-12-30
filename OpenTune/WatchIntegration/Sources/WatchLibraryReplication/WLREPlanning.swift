import Foundation

// MARK: - Library enumeration contract

public struct WLRELibraryEnumerationPage: Sendable, Equatable {
    public var snapshotID: UUID
    public var cursor: String?
    public var records: [WLRELibraryEntityRecord]
    public var discoveredTrackCount: Int
    public var discoveredAssetCount: Int
    public var isComplete: Bool
    public var sourceIdentifier: String

    public init(
        snapshotID: UUID,
        cursor: String?,
        records: [WLRELibraryEntityRecord],
        discoveredTrackCount: Int,
        discoveredAssetCount: Int,
        isComplete: Bool = false,
        sourceIdentifier: String = "library"
    ) {
        self.snapshotID = snapshotID
        self.cursor = cursor
        self.records = records
        self.discoveredTrackCount = discoveredTrackCount
        self.discoveredAssetCount = discoveredAssetCount
        self.isComplete = isComplete
        self.sourceIdentifier = sourceIdentifier
    }
}

/// The engine never reads a SwiftUI collection or a partially loaded list. It
/// asks an enumerator that owns the authoritative library database. Pages are
/// cursor based and have no artificial maximum count.
public protocol WLRELibraryEnumerator: Sendable {
    func beginEnumeration(accountID: String, deviceID: String) async throws -> WLRELibraryEnumerationPage
    func enumerationPage(cursor: String, snapshotID: UUID) async throws -> WLRELibraryEnumerationPage
}

public enum WLREEnumerationError: Error, LocalizedError, Equatable, Sendable {
    case repeatedCursor(String)
    case invalidCursor(String)
    case noProgress
    case sourceUnavailable(String)
    case sourceFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .repeatedCursor: return "The library source returned the same cursor twice."
        case .invalidCursor: return "The library source returned an invalid cursor."
        case .noProgress: return "The library source stopped returning records before it finished."
        case .sourceUnavailable(let source): return "The library source \(source) is not available."
        case .sourceFailed(let source): return "The library source \(source) failed to read."
        case .cancelled: return "Library discovery was cancelled."
        }
    }
}

/// Guards one cursor walk against repeated cursors, empty pages that claim
/// more work and absurd cursor values.
public struct WLREEnumerationGuard: Sendable {
    private var seenCursors = Set<String>()
    private var emptyPageCount = 0
    public private(set) var discoveredRecords = 0

    public init() {}

    public mutating func accept(_ page: WLRELibraryEnumerationPage) throws {
        discoveredRecords += page.records.count
        guard !page.isComplete else { return }
        guard let cursor = page.cursor, !cursor.isEmpty, cursor.count <= 512 else {
            throw WLREEnumerationError.invalidCursor(page.cursor ?? "nil")
        }
        guard seenCursors.insert(cursor).inserted else {
            throw WLREEnumerationError.repeatedCursor(cursor)
        }
        if page.records.isEmpty {
            emptyPageCount += 1
            if emptyPageCount >= 4 { throw WLREEnumerationError.noProgress }
        } else {
            emptyPageCount = 0
        }
    }
}

// MARK: - Replication state machine

public enum WLRESessionState: String, Codable, Sendable, CaseIterable {
    case idle
    case validating
    case discoveringLibrary
    case buildingManifest
    case sendingManifest
    case reconcilingInventory
    case preparingAssets
    case transferring
    case awaitingWatchVerification
    case blockedByStorage
    case blockedBySession
    case paused
    case recovering
    case complete
}

public enum WLRESessionEvent: String, Sendable {
    case start
    case validated
    case discoveryFinished
    case manifestBuilt
    case manifestQueued
    case inventoryReconciled
    case workQueued
    case transfersSubmitted
    case waitingForWatch
    case storageBlocked
    case storageAvailable
    case sessionUnavailable
    case sessionAvailable
    case paused
    case resumed
    case completionConfirmed
    case recoveryNeeded
    case failure
}

/// Explicit, documented state machine for one reconciliation execution. The
/// machine never declares completion itself; completion is driven by the
/// independent watch receipt through `completionConfirmed`.
public struct WLRESessionStateMachine: Sendable, Equatable {
    public private(set) var state: WLRESessionState = .idle
    public private(set) var history: [WLRESessionState] = []

    public init(initial: WLRESessionState = .idle) {
        self.state = initial
        self.history = [initial]
    }

    /// Applies an event. Returns false when the transition is not meaningful
    /// for the current state (the state is left unchanged).
    @discardableResult
    public mutating func apply(_ event: WLRESessionEvent) -> Bool {
        let next: WLRESessionState?
        switch (state, event) {
        case (_, .start): next = .validating
        case (.validating, .validated): next = .discoveringLibrary
        case (.validating, .failure): next = .idle
        case (_, .discoveryFinished): next = .buildingManifest
        case (_, .manifestBuilt): next = .sendingManifest
        case (_, .manifestQueued): next = .reconcilingInventory
        case (_, .inventoryReconciled): next = .preparingAssets
        case (_, .workQueued): next = .transferring
        case (_, .transfersSubmitted): next = .awaitingWatchVerification
        case (_, .waitingForWatch): next = .awaitingWatchVerification
        case (_, .storageBlocked): next = .blockedByStorage
        case (.blockedByStorage, .storageAvailable): next = .reconcilingInventory
        case (_, .sessionUnavailable): next = .blockedBySession
        case (.blockedBySession, .sessionAvailable): next = .reconcilingInventory
        case (_, .paused): next = .paused
        case (.paused, .resumed): next = .reconcilingInventory
        case (_, .recoveryNeeded): next = .recovering
        case (.recovering, .inventoryReconciled), (.recovering, .discoveryFinished), (.recovering, .validated): next = .reconcilingInventory
        case (_, .completionConfirmed): next = .complete
        case (_, .failure): next = state == .complete ? .complete : .idle
        default: next = nil
        }
        guard let next, next != state else { return false }
        state = next
        history.append(next)
        if history.count > 64 { history.removeFirst(history.count - 64) }
        return true
    }
}

// MARK: - Reconciliation and completion barrier

public enum WLRECompletionStatus: String, Codable, Sendable {
    case incomplete
    case allDownloadableReady
    case completeWithUnavailable
    case complete
}

public struct WLRECompletionReport: Sendable, Equatable {
    public var manifestID: UUID?
    public var libraryRevision: Int64
    public var discoveryComplete: Bool
    public var manifestValidated: Bool
    public var allPagesReceived: Bool
    public var relationshipsCommitted: Bool
    public var allEligibleInstalled: Bool
    public var allEligibleVerified: Bool
    public var noUnresolvedFailures: Bool
    public var inventoryMatches: Bool
    public var offlineIndexConsistent: Bool
    public var eligibleCount: Int
    public var verifiedCount: Int
    public var unavailableCount: Int
    public var restrictedCount: Int
    public var storageBlockedCount: Int
    public var status: WLRECompletionStatus

    public var barrierPassed: Bool {
        discoveryComplete && manifestValidated && allPagesReceived && relationshipsCommitted
            && allEligibleInstalled && allEligibleVerified && noUnresolvedFailures
            && inventoryMatches && offlineIndexConsistent
    }

    /// Headline text that never claims more than the watch confirmed.
    public var headline: String {
        switch status {
        case .complete:
            return "Your music is available without your iPhone."
        case .allDownloadableReady:
            return "All downloadable music is ready."
        case .completeWithUnavailable:
            return "All downloadable music is available offline."
        case .incomplete:
            if storageBlockedCount > 0 && unavailableCount == 0 { return "Waiting for available storage." }
            if eligibleCount > 0 && verifiedCount >= eligibleCount { return "Finishing your offline library." }
            return "Waiting for the Apple Watch to confirm."
        }
    }
}

public struct WLREInventoryRepair: Sendable, Equatable {
    public var assetID: String
    public var assetVersion: String
    public var sha256: String
    public var byteCount: Int64
}

public enum WLREReconciliationEngine {
    /// Canonical inventory digest: sorted "assetID|version|sha256|bytes" lines.
    public static func inventoryDigest(_ entries: [WLREInventoryEntry]) -> String {
        var lines = entries.map { entry in
            "\(entry.assetID)|\(entry.assetVersion)|\(entry.sha256)|\(entry.byteCount)"
        }
        lines.sort()
        var payload = ""
        for line in lines {
            payload += line
            payload += "\n"
        }
        return WLREDigest.sha256Hex(of: payload)
    }

    public static func makeInventoryDigest(
        accountID: String,
        deviceID: String,
        manifestID: UUID?,
        libraryRevision: Int64,
        entries: [WLREInventoryEntry],
        generatedAt: Date = Date()
    ) -> WLREInventoryDigest {
        WLREInventoryDigest(
            accountID: accountID,
            deviceID: deviceID,
            manifestID: manifestID,
            libraryRevision: libraryRevision,
            entryCount: entries.count,
            digest: inventoryDigest(entries),
            generatedAt: generatedAt
        )
    }

    /// True when the watch inventory satisfies this desired asset: identity,
    /// version and (when known) verified digest and byte count all match.
    public static func inventoryEntry(for desired: WLREDesiredAsset, in entries: [WLREInventoryEntry]) -> WLREInventoryEntry? {
        entries.first { entry in
            guard entry.assetID == desired.assetID, entry.assetVersion == desired.assetVersion else { return false }
            if let expectedSHA = desired.expectedSHA256, !expectedSHA.isEmpty, expectedSHA != entry.sha256 { return false }
            if let expectedBytes = desired.expectedByteCount, expectedBytes > 0, expectedBytes != entry.byteCount { return false }
            guard WLREDigest.isValidSHA256Hex(entry.sha256) else { return false }
            return true
        }
    }

    /// Desired eligible assets that the watch inventory does not prove. Assets
    /// removed from the library or permanently unavailable are excluded from
    /// the "missing" set but stay visible in the ledger.
    public static func missingEligibleAssets(desired: [WLREDesiredAsset], inventory: [WLREInventoryEntry]) -> [WLREDesiredAsset] {
        let index = Dictionary(grouping: inventory, by: \.assetID)
        return desired.filter { asset in
            guard asset.eligibility.isEligible else { return false }
            guard let candidates = index[asset.assetID] else { return true }
            return !candidates.contains { entry in
                guard entry.assetVersion == asset.assetVersion else { return false }
                if let expectedSHA = asset.expectedSHA256, !expectedSHA.isEmpty, expectedSHA != entry.sha256 { return false }
                if let expectedBytes = asset.expectedByteCount, expectedBytes > 0, expectedBytes != entry.byteCount { return false }
                return WLREDigest.isValidSHA256Hex(entry.sha256)
            }
        }
    }

    /// Feedback for lost acknowledgements: the watch inventory proves an asset
    /// is installed even though the sender ledger has not recorded it. The
    /// sender repairs its ledger instead of retransmitting the audio.
    public static func ledgerRepairs(ledger: [WLREAssetLedgerEntry], inventory: [WLREInventoryEntry]) -> [WLREInventoryRepair] {
        let byAsset = Dictionary(grouping: inventory, by: \.assetID)
        var repairs: [WLREInventoryRepair] = []
        for entry in ledger where entry.eligibility.isEligible && !entry.isAvailableOfflineOnWatch {
            guard let candidates = byAsset[entry.assetID] else { continue }
            guard let match = candidates.first(where: { candidate in
                guard candidate.assetVersion == entry.assetVersion else { return false }
                if let expected = entry.expectedSHA256, !expected.isEmpty, expected != candidate.sha256 { return false }
                if let bytes = entry.expectedByteCount, bytes > 0, bytes != candidate.byteCount { return false }
                return WLREDigest.isValidSHA256Hex(candidate.sha256)
            }) else { continue }
            repairs.append(WLREInventoryRepair(
                assetID: entry.assetID,
                assetVersion: entry.assetVersion,
                sha256: match.sha256,
                byteCount: match.byteCount
            ))
        }
        return repairs
    }

    /// Applies watch inventory to the sender ledger. Only strict, digest-backed
    /// matches are accepted. `inventoryDigestMatches` should be true when the
    /// sender verified the watch's inventory digest.
    public static func applyInventoryToLedger(
        ledger: [WLREAssetLedgerEntry],
        inventory: [WLREInventoryEntry],
        inventoryDigestMatches: Bool,
        now: Date = Date()
    ) -> [WLREAssetLedgerEntry] {
        guard inventoryDigestMatches else { return ledger }
        let repairs = ledgerRepairs(ledger: ledger, inventory: inventory)
        let repairKeys = Set(repairs.map { "\($0.assetID)|\($0.assetVersion)" })
        return ledger.map { entry in
            let key = "\(entry.assetID)|\(entry.assetVersion)"
            guard repairKeys.contains(key), let repair = repairs.first(where: { $0.assetID == entry.assetID && $0.assetVersion == entry.assetVersion }) else {
                return entry
            }
            var updated = entry
            updated.reachedOffline(sha256: repair.sha256, byteCount: repair.byteCount, at: now)
            return updated
        }
    }

    /// Evaluates the completion barrier. Every condition must come from
    /// persisted sender state plus the watch's independent inventory/receipts.
    public static func completionReport(
        manifestID: UUID?,
        libraryRevision: Int64,
        discoveryComplete: Bool,
        manifestValidated: Bool,
        allPagesReceived: Bool,
        relationshipsCommitted: Bool,
        ledger: [WLREAssetLedgerEntry],
        inventory: [WLREInventoryEntry],
        inventoryDigestMatches: Bool,
        offlineIndexConsistent: Bool,
        storageBlockedCount: Int = 0
    ) -> WLRECompletionReport {
        let current = ledger.filter { $0.desiredRevision == libraryRevision }
        let eligible = current.filter { $0.eligibility.isEligible }
        let restricted = current.filter { $0.eligibility.isPermanentlyUnavailable }
        let unavailable = current.filter { $0.eligibility == .temporarilyUnavailable || $0.eligibility == .requiresSourceResolution || $0.eligibility == .authorizationRequired }
        let repaired = applyInventoryToLedger(ledger: current, inventory: inventory, inventoryDigestMatches: inventoryDigestMatches)
        let eligibleVerified = repaired.filter { $0.eligibility.isEligible && $0.isAvailableOfflineOnWatch }
        let pendingFailures = repaired.filter { entry in
            entry.eligibility.isEligible && !entry.isAvailableOfflineOnWatch
                && entry.lastErrorCode != nil && entry.nextRetryDate != nil
                && entry.eligibility != .temporarilyUnavailable && entry.eligibility != .requiresSourceResolution && entry.eligibility != .authorizationRequired
        }
        let missing = missingEligibleAssets(
            desired: eligible.map { WLREDesiredAsset(assetID: $0.assetID, trackID: $0.trackID, assetVersion: $0.assetVersion, eligibility: $0.eligibility, expectedByteCount: $0.expectedByteCount, expectedSHA256: $0.expectedSHA256) },
            inventory: inventory
        )
        let allInstalled = missing.isEmpty && eligible.count == eligibleVerified.count
        let allVerified = eligible.allSatisfy { !$0.isAvailableOfflineOnWatch || $0.verificationState == .verified }
        let noFailures = pendingFailures.isEmpty
        let inventoryMatches = inventoryDigestMatches && missing.isEmpty
        let baseBarrier = discoveryComplete && manifestValidated && allPagesReceived && relationshipsCommitted
            && allInstalled && allVerified && noFailures && inventoryMatches && offlineIndexConsistent

        let status: WLRECompletionStatus
        if baseBarrier {
            // Every eligible asset is installed, verified and confirmed by the
            // watch. Restricted assets are reported separately.
            status = restricted.isEmpty ? .complete : .completeWithUnavailable
        } else {
            status = .incomplete
        }
        return WLRECompletionReport(
            manifestID: manifestID,
            libraryRevision: libraryRevision,
            discoveryComplete: discoveryComplete,
            manifestValidated: manifestValidated,
            allPagesReceived: allPagesReceived,
            relationshipsCommitted: relationshipsCommitted,
            allEligibleInstalled: allInstalled,
            allEligibleVerified: allVerified,
            noUnresolvedFailures: noFailures,
            inventoryMatches: inventoryMatches,
            offlineIndexConsistent: offlineIndexConsistent,
            eligibleCount: eligible.count,
            verifiedCount: eligibleVerified.count,
            unavailableCount: unavailable.count,
            restrictedCount: restricted.count,
            storageBlockedCount: storageBlockedCount,
            status: status
        )
    }
}

extension WLREAssetLedgerEntry {
    /// Records the independently confirmed offline state. Used by receipt
    /// processing and by inventory repair.
    public mutating func reachedOffline(sha256: String?, byteCount: Int64?, at date: Date = Date()) {
        if let sha256 { verifiedSHA256 = sha256 }
        if let byteCount { receivedByteCount = byteCount }
        transportState = .completed
        verificationState = .verified
        installationState = .availableOffline
        if expectedSHA256 == nil, let sha256 { expectedSHA256 = sha256 }
        lastErrorDomain = nil
        lastErrorCode = nil
        nextRetryDate = nil
        verifiedAt = verifiedAt ?? date
        updatedAt = date
    }
}

// MARK: - Retry policy

public enum WLRERetryPolicy {
    /// Exponential backoff with jitter, per failure category. There is no
    /// attempt cap: an eligible asset stays in the desired library and its
    /// retry frequency is reduced instead of being abandoned.
    public static func delay(for category: WLREFailureCategory, attempts: Int, randomUnit: Double = 0.5) -> TimeInterval {
        let cappedAttempts = max(0, min(attempts, 20))
        let multiplier = pow(2.0, Double(cappedAttempts))
        let base = category.baseDelay * multiplier
        let clamped = min(category.maximumDelay, max(category.baseDelay, base))
        let jitter = 0.8 + 0.4 * min(1.0, max(0.0, randomUnit))
        return clamped * jitter
    }

    public static func nextRetryDate(
        category: WLREFailureCategory,
        attempts: Int,
        now: Date = Date(),
        randomUnit: Double = 0.5
    ) -> Date {
        now.addingTimeInterval(delay(for: category, attempts: attempts, randomUnit: randomUnit))
    }

    /// Recovery hint used by the engine and the diagnostics screen. The engine
    /// executes the same mapping.
    public static func recoveryAction(for category: WLREFailureCategory) -> String {
        switch category {
        case .expiredSourceAuthorization: return "Refresh the authorized source URL."
        case .remoteSourceResolution: return "Resolve the source again."
        case .checksumMismatch: return "Verify the source file and retransmit the asset."
        case .missingManifestPage: return "Request the specific missing page."
        case .unknownStorageCapacity: return "Refresh the watch capacity reading."
        case .insufficientWatchStorage, .insufficientPhoneStorage: return "Wait for free space and retry."
        case .databaseTransaction: return "Recover the transaction from the journal."
        case .deviceMismatch, .accountMismatch, .invalidIncomingMetadata: return "Reject the stale operation."
        case .permanentContentRestriction, .unsupportedAudioFormat: return "Report the track as unavailable."
        case .systemSchedulingDelay: return "Keep the queue and wait for the next execution opportunity."
        case .sessionActivation: return "Re-activate the WatchConnectivity session."
        case .temporaryConnectivity, .fileTransport: return "Retry the transfer with backoff."
        case .filePreparation: return "Prepare the source file again."
        case .storageReservationExpired: return "Release and recreate the reservation."
        case .interrupted: return "Reconcile the operation with the transported files."
        }
    }
}

// MARK: - Storage planning

public enum WLREStorageDecision: Sendable, Equatable {
    case allow(availableAfter: Int64?)
    case waitForStorage(needed: Int64, available: Int64?)
    case capacityUnknown
}

public enum WLREStorageReservationPlanner {
    /// Decides whether `bytes` may be reserved on the watch, given the watch's
    /// last report and the sender's active reservations. Unknown capacity is
    /// explicit and never treated as zero.
    public static func decide(
        reserving bytes: Int64,
        watchReport: WLREStorageReport?,
        senderReservedBytes: Int64,
        safetyReserve: Int64 = WLREConstants.safetyReserveBytes
    ) -> WLREStorageDecision {
        let required = max(0, bytes)
        guard let report = watchReport else { return .capacityUnknown }
        switch report.state {
        case .unknown, .temporarilyUnavailable:
            return .capacityUnknown
        case .insufficient(let requiredBytes):
            return .waitForStorage(needed: max(required, requiredBytes), available: nil)
        case .known(let available):
            let used = WLREStorageMath.addingClamped(report.permanentAudioBytes, report.artworkBytes)
            let withLyrics = WLREStorageMath.addingClamped(used, report.lyricsBytes)
            let withStaging = WLREStorageMath.addingClamped(withLyrics, report.stagingBytes)
            let withReserved = WLREStorageMath.addingClamped(withStaging, max(report.reservedBytes, senderReservedBytes))
            let withSafety = WLREStorageMath.addingClamped(withReserved, max(safetyReserve, report.safetyReserveBytes))
            let usable = max(0, available - withSafety)
            if required <= usable {
                return .allow(availableAfter: usable - required)
            }
            return .waitForStorage(needed: required - usable, available: usable)
        }
    }
}

// MARK: - Adaptive transfer window

public enum WLREWindowDecision: Sendable, Equatable {
    case allow
    case waitForWindow
    case waitForWatchStorage(needed: Int64, available: Int64?)
    case waitForWatchCapacityReport
    case constrained
}

/// Bounded transfer window. It adapts to real completion and failure signals
/// and never treats an undocumented Apple transfer count as a limit.
public struct WLREAdaptiveTransferWindow: Codable, Sendable, Equatable {
    public var maxOutstandingFiles: Int
    public var maxOutstandingBytes: Int64
    public var floorFiles: Int
    public var ceilingFiles: Int
    public var consecutiveSuccesses: Int
    public var consecutiveFailures: Int

    public init(
        maxOutstandingFiles: Int = WLREConstants.defaultWindowFiles,
        maxOutstandingBytes: Int64 = WLREConstants.defaultWindowBytes,
        floorFiles: Int = 1,
        ceilingFiles: Int = 16
    ) {
        self.floorFiles = max(1, floorFiles)
        self.ceilingFiles = max(self.floorFiles, ceilingFiles)
        self.maxOutstandingFiles = min(max(self.floorFiles, maxOutstandingFiles), self.ceilingFiles)
        self.maxOutstandingBytes = max(1, maxOutstandingBytes)
        self.consecutiveSuccesses = 0
        self.consecutiveFailures = 0
    }

    public mutating func recordSuccess() {
        consecutiveSuccesses += 1
        consecutiveFailures = 0
        if consecutiveSuccesses >= 3, maxOutstandingFiles < ceilingFiles {
            maxOutstandingFiles += 1
            consecutiveSuccesses = 0
        }
    }

    public mutating func recordFailure() {
        consecutiveFailures += 1
        consecutiveSuccesses = 0
        if consecutiveFailures >= 2 {
            maxOutstandingFiles = max(floorFiles, maxOutstandingFiles - 1)
            consecutiveFailures = 0
        }
    }

    public func effectiveFileLimit(constrained: Bool) -> Int {
        constrained ? max(floorFiles, min(maxOutstandingFiles, WLREConstants.defaultWindowFilesConstrained)) : maxOutstandingFiles
    }

    public func decide(
        outstandingFiles: Int,
        outstandingBytes: Int64,
        nextByteCount: Int64,
        constrained: Bool = false
    ) -> WLREWindowDecision {
        let limit = effectiveFileLimit(constrained: constrained)
        if outstandingFiles >= limit { return .waitForWindow }
        let nextTotal = WLREStorageMath.addingClamped(outstandingBytes, max(0, nextByteCount))
        if outstandingFiles > 0, nextTotal > maxOutstandingBytes { return .waitForWindow }
        return constrained ? .constrained : .allow
    }
}

// MARK: - Session-level single-flight bookkeeping (pure helper)

/// Coalesces concurrent reconciliation requests. A request that arrives while
/// a reconciliation runs marks another pass as needed so no trigger is lost.
public struct WLRESingleFlightGate: Sendable, Equatable {
    public private(set) var isRunning = false
    public private(set) var pendingRequest = false
    public private(set) var lastTrigger: String?

    public init() {}

    public mutating func begin(trigger: String) -> Bool {
        if isRunning {
            pendingRequest = true
            return false
        }
        isRunning = true
        lastTrigger = trigger
        return true
    }

    public mutating func finish() -> Bool {
        isRunning = false
        if pendingRequest {
            pendingRequest = false
            return true
        }
        return false
    }
}
