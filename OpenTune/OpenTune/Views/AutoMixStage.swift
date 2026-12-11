import OpenTuneCore
import SwiftUI

/// The pieces of the full player that move while AutoMix is really blending two songs
/// (`Player.activeTransitionPlan` non-nil). Every motion here is timed to the plan's fade, starts
/// only while the blend is audible and settles back to rest at the handover. Reduce Motion keeps
/// only opacity changes.

/// The next song's cover, waiting behind the current artwork. It slides in from the right edge
/// leaning away, drifts towards the centre for the length of the fade, and steps forward into the
/// tile when the handover happens.
struct AutoMixIncomingCard: View {
    let song: Song
    let fadeDuration: Double
    let reduceMotion: Bool

    @State private var arrived = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            Artwork(url: song.thumbnailUrl, size: Art.player, corner: 10)
                .frame(width: width, height: width)
                .shadow(color: AppTheme.accent.opacity(arrived ? 0.4 : 0), radius: 42)
                .shadow(color: .black.opacity(0.5), radius: 26, y: 16)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.black.opacity(arrived ? 0.08 : 0.4))
                }
                .scaleEffect(reduceMotion ? 0.9 : (arrived ? 0.92 : 0.72))
                .rotation3DEffect(
                    .degrees(reduceMotion ? 0 : (arrived ? -5 : -20)),
                    axis: (x: 0.08, y: 1, z: 0),
                    anchor: .trailing,
                    perspective: 0.6
                )
                .offset(x: reduceMotion ? 0 : (arrived ? width * 0.07 : width * 0.5))
                .opacity(arrived ? 1 : 0)
                .blur(radius: reduceMotion ? 0 : (arrived ? 0 : 14))
                .keyframeAnimator(initialValue: AutoMixLayerPose(), repeating: arrived && !reduceMotion) { view, pose in
                    view.offset(y: pose.lift)
                } keyframes: { _ in
                    KeyframeTrack(\.lift) {
                        CubicKeyframe(-5, duration: 1.9)
                        CubicKeyframe(4, duration: 2.1)
                        CubicKeyframe(0, duration: 1.5)
                    }
                }
                .frame(width: width, height: geometry.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.spring(duration: 0.85, bounce: 0.26)) { arrived = true }
        }
        .transition(.asymmetric(
            insertion: .identity,
            removal: reduceMotion
                ? .opacity
                : .scale(scale: 1.14).combined(with: AnyTransition(.blurReplace)).combined(with: .offset(x: -32))
        ))
    }
}

/// The next song's artwork wash, rising over the current one across the fade so the colour of the
/// screen changes with the music instead of cutting at the handover.
struct AutoMixBackdropBlend: View {
    let song: Song
    let fadeDuration: Double
    let reduceMotion: Bool

    @State private var amount: Double = 0

    var body: some View {
        NowPlayingBackdrop(song: song)
            .opacity(amount)
            .scaleEffect(reduceMotion ? 1 : 1.22 - 0.08 * amount)
            .blur(radius: reduceMotion ? 0 : 20 * (1 - amount))
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.easeOut(duration: max(0.8, fadeDuration))) { amount = 1 }
            }
            .transition(reduceMotion ? .opacity.animation(.easeOut(duration: 0.7)) : AnyTransition(.blurReplace).animation(.easeOut(duration: 0.7)))
    }
}

private struct AutoMixDrift: Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var scale: CGFloat = 1
    var angle: Double = 0
}

/// The wash behind the player during a blend: it pulls in towards the viewer and swims slowly,
/// so the change of colour arrives as movement.
struct AutoMixBackdropMotion: ViewModifier {
    let active: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let moving = active && !reduceMotion
        content
            .scaleEffect(moving ? 1.18 : 1)
            .rotationEffect(.degrees(moving ? 1.5 : 0))
            .saturation(moving ? 1.12 : 1)
            .animation(.easeInOut(duration: 1.8), value: active)
            .keyframeAnimator(initialValue: AutoMixDrift(), repeating: moving) { view, drift in
                view
                    .offset(x: drift.x, y: drift.y)
                    .scaleEffect(drift.scale)
                    .rotationEffect(.degrees(drift.angle))
            } keyframes: { _ in
                KeyframeTrack(\.x) {
                    CubicKeyframe(-26, duration: 2.6)
                    CubicKeyframe(22, duration: 3.0)
                    CubicKeyframe(0, duration: 2.4)
                }
                KeyframeTrack(\.y) {
                    CubicKeyframe(18, duration: 3.2)
                    CubicKeyframe(-14, duration: 2.8)
                    CubicKeyframe(0, duration: 2.0)
                }
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1.06, duration: 4.0)
                    CubicKeyframe(1, duration: 4.0)
                }
                KeyframeTrack(\.angle) {
                    CubicKeyframe(-1.2, duration: 4.0)
                    CubicKeyframe(0, duration: 4.0)
                }
            }
    }
}

private struct AutoMixLayerPose: Equatable {
    var lift: CGFloat = 0
    var scale: CGFloat = 1
}

/// One layer of the player's stack during a blend. Each layer sinks back by its depth and tilts
/// away from the viewer on its own lag, the stack floats gently while the songs overlap, and every
/// layer springs forward with a little overshoot at the handover, front layers first.
struct AutoMixDepth: ViewModifier {
    let active: Bool
    let layer: Int
    let handovers: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let depth = CGFloat(layer + 1)
        let moving = active && !reduceMotion
        content
            .scaleEffect(moving ? 1 - 0.014 * depth : 1)
            .offset(y: moving ? 3 * depth : 0)
            .rotation3DEffect(
                .degrees(moving ? 3 + 1.6 * Double(depth) : 0),
                axis: (x: 1, y: 0, z: 0),
                anchor: .center,
                perspective: 0.45
            )
            .opacity(active ? 1 - 0.07 * Double(depth) : 1)
            .blur(radius: moving ? 0.4 * depth : 0)
            .saturation(moving ? 1 + 0.05 * depth : 1)
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.2)
                    : .spring(response: 0.7, dampingFraction: 0.78).delay(Double(layer) * 0.07),
                value: active
            )
            .keyframeAnimator(initialValue: AutoMixLayerPose(), repeating: moving) { view, pose in
                view.offset(y: pose.lift)
            } keyframes: { _ in
                KeyframeTrack(\.lift) {
                    CubicKeyframe(-2.5 * depth, duration: 1.6 + 0.15 * Double(layer))
                    CubicKeyframe(1.5 * depth, duration: 1.6 + 0.15 * Double(layer))
                    CubicKeyframe(0, duration: 1.2)
                }
            }
            .keyframeAnimator(initialValue: AutoMixLayerPose(), trigger: reduceMotion ? 0 : handovers) { view, pose in
                view.scaleEffect(pose.scale)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1, duration: 0.05 * Double(layer))
                    SpringKeyframe(1.035, duration: 0.22, spring: .snappy)
                    SpringKeyframe(1, duration: 0.5, spring: .bouncy)
                }
            }
    }
}

extension View {
    func autoMixDepth(_ active: Bool, layer: Int, handovers: Int, reduceMotion: Bool) -> some View {
        modifier(AutoMixDepth(active: active, layer: layer, handovers: handovers, reduceMotion: reduceMotion))
    }

    func autoMixBackdropMotion(_ active: Bool, reduceMotion: Bool) -> some View {
        modifier(AutoMixBackdropMotion(active: active, reduceMotion: reduceMotion))
    }
}

/// The artwork tile's own beat at the handover: it was leaning back, and now lands forward.
struct AutoMixArtworkLanding: ViewModifier {
    let handovers: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: AutoMixLayerPose(), trigger: reduceMotion ? 0 : handovers) { view, pose in
            view.scaleEffect(pose.scale).offset(y: pose.lift)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                SpringKeyframe(1.075, duration: 0.22, spring: .snappy)
                SpringKeyframe(0.98, duration: 0.26, spring: .smooth)
                SpringKeyframe(1, duration: 0.55, spring: .bouncy)
            }
            KeyframeTrack(\.lift) {
                SpringKeyframe(-14, duration: 0.22, spring: .snappy)
                SpringKeyframe(2, duration: 0.3, spring: .smooth)
                SpringKeyframe(0, duration: 0.6, spring: .bouncy)
            }
        }
    }
}

/// Shown on the artwork only while two songs are really being blended. A bar fills across the
/// length of the fade and the next song's cover rides along beside the label.
struct AutoMixBadge: View {
    var incoming: Song?
    var fadeDuration: Double = 0
    var reduceMotion = false

    @State private var progress: CGFloat = 0

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.merge")
                .font(.system(size: 13, weight: .bold))
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
            VStack(alignment: .leading, spacing: 4) {
                Text("AutoMix")
                    .font(.system(size: 13, weight: .semibold))
                if fadeDuration > 0 {
                    Capsule()
                        .fill(.white.opacity(0.22))
                        .frame(width: 72, height: 3)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [.white.opacity(0.7), .white],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: 72 * progress, height: 3)
                                .shadow(color: .white.opacity(0.6), radius: 3)
                        }
                }
            }
            if let incoming {
                Artwork(url: incoming.thumbnailUrl, size: Art.row, corner: 4)
                    .frame(width: 24, height: 24)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .liquidGlass(in: Capsule())
        .onAppear {
            guard fadeDuration > 0 else { return }
            withAnimation(.linear(duration: fadeDuration)) { progress = 1 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(incoming.map { Text("AutoMix is blending into \($0.title)") } ?? Text("AutoMix is blending into the next song"))
    }
}

/// "Next" line under the title while the next song is fading in.
struct AutoMixNextLine: View {
    let song: Song
    let reduceMotion: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 11, weight: .bold))
                .symbolEffect(.wiggle.forward, options: .repeat(.periodic(delay: 1.2)), isActive: !reduceMotion)
            Text("Next")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
            Text(song.title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.top, 2)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: AnyTransition(.blurReplace)))
        .accessibilityElement(children: .combine)
    }
}
