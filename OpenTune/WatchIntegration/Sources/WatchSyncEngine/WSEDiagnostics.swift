import Foundation

/// One measured step. Stages record real durations; nothing is fabricated.
public struct WSETimingSample: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var stage: String
    public var durationSeconds: Double
    public var bytes: Int64
    public var measuredAt: Date

    public init(id: String = UUID().uuidString, stage: String, durationSeconds: Double, bytes: Int64 = 0, measuredAt: Date = Date()) {
        self.id = id
        self.stage = stage
        self.durationSeconds = durationSeconds
        self.bytes = bytes
        self.measuredAt = measuredAt
    }
}

/// Lightweight in-memory timing recorder for diagnostics.
public struct WSEPerformanceMonitor: Sendable {
    public private(set) var samples: [WSETimingSample]
    public let capacity: Int

    public init(capacity: Int = 200) {
        self.capacity = capacity
        self.samples = []
    }

    public mutating func record(stage: String, start: Date, end: Date = Date(), bytes: Int64 = 0) {
        let sample = WSETimingSample(
            stage: stage,
            durationSeconds: max(0, end.timeIntervalSince(start)),
            bytes: bytes
        )
        samples.append(sample)
        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }

    public func last(stage: String) -> WSETimingSample? {
        samples.last { $0.stage == stage }
    }
}

/// Structured diagnostic event. Values are a fixed vocabulary plus numbers;
/// never song titles, account ids, pairing codes or tokens.
public struct WSEEventLogRecord: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var category: String
    public var name: String
    public var numberValue: Double?
    public var textValue: String?

    public init(timestamp: Date = Date(), category: String, name: String, numberValue: Double? = nil, textValue: String? = nil) {
        self.timestamp = timestamp
        self.category = category
        self.name = name
        self.numberValue = numberValue
        self.textValue = textValue
    }
}

public struct WSEEventLog: Codable, Sendable, Equatable {
    public private(set) var records: [WSEEventLogRecord]
    public let capacity: Int

    public init(records: [WSEEventLogRecord] = [], capacity: Int = 500) {
        self.capacity = capacity
        self.records = records
    }

    public mutating func log(_ category: String, _ name: String, number: Double? = nil, text: String? = nil, at date: Date = Date()) {
        records.append(WSEEventLogRecord(timestamp: date, category: category, name: name, numberValue: number, textValue: text))
        if records.count > capacity {
            records.removeFirst(records.count - capacity)
        }
    }
}

/// Snapshot for the debug diagnostics and the Listenify Connect screen. It
/// contains state and counts only — no secrets.
public struct WSEHealthReport: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var sessionActivationState: String
    public var isReachable: Bool
    public var isPaired: Bool
    public var syncState: WSESyncState
    public var libraryRevision: Int64
    public var watchRevision: Int64
    public var pendingTransfers: Int
    public var outstandingAcknowledgment: Int
    public var snapshotBytes: Int64
    public var importedSongCount: Int
    public var importedPlaylistCount: Int
    public var retryCount: Int
    public var lastError: String?
    public var recentEvents: [WSEEventLogRecord]
    public var timings: [WSETimingSample]

    public init(
        generatedAt: Date = Date(),
        sessionActivationState: String = "unknown",
        isReachable: Bool = false,
        isPaired: Bool = false,
        syncState: WSESyncState = .unpaired,
        libraryRevision: Int64 = 0,
        watchRevision: Int64 = 0,
        pendingTransfers: Int = 0,
        outstandingAcknowledgment: Int = 0,
        snapshotBytes: Int64 = 0,
        importedSongCount: Int = 0,
        importedPlaylistCount: Int = 0,
        retryCount: Int = 0,
        lastError: String? = nil,
        recentEvents: [WSEEventLogRecord] = [],
        timings: [WSETimingSample] = []
    ) {
        self.generatedAt = generatedAt
        self.sessionActivationState = sessionActivationState
        self.isReachable = isReachable
        self.isPaired = isPaired
        self.syncState = syncState
        self.libraryRevision = libraryRevision
        self.watchRevision = watchRevision
        self.pendingTransfers = pendingTransfers
        self.outstandingAcknowledgment = outstandingAcknowledgment
        self.snapshotBytes = snapshotBytes
        self.importedSongCount = importedSongCount
        self.importedPlaylistCount = importedPlaylistCount
        self.retryCount = retryCount
        self.lastError = lastError
        self.recentEvents = recentEvents
        self.timings = timings
    }

    public var redactedEventLog: [WSEEventLogRecord] {
        recentEvents.map { event in
            var copy = event
            // Text values are protocol names only; anything long is dropped.
            if let text = copy.textValue, text.count > 40 {
                copy.textValue = "redacted"
            }
            return copy
        }
    }
}

/// Simulated fault switches for `#if DEBUG` diagnostics. Never used in release.
public struct WSEFaultInjection: Codable, Sendable, Equatable {
    public var corruptNextSnapshot: Bool
    public var dropNextAcknowledgment: Bool
    public var interruptNextImport: Bool
    public var duplicateNextMutation: Bool
    public var outdatedNextRevision: Bool

    public init(
        corruptNextSnapshot: Bool = false,
        dropNextAcknowledgment: Bool = false,
        interruptNextImport: Bool = false,
        duplicateNextMutation: Bool = false,
        outdatedNextRevision: Bool = false
    ) {
        self.corruptNextSnapshot = corruptNextSnapshot
        self.dropNextAcknowledgment = dropNextAcknowledgment
        self.interruptNextImport = interruptNextImport
        self.duplicateNextMutation = duplicateNextMutation
        self.outdatedNextRevision = outdatedNextRevision
    }
}

/// Records the last synchronization failure without secrets.
public struct WSELastFailure: Codable, Sendable, Equatable {
    public var message: String
    public var stage: String
    public var occurredAt: Date

    public init(message: String, stage: String, occurredAt: Date = Date()) {
        self.message = message
        self.stage = stage
        self.occurredAt = occurredAt
    }
}
