import AVFoundation
import AudioToolbox
import AdKit
import AudioExperienceKit
import Combine
import MediaPlayer
import OpenTuneCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class PlaybackProgress: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0

    var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }
}

struct ProgressReader<Content: View>: View {
    @EnvironmentObject private var progress: PlaybackProgress
    @ViewBuilder let content: (PlaybackProgress) -> Content

    var body: some View { content(progress) }
}

@MainActor
final class NowPlayingStatus: ObservableObject {
    @Published fileprivate(set) var currentId: String?
    @Published fileprivate(set) var isPlaying = false
    @Published fileprivate(set) var hasActivePlaybackSession = false
}

private struct PlayerHandleKey: EnvironmentKey {
    static let defaultValue: Player? = nil
}

extension EnvironmentValues {
    var playerHandle: Player? {
        get { self[PlayerHandleKey.self] }
        set { self[PlayerHandleKey.self] = newValue }
    }
}

@MainActor
@propertyWrapper
struct PlayerHandle: DynamicProperty {
    @Environment(\.playerHandle) private var player

    var wrappedValue: Player {
        guard let player = player ?? AppPlaybackBridge.shared.player else {
            preconditionFailure("No Player in the environment: set .environment(\\.playerHandle, player) at the root.")
        }
        return player
    }
}

struct SingLegacyFallbackPrompt: Identifiable, Equatable {
    let id = UUID()
    let videoId: String
    let reason: String
}

struct AudioDiagnostics: Sendable {
    var codec: String?
    var bitrateKbps: Int?
    var isHLS: Bool
    var isOffline: Bool
    var outputRoute: String
    var isEqualizerActive: Bool
    var isCrossfadeActive: Bool
    var loudnessDb: Double?
    var replayGainDb: Double?
    var replayGainPeak: Double?
    var replayGainSource: String?
    var isGaplessQueued: Bool
    var normalizationGainDb: Double?
    var normalizationBasis: String?
    var effectsPipeline: EffectsPipeline

    init(
        codec: String? = nil,
        bitrateKbps: Int? = nil,
        isHLS: Bool = false,
        isOffline: Bool = false,
        outputRoute: String = "Speaker",
        isEqualizerActive: Bool = false,
        isCrossfadeActive: Bool = false,
        loudnessDb: Double? = nil,
        replayGainDb: Double? = nil,
        replayGainPeak: Double? = nil,
        replayGainSource: String? = nil,
        isGaplessQueued: Bool = false,
        normalizationGainDb: Double? = nil,
        normalizationBasis: String? = nil,
        effectsPipeline: EffectsPipeline = .none
    ) {
        self.codec = codec
        self.bitrateKbps = bitrateKbps
        self.isHLS = isHLS
        self.isOffline = isOffline
        self.outputRoute = outputRoute
        self.isEqualizerActive = isEqualizerActive
        self.isCrossfadeActive = isCrossfadeActive
        self.loudnessDb = loudnessDb
        self.replayGainDb = replayGainDb
        self.replayGainPeak = replayGainPeak
        self.replayGainSource = replayGainSource
        self.isGaplessQueued = isGaplessQueued
        self.normalizationGainDb = normalizationGainDb
        self.normalizationBasis = normalizationBasis
        self.effectsPipeline = effectsPipeline
    }
}

enum EffectsPipeline: String, Sendable {
    case none, engine, streamTap, streamPending, streamUnprocessed, hls

    var processes: Bool { self == .engine || self == .streamTap }
    var supportsReverb: Bool { self == .engine }

    var summary: String {
        switch self {
        case .none: return String(localized: "Nothing is playing")
        case .engine: return String(localized: "Effects apply to this track")
        case .streamTap: return String(localized: "Effects apply to this stream. Reverb needs a downloaded copy.")
        case .streamPending: return String(localized: "Effects attach to this stream when you turn one on.")
        case .streamUnprocessed: return String(localized: "This stream's audio track couldn't be tapped — effects apply to downloaded and progressive streams.")
        case .hls: return String(localized: "This stream can't be processed — effects apply to downloaded and progressive streams.")
        }
    }
}

enum PlaybackSource: Equatable, Hashable {
    case route(title: String, icon: String, route: Route)
    case library(title: String, icon: String, destination: LibraryDestination)
    case dj
    case label(title: String, icon: String)

    static func named(_ title: String, icon: String = "music.note.list") -> PlaybackSource {
        .label(title: title, icon: icon)
    }

    var title: String {
        switch self {
        case .route(let title, _, _), .library(let title, _, _), .label(let title, _): return title
        case .dj: return "DJ"
        }
    }

    var icon: String {
        switch self {
        case .route(_, let icon, _), .library(_, let icon, _), .label(_, let icon): return icon
        case .dj: return "sparkles"
        }
    }

    /// A title only when playback genuinely came from a playlist. Library
    /// sections such as Songs, Liked Songs and Downloads are not playlists;
    /// treating their labels as playlist names made content-based lyric styles
    /// change depending on where the same song was started.
    var playlistTitle: String? {
        switch self {
        case let .route(title, _, route):
            if case .playlist = route { return title }
            return nil
        case let .library(title, _, destination):
            if case .localCollection = destination { return title }
            return nil
        case .label, .dj:
            return nil
        }
    }
}

@MainActor
final class Player: ObservableObject {
    @Published private(set) var queueState = QueueState() {
        didSet {
            let songs = queueState.songs
            if queue != songs { queue = songs }
            if index != queueState.index { index = queueState.index }
            if shuffled != queueState.isShuffled { shuffled = queueState.isShuffled }
            CleanMusicEngine.shared.scheduleQueuePreprocessing(current: current, upcoming: Array(upNext), library: library)
        }
    }
    @Published private(set) var queue: [Song] = []
    @Published private(set) var index: Int = 0
    @Published private(set) var shuffled = false
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var playbackSource: PlaybackSource?
    private(set) var position: Double = 0 {
        didSet { if progress.position != position { progress.position = position } }
    }
    private var pausedPlaybackPosition: Double?
    @Published private(set) var duration: Double = 0 {
        didSet { if progress.duration != duration { progress.duration = duration } }
    }

    private enum DurationSource: Int, Comparable {
        case none = 0
        case catalog = 1
        case streamMetadata = 2
        case media = 3

        static func < (lhs: DurationSource, rhs: DurationSource) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private var durationSource: DurationSource = .none

    private func setDuration(_ seconds: Double, source: DurationSource) {
        guard seconds.isFinite, seconds > 0 else { return }
        guard source >= durationSource else { return }
        durationSource = source
        duration = seconds
    }
    let progress = PlaybackProgress()
    let status = NowPlayingStatus()
    private var statusCancellables: Set<AnyCancellable> = []
    @Published private(set) var error: String?
    @Published var offlineBlockedSong: Song?
    @Published var cleanMusicPrompt: CleanMusicUserPrompt?
    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var lyricsLoading = false
    @Published private(set) var diagnostics = AudioDiagnostics()
    @Published private(set) var queueHistory: [Song] = []
    @Published private(set) var canUndoQueue = false
    @Published private(set) var isPreparingAfterQueue = false

    @Published var repeatMode: RepeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: "player.repeat") ?? "") ?? .off {
        didSet {
            UserDefaults.standard.set(repeatMode.rawValue, forKey: "player.repeat")
            cancelCrossfadeIfTargetChanged()
            refreshGapless()
        }
    }
    @Published var shuffleMode: ShuffleMode = ShuffleMode(rawValue: UserDefaults.standard.string(forKey: "player.shuffleMode") ?? "") ?? .standard {
        didSet {
            guard shuffleMode != oldValue else { return }
            UserDefaults.standard.set(shuffleMode.rawValue, forKey: "player.shuffleMode")
            if oldValue == .intelligent, shuffleMode != .intelligent {
                deactivateSmartShufflePlaybackOrigin()
            }
            reshuffleUpcoming()
        }
    }

    /// App-level output volume (0...1), adjustable from the paired Apple Watch
    /// in Companion mode. Applied on top of normalization and fades.
    @Published private(set) var outputVolume: Float = 1

    @Published var speed: Float = Player.savedSpeed {
        didSet {
            UserDefaults.standard.set(speed, forKey: "player.speed")
            applyRate()
        }
    }
    @Published var keepPitch: Bool = UserDefaults.standard.object(forKey: "player.keepPitch") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepPitch, forKey: "player.keepPitch")
            player.currentItem?.audioTimePitchAlgorithm = pitchAlgorithm
            audioEnginePlayer.setRate(speed, keepPitch: keepPitch)
        }
    }
    @Published private(set) var sleepAt: Date?
    @Published private(set) var sleepAtSongEnd = false
    @Published var autoplay: Bool = UserDefaults.standard.object(forKey: "player.autoplay") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoplay, forKey: "player.autoplay")
            if autoplay {
                prepareAfterQueue()
            } else {
                clearPendingRadioAdvance()
            }
        }
    }
    @Published var afterPlaylistMode: AfterPlaylistMode = AfterPlaylistMode.current {
        didSet {
            AfterPlaylistMode.current = afterPlaylistMode
            cancelCrossfadeIfTargetChanged()
            refreshGapless()
        }
    }
    @Published var sleepFadeSeconds: Int = SleepFade.normalized(UserDefaults.standard.object(forKey: "player.sleepFadeSeconds") as? Int) {
        didSet {
            let normalized = SleepFade.normalized(sleepFadeSeconds)
            if normalized != sleepFadeSeconds { sleepFadeSeconds = normalized; return }
            UserDefaults.standard.set(sleepFadeSeconds, forKey: "player.sleepFadeSeconds")
        }
    }

    var singEligibility: SingEligibility {
        guard let song = current else { return .noSong }
        let offline = library.offline(song.videoId)
        if cleanPlaybackURL(for: song, offlineURL: offline?.url) != nil { return .unavailableWithCleanMusic }
        if let offline, FileManager.default.fileExists(atPath: offline.url.path) {
            return .eligible
        }
        // A local track with no readable file cannot be fetched from anywhere else.
        if song.isLocalTrack, offline == nil { return .localFileUnavailable }
        // Everything else (including streamed and downloaded-but-missing songs) uses a temporary
        // audio copy only while Sing runs. It never becomes a download.
        return .streamOnly
    }

    private func singCacheValidationURL(for song: Song) -> URL {
        if let offline = library.offline(song.videoId) { return offline.url }
        return FileManager.default.temporaryDirectory.appendingPathComponent("listenify-sing-stream-\(song.videoId)")
    }

    static let singEnabledKey = "sing.userEnabled"
    static var singUserEnabled: Bool { UserDefaults.standard.bool(forKey: singEnabledKey) }
    static let singListenifyKey = "sing.useListenifyEngine"
    static var singListenifyEnabled: Bool { SingBackendAuthorization.shared.isListenifyEnabled }

    private func configureSingListenifyEngine() {
        // Restore backend authorization before any Sing manager can run.
        SingBackendAuthorization.shared.restoreFromDefaults()
        let engine = AESingEngine.shared
        let bridge = AESingLegacyBridge(
            activate: { [weak self] videoId in
                guard let self, self.current?.videoId == videoId else { return false }
                self.separateVocalsForCurrentSong(forceLegacy: true)
                return true
            },
            deactivate: { [weak self] in
                self?.deactivateLegacySingOnly()
            },
            hasCachedStems: { _ in
                // The cache actor is queried asynchronously by the legacy path. Being conservative
                // here means fallback never starts legacy work without explicit confirmation.
                false
            }
        )
        // The native Listenify Engine needs no model directory or model files.
        engine.configure(modelsDirectory: nil, legacyBridge: bridge)
        engine.setLegacyAccessPolicy { SingBackendAuthorization.shared.allowsLegacyModelAccess("AESingLegacyAdapter") }
        engine.setBackend(singBackendKind)
        engine.setQuality(.automatic)
        engine.setVocalIntensity(singVocalLevel)
        engine.backendCoordinator.onFallbackRequiresConfirmation = { [weak self] reason, videoId in
            Task { @MainActor in
                self?.singFallbackConfirmation = SingLegacyFallbackPrompt(videoId: videoId, reason: reason)
            }
        }
        engine.backendCoordinator.onFallbackCompleted = { [weak self] reason in
            Task { @MainActor in
                guard let self else { return }
                if self.singFallbackConfirmation == nil {
                    self.error = "Listenify Engine stopped: \(reason). The existing Sing engine is handling this song."
                }
            }
        }
        AppPerformanceSystem.shared.rendering.$policy
            .receive(on: RunLoop.main)
            .sink { policy in
                let pressure: AESingThermalPressure
                switch policy.thermal {
                case .nominal: pressure = .nominal
                case .fair: pressure = .fair
                case .serious: pressure = .serious
                case .critical: pressure = .critical
                }
                let lowPower = policy.isLowPowerMode
                Task { @MainActor in
                    AESingEngine.shared.updateThermalPressure(pressure)
                    AESingEngine.shared.updateLowPowerMode(lowPower)
                }
            }
            .store(in: &statusCancellables)
    }

    func setSingBackend(_ backend: AESingBackendKind) {
        guard backend != singBackendKind || backend != AESingEngine.shared.backendCoordinator.selectedBackend else { return }
        realtimeSingRecoveryTask?.cancel()
        realtimeSingRecoveryTask = nil
        realtimeSingRecoveryAttempt = 0
        let wasActive = singStemsActive || audioEnginePlayer.isRealtimeSingActive
        let resume = audioEnginePlayer.currentTime
        setPersistedSingBackend(backend)
        singFallbackConfirmation = nil
        if backend == .listenify {
            SingPreparationCoordinator.shared.cancel()
            if !wasActive, isSingSeparating {
                // Cancel a legacy preparation task before it can write a persistent cache.
                singTask?.cancel()
                singTask = nil
                singState = .notSeparated
                if Self.singUserEnabled { activateRealtimeSingForCurrentSong(startAt: resume) }
                return
            }
        }
        guard wasActive else { return }
        singTask?.cancel()
        singTask = nil
        SingPreparationCoordinator.shared.cancel()
        audioEnginePlayer.deactivateSingStems()
        singStemsActive = false
        if backend == .listenify {
            singState = .separating(progress: 0)
            activateRealtimeSingForCurrentSong(startAt: resume)
        } else {
            activateSingStemsForCurrentSong()
        }
    }

    private var isSingSeparating: Bool {
        if case .separating = singState { return true }
        return false
    }

    private func setPersistedSingBackend(_ backend: AESingBackendKind) {
        singBackendKind = backend
        let authBackend: SingBackend = backend == .listenify ? .listenify : .legacy
        SingBackendAuthorization.shared.setBackend(authBackend)
        AESingEngine.shared.setBackend(backend)
        SingPreparationCoordinator.shared.cancel()
        if backend == .listenify {
            SingModelManager.shared.cancelAllDownloads()
            Task { [weak self] in
                guard let self, self.singBackendKind == .listenify else { return }
                let report = await SingEngineIsolationController.shared.activateListenifyAndPurge()
                if !report.isClean {
                    self.error = "Some legacy Sing model files could not be removed."
                }
            }
        } else {
            SingEngineIsolationController.shared.deactivateListenify()
        }
    }

    func confirmSingLegacyFallback() {
        guard let prompt = singFallbackConfirmation else { return }
        singFallbackConfirmation = nil
        setPersistedSingBackend(.legacy)
        singState = .separating(progress: 0)
        Task { [weak self] in
            guard let self else { return }
            let started = await AESingEngine.shared.backendCoordinator.handleUnrecoverableFailure(
                reason: prompt.reason, videoId: prompt.videoId, userConfirmed: true
            )
            if !started, self.singFallbackConfirmation == nil {
                self.singState = .notSeparated
            }
        }
    }

    func cancelSingLegacyFallback() {
        singFallbackConfirmation = nil
        singState = .notSeparated
    }

    private func deactivateLegacySingOnly() {
        singTask?.cancel()
        singTask = nil
        audioEnginePlayer.deactivateSingStems()
        singStemsActive = false
        singState = .notSeparated
    }

    func separateVocalsForCurrentSong(forceLegacy: Bool = false) {
        guard let song = current else { return }
        UserDefaults.standard.set(true, forKey: Self.singEnabledKey)
        guard singEligibility == .eligible else {
            singState = .failed(.noLocalFile)
            return
        }
        if !forceLegacy, singBackendKind == .listenify {
            activateRealtimeSingForCurrentSong(startAt: nil)
            return
        }
        singTask?.cancel()
        singBypassed = false
        singState = .separating(progress: 0)
        let videoId = song.videoId
        let box = WeakPlayerBox(self)
        singTask = Task { [weak self] in
            guard let self else { return }
            var model = SingModelManager.shared.preferredReadyModel()
            if model == nil, !Self.singListenifyEnabled,
               let downloadable = SingModelManager.shared.preferredDownloadableModel() {
                // The first explicit use of Sing fetches the small verified Core ML
                // model on demand rather than making every listener pay the storage cost.
                try? await SingModelManager.shared.download(downloadable)
                model = SingModelManager.shared.preferredReadyModel()
            }
            guard let model else {
                self.singState = .failed(.modelNotReady)
                return
            }
            var ephemeralURL: URL?
            var sourceURL = self.library.offline(videoId)?.url
            if sourceURL == nil {
                sourceURL = await SingPreparationCoordinator.ephemeralSourceURL(for: song)
                ephemeralURL = sourceURL
            }
            defer {
                if let ephemeralURL { try? FileManager.default.removeItem(at: ephemeralURL) }
            }
            guard let sourceURL else {
                self.singState = .failed(.noLocalFile)
                return
            }
            let progress: @Sendable (Double) -> Void = { p in
                Task { @MainActor in box.player?.reportSingProgress(p, for: videoId) }
            }
            do {
                let stems = try await VocalSeparationEngine.shared.separate(
                    sourceURL: sourceURL,
                    videoId: videoId,
                    model: model,
                    sourceIsEphemeral: ephemeralURL != nil,
                    progress: progress
                )
                guard !Task.isCancelled, self.current?.videoId == videoId else { return }
                self.activateSingStems(stems, for: song)
            } catch is CancellationError {
                self.singState = .notSeparated
            } catch let error as SingError {
                self.singState = .failed(error)
            } catch {
                self.singState = .failed(.downloadFailed(error.localizedDescription))
            }
        }
    }

    func activateSingStemsForCurrentSong() {
        guard let song = current else { return }
        UserDefaults.standard.set(true, forKey: Self.singEnabledKey)
        guard singEligibility == .eligible || singEligibility == .streamOnly else {
            singState = .failed(.noLocalFile)
            return
        }
        singBypassed = false
        if singBackendKind == .listenify {
            activateRealtimeSingForCurrentSong(startAt: nil)
            return
        }
        guard singEligibility == .eligible else {
            singState = .failed(.noLocalFile)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            guard let modelID = SingModelManager.shared.preferredReadyModel()?.id else {
                self.singState = .failed(.modelNotReady)
                return
            }
            guard let stems = await SingStemCache.shared.stems(
                for: song.videoId, sourceURL: singCacheValidationURL(for: song), modelID: modelID
            ) else {
                self.separateVocalsForCurrentSong()
                return
            }
            guard self.current?.videoId == song.videoId else { return }
            self.activateSingStems(stems, for: song)
        }
    }

    private func activateSingStems(_ stems: SingSeparatedStems, for song: Song) {
        guard isUsingAudioEngine, !singBypassed, current?.videoId == song.videoId else { return }
        if audioEnginePlayer.activateSingStems(vocalsURL: stems.vocalsURL, instrumentalURL: stems.instrumentalURL) {
            singStemsActive = true
            singState = .ready
            transitionBuildTask?.cancel()
            transitionBuildTask = nil
            transitionBuildEntryId = nil
            gaplessEntryId = nil
            engineCrossfadeActive = false
            activeTransitionPlan = nil
            updateDiagnostics()
        } else {
            singState = .failed(.undecodableFile("The separated stems could not be loaded."))
        }
    }

    private func activateCachedSingStems(for song: Song) async {
        guard singBackendKind == .legacy, !Self.singListenifyEnabled else { return }
        guard isUsingAudioEngine, !singBypassed, current?.videoId == song.videoId,
              let modelID = SingModelManager.shared.preferredReadyModel()?.id,
              let stems = await SingStemCache.shared.stems(for: song.videoId, sourceURL: singCacheValidationURL(for: song), modelID: modelID),
              current?.videoId == song.videoId else { return }
        if Self.singUserEnabled {
            activateSingStems(stems, for: song)
        } else if singState == .notSeparated {
            singState = .ready
        }
    }

    private func prepareSingInBackground(for song: Song?) {
        guard !singBypassed, Self.singUserEnabled else {
            SingPreparationCoordinator.shared.cancel()
            return
        }
        guard singBackendKind == .legacy else {
            // Listenify Engine never prepares or stores separated audio in the background.
            SingPreparationCoordinator.shared.cancel()
            if Self.singUserEnabled, !singBypassed, let song, current?.videoId == song.videoId,
               !singStemsActive, !isSingSeparating, singFallbackConfirmation == nil {
                activateSingStemsForCurrentSong()
            }
            return
        }
        SingPreparationCoordinator.shared.schedule(
            current: song,
            upcoming: Array(upNext.prefix(12)),
            library: library
        )
    }

    func resetPlaybackDefaults() {
        repeatMode = .off
        shuffleMode = .standard
        speed = 1
        keepPitch = true
        autoplay = true
        afterPlaylistMode = .recommended
        sleepFadeSeconds = SleepFade.defaultSeconds
        audioEffects = .neutral
        effectsBypassed = false
        loudness = LoudnessSettings()
        wifiOnlyQuality = "high"
        cellularQuality = "medium"
        losslessAudio = false
        dolbyAtmosEnabled = false
        spatialAudioEnabled = false
        audioLevel = .low
        singVocalLevel = 0
        if Self.singUserEnabled || singStemsActive {
            disableSingForCurrentSong()
        }
        clearRepeatSection()
        AudioExperienceService.shared.resetToDefaults()
        AudioProfileStore.shared.removeAllAssignments()
        audioEffects = .neutral
        effectsBypassed = false
        refreshEffectsPipeline()
        syncEffects()
        applyNormalization()
    }

    func refreshSingPreparation() {
        prepareSingInBackground(for: current)
    }

    func setSingVocalLevel(_ level: Double) {
        let clamped = max(0, min(1, level))
        guard abs(clamped - singVocalLevel) > 0.002
            || (clamped == 0 && singVocalLevel > 0)
            || (clamped == 1 && singVocalLevel < 1) else { return }
        singVocalLevel = clamped
    }

    func disableSingForCurrentSong() {
        UserDefaults.standard.set(false, forKey: Self.singEnabledKey)
        singBypassed = true
        singTask?.cancel()
        singTask = nil
        realtimeSingRecoveryTask?.cancel()
        realtimeSingRecoveryTask = nil
        realtimeSingRecoveryAttempt = 0
        singFallbackConfirmation = nil
        singStemsActive = false
        SingPreparationCoordinator.shared.cancel()
        audioEnginePlayer.setRealtimeSingFailureHandler(nil)
        AESingEngine.shared.disable()
        if let ephemeral = singEphemeralURL {
            try? FileManager.default.removeItem(at: ephemeral)
            singEphemeralURL = nil
        }
        audioEnginePlayer.deactivateSingStems()
        VocalSeparationEngine.shared.unloadModels()
    }

    private func activateRealtimeSingForCurrentSong(startAt: Double?) {
        guard let song = current else { return }
        guard singEligibility == .eligible || singEligibility == .streamOnly else {
            singState = .failed(.noLocalFile)
            return
        }
        let shouldPlay = isPlaying || audioEnginePlayer.isPlaying
        let resume = startAt ?? (audioEnginePlayer.isRealtimeSingActive ? audioEnginePlayer.currentTime : position)
        singTask?.cancel()
        singBypassed = false
        singState = .separating(progress: 0)
        let videoId = song.videoId
        let box = WeakPlayerBox(self)
        singTask = Task { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(true, forKey: Self.singEnabledKey)
            guard !Task.isCancelled, self.current?.videoId == videoId else { return }
            // The Listenify Engine is fully native: it never downloads or loads a model.
            var ephemeral: URL?
            var sourceURL: URL?
            if let offline = self.library.offline(videoId)?.url,
               FileManager.default.fileExists(atPath: offline.path) {
                sourceURL = offline
            }
            if sourceURL == nil {
                sourceURL = await SingPreparationCoordinator.ephemeralSourceURL(for: song)
                ephemeral = sourceURL
            }
            guard let sourceURL else {
                self.singState = .failed(.noLocalFile)
                return
            }
            guard !Task.isCancelled, self.current?.videoId == videoId else {
                if let ephemeral { try? FileManager.default.removeItem(at: ephemeral) }
                return
            }
            if let old = self.singEphemeralURL, old != ephemeral {
                try? FileManager.default.removeItem(at: old)
            }
            self.singEphemeralURL = ephemeral
            let ok = await self.audioEnginePlayer.activateRealtimeSing(
                audioURL: sourceURL, videoId: videoId, startSeconds: resume, playWhenReady: shouldPlay,
                useCurrentPosition: true
            )
            guard !Task.isCancelled, box.player === self, self.current?.videoId == videoId else {
                if let ephemeral, self.singEphemeralURL == ephemeral {
                    try? FileManager.default.removeItem(at: ephemeral)
                    self.singEphemeralURL = nil
                }
                return
            }
            if ok {
                self.realtimeSingRecoveryAttempt = 0
                self.realtimeSingRecoveryTask?.cancel()
                self.realtimeSingRecoveryTask = nil
                self.audioEnginePlayer.setRealtimeSingFailureHandler { [weak self] error in
                    Task { @MainActor in self?.handleRealtimeSingFailure(error) }
                }
                self.singStemsActive = true
                self.singState = .ready
                self.singBypassed = false
                self.transitionBuildTask?.cancel()
                self.transitionBuildTask = nil
                self.transitionBuildEntryId = nil
                self.gaplessEntryId = nil
                self.engineCrossfadeActive = false
                self.activeTransitionPlan = nil
                self.updateDiagnostics()
            } else {
                self.handleRealtimeSingFailure(AESingEngineError.engineUnavailable)
            }
        }
    }

    /// Keeps the Listenify Engine selected and Sing enabled after any real-time failure.
    /// Playback falls back to the original audio briefly, then retries the engine with backoff.
    private func handleRealtimeSingFailure(_ error: Error) {
        guard singBackendKind == .listenify, let song = current else { return }
        let videoId = song.videoId
        singStemsActive = false
        singState = .notSeparated
        singFallbackConfirmation = nil
        AESingEngine.shared.reportHostState(.recovering)
        audioEnginePlayer.setRealtimeSingFailureHandler(nil)
        audioEnginePlayer.deactivateSingStems()
        scheduleRealtimeSingRecovery(for: videoId)
    }

    private func scheduleRealtimeSingRecovery(for videoId: String) {
        guard singBackendKind == .listenify, Self.singUserEnabled, !singBypassed,
              let song = current, song.videoId == videoId else { return }
        realtimeSingRecoveryAttempt += 1
        let exponent = Double(min(realtimeSingRecoveryAttempt - 1, 4))
        let delay = min(8.0, 0.8 * pow(2.0, exponent))
        realtimeSingRecoveryTask?.cancel()
        realtimeSingRecoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.current?.videoId == videoId,
                  self.singBackendKind == .listenify, Self.singUserEnabled, !self.singBypassed else { return }
            self.activateRealtimeSingForCurrentSong(startAt: nil)
        }
    }

    private func reportSingProgress(_ progress: Double, for videoId: String) {
        guard current?.videoId == videoId else { return }
        singState = .separating(progress: progress)
    }

    var singEngineDisplayName: String {
        singBackendKind == .listenify ? "Listenify Engine" : "Existing Sing Engine"
    }

    var singDiagnosticsSummary: String {
        guard singBackendKind == .listenify else {
            return "Cached stems · background preparation"
        }
        let snapshot = AESingEngine.shared.diagnosticsSnapshot()
        let rtf = snapshot.realTimeFactor.map { String(format: "%.2f×", $0) } ?? "Not measured"
        let inference = snapshot.averageInferenceMs.map { String(format: "%.0f ms", $0) } ?? "Not measured"
        let underruns = snapshot.underruns
        return "RTF \(rtf) · Inference \(inference) · Underruns \(underruns) · Stored audio 0 B"
    }

    private func cleanupEphemeralSingSource() {
        if let ephemeral = singEphemeralURL {
            try? FileManager.default.removeItem(at: ephemeral)
            singEphemeralURL = nil
        }
    }

    @Published var audioEffects: AudioEffectsProfile = Player.savedAudioEffects {
        didSet {
            let clamped = audioEffects.clamped()
            if clamped != audioEffects { audioEffects = clamped; return }
            guard audioEffects != oldValue else { return }
            if let data = try? JSONEncoder().encode(audioEffects) { UserDefaults.standard.set(data, forKey: "player.audioEffects") }
            syncEffects()
        }
    }
    @Published var effectsBypassed: Bool = UserDefaults.standard.bool(forKey: "player.effectsBypassed") {
        didSet {
            guard effectsBypassed != oldValue else { return }
            UserDefaults.standard.set(effectsBypassed, forKey: "player.effectsBypassed")
            syncEffects()
        }
    }
    @Published private(set) var effectsPipeline: EffectsPipeline = .none
    @Published private(set) var loudnessGain: LoudnessGain = .none

    var eqEnabled: Bool {
        get { audioEffects.equalizerEnabled }
        set { audioEffects.equalizerEnabled = newValue }
    }
    var eqPreampDb: Float {
        get { audioEffects.preampDb }
        set { audioEffects.preampDb = newValue }
    }
    var eqBands: [Float] {
        get { audioEffects.bands }
        set { audioEffects.bands = newValue }
    }
    var selectedPresetId: String {
        get { audioEffects.equalizerPresetId }
        set { audioEffects.equalizerPresetId = newValue }
    }
    var stereoBalance: Float {
        get { audioEffects.balance }
        set { audioEffects.balance = newValue }
    }
    var monoAudio: Bool {
        get { audioEffects.monoAudio }
        set { audioEffects.monoAudio = newValue }
    }

    @Published var transitionProfile: TransitionProfile = Player.savedTransitionProfile {
        didSet {
            let clamped = transitionProfile.clamped()
            if clamped != transitionProfile { transitionProfile = clamped; return }
            guard transitionProfile != oldValue else { return }
            if let data = try? JSONEncoder().encode(transitionProfile) { UserDefaults.standard.set(data, forKey: "player.transitionProfile") }
            UserDefaults.standard.set(transitionProfile.crossfadeDuration, forKey: "player.crossfadeDuration")
            UserDefaults.standard.set(transitionProfile.fadeOutCurve.rawValue, forKey: "player.crossfadeCurve")
            UserDefaults.standard.set(transitionProfile.gapless, forKey: "player.gapless")
            transitionSettingsChanged()
        }
    }
    var crossfadeDuration: Double {
        get { transitionProfile.crossfadeDuration }
        set {
            var profile = transitionProfile
            let followsDuration = profile.overlapSeconds >= profile.crossfadeDuration
            let ratio = profile.crossfadeDuration > 0 ? profile.overlapSeconds / profile.crossfadeDuration : 1
            profile.crossfadeDuration = max(0, min(12, newValue))
            profile.overlapSeconds = followsDuration ? profile.crossfadeDuration : profile.crossfadeDuration * ratio
            transitionProfile = profile
        }
    }
    var crossfadeCurve: CrossfadeCurve {
        get { transitionProfile.fadeOutCurve }
        set {
            transitionProfile.fadeOutCurve = newValue
            transitionProfile.fadeInCurve = newValue
        }
    }
    var gaplessEnabled: Bool {
        get { transitionProfile.gapless }
        set { transitionProfile.gapless = newValue }
    }

    var lastCrossfadeDuration: Double {
        let saved = UserDefaults.standard.double(forKey: "player.lastCrossfadeDuration")
        return saved > 0 ? min(saved, TransitionProfile.durationRange.upperBound) : 6
    }

    func setAutomaticTransitions(_ enabled: Bool) {
        var profile = transitionProfile
        guard profile.automatic != enabled else { return }
        if enabled, profile.crossfadeDuration > 0 {
            UserDefaults.standard.set(profile.crossfadeDuration, forKey: "player.lastCrossfadeDuration")
            profile.crossfadeDuration = 0
            profile.overlapSeconds = 0
        }
        profile.automatic = enabled
        transitionProfile = profile
    }

    func setCrossfadeDuration(_ seconds: Double) {
        crossfadeDuration = seconds
        if seconds > 0, transitionProfile.automatic {
            transitionProfile.automatic = false
        }
    }
    @Published var loudness: LoudnessSettings = Player.savedLoudness {
        didSet {
            guard loudness != oldValue else { return }
            if let data = try? JSONEncoder().encode(loudness) { UserDefaults.standard.set(data, forKey: "player.loudness") }
            UserDefaults.standard.set(loudness.isEnabled, forKey: "player.loudnessNormalization")
            applyNormalization()
            ensureStreamTapIfNeeded()
        }
    }
    var loudnessNormalization: Bool {
        get { loudness.isEnabled }
        set { loudness.isEnabled = newValue }
    }

    @Published private(set) var repeatSection: ClosedRange<Double>?
    @Published private(set) var repeatSectionEnabled = false
    @Published private(set) var savedRepeatSections = SavedRepeatSections()
    @Published private(set) var activeSavedSectionId: String?
    @Published private(set) var activeTransitionPlan: TransitionPlan?
    var isSectionLooping: Bool { repeatSectionEnabled && repeatSection != nil }
    @Published var wifiOnlyQuality: String = UserDefaults.standard.string(forKey: "player.wifiOnlyQuality") ?? "high" {
        didSet { UserDefaults.standard.set(wifiOnlyQuality, forKey: "player.wifiOnlyQuality") }
    }
    @Published var cellularQuality: String = UserDefaults.standard.string(forKey: "player.cellularQuality") ?? "medium" {
        didSet { UserDefaults.standard.set(cellularQuality, forKey: "player.cellularQuality") }
    }

    @Published var losslessAudio: Bool = UserDefaults.standard.bool(forKey: "player.losslessAudio") {
        didSet {
            guard losslessAudio != oldValue else { return }
            UserDefaults.standard.set(losslessAudio, forKey: "player.losslessAudio")
            applyAudioPreferences()
        }
    }

    @Published var spatialAudioEnabled: Bool = UserDefaults.standard.bool(forKey: "player.spatialAudio") {
        didSet {
            guard spatialAudioEnabled != oldValue else { return }
            UserDefaults.standard.set(spatialAudioEnabled, forKey: "player.spatialAudio")
            applyAudioPreferences()
        }
    }

    @Published var dolbyAtmosEnabled: Bool = UserDefaults.standard.bool(forKey: "player.dolbyAtmos") {
        didSet {
            guard dolbyAtmosEnabled != oldValue else { return }
            UserDefaults.standard.set(dolbyAtmosEnabled, forKey: "player.dolbyAtmos")
            applyAudioPreferences()
        }
    }

    @Published var audioLevel: AudioLevel = AudioLevel.stored() {
        didSet {
            guard audioLevel != oldValue else { return }
            UserDefaults.standard.set(audioLevel.rawValue, forKey: AudioLevel.storageKey)
            applyAudioPreferences()
        }
    }

    @Published private(set) var outputVoicing: AudioOutputVoicing = AudioOutputRoute.currentVoicing

    private var currentLocalChannelCount: Int = 2
    private var currentLocalIsLossless = false

    var isLosslessActive: Bool { losslessAudio && currentLocalIsLossless }
    var isDolbyAtmosActive: Bool { dolbyAtmosEnabled && currentLocalChannelCount > 2 }
    var isSpatialAudioActive: Bool {
        guard spatialAudioEnabled || isDolbyAtmosActive else { return false }
        if isUsingAudioEngine { return audioEnginePlayer.isSpatialRendering }
        return player.currentItem != nil
    }

    var losslessStatus: String {
        if !losslessAudio { return String(localized: "Off") }
        if current == nil { return String(localized: "Ready for the next track") }
        if currentLocalIsLossless { return String(localized: "Active — lossless local file") }
        return String(localized: "Highest available stream quality")
    }

    var dolbyAtmosStatus: String {
        if !dolbyAtmosEnabled { return String(localized: "Off") }
        if current == nil { return String(localized: "Ready for the next track") }
        if currentLocalChannelCount > 2 { return String(localized: "Active — multichannel local file") }
        return String(localized: "Not available for this track")
    }

    var spatialAudioStatus: String {
        if !spatialAudioEnabled { return String(localized: "Off") }
        if current == nil { return String(localized: "Ready for the next track") }
        if isUsingAudioEngine {
            return audioEnginePlayer.isSpatialRendering
                ? String(localized: "Active — HRTF binaural rendering")
                : String(localized: "Not available for this track")
        }
        if player.currentItem != nil { return String(localized: "Enabled — system spatial audio") }
        return String(localized: "Not available for this track")
    }

    var audioLevelStatus: String {
        if audioLevel == .low { return String(localized: "Off") }
        if current == nil { return String(localized: "Ready for the next track") }
        if isUsingAudioEngine || streamTap != nil {
            if audioLevel.maximizerDrive > 0 { return String(localized: "Active — \(audioLevel.title), tuned for \(outputVoicing.title)") }
            return String(localized: "Active — \(audioLevel.title)")
        }
        return String(localized: "Not available for this stream")
    }


    var isEqualizerActive: Bool { audioEffects.equalizerIsShaping && effectsAreProcessing }
    var effectsAreProcessing: Bool {
        ((!effectsBypassed && !audioEffects.isNeutral) || audioLevel.usesLimiter) && effectsPipeline.processes
    }
    var currentLocalURL: URL? { current.flatMap { library.offline($0.videoId)?.url } }
    var nextTransitionSong: Song? {
        nextTransitionIndex.flatMap { queueState.entries.indices.contains($0) ? queueState.entries[$0].song : nil }
    }
    func localURL(for song: Song) -> URL? { library.offline(song.videoId)?.url }

    var current: Song? { queueState.current }
    /// Optional artist text for the system Now Playing metadata. When set by
    /// `LockScreenLyricsManager`, it replaces the artist name shown on the Lock
    /// Screen and in Control Center. Nil keeps the real artist.
    var nowPlayingArtistOverride: ((Song?) -> String?)?
    @Published private(set) var currentISRC: String?
    var currentSongISRC: String? { currentISRC }

    var precisePosition: Double {
        if isUsingAudioEngine {
            let engineTime = audioEnginePlayer.currentTime
            if engineTime.isFinite {
                // AVAudioPlayerNode's render clock is upstream of the output
                // hardware. The audio session exposes the current route's
                // measured latency, unlike the fixed manual offsets removed
                // from lyrics settings. Apply it only while the engine is
                // actually rendering; a paused frame is already a media-time
                // position rather than sound in flight.
                let latency = audioEnginePlayer.isPlaying
                    ? AVAudioSession.sharedInstance().outputLatency + AVAudioSession.sharedInstance().ioBufferDuration
                    : 0
                return max(0, engineTime - latency)
            }
            return position.isFinite ? max(0, position) : 0
        }
        let seconds = player.currentTime().seconds
        if seconds.isFinite && player.currentItem != nil {
            // AVPlayer reports media time ahead of the audible output by the same
            // route latency as the engine; remove it so lyric timing stays on spot.
            let session = AVAudioSession.sharedInstance()
            let latency = player.timeControlStatus == .playing ? session.outputLatency + session.ioBufferDuration : 0
            return max(0, seconds - latency)
        }
        return position.isFinite ? max(0, position) : 0
    }

    var hasPublishedNowPlayingSession: Bool {
        current != nil && !playbackSessionEnded
    }

    func setISRC(_ isrc: String?, for videoId: String) {
        guard current?.videoId == videoId, currentISRC != isrc else { return }
        currentISRC = isrc
        updateNowPlaying()
    }

    func clearPublishedISRC() {
        guard currentISRC != nil else { return }
        currentISRC = nil
        updateNowPlaying()
    }
    var upNext: ArraySlice<Song> { queueState.upNext }

    private var player = AVPlayer()
    @Published private(set) var videoSurface: AVPlayer?
    private var consecutiveFailureSkips = 0

    nonisolated static let videoExtensions: Set<String> = ["mp4", "m4v", "mov"]

    nonisolated static func isVideoFile(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    var currentIsVideo: Bool { videoSurface != nil }

    func finishVideoPlayback() {
        if repeatMode == .one {
            seek(to: 0, countAsUserAction: false)
            player.play()
            return
        }
        player.pause()
        isPlaying = false
        seek(to: 0, countAsUserAction: false)
        syncNowPlayingState()
    }
    private let audioEnginePlayer = AudioEnginePlayer()
    private var isUsingAudioEngine = false
    private var radioSuspended = false
    let library: Library

    private var timeObserver: Any?
    private var timeControlCancellable: AnyCancellable?
    private var itemObservers: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var failedObserver: NSObjectProtocol?
    private var stalledObserver: NSObjectProtocol?
    private var loadTask: Task<Void, Never>?
    #if DEBUG
    #endif
    private var radioTask: Task<Void, Never>?
    private var radioTaskId: UUID?
    private var lyricsTask: Task<Void, Never>?
    private var wordTimingTasks: [String: Task<Void, Never>] = [:]
    private var prefetchTask: Task<Void, Never>?
    private var prefetchingVideoId: String?
    private var prefetchAttemptedVideoId: String?
    private var prefetchedVideoId: String?
    private var streamPrewarmTask: Task<Void, Never>?
    private var streamPrewarmKey = ""
    private var searchPrewarmTasks: [String: Task<Void, Never>] = [:]
    private var skippedCacheCleanupTasks: [String: Task<Void, Never>] = [:]
    private var quickSkipStreak = 0
    private var preloadStreamTask: Task<PreloadedStream?, Never>?
    private var preloadStreamEntryId: Int?
    private var preloadedStream: PreloadedStream?
    private var memoryPressureObserver: NSObjectProtocol?
    private var singStemsObserver: NSObjectProtocol?
    private var cleanMusicConfigurationObserver: NSObjectProtocol?
    private var lyricsSourcesObserver: NSObjectProtocol?
    private var resourceLoader: StreamResourceLoader?
    private var countedPlay = false
    private var artworkFor: String?

    private struct ListenTracker {
        var song: Song
        var startedAt: Date
        var startPosition: Double
        var lastTick: Double
        var listened: Double = 0
        var wasShuffled: Bool
        var isOffline: Bool
        var seekForwardCount = 0
        var seekBackCount = 0
        var pauseCount = 0
        var isRepeatReplay = false
    }

    private var listenTracker: ListenTracker?
    private var lastEndedListen: (videoId: String, endedAt: Date)?
    var intelligentShuffleOrder: (@MainActor (_ upcoming: [Song], _ current: Song?) -> [Song])?

    private var wasInterruptedWhilePlaying = false
    private var streamRecoveryAttempts = 0
    private var streamNeedsReload = false
    private var stallRecoveryTask: Task<Void, Never>?
    private var loadBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    // Runaway guard. iOS terminates an app that keeps a core busy, and a queue that
    // swaps tracks faster than anyone can listen is always a bug, never a session.
    private var recentTrackStarts: [Date] = []
    private var churnSuppressedUntil: Date = .distantPast
    private var playbackIntent = false
    /// Set while AdKit owns the audio session for an audio advertisement.
    /// Transport commands and user actions are ignored until playback is restored.
    private var advertisementPlaybackActive = false
    private var playbackSessionEnded = false {
        didSet { refreshPlaybackSessionStatus() }
    }
    private var publishedPlaybackSinceLaunch = false
    private var radioAdvancePending = false
    private var pendingRadioSeedEntryId: Int?
    private var pendingRadioSeedVideoId: String?
    private var radioPrefetchAttemptedEntryId: Int?

    private struct AfterPlaylistRun: Sendable {
        var songs: [Song]
        var generation: UUID
    }

    private var afterPlaylistRun: AfterPlaylistRun?
    private var afterPlaylistGeneration = UUID()
    private var pendingManualSelectionNote = false
    private var playbackOriginSnapshot: PlaybackOriginSnapshot?
    var currentPlaybackOrigin: PlaybackOriginSnapshot? { playbackOriginSnapshot }
    private var recommendationAnchorSong: Song?
    private var lastFailureRecoveryItem: ObjectIdentifier?
    @Published private(set) var playbackDiagnosticsEvents: [PlaybackDiagnosticsEvent] = []

    @Published var singVocalLevel: Double = Player.savedSingVocalLevel {
        didSet {
            audioEnginePlayer.setVocalLevel(Float(singVocalLevel))
            singVocalLevelSaveTask?.cancel()
            let value = singVocalLevel
            singVocalLevelSaveTask = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                UserDefaults.standard.set(value, forKey: "sing.vocalLevel")
            }
        }
    }
    @Published private(set) var singState: SingSeparationState = .notSeparated
    @Published private(set) var singStemsActive = false
    @Published private(set) var singBackendKind: AESingBackendKind =
        (SingBackendAuthorization.shared.isListenifyEnabled ? .listenify : .legacy)
    @Published var singFallbackConfirmation: SingLegacyFallbackPrompt?
    private var singEphemeralURL: URL?
    private var singBypassed = false
    private var singTask: Task<Void, Never>?
    private var realtimeSingRecoveryTask: Task<Void, Never>?
    private var realtimeSingRecoveryAttempt = 0
    private var singVocalLevelSaveTask: Task<Void, Never>?

    private static var savedSingVocalLevel: Double {
        guard let value = UserDefaults.standard.object(forKey: "sing.vocalLevel") as? NSNumber else { return 0 }
        return max(0, min(1, value.doubleValue))
    }

    private var crossfadePlayer: AVPlayer?
    private var crossfadeResourceLoader: StreamResourceLoader?
    private var crossfadeTask: Task<Void, Never>?
    private var crossfadeTargetEntryId: Int?
    private var isCrossfading = false
    private var activeCrossfade: ActiveCrossfade?
    private var crossfadeRejectedEntryId: Int?
    private var handoverFade: Float = 1
    private var engineCrossfadeActive = false
    private var transitionBuildTask: Task<Void, Never>?
    private var transitionBuildEntryId: Int?

    private var streamTap: StreamEffectsTap?
    private var streamTapTask: Task<Void, Never>?
    private var streamTapFailed = false

    private var sectionSongId: String?
    private var sectionObserver: Any?
    private weak var sectionObserverPlayer: AVPlayer?
    private var sectionLoadTask: Task<Void, Never>?

    private var storedLoudness: LoudnessMeasurement?
    private var albumLoudness: AlbumLoudness?
    private var albumGainByURL: [URL: ReplayGainInfo] = [:]
    private var loudnessTask: Task<Void, Never>?

    private var queueUndoSnapshot: QueueState?

    private var gaplessEntryId: Int?
    private var gaplessRejectedEntryId: Int?

    private var replayGainCache: [URL: ReplayGainInfo?] = [:]
    private var replayGainTask: Task<Void, Never>?
    private var currentReplayGain: ReplayGainInfo?

    private(set) var rawLyrics: Lyrics?
    private var customLyricsByVideoId: [String: Lyrics] = [:]

    private var currentLoudnessDb: Double?
    private var normalizationRamp: Task<Void, Never>?
    private var baseVolume: Float = 1
    private var fade: Float = 1

    private(set) var djVoiceDuckFactor: Float = 1
    private var djVoiceDuckTask: Task<Void, Never>?

    nonisolated private static var savedSpeed: Float {
        let v = UserDefaults.standard.float(forKey: "player.speed")
        return v >= 0.5 && v <= 2 ? v : 1
    }

    nonisolated private static var savedAudioEffects: AudioEffectsProfile {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "player.audioEffects"),
           let profile = try? JSONDecoder().decode(AudioEffectsProfile.self, from: data) {
            return profile
        }
        let bands = (defaults.array(forKey: "player.eqBands") as? [NSNumber])?.map(\.floatValue)
        return AudioEffectsProfile.migrated(
            eqEnabled: defaults.object(forKey: "player.eqEnabled") as? Bool,
            preampDb: (defaults.object(forKey: "player.eqPreampDb") as? NSNumber)?.floatValue,
            bands: bands,
            presetId: defaults.string(forKey: "player.eqPresetId"),
            balance: (defaults.object(forKey: "player.stereoBalance") as? NSNumber)?.floatValue,
            mono: defaults.object(forKey: "player.monoAudio") as? Bool
        )
    }

    nonisolated private static var savedTransitionProfile: TransitionProfile {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "player.transitionProfile"),
           let profile = try? JSONDecoder().decode(TransitionProfile.self, from: data) {
            return withAutomaticDefaultApplied(profile)
        }
        return withAutomaticDefaultApplied(TransitionProfile.migrated(
            crossfadeDuration: (defaults.object(forKey: "player.crossfadeDuration") as? NSNumber)?.doubleValue,
            curve: CrossfadeCurve(rawValue: defaults.string(forKey: "player.crossfadeCurve") ?? ""),
            gapless: defaults.object(forKey: "player.gapless") as? Bool
        ))
    }

    nonisolated private static func withAutomaticDefaultApplied(_ profile: TransitionProfile) -> TransitionProfile {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "player.transitionAutomaticDefaultApplied") == nil else { return profile }
        defaults.set(true, forKey: "player.transitionAutomaticDefaultApplied")
        guard !profile.automatic else { return profile }
        var updated = profile
        updated.automatic = true
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: "player.transitionProfile")
        }
        return updated
    }

    nonisolated private static var savedLoudness: LoudnessSettings {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "player.loudness"),
           let settings = try? JSONDecoder().decode(LoudnessSettings.self, from: data) {
            return settings
        }
        return LoudnessSettings(isEnabled: defaults.object(forKey: "player.loudnessNormalization") as? Bool ?? true)
    }

    private var libraryCancellable: AnyCancellable?

    init(library: Library) {
        self.library = library
        configureAVPlayer(player)
        configureAudioEngine()
        configureSession()
        configureRemoteCommands()
        configureSingListenifyEngine()
        MotionArtworkManager.shared.nowPlayingStateProvider = { [weak self] in
            guard let self else { return (false, 0, 1) }
            return (self.isPlaying, self.precisePosition, Double(self.speed))
        }
        updateDiagnostics()
        $queueState
            .map { $0.current?.videoId }
            .removeDuplicates()
            .sink { [weak self, status] id in
                status.currentId = id
                self?.refreshPlaybackSessionStatus()
            }
            .store(in: &statusCancellables)
        $isPlaying
            .removeDuplicates()
            .sink { [status] in status.isPlaying = $0 }
            .store(in: &statusCancellables)
        libraryCancellable = library.$importedTracks
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] tracks in
                guard let self else { return }
                let before = self.current
                if self.queueState.updateSongs(tracks) {
                    if before != self.current { self.artworkFor = nil }
                    self.updateNowPlaying()
                    self.saveSession()
                }
            }
        memoryPressureObserver = NotificationCenter.default.addObserver(
            forName: .openTuneMemoryPressure,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelStreamPrefetch()
                self?.discardPreloadedStream()
                self?.prefetchAttemptedVideoId = nil
                self?.replayGainCache.removeAll()
                self?.albumGainByURL.removeAll()
            }
        }
        singStemsObserver = NotificationCenter.default.addObserver(
            forName: .singStemsDidBecomeReady,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let videoId = note.userInfo?["videoId"] as? String
            MainActor.assumeIsolated {
                guard let self,
                      let videoId,
                      let song = self.current,
                      song.videoId == videoId else { return }
                Task { [weak self] in
                    guard let self else { return }
                    await self.activateCachedSingStems(for: song)
                }
            }
        }
        cleanMusicConfigurationObserver = NotificationCenter.default.addObserver(
            forName: .cleanMusicConfigurationDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let requiresReload = note.userInfo?["requiresPlaybackReload"] as? Bool ?? true
            MainActor.assumeIsolated {
                self?.handleCleanMusicConfigurationChanged(requiresPlaybackReload: requiresReload)
            }
        }
        lyricsSourcesObserver = NotificationCenter.default.addObserver(
            forName: .lyricsSourcesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleLyricsSourcesChanged()
            }
        }
    }

    private func refreshPlaybackSessionStatus() {
        status.hasActivePlaybackSession = current != nil && !playbackSessionEnded
    }

    func setNowPlayingArtistProvider(_ provider: @escaping (Song?) -> String?) {
        nowPlayingArtistOverride = provider
    }

    /// Re-resolve the current song's lyrics through the updated source
    /// order/providers. User-authored custom lyrics always win over sources.
    private func handleLyricsSourcesChanged() {
        guard let song = current,
              !song.isLocalTrack,
              customLyricsByVideoId[song.videoId] == nil else { return }
        Task { @MainActor [weak self] in
            await LyricsCache.shared.remove(videoId: song.videoId)
            guard let self, self.current?.videoId == song.videoId else { return }
            self.loadLyrics(for: song)
        }
    }

    private func handleCleanMusicConfigurationChanged(requiresPlaybackReload: Bool) {
        if let rawLyrics {
            lyrics = displayLyrics(rawLyrics)
        }
        if requiresPlaybackReload {
            cancelStreamPrefetch()
            discardPreloadedStream()
            cancelCrossfade()
            if isUsingAudioEngine { audioEnginePlayer.cancelQueued() }
            gaplessEntryId = nil
            transitionBuildTask?.cancel()
            transitionBuildTask = nil
            transitionBuildEntryId = nil
        }
        guard requiresPlaybackReload, current != nil else { return }
        let resume = isPlaying
        let resumePosition = precisePosition
        if isUsingAudioEngine {
            audioEnginePlayer.pause()
        } else {
            player.pause()
        }
        load(autoplay: resume, seekTo: resumePosition, resetRecovery: false)
        CleanMusicEngine.shared.scheduleQueuePreprocessing(current: current, upcoming: Array(upNext), library: library)
    }

    private func configureAVPlayer(_ target: AVPlayer) {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        timeControlCancellable?.cancel()

        target.automaticallyWaitsToMinimizeStalling = true
        target.allowsExternalPlayback = false
        target.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        target.defaultRate = speed
        player = target
        if videoSurface != nil { videoSurface = target }
        applyVolume()

        timeObserver = target.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        timeControlCancellable = target.publisher(for: \.timeControlStatus).receive(on: RunLoop.main).sink { [weak self] status in
            guard let self, !self.isUsingAudioEngine else { return }
            let playing = self.player.rate > 0 && (status == .playing || status == .waitingToPlayAtSpecifiedRate)
            self.isPlaying = playing
            self.isBuffering = status == .waitingToPlayAtSpecifiedRate
            if status == .playing {
                self.pausedPlaybackPosition = nil
                self.player.currentItem?.preferredForwardBufferDuration = 20
                Task { await BackgroundWorkCoordinator.shared.setPlaybackState(active: true, starting: false) }
                self.scheduleNextStreamPrefetch(afterDelay: .seconds(2))
                self.refreshStreamCachePrewarm(afterDelay: .seconds(2))
            } else if status == .paused {
                Task { await BackgroundWorkCoordinator.shared.setPlaybackState(active: false, starting: false) }
            }
            self.syncNowPlayingState()
        }
    }

    private func configureAudioEngine() {
        audioEnginePlayer.applyEffects(audioEffects, bypassed: effectsBypassed)
        audioEnginePlayer.setAudioLevel(audioLevel, voicing: outputVoicing)
        audioEnginePlayer.setSpatialAudio(spatialAudioEnabled || isDolbyAtmosActive)
        audioEnginePlayer.setVocalLevel(Float(singVocalLevel))
        audioEnginePlayer.setRate(speed, keepPitch: keepPitch)
        audioEnginePlayer.onTimeUpdate = { [weak self] seconds in
            self?.tick(seconds)
        }
        audioEnginePlayer.onEnded = { [weak self] in
            self?.handleCurrentTrackEnded()
        }
        audioEnginePlayer.onGaplessAdvance = { [weak self] in
            self?.handleGaplessAdvance()
        }
        audioEnginePlayer.onBeforeEngineStart = { [weak self] in
            self?.ensureAudioSessionActive()
        }
        audioEnginePlayer.onPlaybackStateChanged = { [weak self] playing in
            guard let self, self.isUsingAudioEngine else { return }
            if playing { self.pausedPlaybackPosition = nil }
            if self.isPlaying != playing {
                self.isPlaying = playing
                self.syncNowPlayingState()
            }
        }
        audioEnginePlayer.onDiagnosticsEvent = { [weak self] event in
            guard let self else { return }
            self.playbackDiagnosticsEvents.append(event)
            if self.playbackDiagnosticsEvents.count > 100 {
                self.playbackDiagnosticsEvents.removeFirst(self.playbackDiagnosticsEvents.count - 100)
            }
        }
    }

    func applyEqualizerPreset(_ preset: EqualizerPreset) {
        audioEffects = audioEffects.applying(preset)
    }

    func resetEqualizer() {
        let flat = EqualizerPreset.builtInPresets.first { $0.id == "eq-flat" }
            ?? EqualizerPreset(id: "eq-flat", name: "Flat", isBuiltIn: true, bands: [])
        applyEqualizerPreset(flat)
    }

    func resetAllEffects() {
        audioEffects = audioEffects.resettingEffects()
        effectsBypassed = false
    }

    func applySavedEffectsProfile(_ profile: AudioEffectsProfile) {
        var applied = profile.clamped()
        applied.id = profile.id
        applied.name = profile.name
        audioEffects = applied
    }

    private var streamProcessingWanted: Bool {
        (!effectsBypassed && !audioEffects.isNeutral)
            || (loudness.isEnabled && !loudness.peakProtection)
            || audioLevel.usesLimiter
    }

    private var tapParameters: [Float] {
        EffectsKernelParameter.values(
            profile: audioEffects,
            bypassed: effectsBypassed,
            fullChain: true,
            trackGainDb: Float(loudnessGain.gainDb),
            limiter: audioEffects.clippingProtection,
            levelGainDb: audioLevel.gainDb,
            maximizerDrive: audioLevel.maximizerDrive,
            voicing: outputVoicing
        )
    }

    private func syncEffects() {
        audioEnginePlayer.applyEffects(audioEffects, bypassed: effectsBypassed)
        audioEnginePlayer.setAudioLevel(audioLevel, voicing: outputVoicing)
        audioEnginePlayer.setSpatialAudio(spatialAudioEnabled || isDolbyAtmosActive)
        streamTap?.relay.submit(tapParameters)
        ensureStreamTapIfNeeded()
        updateDiagnostics()
    }

    private func applyAudioPreferences() {
        audioEnginePlayer.setAudioLevel(audioLevel, voicing: outputVoicing)
        audioEnginePlayer.setSpatialAudio(spatialAudioEnabled || isDolbyAtmosActive)
        applySpatializationToCurrentItem()
        if let tap = streamTap {
            tap.relay.submit(tapParameters)
        } else if streamProcessingWanted {
            ensureStreamTapIfNeeded()
        }
        updateDiagnostics()
    }

    private func applySpatializationToCurrentItem() {
        guard let item = player.currentItem else { return }
        if dolbyAtmosEnabled {
            item.allowedAudioSpatializationFormats = .multichannel
        } else if spatialAudioEnabled {
            item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        } else {
            item.allowedAudioSpatializationFormats = .monoAndStereo
        }
    }

    private func refreshEffectsPipeline(isHLS: Bool? = nil) {
        let pipeline: EffectsPipeline
        if current == nil {
            pipeline = .none
        } else if isUsingAudioEngine {
            pipeline = .engine
        } else if streamTap != nil {
            pipeline = .streamTap
        } else if isHLS ?? diagnostics.isHLS {
            pipeline = .hls
        } else if player.currentItem == nil {
            pipeline = .none
        } else {
            pipeline = streamTapFailed ? .streamUnprocessed : .streamPending
        }
        if effectsPipeline != pipeline { effectsPipeline = pipeline }
    }

    private static func makeTap(for item: AVPlayerItem) async -> StreamEffectsTap? {
        guard let made = await StreamEffectsTap.make(for: StreamEffectsTap.Source(asset: item.asset)) else { return nil }
        item.audioMix = made.mix
        return made.tap
    }

    private func ensureStreamTapIfNeeded() {
        guard !isUsingAudioEngine, streamProcessingWanted, streamTap == nil, streamTapTask == nil, !streamTapFailed,
              !diagnostics.isHLS, let item = player.currentItem else {
            refreshEffectsPipeline()
            return
        }
        streamTapTask = Task { [weak self] in
            let tap = await Self.makeTap(for: item)
            guard let self else { return }
            self.streamTapTask = nil
            guard !Task.isCancelled, self.player.currentItem === item, !self.isUsingAudioEngine else { return }
            if let tap {
                self.adoptStreamTap(tap)
            } else {
                self.streamTapFailed = true
                self.refreshEffectsPipeline()
                self.updateDiagnostics()
            }
        }
    }

    private func adoptStreamTap(_ tap: StreamEffectsTap?) {
        streamTap = tap
        applyNormalization()
        refreshEffectsPipeline()
    }

    private func dropStreamTap() {
        streamTapTask?.cancel()
        streamTapTask = nil
        streamTap = nil
        streamTapFailed = false
    }

    private var nextTransitionIndex: Int? {
        if index + 1 < queueState.entries.count { return index + 1 }
        return autoAdvanceRepeatMode == .all && queueState.entries.count > 1 ? 0 : nil
    }

    private var effectiveTransitionProfile: TransitionProfile {
        guard current != nil else { return transitionProfile }
        return effectiveTransitionResolution.profile
    }

    private var effectiveTransitionResolution: AutomaticTransitionResolution {
        TransitionStore.shared.resolveProfile(
            outgoing: current?.videoId, incoming: nextTransitionSong?.videoId, default: transitionProfile
        )
    }

    var automaticTransitionsEnabled: Bool { effectiveTransitionProfile.automatic }

    var effectiveTransitionStrategy: TransitionStrategy {
        AutomaticTransitionPolicy.strategy(profile: effectiveTransitionProfile, capability: transitionCapability)
    }

    private var transitionCapability: TransitionCapability {
        TransitionCapability(
            outgoingIsLocal: current.flatMap { library.offline($0.videoId) } != nil,
            incomingIsLocal: nextTransitionSong.flatMap { library.offline($0.videoId) } != nil,
            sectionLooping: isSectionLooping,
            singStemsActive: singStemsActive,
            repeatOne: repeatMode == .one
        )
    }

    private func updateTransitionReserve() {
        let profile = effectiveTransitionProfile
        audioEnginePlayer.transitionReserve = profile.crossfades && !isSectionLooping
            ? TransitionPlanner.leadTime(profile: profile, preroll: 2)
            : 0
    }

    private func transitionSettingsChanged() {
        updateTransitionReserve()
        if isUsingAudioEngine, gaplessEntryId != nil || transitionBuildTask != nil {
            transitionBuildTask?.cancel()
            transitionBuildTask = nil
            transitionBuildEntryId = nil
            audioEnginePlayer.cancelQueued()
            gaplessEntryId = nil
            gaplessRejectedEntryId = nil
        }
        crossfadeRejectedEntryId = nil
        refreshGapless()
    }

    func transitionLibraryDidChange() {
        transitionSettingsChanged()
    }

    func audioAnalysisDidFinish(_ analysis: TrackAudioAnalysis) {
        if analysis.videoId == current?.videoId || analysis.videoId == nextTransitionSong?.videoId,
           isUsingAudioEngine, gaplessEntryId != nil, !engineCrossfadeActive,
           audioEnginePlayer.queuedTransition.map({ precisePosition < $0.outgoingFadeStart }) ?? true,
           effectiveTransitionProfile.crossfades, !isSectionLooping {
            audioEnginePlayer.cancelQueued()
            gaplessEntryId = nil
            refreshGapless()
        }
        guard current?.videoId == analysis.videoId else { return }
        refreshLoudnessFacts()
    }

    private var lastAnalysisRequestKey: String?

    private func requestAnalysisForLocalTracks() {
        guard let song = current else { return }
        let upcoming = Array(queueState.upNext.prefix(4))
        let key = ([song] + upcoming).map(\.videoId).joined(separator: "|")
        guard key != lastAnalysisRequestKey else { return }
        lastAnalysisRequestKey = key
        var requests: [AudioAnalysisCoordinator.Request] = []
        var seen = Set<String>()
        func append(_ song: Song) {
            guard seen.insert(song.videoId).inserted, let url = library.offline(song.videoId)?.url else { return }
            requests.append(.init(videoId: song.videoId, url: url, albumKey: AudioAnalysisCoordinator.albumKey(for: song)))
        }
        append(song)
        upcoming.forEach(append)
        var frequent: [(song: Song, plays: Int)] = []
        for candidate in library.allLibrarySongs
        where !seen.contains(candidate.videoId) && library.downloadedIds.contains(candidate.videoId) {
            let plays = library.playCount(for: candidate.videoId)
            if frequent.count < 4 {
                frequent.append((candidate, plays))
                frequent.sort { $0.plays > $1.plays }
            } else if plays > frequent.last?.plays ?? 0 {
                frequent[3] = (candidate, plays)
                frequent.sort { $0.plays > $1.plays }
            }
        }
        frequent.forEach { append($0.song) }
        guard !requests.isEmpty else { return }
        AudioAnalysisCoordinator.shared.requestAutomatic(requests)
    }

    private func refreshLoudnessFacts() {
        loudnessTask?.cancel()
        guard let song = current else { return }
        let albumKey = AudioAnalysisCoordinator.albumKey(for: song)
        let known = LoudnessMeasurement.best([
            currentReplayGain.map { LoudnessMeasurement(replayGain: $0) },
            currentLoudnessDb.map { LoudnessMeasurement(streamLoudnessDb: $0) },
        ])
        loudnessTask = Task { [weak self] in
            let store = AudioAnalysisStore.shared
            if let known { await store.recordLoudness(known, for: song.videoId, albumKey: albumKey) }
            let stored = await store.loudness(for: song.videoId)
            let album: AlbumLoudness? = if let albumKey { await store.albumLoudness(albumKey) } else { nil }
            guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
            self.storedLoudness = stored
            self.albumLoudness = album
            self.applyNormalization()
        }
    }

    func setRepeatSectionStart(at seconds: Double) {
        guard let range = SectionRepeat.settingStart(seconds, current: repeatSection, duration: duration) else { return }
        setRepeatSection(range, enabled: repeatSectionEnabled)
    }

    func setRepeatSectionEnd(at seconds: Double) {
        guard let range = SectionRepeat.settingEnd(seconds, current: repeatSection, duration: duration) else { return }
        setRepeatSection(range, enabled: true)
    }

    func setRepeatSection(_ range: ClosedRange<Double>, enabled: Bool, savedId: String? = nil) {
        guard let song = current,
              let normalized = SectionRepeat.normalized(start: range.lowerBound, end: range.upperBound, duration: duration) else { return }
        sectionSongId = song.videoId
        if let savedId { activeSavedSectionId = savedId }
        repeatSection = normalized
        repeatSectionEnabled = enabled
        applySectionLoop()
    }

    func setRepeatSectionEnabled(_ enabled: Bool) {
        guard repeatSection != nil, repeatSectionEnabled != enabled else { return }
        repeatSectionEnabled = enabled
        applySectionLoop()
    }

    func clearRepeatSection() {
        guard repeatSection != nil || repeatSectionEnabled else { return }
        repeatSection = nil
        repeatSectionEnabled = false
        activeSavedSectionId = nil
        applySectionLoop()
    }

    func saveRepeatSection(named name: String) {
        guard let song = current, let range = repeatSection else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var saved = savedRepeatSections
        let existing = saved.sections.first { $0.id == activeSavedSectionId }
        let section = RepeatSection(
            id: existing?.id ?? UUID().uuidString,
            name: trimmed.isEmpty ? (existing?.name ?? String(localized: "Section \(saved.sections.count + 1)")) : trimmed,
            start: range.lowerBound,
            end: range.upperBound,
            createdAt: existing?.createdAt ?? Date()
        )
        saved.save(section)
        savedRepeatSections = saved
        activeSavedSectionId = section.id
        Task { await SectionRepeatStore.shared.set(saved, for: song.videoId) }
    }

    func deleteSavedRepeatSection(_ id: String) {
        guard let song = current else { return }
        var saved = savedRepeatSections
        saved.remove(id)
        savedRepeatSections = saved
        if activeSavedSectionId == id { activeSavedSectionId = nil }
        Task { await SectionRepeatStore.shared.set(saved, for: song.videoId) }
    }

    func applySavedRepeatSection(_ section: RepeatSection, enabled: Bool = true) {
        guard let song = current else { return }
        activeSavedSectionId = section.id
        setRepeatSection(section.start...section.end, enabled: enabled, savedId: section.id)
        var saved = savedRepeatSections
        if saved.lastUsedId != section.id, saved.sections.contains(where: { $0.id == section.id }) {
            saved.lastUsedId = section.id
            savedRepeatSections = saved
            Task { await SectionRepeatStore.shared.set(saved, for: song.videoId) }
        }
    }

    private func resetSectionState(for song: Song?) {
        removeSectionObserver()
        sectionLoadTask?.cancel()
        sectionLoadTask = nil
        sectionSongId = song?.videoId
        if repeatSection != nil { repeatSection = nil }
        if repeatSectionEnabled { repeatSectionEnabled = false }
        if activeSavedSectionId != nil { activeSavedSectionId = nil }
        if !savedRepeatSections.sections.isEmpty || savedRepeatSections.lastUsedId != nil { savedRepeatSections = SavedRepeatSections() }
        guard let song else { return }
        sectionLoadTask = Task { [weak self] in
            let saved = await SectionRepeatStore.shared.sections(for: song.videoId)
            guard !Task.isCancelled, let self, self.current?.videoId == song.videoId, !saved.sections.isEmpty else { return }
            self.savedRepeatSections = saved
            if self.repeatSection == nil, let last = saved.lastUsed {
                self.repeatSection = last.start...last.end
                self.activeSavedSectionId = last.id
            }
        }
    }

    private func removeSectionObserver() {
        if let sectionObserver, let owner = sectionObserverPlayer { owner.removeTimeObserver(sectionObserver) }
        sectionObserver = nil
        sectionObserverPlayer = nil
    }

    private func applySectionLoop() {
        removeSectionObserver()
        updateTransitionReserve()
        guard isSectionLooping, let range = repeatSection else {
            if isUsingAudioEngine { audioEnginePlayer.setLoop(nil) }
            refreshGapless()
            return
        }
        cancelCrossfade()
        transitionBuildTask?.cancel()
        transitionBuildTask = nil
        transitionBuildEntryId = nil
        if isUsingAudioEngine {
            gaplessEntryId = nil
            audioEnginePlayer.setLoop(range)
            let engineTime = audioEnginePlayer.currentTime
            position = engineTime.isFinite ? max(0, engineTime) : (position.isFinite ? max(0, position) : 0)
            if !isPlaying { pausedPlaybackPosition = position }
            updateDiagnostics()
            updateNowPlaying()
            return
        }
        guard player.currentItem != nil else { return }
        let end = CMTime(seconds: range.upperBound, preferredTimescale: 600)
        sectionObserverPlayer = player
        sectionObserver = player.addBoundaryTimeObserver(forTimes: [NSValue(time: end)], queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.loopSectionOnPlayer() }
        }
        if position >= range.upperBound { loopSectionOnPlayer() }
    }

    private func loopSectionOnPlayer() {
        guard isSectionLooping, let range = repeatSection, !isUsingAudioEngine else { return }
        position = range.lowerBound
        if !isPlaying { pausedPlaybackPosition = position }
        let start = CMTime(seconds: range.lowerBound, preferredTimescale: 600)
        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
    }

    private func restartSectionAfterTrackEnd() -> Bool {
        guard isSectionLooping, let range = repeatSection else { return false }
        ensureAudioSessionActive()
        if isUsingAudioEngine {
            audioEnginePlayer.seek(to: range.lowerBound)
            position = range.lowerBound
            audioEnginePlayer.play()
            isPlaying = audioEnginePlayer.isPlaying
            updateNowPlaying()
        } else {
            loopSectionOnPlayer()
            player.play()
        }
        return true
    }

    func isManuallyQueued(_ song: Song) -> Bool {
        queueState.isManual(song)
    }

    private func inferredPlaybackOrigin(
        for songs: [Song],
        start: Int,
        source: PlaybackSource?
    ) -> PlaybackOriginSnapshot {
        let selected = songs[start]
        var kind: PlaybackOriginKind = .unknown
        var originID: String?
        var playlistID: String?
        var artistID = selected.artistId
        var albumID = selected.albumId
        var ownership: AutomaticQueueOwnershipPolicy = songs.count > 1 ? .playlistContinuation : .anchoredContextual
        var metadata = PlaybackOriginSnapshot.trackMetadata(for: selected)

        if let source {
            metadata["originTitle"] = source.title
            metadata["originIcon"] = source.icon
            switch source {
            case let .route(_, _, route):
                switch route {
                case let .collection(browseId, _):
                    kind = .album
                    originID = browseId
                    albumID = browseId
                case let .artist(browseId):
                    kind = .artist
                    originID = browseId
                    artistID = browseId
                case let .playlist(id):
                    kind = .playlist
                    originID = id
                    playlistID = id
                case .radio:
                    kind = .radio
                    ownership = .radioContinuation
                case let .radioStation(station):
                    kind = .radio
                    originID = station.id
                    ownership = .radioContinuation
                case let .concerts(_, artistId):
                    kind = .artist
                    artistID = artistId ?? artistID
                    originID = artistId
                case let .artistSongs(_, browseId, artistBrowseId):
                    kind = .artist
                    originID = browseId
                    artistID = artistBrowseId ?? browseId
                case let .shelf(browseId, _):
                    kind = .discover
                    originID = browseId
                }
            case let .library(_, _, destination):
                switch destination {
                case .likedSongs:
                    kind = .favorites
                case let .automaticCollection(collection):
                    switch collection.type {
                    case .rediscover, .forgottenFavorites: kind = .rediscover
                    case .recentlyAdded, .recentlyDiscovered: kind = .recentlyPlayed
                    default: kind = .quickPicks
                    }
                    originID = collection.id
                case let .playlist(id):
                    kind = .playlist
                    originID = id
                    playlistID = id
                case let .localCollection(title, _, _):
                    kind = .playlist
                    originID = title
                    playlistID = title
                case .collections, .imported:
                    kind = .library
                }
            case .dj:
                kind = .dj
                ownership = .djDirected
            case let .label(_, icon):
                switch icon {
                case "magnifyingglass": kind = .search
                case "waveform": kind = .siri
                case "heart.fill": kind = .favorites
                case "clock": kind = .recentlyPlayed
                case "clock.arrow.circlepath": kind = .rediscover
                case "house.fill": kind = .home
                case "square.stack", "sparkles.rectangle.stack": kind = .quickPicks
                case "arrow.down.circle", "square.and.arrow.down": kind = .library
                case InternalSymbol.musicSparkles.name, "sparkles", "dial.medium": kind = .discover
                case InternalSymbol.social.name, "person.3.fill", "bubble.left.and.bubble.right": kind = .sharedPlaylist
                case "dot.radiowaves.left.and.right": kind = .radio
                case "music.microphone": kind = .artist
                case "square.2.layers.3d", "arrow.triangle.2.circlepath": kind = .external
                default: kind = .unknown
                }
                if kind == .radio { ownership = .radioContinuation }
            }
        }

        return PlaybackOriginSnapshot(
            kind: kind,
            selectedTrackID: selected.videoId,
            originID: originID,
            artistID: artistID,
            albumID: albumID,
            playlistID: playlistID,
            isUserInitiated: true,
            metadata: metadata,
            queueOwnershipPolicy: ownership,
            recommendationPolicy: kind == .dj ? "dj" : nil
        )
    }

    func play(
        _ songs: [Song],
        from start: Int = 0,
        source: PlaybackSource? = nil,
        playbackOrigin explicitOrigin: PlaybackOriginSnapshot? = nil
    ) {
        guard !advertisementPlaybackActive else { return }
        guard songs.indices.contains(start) else { return }
        publishedPlaybackSinceLaunch = true
        playbackSource = source
        // Hands the playback origin to the local intelligence runtime so a song
        // picked in Search anchors the session instead of unrelated history.
        MusicIntelligenceRuntime.shared.notePlaybackStarted(song: songs[start], source: source)
        let replacedSearchSessionID = playbackOriginSnapshot?.isAnchoredSearchSession == true
            ? playbackOriginSnapshot?.sessionID
            : nil
        let origin = explicitOrigin ?? inferredPlaybackOrigin(for: songs, start: start, source: source)
        playbackOriginSnapshot = origin
        recommendationAnchorSong = songs[start]
        cancelCrossfade()
        cancelRadioTask()
        radioPrefetchAttemptedEntryId = nil
        afterPlaylistGeneration = UUID()
        afterPlaylistRun = songs.count > 1
            ? AfterPlaylistRun(songs: songs, generation: afterPlaylistGeneration)
            : nil
        pendingManualSelectionNote = true
        let preservedManualSongs: [Song]
        if origin.isAnchoredSearchSession {
            let replacementIDs = Set(songs.map(\.videoId))
            preservedManualSongs = queueState.entries
                .dropFirst(min(queueState.index + 1, queueState.entries.count))
                .filter { $0.isManual && !replacementIDs.contains($0.song.videoId) }
                .map(\.song)
        } else {
            preservedManualSongs = []
            Task { await UserMusicRecommendationManager.shared.clearSearchPlaybackSession(expectedSessionID: replacedSearchSessionID) }
        }
        if let playing = current, playing.videoId != songs[start].videoId {
            noteTrackLeftForStreamCache()
        }
        queueState.replace(songs, start: start)
        for song in preservedManualSongs {
            queueState.append(song)
        }
        cancelSearchPrewarm(except: songs[start].videoId)
        load()
        if songs.count == 1 { extendWithRadio() }
        applyDefaultSleepTimerIfNeeded()
    }

    private func applyDefaultSleepTimerIfNeeded() {
        let minutes = UserDefaults.standard.integer(forKey: "player.defaultSleepMinutes")
        guard minutes > 0, sleepAt == nil, !sleepAtSongEnd else { return }
        sleep(inMinutes: minutes)
        recordPlaybackEvent(
            .sleepTimerApplied,
            song: current,
            message: "Default sleep timer started (\(minutes) min)",
            detail: "Settings › Playback › Default sleep timer"
        )
    }

    /// Songs that will play after the current queue (playlist) finishes. These
    /// are the autoplay picks that are not part of the started queue.
    var afterQueueSongs: [Song] {
        guard let run = afterPlaylistRun, current != nil else { return [] }
        let runIds = Set(run.songs.map(\.videoId))
        return queueState.entries
            .dropFirst(min(queueState.index + 1, queueState.entries.count))
            .filter { !$0.isManual && !runIds.contains($0.song.videoId) }
            .map(\.song)
    }

    /// Asks autoplay for the songs that will follow the current queue so the
    /// Queue view can show them before the queue ends.
    func prepareAfterQueue() {
        guard current != nil, autoplay, afterPlaylistMode != .repeatPlaylist,
              !isPreparingAfterQueue, radioTask == nil, afterQueueSongs.isEmpty else { return }
        extendWithRadio()
    }

    func playNext(_ song: Song) {
        guard current != nil else { return play([song]) }
        queueState.playNext(song)
        queueChanged()
        MusicIntelligenceRuntime.shared.noteQueued(song, next: true)
        Task { await UserMusicRecommendationManager.shared.recordPreference(for: song, event: .queueModified) }
    }

    func addToQueue(_ song: Song) {
        guard current != nil else { return play([song]) }
        queueState.append(song)
        queueChanged()
        MusicIntelligenceRuntime.shared.noteQueued(song, next: false)
        Task { await UserMusicRecommendationManager.shared.recordPreference(for: song, event: .queueModified) }
    }

    func addToQueue(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        guard current != nil else { return play(songs) }
        for song in songs {
            queueState.append(song)
        }
        queueChanged()
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        cancelCrossfade()
        clearPendingRadioAdvance()
        recordSkipIfEarly()
        noteTrackLeftForStreamCache()
        if let cur = current { recordQueueHistory(cur) }
        recordPlaybackEvent(.queueTransition, song: current, message: "Jumped to track \(i + 1) of \(queue.count)", detail: queue[i].title)
        if let run = afterPlaylistRun, !run.songs.contains(where: { $0.videoId == queue[i].videoId }) {
            afterPlaylistRun = nil
        }
        pendingManualSelectionNote = true
        queueState.jump(to: i)
        load()
        saveSession()
    }

    func remove(at offsets: IndexSet) {
        guard !offsets.isEmpty, index + 1 < queue.count else { return }
        saveUndoSnapshot()
        queueState.removeUpcoming(at: offsets)
        queueChanged()
    }

    func move(from source: IndexSet, to destination: Int) {
        guard index + 1 < queue.count else { return }
        saveUndoSnapshot()
        queueState.moveUpcoming(from: source, to: destination)
        queueChanged()
    }

    func clearUpcoming() {
        guard index + 1 < queue.count else { return }
        saveUndoSnapshot()
        queueState.clearUpcoming()
        queueChanged()
    }

    @discardableResult
    func replaceUpcomingWithRadio(_ songs: [Song], preservingManualIds manualIds: Set<String> = []) -> Int {
        guard current != nil else { return 0 }
        cancelRadioTask()
        radioPrefetchAttemptedEntryId = nil
        saveUndoSnapshot()
        let added = queueState.replaceUpcoming(songs, manualIds: manualIds)
        queueChanged()
        return added
    }

    @discardableResult
    func appendAutomatic(_ songs: [Song]) -> Int {
        guard current != nil else { return 0 }
        let added = queueState.appendAutoplay(songs)
        if added > 0 { queueChanged() }
        return added
    }

    func undoQueueChange() {
        guard let snapshot = queueUndoSnapshot else { return }
        let playingId = queueState.currentEntry?.id
        queueUndoSnapshot = nil
        canUndoQueue = false
        queueState = snapshot
        if queueState.currentEntry?.id != playingId {
            load()
        } else {
            queueChanged()
        }
    }

    private func deactivateSmartShufflePlaybackOrigin() {
        guard var origin = playbackOriginSnapshot, origin.kind == .smartShuffle else { return }
        let baseKind = origin.metadata["baseOriginKind"].flatMap(PlaybackOriginKind.init(rawValue:))
        origin.kind = baseKind.map { $0 == .smartShuffle ? .unknown : $0 } ?? .unknown
        origin.queueOwnershipPolicy = .playlistContinuation
        origin.recommendationPolicy = nil
        origin.timestamp = Date()
        playbackOriginSnapshot = origin
    }

    func selectShuffleMode(_ mode: ShuffleMode, enable: Bool = true) {
        guard let currentSong = current else { return }
        let effective = FeatureFlags.isEnabled(FeatureFlags.smartShuffle) ? mode : .standard
        let changed = shuffleMode != effective
        if changed { shuffleMode = effective }
        if enable, effective == .intelligent, changed || playbackOriginSnapshot?.kind != .smartShuffle {
            cancelRadioTask()
            afterPlaylistGeneration = UUID()
            let replacedSearchSessionID = playbackOriginSnapshot?.isAnchoredSearchSession == true
                ? playbackOriginSnapshot?.sessionID
                : nil
            var origin = playbackOriginSnapshot ?? PlaybackOriginSnapshot(kind: .smartShuffle)
            if origin.metadata["baseOriginKind"] == nil {
                origin.metadata["baseOriginKind"] = origin.kind.rawValue
            }
            origin.kind = .smartShuffle
            origin.selectedTrackID = currentSong.videoId
            origin.sessionID = UUID()
            origin.timestamp = Date()
            origin.isUserInitiated = true
            origin.recommendationPolicy = "intelligentShuffle"
            playbackOriginSnapshot = origin
            recommendationAnchorSong = currentSong
            Task { await UserMusicRecommendationManager.shared.clearSearchPlaybackSession(expectedSessionID: replacedSearchSessionID) }
        }
        if enable {
            if !shuffled {
                toggleShuffle()
            } else if !changed {
                reshuffleUpcoming()
            }
        }
    }

    func toggleShuffle() {
        guard current != nil else { return }
        if !queueState.isShuffled,
           FeatureFlags.isEnabled(FeatureFlags.smartShuffle),
           shuffleMode == .intelligent,
           let order = intelligentShuffleOrder {
            queueState.shuffleUpcoming(ordered: order(automaticUpcoming, current))
        } else {
            queueState.toggleShuffle()
        }
        queueChanged()
    }

    func reshuffleUpcoming() {
        guard current != nil, queueState.isShuffled else { return }
        if FeatureFlags.isEnabled(FeatureFlags.smartShuffle),
           shuffleMode == .intelligent,
           let order = intelligentShuffleOrder {
            queueState.shuffleUpcoming(ordered: order(automaticUpcoming, current))
        } else {
            queueState.shuffleUpcoming(ordered: automaticUpcoming.shuffled())
        }
        queueChanged()
    }

    private var automaticUpcoming: [Song] {
        let playingId = queueState.currentEntry?.id
        let index = queueState.index
        return queueState.entries.enumerated().compactMap { offset, entry in
            if entry.id == playingId { return nil }
            if offset > index && entry.isManual { return nil }
            return entry.song
        }
    }

    private func trackListening(at seconds: Double) {
        guard let song = current else { return }
        if var tracker = listenTracker, tracker.song.videoId == song.videoId {
            let delta = seconds - tracker.lastTick
            if isPlaying, delta > 0, delta <= 2.5 {
                tracker.listened += delta / Double(max(speed, 0.5))
            }
            tracker.lastTick = seconds
            listenTracker = tracker
        } else {
            finishListening(.replaced)
            guard isPlaying else { return }
            let repeatReplay = lastEndedListen.map {
                $0.videoId == song.videoId && Date().timeIntervalSince($0.endedAt) < 240
            } ?? false
            listenTracker = ListenTracker(
                song: song,
                startedAt: Date(),
                startPosition: seconds,
                lastTick: seconds,
                wasShuffled: shuffled,
                isOffline: library.offline(song.videoId) != nil,
                isRepeatReplay: repeatReplay
            )
        }
    }

    private func finishListening(_ reason: ListeningSession.EndReason) {
        guard let tracker = listenTracker else { return }
        listenTracker = nil
        guard tracker.listened >= 1, library.isRecordingHistory else { return }
        let trackMs = tracker.song.videoId == current?.videoId && duration > 0
            ? Int64(duration * 1000)
            : tracker.song.durationMs
        ListeningEventBus.shared.publish(.session(ListeningSession(
            song: tracker.song,
            startedAt: tracker.startedAt,
            listenedMs: Int64(tracker.listened * 1000),
            trackDurationMs: trackMs,
            startPositionMs: Int64(tracker.startPosition * 1000),
            endReason: reason,
            wasShuffled: tracker.wasShuffled,
            isOffline: tracker.isOffline,
            seekForwardCount: tracker.seekForwardCount > 0 ? tracker.seekForwardCount : nil,
            seekBackCount: tracker.seekBackCount > 0 ? tracker.seekBackCount : nil,
            pauseCount: tracker.pauseCount > 0 ? tracker.pauseCount : nil,
            playbackSpeed: speed == 1 ? nil : Double(speed),
            isRepeatReplay: tracker.isRepeatReplay ? true : nil
        )))
        lastEndedListen = (tracker.song.videoId, Date())
    }

    func flushListeningSessionIfIdle() {
        guard !isPlaying else { return }
        finishListening(.stopped)
    }

    private var pendingRestoreSeek: Double?

    private var lastSessionSaveAt: Date?

    func saveSession() {
        guard !queueState.isEmpty else { return }
        lastSessionSaveAt = Date()
        let state = PlaybackSessionState(
            queue: queue,
            index: index,
            position: position,
            shuffled: shuffled,
            repeatMode: repeatMode.rawValue,
            queueState: queueState,
            duration: duration,
            wasPlaying: isPlaying,
            ended: playbackSessionEnded,
            playbackOrigin: playbackOriginSnapshot,
            recommendationAnchorTrackID: recommendationAnchorSong?.videoId
        )
        library.saveSession(state)
        let defaults = UserDefaults.standard
        if let source = playbackSource, source != .dj, !source.title.isEmpty {
            defaults.set(source.title, forKey: Self.sessionSourceTitleKey)
            defaults.set(source.icon, forKey: Self.sessionSourceIconKey)
        } else {
            defaults.removeObject(forKey: Self.sessionSourceTitleKey)
            defaults.removeObject(forKey: Self.sessionSourceIconKey)
        }
    }

    private static let sessionSourceTitleKey = "player.session.sourceTitle"
    private static let sessionSourceIconKey = "player.session.sourceIcon"

    struct PlaybackSnapshot: Sendable {
        let queueState: QueueState
        let repeatMode: RepeatMode
        let position: Double
        let wasPlaying: Bool
        let playbackOrigin: PlaybackOriginSnapshot?
        let recommendationAnchorTrackID: String?
    }

    func snapshotPlaybackState() -> PlaybackSnapshot? {
        guard !queueState.isEmpty, queueState.current != nil else { return nil }
        return PlaybackSnapshot(
            queueState: queueState,
            repeatMode: repeatMode,
            position: max(0, precisePosition),
            wasPlaying: isPlaying || playbackIntent,
            playbackOrigin: playbackOriginSnapshot,
            recommendationAnchorTrackID: recommendationAnchorSong?.videoId
        )
    }

    func restorePlaybackState(_ snapshot: PlaybackSnapshot?) {
        cancelCrossfade()
        cancelRadioTask()
        radioPrefetchAttemptedEntryId = nil

        guard let snapshot, !snapshot.queueState.isEmpty, snapshot.queueState.current != nil else {
            loadTask?.cancel()
            cancelStreamPrefetch()
            prefetchAttemptedVideoId = nil
            stallRecoveryTask?.cancel()
            stallRecoveryTask = nil
            endLoadBackgroundTask()
            finishListening(.stopped)
            playbackIntent = false
            audioEnginePlayer.stop()
            isUsingAudioEngine = false
            player.pause()
            player.replaceCurrentItem(with: nil)
            resourceLoader = nil
            queueState = QueueState()
            playbackOriginSnapshot = nil
            recommendationAnchorSong = nil
            isPlaying = false
            isBuffering = false
            position = 0
            duration = 0
            durationSource = .none
            syncNowPlayingState()
            return
        }

        let previousVideoId = current?.videoId
        queueState = snapshot.queueState
        repeatMode = snapshot.repeatMode
        playbackOriginSnapshot = snapshot.playbackOrigin
        recommendationAnchorSong = snapshot.recommendationAnchorTrackID.flatMap { id in
            if let queued = queueState.songs.first(where: { $0.videoId == id }) { return queued }
            guard let origin = snapshot.playbackOrigin,
                  origin.selectedTrackID == id,
                  let title = origin.metadata["selectedTrackTitle"],
                  let artist = origin.metadata["selectedTrackArtist"]
            else { return nil }
            return Song(
                videoId: id,
                title: title,
                artist: artist,
                durationText: origin.metadata["selectedTrackDuration"],
                artistId: origin.artistID,
                albumId: origin.albumID,
                albumName: origin.metadata["selectedTrackAlbum"],
                isExplicit: origin.metadata["selectedTrackExplicit"].map { $0 == "1" },
                genre: origin.metadata["selectedTrackGenre"]
            )
        }

        var restoredPosition = max(0, snapshot.position)
        if let song = queueState.current {
            let catalogDuration = Double(song.durationMs) / 1000
            if catalogDuration > 0 {
                if restoredPosition >= catalogDuration - 1 {
                    restoredPosition = 0
                } else {
                    restoredPosition = min(restoredPosition, max(0, catalogDuration - 2))
                }
            }
        }

        if previousVideoId == snapshot.queueState.current?.videoId,
           isUsingAudioEngine || player.currentItem != nil {
            if abs(precisePosition - restoredPosition) > 1.0 {
                seek(to: restoredPosition, countAsUserAction: false)
            }
            if snapshot.wasPlaying, !isPlaying {
                toggle()
            } else if !snapshot.wasPlaying, isPlaying {
                pause()
            }
            queueChanged()
        } else {
            load(autoplay: snapshot.wasPlaying, seekTo: restoredPosition)
            saveSession()
        }
    }

    func restoreSession() {
        guard let state = library.loadSession(),
              !state.ended,
              !state.queue.isEmpty,
              state.queue.indices.contains(state.index) else { return }
        cancelCrossfade()
        if playbackSource == nil, let title = UserDefaults.standard.string(forKey: Self.sessionSourceTitleKey) {
            playbackSource = .named(
                title,
                icon: UserDefaults.standard.string(forKey: Self.sessionSourceIconKey) ?? "music.note.list"
            )
        }
        queueState = state.restoredQueue
        playbackOriginSnapshot = state.playbackOrigin
        recommendationAnchorSong = state.recommendationAnchorTrackID.flatMap { id in
            if let queued = queueState.songs.first(where: { $0.videoId == id }) { return queued }
            guard let origin = state.playbackOrigin,
                  origin.selectedTrackID == id,
                  let title = origin.metadata["selectedTrackTitle"],
                  let artist = origin.metadata["selectedTrackArtist"]
            else { return nil }
            return Song(
                videoId: id,
                title: title,
                artist: artist,
                durationText: origin.metadata["selectedTrackDuration"],
                artistId: origin.artistID,
                albumId: origin.albumID,
                albumName: origin.metadata["selectedTrackAlbum"],
                isExplicit: origin.metadata["selectedTrackExplicit"].map { $0 == "1" },
                genre: origin.metadata["selectedTrackGenre"]
            )
        }
        if let mode = RepeatMode(rawValue: state.repeatMode) {
            repeatMode = mode
        }
        var restoredPosition = max(0, state.position)
        if let song = queueState.current {
            let catalogDuration = Double(song.durationMs) / 1000
            if catalogDuration > 0 {
                if restoredPosition >= catalogDuration - 1 {
                    restoredPosition = 0
                } else {
                    restoredPosition = min(restoredPosition, max(0, catalogDuration - 2))
                }
            }
        }
        load(autoplay: false, seekTo: restoredPosition)
    }

    private func queueChanged() {
        if !isAtQueueEnd { radioPrefetchAttemptedEntryId = nil }
        cancelCrossfadeIfTargetChanged()
        refreshGapless()
        if isPlaying, !isBuffering {
            scheduleNextStreamPrefetch(afterDelay: .seconds(2))
            refreshStreamCachePrewarm(afterDelay: .seconds(2))
        }
        saveSession()
    }

    private func saveUndoSnapshot() {
        queueUndoSnapshot = queueState
        canUndoQueue = true
    }

    private func recordQueueHistory(_ song: Song) {
        queueHistory.append(song)
        if queueHistory.count > 50 {
            queueHistory.removeFirst(queueHistory.count - 50)
        }
    }

    private func recordSkipIfEarly() {
        guard let song = current, !countedPlay, position > 0 else { return }
        let isUnder30s = position < 30
        let isUnderHalf = duration <= 0 || position < duration * 0.5
        if isUnder30s && isUnderHalf {
            library.recordSkip(song, at: Int64(position * 1000))
        }
    }

    /// Counts a meaningful early skip of an auto-generated entry against the
    /// anchored search session. Near-complete plays are not negative feedback.
    /// Past the de-anchor threshold the session is abandoned: upcoming autoplay
    /// entries are dropped (manual ones preserved) and the queue continues with
    /// personalized recommendations.
    private func noteSearchSessionRejectionIfMeaningful(outgoingEntry: QueueState.Entry?) {
        guard FeatureFlags.isEnabled(FeatureFlags.adaptiveSearchSessions),
              playbackOriginSnapshot?.isAnchoredSearchSession == true,
              let entry = outgoingEntry, !entry.isManual else { return }
        let meaningful = duration > 0 ? position < duration * 0.55 : position < 30
        guard meaningful else { return }
        let sessionID = playbackOriginSnapshot?.sessionID
        Task { [weak self] in
            let rejections = await UserMusicRecommendationManager.shared
                .noteSearchSessionRecommendationSkip(sessionID: sessionID)
            guard let self, rejections >= UserMusicRecommendationManager.searchSessionDeAnchorThreshold else { return }
            self.deAnchorSearchSession(expectedSessionID: sessionID)
        }
    }

    private func deAnchorSearchSession(expectedSessionID: UUID?) {
        guard var origin = playbackOriginSnapshot,
              origin.isAnchoredSearchSession,
              expectedSessionID == nil || origin.sessionID == expectedSessionID else { return }
        origin.queueOwnershipPolicy = .playlistContinuation
        origin.recommendationPolicy = nil
        playbackOriginSnapshot = origin
        recommendationAnchorSong = nil
        queueState.removeUpcomingAutoplay()
        queueChanged()
        recordPlaybackEvent(
            .queueTransition,
            song: current,
            message: "Recommendations adapted to your taste",
            detail: "Repeated early skips ended the search-anchored session"
        )
        Task { await UserMusicRecommendationManager.shared.clearSearchPlaybackSession(expectedSessionID: origin.sessionID) }
        extendWithRadio()
        saveSession()
    }

    func toggle() {
        guard !advertisementPlaybackActive else { return }
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func resume() {
        guard !advertisementPlaybackActive, !isPlaying else { return }
        if let sleepAt, sleepAt.timeIntervalSinceNow <= 0 { sleep(inMinutes: nil) }
        if radioSuspended {
            radioSuspended = false
            load(seekTo: position > 1 ? position : nil)
            return
        }
        ensureAudioSessionActive()
        playbackIntent = true
        publishedPlaybackSinceLaunch = true
        // While paused the live player position cannot drift, so it is the
        // authoritative resume point. pausedPlaybackPosition is only a
        // fallback for when the item was reloaded underneath us (its clock
        // reset to ~0 while the bookmark still holds the real position).
        var livePosition: Double?
        if isUsingAudioEngine {
            let engineTime = audioEnginePlayer.currentTime
            livePosition = engineTime.isFinite ? engineTime : nil
        } else if player.currentItem != nil {
            let itemTime = player.currentTime().seconds
            livePosition = itemTime.isFinite ? itemTime : nil
        }
        let bookmarked = pausedPlaybackPosition ?? position
        let resumePosition: Double
        if let live = livePosition, live > 1 || bookmarked <= 1 {
            resumePosition = max(0, live)
        } else {
            resumePosition = max(0, bookmarked)
        }
        if isUsingAudioEngine {
            if abs(audioEnginePlayer.currentTime - resumePosition) > 0.75 {
                position = resumePosition
                audioEnginePlayer.seek(to: resumePosition)
            }
            audioEnginePlayer.play()
            isPlaying = audioEnginePlayer.isPlaying
            if isPlaying { pausedPlaybackPosition = nil }
            syncNowPlayingState()
        } else if player.currentItem == nil {
            load(seekTo: resumePosition > 1 ? resumePosition : nil)
        } else if player.currentItem?.status == .failed || streamNeedsReload {
            load(seekTo: resumePosition)
        } else {
            playStream(resumePosition: resumePosition)
        }
    }

    private func playStream(resumePosition: Double?) {
        guard let target = resumePosition, target > 0 else {
            player.play()
            return
        }
        let itemTime = player.currentTime().seconds
        guard !itemTime.isFinite || abs(itemTime - target) > 0.75 else {
            player.play()
            return
        }
        position = target
        let time = CMTime(seconds: target, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self,
                      self.playbackIntent,
                      !self.isUsingAudioEngine,
                      self.player.currentItem != nil else { return }
                self.position = target
                self.ensureAudioSessionActive()
                self.player.play()
                self.syncNowPlayingState()
            }
        }
    }

    func pause() {
        guard !advertisementPlaybackActive else { return }
        playbackIntent = false
        if isPlaying, var tracker = listenTracker {
            tracker.pauseCount += 1
            listenTracker = tracker
        }
        pausePlayers()
    }

    /// Pauses playback for DJ narration without recording a user pause or
    /// clearing the play intent — resume() brings the song right back.
    func pauseForDJVoice() {
        pausePreservingIntent()
    }

    func prepareForRadio() {
        guard !RadioPlaybackManager.shared.isActive else { return }
        let usedEngine = isUsingAudioEngine
        let hadTrack = current != nil
        pause()
        if usedEngine {
            audioEnginePlayer.stop()
        }
        if hadTrack { radioSuspended = true }
    }

    private func pausePreservingIntent() {
        pausePlayers()
    }

    private func pausePlayers() {
        cancelCrossfade()
        clearPendingRadioAdvance()
        Task { await BackgroundWorkCoordinator.shared.setPlaybackState(active: false, starting: false) }
        if isUsingAudioEngine {
            audioEnginePlayer.pause()
        } else {
            player.pause()
        }
        position = precisePosition
        pausedPlaybackPosition = position
        isPlaying = false
        syncNowPlayingState()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, !self.isPlaying else { return }
            self.syncNowPlayingState()
        }
        saveSession()
    }

    func next() {
        guard !advertisementPlaybackActive else { return }
        cancelCrossfade()
        clearPendingRadioAdvance()
        guard Date() >= churnSuppressedUntil else { return }
        recordSkipIfEarly()
        noteTrackLeftForStreamCache()
        let outgoingEntry = queueState.currentEntry
        let outgoing = current
        noteSearchSessionRejectionIfMeaningful(outgoingEntry: outgoingEntry)
        if queueState.nextIndex(repeatMode: repeatMode) != nil {
            finishListening(.skippedNext)
            _ = queueState.advance(repeatMode: repeatMode)
            preferDownloadedAfterSkipStreakIfNeeded()
            if let outgoing { recordQueueHistory(outgoing) }
            recordPlaybackEvent(.queueTransition, song: outgoing, message: "Advanced to next track", detail: current.map { "now playing: \($0.title)" })
            load()
            saveSession()
        } else {
            radioPrefetchAttemptedEntryId = nil
            if continuePastQueueEnd() {
                saveSession()
            }
        }
    }

    func previous() {
        guard !advertisementPlaybackActive else { return }
        cancelCrossfade()
        clearPendingRadioAdvance()
        if position > 3 || index == 0 {
            seek(to: 0)
        } else {
            noteTrackLeftForStreamCache()
            let outgoing = current
            finishListening(.skippedPrevious)
            guard queueState.retreat() else { return seek(to: 0) }
            if let outgoing { recordQueueHistory(outgoing) }
            recordPlaybackEvent(.queueTransition, song: outgoing, message: "Went to previous track", detail: current.map { "now playing: \($0.title)" })
            load()
            saveSession()
        }
    }

    func seek(to seconds: Double) {
        guard !advertisementPlaybackActive else { return }
        seek(to: seconds, countAsUserAction: true)
    }

    private func seek(to seconds: Double, countAsUserAction: Bool) {
        guard seconds.isFinite else { return }
        cancelCrossfade()
        clearPendingRadioAdvance()
        var target = duration > 0 ? min(duration, max(0, seconds)) : max(0, seconds)
        if isSectionLooping, let range = repeatSection, target >= range.upperBound {
            target = range.lowerBound
        }
        if countAsUserAction, var tracker = listenTracker, tracker.song.videoId == current?.videoId {
            let prior = position
            if target < prior - 1.5 {
                tracker.seekBackCount += 1
                listenTracker = tracker
            } else if target > prior + 1.5 {
                tracker.seekForwardCount += 1
                listenTracker = tracker
            }
        }
        position = target
        if !isPlaying { pausedPlaybackPosition = target }
        if isUsingAudioEngine {
            audioEnginePlayer.seek(to: target)
            syncNowPlayingState()
        } else {
            let t = CMTime(seconds: target, preferredTimescale: 600)
            player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] _ in
                Task { @MainActor in self?.syncNowPlayingState() }
            }
        }
        saveSession()
    }

    private func beginLoadBackgroundTask() {
        endLoadBackgroundTask()
        loadBackgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "OpenTuneTrackTransition") { [weak self] in
            Task { @MainActor [weak self] in
                self?.endLoadBackgroundTask()
            }
        }
    }

    private func endLoadBackgroundTask() {
        if loadBackgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(loadBackgroundTaskID)
            loadBackgroundTaskID = .invalid
        }
    }

    private func scheduleNextStreamPrefetch(afterDelay delay: Duration = .zero) {
        scheduleNextStreamPreload(afterDelay: delay)
        guard let nextSong = upNext.first else {
            cancelStreamPrefetch()
            prefetchAttemptedVideoId = nil
            return
        }
        guard !nextSong.isLocalTrack, !nextSong.videoId.isEmpty, library.offline(nextSong.videoId) == nil else {
            cancelStreamPrefetch()
            prefetchAttemptedVideoId = nil
            return
        }
        guard prefetchedVideoId != nextSong.videoId,
              prefetchingVideoId != nextSong.videoId,
              prefetchAttemptedVideoId != nextSong.videoId else { return }
        cancelStreamPrefetch()
        prefetchingVideoId = nextSong.videoId
        prefetchAttemptedVideoId = nextSong.videoId
        let videoId = nextSong.videoId
        prefetchTask = Task(priority: .utility) { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            let ready = await MusicRepository.prefetchStream(for: nextSong)
            guard let self, self.prefetchingVideoId == videoId else { return }
            self.prefetchTask = nil
            self.prefetchingVideoId = nil
            guard !Task.isCancelled, ready, self.upNext.first?.videoId == videoId else { return }
            self.prefetchedVideoId = videoId
        }
    }

    private func cancelStreamPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchingVideoId = nil
    }

    // MARK: Temporary stream cache

    /// Keeps the next five non-downloaded queue songs fully cached on disk so
    /// skips start without a wait. Downloads run one at a time, nearest song
    /// first, so the currently playing stream keeps its bandwidth.
    private func refreshStreamCachePrewarm(afterDelay delay: Duration = .zero) {
        var targets: [Song] = []
        for song in queueState.entries.dropFirst(queueState.index + 1).map(\.song) {
            guard targets.count < 5 else { break }
            guard !song.isLocalTrack, !song.videoId.isEmpty,
                  library.offline(song.videoId) == nil,
                  !targets.contains(where: { $0.videoId == song.videoId }) else { continue }
            targets.append(song)
        }
        let key = targets.map(\.videoId).joined(separator: "|")
        guard key != streamPrewarmKey else { return }
        streamPrewarmKey = key
        streamPrewarmTask?.cancel()
        guard !targets.isEmpty else {
            streamPrewarmTask = nil
            return
        }
        streamPrewarmTask = Task(priority: .utility) {
            if delay > .zero { try? await Task.sleep(for: delay) }
            for song in targets {
                guard !Task.isCancelled else { return }
                await Self.cacheStream(for: song)
            }
        }
    }

    private func cancelSearchPrewarm(except videoId: String? = nil) {
        for (id, task) in searchPrewarmTasks where id != videoId {
            task.cancel()
            searchPrewarmTasks[id] = nil
        }
    }

    /// Starts caching the top search results as soon as they appear, so a search
    /// tap starts playing with little or no wait.
    func prewarmSearchResults(_ songs: [Song]) {
        var targets: [Song] = []
        for song in songs {
            guard !song.isLocalTrack, !song.videoId.isEmpty,
                  library.offline(song.videoId) == nil,
                  !targets.contains(where: { $0.videoId == song.videoId }) else { continue }
            targets.append(song)
            if targets.count >= 4 { break }
        }
        let wanted = Set(targets.map(\.videoId))
        for (videoId, task) in searchPrewarmTasks where !wanted.contains(videoId) {
            task.cancel()
            searchPrewarmTasks[videoId] = nil
        }
        for song in targets where searchPrewarmTasks[song.videoId] == nil {
            guard !StreamAudioCache.shared.isComplete(song.videoId) else { continue }
            let videoId = song.videoId
            searchPrewarmTasks[videoId] = Task(priority: .userInitiated) { [weak self] in
                await Self.warmSearchStream(for: song)
                self?.searchPrewarmTasks[videoId] = nil
            }
        }
    }

    private nonisolated static func warmSearchStream(for song: Song) async {
        guard !StreamAudioCache.shared.isComplete(song.videoId) else { return }
        guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
        guard let stream = try? await Innertube.shared.stream(song.videoId), !stream.isHLS else { return }
        await StreamAudioCache.shared.prefetch(
            videoId: song.videoId,
            url: stream.url,
            headers: stream.headers,
            contentLength: stream.contentLength,
            maxBytes: 1_048_576
        )
    }

    private nonisolated static func cacheStream(for song: Song) async {
        guard !StreamAudioCache.shared.isComplete(song.videoId) else { return }
        guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
        guard let stream = try? await Innertube.shared.stream(song.videoId), !stream.isHLS else { return }
        await StreamAudioCache.shared.prefetch(
            videoId: song.videoId,
            url: stream.url,
            headers: stream.headers,
            contentLength: stream.contentLength
        )
    }

    /// Marks the song being left. Songs that got a real listen stay in the
    /// temporary cache; quickly skipped songs are deleted five seconds later
    /// unless the listener returns to them.
    private func noteTrackLeftForStreamCache() {
        guard let song = current, !song.isLocalTrack, !song.videoId.isEmpty,
              library.offline(song.videoId) == nil else { return }
        let listened = position >= 15 || (duration > 0 && position >= duration * 0.3)
        if listened {
            quickSkipStreak = 0
            StreamAudioCache.shared.touch(song.videoId)
            return
        }
        quickSkipStreak += 1
        scheduleStreamCacheRemoval(afterSkipOf: song.videoId)
    }

    private func scheduleStreamCacheRemoval(afterSkipOf videoId: String) {
        skippedCacheCleanupTasks[videoId]?.cancel()
        skippedCacheCleanupTasks[videoId] = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.skippedCacheCleanupTasks.removeValue(forKey: videoId)
            let isCurrent = self.current?.videoId == videoId
            let isUpcoming = self.queueState.entries.dropFirst(self.queueState.index + 1).prefix(8)
                .contains { $0.song.videoId == videoId }
            guard !isCurrent, !isUpcoming else { return }
            StreamAudioCache.shared.remove(videoId)
        }
    }

    /// After five quick skips, prefer a downloaded song already in the queue so
    /// playback keeps going without a wait while the next five cache again.
    private func preferDownloadedAfterSkipStreakIfNeeded() {
        guard quickSkipStreak >= 5 else { return }
        let isInstant: (Song) -> Bool = { song in
            song.isLocalTrack || (self.library.isDownloaded(song) || self.library.offline(song.videoId) != nil)
        }
        let upcoming = queueState.entries.dropFirst(queueState.index + 1).prefix(10).map(\.song)
        guard let first = upcoming.first else { return }
        if isInstant(first) {
            quickSkipStreak = 0
            return
        }
        guard let candidate = upcoming.first(where: isInstant) else { return }
        queueState.playNext(candidate)
        quickSkipStreak = 0
        refreshStreamCachePrewarm()
    }

    private func scheduleNextStreamPreload(afterDelay delay: Duration = .zero) {
        let nextIndex = index + 1
        guard queueState.entries.indices.contains(nextIndex) else {
            discardPreloadedStream()
            return
        }
        let entry = queueState.entries[nextIndex]
        let song = entry.song
        guard !song.isLocalTrack, !song.videoId.isEmpty, library.offline(song.videoId) == nil else {
            discardPreloadedStream()
            return
        }
        if preloadedStream?.entryId == entry.id || preloadStreamEntryId == entry.id { return }
        discardPreloadedStream()
        preloadStreamEntryId = entry.id
        preloadStreamTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return nil }
            do {
                if delay > .zero {
                    try await Task.sleep(for: delay)
                    guard !Task.isCancelled, self.preloadStreamEntryId == entry.id else { return nil }
                }
                let prepared = try await self.prepareItem(for: song)
                guard !Task.isCancelled,
                      self.preloadStreamEntryId == entry.id else { return nil }
                let warmPlayer = AVPlayer(playerItem: prepared.item)
                warmPlayer.automaticallyWaitsToMinimizeStalling = true
                warmPlayer.allowsExternalPlayback = false
                warmPlayer.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
                warmPlayer.defaultRate = self.speed
                warmPlayer.volume = 0
                prepared.item.audioTimePitchAlgorithm = self.pitchAlgorithm
                prepared.item.preferredForwardBufferDuration = 20
                for _ in 0..<120 {
                    if warmPlayer.status == .readyToPlay, prepared.item.status == .readyToPlay { break }
                    if warmPlayer.status == .failed || prepared.item.status == .failed { return nil }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard warmPlayer.status == .readyToPlay, prepared.item.status == .readyToPlay else { return nil }
                _ = await withCheckedContinuation { continuation in
                    warmPlayer.preroll(atRate: self.speed) { finished in
                        continuation.resume(returning: finished)
                    }
                }
                for _ in 0..<120 {
                    if prepared.item.isPlaybackLikelyToKeepUp { break }
                    if prepared.item.status == .failed { return nil }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard !Task.isCancelled,
                      self.preloadStreamEntryId == entry.id,
                      prepared.item.status == .readyToPlay else { return nil }
                let preloaded = PreloadedStream(entryId: entry.id, videoId: song.videoId, prepared: prepared, player: warmPlayer)
                self.preloadedStream = preloaded
                self.preloadStreamTask = nil
                return preloaded
            } catch {
                return nil
            }
        }
    }

    private func discardPreloadedStream() {
        preloadStreamTask?.cancel()
        preloadStreamTask = nil
        preloadStreamEntryId = nil
        if let preloadedStream {
            preloadedStream.player.pause()
            preloadedStream.player.replaceCurrentItem(with: nil)
        }
        preloadedStream = nil
    }

    private func preloadedOrPreparedItem(for song: Song, entryId: Int) async throws -> (prepared: PreparedItem, player: AVPlayer?) {
        if let ready = preloadedStream, ready.entryId == entryId, ready.videoId == song.videoId {
            preloadedStream = nil
            preloadStreamEntryId = nil
            preloadStreamTask = nil
            if preparedItemMatchesCleanDecision(ready.prepared, for: song) {
                return (ready.prepared, ready.player)
            }
            ready.player.pause()
            ready.player.replaceCurrentItem(with: nil)
        }
        if preloadStreamEntryId == entryId, let task = preloadStreamTask,
           let ready = await task.value,
           ready.entryId == entryId,
           ready.videoId == song.videoId {
            preloadedStream = nil
            preloadStreamEntryId = nil
            preloadStreamTask = nil
            if preparedItemMatchesCleanDecision(ready.prepared, for: song) {
                return (ready.prepared, ready.player)
            }
            ready.player.pause()
            ready.player.replaceCurrentItem(with: nil)
        }
        return (try await prepareItem(for: song), nil)
    }

    private func preparedItemMatchesCleanDecision(_ prepared: PreparedItem, for song: Song) -> Bool {
        let engine = CleanMusicEngine.shared
        guard engine.isActive else { return true }
        let offlineURL = library.offline(song.videoId)?.url
        guard let decision = engine.decision(for: song, offlineURL: offlineURL) else { return false }
        if case let .useProcessed(url) = decision.action {
            return (prepared.item.asset as? AVURLAsset)?.url == url
        }
        return true
    }

    private func canStartWithoutNetwork(_ song: Song) -> Bool {
        let offlineURL = library.offline(song.videoId)?.url
        if song.isLocalTrack || library.isDownloaded(song) || cleanPlaybackURL(for: song, offlineURL: offlineURL) != nil { return true }
        if StreamAudioCache.shared.isComplete(song.videoId) { return true }
        return !ConnectionStatusMonitor.shared.isOffline
    }


    func answerCleanMusicPrompt(playUnfiltered: Bool) {
        guard let prompt = cleanMusicPrompt else { return }
        guard current?.videoId == prompt.song.videoId else {
            cleanMusicPrompt = nil
            return
        }
        cleanMusicPrompt = nil
        if playUnfiltered {
            let offlineURL = library.offline(prompt.song.videoId)?.url
            CleanMusicEngine.shared.allowUnfilteredOnce(for: prompt.song, offlineURL: offlineURL)
            error = nil
            load(autoplay: true, seekTo: 0, resetRecovery: false)
        } else {
            handleCleanMusicSkippedSong(prompt.reason)
        }
    }

    func dismissCleanMusicPrompt() {
        cleanMusicPrompt = nil
        isBuffering = false
        syncNowPlayingState()
    }

    private func substituteCurrentSong(with replacement: Song) {
        guard queueState.replaceCurrentSong(with: replacement) else { return }
        recordPlaybackEvent(.queueTransition, song: replacement, message: "Substituted a verified clean version", detail: replacement.title)
        saveSession()
    }

    private func handleCleanMusicSkippedSong(_ reason: String) {
        recordPlaybackEvent(.streamLoadFailed, song: current, message: "Clean Music skipped unsupported track", detail: reason)
        guard queueState.nextIndex(repeatMode: repeatMode) != nil else {
            isPlaying = false
            isBuffering = false
            syncNowPlayingState()
            return
        }
        next()
    }

    private func cleanPlaybackURL(for song: Song, offlineURL: URL?) -> URL? {
        guard CleanMusicEngine.shared.isActive,
              let decision = CleanMusicEngine.shared.decision(for: song, offlineURL: offlineURL),
              case let .useProcessed(url) = decision.action,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func cleanPlaybackAnalysis(for song: Song, offlineURL: URL?) -> CleanMusicAnalysis? {
        CleanMusicEngine.shared.decision(for: song, offlineURL: offlineURL)?.analysis
    }

    private func cleanSafeUpcomingPlaybackURL(for song: Song, offlineURL: URL?, prepareIfMissing: Bool) -> URL? {
        let engine = CleanMusicEngine.shared
        guard engine.isActive else { return offlineURL }
        guard let decision = engine.decision(for: song, offlineURL: offlineURL) else {
            if prepareIfMissing {
                Task { [weak self] in
                    _ = await engine.prepareForPlayback(song, offlineURL: offlineURL, interactive: false)
                    await MainActor.run { self?.refreshGapless() }
                }
            }
            return nil
        }
        switch decision.action {
        case let .useProcessed(url):
            guard FileManager.default.fileExists(atPath: url.path) else {
                engine.invalidateDecision(for: song, offlineURL: offlineURL)
                if prepareIfMissing {
                    Task { [weak self] in
                        _ = await engine.prepareForPlayback(song, offlineURL: offlineURL, interactive: false)
                        await MainActor.run { self?.refreshGapless() }
                    }
                }
                return nil
            }
            return url
        case .unfiltered:
            return offlineURL
        case .substitute, .skip, .ask:
            return nil
        }
    }

    private func load(autoplay play: Bool = true, seekTo initialPosition: Double? = nil, resetRecovery: Bool = true) {
        guard let song = current else {
            loadPrepared(autoplay: play, seekTo: initialPosition, resetRecovery: resetRecovery)
            return
        }
        let cleanMusic = CleanMusicEngine.shared
        guard cleanMusic.isActive else {
            loadPrepared(autoplay: play, seekTo: initialPosition, resetRecovery: resetRecovery)
            return
        }
        let offlineURL = library.offline(song.videoId)?.url
        if let decision = cleanMusic.decision(for: song, offlineURL: offlineURL),
           case let .useProcessed(url) = decision.action,
           !FileManager.default.fileExists(atPath: url.path) {
            cleanMusic.invalidateDecision(for: song, offlineURL: offlineURL)
        }
        if cleanMusic.decision(for: song, offlineURL: offlineURL) == nil {
            if isPlaying {
                if isUsingAudioEngine { audioEnginePlayer.pause() } else { player.pause() }
                isPlaying = false
                syncNowPlayingState()
            }
            isBuffering = true
            loadTask?.cancel()
            loadTask = Task { [weak self] in
                guard let self, self.current?.videoId == song.videoId else { return }
                let decision = await cleanMusic.prepareForPlayback(song, offlineURL: offlineURL, interactive: true)
                guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
                switch decision.action {
                case .unfiltered, .useProcessed:
                    self.loadPrepared(autoplay: play, seekTo: initialPosition, resetRecovery: resetRecovery)
                case let .substitute(replacement):
                    self.substituteCurrentSong(with: replacement)
                    self.load(autoplay: play, seekTo: initialPosition, resetRecovery: resetRecovery)
                case let .skip(reason):
                    self.isBuffering = false
                    self.error = reason
                    self.handleCleanMusicSkippedSong(reason)
                case let .ask(reason):
                    self.isBuffering = false
                    self.error = reason
                    self.cleanMusicPrompt = CleanMusicUserPrompt(song: song, reason: reason)
                    self.syncNowPlayingState()
                }
            }
            return
        }
        switch cleanMusic.decision(for: song, offlineURL: offlineURL)?.action {
        case let .skip(reason):
            error = reason
            handleCleanMusicSkippedSong(reason)
        case let .ask(reason):
            error = reason
            cleanMusicPrompt = CleanMusicUserPrompt(song: song, reason: reason)
            syncNowPlayingState()
        case let .substitute(replacement):
            substituteCurrentSong(with: replacement)
            load(autoplay: play, seekTo: initialPosition, resetRecovery: resetRecovery)
        case .unfiltered, .useProcessed, nil:
            loadPrepared(autoplay: play, seekTo: initialPosition, resetRecovery: resetRecovery)
        }
    }

    private func loadPrepared(autoplay play: Bool = true, seekTo initialPosition: Double? = nil, resetRecovery: Bool = true) {
        RadioPlaybackManager.shared.stop()
        radioSuspended = false
        pausedPlaybackPosition = nil
        guard let song = current else { return }
        if !canStartWithoutNetwork(song) {
            offlineBlockedSong = song
            error = nil
            streamNeedsReload = false
            isBuffering = false
            if isPlaying || player.rate != 0 { pause() }
            isPlaying = false
            syncNowPlayingState()
            return
        }
        offlineBlockedSong = nil
        prefetchedVideoId = nil
        prefetchAttemptedVideoId = nil
        radioPrefetchAttemptedEntryId = nil
        skippedCacheCleanupTasks.removeValue(forKey: song.videoId)?.cancel()
        if listenTracker?.song.videoId != song.videoId || initialPosition == nil { finishListening(.replaced) }
        let noteManualSelectionFirst = pendingManualSelectionNote
        pendingManualSelectionNote = false
        let isAnchoredSearchSession = playbackOriginSnapshot?.isAnchoredSearchSession == true
        let recommendationSeed = isAnchoredSearchSession ? (recommendationAnchorSong ?? song) : song
        let afterPlaylistSongs = afterPlaylistRun?.songs
        let afterPlaylistContext = RecommendationContext(
            seedSong: recommendationSeed,
            playlistSongs: afterPlaylistSongs ?? [],
            excludedVideoIds: Set(queueState.songs.map(\.videoId))
        )
        Task.detached(priority: .utility) { [song, recommendationSeed, afterPlaylistSongs, afterPlaylistContext, noteManualSelectionFirst, isAnchoredSearchSession] in
            if noteManualSelectionFirst {
                await MusicRecommendationsSystem.shared.noteManualSelection()
            }
            await MusicRecommendationsSystem.shared.noteTrackStarted(
                song,
                playlist: afterPlaylistSongs,
                reanchor: !isAnchoredSearchSession
            )
            if !isAnchoredSearchSession {
                await MusicRecommendationsSystem.shared.prefetch(after: recommendationSeed, context: afterPlaylistContext, minimumReady: 10)
            }
        }
        cancelCrossfade()
        loadTask?.cancel()
        if prefetchingVideoId != song.videoId {
            cancelStreamPrefetch()
        }
        let currentEntryId = queueState.currentEntry?.id
        if preloadedStream?.videoId != song.videoId, preloadStreamEntryId != currentEntryId {
            discardPreloadedStream()
        }
        stallRecoveryTask?.cancel()
        stallRecoveryTask = nil
        endLoadBackgroundTask()
        if resetRecovery { streamRecoveryAttempts = 0 }
        streamNeedsReload = false
        currentISRC = nil
        playbackIntent = play
        playbackSessionEnded = false
        pendingRestoreSeek = (initialPosition ?? 0) > 0 ? initialPosition : nil
        Task { await BackgroundWorkCoordinator.shared.setPlaybackState(active: play, starting: play) }
        if play { AppPerformanceSystem.shared.audio.playbackStartRequested() }
        replayGainTask?.cancel()
        currentReplayGain = nil
        loudnessTask?.cancel()
        storedLoudness = nil
        albumLoudness = nil
        gaplessEntryId = nil
        gaplessRejectedEntryId = nil
        crossfadeRejectedEntryId = nil
        transitionBuildTask?.cancel()
        transitionBuildTask = nil
        transitionBuildEntryId = nil
        engineCrossfadeActive = false
        activeTransitionPlan = nil
        dropStreamTap()
        if sectionSongId != song.videoId {
            resetSectionState(for: song)
        } else {
            removeSectionObserver()
        }
        singTask?.cancel()
        singTask = nil
        cleanupEphemeralSingSource()
        singBypassed = false
        singStemsActive = false
        singState = .notSeparated
        currentLocalChannelCount = 2
        currentLocalIsLossless = false
        error = nil
        countedPlay = false
        position = max(0, initialPosition ?? 0)
        duration = 0
        durationSource = .none
        setDuration(Double(song.durationMs) / 1000, source: .catalog)
        isBuffering = true
        if play { ensureAudioSessionActive() }

        audioEnginePlayer.stop()
        isUsingAudioEngine = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        resourceLoader = nil
        isPlaying = false
        if videoSurface != nil { videoSurface = nil }
        syncNowPlayingState()
        loadLyrics(for: song)
        saveSession()

        if play,
           afterPlaylistMode.shouldExtendWithRecommendations(
               autoplay: autoplay,
               repeatMode: repeatMode,
               atQueueEnd: isAtQueueEnd,
               hasLivePlaylistRun: afterPlaylistRun != nil
           ),
           radioTask == nil,
           radioPrefetchAttemptedEntryId != queueState.currentEntry?.id {
            radioPrefetchAttemptedEntryId = queueState.currentEntry?.id
            extendWithRadio()
        }

        if song.isLocalTrack, let offline = library.offline(song.videoId), Self.isVideoFile(offline.url) {
            isUsingAudioEngine = false
            currentLocalChannelCount = 2
            currentLocalIsLossless = false
            let item = AVPlayerItem(url: offline.url)
            updateDiagnostics(
                codec: Self.inferLocalCodec(from: offline.url),
                bitrateKbps: Self.inferLocalBitrateKbps(url: offline.url, duration: duration),
                isHLS: false,
                isOffline: true,
                loudnessDb: offline.loudnessDb
            )
            applyNormalization()
            videoSurface = player
            start(item, playing: play, seekTo: initialPosition)
            return
        }

        let offlineRecord = library.offline(song.videoId)
        let offlineURL = offlineRecord?.url
        let cleanURL = cleanPlaybackURL(for: song, offlineURL: offlineURL)
        if offlineRecord != nil || cleanURL != nil {
            guard let playbackURL = cleanURL ?? offlineURL else { return }
            setLoudness(offlineRecord?.loudnessDb, replayGain: cachedReplayGain(playbackURL))
            do {
                updateTransitionReserve()
                isUsingAudioEngine = true
                applyNormalization()
                do {
                    try audioEnginePlayer.load(url: playbackURL, autoplay: play)
                } catch {
                    isUsingAudioEngine = false
                    throw error
                }
                let localFacts = Self.localAudioFacts(url: playbackURL)
                currentLocalChannelCount = localFacts.channels
                currentLocalIsLossless = localFacts.isLossless && cleanURL == nil
                refreshEffectsPipeline()
                syncEffects()
                readReplayGainIfNeeded(playbackURL, for: song.videoId)
                refreshLoudnessFacts()
                requestAnalysisForLocalTracks()
                if audioEnginePlayer.duration > 0 {
                    setDuration(audioEnginePlayer.duration, source: .media)
                }
                if let initialPosition, initialPosition > 0 {
                    audioEnginePlayer.seek(to: initialPosition)
                    position = initialPosition
                    pendingRestoreSeek = nil
                }
                if isSectionLooping { applySectionLoop() }
                isBuffering = false
                let nowPlayingLocal = play && audioEnginePlayer.isPlaying
                isPlaying = nowPlayingLocal
                Task { await BackgroundWorkCoordinator.shared.setPlaybackState(active: nowPlayingLocal, starting: false) }
                if nowPlayingLocal {
                    scheduleNextStreamPrefetch(afterDelay: .seconds(2))
                    Task {
                        await CleanMusicEngine.shared.playbackDidStart(
                            song: song,
                            offlineURL: offlineURL,
                            analysis: cleanPlaybackAnalysis(for: song, offlineURL: offlineURL),
                            censored: cleanURL != nil
                        )
                    }
                }
                updateDiagnostics(
                    codec: Self.inferLocalCodec(from: playbackURL),
                    bitrateKbps: Self.inferLocalBitrateKbps(url: playbackURL, duration: duration),
                    isHLS: false,
                    isOffline: true,
                    loudnessDb: offlineRecord?.loudnessDb
                )
                recordPlaybackEvent(.trackLoaded, song: song, message: cleanURL == nil ? "Local track loaded" : "Clean Music track loaded", detail: playbackURL.lastPathComponent)
                syncNowPlayingState()
                if cleanURL == nil {
                    Task { [weak self] in
                        guard let self else { return }
                        await self.activateCachedSingStems(for: song)
                        self.prepareSingInBackground(for: song)
                    }
                }
                return
            } catch {
                isUsingAudioEngine = false
                let localFacts = Self.localAudioFacts(url: playbackURL)
                currentLocalChannelCount = localFacts.channels
                currentLocalIsLossless = localFacts.isLossless && cleanURL == nil
                let item = AVPlayerItem(url: playbackURL)
                updateDiagnostics(
                    codec: Self.inferLocalCodec(from: playbackURL),
                    bitrateKbps: Self.inferLocalBitrateKbps(url: playbackURL, duration: duration),
                    isHLS: false,
                    isOffline: true,
                    loudnessDb: offlineRecord?.loudnessDb
                )
                applyNormalization()
                readReplayGainIfNeeded(playbackURL, for: song.videoId)
                refreshLoudnessFacts()
                start(item, playing: play, seekTo: initialPosition)
                return
            }
        }

        updateDiagnostics(codec: nil, bitrateKbps: nil, isHLS: false, isOffline: false, loudnessDb: nil)

        beginLoadBackgroundTask()
        loadTask = Task { [weak self] in
            defer { Task { @MainActor [weak self] in self?.endLoadBackgroundTask() } }
            var lastError: Error?
            for attempt in 0..<Self.streamLoadMaxAttempts {
                if attempt > 0 {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
                }
                do {
                    guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
                    let prepared: PreparedItem
                    let warmPlayer: AVPlayer?
                    if attempt == 0, let entryId = self.queueState.currentEntry?.id {
                        let loaded = try await self.preloadedOrPreparedItem(for: song, entryId: entryId)
                        prepared = loaded.prepared
                        warmPlayer = loaded.player
                    } else {
                        prepared = try await self.prepareItem(for: song, forceRefreshStream: true)
                        warmPlayer = nil
                    }
                    guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
                    self.startPrepared(prepared, warmPlayer: warmPlayer, playing: play, seekTo: initialPosition)
                    return
                } catch {
                    guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
                    lastError = error
                    self.recordPlaybackEvent(
                        .streamLoadFailed,
                        song: song,
                        message: "Stream lookup failed (attempt \(attempt + 1)/\(Self.streamLoadMaxAttempts))",
                        detail: "\(error)"
                    )
                    if !Self.isRetryableStreamError(error) { break }
                }
            }
            guard let self, self.current?.videoId == song.videoId else { return }
            self.isBuffering = false
            self.error = lastError.map { "\($0)" } ?? "Couldn't play this song"
            self.recordPlaybackEvent(
                .streamLoadExhausted,
                song: song,
                message: "Stream lookup failed after \(Self.streamLoadMaxAttempts) attempts",
                detail: lastError.map { "\($0)" }
            )
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard self.current?.videoId == song.videoId, self.index + 1 < self.queue.count else { return }
            self.consecutiveFailureSkips += 1
            guard self.consecutiveFailureSkips <= 2 else {
                self.consecutiveFailureSkips = 0
                self.isPlaying = false
                return
            }
            self.next()
        }
    }

    private func noteTrackStart() {
        let now = Date()
        recentTrackStarts.append(now)
        recentTrackStarts.removeAll { now.timeIntervalSince($0) > 8 }
        guard recentTrackStarts.count >= 6 else { return }
        recentTrackStarts.removeAll()
        churnSuppressedUntil = now.addingTimeInterval(5)
        playbackIntent = false
        pausePlayers()
        isPlaying = false
        isBuffering = false
        error = "Playback paused because the queue was changing too fast."
        recordPlaybackEvent(
            .unexpectedStop,
            song: current,
            message: "Paused after repeated fast track changes"
        )
        syncNowPlayingState()
    }

    private func startPrepared(_ prepared: PreparedItem, warmPlayer: AVPlayer?, playing: Bool, seekTo initialPosition: Double? = nil) {
        noteTrackStart()
        if let warmPlayer {
            if warmPlayer !== player {
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
            configureAVPlayer(warmPlayer)
        }
        resourceLoader = prepared.loader
        streamTap = prepared.tap
        streamTapFailed = prepared.tap == nil && prepared.tapAttempted
        setLoudness(prepared.loudnessDb, replayGain: prepared.replayGain)
        if let ms = prepared.durationMs { setDuration(Double(ms) / 1000, source: prepared.isOffline ? .catalog : .streamMetadata) }
        updateDiagnostics(
            codec: prepared.codec,
            bitrateKbps: prepared.bitrateKbps,
            isHLS: prepared.isHLS,
            isOffline: prepared.isOffline,
            loudnessDb: prepared.loudnessDb
        )
        refreshLoudnessFacts()
        start(prepared.item, playing: playing, seekTo: initialPosition, replacesCurrentItem: warmPlayer == nil)
    }

    private func start(_ item: AVPlayerItem, playing: Bool, seekTo initialPosition: Double? = nil, replacesCurrentItem: Bool = true) {
        consecutiveFailureSkips = 0
        item.audioTimePitchAlgorithm = pitchAlgorithm
        observe(item)
        if replacesCurrentItem || player.currentItem !== item {
            player.replaceCurrentItem(with: item)
        }
        applySpatializationToCurrentItem()
        let source = current.map { library.offline($0.videoId) != nil ? "Local track started (AVPlayer fallback)" : "Stream track started" } ?? "Track started"
        recordPlaybackEvent(.trackLoaded, song: current, message: source, detail: playing ? "playing" : "paused")
        if pendingRestoreSeek != nil {
            applyPendingRestoreSeekIfReady(for: item)
        } else if let initialPosition, initialPosition > 0 {
            let t = CMTime(seconds: initialPosition, preferredTimescale: 600)
            player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if playing, pendingRestoreSeek == nil {
            ensureAudioSessionActive()
            player.play()
        } else if !playing {
            isBuffering = false
        }
        ensureStreamTapIfNeeded()
        refreshEffectsPipeline()
        updateDiagnostics()
        if isSectionLooping { applySectionLoop() }
        if playing, let song = current {
            let offlineURL = library.offline(song.videoId)?.url
            let decision = CleanMusicEngine.shared.decision(for: song, offlineURL: offlineURL)
            let itemURL = (item.asset as? AVURLAsset)?.url
            let censored: Bool = {
                guard case let .useProcessed(url) = decision?.action else { return false }
                return url == itemURL
            }()
            Task {
                await CleanMusicEngine.shared.playbackDidStart(song: song, offlineURL: offlineURL, analysis: decision?.analysis, censored: censored)
            }
        }
    }

    private func setLoudness(_ db: Double?, replayGain: ReplayGainInfo? = nil) {
        currentLoudnessDb = db
        currentReplayGain = replayGain
        applyNormalization()
    }

    private var currentLoudnessMeasurement: LoudnessMeasurement? {
        LoudnessMeasurement.best([
            storedLoudness,
            currentReplayGain.map { LoudnessMeasurement(replayGain: $0) },
            currentLoudnessDb.map { LoudnessMeasurement(streamLoudnessDb: $0) },
        ])
    }

    private var currentAlbumLoudness: AlbumLoudness? {
        if let url = currentLocalURL, let tag = albumGainByURL[url] {
            let measurement = LoudnessMeasurement(replayGain: tag)
            return AlbumLoudness(lufs: measurement.lufs, peakDb: measurement.peakDb, trackCount: 0)
        }
        return albumLoudness
    }

    private func applyNormalization() {
        let processed = isUsingAudioEngine || streamTap != nil
        let gain = LoudnessGain.compute(
            settings: loudness,
            track: currentLoudnessMeasurement,
            album: currentAlbumLoudness,
            pipelineCanBoost: processed
        )
        if loudnessGain != gain { loudnessGain = gain }
        normalizationRamp?.cancel()
        normalizationRamp = nil
        if isUsingAudioEngine {
            baseVolume = 1
            audioEnginePlayer.setTrackGain(Float(gain.gainDb))
        } else if let streamTap {
            baseVolume = 1
            streamTap.relay.submit(tapParameters)
        } else {
            let target = Float(min(1, gain.linear))
            if player.rate > 0, baseVolume != target {
                let initial = baseVolume
                normalizationRamp = Task { [weak self] in
                    for step in 1...12 {
                        try? await Task.sleep(for: .milliseconds(20))
                        guard !Task.isCancelled, let self else { return }
                        self.baseVolume = initial + (target - initial) * Float(step) / 12
                        self.applyVolume()
                    }
                }
            } else {
                baseVolume = target
            }
        }
        applyVolume()
        updateDiagnostics()
    }

    private func incomingGain(
        for song: Song,
        loudnessDb: Double?,
        replayGain: ReplayGainInfo?,
        albumGain: ReplayGainInfo?,
        tap: StreamEffectsTap?
    ) async -> Float {
        let store = AudioAnalysisStore.shared
        let stored = await store.loudness(for: song.videoId)
        let track = LoudnessMeasurement.best([
            stored,
            replayGain.map { LoudnessMeasurement(replayGain: $0) },
            loudnessDb.map { LoudnessMeasurement(streamLoudnessDb: $0) },
        ])
        let storedAlbum: AlbumLoudness? = if let albumKey = AudioAnalysisCoordinator.albumKey(for: song) {
            await store.albumLoudness(albumKey)
        } else {
            nil
        }
        let album = albumGain.map { tag -> AlbumLoudness in
            let measurement = LoudnessMeasurement(replayGain: tag)
            return AlbumLoudness(lufs: measurement.lufs, peakDb: measurement.peakDb, trackCount: 0)
        } ?? storedAlbum
        let gain = LoudnessGain.compute(settings: loudness, track: track, album: album, pipelineCanBoost: tap != nil)
        guard let tap else { return Float(min(1, gain.linear)) }
        tap.relay.submit(EffectsKernelParameter.values(
            profile: audioEffects,
            bypassed: effectsBypassed,
            fullChain: true,
            trackGainDb: Float(gain.gainDb),
            limiter: audioEffects.clippingProtection
        ))
        return 1
    }

    private func cachedReplayGain(_ url: URL) -> ReplayGainInfo? {
        replayGainCache[url] ?? nil
    }

    private func readReplayGainIfNeeded(_ url: URL, for videoId: String) {
        guard replayGainCache[url] == nil else { return }
        replayGainTask = Task { [weak self] in
            guard let self else { return }
            let info = await self.replayGain(for: url)
            guard !Task.isCancelled, self.current?.videoId == videoId else { return }
            if let info { self.currentReplayGain = info }
            self.applyNormalization()
            if info != nil { self.refreshLoudnessFacts() }
        }
    }

    private func replayGain(for url: URL) async -> ReplayGainInfo? {
        if let cached = replayGainCache[url] { return cached }
        let tags = await Self.readReplayGain(url)
        if replayGainCache.count >= 256, let firstKey = replayGainCache.keys.first {
            replayGainCache.removeValue(forKey: firstKey)
            albumGainByURL.removeValue(forKey: firstKey)
        }
        replayGainCache[url] = .some(tags.track)
        if let album = tags.album { albumGainByURL[url] = album }
        return tags.track
    }

    nonisolated private static func readReplayGain(_ url: URL) async -> (track: ReplayGainInfo?, album: ReplayGainInfo?) {
        let asset = AVURLAsset(url: url)
        var items = (try? await asset.load(.metadata)) ?? []
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats {
                if let more = try? await asset.loadMetadata(for: format) { items.append(contentsOf: more) }
            }
        }
        var tags: [(key: String, value: String)] = []
        for item in items {
            guard let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
            var keys: [String] = []
            if let id = item.identifier?.rawValue { keys.append(id) }
            if let key = item.key as? String { keys.append(key) }
            if let extra = try? await item.load(.extraAttributes), let info = extra[.info] as? String { keys.append(info) }
            for key in keys { tags.append((key, value)) }
        }
        return (ReplayGain.info(fromTags: tags), ReplayGain.albumInfo(fromTags: tags))
    }

    /// Sets the playback output volume from a paired device command.
    func setOutputVolume(_ value: Float) {
        let clamped = min(1, max(0, value))
        guard abs(outputVolume - clamped) > 0.001 else { return }
        outputVolume = clamped
        applyVolume()
    }

    private func applyVolume() {
        guard !isCrossfading else { return }
        player.volume = baseVolume * fade * handoverFade * djVoiceDuckFactor * outputVolume
        audioEnginePlayer.setVolume(fade * djVoiceDuckFactor * outputVolume)
    }

    func setDJVoiceDuckFactor(_ factor: Float, animated: Bool, duration: TimeInterval) {
        let target = min(1, max(0, factor))
        djVoiceDuckTask?.cancel()
        djVoiceDuckTask = nil
        guard animated, duration > 0, djVoiceDuckFactor != target else {
            djVoiceDuckFactor = target
            applyVolume()
            return
        }
        let start = djVoiceDuckFactor
        let startTime = Date()
        djVoiceDuckTask = Task { [weak self] in
            guard let self else { return }
            while true {
                let elapsed = Date().timeIntervalSince(startTime)
                let progress = min(1, elapsed / duration)
                self.djVoiceDuckFactor = start + (target - start) * Float(progress)
                self.applyVolume()
                if progress >= 1 || Task.isCancelled { break }
                try? await Task.sleep(for: .milliseconds(40))
            }
            if !Task.isCancelled {
                self.djVoiceDuckFactor = target
                self.applyVolume()
            }
        }
    }

    func restoreDJVoiceDuck(duration: TimeInterval = 0.5) {
        setDJVoiceDuckFactor(1, animated: true, duration: duration)
    }

    private var pitchAlgorithm: AVAudioTimePitchAlgorithm { keepPitch ? .spectral : .varispeed }

    private func applyRate() {
        player.defaultRate = speed
        if player.rate > 0 { player.rate = speed }
        audioEnginePlayer.setRate(speed, keepPitch: keepPitch)
        syncNowPlayingState()
    }

    private struct PreloadedStream {
        var entryId: Int
        var videoId: String
        var prepared: PreparedItem
        var player: AVPlayer
    }

    private struct PreparedItem {
        var item: AVPlayerItem
        var loader: StreamResourceLoader?
        var loudnessDb: Double?
        var durationMs: Int64?
        var codec: String?
        var bitrateKbps: Int?
        var isHLS: Bool
        var isOffline: Bool
        var replayGain: ReplayGainInfo?
        var albumGain: ReplayGainInfo?
        var tap: StreamEffectsTap?
        var tapAttempted: Bool
    }

    private struct ActiveCrossfade {
        var plan: TransitionPlan
        var incomingPlayer: AVPlayer
        var prepared: PreparedItem
        var incomingEntryId: Int
        var incomingSong: Song
        var outgoingSong: Song
        var incomingBase: Float
        var started = false
    }

    private var crossfadeHandedOver = false

    private func startCrossfadeIfNeeded(at seconds: Double) {
        guard crossfadeTask == nil, !isSectionLooping, let outgoingSong = current, let targetIndex = nextTransitionIndex,
              queueState.entries.indices.contains(targetIndex) else { return }
        let incomingEntry = queueState.entries[targetIndex]
        guard incomingEntry.id != crossfadeRejectedEntryId else { return }
        let profile = effectiveTransitionProfile
        guard profile.crossfades else { return }
        let incomingSong = incomingEntry.song
        let incomingEntryId = incomingEntry.id
        let incomingIsLocal = library.offline(incomingSong.videoId) != nil
        let outgoingOnEngine = isUsingAudioEngine
        let lead = outgoingOnEngine
            ? TransitionPlanner.leadTime(profile: profile, preroll: 4)
            : profile.crossfadeDuration + profile.outgoingEndOffset + 10
        let input = CrossfadePlanner.Input(
            crossfadeDuration: min(lead, max(0, duration - 2)),
            pipelineSupportsCrossfade: !outgoingOnEngine || !incomingIsLocal || gaplessRejectedEntryId == incomingEntryId,
            repeatMode: autoAdvanceRepeatMode,
            sleepAtSongEnd: sleepAtSongEnd,
            sleepTimerRemaining: sleepAt?.timeIntervalSinceNow,
            alreadyCrossfading: false,
            isPlaying: isPlaying,
            duration: duration,
            position: seconds,
            index: index,
            queueCount: queue.count
        )
        guard let trigger = CrossfadePlanner.plan(input), trigger.targetIndex == targetIndex else { return }

        crossfadeHandedOver = false
        crossfadeTargetEntryId = incomingEntryId
        crossfadeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let outgoingAnalysis = outgoingOnEngine ? await AudioAnalysisStore.shared.cached(outgoingSong.videoId) : nil
                let incomingAnalysis = incomingIsLocal ? await AudioAnalysisStore.shared.cached(incomingSong.videoId) : nil
                guard !Task.isCancelled, self.current?.videoId == outgoingSong.videoId,
                      let basePlan = TransitionPlanner.planAutomatic(
                          profile: profile,
                          outgoing: .init(duration: self.duration, analysis: outgoingAnalysis),
                          incoming: .init(duration: Double(incomingSong.durationMs) / 1000, analysis: incomingAnalysis)
                      ),
                      basePlan.rebased(toOutgoingPosition: self.precisePosition) != nil else {
                    self.rejectCrossfade(incomingEntryId)
                    return
                }
                if CleanMusicEngine.shared.isActive {
                    let incomingOfflineURL = self.library.offline(incomingSong.videoId)?.url
                    let cleanDecision = await CleanMusicEngine.shared.prepareForPlayback(
                        incomingSong,
                        offlineURL: incomingOfflineURL,
                        interactive: false
                    )
                    guard !Task.isCancelled, self.current?.videoId == outgoingSong.videoId else {
                        self.cancelCrossfade()
                        return
                    }
                    switch cleanDecision.action {
                    case .unfiltered, .useProcessed:
                        break
                    case .substitute, .skip, .ask:
                        self.rejectCrossfade(incomingEntryId)
                        return
                    }
                }

                let prepared: PreparedItem
                let preloadedPlayer: AVPlayer?
                do {
                    let loaded = try await self.preloadedOrPreparedItem(for: incomingSong, entryId: incomingEntryId)
                    prepared = loaded.prepared
                    preloadedPlayer = loaded.player
                } catch is CancellationError {
                    self.cancelCrossfade()
                    return
                } catch {
                    if self.current?.videoId == outgoingSong.videoId {
                        if !incomingIsLocal {
                            await Innertube.shared.reportStreamBlocked(incomingSong.videoId)
                        }
                        self.rejectCrossfade(incomingEntryId)
                    } else {
                        self.cancelCrossfade()
                    }
                    return
                }
                guard !Task.isCancelled, self.current?.videoId == outgoingSong.videoId else {
                    self.cancelCrossfade()
                    return
                }

                let incomingPlayer = preloadedPlayer ?? AVPlayer(playerItem: prepared.item)
                incomingPlayer.automaticallyWaitsToMinimizeStalling = true
                incomingPlayer.allowsExternalPlayback = false
                incomingPlayer.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
                incomingPlayer.defaultRate = self.speed
                incomingPlayer.volume = 0
                prepared.item.audioTimePitchAlgorithm = self.pitchAlgorithm
                self.crossfadePlayer = incomingPlayer
                self.crossfadeResourceLoader = prepared.loader
                if basePlan.incomingStart > 0 {
                    _ = await incomingPlayer.seek(
                        to: CMTime(seconds: basePlan.incomingStart, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero
                    )
                }
                for _ in 0..<200 {
                    if self.precisePosition > basePlan.outgoingEnd - TransitionPlanner.minimumFade - 0.5 { break }
                    guard !Task.isCancelled, self.current?.videoId == outgoingSong.videoId else {
                        self.cancelCrossfade()
                        return
                    }
                    if prepared.item.status == .failed {
                        if !prepared.isOffline {
                            await Innertube.shared.reportStreamBlocked(incomingSong.videoId)
                        }
                        self.rejectCrossfade(incomingEntryId)
                        return
                    }
                    if prepared.item.status == .readyToPlay, prepared.isOffline || prepared.item.isPlaybackLikelyToKeepUp {
                        break
                    }
                    try await Task.sleep(for: .milliseconds(50))
                }
                if prepared.item.status != .readyToPlay {
                    if prepared.item.status == .failed, !prepared.isOffline {
                        await Innertube.shared.reportStreamBlocked(incomingSong.videoId)
                    }
                    self.rejectCrossfade(incomingEntryId)
                    return
                }
                let incomingBase = await self.incomingGain(
                    for: incomingSong,
                    loudnessDb: prepared.loudnessDb,
                    replayGain: prepared.replayGain,
                    albumGain: prepared.albumGain,
                    tap: prepared.tap
                )
                guard !Task.isCancelled, self.current?.videoId == outgoingSong.videoId else {
                    self.cancelCrossfade()
                    return
                }
                guard let plan = basePlan.rebased(toOutgoingPosition: self.precisePosition) else {
                    self.rejectCrossfade(incomingEntryId)
                    return
                }
                self.activeCrossfade = ActiveCrossfade(
                    plan: plan,
                    incomingPlayer: incomingPlayer,
                    prepared: prepared,
                    incomingEntryId: incomingEntryId,
                    incomingSong: incomingSong,
                    outgoingSong: outgoingSong,
                    incomingBase: incomingBase
                )

                while true {
                    try await Task.sleep(for: .milliseconds(40))
                    if self.crossfadeHandedOver {
                        let elapsed = incomingPlayer.currentTime().seconds
                        guard elapsed.isFinite else { continue }
                        let time = elapsed - plan.incomingStart + plan.incomingEntryDelay
                        self.handoverFade = Float(plan.incomingGain(at: time))
                        self.applyVolume()
                        if time >= plan.totalDuration { break }
                        continue
                    }
                    guard self.current?.videoId == outgoingSong.videoId, self.activeCrossfade != nil else {
                        self.cancelCrossfade()
                        return
                    }
                    if prepared.item.status == .failed {
                        if !prepared.isOffline {
                            await Innertube.shared.reportStreamBlocked(incomingSong.videoId)
                        }
                        self.rejectCrossfade(incomingEntryId)
                        return
                    }
                    let time = self.precisePosition - plan.outgoingFadeStart
                    guard time.isFinite, time >= 0 else { continue }
                    if !self.isCrossfading {
                        self.isCrossfading = true
                        self.activeTransitionPlan = plan
                        self.updateDiagnostics()
                    }
                    let outgoingGain = Float(plan.outgoingGain(at: time))
                    if self.isUsingAudioEngine {
                        self.audioEnginePlayer.setVolume(self.fade * outgoingGain * self.outputVolume)
                    } else {
                        self.player.volume = self.baseVolume * self.fade * outgoingGain * self.outputVolume
                    }
                    if time >= plan.incomingEntryDelay {
                        if self.activeCrossfade?.started == false {
                            self.activeCrossfade?.started = true
                            self.ensureAudioSessionActive()
                            incomingPlayer.play()
                        }
                        let elapsed = incomingPlayer.currentTime().seconds
                        let progressed = elapsed.isFinite ? max(0, elapsed - plan.incomingStart) : 0
                        let incomingTime = min(time, progressed + plan.incomingEntryDelay)
                        incomingPlayer.volume = incomingBase * self.fade * Float(plan.incomingGain(at: incomingTime)) * self.outputVolume
                    }
                    if time >= plan.fadeDuration - 0.12, !self.completeCrossfadeHandover() {
                        self.rejectCrossfade(incomingEntryId)
                        return
                    }
                }
                self.handoverFade = 1
                self.crossfadeHandedOver = false
                self.crossfadeTask = nil
                self.crossfadeTargetEntryId = nil
                self.activeTransitionPlan = nil
                self.applyVolume()
            } catch is CancellationError {
                self.cancelCrossfade()
            } catch {
                self.rejectCrossfade(incomingEntryId)
            }
        }
    }

    private func rejectCrossfade(_ entryId: Int) {
        crossfadeRejectedEntryId = entryId
        cancelCrossfade()
    }

    @discardableResult
    private func completeCrossfadeHandover() -> Bool {
        guard let active = activeCrossfade, active.started,
              active.prepared.item.status != .failed,
              current?.videoId == active.outgoingSong.videoId,
              let targetIndex = queueState.entries.firstIndex(where: { $0.id == active.incomingEntryId }),
              !(afterPlaylistMode == .recommended && targetIndex == 0 && isAtQueueEnd && queueState.entries.count > 1) else { return false }
        let prepared = active.prepared
        let incomingPlayer = active.incomingPlayer
        let incomingSong = active.incomingSong
        let oldPlayer = player
        let wasUsingEngine = isUsingAudioEngine

        streamRecoveryAttempts = 0
        stallRecoveryTask?.cancel()
        stallRecoveryTask = nil
        recordQueueHistory(active.outgoingSong)
        finishListening(.finished)
        queueState.jump(to: targetIndex)
        countedPlay = false
        if wasUsingEngine {
            audioEnginePlayer.stop()
            isUsingAudioEngine = false
            gaplessEntryId = nil
            gaplessRejectedEntryId = nil
            singTask?.cancel()
            singTask = nil
            cleanupEphemeralSingSource()
            singBypassed = false
            singStemsActive = false
            singState = .notSeparated
        }
        transitionBuildTask?.cancel()
        transitionBuildTask = nil
        transitionBuildEntryId = nil
        loudnessTask?.cancel()
        storedLoudness = nil
        albumLoudness = nil
        currentLoudnessDb = prepared.loudnessDb
        currentReplayGain = prepared.replayGain
        dropStreamTap()
        streamTap = prepared.tap
        streamTapFailed = prepared.tap == nil && prepared.tapAttempted
        activeCrossfade = nil
        isCrossfading = false
        crossfadeHandedOver = true
        handoverFade = Float(active.plan.incomingGain(at: active.plan.fadeDuration))
        normalizationRamp?.cancel()
        baseVolume = active.incomingBase
        configureAVPlayer(incomingPlayer)
        resourceLoader = prepared.loader
        observe(prepared.item)
        applyVolume()

        oldPlayer.pause()
        oldPlayer.replaceCurrentItem(with: nil)
        crossfadePlayer = nil
        crossfadeResourceLoader = nil
        resetSectionState(for: incomingSong)

        let elapsed = incomingPlayer.currentTime().seconds
        position = elapsed.isFinite ? max(0, elapsed) : 0
        duration = 0
        durationSource = .none
        setDuration(
            prepared.durationMs.map { Double($0) / 1000 } ?? (Double(incomingSong.durationMs) / 1000),
            source: prepared.isOffline ? .catalog : .streamMetadata
        )
        if prepared.item.duration.isNumeric {
            setDuration(prepared.item.duration.seconds, source: .media)
        }
        updateDiagnostics(
            codec: prepared.codec,
            bitrateKbps: prepared.bitrateKbps,
            isHLS: prepared.isHLS,
            isOffline: prepared.isOffline,
            loudnessDb: prepared.loudnessDb
        )
        diagnostics.loudnessDb = prepared.loudnessDb
        applyNormalization()
        refreshLoudnessFacts()
        refreshEffectsPipeline()
        if incomingPlayer.timeControlStatus == .paused { incomingPlayer.play() }
        loadLyrics(for: incomingSong)
        syncNowPlayingState()
        saveSession()
        return true
    }

    private func prepareItem(for song: Song, forceRefreshStream: Bool = false) async throws -> PreparedItem {
        let offline = library.offline(song.videoId)
        let cleanURL = cleanPlaybackURL(for: song, offlineURL: offline?.url)
        if let playbackURL = cleanURL ?? offline?.url {
            let item = AVPlayerItem(url: playbackURL)
            let dur = Double(song.durationMs) / 1000
            let gain = await replayGain(for: playbackURL)
            let tapAttempted = streamProcessingWanted
            let tap = tapAttempted ? await Self.makeTap(for: item) : nil
            return PreparedItem(
                item: item,
                loader: nil,
                loudnessDb: cleanURL == nil ? offline?.loudnessDb : nil,
                durationMs: song.durationMs,
                codec: Self.inferLocalCodec(from: playbackURL),
                bitrateKbps: Self.inferLocalBitrateKbps(url: playbackURL, duration: dur),
                isHLS: false,
                isOffline: true,
                replayGain: gain,
                albumGain: albumGainByURL[playbackURL],
                tap: tap,
                tapAttempted: tapAttempted
            )
        }

        if StreamAudioCache.shared.isComplete(song.videoId) {
            let cachedTotal = StreamAudioCache.shared.expectedLength(for: song.videoId)
            let placeholder = URL(string: "https://cached.listenify.local/\(song.videoId).m4a") ?? URL(string: "https://cached.listenify.local/audio.m4a")!
            let resource = StreamResourceLoader(
                videoId: song.videoId,
                url: placeholder,
                headers: [:],
                contentLength: cachedTotal
            )
            let asset = AVURLAsset(url: StreamResourceLoader.proxyURL(for: placeholder))
            asset.resourceLoader.setDelegate(resource, queue: .global(qos: .userInitiated))
            let item = AVPlayerItem(asset: asset)
            // Small forward buffer: start playback as soon as the first chunks
            // arrive instead of waiting for four seconds of audio.
            item.preferredForwardBufferDuration = 1
            let tapAttempted = streamProcessingWanted
            let tap = tapAttempted ? await Self.makeTap(for: item) : nil
            return PreparedItem(
                item: item,
                loader: resource,
                loudnessDb: nil,
                durationMs: song.durationMs,
                codec: "m4a",
                bitrateKbps: nil,
                isHLS: false,
                isOffline: true,
                replayGain: nil,
                albumGain: nil,
                tap: tap,
                tapAttempted: tapAttempted
            )
        }

        let stream = try await Innertube.shared.stream(song.videoId, forceRefresh: forceRefreshStream)
        let netStatus = await NetworkMonitor.shared.status
        let asset: AVURLAsset
        let loader: StreamResourceLoader?
        if stream.isHLS {
            loader = nil
            asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
        } else {
            let resource = StreamResourceLoader(
                videoId: song.videoId,
                url: stream.url,
                headers: stream.headers,
                contentLength: stream.contentLength
            )
            loader = resource
            asset = AVURLAsset(url: StreamResourceLoader.proxyURL(for: stream.url))
            asset.resourceLoader.setDelegate(resource, queue: .global(qos: .userInitiated))
        }
        let item = AVPlayerItem(asset: asset)
        // Small forward buffer: start playback as soon as the first chunks
        // arrive instead of waiting for four seconds of audio.
        item.preferredForwardBufferDuration = 1
        let quality = losslessAudio ? "high" : (netStatus.isCellular ? cellularQuality : wifiOnlyQuality)
        if let peak = Self.peakBitrate(for: quality) {
            item.preferredPeakBitRate = peak
        }
        let tapAttempted = streamProcessingWanted && !stream.isHLS
        let tap = tapAttempted ? await Self.makeTap(for: item) : nil
        return PreparedItem(
            item: item,
            loader: loader,
            loudnessDb: stream.loudnessDb,
            durationMs: stream.durationMs,
            codec: Self.parseCodec(from: stream.mimeType, isHLS: stream.isHLS),
            bitrateKbps: stream.bitrate.map { max(1, $0 / 1000) },
            isHLS: stream.isHLS,
            isOffline: false,
            replayGain: nil,
            albumGain: nil,
            tap: tap,
            tapAttempted: tapAttempted
        )
    }

    private func cancelCrossfade() {
        crossfadeTask?.cancel()
        crossfadeTask = nil
        crossfadeTargetEntryId = nil
        crossfadePlayer?.pause()
        crossfadePlayer?.replaceCurrentItem(with: nil)
        crossfadePlayer = nil
        crossfadeResourceLoader = nil
        activeCrossfade = nil
        crossfadeHandedOver = false
        let wasFading = isCrossfading || handoverFade != 1
        isCrossfading = false
        handoverFade = 1
        if !engineCrossfadeActive, activeTransitionPlan != nil { activeTransitionPlan = nil }
        if wasFading {
            applyVolume()
            updateDiagnostics()
        }
    }

    private func cancelCrossfadeIfTargetChanged() {
        guard !crossfadeHandedOver, crossfadeTask != nil || activeCrossfade != nil else { return }
        guard autoAdvanceRepeatMode != .one,
              let targetIndex = nextTransitionIndex,
              queueState.entries.indices.contains(targetIndex),
              queueState.entries[targetIndex].id == crossfadeTargetEntryId else {
            cancelCrossfade()
            return
        }
    }

    private func refreshGapless() {
        requestAnalysisForLocalTracks()
        guard isUsingAudioEngine, !isSectionLooping else {
            transitionBuildTask?.cancel()
            transitionBuildTask = nil
            transitionBuildEntryId = nil
            if isUsingAudioEngine, gaplessEntryId != nil || audioEnginePlayer.queuedURL != nil {
                audioEnginePlayer.cancelQueued()
                updateDiagnostics()
            }
            gaplessEntryId = nil
            return
        }
        let entries = queueState.entries
        let profile = effectiveTransitionProfile
        let target = GaplessPlanner.targetIndex(
            enabled: profile.gapless || profile.crossfades,
            crossfadeDuration: 0,
            repeatMode: autoAdvanceRepeatMode,
            sleepAtSongEnd: sleepAtSongEnd,
            currentIsLocal: true,
            nextIsLocal: { [library] i in
                guard entries.indices.contains(i) else { return false }
                let offline = library.offline(entries[i].song.videoId)
                return cleanSafeUpcomingPlaybackURL(for: entries[i].song, offlineURL: offline?.url, prepareIfMissing: false) != nil
            },
            index: index,
            queueCount: entries.count,
            duration: duration,
            position: position,
            lookahead: profile.crossfades
                ? max(18, TransitionPlanner.leadTime(profile: profile, preroll: 4) + 4)
                : GaplessPlanner.defaultLookahead
        )
        let targetEntry = target.map { entries[$0] }
        if let gaplessEntryId, gaplessEntryId == targetEntry?.id, audioEnginePlayer.queuedURL != nil { return }
        if let transitionBuildEntryId, transitionBuildEntryId == targetEntry?.id, transitionBuildTask != nil { return }
        transitionBuildTask?.cancel()
        transitionBuildTask = nil
        transitionBuildEntryId = nil

        let wasQueued = gaplessEntryId != nil || audioEnginePlayer.queuedURL != nil
        if wasQueued {
            let playingId = queueState.currentEntry?.id
            audioEnginePlayer.cancelQueued()
            gaplessEntryId = nil
            if queueState.currentEntry?.id != playingId {
                updateDiagnostics()
                return
            }
        }
        if let targetEntry, targetEntry.id != gaplessRejectedEntryId {
            let incomingOffline = library.offline(targetEntry.song.videoId)
            if let incomingURL = cleanSafeUpcomingPlaybackURL(for: targetEntry.song, offlineURL: incomingOffline?.url, prepareIfMissing: true) {
                let outgoingOffline = current.flatMap { library.offline($0.videoId) }
                let outgoingURL = current.flatMap { cleanPlaybackURL(for: $0, offlineURL: outgoingOffline?.url) } ?? outgoingOffline?.url
                if profile.crossfades, let outgoing = current, let outgoingURL {
                    queueEngineTransition(profile: profile, outgoing: outgoing, outgoingURL: outgoingURL, entry: targetEntry, incomingURL: incomingURL)
                } else if audioEnginePlayer.queueNext(url: incomingURL) {
                    gaplessEntryId = targetEntry.id
                    Task { [weak self] in _ = await self?.replayGain(for: incomingURL) }
                } else {
                    gaplessRejectedEntryId = targetEntry.id
                }
            }
        }
        if wasQueued || gaplessEntryId != nil { updateDiagnostics() }
    }

    private func queueEngineTransition(
        profile: TransitionProfile, outgoing: Song, outgoingURL: URL, entry: QueueState.Entry, incomingURL: URL
    ) {
        let entryId = entry.id
        let incoming = entry.song
        let outgoingEntryId = queueState.currentEntry?.id
        let outgoingDuration = audioEnginePlayer.duration
        transitionBuildEntryId = entryId
        transitionBuildTask = Task { [weak self] in
            let store = AudioAnalysisStore.shared
            let outgoingAnalysis = await store.cached(outgoing.videoId)
            let incomingAnalysis = await store.cached(incoming.videoId)
            let outgoingLinear = Float(max(0.01, self?.loudnessGain.linear ?? 1))
            let incomingReplay = await self?.replayGain(for: incomingURL)
            let incomingStored = await store.loudness(for: incoming.videoId)
            let incomingOfflineDb = await MainActor.run { self?.library.offline(incoming.videoId)?.loudnessDb }
            let incomingTrack = LoudnessMeasurement.best([
                incomingStored,
                incomingReplay.map { LoudnessMeasurement(replayGain: $0) },
                incomingOfflineDb.map { LoudnessMeasurement(streamLoudnessDb: $0) },
            ])
            let incomingAlbum: AlbumLoudness? = if let albumKey = AudioAnalysisCoordinator.albumKey(for: incoming) {
                await store.albumLoudness(albumKey)
            } else {
                nil
            }
            let loudnessSettings = await MainActor.run { self?.loudness ?? LoudnessSettings() }
            let incomingLinear = Float(LoudnessGain.compute(
                settings: loudnessSettings, track: incomingTrack, album: incomingAlbum, pipelineCanBoost: true
            ).linear)
            let relativeIncomingGain = incomingLinear / outgoingLinear
            let plan = TransitionPlanner.planAutomatic(
                profile: profile,
                outgoing: .init(duration: outgoingDuration, analysis: outgoingAnalysis),
                incoming: .init(duration: incomingAnalysis?.durationSeconds ?? Double(incoming.durationMs) / 1000, analysis: incomingAnalysis)
            )
            var transition: EngineTransition?
            if let plan {
                transition = await Task.detached(priority: .userInitiated) {
                    TransitionMixBuilder.build(
                        outgoing: outgoingURL,
                        incoming: incomingURL,
                        plan: plan,
                        outgoingGain: 1.0,
                        incomingGain: relativeIncomingGain
                    )
                }.value
            }
            guard !Task.isCancelled, let self else { return }
            self.transitionBuildTask = nil
            self.transitionBuildEntryId = nil
            guard self.isUsingAudioEngine, !self.isSectionLooping, self.queueState.currentEntry?.id == outgoingEntryId,
                  let next = self.nextTransitionIndex, self.queueState.entries[next].id == entryId else { return }
            if let transition, self.audioEnginePlayer.queueNext(url: incomingURL, transition: transition) {
                self.gaplessEntryId = entryId
                _ = await self.replayGain(for: incomingURL)
            } else {
                self.gaplessRejectedEntryId = entryId
            }
            self.updateDiagnostics()
        }
    }

    private func handleGaplessAdvance() {
        let outgoing = current
        guard let entryId = gaplessEntryId,
              let newIndex = queueState.entries.firstIndex(where: { $0.id == entryId }) else {
            gaplessEntryId = nil
            finishListening(.finished)
            if queueState.advance(repeatMode: autoAdvanceRepeatMode) {
                if let outgoing { recordQueueHistory(outgoing) }
                load()
                saveSession()
            } else {
                if continuePastQueueEnd() {
                    saveSession()
                } else {
                    pause()
                }
            }
            return
        }
        if let outgoing { recordQueueHistory(outgoing) }
        finishListening(.finished)
        gaplessEntryId = nil
        gaplessRejectedEntryId = nil
        crossfadeRejectedEntryId = nil
        engineCrossfadeActive = false
        activeTransitionPlan = nil
        singTask?.cancel()
        singTask = nil
        cleanupEphemeralSingSource()
        singBypassed = false
        singStemsActive = false
        singState = .notSeparated
        loudnessTask?.cancel()
        storedLoudness = nil
        albumLoudness = nil
        queueState.jump(to: newIndex)
        guard let song = current else { return }
        resetSectionState(for: song)
        updateTransitionReserve()
        recordPlaybackEvent(.queueTransition, song: outgoing, message: "Gapless hand-over to next track", detail: "now playing: \(song.title)")
        countedPlay = false
        error = nil
        duration = 0
        durationSource = .none
        setDuration(Double(song.durationMs) / 1000, source: .catalog)
        setDuration(audioEnginePlayer.duration, source: .media)
        let engineTime = audioEnginePlayer.currentTime
        position = engineTime.isFinite ? max(0, engineTime) : 0
        let offline = library.offline(song.videoId)
        setLoudness(offline?.loudnessDb, replayGain: offline.flatMap { cachedReplayGain($0.url) })
        if let offline { readReplayGainIfNeeded(offline.url, for: song.videoId) }
        updateDiagnostics(
            codec: offline.flatMap { Self.inferLocalCodec(from: $0.url) },
            bitrateKbps: offline.flatMap { Self.inferLocalBitrateKbps(url: $0.url, duration: duration) },
            isHLS: false,
            isOffline: true
        )
        diagnostics.loudnessDb = offline?.loudnessDb
        refreshLoudnessFacts()
        requestAnalysisForLocalTracks()
        loadLyrics(for: song)
        updateNowPlaying()
        saveSession()
    }

    func sleep(inMinutes minutes: Int?) {
        let wasAtSongEnd = sleepAtSongEnd
        sleepAtSongEnd = false
        defer { if wasAtSongEnd { refreshGapless() } }
        sleepAt = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        fade = 1
        applyVolume()
    }

    func sleepAtEndOfSong() {
        sleepAt = nil
        sleepAtSongEnd = true
        fade = 1
        applyVolume()
        refreshGapless()
    }

    private func sleepNow() {
        recordPlaybackEvent(.sleepTimerFired, song: current, message: "Sleep timer fired; stopping playback", detail: nil)
        sleepAt = nil
        sleepAtSongEnd = false
        pause()
        fade = 1
        applyVolume()
    }

    private func observe(_ item: AVPlayerItem) {
        lastFailureRecoveryItem = nil
        itemObservers = [
            item.observe(\.status) { @Sendable [weak self] item, _ in
                Task { @MainActor in
                    guard let self else { return }
                    if item.status == .failed {
                        self.handleAVPlayerFailure(item.error, item: item)
                    }
                    if item.status == .readyToPlay {
                        if item.duration.isNumeric {
                            self.setDuration(item.duration.seconds, source: .media)
                        }
                        self.applyPendingRestoreSeekIfReady(for: item)
                    }
                }
            },
        ]
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.currentIsVideo {
                    self.finishVideoPlayback()
                } else {
                    self.handleCurrentTrackEnded()
                }
            }
        }
        if let failedObserver { NotificationCenter.default.removeObserver(failedObserver) }
        failedObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self, weak item] note in
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated {
                self?.handleAVPlayerFailure(err, item: item)
            }
        }
        if let stalledObserver { NotificationCenter.default.removeObserver(stalledObserver) }
        stalledObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAVPlayerStall()
            }
        }
    }

    private func applyPendingRestoreSeekIfReady(for item: AVPlayerItem? = nil) {
        guard let target = pendingRestoreSeek,
              let currentItem = player.currentItem,
              (item == nil || item === currentItem),
              currentItem.status == .readyToPlay else { return }
        pendingRestoreSeek = nil
        let time = CMTime(seconds: target, preferredTimescale: 600)
        let shouldResume = playbackIntent
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self, self.current != nil else { return }
                self.position = target
                self.isBuffering = false
                self.syncNowPlayingState()
                if shouldResume {
                    self.ensureAudioSessionActive()
                    self.player.play()
                }
            }
        }
    }

    private func handleAVPlayerFailure(_ err: Error?, item: AVPlayerItem? = nil) {
        guard !isUsingAudioEngine, let song = current else { return }
        if let item {
            guard player.currentItem === item else { return }
            let id = ObjectIdentifier(item)
            guard id != lastFailureRecoveryItem else { return }
            lastFailureRecoveryItem = id
        }
        recordPlaybackEvent(
            .streamFailed,
            song: song,
            message: "Playback failed: \(Self.describe(err))",
            detail: Self.errorLogSummary(for: item)
        )
        if library.offline(song.videoId) != nil, !song.isLocalTrack {
            OpenTuneLog.playback.error("Corrupted local download detected for active track; removing record and recovering via stream")
            library.removeDownload(song.videoId)
        }
        if library.offline(song.videoId) == nil, streamRecoveryAttempts < 2 {
            streamRecoveryAttempts += 1
            let resumeAt = position
            recordPlaybackEvent(
                .recoveryAttempt,
                song: song,
                message: "Re-resolving stream (attempt \(streamRecoveryAttempts)/2)",
                detail: "resuming at \(String(format: "%.1f", resumeAt))s, will resume: \(playbackIntent)"
            )
            reloadFromFreshStream(song, resumeAt: resumeAt, autoplay: playbackIntent)
            return
        }
        Task { await BackgroundWorkCoordinator.shared.setPlaybackState(active: false, starting: false) }
        streamNeedsReload = true
        player.pause()
        isBuffering = false
        isPlaying = false
        error = Self.describe(err)
        recordPlaybackEvent(.unexpectedStop, song: song, message: "Playback stopped after recovery was exhausted", detail: Self.describe(err))
        syncNowPlayingState()
    }

    private func reloadFromFreshStream(_ song: Song, resumeAt: Double, autoplay: Bool) {
        loadTask?.cancel()
        isBuffering = true
        loadTask = Task { [weak self] in
            await Innertube.shared.reportStreamBlocked(song.videoId)
            guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
            self.load(autoplay: autoplay, seekTo: resumeAt, resetRecovery: false)
        }
    }

    private func handleAVPlayerStall() {
        guard !isUsingAudioEngine, isPlaying, let song = current else { return }
        recordPlaybackEvent(
            .buffering,
            song: song,
            message: "Playback stalled waiting for data",
            detail: Self.accessLogSummary(for: player.currentItem)
        )
        stallRecoveryTask?.cancel()
        let stalledPosition = position
        let videoId = song.videoId
        stallRecoveryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self,
                  !self.isUsingAudioEngine,
                  self.current?.videoId == videoId,
                  self.isPlaying else { return }
            if self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
               abs(self.position - stalledPosition) < 0.5 {
                self.recordPlaybackEvent(
                    .recoveryAttempt,
                    song: self.current,
                    message: "Still stalled after 5s; nudging playback",
                    detail: Self.accessLogSummary(for: self.player.currentItem)
                )
                self.ensureAudioSessionActive()
                self.player.play()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                let stillStuck = !Task.isCancelled
                    && !self.isUsingAudioEngine
                    && self.current?.videoId == videoId
                    && self.isPlaying
                    && self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    && abs(self.position - stalledPosition) < 0.5
                if stillStuck {
                    if self.library.offline(videoId) == nil, self.streamRecoveryAttempts < 2 {
                        self.streamRecoveryAttempts += 1
                        self.recordPlaybackEvent(
                            .recoveryAttempt,
                            song: self.current,
                            message: "Stall persisted; re-resolving stream (attempt \(self.streamRecoveryAttempts)/2)",
                            detail: nil
                        )
                        if let song = self.current {
                            self.reloadFromFreshStream(song, resumeAt: self.position, autoplay: true)
                        }
                    } else {
                        self.recordPlaybackEvent(
                            .unexpectedStop,
                            song: self.current,
                            message: "Stall persisted after recovery was exhausted",
                            detail: nil
                        )
                        self.streamNeedsReload = true
                        self.player.pause()
                        self.isBuffering = false
                        self.isPlaying = false
                        self.error = "Playback stopped because the stream stopped responding. Tap play to reconnect."
                        self.syncNowPlayingState()
                    }
                } else if self.current?.videoId == videoId, self.isPlaying {
                    self.recordPlaybackEvent(.stallRecovered, song: self.current, message: "Stall cleared", detail: nil)
                }
            } else {
                self.recordPlaybackEvent(.stallRecovered, song: self.current, message: "Stall cleared within 5s", detail: nil)
            }
        }
    }

    /// The expected full length of the current track in seconds, from sources
    /// that do not shrink when a stream is truncated: the catalogue duration
    /// and any stream-metadata duration, but never the media duration (a
    /// partially served file reports its own cut length).
    private var expectedTrackDuration: Double {
        var expected = Double(current?.durationMs ?? 0) / 1_000
        if durationSource != .media, duration > expected { expected = duration }
        return expected
    }

    /// Some clients are served only the first ~minute of a track; AVPlayer
    /// reports didPlayToEndTime at the cut length, so the song "finishes"
    /// early. Detect the shortfall and re-resolve a fresh stream (the next
    /// client or HLS) resuming where the audio actually stopped, bounded by
    /// the same recovery budget as stream failures.
    private func recoverFromEarlyTrackEnd() -> Bool {
        guard let song = current,
              !song.isLocalTrack,
              library.offline(song.videoId) == nil,
              streamRecoveryAttempts < 2 else { return false }
        let expected = expectedTrackDuration
        guard expected > 0, expected - position > 4 else { return false }
        streamRecoveryAttempts += 1
        let resumeAt = position
        recordPlaybackEvent(
            .recoveryAttempt,
            song: song,
            message: "Track ended \(String(format: "%.1f", expected - resumeAt))s early; re-resolving stream (attempt \(streamRecoveryAttempts)/2)",
            detail: "ended at \(String(format: "%.1f", resumeAt))s of \(String(format: "%.1f", expected))s, will resume: \(playbackIntent)"
        )
        reloadFromFreshStream(song, resumeAt: resumeAt, autoplay: playbackIntent)
        return true
    }

    private func handleCurrentTrackEnded() {
        CleanMusicEngine.shared.playbackDidStop()
        if restartSectionAfterTrackEnd() { return }
        if activeCrossfade?.started == true, completeCrossfadeHandover() { return }
        if recoverFromEarlyTrackEnd() { return }
        finishListening(.finished)
        recordPlaybackEvent(
            .trackEnded,
            song: current,
            message: "Track ended",
            detail: "repeat: \(repeatMode), sleep at song end: \(sleepAtSongEnd)"
        )
        if sleepAtSongEnd {
            sleepAtSongEnd = false
            if index + 1 < queue.count {
                if let cur = current { recordQueueHistory(cur) }
                queueState.jump(to: index + 1)
                load(autoplay: false)
            } else {
                seek(to: 0, countAsUserAction: false)
            }
        } else if autoAdvanceRepeatMode == .one {
            ensureAudioSessionActive()
            seek(to: 0, countAsUserAction: false)
            if isUsingAudioEngine {
                audioEnginePlayer.play()
                isPlaying = audioEnginePlayer.isPlaying
                syncNowPlayingState()
            } else {
                player.play()
            }
        } else {
            advanceAfterTrackEnd()
        }
    }

    private var isAtQueueEnd: Bool {
        !queueState.isEmpty && index >= queueState.entries.count - 1
    }

    private var autoAdvanceRepeatMode: RepeatMode {
        afterPlaylistMode.automaticRepeatMode(from: repeatMode, atQueueEnd: isAtQueueEnd)
    }

    private func advanceAfterTrackEnd(resumingAfterAdvertisement: Bool = false) {
        cancelCrossfade()
        // AdKit is asked only at an eligible track boundary, never mid-song.
        // It fails closed for third-party streams, local files, Apple Music,
        // CarPlay, DJ, Sing, radio and disabled advertising, in which case the
        // queue advances immediately without interruption.
        if !resumingAfterAdvertisement,
           AdKitListenifyBridge.shared.beginTrackBoundaryInterceptionIfNeeded(resume: { [weak self] in
               self?.advanceAfterTrackEnd(resumingAfterAdvertisement: true)
           }) {
            isBuffering = false
            isPlaying = false
            syncNowPlayingState()
            return
        }
        guard Date() >= churnSuppressedUntil else {
            isBuffering = false
            isPlaying = false
            playbackIntent = false
            syncNowPlayingState()
            return
        }
        let outgoing = current
        quickSkipStreak = 0
        if let outgoing { StreamAudioCache.shared.touch(outgoing.videoId) }
        if queueState.advance(repeatMode: autoAdvanceRepeatMode) {
            if let outgoing { recordQueueHistory(outgoing) }
            recordPlaybackEvent(
                .queueTransition, song: outgoing,
                message: "Advanced to next track on its own",
                detail: current.map { "now playing: \($0.title)" }
            )
            load()
            saveSession()
        } else if continuePastQueueEnd() {
            saveSession()
        } else {
            isBuffering = false
            isPlaying = false
            playbackSessionEnded = true
            syncNowPlayingState()
            saveSession()
        }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        position = seconds
        if isPlaying, seconds > 0.15, let song = current {
            let offlineURL = library.offline(song.videoId)?.url
            let decision = CleanMusicEngine.shared.decision(for: song, offlineURL: offlineURL)
            let censored: Bool = {
                guard case .useProcessed = decision?.action else { return false }
                return true
            }()
            if CleanMusicEngine.shared.isActive {
                Task {
                    await CleanMusicEngine.shared.playbackDidProgress(
                        song: song,
                        analysis: decision?.analysis,
                        censored: censored
                    )
                }
            }
        }
        if isPlaying, lastSessionSaveAt.map({ Date().timeIntervalSince($0) >= 8 }) ?? true {
            saveSession()
        }
        trackListening(at: seconds)
        if !countedPlay, let song = current, seconds >= min(30, max(duration, 1) / 2) {
            countedPlay = true
            library.recordPlay(song)
            // Feeds AdKit's "songs between audio ads" frequency rule only.
            // Audio ads never reach this path and never enter listening history.
            AdKitListenifyBridge.shared.noteSongPlayed()
        }
        if let sleepAt {
            let left = sleepAt.timeIntervalSinceNow
            if left <= 0 {
                sleepNow()
            } else if sleepFadeSeconds > 0, left < Double(sleepFadeSeconds) {
                fade = Float(SleepFade.factor(remaining: left, fadeSeconds: sleepFadeSeconds))
                applyVolume()
            } else if fade != 1 {
                fade = 1
                applyVolume()
            }
        }
        // When a blend is coming, warm the incoming stream well before the crossfade task
        // reaches for it — the transition should never wait on a cold stream.
        let prefetchLead: Double = effectiveTransitionProfile.crossfades && !isSectionLooping
            ? max(25, min(45, TransitionPlanner.leadTime(profile: effectiveTransitionProfile, preroll: 4) + 6))
            : 25
        if duration > 0, (duration - seconds) < prefetchLead {
            scheduleNextStreamPrefetch()
        }
        guard !isSectionLooping else { return }
        if isUsingAudioEngine, gaplessEntryId == nil, transitionBuildTask == nil, duration > 0,
           (duration - seconds) <= max(18, TransitionPlanner.leadTime(profile: effectiveTransitionProfile, preroll: 4) + 4) {
            refreshGapless()
        }
        if isUsingAudioEngine {
            let plan = audioEnginePlayer.queuedTransition
            let active = plan.map { seconds >= $0.outgoingFadeStart } ?? false
            if active != engineCrossfadeActive {
                engineCrossfadeActive = active
                activeTransitionPlan = active ? plan : nil
                updateDiagnostics()
            }
        }
        let shouldPrefetchRecommendations = afterPlaylistMode.shouldExtendWithRecommendations(
            autoplay: autoplay,
            repeatMode: repeatMode,
            atQueueEnd: isAtQueueEnd,
            hasLivePlaylistRun: afterPlaylistRun != nil
        )
        let inPrefetchWindow = duration > 0 && ((duration - seconds) < 40 || (duration <= 40 && seconds >= 3))
        if shouldPrefetchRecommendations, inPrefetchWindow, radioTask == nil,
           radioPrefetchAttemptedEntryId != queueState.currentEntry?.id {
            radioPrefetchAttemptedEntryId = queueState.currentEntry?.id
            extendWithRadio()
        }
        startCrossfadeIfNeeded(at: seconds)
    }

    @discardableResult
    private func continuePastQueueEnd() -> Bool {
        guard autoplay else { return false }
        if afterPlaylistMode == .repeatPlaylist, restartAfterPlaylist() { return true }
        extendWithRadio(thenAdvance: true)
        return true
    }

    @discardableResult
    private func restartAfterPlaylist() -> Bool {
        guard let run = afterPlaylistRun, run.generation == afterPlaylistGeneration, !run.songs.isEmpty else { return false }
        let wasShuffled = queueState.isShuffled
        let outgoing = current
        finishListening(.skippedNext)
        if let outgoing { recordQueueHistory(outgoing) }
        recordPlaybackEvent(.queueTransition, song: outgoing, message: "Playlist finished; restarting from the first song", detail: run.songs.first?.title)
        queueState.replace(run.songs, start: 0)
        if wasShuffled { queueState.toggleShuffle() }
        load()
        saveSession()
        return true
    }

    private func clearPendingRadioAdvance() {
        radioAdvancePending = false
        pendingRadioSeedEntryId = nil
        pendingRadioSeedVideoId = nil
    }

    private func cancelRadioTask() {
        radioTask?.cancel()
        radioTask = nil
        radioTaskId = nil
        clearPendingRadioAdvance()
    }

    private func extendWithRadio(thenAdvance: Bool = false) {
        guard let seed = queue.last else { return }
        if afterPlaylistMode == .repeatPlaylist, afterPlaylistRun != nil { return }
        if thenAdvance {
            if isUsingAudioEngine {
                audioEnginePlayer.pause()
            } else {
                player.pause()
            }
            radioAdvancePending = true
            pendingRadioSeedEntryId = queueState.currentEntry?.id
            pendingRadioSeedVideoId = current?.videoId
            isBuffering = true
            isPlaying = false
            syncNowPlayingState()
        }
        guard radioTask == nil else { return }
        let taskId = UUID()
        radioTaskId = taskId
        isPreparingAfterQueue = true
        radioTask = Task { [weak self] in
            defer {
                if let self, self.radioTaskId == taskId {
                    self.radioTask = nil
                    self.radioTaskId = nil
                    self.isPreparingAfterQueue = false
                }
            }
            guard let self else { return }
            let extensionGeneration = self.afterPlaylistGeneration
            let originSnapshot = self.playbackOriginSnapshot
            let isAnchoredSearchSession = originSnapshot?.isAnchoredSearchSession == true
            let anchorSong = self.recommendationAnchorSong ?? self.current ?? seed
            let continuationSeed = originSnapshot?.queueOwnershipPolicy == .anchoredContextual ? anchorSong : seed
            let excluding = Set(self.queueState.songs.map(\.videoId))
            let allowExplicit = UserDefaults.standard.object(forKey: UserMusicRecommendationManager.explicitTuningKey) as? Bool ?? true
            let acceptsCandidate: (Song) -> Bool = { song in
                !excluding.contains(song.videoId) && (allowExplicit || song.isExplicit != true)
            }
            var selectedIds = Set<String>()
            var recommended: [Song] = []
            func appendCandidates(_ songs: [Song]) {
                for song in songs {
                    guard recommended.count < 10 else { return }
                    guard acceptsCandidate(song), selectedIds.insert(song.videoId).inserted else { continue }
                    recommended.append(song)
                }
            }

            if isAnchoredSearchSession {
                let kitRecommendations = await UserMusicRecommendationManager.shared.automaticQueueRecommendations(
                    seed: self.current,
                    anchor: anchorSong,
                    playbackOrigin: originSnapshot,
                    excluding: excluding,
                    limit: 10
                )
                guard !Task.isCancelled else { return }
                guard self.playbackOriginSnapshot == originSnapshot,
                      self.afterPlaylistGeneration == extensionGeneration,
                      self.recommendationAnchorSong?.videoId == anchorSong.videoId
                else { return }
                appendCandidates(kitRecommendations.map(\.song))
            } else {
                let recommendationsSystem = MusicRecommendationsSystem.shared
                let readyCount = thenAdvance ? await recommendationsSystem.readyCount : 0
                let prefetchCount = readyCount > 0 ? min(20, readyCount) : 20
                let prefetched = await recommendationsSystem.nextSongs(count: prefetchCount, excluding: excluding)
                guard !Task.isCancelled else { return }
                appendCandidates(prefetched)
                let waitsForAdditionalRecommendations = !thenAdvance || recommended.isEmpty
                if waitsForAdditionalRecommendations, recommended.count < 10 {
                    let kitRecommendations = await UserMusicRecommendationManager.shared.automaticQueueRecommendations(
                        seed: self.current,
                        anchor: anchorSong,
                        playbackOrigin: originSnapshot,
                        excluding: excluding,
                        limit: 10
                    )
                    guard !Task.isCancelled else { return }
                    appendCandidates(kitRecommendations.map(\.song))
                }
                if waitsForAdditionalRecommendations, recommended.count < 10 {
                    if await NetworkMonitor.shared.status.isConnected {
                        do {
                            let fetched = try await MusicRepository.radio(after: continuationSeed)
                            appendCandidates(fetched)
                        } catch {
                            guard !Task.isCancelled else { return }
                            self.recordPlaybackEvent(.radioFailed, song: continuationSeed, message: "Radio fetch failed", detail: "\(error)")
                            if recommended.isEmpty {
                                self.failPendingRadioAdvance(reason: "Couldn't load more songs")
                                return
                            }
                        }
                    } else if recommended.isEmpty {
                        self.recordPlaybackEvent(.radioAdvanceSkipped, song: continuationSeed, message: "Radio skipped while offline", detail: nil)
                        self.endPendingRadioAdvanceOffline()
                        return
                    }
                }
            }
            let fromRecommendations = !recommended.isEmpty
            let more = recommended
            guard !Task.isCancelled else { return }
            if self.radioAdvancePending, let first = more.first {
                _ = await MusicRepository.prefetchStream(for: first)
                guard !Task.isCancelled else { return }
            }
            guard self.afterPlaylistGeneration == extensionGeneration else { return }
            if isAnchoredSearchSession {
                guard self.playbackOriginSnapshot == originSnapshot,
                      self.recommendationAnchorSong?.videoId == anchorSong.videoId
                else { return }
            }
            let added = self.queueState.appendAutoplay(more)
            guard added > 0 else {
                self.recordPlaybackEvent(.radioEmpty, song: seed, message: "Radio returned no new songs", detail: nil)
                self.failPendingRadioAdvance(reason: "Couldn't load more songs")
                return
            }
            self.queueChanged()
            self.recordPlaybackEvent(
                .radioAppended,
                song: seed,
                message: fromRecommendations
                    ? "Recommendations added \(added) song\(added == 1 ? "" : "s")"
                    : "Radio added \(added) song\(added == 1 ? "" : "s")",
                detail: nil
            )
            self.firePendingRadioAdvanceIfNeeded()
        }
    }

    private func firePendingRadioAdvanceIfNeeded() {
        guard radioAdvancePending else { return }
        let seedEntryId = pendingRadioSeedEntryId
        let seedVideoId = pendingRadioSeedVideoId
        clearPendingRadioAdvance()
        guard let seedVideoId,
              current?.videoId == seedVideoId,
              (seedEntryId == nil || queueState.currentEntry?.id == seedEntryId),
              index + 1 < queue.count else {
            isBuffering = false
            syncNowPlayingState()
            recordPlaybackEvent(.radioAdvanceSkipped, song: current, message: "Pending radio advance dropped: listener moved on", detail: seedVideoId)
            return
        }
        cancelCrossfade()
        recordSkipIfEarly()
        let outgoing = current
        finishListening(.skippedNext)
        if queueState.advance(repeatMode: .off) {
            if let outgoing { recordQueueHistory(outgoing) }
            recordPlaybackEvent(.queueTransition, song: outgoing, message: "Radio landed; advanced to the next song", detail: current.map { "now playing: \($0.title)" })
            load(autoplay: true)
            saveSession()
        } else {
            recordPlaybackEvent(.unexpectedStop, song: current, message: "Radio landed but the queue is still empty", detail: nil)
            error = "Couldn't load more songs"
            isBuffering = false
            isPlaying = false
            syncNowPlayingState()
            saveSession()
        }
    }

    private func endPendingRadioAdvanceOffline() {
        guard radioAdvancePending else { return }
        clearPendingRadioAdvance()
        isBuffering = false
        isPlaying = false
        syncNowPlayingState()
        saveSession()
    }

    private func failPendingRadioAdvance(reason: String) {
        guard radioAdvancePending else { return }
        clearPendingRadioAdvance()
        recordPlaybackEvent(.unexpectedStop, song: current, message: "Playback stopped: radio could not extend the queue", detail: reason)
        error = reason
        isBuffering = false
        isPlaying = false
        syncNowPlayingState()
        saveSession()
    }

    func applyLyrics(_ text: String, source: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let song = current else { return }
        let parsed = LrcParser.parse(trimmed, durationMs: Int64(duration * 1000))
        let chosen: Lyrics = parsed.isEmpty ? .plain(trimmed, source: source) : .synced(parsed, source: source)
        rawLyrics = chosen
        lyrics = displayLyrics(chosen)
        lyricsLoading = false
        customLyricsByVideoId[song.videoId] = chosen
        enhanceWordTimingIfNeeded(for: song, sourceLyrics: chosen)
        Task { await AuthoritativeLyricsStore.shared.save(chosen, for: song.videoId) }
    }

    func importCustomLyrics(_ lrcText: String) {
        let trimmed = lrcText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let parsed = LrcParser.parse(trimmed, durationMs: Int64(duration * 1000))
        let imported: Lyrics = parsed.isEmpty
            ? .plain(trimmed, source: "Custom")
            : .synced(parsed, source: "Custom LRC")

        rawLyrics = imported
        lyrics = displayLyrics(imported)
        lyricsLoading = false
        if let song = current {
            customLyricsByVideoId[song.videoId] = imported
            enhanceWordTimingIfNeeded(for: song, sourceLyrics: imported)
            Task { await AuthoritativeLyricsStore.shared.save(imported, for: song.videoId) }
            Task(priority: .utility) {
                await LyricsTranslationManager.shared.enqueuePreparation(for: [song], priority: .nowPlaying)
            }
        }
    }

    func refreshLyrics() {
        guard let song = current else { return }
        customLyricsByVideoId.removeValue(forKey: song.videoId)
        Task {
            await AuthoritativeLyricsStore.shared.remove(for: song.videoId)
            await LyricsCache.shared.remove(videoId: song.videoId)
            guard self.current?.videoId == song.videoId else { return }
            self.loadLyrics(for: song)
        }
    }

    private func displayLyrics(_ source: Lyrics?) -> Lyrics? {
        CleanMusicEngine.shared.maskedLyrics(source)
    }

    /// Enriches already-authoritative lyrics with validated local/generated word
    /// timing. This runs independently of playback; the production renderer keeps
    /// using line timing until the validated result is ready.
    private func enhanceWordTimingIfNeeded(for song: Song, sourceLyrics: Lyrics?) {
        guard let sourceLyrics else { return }
        let staleTimingTasks = wordTimingTasks.keys.filter { $0 != song.videoId }
        for recordingID in staleTimingTasks {
            wordTimingTasks.removeValue(forKey: recordingID)?.cancel()
        }
        // Reloading or recovering the same recording must not restart or
        // cancel timing analysis that is already running. Playback recovery is
        // not a user decision to discard preparation work.
        guard wordTimingTasks[song.videoId] == nil else {
            LyricsWordTimingEngine.shared.prepareUpcoming(Array(upNext), library: library)
            return
        }
        let audioURL = library.offline(song.videoId)?.url
        let playbackDurationMs = Int64((duration > 0 ? duration : Double(song.durationMs) / 1000) * 1000)
        LyricsWordTimingEngine.shared.prepareUpcoming(Array(upNext), library: library)
        wordTimingTasks[song.videoId] = Task { [weak self] in
            guard let self else { return }
            defer { self.wordTimingTasks.removeValue(forKey: song.videoId) }
            let enhanced = await LyricsWordTimingEngine.shared.enhancedLyrics(
                for: song,
                lyrics: sourceLyrics,
                audioURL: audioURL,
                durationMs: playbackDurationMs,
                workPriority: .activePlayback
            )
            guard let enhanced,
                  !Task.isCancelled,
                  self.current?.videoId == song.videoId,
                  self.rawLyrics == sourceLyrics else { return }
            self.rawLyrics = enhanced
            self.lyrics = self.displayLyrics(enhanced)
        }
    }

    private func loadLyrics(for song: Song) {
        lyricsTask?.cancel()

        if let custom = customLyricsByVideoId[song.videoId] {
            rawLyrics = custom
            lyrics = displayLyrics(custom)
            lyricsLoading = false
            enhanceWordTimingIfNeeded(for: song, sourceLyrics: custom)
            return
        }

        lyricsLoading = true
        lyricsTask = Task { [weak self] in
            if let persistedCustom = await AuthoritativeLyricsStore.shared.lyrics(for: song.videoId) {
                guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
                self.customLyricsByVideoId[song.videoId] = persistedCustom
                self.rawLyrics = persistedCustom
                self.lyrics = self.displayLyrics(persistedCustom)
                self.lyricsLoading = false
                self.enhanceWordTimingIfNeeded(for: song, sourceLyrics: persistedCustom)
                return
            }
            if let cached = await LyricsCache.shared.get(videoId: song.videoId) {
                guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
                self.rawLyrics = cached
                self.lyrics = self.displayLyrics(cached)
                self.lyricsLoading = false
                self.enhanceWordTimingIfNeeded(for: song, sourceLyrics: cached)
                return
            }
            guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
            self.rawLyrics = nil
            self.lyrics = nil
            let found = try? await LyricsCache.shared.fetch(
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                durationMs: song.durationMs
            )
            guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
            self.rawLyrics = found
            self.lyrics = self.displayLyrics(found)
            self.lyricsLoading = false
            self.enhanceWordTimingIfNeeded(for: song, sourceLyrics: found)
        }
    }

    private func recordPlaybackEvent(
        _ kind: PlaybackDiagnosticsEvent.Kind,
        song: Song? = nil,
        message: String,
        detail: String? = nil
    ) {
        let event = PlaybackDiagnosticsEvent(
            kind: kind,
            songTitle: song?.title,
            songArtist: song?.artist,
            videoId: song?.videoId,
            message: message,
            detail: detail
        )
        PlaybackDiagnosticsLog.shared.record(event)
        playbackDiagnosticsEvents.append(event)
        if playbackDiagnosticsEvents.count > 100 {
            playbackDiagnosticsEvents.removeFirst(playbackDiagnosticsEvents.count - 100)
        }
    }

    private static func errorLogSummary(for item: AVPlayerItem?) -> String? {
        guard let events = item?.errorLog()?.events, !events.isEmpty else { return nil }
        let lines = events.suffix(3).compactMap { event -> String? in
            guard let uri = event.uri else { return nil }
            return "\(uri) [\(event.errorStatusCode)]\(event.errorComment.map { " \($0)" } ?? "")"
        }
        return lines.isEmpty ? nil : lines.joined(separator: "; ")
    }

    private static func accessLogSummary(for item: AVPlayerItem?) -> String? {
        guard let event = item?.accessLog()?.events.last else { return nil }
        return "last segment: \(event.uri ?? "?"), \(event.numberOfBytesTransferred) bytes, \(Int(event.observedBitrate)) bps"
    }

    private static let streamLoadMaxAttempts = 2

    private static func isRetryableStreamError(_ error: Error) -> Bool {
        if let failure = error as? Innertube.Failure {
            switch failure {
            case .rateLimited: return true
            case let .badResponse(code): return code == 429 || code == 408 || (500..<600).contains(code)
            case .unplayable, .noStream: return false
            }
        }
        if error is CancellationError { return false }
        return (error as NSError).domain == NSURLErrorDomain
    }

    private func updateDiagnostics(
        codec: String? = nil,
        bitrateKbps: Int? = nil,
        isHLS: Bool? = nil,
        isOffline: Bool? = nil,
        loudnessDb: Double? = nil
    ) {
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "Speaker"
        refreshEffectsPipeline(isHLS: isHLS ?? diagnostics.isHLS)
        diagnostics = AudioDiagnostics(
            codec: codec ?? diagnostics.codec,
            bitrateKbps: bitrateKbps ?? diagnostics.bitrateKbps,
            isHLS: isHLS ?? diagnostics.isHLS,
            isOffline: isOffline ?? diagnostics.isOffline,
            outputRoute: route,
            isEqualizerActive: isEqualizerActive,
            isCrossfadeActive: isCrossfading || engineCrossfadeActive,
            loudnessDb: loudnessDb ?? diagnostics.loudnessDb,
            replayGainDb: loudnessNormalization ? currentReplayGain?.gainDb : nil,
            replayGainPeak: loudnessNormalization ? currentReplayGain?.peak : nil,
            replayGainSource: loudnessNormalization ? currentReplayGain?.source : nil,
            isGaplessQueued: isUsingAudioEngine && gaplessEntryId != nil,
            normalizationGainDb: loudnessGain.basis == .off || loudnessGain.basis == .unmeasured ? nil : loudnessGain.gainDb,
            normalizationBasis: loudnessGain.basis.rawValue,
            effectsPipeline: effectsPipeline
        )
    }

    private static func parseCodec(from mimeType: String?, isHLS: Bool) -> String? {
        if let mime = mimeType?.lowercased() {
            if mime.contains("opus") { return "Opus" }
            if mime.contains("flac") { return "FLAC" }
            if mime.contains("mp4a") || mime.contains("mp4") || mime.contains("aac") { return "AAC" }
            if mime.contains("mpeg") || mime.contains("mp3") { return "MP3" }
        }
        return isHLS ? "HLS" : nil
    }

    private static func inferLocalCodec(from url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "m4a", "aac", "mp4": return "AAC"
        case "mp3": return "MP3"
        case "flac": return "FLAC"
        case "wav": return "PCM"
        case "aiff", "aif": return "AIFF"
        case "opus": return "Opus"
        default: return nil
        }
    }

    private static func localAudioFacts(url: URL) -> (channels: Int, isLossless: Bool) {
        var fileID: AudioFileID?
        if AudioFileOpenURL(url as CFURL, .readPermission, 0, &fileID) == noErr, let fileID {
            defer { AudioFileClose(fileID) }
            var asbd = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            if AudioFileGetProperty(fileID, kAudioFilePropertyDataFormat, &size, &asbd) == noErr {
                let lossless: Bool
                switch asbd.mFormatID {
                case kAudioFormatFLAC, kAudioFormatAppleLossless, kAudioFormatLinearPCM:
                    lossless = true
                default:
                    lossless = false
                }
                return (max(1, Int(asbd.mChannelsPerFrame)), lossless)
            }
        }
        let ext = url.pathExtension.lowercased()
        return (2, ["flac", "wav", "aiff", "aif"].contains(ext))
    }

    private static func inferLocalBitrateKbps(url: URL, duration: Double) -> Int? {
        guard duration > 0,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = (attrs[.size] as? NSNumber)?.doubleValue, bytes > 0 else { return nil }
        return max(1, Int((bytes * 8.0 / duration) / 1000.0))
    }

    private static func peakBitrate(for quality: String) -> Double? {
        switch quality.lowercased() {
        case "low": return 64_000
        case "medium": return 128_000
        default: return nil
        }
    }

    @discardableResult
    private func ensureAudioSessionActive() -> Bool {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .default || session.routeSharingPolicy != .longFormAudio {
            do {
                try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            } catch {
                recordPlaybackEvent(.sessionActivationFailed, message: "Could not set the playback audio session category", detail: "\(error)")
                return false
            }
        }
        do {
            try session.setActive(true)
        } catch {
            recordPlaybackEvent(.sessionActivationFailed, message: "Could not activate the audio session", detail: "\(error)")
            return false
        }
        return true
    }

    private var interfaceSoundHasSession = false

    func lendAudioSessionToInterfaceSound() {
        let session = AVAudioSession.sharedInstance()
        guard !interfaceSoundHasSession, current == nil, !isPlaying, session.category == .playback else { return }
        do {
            try session.setCategory(.ambient, mode: .default, policy: .default)
            interfaceSoundHasSession = true
        } catch {
            recordPlaybackEvent(.sessionActivationFailed, message: "Could not lend the audio session to an interface sound", detail: "\(error)")
        }
    }

    func reclaimAudioSessionFromInterfaceSound() {
        guard interfaceSoundHasSession else { return }
        interfaceSoundHasSession = false
        let session = AVAudioSession.sharedInstance()
        guard session.category == .ambient else { return }
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        } catch {
            recordPlaybackEvent(.sessionActivationFailed, message: "Could not restore the playback audio session category", detail: "\(error)")
        }
    }

    private func configureSession() {
        ensureAudioSessionActive()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let opts = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                guard let self else { return }
                switch type {
                case .began:
                    self.wasInterruptedWhilePlaying = self.isPlaying
                    self.recordPlaybackEvent(
                        .interruptionBegan,
                        song: self.current,
                        message: "Audio interruption began",
                        detail: "was playing: \(self.isPlaying)"
                    )
                    if self.isPlaying { self.pausePreservingIntent() }
                case .ended:
                    let systemSaysResume = opts.map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
                    let wasPlaying = self.wasInterruptedWhilePlaying
                    let shouldResume = wasPlaying && self.playbackIntent && systemSaysResume
                    self.wasInterruptedWhilePlaying = false
                    self.recordPlaybackEvent(
                        .interruptionEnded,
                        song: self.current,
                        message: "Audio interruption ended",
                        detail: "resume: \(shouldResume) (was playing: \(wasPlaying), intent: \(self.playbackIntent), system shouldResume: \(systemSaysResume))"
                    )
                    if shouldResume {
                        self.playbackIntent = true
                        self.ensureAudioSessionActive()
                        if self.isUsingAudioEngine {
                            self.audioEnginePlayer.play()
                            self.isPlaying = self.audioEnginePlayer.isPlaying
                            self.syncNowPlayingState()
                        } else {
                            self.player.play()
                        }
                    }
                @unknown default:
                    break
                }
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                guard let self else { return }
                if let raw, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable {
                    self.pause()
                }
                let voicing = AudioOutputRoute.currentVoicing
                if voicing != self.outputVoicing {
                    self.outputVoicing = voicing
                    self.applyAudioPreferences()
                }
                self.updateDiagnostics()
                self.syncNowPlayingState()
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.verifyPlaybackAfterForeground()
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recordPlaybackEvent(.mediaServicesReset, song: self.current, message: "Media services were reset; rebuilding the pipeline", detail: "will resume: \(self.playbackIntent)")
                self.ensureAudioSessionActive()
                if self.isUsingAudioEngine {
                    self.audioEnginePlayer.handleMediaServicesReset()
                    self.isPlaying = self.audioEnginePlayer.isPlaying
                    self.syncNowPlayingState()
                } else if self.current != nil {
                    let shouldPlay = self.playbackIntent
                    let resumeAt = self.position
                    self.configureAVPlayer(AVPlayer())
                    self.load(autoplay: shouldPlay, seekTo: resumeAt)
                }
            }
        }
    }

    private func verifyPlaybackAfterForeground() {
        guard playbackIntent, !wasInterruptedWhilePlaying, !isUsingAudioEngine, let song = current, player.currentItem != nil else { return }
        let before = position
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.playbackIntent, !self.wasInterruptedWhilePlaying, !self.isUsingAudioEngine,
                  self.current?.videoId == song.videoId, abs(self.position - before) < 0.25 else { return }
            self.recordPlaybackEvent(
                .recoveryAttempt,
                song: song,
                message: "Playback wasn't advancing after returning to the app; reloading the stream",
                detail: Self.accessLogSummary(for: self.player.currentItem)
            )
            self.reloadFromFreshStream(song, resumeAt: self.position, autoplay: true)
        }
    }

    private nonisolated static func performRemoteCommand(
        _ action: @escaping @MainActor @Sendable () -> Void
    ) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { action() }
        } else {
            Task { @MainActor in action() }
        }
    }

    private func configureRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            Self.performRemoteCommand {
                guard self?.advertisementPlaybackActive != true else { return }
                if RadioPlaybackManager.shared.isActive {
                    RadioPlaybackManager.shared.resume()
                } else if self?.isPlaying == false {
                    self?.resume()
                }
            }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Self.performRemoteCommand {
                guard self?.advertisementPlaybackActive != true else { return }
                if RadioPlaybackManager.shared.isActive {
                    RadioPlaybackManager.shared.pause()
                } else {
                    self?.pause()
                }
            }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Self.performRemoteCommand {
                guard self?.advertisementPlaybackActive != true else { return }
                if RadioPlaybackManager.shared.isActive {
                    RadioPlaybackManager.shared.toggle()
                } else {
                    self?.toggle()
                }
            }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    guard !RadioPlaybackManager.shared.isActive, self?.advertisementPlaybackActive != true else { return .noSuchContent }
                    self?.next()
                    return .success
                }
            }
            Self.performRemoteCommand {
                guard !RadioPlaybackManager.shared.isActive, self?.advertisementPlaybackActive != true else { return }
                self?.next()
            }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    guard !RadioPlaybackManager.shared.isActive, self?.advertisementPlaybackActive != true else { return .noSuchContent }
                    self?.previous()
                    return .success
                }
            }
            Self.performRemoteCommand {
                guard !RadioPlaybackManager.shared.isActive, self?.advertisementPlaybackActive != true else { return }
                self?.previous()
            }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard Thread.isMainThread else { return .commandFailed }
            return MainActor.assumeIsolated {
                guard !RadioPlaybackManager.shared.isActive, self?.advertisementPlaybackActive != true else { return .noSuchContent }
                guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                self?.seek(to: e.positionTime)
                return .success
            }
        }
    }

    private func syncNowPlayingState() {
        if !isUsingAudioEngine, let item = player.currentItem, item.status != .readyToPlay {
            isPlaying = false
        }
        updateNowPlaying()
    }

    func updateNowPlaying() {
        defer { AppPlaybackBridge.shared.syncWidgetSnapshot() }
        guard !RadioPlaybackManager.shared.isActive else { return }
        if isPlaying { publishedPlaybackSinceLaunch = true }
        if !publishedPlaybackSinceLaunch {
            MotionArtworkManager.shared.clearNowPlaying()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            #if DEBUG
            NSLog("[OpenTuneNowPlaying] cleared (no playback this launch)")
            #endif
            return
        }
        guard let song = current else {
            MotionArtworkManager.shared.clearNowPlaying()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: nowPlayingArtistOverride?(song) ?? song.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: precisePosition,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speed) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(speed),
        ]
        if let album = song.albumName { info[MPMediaItemPropertyAlbumTitle] = album }
        if let isrc = currentSongISRC { info[MPNowPlayingInfoPropertyInternationalStandardRecordingCode] = isrc }
        if #available(iOS 26.0, *) {
            info.merge(MotionArtworkManager.shared.nowPlayingAnimatedArtworkInfo(for: song)) { _, new in new }
        }
        let existing = MPNowPlayingInfoCenter.default().nowPlayingInfo
        if artworkFor == song.videoId, let art = existing?[MPMediaItemPropertyArtwork] { info[MPMediaItemPropertyArtwork] = art }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        #if DEBUG
        NSLog("[OpenTuneNowPlaying] publish %@ playing=%@ rate=%.2f", song.title, isPlaying ? "yes" : "no", isPlaying ? Double(speed) : 0.0)
        #endif
        if artworkFor != song.videoId, let url = song.thumbnailUrl.artworkAt(Art.header) {
            artworkFor = song.videoId
            Task { [weak self] in
                guard let image = await ArtworkCache.shared.image(for: url, maxPixelSize: Art.header, priority: .activePlayback) else { return }
                let artwork = Self.makeArtwork(image)
                await MainActor.run {
                    guard let self, self.current?.videoId == song.videoId else { return }
                    var now = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? info
                    now[MPMediaItemPropertyArtwork] = artwork
                    now[MPNowPlayingInfoPropertyPlaybackRate] = self.isPlaying ? Double(self.speed) : 0.0
                    now[MPNowPlayingInfoPropertyElapsedPlaybackTime] = self.precisePosition
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = now
                    MPNowPlayingInfoCenter.default().playbackState = self.isPlaying ? .playing : .paused
                }
            }
        }
    }

    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private static func describe(_ error: Error?) -> String {
        guard let ns = error as NSError? else { return "Couldn't play this song" }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            let reason = underlying.localizedFailureReason ?? underlying.localizedDescription
            if !reason.isEmpty { return reason }
        }
        return ns.localizedDescription
    }
}

final class StreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private static let scheme = "opentune-stream"
    private let videoId: String
    private var currentURL: URL
    private var currentHeaders: [String: String]
    private var knownLength: Int64?
    private let lock = NSLock()
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var refreshTask: Task<URL?, Never>?

    static func proxyURL(for url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.scheme = scheme
        return components.url ?? url
    }

    init(videoId: String, url: URL, headers: [String: String], contentLength: Int64?) {
        self.videoId = videoId
        self.currentURL = url
        self.currentHeaders = headers
        self.knownLength = contentLength
    }

    private func snapshotStreamState() -> (url: URL, headers: [String: String], length: Int64?) {
        lock.withLock { (currentURL, currentHeaders, knownLength) }
    }

    private func refreshExpiredStreamURL() async -> Bool {
        let task: Task<URL?, Never> = lock.withLock {
            if let existing = refreshTask { return existing }
            let created = Task<URL?, Never> { [weak self, videoId] in
                await Innertube.shared.reportStreamBlocked(videoId)
                guard let fresh = try? await Innertube.shared.stream(videoId, forceRefresh: true), !fresh.isHLS else {
                    return nil
                }
                let known = self?.lock.withLock { self?.knownLength }
                if let known, let length = fresh.contentLength, known != length { return nil }
                self?.lock.withLock {
                    self?.currentURL = fresh.url
                    self?.currentHeaders = fresh.headers
                    if let cl = fresh.contentLength { self?.knownLength = cl }
                }
                return fresh.url
            }
            refreshTask = created
            return created
        }
        let refreshedURL = await task.value
        lock.withLock { refreshTask = nil }
        return refreshedURL != nil
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let key = ObjectIdentifier(loadingRequest)
        let task = Task {
            defer { self.lock.withLock { _ = self.tasks.removeValue(forKey: key) } }
            do {
                let infoReq = loadingRequest.contentInformationRequest
                let dataReq = loadingRequest.dataRequest
                var offset = dataReq?.requestedOffset ?? 0
                var remaining = Int64(dataReq?.requestedLength ?? 2)
                if infoReq != nil && dataReq == nil { remaining = 2 }
                if let infoReq {
                    let knownTotal = StreamAudioCache.shared.expectedLength(for: videoId) ?? snapshotStreamState().length
                    if let knownTotal, knownTotal > 0 {
                        infoReq.isByteRangeAccessSupported = true
                        infoReq.contentType = UTType.mpeg4Audio.identifier
                        infoReq.contentLength = knownTotal
                        if dataReq == nil {
                            loadingRequest.finishLoading()
                            return
                        }
                    }
                }
                var refreshes = 0

                while remaining > 0 {
                    try Task.checkCancellation()
                    // Small first chunks let AVPlayer start on a few seconds of
                    // audio instead of waiting for a full 512 KB range.
                    let chunkSize: Int64 = offset < 64 * 1024 ? 64 * 1024 : (offset < 512 * 1024 ? 128 * 1024 : 512 * 1024)
                    let step = min(chunkSize, remaining)
                    // Serve the temporary cache first so prewarmed and already
                    // heard songs start without touching the network.
                    let cached = StreamAudioCache.shared.read(videoId: videoId, offset: offset, length: step)
                    if !cached.isEmpty {
                        dataReq?.respond(with: cached)
                        offset += Int64(cached.count)
                        remaining -= Int64(cached.count)
                        continue
                    }
                    let end = offset + step - 1
                    let snapshot = snapshotStreamState()
                    var req = URLRequest(url: snapshot.url, timeoutInterval: 25)
                    for (k, v) in snapshot.headers { req.setValue(v, forHTTPHeaderField: k) }
                    req.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
                    let (raw, response) = try await fetchWithTransientRetry(req)
                    let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                    if (code == 403 || code == 410), refreshes < 2 {
                        refreshes += 1
                        if await refreshExpiredStreamURL() {
                            continue
                        }
                    }
                    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        throw NSError(
                            domain: "StreamResourceLoader",
                            code: code,
                            userInfo: [NSLocalizedDescriptionKey: "Stream returned HTTP \(code)"]
                        )
                    }
                    var totalLength: Int64?
                    if let cr = http.value(forHTTPHeaderField: "Content-Range"),
                       let total = cr.split(separator: "/").last.flatMap({ Int64($0) }) {
                        totalLength = total
                    } else if let known = snapshot.length {
                        totalLength = known
                    }
                    var data = raw
                    if http.statusCode == 200 && offset > 0 {
                        let count = raw.count
                        if Int(offset) < count {
                            data = raw.subdata(in: Int(offset)..<count)
                        } else {
                            data = Data()
                        }
                    } else if http.statusCode == 200 {
                        totalLength = Int64(raw.count)
                    }
                    if let infoReq {
                        infoReq.isByteRangeAccessSupported = true
                        infoReq.contentType = UTType.mpeg4Audio.identifier
                        if let totalLength {
                            infoReq.contentLength = totalLength
                        }
                    }
                    if let dataReq {
                        dataReq.respond(with: data)
                    }
                    StreamAudioCache.shared.store(videoId: videoId, offset: offset, data: data, expectedLength: totalLength)
                    offset += Int64(data.count)
                    remaining -= Int64(data.count)
                    // Serving one live network chunk per request lets AVPlayer
                    // start playing after the first small range instead of
                    // waiting for the whole file to download. AVPlayer asks
                    // for the next range as it needs it.
                    if !snapshot.headers.isEmpty, remaining > 0 {
                        loadingRequest.finishLoading()
                        return
                    }
                    if Int64(data.count) < step { break }
                }
                loadingRequest.finishLoading()
            } catch is CancellationError {
            } catch {
                loadingRequest.finishLoading(with: error)
            }
        }
        lock.withLock { tasks[key] = task }
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        lock.withLock { tasks.removeValue(forKey: key) }?.cancel()
    }

    private func fetchWithTransientRetry(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var lastError: Error?
        for attempt in 0..<3 {
            try Task.checkCancellation()
            do {
                let (data, response) = try await OpenTuneNetwork.mediaSession.data(for: request)
                if let http = response as? HTTPURLResponse {
                    if http.statusCode == 429 && attempt < 2 {
                        let wait = min(5.0, RetryPolicy.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After")) ?? Double(attempt + 1))
                        try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                        continue
                    }
                    if (500..<600).contains(http.statusCode), attempt < 2 {
                        try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
                        continue
                    }
                }
                return (data, response)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if attempt < 2 {
                    try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
                    continue
                }
            }
        }
        throw lastError ?? URLError(.unknown)
    }
}

private final class WeakPlayerBox: @unchecked Sendable {
    weak var player: Player?
    init(_ player: Player) { self.player = player }
}

// MARK: - AdKit audio advertisement host

@MainActor
extension Player: AKAdPlaybackHost {
    func suspendPlaybackForAdvertisement() -> AKAdHostPlaybackSnapshot {
        let wasPlaying = isPlaying || playbackIntent
        let snapshot = AKAdHostPlaybackSnapshot(
            wasPlaying: wasPlaying,
            position: precisePosition,
            trackIdentifier: current?.videoId
        )
        advertisementPlaybackActive = true
        playbackIntent = false
        cancelCrossfade()
        if isUsingAudioEngine {
            audioEnginePlayer.pause()
        } else {
            player.pause()
        }
        position = snapshot.position
        pausedPlaybackPosition = snapshot.position
        isPlaying = false
        syncNowPlayingState()
        saveSession()
        return snapshot
    }

    func restorePlaybackAfterAdvertisement(_ snapshot: AKAdHostPlaybackSnapshot, resume: Bool) {
        advertisementPlaybackActive = false
        pausedPlaybackPosition = snapshot.position
        guard snapshot.wasPlaying else {
            playbackIntent = false
            return
        }
        playbackIntent = true
        // Track-boundary ads let the queue advance instead of resuming the
        // finished song. Debug ads and disabled-ad restores resume music here.
        guard resume else { return }
        self.resume()
    }

    func setMusicRemoteCommandsEnabled(_ enabled: Bool) {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = enabled
        center.pauseCommand.isEnabled = enabled
        center.togglePlayPauseCommand.isEnabled = enabled
        center.nextTrackCommand.isEnabled = enabled
        center.previousTrackCommand.isEnabled = enabled
        center.changePlaybackPositionCommand.isEnabled = enabled
    }

    func publishNowPlayingMetadataForRestoredPlayback() {
        updateNowPlaying()
    }
}
