import Foundation

/// Fixed event vocabulary for the replication journal. A developer can
/// reconstruct the life of any asset from these rows.
public enum WLREEventName {
    public static let libraryEnumerationStarted = "library.enumeration.started"
    public static let libraryEnumerationCompleted = "library.enumeration.completed"
    public static let manifestRootCreated = "manifest.root.created"
    public static let manifestPageCreated = "manifest.page.created"
    public static let manifestPageReceived = "manifest.page.received"
    public static let manifestPageVerified = "manifest.page.verified"
    public static let manifestCommitted = "manifest.committed"
    public static let assetPreparationStarted = "asset.preparation.started"
    public static let assetPreparationCompleted = "asset.preparation.completed"
    public static let assetPreparationFailed = "asset.preparation.failed"
    public static let transportJobPersisted = "transport.job.persisted"
    public static let transportFileSubmitted = "transport.file.submitted"
    public static let transportFileCompleted = "transport.file.completed"
    public static let transportFileFailed = "transport.file.failed"
    public static let watchFileStaged = "watch.file.staged"
    public static let watchAssetVerified = "watch.asset.verified"
    public static let watchAssetInstalled = "watch.asset.installed"
    public static let watchAssetRejected = "watch.asset.rejected"
    public static let watchReceiptPersisted = "watch.receipt.persisted"
    public static let watchReceiptSubmitted = "watch.receipt.submitted"
    public static let iosReceiptReconciled = "ios.receipt.reconciled"
    public static let inventoryReported = "inventory.reported"
    public static let inventoryReconciled = "inventory.reconciled"
    public static let recoveryInconsistencyDetected = "recovery.inconsistency.detected"
    public static let recoveryInconsistencyResolved = "recovery.inconsistency.resolved"
    public static let libraryCompletionConfirmed = "library.completion.confirmed"
    public static let reconciliationStarted = "reconciliation.started"
    public static let reconciliationFinished = "reconciliation.finished"
    public static let sessionStateChanged = "session.state.changed"
    public static let storageReported = "storage.reported"
    public static let controlApplied = "control.applied"
}

/// Lightweight counters for the diagnostics screen and tests. No heap growth:
/// fixed fields only.
public struct WLREMetricsCollector: Sendable, Equatable {
    public var enumerations: Int = 0
    public var manifestsBuilt: Int = 0
    public var pagesSent: Int = 0
    public var filesSubmitted: Int = 0
    public var bytesSubmitted: Int64 = 0
    public var receiptsProcessed: Int = 0
    public var duplicateReceipts: Int = 0
    public var recoveries: Int = 0
    public var failures: Int = 0
    public var lastReconcileDuration: TimeInterval = 0
    public var maximumReconcileDuration: TimeInterval = 0
    public var lastManifestBuildDuration: TimeInterval = 0

    public init() {}

    public mutating func recordReconcile(duration: TimeInterval) {
        lastReconcileDuration = duration
        maximumReconcileDuration = max(maximumReconcileDuration, duration)
    }

    public mutating func recordFailure() {
        failures += 1
    }
}

public enum WLREHealthLevel: String, Sendable {
    case healthy
    case attention
    case blocked

    public var title: String {
        switch self {
        case .healthy: return "Healthy"
        case .attention: return "Needs attention"
        case .blocked: return "Blocked"
        }
    }
}

public struct WLREHealthStatus: Sendable, Equatable {
    public var level: WLREHealthLevel
    public var reasons: [String]
}

/// Turns persisted state and session facts into one health verdict. The
/// monitor never invents a reason that is not backed by a state fact.
public enum WLREHealthMonitor {
    public static func evaluate(
        summary: WLRELedgerSummary,
        completion: WLRECompletionReport,
        paused: Bool,
        preferenceEnabled: Bool,
        sessionActivated: Bool,
        watchPaired: Bool,
        lastError: String?
    ) -> WLREHealthStatus {
        var reasons: [String] = []
        if !watchPaired {
            return WLREHealthStatus(level: .blocked, reasons: ["No Apple Watch is paired."])
        }
        if !preferenceEnabled {
            return WLREHealthStatus(level: .attention, reasons: ["Automatic Download Library is off."])
        }
        if paused {
            return WLREHealthStatus(level: .attention, reasons: ["Downloads are paused."])
        }
        if !sessionActivated {
            reasons.append("WatchConnectivity is not active yet.")
        }
        if summary.awaitingVerification > 0 {
            reasons.append("\(summary.awaitingVerification) songs are waiting for watch confirmation.")
        }
        if summary.temporarilyUnavailable > 0 {
            reasons.append("\(summary.temporarilyUnavailable) songs are temporarily unavailable.")
        }
        if completion.storageBlockedCount > 0 {
            reasons.append("Storage is blocking \(completion.storageBlockedCount) songs.")
        }
        if let lastError, !lastError.isEmpty {
            reasons.append(lastError)
        }
        if completion.barrierPassed || summary.totalAssets == 0 {
            return WLREHealthStatus(level: reasons.isEmpty ? .healthy : .attention, reasons: reasons)
        }
        if summary.awaitingTransport == 0 && summary.awaitingPreparation == 0 && summary.awaitingVerification == 0 && summary.temporarilyUnavailable == 0 {
            return WLREHealthStatus(level: .healthy, reasons: reasons)
        }
        return WLREHealthStatus(level: reasons.count > 1 ? .attention : .healthy, reasons: reasons)
    }
}

/// Debug/export snapshot. `accountID` and `deviceID` are never included in the
/// exported text; they are shown only in the on-device diagnostics screen.
public struct WLREDiagnosticsSnapshot: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var accountScope: String?
    public var deviceIdentity: String?
    public var sessionState: String
    public var sessionActivation: String
    public var reachable: Bool
    public var hasContentPending: Bool
    public var outstandingFileTransfers: Int
    public var outstandingUserInfoTransfers: Int
    public var manifestID: String?
    public var libraryRevision: Int64
    public var expectedManifestPages: Int
    public var receivedManifestPages: Int
    public var ledgerSummary: WLRELedgerSummary
    public var preparedAssets: Int
    public var submittedAssets: Int
    public var durablyReceivedAssets: Int
    public var verifiedAssets: Int
    public var installedAssets: Int
    public var pendingReceipts: Int
    public var storageReservations: Int
    public var reservedBytes: Int64
    public var watchStorage: String
    public var completionHeadline: String
    public var completionStatus: String
    public var recoveryOperationCount: Int
    public var recentFailureCategories: [String]
    public var lastBackgroundOpportunity: Date?
    public var lastPlaybackResolution: String?
    public var recentEvents: [WLREJournalEvent]

    public init(
        generatedAt: Date = Date(),
        accountScope: String? = nil,
        deviceIdentity: String? = nil,
        sessionState: String = "idle",
        sessionActivation: String = "unknown",
        reachable: Bool = false,
        hasContentPending: Bool = false,
        outstandingFileTransfers: Int = 0,
        outstandingUserInfoTransfers: Int = 0,
        manifestID: String? = nil,
        libraryRevision: Int64 = 0,
        expectedManifestPages: Int = 0,
        receivedManifestPages: Int = 0,
        ledgerSummary: WLRELedgerSummary = WLRELedgerSummary(),
        preparedAssets: Int = 0,
        submittedAssets: Int = 0,
        durablyReceivedAssets: Int = 0,
        verifiedAssets: Int = 0,
        installedAssets: Int = 0,
        pendingReceipts: Int = 0,
        storageReservations: Int = 0,
        reservedBytes: Int64 = 0,
        watchStorage: String = "Unknown",
        completionHeadline: String = "Not started",
        completionStatus: String = "incomplete",
        recoveryOperationCount: Int = 0,
        recentFailureCategories: [String] = [],
        lastBackgroundOpportunity: Date? = nil,
        lastPlaybackResolution: String? = nil,
        recentEvents: [WLREJournalEvent] = []
    ) {
        self.generatedAt = generatedAt
        self.accountScope = accountScope
        self.deviceIdentity = deviceIdentity
        self.sessionState = sessionState
        self.sessionActivation = sessionActivation
        self.reachable = reachable
        self.hasContentPending = hasContentPending
        self.outstandingFileTransfers = outstandingFileTransfers
        self.outstandingUserInfoTransfers = outstandingUserInfoTransfers
        self.manifestID = manifestID
        self.libraryRevision = libraryRevision
        self.expectedManifestPages = expectedManifestPages
        self.receivedManifestPages = receivedManifestPages
        self.ledgerSummary = ledgerSummary
        self.preparedAssets = preparedAssets
        self.submittedAssets = submittedAssets
        self.durablyReceivedAssets = durablyReceivedAssets
        self.verifiedAssets = verifiedAssets
        self.installedAssets = installedAssets
        self.pendingReceipts = pendingReceipts
        self.storageReservations = storageReservations
        self.reservedBytes = reservedBytes
        self.watchStorage = watchStorage
        self.completionHeadline = completionHeadline
        self.completionStatus = completionStatus
        self.recoveryOperationCount = recoveryOperationCount
        self.recentFailureCategories = recentFailureCategories
        self.lastBackgroundOpportunity = lastBackgroundOpportunity
        self.lastPlaybackResolution = lastPlaybackResolution
        self.recentEvents = recentEvents
    }

    /// Export copy with identifiers removed.
    public func redacted() -> WLREDiagnosticsSnapshot {
        var copy = self
        copy.accountScope = nil
        copy.deviceIdentity = nil
        copy.recentEvents = recentEvents.map { event in
            var redactedEvent = event
            if let text = redactedEvent.text {
                redactedEvent.text = String(text.prefix(80))
            }
            redactedEvent.correlationID = nil
            redactedEvent.operationID = nil
            return redactedEvent
        }
        return copy
    }

    public func exportedText() -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(redacted()), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

/// Builds a diagnostics snapshot from persisted state plus platform facts.
public enum WLREDiagnosticsEngine {
    public static func snapshot(
        store: WLREPersistentStore,
        accountID: String,
        deviceID: String,
        sessionState: String,
        sessionActivation: String,
        reachable: Bool,
        hasContentPending: Bool,
        outstandingFileTransfers: Int,
        outstandingUserInfoTransfers: Int,
        watchStorage: WLREStorageReport?,
        completion: WLRECompletionReport,
        lastBackgroundOpportunity: Date?,
        lastPlaybackResolution: String?
    ) -> WLREDiagnosticsSnapshot {
        let root = store.latestManifestRoot(accountID: accountID, deviceID: deviceID)
        let revision = completion.libraryRevision
        let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
        let summary = store.ledgerSummary(accountID: accountID, deviceID: deviceID, revision: revision)
        let jobs = store.fetchTransportJobs(accountID: accountID, deviceID: deviceID)
        let receipts = store.fetchReceipts(accountID: accountID, deviceID: deviceID)
        let reservations = store.activeReservations(accountID: accountID, deviceID: deviceID)
        let recovered = store.recoveryOperations(accountID: accountID, deviceID: deviceID, limit: 200)
        let receivedPages = root.map { store.manifestPageIndices(manifestID: $0.manifestID).count } ?? 0
        let failures = receipts.compactMap(\.failureCategory).map(\.rawValue)
        return WLREDiagnosticsSnapshot(
            accountScope: WLREIdentifierValidator.sanitizedComponent(accountID),
            deviceIdentity: WLREIdentifierValidator.sanitizedComponent(deviceID),
            sessionState: sessionState,
            sessionActivation: sessionActivation,
            reachable: reachable,
            hasContentPending: hasContentPending,
            outstandingFileTransfers: outstandingFileTransfers,
            outstandingUserInfoTransfers: outstandingUserInfoTransfers,
            manifestID: root?.manifestID.uuidString,
            libraryRevision: revision,
            expectedManifestPages: root?.expectedPageCount ?? 0,
            receivedManifestPages: receivedPages,
            ledgerSummary: summary,
            preparedAssets: ledger.filter { $0.preparationState == .prepared }.count,
            submittedAssets: ledger.filter { $0.transportState == .submitted || $0.transportState == .completed }.count,
            durablyReceivedAssets: ledger.filter { $0.transportState == .completed }.count,
            verifiedAssets: ledger.filter { $0.verificationState == .verified }.count,
            installedAssets: ledger.filter { $0.installationState == .atLeastInstalled }.count,
            pendingReceipts: receipts.count,
            storageReservations: reservations.count,
            reservedBytes: WLREStorageMath.summingClamped(reservations.map(\.reservedBytes)),
            watchStorage: watchStorage?.state.title ?? "Not reported yet",
            completionHeadline: completion.headline,
            completionStatus: completion.status.rawValue,
            recoveryOperationCount: recovered.count,
            recentFailureCategories: Array(failures.suffix(5)),
            lastBackgroundOpportunity: lastBackgroundOpportunity,
            lastPlaybackResolution: lastPlaybackResolution,
            recentEvents: store.recentEvents(limit: 40)
        )
    }
}

extension WLREInstallationState {
    public var atLeastInstalled: Bool {
        self == .installed || self == .availableOffline
    }
}
