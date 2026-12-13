import AVFoundation
import OpenTuneCore
import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var motionArtworkCovered = false
}

extension View {
    func motionArtworkCovered(_ covered: Bool) -> some View {
        environment(\.motionArtworkCovered, covered)
    }
}

struct MotionArtworkView: View {
    private let request: MotionArtworkRequest?
    private let staticURL: String?
    private let size: Int
    private let corner: CGFloat

    init(song: Song?, staticURL: String?, size: Int = Art.player, corner: CGFloat = AppRadius.xl) {
        request = song.map { MotionArtworkRequest(song: $0) }
        self.staticURL = staticURL
        self.size = size
        self.corner = corner
    }

    init(albumKeys: [String], albumTitle: String? = nil, artist: String? = nil, staticURL: String?, size: Int = Art.header, corner: CGFloat = AppRadius.lg) {
        request = albumKeys.isEmpty && (albumTitle == nil || artist == nil)
            ? nil
            : MotionArtworkRequest(albumKeys: albumKeys, title: albumTitle, artist: artist)
        self.staticURL = staticURL
        self.size = size
        self.corner = corner
    }

    init(artistKeys: [String], staticURL: String?, size: Int = Art.player, corner: CGFloat = 0) {
        request = artistKeys.isEmpty ? nil : MotionArtworkRequest(artistKeys: artistKeys)
        self.staticURL = staticURL
        self.size = size
        self.corner = corner
    }

    var body: some View {
        MotionArtworkSurface(
            request: request,
            staticURL: staticURL,
            size: size,
            corner: corner,
            onActive: nil
        )
    }
}

private struct MotionArtworkSurface: View {
    let request: MotionArtworkRequest?
    let staticURL: String?
    let size: Int
    let corner: CGFloat
    let onActive: ((Bool) -> Void)?

    @ObservedObject private var manager = MotionArtworkManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.motionArtworkCovered) private var covered
    @AppStorage(MotionArtworkPreference.storageKey) private var storedPreference = MotionArtworkPreference.always.rawValue
    @AppStorage("player.animatedBackground") private var animatedBackground = true
    @State private var presenter = UUID()
    @State private var asset: MotionArtworkAsset?
    @State private var playback: MotionArtworkPlayback?
    @State private var holdsPlayback = false
    @State private var isVisible = false
    @State private var isReady = false

    private enum Phase: Hashable {
        case idle
        case paused(String)
        case playing(String)
    }

    private struct ResolveID: Hashable {
        let request: String?
        let revision: Int
        let enabled: Bool
    }

    private var preference: MotionArtworkPreference {
        MotionArtworkPreference(rawValue: storedPreference) ?? .always
    }

    private var isEnabled: Bool {
        preference.isEnabled && animatedBackground
    }

    private var isPlayingPhase: Bool {
        if case .playing = phase { return true }
        return false
    }

    private var phase: Phase {
        guard let asset, animatedBackground else { return .idle }
        let reason = MotionArtworkPolicy.pauseReason(MotionArtworkEnvironment(
            preference: preference,
            reduceMotion: reduceMotion,
            videoAutoplayEnabled: manager.conditions.videoAutoplayEnabled,
            lowPowerMode: manager.conditions.lowPowerMode,
            thermalStateRaw: manager.conditions.thermalStateRaw,
            memoryPressured: manager.memoryPressured,
            isVisible: isVisible && scenePhase != .background,
            isCovered: covered || manager.activePresenter != presenter,
            isSceneActive: scenePhase == .active
        ))
        if reason == nil { return .playing(asset.id) }
        return MotionArtworkPolicy.keepsPlayerWhilePaused(reason) ? .paused(asset.id) : .idle
    }

    var body: some View {
        ZStack {
            Artwork(url: staticURL, size: size, corner: corner)
                .opacity(playback != nil && isReady ? 0 : 1)
            if let playback {
                MotionArtworkLayerView(player: playback.player) { ready in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { isReady = ready }
                }
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .opacity(isReady ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: isReady)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .onAppear {
            isVisible = true
            if !covered {
                manager.presenterAppeared(presenter)
            }
        }
        .onDisappear {
            isVisible = false
            manager.presenterDisappeared(presenter)
            holdsPlayback = false
            playback = nil
            isReady = false
            onActive?(false)
        }
        .onChange(of: covered) { _, isCovered in
            if isCovered {
                manager.presenterDisappeared(presenter)
            } else if isVisible {
                manager.presenterAppeared(presenter)
            }
        }
        .task(id: ResolveID(request: request?.id, revision: manager.revision, enabled: isEnabled)) {
            guard let request, isEnabled else {
                asset = nil
                return
            }
            let resolved = await manager.asset(for: request)
            guard !Task.isCancelled else { return }
            asset = resolved
        }
        .onChange(of: phase, initial: true) { _, next in
            apply(next)
        }
        .onChange(of: isReady) { _, _ in
            reportActive()
        }
    }

    private func apply(_ phase: Phase) {
        switch phase {
        case .idle:
            guard holdsPlayback else {
                reportActive()
                return
            }
            holdsPlayback = false
            isReady = false
            playback = nil
            manager.releasePlayback(owner: presenter)
        case .paused, .playing:
            guard let asset else {
                reportActive()
                return
            }
            if !holdsPlayback || playback?.assetID != asset.id {
                let next = manager.acquirePlayback(for: asset, owner: presenter, pixelSide: size)
                if next !== playback {
                    playback = next
                    isReady = next.player.currentItem?.status == .readyToPlay
                }
                holdsPlayback = true
            }
            if case .playing = phase {
                playback?.setPlaying(true)
            } else {
                playback?.setPlaying(false)
            }
        }
        reportActive()
    }

    private func reportActive() {
        onActive?(isReady && isPlayingPhase && playback != nil)
    }
}

/// Full-bleed motion artwork for the player: resolves the tall rendition and
/// renders the loop edge to edge. Reports whether the loop is actively visible
/// through `onActive` so the caller can fade competing artwork out.
struct MotionArtworkFullscreenSurface: View {
    let song: Song?
    /// Pre-built request — used when no single song identifies the target
    /// (e.g. an album page's animated cover background).
    var resolvedRequest: MotionArtworkRequest?
    let onActive: (Bool) -> Void

    init(song: Song?, onActive: @escaping (Bool) -> Void) {
        self.song = song
        self.resolvedRequest = nil
        self.onActive = onActive
    }

    init(request: MotionArtworkRequest?, onActive: @escaping (Bool) -> Void) {
        self.song = nil
        self.resolvedRequest = request
        self.onActive = onActive
    }

    @ObservedObject private var manager = MotionArtworkManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.motionArtworkCovered) private var covered
    @AppStorage(MotionArtworkPreference.storageKey) private var storedPreference = MotionArtworkPreference.always.rawValue
    @AppStorage("player.animatedBackground") private var animatedBackground = true
    @State private var presenter = UUID()
    @State private var asset: MotionArtworkAsset?
    @State private var playback: MotionArtworkPlayback?
    @State private var holdsPlayback = false
    @State private var isVisible = false
    @State private var isReady = false

    private enum Phase: Hashable {
        case idle
        case paused(String)
        case playing(String)
    }

    private struct ResolveID: Hashable {
        let request: String?
        let revision: Int
        let enabled: Bool
    }

    private var preference: MotionArtworkPreference {
        MotionArtworkPreference(rawValue: storedPreference) ?? .always
    }

    private var isEnabled: Bool {
        preference.isEnabled && animatedBackground
    }

    private var request: MotionArtworkRequest? {
        resolvedRequest ?? song.map { MotionArtworkRequest(song: $0, prefersTall: true) }
    }

    private var phase: Phase {
        guard let asset, animatedBackground else { return .idle }
        let reason = MotionArtworkPolicy.pauseReason(MotionArtworkEnvironment(
            preference: preference,
            reduceMotion: reduceMotion,
            videoAutoplayEnabled: manager.conditions.videoAutoplayEnabled,
            lowPowerMode: manager.conditions.lowPowerMode,
            thermalStateRaw: manager.conditions.thermalStateRaw,
            memoryPressured: manager.memoryPressured,
            isVisible: isVisible && scenePhase != .background,
            isCovered: covered || manager.activePresenter != presenter,
            isSceneActive: scenePhase == .active
        ))
        if reason == nil { return .playing(asset.id) }
        return MotionArtworkPolicy.keepsPlayerWhilePaused(reason) ? .paused(asset.id) : .idle
    }

    /// The surface is "active" while its video layer is actually on screen — playing,
    /// or paused on a frame it still displays. As long as it is, nothing static may
    /// sit on top of it; the still artwork returns only once the layer is gone.
    private var active: Bool {
        isReady && playback != nil && phase != .idle
    }

    var body: some View {
        ZStack {
            // A permanent base keeps the surface attached even before playback
            // exists; an empty conditional never receives lifecycle events.
            Color.clear
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if let playback {
                MotionArtworkLayerView(player: playback.player) { ready in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { isReady = ready }
                }
                .opacity(isReady ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: isReady)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .onAppear {
            isVisible = true
            if !covered {
                manager.presenterAppeared(presenter)
            }
        }
        .onDisappear {
            isVisible = false
            manager.presenterDisappeared(presenter)
            holdsPlayback = false
            playback = nil
            isReady = false
            onActive(false)
        }
        .onChange(of: covered) { _, isCovered in
            if isCovered {
                manager.presenterDisappeared(presenter)
            } else if isVisible {
                manager.presenterAppeared(presenter)
            }
        }
        .task(id: ResolveID(request: request?.id, revision: manager.revision, enabled: isEnabled)) {
            guard let request, isEnabled else {
                asset = nil
                return
            }
            let resolved = await manager.asset(for: request)
            guard !Task.isCancelled else { return }
            asset = resolved
        }
        .onChange(of: phase, initial: true) { _, next in
            apply(next)
        }
        .onChange(of: isReady) { _, ready in
            onActive(active)
        }
    }

    private func apply(_ phase: Phase) {
        switch phase {
        case .idle:
            guard holdsPlayback else {
                onActive(false)
                return
            }
            holdsPlayback = false
            isReady = false
            playback = nil
            manager.releasePlayback(owner: presenter)
        case .paused, .playing:
            guard let asset else {
                onActive(false)
                return
            }
            if !holdsPlayback || playback?.assetID != asset.id {
                let next = manager.acquirePlayback(for: asset, owner: presenter, pixelSide: 1080)
                if next !== playback {
                    playback = next
                    isReady = next.player.currentItem?.status == .readyToPlay
                }
                holdsPlayback = true
            }
            if case .playing = phase {
                playback?.setPlaying(true)
            } else {
                playback?.setPlaying(false)
            }
        }
        onActive(active)
    }
}

private struct MotionArtworkLayerView: UIViewRepresentable {
    let player: AVPlayer
    let onReady: @MainActor (Bool) -> Void

    func makeUIView(context: Context) -> MotionArtworkPlayerUIView {
        MotionArtworkPlayerUIView()
    }

    func updateUIView(_ view: MotionArtworkPlayerUIView, context: Context) {
        view.onReady = onReady
        view.attach(player)
    }

    static func dismantleUIView(_ view: MotionArtworkPlayerUIView, coordinator: ()) {
        view.detach()
    }
}

private final class MotionArtworkPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var onReady: (@MainActor (Bool) -> Void)?
    private var observation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?

    private var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        playerLayer?.videoGravity = .resizeAspectFill
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    func attach(_ player: AVPlayer) {
        guard let playerLayer else { return }
        if playerLayer.player === player {
            onReady?(playerLayer.isReadyForDisplay || player.currentItem?.status == .readyToPlay)
            return
        }
        observation?.invalidate()
        itemObservation?.invalidate()
        playerLayer.player = player
        observation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { @Sendable [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            Task { @MainActor in self?.onReady?(ready) }
        }
        itemObservation = player.currentItem?.observe(\.status, options: [.initial, .new]) { @Sendable [weak self] item, _ in
            guard item.status == .readyToPlay else { return }
            Task { @MainActor in self?.onReady?(true) }
        }
    }

    func detach() {
        observation?.invalidate()
        observation = nil
        itemObservation?.invalidate()
        itemObservation = nil
        playerLayer?.player = nil
        onReady = nil
    }
}
