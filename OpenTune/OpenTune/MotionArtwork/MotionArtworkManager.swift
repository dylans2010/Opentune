import AVFoundation
import Combine
import MediaPlayer
import OpenTuneCore
import SwiftUI
import UIKit

@MainActor
final class MotionArtworkPlayback {
    let assetID: String
    let player: AVQueuePlayer
    private let looper: AVPlayerLooper

    init(asset: MotionArtworkAsset, pixelSide: Int) {
        assetID = asset.id
        let item = AVPlayerItem(asset: AVURLAsset(url: asset.videoURL))
        item.preferredMaximumResolution = CGSize(width: pixelSide, height: pixelSide)
        item.preferredForwardBufferDuration = 1
        let player = AVQueuePlayer()
        player.isMuted = true
        player.volume = 0
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        self.player = player
        looper = AVPlayerLooper(player: player, templateItem: item)
    }

    func setPlaying(_ playing: Bool) {
        if playing {
            player.play()
        } else {
            player.pause()
        }
    }

    func tearDown() {
        player.pause()
        looper.disableLooping()
        player.removeAllItems()
    }
}

struct MotionArtworkSystemConditions: Equatable {
    var lowPowerMode: Bool
    var thermalStateRaw: Int
    var videoAutoplayEnabled: Bool

    @MainActor static var current: MotionArtworkSystemConditions {
        resolve(AppPerformanceSystem.shared.rendering.policy)
    }

    @MainActor static func resolve(_ rendering: RenderingPolicy) -> MotionArtworkSystemConditions {
        MotionArtworkSystemConditions(
            lowPowerMode: rendering.isLowPowerMode,
            thermalStateRaw: rendering.thermal.rawValue,
            videoAutoplayEnabled: UIAccessibility.isVideoAutoplayEnabled
        )
    }
}

@MainActor
final class MotionArtworkManager: ObservableObject {
    static let shared = MotionArtworkManager()

    @Published private(set) var revision = 0
    @Published private(set) var activePresenter: UUID?
    @Published private(set) var conditions = MotionArtworkSystemConditions.current
    @Published private(set) var memoryPressured = false

    private enum Resolution {
        case found(MotionArtworkAsset)
        case missing
    }

    private enum Lookup {
        case found(MotionArtworkAsset)
        case absent
        case unresolved
    }

    private let providers: [any MotionArtworkProvider] = [MotionArtworkEmbeddedProvider(), MotionArtworkRemoteProvider()]
    private var presenters: [UUID] = []
    private var resolved: [String: Resolution] = [:]
    private var inFlight: [String: Task<Lookup, Never>] = [:]
    private var playbacks: [String: (playback: MotionArtworkPlayback, owners: Set<UUID>)] = [:]
    private var nowPlayingSong: Song?
    private var nowPlayingResolving: [String: Int] = [:]
    private var nowPlayingArtwork: (id: String, artwork: Any)?
    var nowPlayingStateProvider: (() -> (isPlaying: Bool, position: Double, rate: Double))?

    private func restampPlaybackState(_ info: inout [String: Any]) {
        guard let state = nowPlayingStateProvider?() else { return }
        info[MPNowPlayingInfoPropertyPlaybackRate] = state.isPlaying ? state.rate : 0.0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = state.position
        MPNowPlayingInfoCenter.default().playbackState = state.isPlaying ? .playing : .paused
    }

    private var observers: [NSObjectProtocol] = []
    private var pressureTask: Task<Void, Never>?
    private var renderingPolicyObserver: AnyCancellable?
    private var networkTask: Task<Void, Never>?
    private var lastAnimatedBackgroundEnabled: Bool = true
    private var lastPreference: MotionArtworkPreference = .standard

    static let animatedBackgroundKey = "player.animatedBackground"

    var animatedBackgroundEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.animatedBackgroundKey) as? Bool ?? true
    }

    var preference: MotionArtworkPreference { Self.storedPreference() }

    private static func storedPreference() -> MotionArtworkPreference {
        guard let stored = UserDefaults.standard.string(forKey: MotionArtworkPreference.storageKey),
              let value = MotionArtworkPreference(rawValue: stored) else { return .always }
        return value
    }

    private init() {
        Self.migrateLegacyPreference()
        lastAnimatedBackgroundEnabled = UserDefaults.standard.object(forKey: Self.animatedBackgroundKey) as? Bool ?? true
        lastPreference = Self.storedPreference()
        GlobalCacheManager.shared.register(MotionArtworkCache.shared)
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIAccessibility.videoAutoplayStatusDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemConditionsChanged(.current) }
        })
        renderingPolicyObserver = AppPerformanceSystem.shared.rendering.$policy
            .map { MotionArtworkSystemConditions.resolve($0) }
            .removeDuplicates()
            .sink { [weak self] next in self?.systemConditionsChanged(next) }
        observers.append(center.addObserver(forName: .openTuneMemoryPressure, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMemoryPressure() }
        })
        observers.append(center.addObserver(forName: .motionArtworkCacheCleared, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.assetsChanged() }
        })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.defaultsChanged() }
        })
        networkTask = Task { [weak self] in
            var wasOnline: Bool?
            for await network in await NetworkMonitor.shared.updates() {
                guard !Task.isCancelled else { return }
                let reconnected = wasOnline == false && network.isConnected
                wasOnline = network.isConnected
                guard reconnected, let self else { continue }
                self.assetsChanged()
            }
        }
    }

    private static let networkMigrationKey = "appearance.motionArtwork.networkMigrated"

    private static func migrateLegacyPreference() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: networkMigrationKey) == false else { return }
        defaults.set(true, forKey: networkMigrationKey)
        guard defaults.string(forKey: MotionArtworkPreference.storageKey) == MotionArtworkPreference.wifiOnly.rawValue else { return }
        defaults.set(MotionArtworkPreference.always.rawValue, forKey: MotionArtworkPreference.storageKey)
    }

    func preload(next song: Song?) async {
        guard let song else { return }
        _ = await asset(for: MotionArtworkRequest(song: song, prefersTall: true))
    }

    func asset(for request: MotionArtworkRequest) async -> MotionArtworkAsset? {
        let preference = preference
        guard FeatureFlags.isEnabled(FeatureFlags.motionArtwork), animatedBackgroundEnabled, preference.isEnabled,
              !request.keys.isEmpty || request.localFileName != nil || (request.title != nil && request.artist != nil) else { return nil }
        let id = request.id
        switch resolved[id] {
        case .found(let asset): return asset
        case .missing: return nil
        case nil: break
        }
        let generation = revision
        let lookup: Lookup
        if let running = inFlight[id] {
            lookup = await running.value
        } else {
            let providers = providers
            let task = Task<Lookup, Never> {
                let network = await NetworkMonitor.shared.status
                for provider in providers
                where MotionArtworkPolicy.canDiscover(preference: preference, requiresNetwork: provider.requiresNetwork, network: network) {
                    if let asset = await provider.asset(for: request) { return .found(asset) }
                    if await provider.isConfirmedAbsent(request) { return .absent }
                }
                return .unresolved
            }
            inFlight[id] = task
            lookup = await task.value
            inFlight[id] = nil
        }
        guard generation == revision else { return nil }
        switch lookup {
        case .found(let asset):
            if resolved.count >= 128 { resolved.removeAll(keepingCapacity: true) }
            resolved[id] = .found(asset)
            return asset
        case .absent:
            if resolved.count >= 128 { resolved.removeAll(keepingCapacity: true) }
            resolved[id] = .missing
            return nil
        case .unresolved:
            return nil
        }
    }

    func clearNowPlaying() {
        nowPlayingSong = nil
    }

    func preferenceChanged() {
        lastAnimatedBackgroundEnabled = animatedBackgroundEnabled
        lastPreference = preference
        assetsChanged()
    }

    private func defaultsChanged() {
        let nextAnimated = animatedBackgroundEnabled
        let nextPref = preference
        guard nextAnimated != lastAnimatedBackgroundEnabled || nextPref != lastPreference else { return }
        lastAnimatedBackgroundEnabled = nextAnimated
        lastPreference = nextPref
        assetsChanged()
    }

    func presenterAppeared(_ id: UUID) {
        presenters.removeAll { $0 == id }
        presenters.append(id)
        activePresenter = id
    }

    func presenterDisappeared(_ id: UUID) {
        presenters.removeAll { $0 == id }
        releasePlayback(owner: id)
        if activePresenter != presenters.last { activePresenter = presenters.last }
    }

    func acquirePlayback(for asset: MotionArtworkAsset, owner: UUID, pixelSide: Int) -> MotionArtworkPlayback {
        releasePlayback(owner: owner, except: asset.id)
        if var entry = playbacks[asset.id] {
            entry.owners.insert(owner)
            playbacks[asset.id] = entry
            return entry.playback
        }
        let playback = MotionArtworkPlayback(asset: asset, pixelSide: min(pixelSide, MotionArtworkPolicy.maximumRenderSide))
        playbacks[asset.id] = (playback, [owner])
        return playback
    }

    func releasePlayback(owner: UUID, except keep: String? = nil) {
        for (id, entry) in playbacks where id != keep && entry.owners.contains(owner) {
            var next = entry
            next.owners.remove(owner)
            if next.owners.isEmpty {
                entry.playback.tearDown()
                playbacks[id] = nil
            } else {
                playbacks[id] = next
            }
        }
    }

    @available(iOS 26.0, *)
    func nowPlayingAnimatedArtworkInfo(for song: Song) -> [String: Any] {
        nowPlayingSong = song
        guard FeatureFlags.isEnabled(FeatureFlags.motionArtwork),
              animatedBackgroundEnabled,
              preference.isEnabled else { return [:] }
        let supported = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        var info: [String: Any] = [:]
        if supported.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork),
           let artwork = nowPlayingArtwork(for: song, prefersTall: false) {
            info[MPNowPlayingInfoProperty1x1AnimatedArtwork] = artwork
        }
        if supported.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork),
           let artwork = nowPlayingArtwork(for: song, prefersTall: true) {
            info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = artwork
        }
        return info
    }

    @available(iOS 26.0, *)
    private func nowPlayingArtwork(for song: Song, prefersTall: Bool) -> MPMediaItemAnimatedArtwork? {
        let request = MotionArtworkRequest(song: song, prefersTall: prefersTall)
        switch resolved[request.id] {
        case .found(let asset): return animatedArtwork(for: asset)
        case .missing: return nil
        case nil:
            resolveForNowPlaying(song, request)
            return nil
        }
    }

    @available(iOS 26.0, *)
    private func resolveForNowPlaying(_ song: Song, _ request: MotionArtworkRequest) {
        let generation = revision
        guard nowPlayingResolving[request.id] != generation else { return }
        nowPlayingResolving[request.id] = generation
        Task {
            let asset = await asset(for: request)
            guard generation == revision else { return }
            nowPlayingResolving[request.id] = nil
            let key = request.prefersTall ? MPNowPlayingInfoProperty3x4AnimatedArtwork : MPNowPlayingInfoProperty1x1AnimatedArtwork
            guard let asset, MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(key),
                  nowPlayingSong?.videoId == song.videoId, let artwork = animatedArtwork(for: asset),
                  var info = MPNowPlayingInfoCenter.default().nowPlayingInfo,
                  info[MPMediaItemPropertyTitle] as? String == song.title else { return }
            info[key] = artwork
            restampPlaybackState(&info)
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    @available(iOS 26.0, *)
    private func animatedArtwork(for asset: MotionArtworkAsset) -> MPMediaItemAnimatedArtwork? {
        guard let preview = asset.previewURL else { return nil }
        if let cached = nowPlayingArtwork, cached.id == asset.artworkID,
           let cachedArtwork = cached.artwork as? MPMediaItemAnimatedArtwork {
            return cachedArtwork
        }
        let artwork = Self.makeAnimatedArtwork(id: asset.artworkID, video: asset.videoURL, preview: preview)
        nowPlayingArtwork = (asset.artworkID, artwork)
        if asset.source == .embedded || asset.source == .remote {
            let pinned: Set<String> = [asset.id]
            Task { await MotionArtworkCache.shared.setPinned(pinned) }
        }
        return artwork
    }

    @available(iOS 26.0, *)
    private nonisolated static func makeAnimatedArtwork(id: String, video: URL, preview: URL) -> MPMediaItemAnimatedArtwork {
        MPMediaItemAnimatedArtwork(
            artworkID: id,
            previewImageRequestHandler: { size in
                guard let image = UIImage(contentsOfFile: preview.path) else { return nil }
                let side = min(size.width, size.height)
                guard side > 0, side < image.size.width * image.scale else { return image }
                return await image.byPreparingThumbnail(ofSize: CGSize(width: side, height: side)) ?? image
            },
            videoAssetFileURLRequestHandler: { _ in
                FileManager.default.fileExists(atPath: video.path) ? video : nil
            }
        )
    }

    private func assetsChanged() {
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
        nowPlayingResolving.removeAll()
        resolved.removeAll()
        nowPlayingArtwork = nil
        revision &+= 1
        refreshNowPlaying()
    }

    private func refreshNowPlaying() {
        guard let song = nowPlayingSong, var info = MPNowPlayingInfoCenter.default().nowPlayingInfo,
              info[MPMediaItemPropertyTitle] as? String == song.title else { return }
        if #available(iOS 26.0, *) {
            if info.removeValue(forKey: MPNowPlayingInfoProperty1x1AnimatedArtwork) != nil
                || info.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork) != nil {
                restampPlaybackState(&info)
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
            _ = nowPlayingAnimatedArtworkInfo(for: song)
        }
    }

    private func systemConditionsChanged(_ next: MotionArtworkSystemConditions) {
        guard next != conditions else { return }
        conditions = next
        assetsChanged()
    }

    private func handleMemoryPressure() {
        playbacks.values.forEach { $0.playback.tearDown() }
        playbacks.removeAll()
        memoryPressured = true
        pressureTask?.cancel()
        pressureTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.memoryPressured = false
        }
    }
}
