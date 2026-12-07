import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif
#if canImport(Translation)
import Translation
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

public enum LyricsTranslationMode: String, Codable, Sendable, CaseIterable {
    case original
    case originalAndTranslated
    case translatedOnly
}

public enum LyricsTranslationEngine: String, Codable, Sendable, CaseIterable {
    case appleTranslation
    case onDeviceModels
    case fastest
}

public struct TranslatedLyrics: Sendable {
    public let lines: [TranslatedLine]

    public struct TranslatedLine: Sendable {
        public let original: String
        public let translated: String
        public let startTime: TimeInterval?
        public let endTime: TimeInterval?

        public init(original: String, translated: String, startTime: TimeInterval? = nil, endTime: TimeInterval? = nil) {
            self.original = original
            self.translated = translated
            self.startTime = startTime
            self.endTime = endTime
        }
    }

    public init(lines: [TranslatedLine]) {
        self.lines = lines
    }
}

public enum LyricsTranslationAvailability: String, Sendable {
    case supported
    case unsupported
    case unavailable
}

public enum LyricsTranslationPriority: Int, Sendable, CaseIterable {
    case nowPlaying = 0
    case upcoming = 1
    case frequent = 2
    case liked = 3
    case recent = 4
    case downloaded = 5
    case recentlyAdded = 6
    case other = 7
}

/// Observable state of library-wide translation preparation for one song.
public enum TranslationPreparationState: String, Sendable {
    case translated
    case queued
    case translating
    case sameLanguage
    case noLyrics
    case assetsUnavailable
    case failed
    case notPrepared
}

/// Point-in-time progress of library-wide translation preparation.
public struct TranslationPreparationSnapshot: Sendable, Equatable {
    public var pending: Int
    public var active: Int
    public var completedThisSession: Int
    public var failed: Int
    public var assetsUnavailable: Int
    public var lastRunAt: Date?
    public var isRunning: Bool

    public init(
        pending: Int, active: Int, completedThisSession: Int, failed: Int,
        assetsUnavailable: Int, lastRunAt: Date?, isRunning: Bool
    ) {
        self.pending = pending
        self.active = active
        self.completedThisSession = completedThisSession
        self.failed = failed
        self.assetsUnavailable = assetsUnavailable
        self.lastRunAt = lastRunAt
        self.isRunning = isRunning
    }
}

public final class LyricsTranslationManager: @unchecked Sendable {
    public static let shared = LyricsTranslationManager()

    public static let automaticTranslationDefaultsKey = "lyrics.translation.automatic"
    public static let translationModeDefaultsKey = "lyrics.translation.mode"
    public static let preferredTargetLanguageDefaultsKey = "lyrics.translation.targetLanguage"
    public static let translationEngineDefaultsKey = "lyrics.translation.engine"

    public static let didUpdateTranslationNotification = Notification.Name("com.opentune.lyrics-translation.didUpdate")
    public static let preparationDidChangeNotification = Notification.Name("com.opentune.lyrics-translation.preparationDidChange")
    public static let didChangeTargetLanguageNotification = Notification.Name("com.opentune.lyrics-translation.targetLanguageDidChange")
    public static let notificationRecordingIdKey = "recordingId"
    public static let notificationSourceLanguageKey = "sourceLanguageIdentifier"
    public static let notificationTargetLanguageKey = "targetLanguageIdentifier"

    public static let backgroundTaskIdentifier = "com.opentune.lyrics.refresh"
    public static let libraryTranslateBackgroundTaskIdentifier = "com.opentune.lyrics.translate"

    public static let providerIdentifier = "apple-translation"
    public static let modelProviderIdentifier = "apple-foundation-models"
    public static let providerRevision = 1
    static let cacheFormatVersion = 1

    /// Every provider identifier a stored translation may legitimately carry.
    /// Entries written by either engine must read back; restricting reads to
    /// one provider silently orphaned every Foundation Models result.
    private static let supportedProviders: Set<String> = [providerIdentifier, modelProviderIdentifier]

    public var translationMode: LyricsTranslationMode {
        get {
            guard let raw = userDefaults.string(forKey: Self.translationModeDefaultsKey),
                  let mode = LyricsTranslationMode(rawValue: raw) else {
                return .originalAndTranslated
            }
            return mode
        }
        set { userDefaults.set(newValue.rawValue, forKey: Self.translationModeDefaultsKey) }
    }

    public var translationEngine: LyricsTranslationEngine {
        get { Self.engine(in: userDefaults) }
        set {
            userDefaults.set(newValue.rawValue, forKey: Self.translationEngineDefaultsKey)
            lock.withLock { availabilityCache.removeAll() }
        }
    }

    static func engine(in defaults: UserDefaults) -> LyricsTranslationEngine {
        defaults.string(forKey: translationEngineDefaultsKey).flatMap(LyricsTranslationEngine.init(rawValue:)) ?? .appleTranslation
    }

    public static var isOnDeviceModelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    public var isAutomaticTranslationEnabled: Bool {
        get {
            if userDefaults.object(forKey: Self.automaticTranslationDefaultsKey) == nil { return true }
            return userDefaults.bool(forKey: Self.automaticTranslationDefaultsKey)
        }
        set { userDefaults.set(newValue, forKey: Self.automaticTranslationDefaultsKey) }
    }

    public var preferredTargetLanguage: Locale.Language? {
        get {
            guard let identifier = userDefaults.string(forKey: Self.preferredTargetLanguageDefaultsKey),
                  !identifier.isEmpty else { return nil }
            return Locale.Language(identifier: identifier)
        }
        set {
            if let language = newValue {
                userDefaults.set(language.minimalIdentifier, forKey: Self.preferredTargetLanguageDefaultsKey)
            } else {
                userDefaults.removeObject(forKey: Self.preferredTargetLanguageDefaultsKey)
            }
        }
    }

    public func effectiveTargetLanguage() -> Locale.Language {
        if let preferred = preferredTargetLanguage { return preferred }
        return Locale.Language(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
    }

    private let userDefaults: UserDefaults
    private let dispatchLock = NSLock()
    private var dispatchCounter = 0
    private let translator: any LyricsTranslator
    private let languageDetector: any LyricsLanguageDetector
    private let lyricsCache: LyricsCache
    private let cacheDirectory: URL
    private let maxConcurrentTranslations: Int

    private let lock = NSLock()
    private let backlogPersistenceLock = NSLock()
    private var backlogFeedGeneration = 0
    private var pending: [QueuedJob] = []
    private var inFlight: [JobKey: Task<TranslatedLyrics?, Never>] = [:]
    private var memoryCache: [JobKey: CachedLyricsTranslation] = [:]
    private var memoryOrder: [JobKey] = []
    private var availabilityCache: [String: LyricsTranslationAvailability] = [:]
    private var hits: Int64 = 0
    private var misses: Int64 = 0
    private var evictions: Int64 = 0
    private var activeCount = 0
    private var sequence = 0

    // Library-wide preparation state. `backlog` is the persistent, prioritized
    // work list behind the 50-entry pending queue: jobs sit here until a slot
    // frees up, survive restarts (persisted to disk), and resume on launch.
    private var backlog: [PersistedPreparationJob] = []
    private var failedJobs: [JobKey: FailedRecord] = [:]
    private var completedThisSession = 0
    private var lastPreparationRun: Date?
    private var isFeedingBacklog = false
    private var isBacklogFeedPaused = false
    private var idleContinuations: [CheckedContinuation<Void, Never>] = []
    private var diskIndex: [JobKey: TranslationIndexEntry] = [:]
    private var defaultsObserver: NSObjectProtocol?
    private var lastKnownTargetLanguage: String = ""
    private var lastKnownEngine: String = ""

    private static let maxBacklogEntries = 2_000
    private static let failedRetryInterval: TimeInterval = 24 * 3_600
    private static let backlogFileName = "translation-preparation-jobs.json"
    private static let indexFileName = "translation-index.json"

    /// How many translations run at once. Both engines are on-device and
    /// CPU/Neural Engine bound, so several parallel jobs fill the pipeline
    /// without thrashing; the old value of 2 left most of the device idle and
    /// made a large library crawl.
    public static let defaultConcurrency = 20

    /// How many backlog jobs have their lyrics fetched and validated at once.
    /// Resolving lyrics is I/O bound and used to run strictly one job at a
    /// time, which throttled the whole library far below the translation
    /// concurrency the device was capable of.
    private static let preparationPrefetchWidth = 24

    /// The in-memory queue cap. Preparation tops it up in batches.
    private static let pendingQueueLimit = 120

    private struct TranslationIndexEntry: Codable, Sendable {
        var recordingId: String
        var target: String
        var lyricsHash: String
        var fileName: String
        var cachedAt: Date
    }

    private enum PreparationFailureReason: String, Sendable {
        case noLyrics
        case assetsUnavailable
        case translationFailed
    }

    private struct FailedRecord: Sendable {
        var reason: PreparationFailureReason
        var date: Date
    }

    /// One unfinished library-preparation job, persisted so it resumes after
    /// a restart instead of being forgotten. Carries the song identity only —
    /// lyrics are re-fetched (and re-validated) when the job runs, so a stale
    /// job can never translate lyrics that have since changed.
    ///
    /// A job stays in this list until its translation is actually stored
    /// (or it terminates for a reason that will not change: no lyrics, same
    /// language, a language pair with no on-device assets). `state` records
    /// whether the job has been handed to the in-memory queue yet, so a job
    /// that was being worked on when the app was killed, the device shut down
    /// or the listener pressed "Cancel translations" is retried rather than
    /// lost — the waiting count a user sees is exactly the work left to do.
    private struct PersistedPreparationJob: Codable, Sendable {
        enum State: String, Codable, Sendable {
            case queued
            case running
        }

        var videoId: String
        var title: String
        var artist: String
        var durationText: String?
        var target: String
        var priority: Int
        var sequence: Int
        var enqueuedAt: Date
        var state: State

        var song: Song {
            Song(videoId: videoId, title: title, artist: artist, durationText: durationText)
        }

        init(
            videoId: String, title: String, artist: String, durationText: String?,
            target: String, priority: Int, sequence: Int, enqueuedAt: Date,
            state: State = .queued
        ) {
            self.videoId = videoId
            self.title = title
            self.artist = artist
            self.durationText = durationText
            self.target = target
            self.priority = priority
            self.sequence = sequence
            self.enqueuedAt = enqueuedAt
            self.state = state
        }

        /// Jobs written by an older build have no `state`; they were all
        /// unfinished work, so they come back as `.queued`.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            videoId = try c.decode(String.self, forKey: .videoId)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
            durationText = try c.decodeIfPresent(String.self, forKey: .durationText)
            target = try c.decodeIfPresent(String.self, forKey: .target) ?? ""
            priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? LyricsTranslationPriority.other.rawValue
            sequence = try c.decodeIfPresent(Int.self, forKey: .sequence) ?? 0
            enqueuedAt = try c.decodeIfPresent(Date.self, forKey: .enqueuedAt) ?? Date()
            state = (try c.decodeIfPresent(String.self, forKey: .state))
                .flatMap(State.init(rawValue:)) ?? .queued
        }
    }

    private static let maxMemoryEntries = CachePolicy.translation.maxMemoryEntries
    private static let maxCacheEntries = CachePolicy.translation.maxDiskEntries
    private static let maxCacheBytes: Int64 = CachePolicy.translation.maxDiskBytes

    public init(
        baseDirectory: URL? = nil,
        translator: (any LyricsTranslator)? = nil,
        languageDetector: (any LyricsLanguageDetector)? = nil,
        lyricsCache: LyricsCache? = nil,
        userDefaults: UserDefaults = .standard,
        maxConcurrentTranslations: Int = LyricsTranslationManager.defaultConcurrency
    ) {
        if let baseDirectory {
            self.cacheDirectory = baseDirectory.appendingPathComponent("TranslationCache", isDirectory: true)
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            self.lyricsCache = lyricsCache ?? LyricsCache(directory: baseDirectory)
        } else {
            let disposable = OpenTuneCacheLocations.directory(for: .translation)
            Self.migrateLegacyTranslationsIfNeeded(to: disposable)
            self.cacheDirectory = disposable
            self.lyricsCache = lyricsCache ?? LyricsCache.shared
        }
        self.translator = translator ?? Self.makeDefaultTranslator(userDefaults: userDefaults)
        self.languageDetector = languageDetector ?? Self.makeDefaultDetector()
        self.userDefaults = userDefaults
        self.maxConcurrentTranslations = max(1, maxConcurrentTranslations)
        // Resume unfinished library preparation from the previous run. A job
        // that was mid-translation when the app was killed, the device shut
        // down or the run was cancelled was persisted as `.running`; it is
        // still unfinished work, so it goes back to the front of the queue
        // instead of being dropped — the remaining count survives an
        // interruption.
        var resumed = loadPersistedBacklog()
        var resetInterrupted = false
        for index in resumed.indices where resumed[index].state != .queued {
            resumed[index].state = .queued
            resetInterrupted = true
        }
        self.backlog = resumed
        self.diskIndex = loadOrBuildPersistedIndex()
        self.sequence = backlog.map(\.sequence).max() ?? 0
        if resetInterrupted { persistBacklog() }
        self.lastKnownTargetLanguage = userDefaults.string(forKey: Self.preferredTargetLanguageDefaultsKey) ?? ""
        self.lastKnownEngine = userDefaults.string(forKey: Self.translationEngineDefaultsKey) ?? ""
        // Settings and the lyrics menu write these keys through @AppStorage,
        // bypassing this type's property setters, so watch UserDefaults
        // directly: an engine change invalidates cached availability, and a
        // target-language change re-targets pending preparation work.
        self.defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: userDefaults, queue: nil
        ) { [weak self] _ in
            self?.handleUserDefaultsChange()
        }
    }

    private static func migrateLegacyTranslationsIfNeeded(to destination: URL) {
        let legacy = OpenTuneCacheLocations.authoritativeRoot.appendingPathComponent("TranslationCache", isDirectory: true)
        guard FileManager.default.fileExists(atPath: legacy.path),
              let files = try? FileManager.default.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
            return
        }
        for file in files {
            let target = destination.appendingPathComponent(file.lastPathComponent)
            if !FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.moveItem(at: file, to: target)
            } else {
                try? FileManager.default.removeItem(at: file)
            }
        }
        try? FileManager.default.removeItem(at: legacy)
    }

    public func translatedLyrics(for song: Song, target: Locale.Language) async -> TranslatedLyrics? {
        guard isAutomaticTranslationEnabled else { return nil }
        if let cached = await cachedTranslation(for: song, target: target) {
            return cached
        }
        let key = JobKey(recordingId: song.videoId, target: target.minimalIdentifier)

        let task = lock.withLock { () -> Task<TranslatedLyrics?, Never> in
            if let existing = inFlight[key] {
                return existing
            }
            pending.removeAll { $0.key == key }
            let newTask = Task<TranslatedLyrics?, Never> { [weak self] in
                guard let self else { return nil }
                defer {
                    self.lock.withLock {
                        self.inFlight[key] = nil
                    }
                }
                return await BackgroundWorkCoordinator.shared.run(lane: .lyrics, priority: .userRequested) {
                    guard let lyrics = await self.lyrics(for: song) else { return nil }
                    return await self.performTranslation(song: song, lyrics: lyrics, target: target)
                }
            }
            inFlight[key] = newTask
            return newTask
        }
        return await task.value
    }

    /// The listener asked for this translation by hand. It starts
    /// immediately on the caller's task: it does not wait in the preparation
    /// queue, does not yield to background-work policy, and does not depend
    /// on automatic translation being switched on. Observers are always
    /// notified, so the lyrics view picks up the result (or its absence).
    public func translateNow(_ lyrics: Lyrics, for song: Song, target: Locale.Language? = nil) async -> TranslatedLyrics? {
        let target = target ?? effectiveTargetLanguage()
        var result = await cachedTranslation(for: song, target: target)
        if result == nil {
            await lyricsCache.set(lyrics, for: song.videoId)
            result = await performTranslation(song: song, lyrics: lyrics, target: target)
        }
        postUpdate(recordingId: song.videoId, source: nil, target: target)
        return result
    }

    public func requestTranslation(
        for song: Song,
        lyrics: Lyrics,
        target: Locale.Language? = nil,
        priority: LyricsTranslationPriority = .recent
    ) async {
        guard isAutomaticTranslationEnabled else { return }
        if priority != .nowPlaying {
            guard await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI() else { return }
        }
        let resolvedTarget = target ?? effectiveTargetLanguage()
        await lyricsCache.set(lyrics, for: song.videoId)
        let hash = Self.lyricsHash(for: lyrics.fullText)
        if let existing = readEntry(recordingId: song.videoId, target: resolvedTarget.minimalIdentifier),
           existing.lyricsHash == hash {
            return
        }
        if let source = languageDetector.dominantLanguage(for: Self.detectionSample(from: lyrics)),
           source.minimalIdentifier == resolvedTarget.minimalIdentifier {
            return
        }
        if enqueue(song: song, lyrics: lyrics, target: resolvedTarget, priority: priority) == .enqueued {
            drain()
        }
    }

    private enum EnqueueResult {
        case enqueued
        case duplicate
        case full
    }

    /// Lock-guarded core of the pending queue. Returns `.duplicate` when the
    /// job is already queued or running and `.full` when the 50-entry pending
    /// cap is reached, so callers with a persistent backlog can keep the job
    /// instead of silently dropping it.
    private func enqueue(
        song: Song,
        lyrics: Lyrics,
        target: Locale.Language,
        priority: LyricsTranslationPriority
    ) -> EnqueueResult {
        let key = JobKey(recordingId: song.videoId, target: target.minimalIdentifier)
        return lock.withLock { () -> EnqueueResult in
            if pending.contains(where: { $0.key == key }) || inFlight[key] != nil {
                return .duplicate
            }
            guard pending.count < 50 else {
                return .full
            }
            sequence += 1
            pending.append(QueuedJob(key: key, song: song, lyrics: lyrics, target: target, priority: priority, sequence: sequence))
            pending.sort { ($0.priority.rawValue, $0.sequence) < ($1.priority.rawValue, $1.sequence) }
            return .enqueued
        }
    }

    // MARK: - Library-wide translation preparation

    /// Prepares translations for a prioritized, already-deduplicated-by-tier
    /// inventory of the library: currently playing, upcoming queue, frequently
    /// played, Liked, recently played, downloaded, recently added, then the
    /// rest. For each song: a valid cached translation is kept as-is, a song
    /// whose lyrics are already in the target language is skipped, and
    /// anything missing is added to the persistent backlog, which feeds the
    /// bounded pending queue progressively as slots free up. Playback always
    /// has priority: non-now-playing work only runs while
    /// `shouldAllowHeavyBackgroundAI()` allows it, and unfinished jobs persist
    /// across restarts. Nothing is ever re-translated while its lyrics hash
    /// still matches, and no lyrics or translations are fabricated.
    public func prepareLibrary(
        _ tiers: [(priority: LyricsTranslationPriority, songs: [Song])],
        target: Locale.Language? = nil
    ) async {
        await prepareLibrary(
            tiers,
            target: target,
            respectBacklogCap: true,
            bypassAutomaticCheck: false,
            userInitiated: false
        )
    }

    /// Enqueues and translates ALL songs in the provided library tiers that
    /// do not yet have a valid cached translation for the target language.
    /// Intended for explicit user-initiated library preparation from Lyrics
    /// settings: bypasses the 2,000-entry startup cap, clears prior transient
    /// failures so they are retried, and runs immediately without waiting on
    /// background-AI throttling.
    public func translateAllLibraryLyrics(
        _ tiers: [(priority: LyricsTranslationPriority, songs: [Song])],
        target: Locale.Language? = nil
    ) async {
        let resolvedTarget = target ?? effectiveTargetLanguage()
        let targetCode = resolvedTarget.minimalIdentifier
        lock.withLock {
            failedJobs = failedJobs.filter { key, record in
                key.target != targetCode || record.reason == .assetsUnavailable
            }
        }
        await prepareLibrary(
            tiers,
            target: resolvedTarget,
            respectBacklogCap: false,
            bypassAutomaticCheck: true,
            userInitiated: true
        )
    }

    /// Resumes any persisted library preparation backlog whenever the app
    /// becomes active and iOS permits execution.
    public func resumePendingPreparationIfNeeded() {
        let hasBacklog = lock.withLock {
            isBacklogFeedPaused = false
            return !backlog.isEmpty || !pending.isEmpty
        }
        guard hasBacklog else { return }
        Task(priority: .utility) {
            await feedQueueFromBacklog(userInitiated: true)
        }
    }

    /// Runs library translation inside a `BGProcessingTask`, preparing any
    /// remaining library songs and suspending until the batch completes or the
    /// task is cancelled/expired.
    public func runBackgroundLibraryTranslation(
        _ tiers: [(priority: LyricsTranslationPriority, songs: [Song])],
        target: Locale.Language? = nil
    ) async {
        guard isAutomaticTranslationEnabled else { return }
        guard await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI() else { return }
        await prepareLibrary(
            tiers,
            target: target,
            respectBacklogCap: false,
            bypassAutomaticCheck: false,
            userInitiated: false
        )
        await waitUntilIdle()
    }

    private func prepareLibrary(
        _ tiers: [(priority: LyricsTranslationPriority, songs: [Song])],
        target: Locale.Language?,
        respectBacklogCap: Bool,
        bypassAutomaticCheck: Bool,
        userInitiated: Bool
    ) async {
        if !bypassAutomaticCheck {
            guard isAutomaticTranslationEnabled else { return }
        }
        let resolvedTarget = target ?? effectiveTargetLanguage()
        let targetCode = resolvedTarget.minimalIdentifier
        lock.withLock { isBacklogFeedPaused = false }
        // Highest priority wins: the first tier that names a song owns it.
        var seen = Set<String>()
        let (knownKeys, recentFailures) = lock.withLock { () -> (Set<JobKey>, [JobKey: FailedRecord]) in
            var keys = Set(pending.map(\.key))
            keys.formUnion(inFlight.keys)
            keys.formUnion(backlog.map { JobKey(recordingId: $0.videoId, target: $0.target) })
            return (keys, failedJobs)
        }
        var additions: [PersistedPreparationJob] = []
        for (priority, songs) in tiers {
            for song in songs {
                guard seen.insert(song.videoId).inserted else { continue }
                let key = JobKey(recordingId: song.videoId, target: targetCode)
                guard !knownKeys.contains(key) else { continue }
                if !userInitiated,
                   let failed = recentFailures[key],
                   Date().timeIntervalSince(failed.date) < Self.failedRetryInterval {
                    continue
                }
                // Cheap check only, and only for songs the index already
                // knows: no index entry means there is definitely nothing to
                // reuse, so the job goes straight into the work list. Calling
                // the validating lookup for every song cost two file reads per
                // song on a cold run and dominated the whole preparation.
                // The job itself fetches and re-validates before translating,
                // so nothing is re-translated while its hash still matches.
                let indexed = lock.withLock { diskIndex[key] }
                if let indexed, Date().timeIntervalSince(indexed.cachedAt) <= CachePolicy.translation.ttl,
                   await cachedTranslationAgainstCachedLyrics(for: song, target: resolvedTarget) != nil {
                    continue
                }
                let sequenceNumber = lock.withLock { sequence += 1; return sequence }
                additions.append(PersistedPreparationJob(
                    videoId: song.videoId, title: song.title, artist: song.artist,
                    durationText: song.durationText, target: targetCode,
                    priority: priority.rawValue, sequence: sequenceNumber, enqueuedAt: Date()
                ))
                if respectBacklogCap && lock.withLock({ backlog.count + additions.count }) >= Self.maxBacklogEntries {
                    break
                }
            }
            if respectBacklogCap && lock.withLock({ backlog.count + additions.count }) >= Self.maxBacklogEntries {
                break
            }
        }
        guard !additions.isEmpty else {
            await feedQueueFromBacklog(userInitiated: userInitiated)
            return
        }
        lock.withLock {
            backlog.append(contentsOf: additions)
            backlog.sort { ($0.priority, $0.sequence) < ($1.priority, $1.sequence) }
            lastPreparationRun = Date()
        }
        persistBacklog()
        postPreparationChange()
        await feedQueueFromBacklog(userInitiated: userInitiated)
    }

    /// Event hook for the moments a song enters the library: a new song is
    /// added, an Open Share import lands, a playlist is generated, a download
    /// finishes, or lyrics are imported/corrected by hand. Call sites live
    /// outside this file (Library, OpenShareCenter, DownloadManager,
    /// LyricsPane); this is the single entry point they share so preparation
    /// stays deduplicated and persistent. The job validates the cache and the
    /// lyrics hash before translating, so re-importing unchanged lyrics is a
    /// no-op.
    public func enqueuePreparation(
        for songs: [Song],
        priority: LyricsTranslationPriority,
        target: Locale.Language? = nil
    ) async {
        await prepareLibrary([(priority: priority, songs: songs)], target: target)
    }

    /// A completed download is an explicit request to have its lyrics ready
    /// offline, even when general background translation is disabled. The
    /// downloaded priority still respects the normal background-AI gate for
    /// other queued work.
    public func enqueueDownloadedPreparation(for song: Song, target: Locale.Language? = nil) async {
        await prepareLibrary(
            [(priority: .downloaded, songs: [song])],
            target: target,
            respectBacklogCap: true,
            bypassAutomaticCheck: true,
            userInitiated: false
        )
    }

    /// Resumes unfinished preparation work after a restart, a target-language
    /// change, or a period where heavy background AI was not allowed. Jobs
    /// that already have a valid cached translation, or whose lyrics are
    /// already in the target language, are dropped without translating.
    public func resumePersistedJobs() async {
        guard isAutomaticTranslationEnabled else { return }
        lock.withLock { isBacklogFeedPaused = false }
        await feedQueueFromBacklog()
    }

    public func scheduleLibraryTranslationBackgroundTask() {
        #if canImport(BackgroundTasks) && !os(macOS)
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let request = BGProcessingTaskRequest(identifier: Self.libraryTranslateBackgroundTaskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    public func waitUntilIdle() async {
        let alreadyIdle = lock.withLock {
            activeCount == 0 && pending.isEmpty && !isFeedingBacklog
        }
        if alreadyIdle { return }
        await withCheckedContinuation { continuation in
            let shouldResumeImmediately = lock.withLock { () -> Bool in
                if activeCount == 0 && pending.isEmpty && !isFeedingBacklog {
                    return true
                }
                idleContinuations.append(continuation)
                return false
            }
            if shouldResumeImmediately {
                continuation.resume()
            }
        }
    }

    private func notifyIdleIfNeeded() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            guard activeCount == 0, pending.isEmpty, !isFeedingBacklog, !idleContinuations.isEmpty else {
                return []
            }
            let pendingContinuations = idleContinuations
            idleContinuations.removeAll()
            return pendingContinuations
        }
        for continuation in continuations {
            continuation.resume()
        }
    }

    public func preparationState(for song: Song, target: Locale.Language) async -> TranslationPreparationState {
        let key = JobKey(recordingId: song.videoId, target: target.minimalIdentifier)
        if await cachedTranslation(for: song, target: target) != nil {
            return .translated
        }
        if let lyrics = await lyricsCache.get(videoId: song.videoId),
           let source = languageDetector.dominantLanguage(for: Self.detectionSample(from: lyrics)),
           source.minimalIdentifier == target.minimalIdentifier {
            return .sameLanguage
        }
        let (queued, running, backlogged, failed) = lock.withLock {
            (pending.contains { $0.key == key }, inFlight[key] != nil,
             backlog.contains { $0.videoId == song.videoId && $0.target == target.minimalIdentifier },
             failedJobs[key])
        }
        if running { return .translating }
        if queued || backlogged { return .queued }
        if let failed {
            switch failed.reason {
            case .assetsUnavailable: return .assetsUnavailable
            case .noLyrics: return .noLyrics
            case .translationFailed: return .failed
            }
        }
        return .notPrepared
    }

    public func preparationSnapshot() -> TranslationPreparationSnapshot {
        lock.withLock {
            // Waiting means work that has not started yet: backlog jobs still
            // marked `.queued` plus the jobs sitting in the in-memory queue.
            // Running jobs stay in the backlog for crash safety, so they are
            // counted once, through `pending`, and shown as "Translating now".
            let waiting = backlog.reduce(0) { total, job in
                total + (job.state == .queued ? 1 : 0)
            }
            return TranslationPreparationSnapshot(
                pending: waiting + pending.count,
                active: activeCount,
                completedThisSession: completedThisSession,
                failed: failedJobs.count,
                assetsUnavailable: failedJobs.values.filter { $0.reason == .assetsUnavailable }.count,
                lastRunAt: lastPreparationRun,
                isRunning: activeCount > 0 || !pending.isEmpty || isFeedingBacklog
            )
        }
    }

    /// Moves persistent backlog jobs into the bounded pending queue while
    /// there is room. Each job fetches (or reuses cached) lyrics first, drops
    /// out when the lyrics are already in the target language, and only then
    /// hands off to the pending queue — so a job whose translation is already
    /// valid never translates again.
    ///
    /// Jobs are prepared in small concurrent batches: resolving lyrics is
    /// I/O bound (a network fetch for songs whose lyrics aren't cached yet),
    /// so preparing them one at a time throttled the library far below the
    /// translation concurrency the device can sustain.
    ///
    /// A job is marked `.running` and persisted *before* it enters the
    /// in-memory queue, and is only removed once its translation is stored (or
    /// it terminates for good). An interruption therefore costs nothing: the
    /// next launch resumes exactly the jobs that were not finished.
    private func feedQueueFromBacklog(userInitiated: Bool = false) async {
        let feedGeneration = lock.withLock { () -> Int? in
            if isFeedingBacklog || isBacklogFeedPaused { return nil }
            isFeedingBacklog = true
            return backlogFeedGeneration
        }
        guard let feedGeneration else { return }
        postPreparationChange()
        defer {
            lock.withLock { isFeedingBacklog = false }
            postPreparationChange()
            notifyIdleIfNeeded()
        }

        while true {
            if Task.isCancelled || !isCurrentFeedGeneration(feedGeneration) { return }
            let room = lock.withLock { max(0, Self.pendingQueueLimit - pending.count) }
            guard room > 0 else { return }
            let width = min(room, Self.preparationPrefetchWidth)
            let batch = lock.withLock { () -> [PersistedPreparationJob] in
                var picked: [PersistedPreparationJob] = []
                picked.reserveCapacity(width)
                for index in backlog.indices where picked.count < width {
                    guard backlog[index].state == .queued else { continue }
                    backlog[index].state = .running
                    picked.append(backlog[index])
                }
                return picked
            }
            guard !batch.isEmpty else { return }
            persistBacklog()

            // Heavy background AI stays gated for ordinary library work, but a
            // song the listener just downloaded or just started playing is
            // user-initiated work and runs now.
            let mayRunBackgroundWork: Bool
            if userInitiated {
                mayRunBackgroundWork = true
            } else {
                mayRunBackgroundWork = await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI()
            }
            let urgentPriorities: Set<LyricsTranslationPriority> = [.nowPlaying, .downloaded, .recentlyAdded]

            var fetched: [String: Lyrics?] = [:]
            fetched.reserveCapacity(batch.count)
            await withTaskGroup(of: (String, Lyrics?).self) { group in
                for job in batch {
                    group.addTask { [self] in (job.videoId, await lyrics(for: job.song)) }
                }
                for await (videoId, result) in group {
                    fetched[videoId] = result
                }
            }
            if Task.isCancelled || !isCurrentFeedGeneration(feedGeneration) {
                requeueBacklogJobs(batch)
                return
            }

            var stoppedForRoom = false
            for job in batch {
                let key = JobKey(recordingId: job.videoId, target: job.target)
                guard isCurrentFeedGeneration(feedGeneration) else {
                    requeueBacklogJobs(batch)
                    return
                }
                guard backlogJobIsRunning(key) else { continue }
                let jobPriority = LyricsTranslationPriority(rawValue: job.priority) ?? .recent
                if !mayRunBackgroundWork && !urgentPriorities.contains(jobPriority) {
                    requeueBacklogJob(key)
                    continue
                }
                let priority = LyricsTranslationPriority(rawValue: job.priority) ?? .recent
                let song = job.song
                let target = Locale.Language(identifier: job.target)
                guard let lyrics = fetched[job.videoId] ?? nil else {
                    recordFailure(key: key, reason: .noLyrics)
                    removeBacklogJob(key)
                    continue
                }
                await lyricsCache.set(lyrics, for: song.videoId)
                guard isCurrentFeedGeneration(feedGeneration) else {
                    requeueBacklogJobs(batch)
                    return
                }
                guard backlogJobIsRunning(key) else { continue }
                if let existing = readEntry(recordingId: song.videoId, target: job.target),
                   existing.lyricsHash == Self.lyricsHash(for: lyrics.fullText) {
                    removeBacklogJob(key)
                    continue
                }
                if let source = languageDetector.dominantLanguage(for: Self.detectionSample(from: lyrics)),
                   source.minimalIdentifier == job.target {
                    removeBacklogJob(key)
                    continue
                }
                switch enqueue(song: song, lyrics: lyrics, target: target, priority: priority) {
                case .enqueued:
                    // Stays in the backlog as `.running` until its translation
                    // is stored; `drain` removes it then.
                    drain()
                case .duplicate:
                    // Already queued or in flight under the same key: its own
                    // completion owns the backlog entry.
                    continue
                case .full:
                    stoppedForRoom = true
                }
                if stoppedForRoom { break }
            }
            if stoppedForRoom {
                requeueBacklogJobs(batch.filter { job in
                    let key = JobKey(recordingId: job.videoId, target: job.target)
                    return lock.withLock {
                        pending.contains { $0.key == key } == false && inFlight[key] == nil
                    }
                })
                return
            }
        }
    }

    private func isCurrentFeedGeneration(_ generation: Int) -> Bool {
        lock.withLock { backlogFeedGeneration == generation }
    }

    private func backlogJobIsRunning(_ key: JobKey) -> Bool {
        lock.withLock {
            backlog.first(where: { $0.videoId == key.recordingId && $0.target == key.target })?.state == .running
        }
    }

    /// Puts jobs that were handed out but not started back in the queue.
    private func requeueBacklogJobs(_ jobs: [PersistedPreparationJob]) {
        guard !jobs.isEmpty else { return }
        let ids = Set(jobs.map { "\($0.videoId)\u{1F}\($0.target)" })
        let changed = lock.withLock { () -> Bool in
            var changed = false
            for index in backlog.indices where ids.contains("\(backlog[index].videoId)\u{1F}\(backlog[index].target)") {
                if backlog[index].state != .queued {
                    backlog[index].state = .queued
                    changed = true
                }
            }
            return changed
        }
        if changed {
            persistBacklog()
            postPreparationChange()
        }
    }

    /// Clears the running flag on one job so it is retried next time, used
    /// when a translation was cancelled or interrupted rather than finished.
    private func requeueBacklogJob(_ key: JobKey) {
        let changed = lock.withLock { () -> Bool in
            guard let index = backlog.firstIndex(where: { $0.videoId == key.recordingId && $0.target == key.target }),
                  backlog[index].state != .queued else { return false }
            backlog[index].state = .queued
            return true
        }
        if changed {
            persistBacklog()
            postPreparationChange()
        }
    }

    private func removeBacklogJob(_ key: JobKey) {
        let removed = lock.withLock { () -> Bool in
            guard let index = backlog.firstIndex(where: { $0.videoId == key.recordingId && $0.target == key.target }) else {
                return false
            }
            backlog.remove(at: index)
            return true
        }
        if removed {
            persistBacklog()
            postPreparationChange()
        }
    }

    private func recordFailure(key: JobKey, reason: PreparationFailureReason) {
        lock.withLock {
            failedJobs[key] = FailedRecord(reason: reason, date: Date())
        }
        postPreparationChange()
    }

    private var backlogFileURL: URL {
        cacheDirectory.appendingPathComponent(Self.backlogFileName)
    }

    private func loadPersistedBacklog() -> [PersistedPreparationJob] {
        guard let data = try? Data(contentsOf: backlogFileURL),
              let jobs = try? JSONDecoder().decode([PersistedPreparationJob].self, from: data) else {
            return []
        }
        return jobs
    }

    private func persistBacklog() {
        backlogPersistenceLock.withLock {
            let snapshot = lock.withLock { backlog }
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: backlogFileURL, options: .atomic)
        }
    }

    private func postPreparationChange() {
        Task { @MainActor in
            NotificationCenter.default.post(name: Self.preparationDidChangeNotification, object: self)
        }
    }

    private func handleUserDefaultsChange() {
        let currentTarget = userDefaults.string(forKey: Self.preferredTargetLanguageDefaultsKey) ?? ""
        let currentEngine = userDefaults.string(forKey: Self.translationEngineDefaultsKey) ?? ""
        var targetChanged = false
        lock.withLock {
            if currentEngine != lastKnownEngine {
                lastKnownEngine = currentEngine
                availabilityCache.removeAll()
            }
            if currentTarget != lastKnownTargetLanguage {
                lastKnownTargetLanguage = currentTarget
                targetChanged = true
            }
        }
        guard targetChanged else { return }
        Task { await self.retargetPreparation(to: currentTarget) }
    }

    /// A target-language change does not invalidate stored translations (they
    /// are keyed per target), but pending work for the old target is dropped
    /// and unfinished backlog jobs are re-targeted, so preparation resumes
    /// for the language the user actually wants. In-flight jobs finish for
    /// their original target; their results stay valid cache entries.
    private func retargetPreparation(to targetCode: String) async {
        let newTarget = targetCode.isEmpty ? effectiveTargetLanguage() : Locale.Language(identifier: targetCode)
        lock.withLock {
            pending.removeAll { $0.key.target != newTarget.minimalIdentifier }
            for index in backlog.indices {
                backlog[index].target = newTarget.minimalIdentifier
                // Work handed out for the old language is unfinished for the
                // new one, so it goes back in the queue.
                backlog[index].state = .queued
            }
            var seen = Set<String>()
            backlog.removeAll { !seen.insert($0.videoId).inserted }
            lastPreparationRun = Date()
        }
        persistBacklog()
        postPreparationChange()
        NotificationCenter.default.post(name: Self.didChangeTargetLanguageNotification, object: self)
        await feedQueueFromBacklog()
    }

    public func requestTranslation(
        for song: Song,
        target: Locale.Language? = nil,
        priority: LyricsTranslationPriority = .recent
    ) async {
        guard isAutomaticTranslationEnabled else { return }
        if priority != .nowPlaying {
            guard await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI() else { return }
        }
        let resolvedTarget = target ?? effectiveTargetLanguage()
        if await cachedTranslation(for: song, target: resolvedTarget) != nil {
            return
        }
        guard let lyrics = await lyrics(for: song) else { return }
        await requestTranslation(for: song, lyrics: lyrics, target: resolvedTarget, priority: priority)
    }

    public func cancelTranslation(for song: Song, target: Locale.Language? = nil) {
        let resolvedTarget = target ?? effectiveTargetLanguage()
        let key = JobKey(recordingId: song.videoId, target: resolvedTarget.minimalIdentifier)
        let (task, changed) = lock.withLock { () -> (Task<TranslatedLyrics?, Never>?, Bool) in
            pending.removeAll { $0.key == key }
            let task = inFlight[key]
            guard let index = backlog.firstIndex(where: { $0.videoId == key.recordingId && $0.target == key.target }),
                  backlog[index].state != .queued else { return (task, false) }
            backlog[index].state = .queued
            isBacklogFeedPaused = true
            return (task, true)
        }
        task?.cancel()
        if changed {
            persistBacklog()
            postPreparationChange()
        }
    }

    public func cancelAllTranslations() {
        lock.lock()
        pending.removeAll()
        backlogFeedGeneration += 1
        isBacklogFeedPaused = true
        let tasks = Array(inFlight.values)
        // Cancelling keeps the work: every job that was in flight goes back to
        // the persistent queue, so the next run continues with exactly the
        // songs that were not translated yet instead of starting over.
        for index in backlog.indices where backlog[index].state != .queued {
            backlog[index].state = .queued
        }
        lock.unlock()
        persistBacklog()
        for task in tasks { task.cancel() }
        postPreparationChange()
        notifyIdleIfNeeded()
    }

    public func hasPendingTranslation(for song: Song, target: Locale.Language) -> Bool {
        let key = JobKey(recordingId: song.videoId, target: target.minimalIdentifier)
        lock.lock()
        defer { lock.unlock() }
        return pending.contains { $0.key == key } || inFlight[key] != nil
    }

    public func availability(
        for source: Locale.Language?,
        target: Locale.Language,
        sample: String? = nil
    ) async -> LyricsTranslationAvailability {
        let pairKey = "\(translationEngine.rawValue)|\(source?.minimalIdentifier ?? "auto")->\(target.minimalIdentifier)"
        if let cached = lock.withLock({ availabilityCache[pairKey] }) {
            return cached
        }
        let status = await translator.availability(sample: sample ?? "", from: source, to: target)
        if status != .unavailable {
            lock.withLock {
                if availabilityCache.count >= 128 { availabilityCache.removeAll(keepingCapacity: true) }
                availabilityCache[pairKey] = status
            }
        }
        return status
    }

    /// Whether a translation of these lyrics can actually be put on screen:
    /// one is already stored, or the lyrics are in another language than the
    /// target and the current engine supports that pair on this device.
    /// Lyrics already in the target language, an unsupported pair and missing
    /// on-device assets all answer `false`.
    public func canDisplayTranslation(of lyrics: Lyrics, for song: Song, target: Locale.Language) async -> Bool {
        let source = languageDetector.dominantLanguage(for: Self.detectionSample(from: lyrics))
        if let source, source.minimalIdentifier == target.minimalIdentifier { return false }
        if await cachedTranslation(for: song, target: target) != nil { return true }
        let sample = lyrics.lineTexts
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .prefix(8)
            .joined(separator: "\n")
        guard !sample.isEmpty else { return false }
        return await availability(for: source, target: target, sample: sample) == .supported
    }

    public func cachedTranslation(for song: Song, target: Locale.Language) async -> TranslatedLyrics? {
        guard let entry = readEntry(recordingId: song.videoId, target: target.minimalIdentifier) else { return nil }
        // Validate against current lyrics when obtainable so stale
        // translations for updated lyrics aren't served. When offline or when
        // LyricsCache has evicted the source lyrics, fall back to the persisted
        // entry on disk so cached translations remain immediately available.
        if let lyrics = await lyrics(for: song) {
            guard entry.lyricsHash == Self.lyricsHash(for: lyrics.fullText) else { return nil }
        }
        return entry.translatedLyrics
    }

    /// Cheap variant used by library-wide preparation: validates only against
    /// lyrics already in the cache and returns nil (without a network fetch)
    /// when they aren't there. The preparation job itself fetches and
    /// re-validates before translating, so nothing is re-translated while its
    /// hash still matches.
    private func cachedTranslationAgainstCachedLyrics(for song: Song, target: Locale.Language) async -> TranslatedLyrics? {
        let key = JobKey(recordingId: song.videoId, target: target.minimalIdentifier)
        if let indexed = lock.withLock({ diskIndex[key] }) {
            guard Date().timeIntervalSince(indexed.cachedAt) <= CachePolicy.translation.ttl else { return nil }
            guard let lyrics = await lyricsCache.get(videoId: song.videoId) else { return nil }
            guard indexed.lyricsHash == Self.lyricsHash(for: lyrics.fullText) else { return nil }
            if let hit = lock.withLock({ memoryCache[key] }) {
                return hit.translatedLyrics
            }
            // Index confirms a fresh entry exists on disk with matching lyrics hash;
            // readEntry will load and return it only if needed.
        }
        guard let entry = readEntry(recordingId: song.videoId, target: target.minimalIdentifier) else { return nil }
        guard let lyrics = await lyricsCache.get(videoId: song.videoId) else { return nil }
        guard entry.lyricsHash == Self.lyricsHash(for: lyrics.fullText) else { return nil }
        return entry.translatedLyrics
    }

    public func isTranslated(for song: Song, target: Locale.Language) async -> Bool {
        await cachedTranslation(for: song, target: target) != nil
    }

    private static func isMetadataFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name == backlogFileName || name == indexFileName
    }

    public func cacheSizeBytes() async -> Int64 {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey], options: .skipsHiddenFiles
        )) ?? []
        return urls.filter { !Self.isMetadataFile($0) }.reduce(0) { total, url in
            total + (Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        }
    }

    public func cacheEntryCount() async -> Int {
        ((try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .filter { !Self.isMetadataFile($0) }.count
    }

    public func purgeMemory() {
        lock.withLock {
            evictions += Int64(memoryCache.count)
            memoryCache.removeAll()
            memoryOrder.removeAll()
            availabilityCache.removeAll()
        }
    }

    public func clearCache() async {
        cancelAllTranslations()
        purgeMemory()
        lock.withLock {
            backlog.removeAll()
            failedJobs.removeAll()
            diskIndex.removeAll()
            completedThisSession = 0
        }
        postPreparationChange()
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func metrics() async -> CacheCategoryMetrics {
        let diskBytes = await cacheSizeBytes()
        let diskCount = await cacheEntryCount()
        let (memCount, memBytes, h, m, ev) = lock.withLock {
            let approx = memoryCache.values.reduce(Int64(0)) { sum, item in
                sum + Int64(item.lines.count * 96)
            }
            return (memoryCache.count, approx, hits, misses, evictions)
        }
        return CacheCategoryMetrics(
            category: .translation,
            memoryEntries: memCount,
            memoryBytes: memBytes,
            diskEntries: diskCount,
            diskBytes: diskBytes,
            hits: h,
            misses: m,
            evictions: ev
        )
    }

    private struct JobKey: Hashable {
        var recordingId: String
        var target: String
    }

    private struct QueuedJob {
        var key: JobKey
        var song: Song
        var lyrics: Lyrics
        var target: Locale.Language
        var priority: LyricsTranslationPriority
        var sequence: Int
    }

    private func drain() {
        lock.lock()
        guard activeCount < maxConcurrentTranslations, let next = pending.first else {
            lock.unlock()
            return
        }
        pending.removeFirst()
        activeCount += 1
        let key = next.key
        let song = next.song
        let lyrics = next.lyrics
        let target = next.target
        let jobPriority: BackgroundWorkPriority = next.priority == .nowPlaying ? .userRequested : .aiAndTranslation
        let task = Task<TranslatedLyrics?, Never> { [weak self] in
            guard let self else { return nil }
            let result = await BackgroundWorkCoordinator.shared.run(lane: .lyrics, priority: jobPriority) {
                await self.performTranslation(song: song, lyrics: lyrics, target: target)
            }
            self.lock.withLock {
                self.activeCount -= 1
                self.inFlight[key] = nil
            }
            // The backlog entry is removed only now, when the work is really
            // done (a stored translation or a terminal failure). A cancelled or
            // interrupted job goes back to `.queued` so it is retried and the
            // remaining count stays honest.
            let finished = Task.isCancelled
                ? false
                : (self.readEntry(recordingId: key.recordingId, target: key.target) != nil
                    || self.lock.withLock { self.failedJobs[key] != nil })
            if finished {
                self.removeBacklogJob(key)
            } else {
                self.requeueBacklogJob(key)
            }
            self.postPreparationChange()
            self.drain()
            // Keep the bounded queue fed from the persistent backlog so
            // library-wide preparation progresses one slot at a time instead
            // of stalling after the first batch.
            Task { await self.feedQueueFromBacklog() }
            self.notifyIdleIfNeeded()
            return result
        }
        inFlight[key] = task
        lock.unlock()
        postPreparationChange()
    }

    private func lyrics(for song: Song) async -> Lyrics? {
        if let cached = await lyricsCache.get(videoId: song.videoId) {
            return cached
        }
        return try? await lyricsCache.fetch(
            videoId: song.videoId, title: song.title, artist: song.artist, durationMs: song.durationMs
        )
    }

    private func performTranslation(
        song: Song,
        lyrics: Lyrics,
        target: Locale.Language
    ) async -> TranslatedLyrics? {
        let fullText = lyrics.fullText
        guard !fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard !Task.isCancelled else { return nil }

        let source = languageDetector.dominantLanguage(for: Self.detectionSample(from: lyrics))
        if let source, source.minimalIdentifier == target.minimalIdentifier {
            return nil
        }

        let hash = Self.lyricsHash(for: fullText)
        if let entry = readEntry(recordingId: song.videoId, target: target.minimalIdentifier),
           entry.lyricsHash == hash {
            return entry.translatedLyrics
        }

        let sample = lyrics.lineTexts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(8).joined(separator: "\n")
        guard await availability(for: source, target: target, sample: sample) == .supported else {
            guard !Task.isCancelled else { return nil }
            // Honest terminal state for preparation: the language pair has no
            // on-device assets, so re-queueing would just burn battery. The
            // job is skipped for 24h; it is not an error in the lyrics, and
            // the interactive path still reports the real availability.
            recordFailure(key: JobKey(recordingId: song.videoId, target: target.minimalIdentifier), reason: .assetsUnavailable)
            return nil
        }

        let originals = lyrics.lineTexts
        let nonEmpty = originals.enumerated().filter { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty else { return nil }
        var uniqueLines: [String] = []
        var uniqueIndexByText: [String: Int] = [:]
        for (_, text) in nonEmpty {
            if uniqueIndexByText[text] == nil {
                uniqueIndexByText[text] = uniqueLines.count
                uniqueLines.append(text)
            }
        }
        let translatedTexts: [String]
        let provider: String
        do {
            (translatedTexts, provider) = try await translator.translateReportingProvider(lines: uniqueLines, from: source, to: target)
        } catch is CancellationError {
            return nil
        } catch {
            guard !Task.isCancelled else { return nil }
            recordFailure(key: JobKey(recordingId: song.videoId, target: target.minimalIdentifier), reason: .translationFailed)
            return nil
        }
        guard !Task.isCancelled else { return nil }
        guard translatedTexts.count == uniqueLines.count,
              translatedTexts.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            recordFailure(key: JobKey(recordingId: song.videoId, target: target.minimalIdentifier), reason: .translationFailed)
            return nil
        }
        guard !Task.isCancelled else { return nil }

        var byIndex: [Int: String] = [:]
        for (offset, text) in nonEmpty {
            if let uniqueIndex = uniqueIndexByText[text] {
                byIndex[offset] = translatedTexts[uniqueIndex]
            }
        }
        let lines: [TranslatedLyrics.TranslatedLine] = originals.enumerated().map { index, original in
            let (start, end) = Self.timing(of: lyrics, lineIndex: index)
            return TranslatedLyrics.TranslatedLine(
                original: original,
                translated: byIndex[index] ?? original,
                startTime: start,
                endTime: end
            )
        }
        let result = TranslatedLyrics(lines: lines)

        let entry = CachedLyricsTranslation(
            formatVersion: Self.cacheFormatVersion,
            recordingId: song.videoId,
            lyricsHash: hash,
            sourceLanguage: source?.minimalIdentifier ?? "",
            targetLanguage: target.minimalIdentifier,
            provider: provider,
            providerRevision: Self.providerRevision,
            lines: lines.map { CachedLyricsTranslation.CachedLine(original: $0.original, translated: $0.translated, startTime: $0.startTime, endTime: $0.endTime) },
            cachedAt: Date()
        )
        writeEntry(entry)
        pruneIfNeeded()
        lock.withLock {
            completedThisSession += 1
            failedJobs.removeValue(forKey: JobKey(recordingId: song.videoId, target: target.minimalIdentifier))
        }
        postPreparationChange()
        postUpdate(recordingId: song.videoId, source: source, target: target)
        return result
    }

    private static func timing(of lyrics: Lyrics, lineIndex: Int) -> (TimeInterval?, TimeInterval?) {
        guard case let .synced(lines, _) = lyrics, lineIndex < lines.count else { return (nil, nil) }
        let line = lines[lineIndex]
        return (TimeInterval(line.startMs) / 1000, TimeInterval(line.endMs) / 1000)
    }

    private static func detectionSample(from lyrics: Lyrics) -> String {
        String(lyrics.fullText.prefix(4000))
    }

    static func lyricsHash(for text: String) -> String {
        Lyrics.contentHash(for: text)
    }

    private func postUpdate(recordingId: String, source: Locale.Language?, target: Locale.Language) {
        Task { @MainActor in
            NotificationCenter.default.post(
                name: Self.didUpdateTranslationNotification,
                object: self,
                userInfo: [
                    Self.notificationRecordingIdKey: recordingId,
                    Self.notificationSourceLanguageKey: source?.minimalIdentifier ?? "",
                    Self.notificationTargetLanguageKey: target.minimalIdentifier,
                ]
            )
        }
    }

    private struct CachedLyricsTranslation: Codable {
        struct CachedLine: Codable {
            var original: String
            var translated: String
            var startTime: TimeInterval?
            var endTime: TimeInterval?
        }

        var formatVersion: Int
        var recordingId: String
        var lyricsHash: String
        var sourceLanguage: String
        var targetLanguage: String
        var provider: String
        var providerRevision: Int
        var lines: [CachedLine]
        var cachedAt: Date

        var translatedLyrics: TranslatedLyrics {
            TranslatedLyrics(lines: lines.map {
                TranslatedLyrics.TranslatedLine(original: $0.original, translated: $0.translated, startTime: $0.startTime, endTime: $0.endTime)
            })
        }

        init(
            formatVersion: Int, recordingId: String, lyricsHash: String,
            sourceLanguage: String, targetLanguage: String, provider: String,
            providerRevision: Int, lines: [CachedLine], cachedAt: Date
        ) {
            self.formatVersion = formatVersion
            self.recordingId = recordingId
            self.lyricsHash = lyricsHash
            self.sourceLanguage = sourceLanguage
            self.targetLanguage = targetLanguage
            self.provider = provider
            self.providerRevision = providerRevision
            self.lines = lines
            self.cachedAt = cachedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 0
            recordingId = try c.decodeIfPresent(String.self, forKey: .recordingId) ?? ""
            lyricsHash = try c.decodeIfPresent(String.self, forKey: .lyricsHash) ?? ""
            sourceLanguage = try c.decodeIfPresent(String.self, forKey: .sourceLanguage) ?? ""
            targetLanguage = try c.decodeIfPresent(String.self, forKey: .targetLanguage) ?? ""
            provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
            providerRevision = try c.decodeIfPresent(Int.self, forKey: .providerRevision) ?? 0
            lines = try c.decodeIfPresent([CachedLine].self, forKey: .lines) ?? []
            cachedAt = try c.decodeIfPresent(Date.self, forKey: .cachedAt) ?? .distantPast
        }
    }

    private func fileURL(recordingId: String, target: String) -> URL {
        let safe = recordingId
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .prefix(64)
        let keyHash = Self.lyricsHash(for: "\(recordingId)|\(target)")
        return cacheDirectory.appendingPathComponent("\(safe)__\(target)__\(keyHash.prefix(8)).json")
    }

    private func insertMemory(_ entry: CachedLyricsTranslation, for key: JobKey) {
        lock.withLock {
            memoryCache[key] = entry
            memoryOrder.removeAll { $0 == key }
            memoryOrder.append(key)
            while memoryOrder.count > Self.maxMemoryEntries {
                let evicted = memoryOrder.removeFirst()
                memoryCache.removeValue(forKey: evicted)
                evictions += 1
            }
        }
    }

    private func readEntry(recordingId: String, target: String) -> CachedLyricsTranslation? {
        let key = JobKey(recordingId: recordingId, target: target)
        if let hit = lock.withLock({ memoryCache[key] }) {
            if Self.isExpired(hit) {
                evictMemory(key)
                lock.withLock { misses += 1 }
                return nil
            }
            lock.withLock { hits += 1 }
            return hit
        }
        let indexedFile = lock.withLock { diskIndex[key]?.fileName }
        let url = indexedFile.map { cacheDirectory.appendingPathComponent($0) } ?? fileURL(recordingId: recordingId, target: target)
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(CachedLyricsTranslation.self, from: data),
              entry.formatVersion == Self.cacheFormatVersion,
              entry.recordingId == recordingId,
              entry.targetLanguage == target,
              // Cache bug fix: reads used to require provider
              // "apple-translation", so every result written by the
              // on-device-models engine ("apple-foundation-models") — and
              // either side of a ".fastest" race — was written and then
              // never read back. Accept every provider this app writes.
              Self.supportedProviders.contains(entry.provider),
              !entry.lines.isEmpty else {
            if indexedFile != nil {
                _ = lock.withLock { diskIndex.removeValue(forKey: key) }
                persistIndex()
            }
            lock.withLock { misses += 1 }
            return nil
        }
        if Self.isExpired(entry) {
            // Past the 180-day stale horizon the entry is deleted, not
            // served; past the 60-day TTL it is simply not served and the
            // next translation overwrites it.
            if Self.isBeyondStaleHorizon(entry) {
                try? FileManager.default.removeItem(at: url)
                _ = lock.withLock { diskIndex.removeValue(forKey: key) }
                persistIndex()
            }
            lock.withLock { misses += 1 }
            return nil
        }
        if indexedFile == nil {
            let indexEntry = TranslationIndexEntry(
                recordingId: entry.recordingId,
                target: entry.targetLanguage,
                lyricsHash: entry.lyricsHash,
                fileName: url.lastPathComponent,
                cachedAt: entry.cachedAt
            )
            lock.withLock { diskIndex[key] = indexEntry }
            persistIndex()
        }
        insertMemory(entry, for: key)
        lock.withLock { hits += 1 }
        return entry
    }

    /// `CachePolicy.translation`: fresh for 60 days, stale (re-translate,
    /// do not serve) after that, deleted after 180 days.
    private static func isExpired(_ entry: CachedLyricsTranslation) -> Bool {
        Date().timeIntervalSince(entry.cachedAt) > CachePolicy.translation.ttl
    }

    private static func isBeyondStaleHorizon(_ entry: CachedLyricsTranslation) -> Bool {
        Date().timeIntervalSince(entry.cachedAt) > CachePolicy.translation.staleTTL
    }

    private func evictMemory(_ key: JobKey) {
        lock.withLock {
            memoryCache.removeValue(forKey: key)
            memoryOrder.removeAll { $0 == key }
        }
    }

    private func writeEntry(_ entry: CachedLyricsTranslation) {
        let key = JobKey(recordingId: entry.recordingId, target: entry.targetLanguage)
        insertMemory(entry, for: key)
        let url = fileURL(recordingId: entry.recordingId, target: entry.targetLanguage)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: url, options: .atomic)
        let indexEntry = TranslationIndexEntry(
            recordingId: entry.recordingId,
            target: entry.targetLanguage,
            lyricsHash: entry.lyricsHash,
            fileName: url.lastPathComponent,
            cachedAt: entry.cachedAt
        )
        lock.withLock { diskIndex[key] = indexEntry }
        persistIndex()
    }

    private var indexFileURL: URL {
        cacheDirectory.appendingPathComponent(Self.indexFileName)
    }

    private func loadOrBuildPersistedIndex() -> [JobKey: TranslationIndexEntry] {
        if let data = try? Data(contentsOf: indexFileURL),
           let entries = try? JSONDecoder().decode([TranslationIndexEntry].self, from: data) {
            var map: [JobKey: TranslationIndexEntry] = [:]
            map.reserveCapacity(entries.count)
            for item in entries {
                map[JobKey(recordingId: item.recordingId, target: item.target)] = item
            }
            return map
        }
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        ) else {
            return [:]
        }
        var map: [JobKey: TranslationIndexEntry] = [:]
        let decoder = JSONDecoder()
        for url in urls where !Self.isMetadataFile(url) && url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let entry = try? decoder.decode(CachedLyricsTranslation.self, from: data),
                  entry.formatVersion == Self.cacheFormatVersion,
                  Self.supportedProviders.contains(entry.provider),
                  !entry.lines.isEmpty else {
                continue
            }
            let key = JobKey(recordingId: entry.recordingId, target: entry.targetLanguage)
            map[key] = TranslationIndexEntry(
                recordingId: entry.recordingId,
                target: entry.targetLanguage,
                lyricsHash: entry.lyricsHash,
                fileName: url.lastPathComponent,
                cachedAt: entry.cachedAt
            )
        }
        if !map.isEmpty, let data = try? JSONEncoder().encode(Array(map.values)) {
            try? data.write(to: indexFileURL, options: .atomic)
        }
        return map
    }

    private func persistIndex() {
        let entries = lock.withLock { Array(diskIndex.values) }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: indexFileURL, options: .atomic)
    }

    private func pruneIfNeeded() {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: .skipsHiddenFiles
        ) else { return }
        var totalBytes: Int64 = 0
        var dated: [(url: URL, date: Date)] = []
        var removedFileNames = Set<String>()
        // Entries are written atomically at translation time, so the file
        // modification date is a faithful proxy for `cachedAt`: drop anything
        // past the 180-day stale horizon even if nobody reads it again.
        let staleCutoff = Date().addingTimeInterval(-CachePolicy.translation.staleTTL)
        for url in urls {
            // The persisted preparation backlog and cache index are metadata,
            // not cached translations: pruning must never delete them.
            guard !Self.isMetadataFile(url) else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let date = values?.contentModificationDate ?? .distantPast
            if date < staleCutoff {
                if (try? FileManager.default.removeItem(at: url)) != nil {
                    removedFileNames.insert(url.lastPathComponent)
                }
                continue
            }
            totalBytes += Int64(values?.fileSize ?? 0)
            dated.append((url, date))
        }
        let remainingURLs = dated.map(\.url)
        if remainingURLs.count > Self.maxCacheEntries || totalBytes > Self.maxCacheBytes {
            dated.sort { $0.date < $1.date }
            var count = remainingURLs.count
            var bytes = totalBytes
            for item in dated {
                guard count > Self.maxCacheEntries || bytes > Self.maxCacheBytes else { break }
                let size = Int64((try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                if (try? FileManager.default.removeItem(at: item.url)) != nil {
                    removedFileNames.insert(item.url.lastPathComponent)
                    count -= 1
                    bytes -= size
                }
            }
        }
        if !removedFileNames.isEmpty {
            lock.withLock {
                diskIndex = diskIndex.filter { !removedFileNames.contains($0.value.fileName) }
            }
            persistIndex()
        }
    }

    private static func makeDefaultTranslator(userDefaults: UserDefaults) -> any LyricsTranslator {
        var apple: any LyricsTranslator = UnavailableLyricsTranslator()
        var model: any LyricsTranslator = UnavailableLyricsTranslator()
        #if canImport(Translation)
        if #available(iOS 26.0, macOS 26.0, *) {
            apple = AppleLyricsTranslator()
        }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            model = FoundationModelsLyricsTranslator()
        }
        #endif
        return RoutedLyricsTranslator(apple: apple, model: model, userDefaults: userDefaults)
    }

    private static func makeDefaultDetector() -> any LyricsLanguageDetector {
        #if canImport(NaturalLanguage)
        return NaturalLanguageDetector()
        #else
        return UnknownLanguageDetector()
        #endif
    }
}

public protocol LyricsTranslator: Sendable {
    /// Identifier written into the cache alongside a result, so a stored
    /// translation can be read back regardless of which engine produced it.
    var providerIdentifier: String { get }
    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String]
    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability
}

public extension LyricsTranslator {
    var providerIdentifier: String { LyricsTranslationManager.providerIdentifier }

    func translateReportingProvider(
        lines: [String], from source: Locale.Language?, to target: Locale.Language
    ) async throws -> (lines: [String], provider: String) {
        (try await translate(lines: lines, from: source, to: target), providerIdentifier)
    }
}

final class RoutedLyricsTranslator: LyricsTranslator, @unchecked Sendable {
    static let modelProviderIdentifier = LyricsTranslationManager.modelProviderIdentifier

    private let apple: any LyricsTranslator
    private let model: any LyricsTranslator
    private let userDefaults: UserDefaults
    private let dispatchLock = NSLock()
    private var dispatchCounter = 0

    init(apple: any LyricsTranslator, model: any LyricsTranslator, userDefaults: UserDefaults) {
        self.apple = apple
        self.model = model
        self.userDefaults = userDefaults
    }

    private var engine: LyricsTranslationEngine { LyricsTranslationManager.engine(in: userDefaults) }

    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String] {
        try await translateReportingProvider(lines: lines, from: source, to: target).lines
    }

    func translateReportingProvider(
        lines: [String], from source: Locale.Language?, to target: Locale.Language
    ) async throws -> (lines: [String], provider: String) {
        switch engine {
        case .appleTranslation:
            return (try await apple.translate(lines: lines, from: source, to: target), LyricsTranslationManager.providerIdentifier)
        case .onDeviceModels:
            return (try await model.translate(lines: lines, from: source, to: target), Self.modelProviderIdentifier)
        case .fastest:
            let useModelFirst = dispatchLock.withLock {
                dispatchCounter &+= 1
                return dispatchCounter % 2 == 1
            }
            if useModelFirst {
                if let result = try? await model.translate(lines: lines, from: source, to: target),
                   result.count == lines.count,
                   result.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    return (result, Self.modelProviderIdentifier)
                }
                return (try await apple.translate(lines: lines, from: source, to: target), LyricsTranslationManager.providerIdentifier)
            } else {
                if let result = try? await apple.translate(lines: lines, from: source, to: target),
                   result.count == lines.count,
                   result.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    return (result, LyricsTranslationManager.providerIdentifier)
                }
                return (try await model.translate(lines: lines, from: source, to: target), Self.modelProviderIdentifier)
            }
        }
    }

    private func race(
        lines: [String], from source: Locale.Language?, to target: Locale.Language
    ) async throws -> (lines: [String], provider: String) {
        let contenders: [(translator: any LyricsTranslator, provider: String)] = [
            (apple, LyricsTranslationManager.providerIdentifier),
            (model, Self.modelProviderIdentifier),
        ]
        return try await withThrowingTaskGroup(of: (lines: [String], provider: String)?.self) { group in
            for contender in contenders {
                group.addTask {
                    guard let translated = try? await contender.translator.translate(lines: lines, from: source, to: target),
                          translated.count == lines.count,
                          translated.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
                    return (translated, contender.provider)
                }
            }
            for try await finished in group {
                if let finished {
                    group.cancelAll()
                    return finished
                }
            }
            try Task.checkCancellation()
            throw LyricsTranslationError.unavailable
        }
    }

    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability {
        switch engine {
        case .appleTranslation:
            return await apple.availability(sample: sample, from: source, to: target)
        case .onDeviceModels:
            return await model.availability(sample: sample, from: source, to: target)
        case .fastest:
            async let appleStatus = apple.availability(sample: sample, from: source, to: target)
            async let modelStatus = model.availability(sample: sample, from: source, to: target)
            let statuses = await [appleStatus, modelStatus]
            if statuses.contains(.supported) { return .supported }
            return statuses.contains(.unsupported) ? .unsupported : .unavailable
        }
    }
}

public protocol LyricsLanguageDetector: Sendable {
    func dominantLanguage(for text: String) -> Locale.Language?
}

#if canImport(NaturalLanguage)
private final class NaturalLanguageDetector: LyricsLanguageDetector, @unchecked Sendable {
    func dominantLanguage(for text: String) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage else { return nil }
        return Locale.Language(identifier: language.rawValue)
    }
}
#endif

private final class UnknownLanguageDetector: LyricsLanguageDetector, @unchecked Sendable {
    func dominantLanguage(for text: String) -> Locale.Language? { nil }
}

private struct UnavailableLyricsTranslator: LyricsTranslator, Sendable {
    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String] {
        throw LyricsTranslationError.unavailable
    }

    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability {
        .unavailable
    }
}

public enum LyricsTranslationError: Error, Sendable {
    case unavailable
    case invalidResult
}

#if canImport(Translation)
@available(iOS 26.0, macOS 26.0, *)
private final class AppleLyricsTranslator: LyricsTranslator, @unchecked Sendable {
    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String] {
        guard let source else { throw LyricsTranslationError.unavailable }
        let session = TranslationSession(installedSource: source, target: target)
        let requests = lines.enumerated().map {
            TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
        }
        let responses = try await session.translations(from: requests)
        var byIndex: [Int: String] = [:]
        for response in responses {
            guard let id = response.clientIdentifier, let index = Int(id) else { continue }
            byIndex[index] = response.targetText
        }
        guard byIndex.count == lines.count else { throw LyricsTranslationError.invalidResult }
        return lines.indices.map { byIndex[$0] ?? "" }
    }

    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability {
        do {
            let status = try await LanguageAvailability().status(for: sample, to: target)
            return status == .unsupported ? .unsupported : .supported
        } catch {
            return .unavailable
        }
    }
}
#endif

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
private final class FoundationModelsLyricsTranslator: LyricsTranslator, @unchecked Sendable {
    var providerIdentifier: String { RoutedLyricsTranslator.modelProviderIdentifier }

    private static let batchSize = 10

    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String] {
        guard case .available = SystemLanguageModel.default.availability else { throw LyricsTranslationError.unavailable }
        let english = Locale(identifier: "en")
        let targetName = english.localizedString(forIdentifier: target.maximalIdentifier)
            ?? english.localizedString(forLanguageCode: target.minimalIdentifier)
            ?? target.minimalIdentifier
        let sourceName = source.flatMap { english.localizedString(forLanguageCode: $0.minimalIdentifier) }
        let instructions = """
        You translate song lyrics\(sourceName.map { " from \($0)" } ?? "") into \(targetName). \
        You receive numbered lines. Reply with exactly the same numbers, one line each, written as "N: translation". \
        Keep the meaning and tone of every line. Never merge, split, skip, reorder or add lines, and never add notes.
        """
        var translated: [String] = []
        translated.reserveCapacity(lines.count)
        let session = LanguageModelSession(instructions: instructions)
        for start in stride(from: 0, to: lines.count, by: Self.batchSize) {
            try Task.checkCancellation()
            let batch = Array(lines[start..<min(start + Self.batchSize, lines.count)])
            let prompt = batch.enumerated().map { "\($0.offset + 1): \($0.element)" }.joined(separator: "\n")
            let response = try await session.respond(to: prompt)
            let parsed = Self.parse(response.content, expecting: batch.count)
            guard parsed.count == batch.count else { throw LyricsTranslationError.invalidResult }
            translated.append(contentsOf: parsed)
        }
        return translated
    }

    static func parse(_ text: String, expecting count: Int) -> [String] {
        var byNumber: [Int: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let digits = line.prefix { $0.isNumber }
            guard !digits.isEmpty, let number = Int(digits), (1...count).contains(number) else { continue }
            var rest = line.dropFirst(digits.count)
            guard let separator = rest.first, separator == ":" || separator == "." || separator == ")" else { continue }
            rest = rest.dropFirst()
            let value = rest.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, byNumber[number] == nil else { continue }
            byNumber[number] = value
        }
        guard byNumber.count == count else { return [] }
        return (1...count).compactMap { byNumber[$0] }
    }

    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability {
        guard case .available = SystemLanguageModel.default.availability else { return .unavailable }
        return .supported
    }
}
#endif
