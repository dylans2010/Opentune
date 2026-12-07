import Foundation
import AEFoundation
import AEPersistence

// MARK: - Triggers and tiers

/// Why a recording entered the optimization queue. Every trigger maps to exactly one tier.
public enum AESchedulerTrigger: Sendable, Hashable {
    case nowPlaying
    case upcomingQueue(position: Int)
    case newlyDownloaded
    case favorited
    case recentlyAdded
    case frequentlyPlayed
    case remainingLibrary
    case outdatedProfile
    case userInitiated

    public var displayName: String {
        switch self {
        case .nowPlaying: "Now Playing"
        case .upcomingQueue(let position): "Upcoming #\(position)"
        case .newlyDownloaded: "Newly Downloaded"
        case .favorited: "Favorited"
        case .recentlyAdded: "Recently Added"
        case .frequentlyPlayed: "Frequently Played"
        case .remainingLibrary: "Remaining Library"
        case .outdatedProfile: "Outdated Profile"
        case .userInitiated: "User Initiated"
        }
    }
}

/// The deterministic priority tiers from the scheduler specification.
public enum AEPriorityTier: Int, Sendable, Hashable, CaseIterable, Codable {
    case p0Critical = 0
    case p1Immediate = 1
    case p2High = 2
    case p3Normal = 3
    case p4Background = 4

    public var displayName: String {
        switch self {
        case .p0Critical: "P0 Critical"
        case .p1Immediate: "P1 Immediate"
        case .p2High: "P2 High"
        case .p3Normal: "P3 Normal"
        case .p4Background: "P4 Background"
        }
    }

    /// Maps a trigger to its tier. The mapping is a pure function so tests and the UI agree.
    public static func resolve(trigger: AESchedulerTrigger) -> AEPriorityTier {
        switch trigger {
        case .nowPlaying:
            return .p0Critical
        case .upcomingQueue(let position):
            return position <= 5 ? .p1Immediate : .p3Normal
        case .newlyDownloaded, .favorited, .userInitiated:
            return .p2High
        case .recentlyAdded, .frequentlyPlayed:
            return .p3Normal
        case .remainingLibrary, .outdatedProfile:
            return .p4Background
        }
    }

    public static func priority(for trigger: AESchedulerTrigger) -> Int {
        resolve(trigger: trigger).rawValue
    }
}

// MARK: - Queue job kinds

public enum AEQueueJobKind: String, Codable, Sendable, Hashable, CaseIterable {
    case analysis
    case optimization
    case transitionMetadata
    case stemGeneration
    case containerPackaging
    case waveform

    public var displayName: String {
        switch self {
        case .analysis: "Analysis"
        case .optimization: "Optimization"
        case .transitionMetadata: "Transition Metadata"
        case .stemGeneration: "Stem Generation"
        case .containerPackaging: "Container Packaging"
        case .waveform: "Waveform"
        }
    }
}

// MARK: - Status

public struct AEQueueStatus: Codable, Sendable, Hashable {
    public var pending: Int
    public var claimed: Int
    public var failed: Int
    public var completed: Int
    public var isPaused: Bool
    public var backend: String

    public init(
        pending: Int = 0,
        claimed: Int = 0,
        failed: Int = 0,
        completed: Int = 0,
        isPaused: Bool = false,
        backend: String = ""
    ) {
        self.pending = pending
        self.claimed = claimed
        self.failed = failed
        self.completed = completed
        self.isPaused = isPaused
        self.backend = backend
    }

    public var outstanding: Int { pending + claimed }
}

// MARK: - Queue

/// A persistent, deduplicated, priority-ordered job queue.
///
/// The SQLite-backed catalog is authoritative. If the catalog cannot be opened the queue can be
/// created in memory; that mode is marked clearly on `backendDescription` and is never used by the
/// library scheduler in production.
public actor PersistentDeduplicatedQueue {
    private let catalog: AECatalogStore?
    private let maximumAttempts: Int
    private let baseDelaySeconds: Double
    private var memory: [Int64: AECatalogQueueItem] = [:]
    private var memoryDedupeKeys: [String: Int64] = [:]
    private var memoryClaimDates: [Int64: Date] = [:]
    private var nextMemoryID: Int64 = 1
    private var failedJobIDs: Set<Int64> = []
    public private(set) var isPaused = false

    public var backendDescription: String {
        catalog == nil ? "in-memory fallback (not persistent)" : "SQLite WAL catalog"
    }

    public init(
        catalog: AECatalogStore?,
        maximumAttempts: Int = 5,
        baseDelaySeconds: Double = 30
    ) {
        self.catalog = catalog
        self.maximumAttempts = max(1, maximumAttempts)
        self.baseDelaySeconds = max(1, baseDelaySeconds)
    }

    /// Explicitly in-memory queue for tests or when no storage is available.
    public init(
        inMemoryWithMaximumAttempts maximumAttempts: Int = 5,
        baseDelaySeconds: Double = 30
    ) {
        catalog = nil
        self.maximumAttempts = max(1, maximumAttempts)
        self.baseDelaySeconds = max(1, baseDelaySeconds)
    }

    // MARK: Insertion

    @discardableResult
    public func enqueue(
        kind: AEQueueJobKind,
        tier: AEPriorityTier = .p3Normal,
        payload: Data,
        dedupeKey: String?,
        now: Date = Date()
    ) async throws(AEError) -> Int64 {
        if let catalog {
            return try await catalog.enqueue(
                kind: kind.rawValue,
                priority: tier.rawValue,
                payload: payload,
                dedupeKey: dedupeKey,
                now: now
            )
        }
        if let dedupeKey, let existing = memoryDedupeKeys[dedupeKey], memory[existing] != nil {
            return existing
        }
        let id = nextMemoryID
        nextMemoryID += 1
        var item = AECatalogQueueItem(
            id: id,
            kind: kind.rawValue,
            priority: tier.rawValue,
            payload: payload,
            dedupeKey: dedupeKey,
            attempts: 0,
            nextAttemptAt: now,
            state: .pending
        )
        memory[id] = item
        if let dedupeKey { memoryDedupeKeys[dedupeKey] = id }
        item.state = .pending
        return id
    }

    // MARK: Claiming

    public func pause() { isPaused = true }
    public func resume() { isPaused = false }

    /// Claims the highest-priority runnable job, or `nil` when paused/empty.
    public func claimNext(now: Date = Date()) async throws(AEError) -> AECatalogQueueItem? {
        guard !isPaused else { return nil }
        if let catalog {
            return try await catalog.claimNext(now: now)
        }
        let ready = memory.values
            .filter { $0.state == .pending && $0.nextAttemptAt <= now }
            .sorted { ($0.priority, $0.id) < ($1.priority, $1.id) }
        guard var item = ready.first else { return nil }
        item.state = .claimed
        item.attempts += 0
        memory[item.id] = item
        memoryClaimDates[item.id] = now
        return item
    }

    public func item(id: Int64) async throws(AEError) -> AECatalogQueueItem? {
        if let catalog { return try await catalog.queueItem(id: id) }
        return memory[id]
    }

    // MARK: Completion

    public func complete(id: Int64, now: Date = Date()) async throws(AEError) {
        if let catalog {
            try await catalog.complete(id: id, now: now)
            failedJobIDs.remove(id)
            return
        }
        guard var item = memory[id] else {
            throw AEError(code: .notFound, message: "No queue job \(id).")
        }
        item.state = .completed
        item.nextAttemptAt = now
        memory[id] = item
        failedJobIDs.remove(id)
    }

    @discardableResult
    public func fail(id: Int64, error: String, now: Date = Date()) async throws(AEError) -> AECatalogQueueItem.State {
        if let catalog {
            let state = try await catalog.fail(
                id: id,
                error: error,
                now: now,
                maxAttempts: maximumAttempts,
                baseDelaySeconds: baseDelaySeconds
            )
            if state == .failed { failedJobIDs.insert(id) }
            return state
        }
        guard var item = memory[id] else {
            throw AEError(code: .notFound, message: "No queue job \(id).")
        }
        item.attempts += 1
        item.lastError = String(error.prefix(2_000))
        let state: AECatalogQueueItem.State = item.attempts >= maximumAttempts ? .failed : .pending
        let exponent = min(max(item.attempts - 1, 0), 16)
        let delay = min(baseDelaySeconds * pow(2, Double(exponent)), 3_600)
        item.state = state
        item.nextAttemptAt = state == .failed ? now : now.addingTimeInterval(delay)
        memory[id] = item
        if state == .failed { failedJobIDs.insert(id) }
        return state
    }

    public func requeue(id: Int64, now: Date = Date()) async throws(AEError) {
        if let catalog {
            try await catalog.requeue(id: id, now: now)
            failedJobIDs.remove(id)
            return
        }
        guard var item = memory[id] else {
            throw AEError(code: .notFound, message: "No queue job \(id).")
        }
        item.state = .pending
        item.attempts = 0
        item.nextAttemptAt = now
        memory[id] = item
        failedJobIDs.remove(id)
    }

    /// Requeues every job that exhausted its retries during this process lifetime.
    @discardableResult
    public func retryFailed(now: Date = Date()) async throws(AEError) -> Int {
        let ids = failedJobIDs
        var count = 0
        for id in ids {
            try await requeue(id: id, now: now)
            count += 1
        }
        return count
    }

    public func cancel(id: Int64) async throws(AEError) {
        if let catalog {
            try await catalog.removeQueueItem(id: id)
        } else {
            memory.removeValue(forKey: id)
            memoryClaimDates.removeValue(forKey: id)
            failedJobIDs.remove(id)
        }
    }

    // MARK: Recovery

    /// Returns jobs whose claim lease expired to the pending state.
    @discardableResult
    public func recoverClaims(olderThan seconds: Double = 0, now: Date = Date()) async throws(AEError) -> Int {
        if let catalog {
            return try await catalog.recoverClaims(olderThan: seconds, now: now)
        }
        var recovered = 0
        for (id, item) in memory where item.state == .claimed {
            let claimedAt = memoryClaimDates[id] ?? .distantPast
            guard now.timeIntervalSince(claimedAt) >= seconds else { continue }
            var updated = item
            updated.state = .pending
            updated.nextAttemptAt = now
            memory[id] = updated
            recovered += 1
        }
        return recovered
    }

    // MARK: Status

    public func status() async throws(AEError) -> AEQueueStatus {
        if let catalog {
            return AEQueueStatus(
                pending: try await catalog.queueCount(state: .pending),
                claimed: try await catalog.queueCount(state: .claimed),
                failed: try await catalog.queueCount(state: .failed),
                completed: try await catalog.queueCount(state: .completed),
                isPaused: isPaused,
                backend: backendDescription
            )
        }
        return AEQueueStatus(
            pending: memory.values.filter { $0.state == .pending }.count,
            claimed: memory.values.filter { $0.state == .claimed }.count,
            failed: memory.values.filter { $0.state == .failed }.count,
            completed: memory.values.filter { $0.state == .completed }.count,
            isPaused: isPaused,
            backend: backendDescription
        )
    }
}
