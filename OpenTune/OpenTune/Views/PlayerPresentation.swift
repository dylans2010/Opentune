import OpenTuneCore
import SwiftUI
import UIKit

enum MiniPlayerMetrics {
    static let leadingInset: CGFloat = 10
    static let artworkSide: CGFloat = 34
    static let artworkCorner: CGFloat = 8
    static let stripHeight: CGFloat = 52
    static let horizontalMargin: CGFloat = 8

    static func fallback(safeAreaBottom: CGFloat) -> PlayerCollapseGeometry.CompactMetrics {
        PlayerCollapseGeometry.CompactMetrics(
            stripHeight: stripHeight,
            artworkSide: artworkSide,
            artworkLeadingInset: leadingInset,
            horizontalMargin: horizontalMargin + 12,
            bottomClearance: safeAreaBottom + 62
        )
    }
}

@MainActor
@Observable
final class PlayerTransitionCoordinator {
    static let shared = PlayerTransitionCoordinator()

    enum Cover: String {
        case nowPlaying, lyrics
    }

    private enum DragAxis {
        case vertical, other
    }

    private(set) var cover: Cover?
    private(set) var progress: CGFloat = 0

    var miniFrame: CGRect = .zero
    var miniArtworkFrame: CGRect = .zero
    var hasArtworkSource = true

    @ObservationIgnored var travel: CGFloat = 1
    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var dragAxis: DragAxis?

    var isPresented: Bool { cover != nil }

    private init() {}

    func open(_ cover: Cover) {
        if VideoPlayback.shared.hasVideo {
            VideoPlayback.shared.present()
            return
        }
        guard self.cover == nil else {
            if dragAxis == nil, progress > 0 { expand(velocity: 0) }
            return
        }
        generation += 1
        let token = generation
        hasArtworkSource = cover == .nowPlaying
        immediately {
            progress = 1
            self.cover = cover
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.generation, self.cover != nil else { return }
            withAnimation(self.animation(from: 1, to: 0, velocity: 0)) {
                self.progress = 0
            }
        }
    }

    func close(velocity: CGFloat = 0) {
        guard cover != nil else { return }
        generation += 1
        let token = generation
        dragAxis = nil
        guard progress < 0.999 else {
            finishClose()
            return
        }
        withAnimation(animation(from: progress, to: 1, velocity: velocity), completionCriteria: .logicallyComplete) {
            progress = 1
        } completion: { [weak self] in
            guard let self, token == self.generation else { return }
            self.finishClose()
        }
        // Safety net: if a scroll or gesture interrupts the animation and the
        // completion never fires, finish the close instead of leaving the
        // player stuck on screen.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard let self, token == self.generation, self.cover != nil else { return }
            self.finishClose()
        }
    }

    func dismissImmediately() {
        guard cover != nil else { return }
        generation += 1
        dragAxis = nil
        finishClose()
    }

    private func expand(velocity: CGFloat) {
        generation += 1
        withAnimation(animation(from: progress, to: 0, velocity: velocity)) {
            progress = 0
        }
    }

    private func finishClose() {
        immediately {
            cover = nil
            progress = 0
        }
    }

    func dragChanged(translation: CGSize) {
        guard cover != nil else { return }
        if dragAxis == nil {
            dragAxis = translation.height > abs(translation.width) ? .vertical : .other
            if dragAxis == .vertical { generation += 1 }
        }
        guard dragAxis == .vertical else { return }
        let next = PlayerCollapseGeometry.clamp(max(0, translation.height) / max(travel, 1))
        immediately { progress = next }
    }

    func dragAbandoned() {
        dragEnded(velocity: .zero)
    }

    func dragEnded(velocity: CGSize) {
        defer { dragAxis = nil }
        guard cover != nil, dragAxis == .vertical else { return }
        let normalized = velocity.height / max(travel, 1)
        switch PlayerCollapseSettle.resolve(progress: progress, velocity: normalized) {
        case .collapse: close(velocity: normalized)
        case .expand: expand(velocity: normalized)
        }
    }

    private func animation(from: CGFloat, to: CGFloat, velocity: CGFloat) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        return .interpolatingSpring(
            duration: to > from ? 0.4 : 0.46,
            bounce: 0,
            initialVelocity: Double(PlayerCollapseSettle.springVelocity(progress: from, target: to, velocity: velocity))
        )
    }

    private func immediately(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}

extension EnvironmentValues {
    @Entry var playerCollapse: PlayerCollapseGeometry?
}

enum PlayerCollapseSpace {
    static let content = "player.collapse.content"
}

private struct PlayerCollapseFade: ViewModifier {
    @Environment(\.playerCollapse) private var geometry
    let layer: PlayerCollapseGeometry.Layer
    let lifts: Bool

    func body(content: Content) -> some View {
        content
            .opacity(Double(geometry?.opacity(of: layer) ?? 1))
            .offset(y: lifts ? -(geometry?.lowerContentLift ?? 0) : 0)
    }
}

private struct PlayerCollapsingArtwork: ViewModifier {
    @Environment(\.playerCollapse) private var geometry
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var side: CGFloat = 0
    let pausedScale: CGFloat
    let corner: CGFloat
    let morphs: Bool

    func body(content: Content) -> some View {
        let geometry = morphs ? geometry : nil
        let pausedScale = pausedScale
        let shape = RoundedRectangle(cornerRadius: clipRadius(geometry), style: .continuous)
        content
            .clipShape(shape)
            .shadow(
                color: .black.opacity(0.38 * Double(geometry?.artworkShadowOpacity ?? 1)),
                radius: 20,
                y: 10
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { side = $0 }
            .scaleEffect(pausedScale, anchor: .center)
            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: pausedScale)
            .visualEffect { effect, proxy in
                let layout = proxy.frame(in: .named(PlayerCollapseSpace.content))
                let displayed = layout.width * pausedScale
                let target = displayed > 1 ? geometry?.artworkFrame(layout: layout, pausedScale: pausedScale) : nil
                return effect
                    .scaleEffect(target.map { $0.width / displayed } ?? 1, anchor: .center)
                    .offset(CGSize(
                        width: target.map { $0.midX - layout.midX } ?? 0,
                        height: target.map { $0.midY - layout.midY } ?? 0
                    ))
            }
    }

    private func clipRadius(_ geometry: PlayerCollapseGeometry?) -> CGFloat {
        guard let geometry, side > 1 else { return corner }
        let displayed = PlayerCollapseGeometry.lerp(
            side * pausedScale,
            geometry.miniArtworkFrame.width,
            geometry.artworkSizeFraction
        )
        let scale = max(displayed / side, 0.01)
        let radius = geometry.artworkCornerRadius(expanded: corner * pausedScale, compact: MiniPlayerMetrics.artworkCorner)
        return min(radius / scale, side / 2)
    }
}

extension View {
    func playerCollapseFade(_ layer: PlayerCollapseGeometry.Layer, lifts: Bool = false) -> some View {
        modifier(PlayerCollapseFade(layer: layer, lifts: lifts))
    }

    func playerCollapsingArtwork(pausedScale: CGFloat, corner: CGFloat, morphs: Bool) -> some View {
        modifier(PlayerCollapsingArtwork(pausedScale: pausedScale, corner: corner, morphs: morphs))
    }

    func playerDismissalDrag() -> some View {
        modifier(PlayerDismissalDrag())
    }
}

private struct PlayerDismissalDrag: ViewModifier {
    @State private var isTracking = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { value in
                        if !isTracking { isTracking = true }
                        PlayerTransitionCoordinator.shared.dragChanged(translation: value.translation)
                    }
                    .onEnded { value in
                        isTracking = false
                        PlayerTransitionCoordinator.shared.dragEnded(velocity: value.velocity)
                    }
            )
            .onDisappear {
                if isTracking {
                    isTracking = false
                    PlayerTransitionCoordinator.shared.dragAbandoned()
                }
            }
    }
}

private struct PlayerCollapseSurface<Expanded: View, Compact: View>: View, Animatable {
    var progress: CGFloat
    let container: CGSize
    let safeAreaBottom: CGFloat
    let miniFrame: CGRect
    let miniArtworkFrame: CGRect
    let expanded: Expanded
    let compact: Compact

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let geometry = PlayerCollapseGeometry(
            container: container,
            measuredMiniFrame: miniFrame,
            measuredMiniArtworkFrame: miniArtworkFrame,
            fallback: MiniPlayerMetrics.fallback(safeAreaBottom: safeAreaBottom),
            progress: progress
        )
        let surface = geometry.surfaceFrame
        let shape = RoundedRectangle(cornerRadius: geometry.surfaceCornerRadius, style: .continuous)

        ZStack(alignment: .topLeading) {
            Color.black
                .opacity(Double(geometry.scrimOpacity))
                .allowsHitTesting(false)

            ZStack(alignment: .topLeading) {
                expanded
                    .frame(width: container.width, height: container.height)
                    .coordinateSpace(.named(PlayerCollapseSpace.content))
                    .offset(x: -surface.minX)

                if geometry.compactContentOpacity > 0.001 {
                    compact
                        .frame(width: surface.width, height: geometry.miniFrame.height)
                        .opacity(Double(geometry.compactContentOpacity))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: surface.width, height: surface.height, alignment: .topLeading)
            .background {
                if geometry.glassOpacity > 0.001 {
                    Color.clear
                        .liquidGlass(in: shape)
                        .opacity(Double(geometry.glassOpacity))
                }
            }
            .clipShape(shape)
            .contentShape(shape)
            .offset(x: surface.minX, y: surface.minY)
        }
        .frame(width: container.width, height: container.height, alignment: .topLeading)
        .environment(\.playerCollapse, geometry)
    }
}

struct PlayerPresentationHost: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: Player
    // Resolved once per presentation: walking the scene window hierarchy on
    // every animation frame was measurable overhead during the collapse.
    @State private var resolvedInsets: EdgeInsets?

    var body: some View {
        let coordinator = PlayerTransitionCoordinator.shared
        GeometryReader { safe in
          GeometryReader { proxy in
            if let cover = coordinator.cover {
                let insets = resolvedInsets ?? Self.insets(reported: safe.safeAreaInsets)
                PlayerCollapseSurface(
                    progress: coordinator.progress,
                    container: proxy.size,
                    safeAreaBottom: insets.bottom,
                    miniFrame: coordinator.miniFrame,
                    miniArtworkFrame: coordinator.miniArtworkFrame,
                    expanded: PlayerView(
                        initialPane: cover == .lyrics ? .lyrics : .cover,
                        safeAreaInsets: insets
                    )
                    .equatable()
                    .shuffleModeSheet(),
                    compact: MiniPlayer(
                        open: {},
                        role: coordinator.hasArtworkSource ? .transitionRow : .transitionRowWithArtwork
                    )
                )
                .allowsHitTesting(coordinator.progress < 0.5)
                .accessibilityAddTraits(.isModal)
                .onAppear {
                    if resolvedInsets == nil { resolvedInsets = insets }
                    prefetchExpandedArtwork()
                }
                .onChange(of: travel(in: proxy.size, safeAreaBottom: insets.bottom), initial: true) { _, next in
                    coordinator.travel = next
                }
            }
          }
          .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
        .onChange(of: reduceMotion, initial: true) { _, next in
            coordinator.reduceMotion = next
        }
        .onChange(of: PlayerTransitionCoordinator.shared.isPresented) { _, presented in
            if !presented { resolvedInsets = nil }
        }
    }

    /// Warm the large artwork bucket before the expand animation reaches the
    /// first frames — the mini player only ever caches the row-size variant,
    /// so the first expanded frame used to decode synchronously.
    private func prefetchExpandedArtwork() {
        guard let url = player.current?.thumbnailUrl.artworkAt(Art.player) else { return }
        Task.detached(priority: .userInitiated) {
            _ = await ArtworkCache.shared.image(for: url, maxPixelSize: Art.player)
        }
    }

    private static func insets(reported: EdgeInsets) -> EdgeInsets {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .safeAreaInsets ?? .zero
        return EdgeInsets(
            top: max(reported.top, window.top),
            leading: max(reported.leading, min(window.left, window.right)),
            bottom: max(reported.bottom, window.bottom),
            trailing: max(reported.trailing, min(window.left, window.right))
        )
    }

    private func travel(in container: CGSize, safeAreaBottom: CGFloat) -> CGFloat {
        let coordinator = PlayerTransitionCoordinator.shared
        return PlayerCollapseGeometry(
            container: container,
            measuredMiniFrame: coordinator.miniFrame,
            measuredMiniArtworkFrame: coordinator.miniArtworkFrame,
            fallback: MiniPlayerMetrics.fallback(safeAreaBottom: safeAreaBottom),
            progress: 0
        ).travel
    }
}
