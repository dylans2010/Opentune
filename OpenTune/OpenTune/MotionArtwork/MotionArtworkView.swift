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

/// An album-artwork tile that plays genuine motion artwork when one exists and
/// shows the static artwork otherwise. It never fabricates movement.
struct MotionArtworkView: View {
    private let request: MotionArtworkRequest?
    private let staticURL: String?
    private let size: Int
    private let corner: CGFloat

    init(song: Song?, staticURL: String?, size: Int = Art.player, corner: CGFloat = AppRadius.xl) {
        request = song.map(MotionArtworkRequest.init(song:))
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
            fullBleed: false,
            onActive: nil
        )
    }
}

/// Full-bleed motion artwork for the Now Playing backdrop. The clip fills the
/// screen and fades into the playback surfaces instead of sitting inside an
/// artwork container, and reports when a genuine animation is really on screen
/// so the layout can switch to the animated arrangement.
struct MotionArtworkBackground: View {
    let song: Song?
    @Binding var active: Bool

    @State private var isActive = false

    var body: some View {
        MotionArtworkSurface(
            request: song.map(MotionArtworkRequest.init(song:)),
            staticURL: nil,
            size: Art.player,
            corner: 0,
            fullBleed: true,
            onActive: { isActive = $0 }
        )
        .onChange(of: isActive) { _, next in
            if active != next { active = next }
        }
        .onDisappear {
            isActive = false
            if active { active = false }
        }
    }
}

/// The shared playback machine behind `MotionArtworkView` and
/// `MotionArtworkBackground`: resolve the asset, own one playback per asset,
/// and apply the visibility/system-condition policy.
private struct MotionArtworkSurface: View {
    let request: MotionArtworkRequest?
    let staticURL: String?
    let size: Int
    let corner: CGFloat
    let fullBleed: Bool
    let onActive: ((Bool) -> Void)?

    @ObservedObject private var manager = MotionArtworkManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.motionArtworkCovered) private var covered
    @AppStorage(MotionArtworkPreference.storageKey) private var storedPreference = MotionArtworkPreference.standard.rawValue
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

    private var preference: MotionArtworkPreference { MotionArtworkPreference(stored: storedPreference) }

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
            if !fullBleed {
                Artwork(url: staticURL, size: size, corner: corner)
            }
            if let playback {
                MotionArtworkLayerView(player: playback.player) { ready in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { isReady = ready }
                }
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .opacity(isReady ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .modifier(BackdropFade(enabled: fullBleed))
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
            asset = nil
            guard let request, isEnabled else { return }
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
            manager.releasePlayback(owner: presenter)
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                isReady = false
            } completion: {
                if !holdsPlayback { playback = nil }
            }
        case .paused, .playing:
            guard let asset else {
                reportActive()
                return
            }
            if !holdsPlayback || playback?.assetID != asset.id {
                let next = manager.acquirePlayback(for: asset, owner: presenter, pixelSide: size)
                if next !== playback {
                    isReady = false
                    playback = next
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

/// A full-bleed clip fades out before the playback controls so the artwork
/// meets the interface instead of ending on a hard edge.
private struct BackdropFade: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.58),
                        .init(color: .black.opacity(0.35), location: 0.82),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        } else {
            content
        }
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
            onReady?(playerLayer.isReadyForDisplay)
            return
        }
        observation?.invalidate()
        playerLayer.player = player
        observation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { @Sendable [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            Task { @MainActor in self?.onReady?(ready) }
        }
    }

    func detach() {
        observation?.invalidate()
        observation = nil
        playerLayer?.player = nil
        onReady = nil
    }
}
