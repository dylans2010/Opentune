import OpenTuneCore
import SwiftUI
import UIKit

/// Mini Player metrics shared by the row and by the player's collapse target,
/// so the artwork the player shrinks into is the artwork the row actually
/// draws.
enum MiniPlayerMetrics {
    /// Inset from the strip's leading edge to the artwork.
    static let leadingInset: CGFloat = 10
    /// Square artwork side, used by the row and by the collapse target.
    static let artworkSide: CGFloat = 34
    /// Corner radius of the row's rounded-square artwork.
    static let artworkCorner: CGFloat = 8
    /// Height of the content strip inside the system accessory.
    static let stripHeight: CGFloat = 52
    /// Horizontal margin that keeps the floating surface off the screen edge.
    static let horizontalMargin: CGFloat = 8

    /// Used only until the row has reported its real frame.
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

/// The one owner of the Now Playing ⇄ Mini Player transition.
///
/// `progress` (0 = full screen, 1 = Mini Player) is the single value every
/// animated property derives from, through `PlayerCollapseGeometry`. The drag
/// writes it directly; taps and released drags animate it; the player is only
/// removed once it has really reached the Mini Player.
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

    /// The Mini Player row and its artwork, in global coordinates, reported
    /// by the row itself.
    var miniFrame: CGRect = .zero
    var miniArtworkFrame: CGRect = .zero
    /// Whether the expanded player currently shows the artwork tile. When it
    /// does not (Lyrics, Queue), the compact row brings its own artwork in.
    var hasArtworkSource = true

    /// Points of drag for a full collapse; kept current by the host.
    @ObservationIgnored var travel: CGFloat = 1
    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var dragAxis: DragAxis?

    var isPresented: Bool { cover != nil }

    private init() {}

    // MARK: - Presentation

    func open(_ cover: Cover) {
        guard self.cover == nil else {
            // Asked for again while it is on its way out: turn it around.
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
        // The collapsed state has to be committed before it can animate, so
        // the expansion starts on the next run loop turn.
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
    }

    /// Removes the player with no transition (onboarding takes the screen).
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

    // MARK: - Gesture

    /// Follows the finger exactly: no animation, in either direction.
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

    /// The system took the touch away (an alert, a system gesture): settle
    /// from wherever the player was left instead of stranding it mid-way.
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

    // MARK: - Animation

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

// MARK: - Environment

extension EnvironmentValues {
    /// The live transition geometry, set by `PlayerCollapseSurface`. `nil`
    /// outside a collapsing presentation.
    @Entry var playerCollapse: PlayerCollapseGeometry?
}

enum PlayerCollapseSpace {
    /// The expanded player's content, which travels with the surface's top
    /// edge.
    static let content = "player.collapse.content"
}

/// Fades (and optionally lifts) one layer of the expanded player on its own
/// curve. Only this modifier re-evaluates as the progress changes, so the
/// player's body is not rebuilt per frame.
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

/// The shared element. The artwork tile keeps its layout slot and is drawn at
/// the frame the geometry asks for: scale, position and corner radius are
/// interpolated between the frame it really has in the expanded player
/// (paused scale included) and the Mini Player's artwork frame. It is the
/// same view throughout — nothing is reloaded or swapped mid-flight.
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
            .overlay(shape.strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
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

    /// The tile is scaled, so its clip radius is divided by the scale: what
    /// reaches the screen is the interpolated radius, down to the Mini
    /// Player's rounded square.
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

    /// Drag that drives the transition.
    func playerDismissalDrag() -> some View {
        modifier(PlayerDismissalDrag())
    }
}

/// Reports a downward drag to the coordinator. Global coordinates, because
/// the view under the finger moves with the gesture.
private struct PlayerDismissalDrag: ViewModifier {
    @GestureState private var isTracking = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($isTracking) { _, state, _ in state = true }
                    .onChanged { PlayerTransitionCoordinator.shared.dragChanged(translation: $0.translation) }
                    .onEnded { PlayerTransitionCoordinator.shared.dragEnded(velocity: $0.velocity) }
            )
            .onChange(of: isTracking) { _, tracking in
                // A finished drag has already settled; this only acts when the
                // gesture was cancelled and never reported its end.
                if !tracking { PlayerTransitionCoordinator.shared.dragAbandoned() }
            }
    }
}

// MARK: - Surface

/// The contracting player surface. `progress` is its animatable data, so a
/// spring on the coordinator's value runs every curve of the geometry frame
/// by frame — the animated path is the same one the finger scrubs through.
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
            // A tint over the live app, never a backdrop of its own.
            Color.black
                .opacity(Double(geometry.scrimOpacity))
                .allowsHitTesting(false)

            ZStack(alignment: .topLeading) {
                // Laid out once at full size and never reflowed: the content
                // rides the surface's top edge and each layer fades on its
                // own curve, so no text is squeezed or cut mid-line.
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

/// Root-level host of the player. It is an overlay in the app's own window,
/// so the selected tab, its navigation stack, scroll positions, the tab bar
/// and the real Mini Player keep rendering underneath for the whole
/// transition.
struct PlayerPresentationHost: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let coordinator = PlayerTransitionCoordinator.shared
        // Two readers: the outer one stays inside the safe area, so it knows
        // the real insets (status bar, Dynamic Island, home indicator); the
        // inner one is edge to edge and only supplies the surface's size. A
        // reader that ignores the safe area reports no insets of its own,
        // which is what let the header slide under the status bar.
        GeometryReader { safe in
          GeometryReader { proxy in
            if let cover = coordinator.cover {
                let insets = Self.insets(reported: safe.safeAreaInsets)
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
    }

    /// The insets the player lays its content inside: the larger of what the
    /// layout reports and what the window itself has, per edge, so the
    /// content clears the system areas however the host is embedded.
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
