import OpenTuneCore
import SwiftUI

/// The pieces of the full player that move while AutoMix is really blending two songs
/// (`Player.activeTransitionPlan` non-nil). The motion is deliberately quiet: a short
/// crossfade, a small settle and one soft light pass — the way a DJ brings the next
/// record in, not a show. Reduce Motion keeps only opacity changes. No layer draws a
/// rim or outline; artwork stays clean under the motion loop and the hand-over.

/// The next song's cover, waiting behind the current artwork. It fades in just inside
/// the tile and settles, then hands the tile over. No rotation, no lift, no glow ring.
struct AutoMixIncomingCard: View {
    let song: Song
    let fadeDuration: Double
    let reduceMotion: Bool
    var tint: Color = AppTheme.accent

    @State private var arrived = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            Artwork(url: song.thumbnailUrl, size: Art.player, corner: 10)
                .frame(width: width, height: width)
                .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.black.opacity(arrived ? 0.04 : 0.22))
                }
                .scaleEffect(reduceMotion ? 0.97 : (arrived ? 0.985 : 0.94))
                .opacity(arrived ? 1 : 0)
                .frame(width: width, height: geometry.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.55)) {
                arrived = true
            }
        }
        .transition(.opacity)
    }
}

/// The next song's artwork wash, rising under the current one across the fade so the
/// screen changes colour with the music instead of cutting at the handover.
struct AutoMixBackdropBlend: View {
    let song: Song
    let fadeDuration: Double
    let reduceMotion: Bool

    @State private var amount: Double = 0

    var body: some View {
        NowPlayingBackdrop(song: song)
            .opacity(amount)
            .scaleEffect(reduceMotion ? 1 : 1.06 - 0.03 * amount)
            .blur(radius: reduceMotion ? 0 : 10 * (1 - amount))
            .saturation(1 + 0.05 * amount)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.easeOut(duration: max(0.6, min(fadeDuration, 1.6)))) { amount = 1 }
            }
            .transition(.opacity.animation(.easeOut(duration: 0.5)))
    }
}

/// A soft bloom of the next song's colour breathing behind the artwork. Barely moves.
struct AutoMixAura: View {
    let color: Color
    let reduceMotion: Bool

    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(color)
            .blur(radius: 80)
            .scaleEffect(reduceMotion ? 1 : (pulse ? 1.04 : 0.98))
            .opacity(pulse ? 0.30 : 0.22)
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
            .transition(.opacity.animation(.easeOut(duration: 0.5)))
    }
}

/// A single quiet light pass across the player at the handover. Parks fully off-screen
/// between runs and never outlines anything.
struct AutoMixSheenSweep: View {
    let trigger: Int

    private struct Pose: Equatable {
        var travel: CGFloat = 0
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            LinearGradient(
                colors: [.clear, .white.opacity(0.05), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: w * 0.6, height: geo.size.height * 1.3)
            .rotationEffect(.degrees(14))
            .blendMode(.plusLighter)
            .keyframeAnimator(initialValue: Pose(), trigger: trigger) { view, pose in
                view.offset(x: -w + w * 2.2 * pose.travel)
            } keyframes: { _ in
                KeyframeTrack(\.travel) {
                    LinearKeyframe(0, duration: 0.05)
                    CubicKeyframe(1, duration: 1.1)
                }
            }
        }
        .opacity(trigger > 0 ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The wash behind the player during a blend: a short, even push in, no swim.
struct AutoMixBackdropMotion: ViewModifier {
    let active: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let moving = active && !reduceMotion
        content
            .scaleEffect(moving ? 1.05 : 1)
            .saturation(moving ? 1.04 : 1)
            .animation(.easeInOut(duration: 0.9), value: active)
    }
}

/// One layer of the player's stack during a blend. Each layer steps back by its depth
/// by a hair and returns smoothly; nothing tilts, blurs or bobs.
struct AutoMixDepth: ViewModifier {
    let active: Bool
    let layer: Int
    let handovers: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let depth = CGFloat(layer + 1)
        let moving = active && !reduceMotion
        content
            .scaleEffect(moving ? 1 - 0.004 * depth : 1)
            .offset(y: moving ? depth : 0)
            .opacity(active ? 1 - 0.02 * Double(depth) : 1)
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.2)
                    : .smooth(duration: 0.45).delay(Double(layer) * 0.03),
                value: active
            )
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

/// The artwork tile's own beat at the handover: it was tucked back, and now settles in.
struct AutoMixArtworkLanding: ViewModifier {
    let handovers: Int
    let reduceMotion: Bool

    private struct LandingPose: Equatable {
        var scale: CGFloat = 1
    }

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: LandingPose(), trigger: reduceMotion ? 0 : handovers) { view, pose in
            view.scaleEffect(pose.scale)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                SpringKeyframe(1.02, duration: 0.2, spring: .smooth)
                SpringKeyframe(1, duration: 0.35, spring: .smooth)
            }
        }
    }
}

/// Shown on the artwork only while two songs are really being blended. A thin bar fills
/// across the length of the fade and the incoming cover rides along beside the label.
struct AutoMixBadge: View {
    var incoming: Song?
    var fadeDuration: Double = 0
    var reduceMotion = false
    var tint: Color? = nil

    @State private var progress: CGFloat = 0

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.merge")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            VStack(alignment: .leading, spacing: 4) {
                Text("AutoMix")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                if fadeDuration > 0 {
                    Capsule()
                        .fill(.white.opacity(0.18))
                        .frame(width: 64, height: 2.5)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill((tint ?? .white).opacity(0.85))
                                .frame(width: 64 * progress, height: 2.5)
                        }
                }
            }
            if let incoming {
                Artwork(url: incoming.thumbnailUrl, size: Art.row, corner: 4)
                    .frame(width: 22, height: 22)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .liquidGlass(in: Capsule(), tint: tint?.opacity(0.22))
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
                .font(.system(size: 11, weight: .semibold))
            Text("Next")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
            Text(song.title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.82))
        .padding(.top, 2)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }
}
