import Foundation

public enum DownloadJobState: String, Codable, Sendable, CaseIterable {
    case queued
    case resolving
    case downloading
    case paused
    case verifying
    case completed
    case failed
    case cancelled

    public var isActiveOrQueued: Bool {
        switch self {
        case .queued, .resolving, .downloading, .verifying:
            return true
        case .paused, .completed, .failed, .cancelled:
            return false
        }
    }
}

public enum DownloadPriority: Int, Codable, Comparable, Hashable, Sendable {
    case low = 0
    case normal = 1
    case high = 2

    public static func < (lhs: DownloadPriority, rhs: DownloadPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum DownloadFailureCategory: String, Codable, Hashable, Sendable {
    case networkUnavailable
    case wifiRequired
    case rateLimited
    case expiredStream
    case insufficientStorage
    case unsupportedStream
    case corruptedAudio
    case serverError
    case persistenceFailed
    case unknown
    // Content, authorization and format failures. These are deliberately
    // distinct from extraction/network errors: a restricted recording needs a
    // different user message and a different retry decision.
    case authenticationRequired
    case contentUnavailable
    case contentRestricted
    case downloadNotPermitted
    case recordingNotFound
    case invalidMedia
    case expiredAuthorization
    case unsupportedFormat
    case cancelled

    public var displayTitle: String {
        switch self {
        case .networkUnavailable: return "No Internet Connection"
        case .wifiRequired: return "Waiting for Wi-Fi"
        case .rateLimited: return "Temporarily Rate-Limited"
        case .expiredStream: return "Stream Link Expired"
        case .insufficientStorage: return "Insufficient Storage"
        case .unsupportedStream: return "Offline Save Unavailable"
        case .corruptedAudio: return "Audio Verification Failed"
        case .serverError: return "Service Unavailable"
        case .persistenceFailed: return "Disk Write Failed"
        case .unknown: return "Download Failed"
        case .authenticationRequired: return "Sign-In Required"
        case .contentUnavailable: return "Content Unavailable"
        case .contentRestricted: return "Content Restricted"
        case .downloadNotPermitted: return "Download Not Permitted"
        case .recordingNotFound: return "Recording Not Found"
        case .invalidMedia: return "Invalid Media"
        case .expiredAuthorization: return "Media Link Expired"
        case .unsupportedFormat: return "Unsupported Format"
        case .cancelled: return "Download Cancelled"
        }
    }

    /// A concise sentence safe to show in place of a provider error. It never
    /// includes raw HTTP bodies, stack traces or extraction internals.
    public var userMessage: String {
        switch self {
        case .authenticationRequired:
            return "This recording needs a signed-in session before it can be downloaded."
        case .contentUnavailable:
            return "This recording isn't available from the provider right now."
        case .contentRestricted:
            return "This recording is restricted by the provider and can't be downloaded."
        case .downloadNotPermitted:
            return "The provider doesn't allow this recording to be downloaded."
        case .recordingNotFound:
            return "The provider couldn't find this recording."
        case .invalidMedia:
            return "The provider returned something that isn't valid audio."
        case .expiredAuthorization:
            return "The download link expired before it finished. Retrying will request a fresh one."
        case .unsupportedFormat:
            return "This recording isn't offered in a format this device can save offline."
        case .cancelled:
            return "The download was cancelled."
        default:
            return "The download couldn't be completed."
        }
    }

    /// Permanent failures are not retried automatically: retrying an access
    /// restriction only loops. A manual retry is still allowed, for example
    /// after the listener signs in.
    public var isPermanent: Bool {
        switch self {
        case .contentRestricted, .downloadNotPermitted, .recordingNotFound, .unsupportedFormat:
            return true
        default:
            return false
        }
    }

    /// Files that may exist from an interrupted attempt are safe to discard for
    /// these categories.
    public var invalidatesPartialFile: Bool {
        switch self {
        case .invalidMedia, .corruptedAudio, .unsupportedFormat, .contentRestricted, .downloadNotPermitted:
            return true
        default:
            return false
        }
    }
}

public enum DownloadOrigin: String, Codable, Hashable, Sendable {
    case manual
    case automatic
}

/// Whether the downloaded audio has passed post-transfer validation.
/// Distinct from `DownloadJobState.verifying` (validation in progress): this is
/// the durable outcome, so a playlist is never reported as downloaded while any
/// of its jobs still sits at `.pending` or `.failed` here.
public enum DownloadVerificationState: String, Codable, Hashable, Sendable {
    case pending
    case verified
    case failed
}

public struct DownloadJob: Codable, Sendable, Identifiable, Hashable {
    public var id: String { videoId }
    public var videoId: String
    public var song: Song
    public var state: DownloadJobState
    public var progress: Double
    public var bytesWritten: Int64
    public var expectedBytes: Int64?
    public var attempts: Int
    public var lastError: String?
    public var fileName: String?
    public var pausedByUser: Bool
    public var priority: DownloadPriority
    public var batchId: String?
    public var batchTitle: String?
    public var failureCategory: DownloadFailureCategory?
    public var origin: DownloadOrigin
    public var createdAt: Date
    public var updatedAt: Date
    /// Identifier of the live background `URLSessionDownloadTask` owning this job,
    /// if any. Non-nil means the transfer is daemon-owned: the foreground pump must
    /// not start it, and `resumeOnLaunch` must not re-queue it until reconciliation
    /// proves the task is gone.
    public var transferTaskIdentifier: Int?
    /// Resume data captured by cancelling a background download task. Single-use:
    /// consumed when a new background task is created from it, cleared when the
    /// task fails (stale resume data fails fast). Kept across pause/resume so a
    /// later background handoff can continue mid-file; never used by the
    /// foreground piece-wise fetcher, which resumes from the `.part` file instead.
    public var resumeData: Data?
    /// Durable outcome of audio validation for this job (see
    /// `DownloadVerificationState`).
    public var verificationState: DownloadVerificationState
    /// Last resolved stream URL (diagnostics / expiry detection only). Stream URLs
    /// expire, so this is never fetched directly: an expired source is always
    /// re-resolved through Innertube, with 403s going through `reportStreamBlocked`.
    public var sourceURL: String?

    public var isAutomatic: Bool { origin == .automatic }

    /// True while a background URLSession task owns this job's transfer.
    public var isBackgroundOwned: Bool { transferTaskIdentifier != nil }

    /// Clears background-transfer ownership without touching `resumeData`, which
    /// stays valid across pause/resume and retry. Callers that discard the partial
    /// file or finish the job terminally must clear `resumeData` separately.
    public mutating func resetTransferState() {
        transferTaskIdentifier = nil
        verificationState = .pending
        sourceURL = nil
    }

    public var hasKnownProgress: Bool {
        if state == .completed { return true }
        guard let expectedBytes, expectedBytes > 0 else { return false }
        return true
    }

    public init(
        song: Song,
        priority: DownloadPriority = .normal,
        batchId: String? = nil,
        batchTitle: String? = nil,
        origin: DownloadOrigin = .manual
    ) {
        self.origin = origin
        self.videoId = song.videoId
        self.song = song
        self.state = .queued
        self.progress = 0
        self.bytesWritten = 0
        self.expectedBytes = nil
        self.attempts = 0
        self.lastError = nil
        self.fileName = nil
        self.pausedByUser = false
        self.priority = priority
        self.batchId = batchId
        self.batchTitle = batchTitle
        self.failureCategory = nil
        self.createdAt = Date()
        self.updatedAt = Date()
        self.transferTaskIdentifier = nil
        self.resumeData = nil
        self.verificationState = .pending
        self.sourceURL = nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoId = try c.decode(String.self, forKey: .videoId)
        song = try c.decode(Song.self, forKey: .song)
        state = try c.decodeIfPresent(DownloadJobState.self, forKey: .state) ?? .queued
        progress = try c.decodeIfPresent(Double.self, forKey: .progress) ?? 0
        bytesWritten = try c.decodeIfPresent(Int64.self, forKey: .bytesWritten) ?? 0
        expectedBytes = try c.decodeIfPresent(Int64.self, forKey: .expectedBytes)
        attempts = try c.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName)
        pausedByUser = try c.decodeIfPresent(Bool.self, forKey: .pausedByUser) ?? false
        priority = try c.decodeIfPresent(DownloadPriority.self, forKey: .priority) ?? .normal
        batchId = try c.decodeIfPresent(String.self, forKey: .batchId)
        batchTitle = try c.decodeIfPresent(String.self, forKey: .batchTitle)
        failureCategory = try c.decodeIfPresent(DownloadFailureCategory.self, forKey: .failureCategory)
        origin = try c.decodeIfPresent(DownloadOrigin.self, forKey: .origin) ?? .manual
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        transferTaskIdentifier = try c.decodeIfPresent(Int.self, forKey: .transferTaskIdentifier)
        resumeData = try c.decodeIfPresent(Data.self, forKey: .resumeData)
        verificationState = try c.decodeIfPresent(DownloadVerificationState.self, forKey: .verificationState) ?? .pending
        sourceURL = try c.decodeIfPresent(String.self, forKey: .sourceURL)
    }
}

public struct DownloadBatchSummary: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var totalTracks: Int
    public var completedTracks: Int
    public var activeTracks: Int
    public var queuedTracks: Int
    public var pausedTracks: Int
    public var failedTracks: Int
    public var bytesWritten: Int64
    public var knownExpectedBytes: Int64?

    public init(
        id: String,
        title: String,
        totalTracks: Int,
        completedTracks: Int,
        activeTracks: Int,
        queuedTracks: Int,
        pausedTracks: Int,
        failedTracks: Int,
        bytesWritten: Int64,
        knownExpectedBytes: Int64?
    ) {
        self.id = id
        self.title = title
        self.totalTracks = totalTracks
        self.completedTracks = completedTracks
        self.activeTracks = activeTracks
        self.queuedTracks = queuedTracks
        self.pausedTracks = pausedTracks
        self.failedTracks = failedTracks
        self.bytesWritten = bytesWritten
        self.knownExpectedBytes = knownExpectedBytes
    }

    public var byteFraction: Double? {
        guard let expected = knownExpectedBytes, expected > 0 else { return nil }
        return min(1.0, max(0.0, Double(bytesWritten) / Double(expected)))
    }

    public var isFinished: Bool {
        activeTracks == 0 && queuedTracks == 0 && pausedTracks == 0
    }
}

public actor DownloadStore {
    public let file: URL
    private var jobs: [String: DownloadJob] = [:]
    private var lastProgressPersist: [String: Date] = [:]
    private var persistTask: Task<Void, Never>?
    private var dirty = false
    private static let progressPersistInterval: TimeInterval = 2.0

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.file = directory.appendingPathComponent("downloads-jobs.json")
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder().decode([DownloadJob].self, from: data) {
            jobs = Dictionary(decoded.map { ($0.videoId, $0) }, uniquingKeysWith: { _, last in last })
        } else if FileManager.default.fileExists(atPath: file.path) {
            let backup = directory.appendingPathComponent("downloads-jobs.json.corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: file, to: backup)
        }
    }

    public func all() -> [DownloadJob] {
        jobs.values.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.createdAt < $1.createdAt
        }
    }

    public func job(id: String) -> DownloadJob? {
        jobs[id]
    }

    public func upsert(_ job: DownloadJob, immediate: Bool = false) {
        jobs[job.videoId] = job
        if immediate {
            flushNow()
        } else {
            schedulePersist()
        }
    }

    public func upsertAll(_ batch: [DownloadJob]) {
        guard !batch.isEmpty else { return }
        for job in batch {
            jobs[job.videoId] = job
        }
        flushNow()
    }

    public func updateProgress(_ job: DownloadJob) {
        jobs[job.videoId] = job
        let now = Date()
        if let last = lastProgressPersist[job.videoId], now.timeIntervalSince(last) < Self.progressPersistInterval {
            return
        }
        lastProgressPersist[job.videoId] = now
        schedulePersist()
    }

    public func remove(id: String) {
        guard jobs.removeValue(forKey: id) != nil else { return }
        lastProgressPersist.removeValue(forKey: id)
        schedulePersist()
    }

    public func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var changed = false
        for id in ids {
            if jobs.removeValue(forKey: id) != nil {
                changed = true
            }
            lastProgressPersist.removeValue(forKey: id)
        }
        if changed {
            flushNow()
        }
    }

    public func removeAll(matching predicate: (DownloadJob) -> Bool) {
        let before = jobs.count
        jobs = jobs.filter { !predicate($0.value) }
        if jobs.count != before {
            flushNow()
        }
    }

    public func flushNow() {
        persistTask?.cancel()
        persistTask = nil
        dirty = false
        writeSnapshotNow()
    }

    private func schedulePersist() {
        dirty = true
        guard persistTask == nil else { return }
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self else { return }
            await self.commitScheduledPersist()
        }
    }

    private func commitScheduledPersist() {
        persistTask = nil
        guard dirty else { return }
        dirty = false
        writeSnapshotNow()
    }

    private func writeSnapshotNow() {
        let ordered = jobs.values.sorted { $0.createdAt < $1.createdAt }
        guard let data = try? JSONEncoder().encode(ordered) else { return }
        try? data.write(to: file, options: [.atomic])
    }
}

public typealias DownloadJobStore = DownloadStore
