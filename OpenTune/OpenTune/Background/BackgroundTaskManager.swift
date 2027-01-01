import Foundation
import OpenTuneCore
import SwiftUI

#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

/// One switch (`BackgroundTaskPolicy.isEnabled`, Settings → General → "Allow
/// Background Tasks") and one consolidated schedule for the work Listenify wants to
/// do while the app is away.
///
/// Two kinds of work live here:
/// - The five dedicated `BGTaskScheduler` identifiers (downloads, lyrics refresh,
///   library translation, OpenShare sync, intelligence refresh) stay registered
///   where they've always been — every one of them now checks
///   `BackgroundTaskPolicy.isEnabled` before scheduling or running, so turning the
///   toggle off stops all of it.
/// - `com.opentune.maintenance.refresh`, registered here, is the consolidated
///   maintenance pass. It walks each job below through `BackgroundWorkCoordinator`
///   lanes so the resource policy (Low Power Mode, thermal, memory pressure,
///   network) still has the final say over what actually runs.
@MainActor
final class BackgroundTaskManager: ObservableObject {
    static let shared = BackgroundTaskManager()

    nonisolated static let maintenanceTaskIdentifier = "com.opentune.maintenance.refresh"
    /// How often the consolidated pass is worth running. The request asks for it on
    /// every backgrounding; `lastRun` throttles the actual work.
    nonisolated static let maintenanceInterval: TimeInterval = 4 * 3_600

    /// A scheduled piece of work, for the Settings → General → Background Tasks list.
    struct ScheduledTaskInfo: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
        let cadence: LocalizedStringKey
    }

    static let dedicatedTasks: [ScheduledTaskInfo] = [
        ScheduledTaskInfo(
            id: "com.opentune.downloads.refresh",
            title: "Download Continuation",
            detail: "Finishes queued playlist and album downloads over Wi‑Fi after you leave the app, then reschedules itself until the queue is empty.",
            cadence: "Whenever downloads are still in flight — about a minute after you background the app."
        ),
        ScheduledTaskInfo(
            id: "com.opentune.lyrics.refresh",
            title: "Lyrics Translation (Recent)",
            detail: "Translates lyrics for songs you replay — your most-played and recently played tracks, plus downloads — and caches the result so translations open instantly.",
            cadence: "Shortly after each backgrounding, while charging and online, when automatic translation is on."
        ),
        ScheduledTaskInfo(
            id: "com.opentune.lyrics.translate",
            title: "Lyrics Translation (Library)",
            detail: "Works through the rest of your library in tiers — frequent, liked, recent, downloaded, then everything else — until the queue drains.",
            cadence: "While a translation run still has pending songs; needs charging and a connection."
        ),
        ScheduledTaskInfo(
            id: "com.opentune.openshare.sync",
            title: "Listenify Transfer Sync",
            detail: "Sends and receives pending Listenify Transfer hand-offs between your devices.",
            cadence: "About every 4 hours, only while transfers are waiting."
        ),
        ScheduledTaskInfo(
            id: "com.opentune.intelligence.refresh",
            title: "Intelligence Refresh",
            detail: "Rebuilds Rediscover collections and Mood Station pools from your listening, and saves Music Memory.",
            cadence: "About every 6 hours."
        ),
        ScheduledTaskInfo(
            id: CleanMusicEngine.backgroundTaskIdentifier,
            title: "Clean Music Preparation",
            detail: "Prepares the censored copy of the rest of your library, so songs play filtered straight away. Only the filtered words are muted, and your original files are never changed.",
            cadence: "While Clean Music is on and some songs are not prepared yet; needs a connection."
        ),
        ScheduledTaskInfo(
            id: maintenanceTaskIdentifier,
            title: "Maintenance Pass",
            detail: "The consolidated run: replayed-song lyrics, recommendations for Home, Search, after-playlist and the DJ, the search index, Offline Mixes, artwork and cache cleanup.",
            cadence: "At most every 4 hours, when the system schedules it — jobs that need power, a network, or a cool device wait for those conditions."
        )
    ]

    static let maintenanceJobs: [ScheduledTaskInfo] = [
        ScheduledTaskInfo(
            id: "lyrics.replays",
            title: "Replayed Song Lyrics",
            detail: "Translates lyrics for your most-played and recently replayed songs and caches them for instant display.",
            cadence: "Each pass, when automatic translation is on and heavy background AI is allowed."
        ),
        ScheduledTaskInfo(
            id: "recommendations",
            title: "Recommendations",
            detail: "The shared recommendation refresh: saves the personalization models, warms next-song picks, playlist suggestions, Rediscover and Mood Stations — the same pools Home, Search, after-playlist and the DJ draw from.",
            cadence: "Each pass, while online and not throttled."
        ),
        ScheduledTaskInfo(
            id: "search.index",
            title: "Search Index",
            detail: "Syncs new library content into the search index and runs scheduled FTS maintenance. Incremental — your learned search picks are kept, not rebuilt away.",
            cadence: "Each pass when Search has been used; index maintenance itself is due at most once a day."
        ),
        ScheduledTaskInfo(
            id: "offline.mix",
            title: "Offline Mix & Downloads",
            detail: "Rebuilds Offline Mixes from what's actually verified on this device and re-evaluates Intelligent Downloads.",
            cadence: "Each pass."
        ),
        ScheduledTaskInfo(
            id: "artwork",
            title: "Artwork",
            detail: "Downloads artwork for the library, recently played and upcoming songs so rows and cards are already warm.",
            cadence: "Each pass, while online and unconstrained."
        ),
        ScheduledTaskInfo(
            id: "musicbrainz",
            title: "Music Metadata",
            detail: "Verifies saved upcoming releases, refreshes high-value music metadata and prefetches edition artwork when the feature is enabled.",
            cadence: "Each pass, while online and unconstrained."
        ),
        ScheduledTaskInfo(
            id: "caches",
            title: "Cache Cleanup",
            detail: "Prunes disposable caches — recommendations, intelligence, artwork — so they stay inside their budgets.",
            cadence: "Each pass."
        )
    ]

    private var started = false
    private var maintenanceRegistered = false
    private weak var library: Library?
    private weak var player: Player?
    private var lastRun: Date? {
        get { UserDefaults.standard.object(forKey: "general.backgroundTasks.lastRun") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "general.backgroundTasks.lastRun") }
    }

    private init() {}

    func start(library: Library, player: Player) {
        guard !started else { return }
        started = true
        self.library = library
        self.player = player
        registerMaintenanceTask()
    }

    /// Registers the launch handler at app launch so a quick backgrounding
    /// cannot submit a request without a handler, which traps BackgroundTasks.
    func registerBackgroundTasks() {
        registerMaintenanceTask()
    }

    // MARK: - Scheduling

    /// Called when the app heads to the background. Submits the consolidated
    /// maintenance request alongside the per-feature ones (which schedule
    /// themselves and gate on the same switch).
    func handleAppBackground() {
        scheduleMaintenance()
        CleanMusicEngine.shared.scheduleBackgroundPreparation()
    }

    private func registerMaintenanceTask() {
        guard !maintenanceRegistered else { return }
        maintenanceRegistered = true
        #if canImport(BackgroundTasks)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.maintenanceTaskIdentifier, using: nil) { @Sendable [weak self] task in
            let box = MaintenanceTaskBox(task)
            let work = Task { @MainActor [weak self] in
                guard BackgroundTaskPolicy.isEnabled, let self else {
                    box.complete(true)
                    return
                }
                await self.runMaintenance()
                box.complete(!Task.isCancelled)
                self.scheduleMaintenance()
            }
            task.expirationHandler = { @Sendable in
                work.cancel()
                box.complete(false)
            }
        }
        #endif
    }

    func scheduleMaintenance() {
        registerMaintenanceTask()
        #if canImport(BackgroundTasks)
        guard BackgroundTaskPolicy.isEnabled,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let request = BGProcessingTaskRequest(identifier: Self.maintenanceTaskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: Self.maintenanceInterval)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    // MARK: - The consolidated pass

    /// Runs every maintenance job through `BackgroundWorkCoordinator` lanes. Each
    /// job re-checks the switch and the relevant resource conditions, so a pass
    /// started while the user was still in Settings can't fire after they turn
    /// background tasks off.
    private func runMaintenance() async {
        guard let library, let player else { return }
        let now = Date()
        if let lastRun, now.timeIntervalSince(lastRun) < Self.maintenanceInterval { return }
        lastRun = now
        let coordinator = BackgroundWorkCoordinator.shared

        // Replayed-song lyrics: most-played, recent and downloaded tiers.
        if LyricsTranslationManager.shared.isAutomaticTranslationEnabled,
           await coordinator.shouldAllowHeavyBackgroundAI() {
            let tiers = GlobalCacheManager.translationTiers(library: library, player: player)
            let manager = LyricsTranslationManager.shared
            for tier in tiers where tier.priority == .frequent || tier.priority == .recent || tier.priority == .downloaded {
                for song in tier.songs.prefix(25) {
                    if Task.isCancelled { return }
                    guard BackgroundTaskPolicy.isEnabled else { return }
                    await manager.requestTranslation(for: song, target: nil, priority: tier.priority)
                }
            }
        }

        // The shared recommendation refresh — Home, Search, after-playlist, DJ.
        if FeatureFlags.isEnabled(FeatureFlags.songToNote), BackgroundTaskPolicy.isEnabled,
           !player.isPlaying, await coordinator.shouldAllowHeavyBackgroundAI() {
            let store = library.intelligenceStore
            await coordinator.run(lane: .intelligence, priority: .maintenance) {
                guard BackgroundTaskPolicy.isEnabled, !Task.isCancelled else { return }
                _ = try? await STNEngine.shared.prepare(store, force: false, maintenance: true)
            }
        }
        await coordinator.run(lane: .intelligence, priority: .maintenance) {
            guard BackgroundTaskPolicy.isEnabled else { return }
            await UserMusicRecommendationManager.shared.flush()
            await RecommendationCache.shared.pruneCache()
            await IntelligenceFeatureCache.shared.pruneCache()
        }
        guard BackgroundTaskPolicy.isEnabled, !Task.isCancelled else { return }
        if await coordinator.shouldAllowAutomaticPrefetch() {
            if let recent = library.recent.first {
                await MusicRecommendationsSystem.shared.prefetch(
                    after: recent,
                    context: .current(seed: recent, playlist: Array(library.recent.prefix(20)), excluded: [])
                )
            }
            await GlobalCacheManager.shared.playlistSuggestionStore?.prewarm()
            await RediscoverStore.shared.refreshAndWait()
            await MoodStationManager.shared.refreshPools()
            await MusicIntelligenceRuntime.shared.maintainNow()
        }

        // Search index: incremental sync + due maintenance (learned picks preserved).
        guard BackgroundTaskPolicy.isEnabled, !Task.isCancelled else { return }
        await coordinator.run(lane: .catalog, priority: .maintenance) {
            await SearchKit.shared.performBackgroundMaintenance()
        }

        // Lyric synchronization is a playback capability, so local eligible
        // recordings are refreshed opportunistically during the same resource-aware pass.
        LyricsWordTimingEngine.shared.prepareDownloadedMusic(library: library, limit: 48)

        // Offline Mixes + intelligent download evaluation.
        guard BackgroundTaskPolicy.isEnabled, !Task.isCancelled else { return }
        await coordinator.run(lane: .maintenance, priority: .maintenance) {
            await OfflineMixStore.shared.refresh(force: true)
            await IntelligentDownloadCoordinator.shared.checkNow()
        }

        // Artwork prefetch + cache cleanup.
        if await coordinator.shouldAllowAutomaticPrefetch() {
            guard BackgroundTaskPolicy.isEnabled, !Task.isCancelled else { return }
            let recentSongs = Array(library.recent.prefix(10))
            let cardURLs = Array(
                (recentSongs.compactMap(\.thumbnailUrl)
                    + library.playlists.prefix(6).flatMap { $0.covers.prefix(1) })
                    .prefix(16)
            )
            if !cardURLs.isEmpty {
                await ArtworkCache.shared.prefetch(urlStrings: cardURLs, pixelSize: Art.card)
            }
            let playlistCards = library.playlists.flatMap { Array($0.covers.prefix(4)) }
            let libraryCardURLs = Array((playlistCards + library.savedArtists.compactMap(\.thumbnailUrl)).prefix(600))
            await ArtworkCache.shared.pinLibraryArtwork(
                urlStrings: library.allLibrarySongs.compactMap(\.thumbnailUrl),
                pixelSizes: [Art.row, Art.card],
                revision: library.revision,
                cardURLStrings: libraryCardURLs
            )
        }
        // Supplementary MusicBrainz metadata: small, bounded verification and enrichment.
        // The feature flag is checked before the engine is even materialized, and the
        // centralized API scheduler still applies inside every engine request.
        let musicBrainzEnrichmentSeeds = Array(library.recent.prefix(3))
        if FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents),
           await coordinator.shouldAllowAutomaticPrefetch(),
           let musicBrainz = MusicBrainzRuntime.shared.engine {
            await coordinator.run(lane: .catalog, priority: .maintenance) {
                guard BackgroundTaskPolicy.isEnabled else { return }
                let saved = await musicBrainz.releases.savedReleases()
                for release in saved.prefix(8) {
                    guard !Task.isCancelled, BackgroundTaskPolicy.isEnabled else { return }
                    if let group = try? await musicBrainz.catalog.releaseGroup(id: release.releaseGroupID, priority: .background) {
                        var updated = release
                        updated.releaseDate = group.firstReleaseDate ?? release.releaseDate
                        updated.primaryType = group.primaryType
                        updated.secondaryTypes = group.secondaryTypes ?? []
                        updated.lastVerifiedAt = Date()
                        await musicBrainz.releases.updateSavedRelease(updated)
                        if updated.reminderEnabled, updated.releaseDate != release.releaseDate {
                            await MusicBrainzNotificationService.shared.cancelReminder(id: release.reminderNotificationID)
                            if let identifier = await MusicBrainzNotificationService.shared.scheduleReminder(for: updated) {
                                updated.reminderNotificationID = identifier
                                await musicBrainz.releases.updateSavedRelease(updated)
                            }
                        }
                        if updated.playableSongID == nil, musicBrainz.releases.releasePeriodEnded(updated.releaseDate) {
                            let query = "\(updated.title) \(updated.artistName)"
                            if let candidates = try? await MusicCatalogSearch.shared.songs(query),
                               let playable = candidates.first(where: { song in
                                   MusicBrainzNormalization.tokenOverlap(song.albumName ?? updated.title, updated.title) > 0.55
                                       && MusicBrainzNormalization.tokenOverlap(song.artist, updated.artistName) > 0.45
                               }) {
                                updated.playableSongID = playable.videoId
                                await musicBrainz.releases.updateSavedRelease(updated)
                            }
                        }
                        if let editions = try? await musicBrainz.catalog.editions(releaseGroupID: group.id, priority: .background),
                           let first = editions.first,
                           let artwork = await musicBrainz.artwork.preferredFrontURL(releaseID: first.id, priority: .background) {
                            await ArtworkCache.shared.prefetch(urlStrings: [artwork.absoluteString], pixelSize: Art.card)
                        }
                    }
                }
                for song in musicBrainzEnrichmentSeeds {
                    guard !Task.isCancelled, BackgroundTaskPolicy.isEnabled else { return }
                    _ = await musicBrainz.enrichment.enrich(song: song, priority: .background)
                }
                await musicBrainz.cache.pruneCache()
            }
        }

        guard BackgroundTaskPolicy.isEnabled, !Task.isCancelled else { return }
        await ArtworkCache.shared.pruneDiskIfNeeded()
    }
}

#if canImport(BackgroundTasks)
private final class MaintenanceTaskBox: @unchecked Sendable {
    private let task: BGTask
    private let lock = NSLock()
    private var finished = false
    init(_ task: BGTask) { self.task = task }
    func complete(_ success: Bool) {
        lock.lock()
        let alreadyFinished = finished
        finished = true
        lock.unlock()
        guard !alreadyFinished else { return }
        task.setTaskCompleted(success: success)
    }
}
#endif
