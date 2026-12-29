import AVFoundation
import Combine
import CoreHaptics
import MediaAccessibility
import OpenTuneCore
import UIKit

public enum MusicHapticsMode: String, Sendable {
    case system
    case audioReactive
    case none
}

public enum MusicHapticsUnavailableReason: String, Sendable {
    case deviceUnsupported
    case appDisabled
    case systemSettingOff
    case noISRCOnTrack
    case noHapticTrackForRecording
    case noLocalAudio
    case backgrounded
    case preparing
    case streamingOnCellular
    case analysisFailed
    case nothingPlaying
    case noVocalsInSong
}

/// What the on-device timeline plays. Full Mix follows every detected onset;
/// Vocals Only keeps only the events carried by the vocal band.
public enum MusicHapticsMixMode: String, CaseIterable, Identifiable, Sendable {
    case fullMix
    case vocalsOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fullMix: return String(localized: "Full Mix")
        case .vocalsOnly: return String(localized: "Vocals Only")
        }
    }

    public var detail: String {
        switch self {
        case .fullMix:
            return String(localized: "Feel the rhythm, vocals, and instrumental elements of supported songs.")
        case .vocalsOnly:
            return String(localized: "Play haptics only for vocals or vocal-like melodies.")
        }
    }
}

public enum MusicHapticsStrength: String, CaseIterable, Identifiable, Sendable {
    case light
    case medium
    case strong

    public var id: String { rawValue }

    /// Starting values from the design brief. These are calibrated on device,
    /// not by the simulator — see the project report.
    public var scale: Float {
        switch self {
        case .light: return 0.25
        case .medium: return 0.55
        case .strong: return 0.90
        }
    }

    public var title: String {
        switch self {
        case .light: return String(localized: "Light")
        case .medium: return String(localized: "Medium")
        case .strong: return String(localized: "Strong")
        }
    }

    public var ringCount: Int {
        switch self {
        case .light: return 1
        case .medium: return 2
        case .strong: return 3
        }
    }
}

public enum MusicHapticsSampleState: Equatable, Sendable {
    case idle
    case loading
    case playing
    case unavailable
}

@MainActor
public final class MusicHapticsManager: ObservableObject {

    public static let systemEnabledKey = "haptics.music.enabled"
    public static let audioReactiveEnabledKey = "haptics.audioReactive.enabled"
    public static let streamedSongsKey = "haptics.audioReactive.streamedSongs"
    public static let strengthKey = "haptics.audioReactive.strength"
    public static let mixModeKey = "haptics.mixMode"
    public static let sampleSongKey = "haptics.sample.song"

    public static let sampleTitle = "Janice STFU"
    public static let sampleArtist = "Drake"
    public static let sampleDuration: Double = 30

    @Published public private(set) var isSupported: Bool
    @Published public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            UserDefaults.standard.set(isEnabled, forKey: Self.systemEnabledKey)
            if !isEnabled { stopSample(restore: true) }
            trackDidChange()
        }
    }
    @Published public private(set) var systemSettingOn: Bool
    @Published public private(set) var currentTrackHasISRC: Bool = false
    @Published public private(set) var systemHapticTrackAvailable: Bool?
    @Published public private(set) var isSystemHapticTrackPlaying: Bool = false
    @Published public var isAudioReactiveEnabled: Bool {
        didSet {
            guard isAudioReactiveEnabled != oldValue else { return }
            UserDefaults.standard.set(isAudioReactiveEnabled, forKey: Self.audioReactiveEnabledKey)
            reevaluate()
        }
    }
    @Published public var analyzesStreamedSongs: Bool {
        didSet {
            guard analyzesStreamedSongs != oldValue else { return }
            UserDefaults.standard.set(analyzesStreamedSongs, forKey: Self.streamedSongsKey)
            timelineFailure = nil
            reevaluate()
        }
    }
    @Published public var strength: MusicHapticsStrength {
        didSet {
            guard strength != oldValue else { return }
            UserDefaults.standard.set(strength.rawValue, forKey: Self.strengthKey)
            timelinePlayer.strength = strength.scale
        }
    }
    @Published public var mixMode: MusicHapticsMixMode {
        didSet {
            guard mixMode != oldValue else { return }
            UserDefaults.standard.set(mixMode.rawValue, forKey: Self.mixModeKey)
            timelinePlayer.setMixMode(mixMode)
            if !isSampleActive { reevaluate() }
        }
    }
    @Published public private(set) var isAudioReactiveActive: Bool = false
    @Published public private(set) var activeMode: MusicHapticsMode = .none
    @Published public private(set) var unavailableReason: MusicHapticsUnavailableReason?

    // Play Sample
    @Published public private(set) var sampleState: MusicHapticsSampleState = .idle
    @Published public private(set) var sampleProgress: Double = 0
    @Published public var sampleMessage: String?

    private let player: Player
    private let library: Library
    private var cancellables: Set<AnyCancellable> = []
    private var notificationTokens: [NSObjectProtocol] = []
    private var statusObserverToken: (any NSCopying)?
    private var isForeground: Bool = true

    private var availabilityCache: [String: Bool] = [:]
    private var pendingAvailabilityISRC: String?
    private var isrcTask: Task<Void, Never>?
    private var isrcLookupPending = false
    private var trackedVideoId: String?

    private let mainPositionProvider: @MainActor () -> Double
    private let mainRateProvider: @MainActor () -> Float
    private let timelinePlayer: HapticTimelinePlayer
    private var timelineTask: Task<Void, Never>?
    private var timelineVideoId: String?
    private var timeline: [HapticEvent]?
    private var timelineFailure: MusicHapticsUnavailableReason?

    private var previewToken = 0
    private var previewTask: Task<Void, Never>?

    private var resolvedSampleSong: Song?
    /// The resolved sample stream is reused for a short window so repeat
    /// sample plays do not look the song up in the catalogue again.
    private var sampleStream: (stream: Innertube.Stream, resolvedAt: Date)?
    private var samplePlayer: AVPlayer?
    private var sampleTimeObserver: Any?
    private var sampleObservers: [NSObjectProtocol] = []
    private var sampleTask: Task<Void, Never>?
    private var sampleHapticsTask: Task<Void, Never>?
    private var sampleTimelineEvents: [HapticEvent]?
    private var sampleHapticsRunning = false
    private var samplePosition: Double = 0
    private var sampleGeneration = 0
    private var resumesMainAfterSample = false

    init(player: Player, library: Library) {
        self.player = player
        self.library = library
        let defaults = UserDefaults.standard
        self.isSupported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        self.isEnabled = defaults.object(forKey: Self.systemEnabledKey) as? Bool ?? true
        self.isAudioReactiveEnabled = defaults.object(forKey: Self.audioReactiveEnabledKey) as? Bool ?? true
        self.analyzesStreamedSongs = defaults.object(forKey: Self.streamedSongsKey) as? Bool ?? true
        let savedStrength = defaults.string(forKey: Self.strengthKey).flatMap(MusicHapticsStrength.init(rawValue:)) ?? .strong
        self.strength = savedStrength
        let savedMix = defaults.string(forKey: Self.mixModeKey).flatMap(MusicHapticsMixMode.init(rawValue:)) ?? .fullMix
        self.mixMode = savedMix
        self.systemSettingOn = MAMusicHapticsManager.shared.isActive
        self.mainPositionProvider = { [weak player] in player?.precisePosition ?? 0 }
        self.mainRateProvider = { [weak player] in player?.speed ?? 1 }
        self.timelinePlayer = HapticTimelinePlayer(
            positionProvider: { [weak player] in player?.precisePosition ?? 0 },
            rateProvider: { [weak player] in player?.speed ?? 1 }
        )
        timelinePlayer.strength = savedStrength.scale
        timelinePlayer.mixMode = savedMix
        if let data = defaults.data(forKey: Self.sampleSongKey),
           let saved = try? JSONDecoder().decode(Song.self, from: data) {
            self.resolvedSampleSong = saved
        }

        player.$isPlaying
            .removeDuplicates()
            .sink { [weak self] playing in
                Task { @MainActor in
                    guard let self else { return }
                    // A newer playback action while the sample is up wins over
                    // the sample: stop it and never restore the old state.
                    if playing, self.isSampleActive {
                        self.stopSample(restore: false)
                        return
                    }
                    self.reevaluate()
                }
            }
            .store(in: &cancellables)
        player.$queueState
            .map { $0.current?.videoId }
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.trackDidChange() } }
            .store(in: &cancellables)
        library.$downloads
            .map { Set($0.map(\.song.videoId)) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.timeline == nil else { return }
                    self.timelineFailure = nil
                    self.reevaluate()
                }
            }
            .store(in: &cancellables)

        notificationTokens.append(
            NotificationCenter.default.addObserver(
                forName: MAMusicHapticsManager.activeStatusDidChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.systemSettingDidChange() }
            }
        )
        notificationTokens.append(
            NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.didEnterBackground() }
            }
        )
        notificationTokens.append(
            NotificationCenter.default.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.willEnterForeground() }
            }
        )
        notificationTokens.append(
            NotificationCenter.default.addObserver(
                forName: .openTuneMemoryPressure,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.availabilityCache.removeAll()
                }
            }
        )

        statusObserverToken = MAMusicHapticsManager.shared.addStatusObserver { [weak self] code, playing in
            Task { @MainActor in self?.systemPlaybackStatusChanged(code: code, playing: playing) }
        }

        trackDidChange()
    }

    isolated deinit {
        if let token = statusObserverToken {
            MAMusicHapticsManager.shared.removeStatusObserver(token)
        }
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        for observer in sampleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        isrcTask?.cancel()
        timelineTask?.cancel()
        timelinePlayer.stop()
        previewTask?.cancel()
        sampleTask?.cancel()
        sampleHapticsTask?.cancel()
        cancellables.removeAll()
    }

    private var usesSystemHaptics: Bool { isSupported && isEnabled && systemSettingOn }

    private var isSampleActive: Bool { sampleState == .loading || sampleState == .playing }

    // MARK: - Track evaluation

    private func trackDidChange() {
        if isSampleActive { stopSample(restore: false) }
        let song = player.current
        trackedVideoId = song?.videoId
        isrcTask?.cancel()
        isrcTask = nil
        isrcLookupPending = false
        pendingAvailabilityISRC = nil
        currentTrackHasISRC = false
        systemHapticTrackAvailable = nil
        isSystemHapticTrackPlaying = false
        if !usesSystemHaptics {
            player.clearPublishedISRC()
        }
        if timelineVideoId != song?.videoId {
            timelineTask?.cancel()
            timelineTask = nil
            timeline = nil
            timelineFailure = nil
            timelineVideoId = song?.videoId
        }
        stopFallback()

        if let song, usesSystemHaptics, !song.isLocalTrack {
            isrcLookupPending = true
            let videoId = song.videoId
            isrcTask = Task { [weak self] in
                let isrc = await ISRCResolver.shared.isrc(for: song)
                guard !Task.isCancelled, let self, self.trackedVideoId == videoId else { return }
                self.isrcDidResolve(isrc, videoId: videoId)
            }
        }
        reevaluate()
    }

    private func isrcDidResolve(_ isrc: String?, videoId: String) {
        isrcLookupPending = false
        currentTrackHasISRC = isrc != nil
        player.setISRC(isrc, for: videoId)
        guard let isrc else {
            reevaluate()
            return
        }
        if let cached = availabilityCache[videoId] {
            systemHapticTrackAvailable = cached
            reevaluate()
            return
        }
        pendingAvailabilityISRC = isrc
        MAMusicHapticsManager.shared.checkHapticTrackAvailabilityForMedia(matchingCode: isrc) { [weak self] available in
            Task { @MainActor in self?.availabilityDidReturn(isrc: isrc, available: available) }
        }
        reevaluate()
    }

    private func availabilityDidReturn(isrc: String, available: Bool) {
        guard pendingAvailabilityISRC == isrc else { return }
        pendingAvailabilityISRC = nil
        if let videoId = player.current?.videoId {
            if availabilityCache.count >= 256, let firstKey = availabilityCache.keys.first {
                availabilityCache.removeValue(forKey: firstKey)
            }
            availabilityCache[videoId] = available
        }
        systemHapticTrackAvailable = available
        reevaluate()
    }

    private func systemSettingDidChange() {
        systemSettingOn = MAMusicHapticsManager.shared.isActive
        trackDidChange()
    }

    private func systemPlaybackStatusChanged(code: String, playing: Bool) {
        guard let isrc = player.currentSongISRC, code == isrc else {
            if playing == false { isSystemHapticTrackPlaying = false }
            return
        }
        isSystemHapticTrackPlaying = playing
        reevaluate()
    }

    private func didEnterBackground() {
        isForeground = false
        reevaluate()
    }

    private func willEnterForeground() {
        isForeground = true
        if timelineFailure == .backgrounded { timelineFailure = nil }
        reevaluate()
    }

    private var systemDecisionPending: Bool {
        usesSystemHaptics && (isrcLookupPending || pendingAvailabilityISRC != nil)
    }

    private func reevaluate() {
        guard isSupported else {
            finish(.none, reason: .deviceUnsupported)
            return
        }
        guard isEnabled else {
            finish(.none, reason: .appDisabled)
            return
        }
        // The sample owns the haptic engine while it plays.
        if isSampleActive { return }
        guard let song = player.current else {
            finish(.none, reason: .nothingPlaying)
            return
        }
        if usesSystemHaptics, systemHapticTrackAvailable == true {
            finish(player.isPlaying ? .system : .none, reason: nil)
            return
        }
        if systemDecisionPending {
            finish(.none, reason: .preparing)
            return
        }

        let systemReason: MusicHapticsUnavailableReason
        if !systemSettingOn {
            systemReason = .systemSettingOff
        } else if !currentTrackHasISRC {
            systemReason = .noISRCOnTrack
        } else {
            systemReason = .noHapticTrackForRecording
        }
        guard isAudioReactiveEnabled else {
            finish(.none, reason: systemReason)
            return
        }
        guard player.isPlaying else {
            finish(.none, reason: timeline == nil ? timelineFailure : nil)
            return
        }
        guard let timeline else {
            prepareTimeline(for: song)
            finish(.none, reason: timelineFailure ?? (isForeground ? .preparing : .backgrounded))
            return
        }
        guard !HapticTimelinePlayer.filtered(timeline, mixMode: mixMode).isEmpty else {
            finish(.none, reason: .noVocalsInSong)
            return
        }
        timelinePlayer.strength = strength.scale
        timelinePlayer.setMixMode(mixMode)
        if timelinePlayer.start(events: timeline) {
            isAudioReactiveActive = true
            activeMode = .audioReactive
            unavailableReason = nil
        } else {
            finish(.none, reason: .analysisFailed)
        }
    }

    private func finish(_ mode: MusicHapticsMode, reason: MusicHapticsUnavailableReason?) {
        stopFallback()
        if activeMode != mode { activeMode = mode }
        if unavailableReason != reason { unavailableReason = reason }
    }

    private func prepareTimeline(for song: Song) {
        guard timelineTask == nil, timelineFailure == nil else { return }
        let videoId = song.videoId
        let localFile = library.offline(videoId)?.url
        let allowStream = analyzesStreamedSongs
        let foreground = isForeground
        timelineTask = Task { [weak self] in
            var failure: MusicHapticsUnavailableReason?
            var events = await HapticTimelineStore.shared.cached(videoId)
            if events == nil {
                if !foreground {
                    failure = .backgrounded
                } else if localFile != nil {
                    events = await HapticTimelineStore.shared.timeline(for: videoId, localFile: localFile)
                    if events == nil { failure = .analysisFailed }
                } else if !allowStream || song.isLocalTrack {
                    failure = .noLocalAudio
                } else {
                    let network = await NetworkMonitor.shared.status
                    if network.isCellular || network.isExpensive || network.isConstrained || ProcessInfo.processInfo.isLowPowerModeEnabled {
                        failure = .streamingOnCellular
                    } else {
                        try? await Task.sleep(for: .seconds(3))
                        guard !Task.isCancelled else { return }
                        events = await HapticTimelineStore.shared.timeline(for: videoId, localFile: nil)
                        if events == nil { failure = .analysisFailed }
                    }
                }
            }
            guard !Task.isCancelled, let self, self.timelineVideoId == videoId else { return }
            self.timelineTask = nil
            self.timeline = events
            self.timelineFailure = events == nil ? failure ?? .analysisFailed : nil
            self.reevaluate()
        }
    }

    private func stopFallback() {
        timelinePlayer.stop()
        if isAudioReactiveActive { isAudioReactiveActive = false }
    }

    // MARK: - Intensity preview

    /// Plays a short Core Haptics pattern at the chosen strength, persists the
    /// choice, and applies it to any active haptics. Rapid taps replace the
    /// previous preview instead of stacking, and song-generated haptics pause
    /// for the length of the preview so two patterns never compete.
    public func previewIntensity(_ value: MusicHapticsStrength) {
        guard isSupported else { return }
        if strength != value { strength = value } else { timelinePlayer.strength = value.scale }
        previewToken &+= 1
        let token = previewToken
        previewTask?.cancel()
        let resumeSong = isAudioReactiveActive && !isSampleActive
        let resumeSample = isSampleActive && sampleHapticsRunning
        if resumeSong || resumeSample { timelinePlayer.suspendForPreview() }
        timelinePlayer.playTest(intensity: value.scale)
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled, let self, self.previewToken == token else { return }
            if resumeSong {
                self.reevaluate()
            } else if resumeSample {
                self.resumeSampleHaptics()
            }
        }
    }

    // MARK: - Play Sample

    public func toggleSample() {
        if isSampleActive {
            stopSample()
        } else {
            startSample()
        }
    }

    public func startSample() {
        if isSampleActive { return }
        guard isSupported else {
            sampleState = .unavailable
            sampleMessage = String(localized: "This device doesn't support haptics.")
            return
        }
        guard isEnabled else {
            sampleState = .unavailable
            sampleMessage = String(localized: "Turn on Music Haptics to play the sample.")
            return
        }
        sampleGeneration += 1
        let token = sampleGeneration
        tearDownSampleAudio()
        previewTask?.cancel()
        previewToken &+= 1
        resumesMainAfterSample = player.isPlaying
        sampleState = .loading
        sampleProgress = 0
        sampleMessage = nil
        if player.isPlaying { player.pause() }
        sampleTask = Task { [weak self] in
            await self?.loadSample(token: token)
        }
    }

    /// Stops the sample and puts the main player back the way it was. Pass
    /// `restore: false` when a new playback action already took over.
    public func stopSample(restore: Bool = true) {
        sampleGeneration += 1
        sampleTask?.cancel()
        sampleTask = nil
        sampleHapticsTask?.cancel()
        sampleHapticsTask = nil
        tearDownSampleAudio()
        sampleProgress = 0
        sampleState = .idle
        let shouldResume = restore && resumesMainAfterSample
        resumesMainAfterSample = false
        if shouldResume, !player.isPlaying { player.resume() }
        reevaluate()
    }

    private func tearDownSampleAudio() {
        if let observer = sampleTimeObserver, let samplePlayer {
            samplePlayer.removeTimeObserver(observer)
        }
        sampleTimeObserver = nil
        for observer in sampleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        sampleObservers.removeAll()
        samplePlayer?.pause()
        samplePlayer?.replaceCurrentItem(with: nil)
        samplePlayer = nil
        samplePosition = 0
        sampleTimelineEvents = nil
        if sampleHapticsRunning {
            timelinePlayer.stop(keepingEngineForPreview: true)
            sampleHapticsRunning = false
        }
        timelinePlayer.positionProvider = mainPositionProvider
        timelinePlayer.rateProvider = mainRateProvider
    }

    private func loadSample(token: Int) async {
        guard let song = await resolveSampleSong() else {
            guard token == sampleGeneration else { return }
            resumesMainAfterSample = false
            sampleMessage = String(localized: "“Janice STFU” by Drake isn't available from the catalogue right now. Nothing was substituted.")
            sampleState = .unavailable
            return
        }
        guard token == sampleGeneration, !Task.isCancelled else { return }
        let stream: Innertube.Stream
        if let cached = sampleStream, Date().timeIntervalSince(cached.resolvedAt) < 600 {
            stream = cached.stream
        } else {
            do {
                stream = try await Innertube.shared.stream(song.videoId)
                sampleStream = (stream, Date())
            } catch {
                guard token == sampleGeneration else { return }
                resumesMainAfterSample = false
                sampleMessage = String(localized: "The sample couldn't load its audio stream. Check your connection and try again.")
                sampleState = .unavailable
                return
            }
        }
        guard token == sampleGeneration, !Task.isCancelled else { return }
        let options: [String: Any]? = stream.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": stream.headers]
        let asset = AVURLAsset(url: stream.url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 6
        let av = AVPlayer(playerItem: item)
        av.allowsExternalPlayback = false
        samplePlayer = av
        sampleObservers.append(
            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.stopSample() }
            }
        )
        sampleObservers.append(
            NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.sampleStream = nil
                    self?.sampleMessage = String(localized: "The sample stopped because its audio stream failed.")
                    self?.stopSample()
                }
            }
        )
        sampleTimeObserver = av.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self, token == self.sampleGeneration else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }
                self.samplePosition = max(0, seconds)
                self.sampleProgress = min(1, self.samplePosition / Self.sampleDuration)
            }
        }
        sampleState = .playing
        av.play()
        startSampleHaptics(for: song, token: token)
        sampleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.sampleDuration))
            guard !Task.isCancelled, let self, token == self.sampleGeneration else { return }
            self.stopSample()
        }
    }

    private func resolveSampleSong() async -> Song? {
        if let cached = resolvedSampleSong { return cached }
        if let local = library.liked.first(where: Self.isSampleSong) ?? library.savedSongs.first(where: Self.isSampleSong) {
            resolvedSampleSong = local
            persistSampleSong(local)
            return local
        }
        let query = "\(Self.sampleTitle) \(Self.sampleArtist)"
        if let songs = try? await MusicCatalogSearch.shared.songs(query),
           let match = songs.first(where: Self.isSampleSong) {
            resolvedSampleSong = match
            persistSampleSong(match)
            return match
        }
        return nil
    }

    /// Saves the resolved sample song so later launches skip the catalogue
    /// search and play the sample at once.
    private func persistSampleSong(_ song: Song) {
        if let data = try? JSONEncoder().encode(song) {
            UserDefaults.standard.set(data, forKey: Self.sampleSongKey)
        }
    }

    private static func isSampleSong(_ song: Song) -> Bool {
        let title = song.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let artist = song.artist.lowercased()
        return title == Self.sampleTitle.lowercased() && artist.contains(Self.sampleArtist.lowercased())
    }

    private func startSampleHaptics(for song: Song, token: Int) {
        sampleHapticsTask?.cancel()
        let videoId = song.videoId
        let localFile = library.offline(videoId)?.url
        sampleHapticsTask = Task { [weak self] in
            let cached = await HapticTimelineStore.shared.cached(videoId)
            let events: [HapticEvent]?
            if let cached {
                events = cached
            } else {
                events = await HapticTimelineStore.shared.timeline(for: videoId, localFile: localFile)
            }
            guard !Task.isCancelled, let self, token == self.sampleGeneration, self.sampleState == .playing else { return }
            guard let events, !events.isEmpty else { return }
            guard !HapticTimelinePlayer.filtered(events, mixMode: self.mixMode).isEmpty else { return }
            guard self.isEnabled else { return }
            self.sampleTimelineEvents = events
            self.resumeSampleHaptics()
        }
    }

    private func resumeSampleHaptics() {
        guard isSampleActive, isEnabled else { return }
        guard let events = sampleTimelineEvents, !events.isEmpty else { return }
        guard !timelinePlayer.isRunning else { return }
        timelinePlayer.positionProvider = { [weak self] in self?.samplePosition ?? 0 }
        timelinePlayer.rateProvider = { 1 }
        timelinePlayer.strength = strength.scale
        timelinePlayer.setMixMode(mixMode)
        if timelinePlayer.start(events: events) {
            sampleHapticsRunning = true
            isAudioReactiveActive = true
            activeMode = .audioReactive
            unavailableReason = nil
        }
    }
}

/// Holds the one Core Haptics engine used by Music Haptics: the on-device
/// timeline player, the intensity test pattern and the Play Sample timeline
/// all go through it, so two patterns never compete for the Taptic Engine.
@MainActor
final class HapticTimelinePlayer {
    private static let tickInterval: TimeInterval = 0.2
    private static let window: Double = 0.45
    private static let leadTime: Double = 0.012
    static let vocalsOnlyThreshold: Float = 0.42

    var strength: Float = 1 {
        didSet {
            guard strength != oldValue, isRunning else { return }
            // Restart the scheduling window so the new intensity lands at once.
            stopActivePlayers()
            resync(to: positionProvider())
        }
    }
    var mixMode: MusicHapticsMixMode = .fullMix

    var positionProvider: @MainActor () -> Double
    var rateProvider: @MainActor () -> Float
    private var engine: CHHapticEngine?
    private var rawEvents: [HapticEvent] = []
    private var events: [HapticEvent] = []
    private var cursor = 0
    private var scheduledThrough: Double = 0
    private var tickTask: Task<Void, Never>?
    private var activePlayers: [any CHHapticPatternPlayer] = []
    private var testPlayer: (any CHHapticAdvancedPatternPlayer)?
    private var testGeneration = 0

    init(positionProvider: @escaping @MainActor () -> Double, rateProvider: @escaping @MainActor () -> Float) {
        self.positionProvider = positionProvider
        self.rateProvider = rateProvider
    }

    var isRunning: Bool { tickTask != nil }

    static func filtered(_ events: [HapticEvent], mixMode: MusicHapticsMixMode) -> [HapticEvent] {
        switch mixMode {
        case .fullMix:
            return events
        case .vocalsOnly:
            return events.filter { event in
                let likelihood = event.vocal ?? (event.sharpness >= 0.36 ? 0.55 : 0.2)
                return likelihood >= vocalsOnlyThreshold
            }
        }
    }

    func setMixMode(_ mode: MusicHapticsMixMode) {
        guard mixMode != mode else { return }
        mixMode = mode
        guard isRunning, !rawEvents.isEmpty else { return }
        events = Self.filtered(rawEvents, mixMode: mode)
        stopActivePlayers()
        resync(to: positionProvider())
    }

    func start(events: [HapticEvent]) -> Bool {
        let filtered = Self.filtered(events, mixMode: mixMode)
        if isRunning, rawEvents == events { return true }
        stop(keepingEngineForPreview: true)
        guard !filtered.isEmpty, ensureEngine() != nil else { return false }
        self.rawEvents = events
        self.events = filtered
        resync(to: positionProvider())
        startTicking()
        return true
    }

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.tick()
                try? await Task.sleep(for: .seconds(Self.tickInterval))
            }
        }
    }

    /// Stops scheduling and active players. With `keepingEngineForPreview` the
    /// Core Haptics engine stays alive so a test pattern can use it at once.
    func stop(keepingEngineForPreview: Bool = false) {
        tickTask?.cancel()
        tickTask = nil
        stopActivePlayers()
        rawEvents = []
        events = []
        cursor = 0
        if !keepingEngineForPreview {
            if let testPlayer { try? testPlayer.stop(atTime: CHHapticTimeImmediate) }
            testPlayer = nil
            engine?.stop()
            engine = nil
        }
    }

    /// Pauses song-generated events while an intensity preview plays.
    func suspendForPreview() {
        tickTask?.cancel()
        tickTask = nil
        stopActivePlayers()
    }

    /// Plays the short intensity comparison pattern. Repeating the call stops
    /// the previous pattern first, so rapid taps never stack.
    func playTest(intensity: Float) {
        guard let engine = ensureEngine() else { return }
        testGeneration &+= 1
        let token = testGeneration
        if let testPlayer { try? testPlayer.stop(atTime: CHHapticTimeImmediate) }
        testPlayer = nil
        let level = min(1, max(0, intensity))
        do {
            let tap = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: level),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
                ],
                relativeTime: 0
            )
            let swell = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: level),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.32),
                ],
                relativeTime: 0.07,
                duration: 0.36
            )
            let pattern = try CHHapticPattern(events: [tap, swell], parameters: [])
            let player = try engine.makeAdvancedPlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            try player.scheduleParameterCurve(
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0, value: 0.15 * level),
                        .init(relativeTime: 0.12, value: level),
                        .init(relativeTime: 0.38, value: 0),
                    ],
                    relativeTime: 0
                ),
                atTime: CHHapticTimeImmediate
            )
            testPlayer = player
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(0.6))
                guard let self, self.testGeneration == token else { return }
                self.testPlayer = nil
            }
        } catch {
            // A failed preview stays silent; the next call retries the engine.
        }
    }

    private func ensureEngine() -> CHHapticEngine? {
        if let engine { return engine }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return nil }
        do {
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = false
            engine.stoppedHandler = { @Sendable [weak self] _ in
                Task { @MainActor in self?.engineStopped() }
            }
            engine.resetHandler = { @Sendable [weak self] in
                Task { @MainActor in self?.engineReset() }
            }
            try engine.start()
            self.engine = engine
            return engine
        } catch {
            engine = nil
            return nil
        }
    }

    private func stopActivePlayers() {
        for player in activePlayers { try? player.stop(atTime: CHHapticTimeImmediate) }
        activePlayers.removeAll()
    }

    private func engineStopped() {
        guard let engine else { return }
        activePlayers.removeAll()
        try? engine.start()
        if isRunning { resync(to: positionProvider()) }
    }

    private func engineReset() {
        guard let engine else { return }
        activePlayers.removeAll()
        try? engine.start()
        if isRunning { resync(to: positionProvider()) }
    }

    private func resync(to position: Double) {
        var low = 0
        var high = events.count
        let target = Float(position + Self.leadTime)
        while low < high {
            let mid = (low + high) / 2
            if events[mid].time < target { low = mid + 1 } else { high = mid }
        }
        cursor = low
        scheduledThrough = position
    }

    private func tick() {
        guard let engine, !events.isEmpty else { return }
        let position = positionProvider()
        let rate = Double(max(0.25, rateProvider()))
        if position < scheduledThrough - Self.window * rate - 0.25 || position > scheduledThrough + 0.25 {
            stopActivePlayers()
            resync(to: position)
        }
        let horizon = position + Self.window * rate
        var pattern: [CHHapticEvent] = []
        while cursor < events.count, Double(events[cursor].time) < horizon {
            let event = events[cursor]
            cursor += 1
            let delay = (Double(event.time) - position) / rate
            guard delay >= 0 else { continue }
            pattern.append(CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1, event.intensity * strength)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: event.sharpness),
                ],
                relativeTime: delay
            ))
        }
        scheduledThrough = horizon
        if activePlayers.count > 4 { activePlayers.removeFirst(activePlayers.count - 4) }
        guard !pattern.isEmpty else { return }
        do {
            let player = try engine.makePlayer(with: try CHHapticPattern(events: pattern, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
            activePlayers.append(player)
        } catch {
            try? engine.start()
        }
    }
}
