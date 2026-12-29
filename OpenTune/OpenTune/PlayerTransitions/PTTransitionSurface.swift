import OpenTuneCore
import SwiftUI

extension EnvironmentValues {
    /// Artwork transform computed by the active transition style.
    @Entry var ptArtworkMotion: PTArtworkMotion?
    /// Staggered reveal applied to the expanded player's controls (0...1).
    @Entry var ptContentReveal: CGFloat = 1
}

/// Renders one frame of the selected style around the real expanded player
/// and the live mini player. `Animatable` on `progress`, so taps, drags and
/// previews all go through the same deterministic path.
struct PTTransitionSurface<Expanded: View, Compact: View>: View, Animatable {
    var progress: CGFloat
    let container: CGSize
    let safeAreaBottom: CGFloat
    let miniFrame: CGRect
    let miniArtworkFrame: CGRect
    let style: PTTransitionStyle
    let customization: PTTransitionCustomization
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let interactionPoint: CGPoint?
    let velocity: CGFloat
    let albumColor: Color?
    let usesCompactAccessory: Bool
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
        let context = PTTransitionContext(
            container: container,
            miniFrame: geometry.miniFrame,
            miniArtworkFrame: geometry.miniArtworkFrame,
            interactionPoint: interactionPoint,
            velocity: velocity,
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency,
            albumColor: nil,
            usesCompactAccessory: usesCompactAccessory
        )
        let base = PTSample.base(from: geometry)
        let raw = PTTransitionRegistry.animator(for: style, customization: customization)
            .sample(progress: progress, context: context, base: base)
        let sample = raw.tuned(with: customization, reduceMotion: reduceMotion, reduceTransparency: reduceTransparency)
        let surface = sample.surfaceFrame
        let radius = max(0, sample.cornerRadius)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shadowAmount = max(0, sample.shadowLift - 1)

        ZStack(alignment: .topLeading) {
            Color.black
                .opacity(Double(PTProgress.clamp(sample.scrimOpacity)))
                .allowsHitTesting(false)

            ZStack(alignment: .topLeading) {
                expanded
                    .frame(width: container.width, height: container.height)
                    .coordinateSpace(.named(PlayerCollapseSpace.content))
                    .environment(\.ptArtworkMotion, sample.artwork)
                    .environment(\.ptContentReveal, sample.contentReveal)
                    .opacity(Double(PTProgress.clamp(sample.expandedOpacity)))
                    .offset(x: -surface.minX, y: -surface.minY)

                if sample.colorField > 0.001 {
                    PTSurfaceColorField(color: albumColor ?? AppTheme.accent, strength: sample.colorField)
                        .frame(width: surface.width, height: surface.height)
                        .allowsHitTesting(false)
                }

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
                if sample.glassOpacity > 0.001 {
                    Color.clear
                        .liquidGlass(in: shape)
                        .opacity(Double(PTProgress.clamp(sample.glassOpacity)))
                }
            }
            .clipShape(shape)
            .modifier(PTRevealMaskModifier(mask: sample.revealMask, size: surface.size))
            .overlay {
                if sample.shimmer > 0.001 {
                    PTShimmerOverlay(
                        strength: sample.shimmer,
                        progress: PTProgress.clamp(progress),
                        cornerRadius: radius
                    )
                }
            }
            .contentShape(shape)
            .shadow(
                color: .black.opacity(0.34 * min(shadowAmount, 3)),
                radius: 18 * shadowAmount,
                y: 10 * shadowAmount
            )
            .scaleEffect(sample.expandedScale)
            .rotationEffect(.degrees(Double(sample.expandedRotation)))
            .offset(sample.expandedOffset)
            .offset(x: surface.minX, y: surface.minY)

            if let ripple = sample.ripple, ripple.opacity > 0.001 {
                PTRippleOverlay(ripple: ripple, container: container, color: albumColor ?? AppTheme.accent)
            }
        }
        .frame(width: container.width, height: container.height, alignment: .topLeading)
        .environment(\.playerCollapse, geometry)
    }
}

private struct PTRevealMaskModifier: ViewModifier {
    let mask: PTRevealMask?
    let size: CGSize

    func body(content: Content) -> some View {
        if let mask {
            content.mask {
                PTRevealMaskView(mask: mask, size: size)
            }
        } else {
            content
        }
    }
}

/// Shape used as an alpha mask for the reveal styles. All variants are plain
/// SwiftUI shapes and gradients — no shaders are required.
struct PTRevealMaskView: View {
    let mask: PTRevealMask
    let size: CGSize

    var body: some View {
        let w = max(size.width, 1)
        let h = max(size.height, 1)
        let maxSide = max(w, h)
        ZStack(alignment: .topLeading) {
            switch mask {
            case let .radial(center, radius):
                let r = max(0, radius) * maxSide
                Circle()
                    .fill(Color.black)
                    .frame(width: r * 2, height: r * 2)
                    .offset(x: center.x * w - r, y: center.y * h - r)
            case let .iris(radius):
                let r = max(0, radius) * maxSide
                Circle()
                    .fill(Color.black)
                    .frame(width: r * 2, height: r * 2)
                    .offset(x: w * 0.5 - r, y: h * 0.38 - r)
            case let .horizontal(fraction):
                let f = PTProgress.clamp(fraction)
                Rectangle()
                    .fill(Color.black)
                    .frame(width: w * f, height: h)
            case let .vertical(fraction):
                let f = PTProgress.clamp(fraction)
                Rectangle()
                    .fill(Color.black)
                    .frame(width: w, height: h * f)
                    .offset(y: h * (1 - f))
            case let .wave(fraction):
                PTWaveMaskShape(fraction: PTProgress.clamp(fraction))
                    .fill(Color.black)
            case let .panels(open):
                PTPanelsMaskShape(open: PTProgress.clamp(open))
                    .fill(Color.black)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
    }
}

struct PTWaveMaskShape: Shape {
    var fraction: CGFloat

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let boundary = rect.height * PTProgress.clamp(fraction)
        guard boundary > 0.5 else { return path }
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: boundary))
        let amplitude = min(22, rect.height * 0.055) * min(1, fraction * 2.5)
        let steps = 44
        for step in stride(from: steps, through: 0, by: -1) {
            let t = CGFloat(step) / CGFloat(steps)
            let x = rect.minX + rect.width * t
            let y = boundary + sin(t * .pi * 6 + 0.7) * amplitude
            path.addLine(to: CGPoint(x: x, y: min(max(y, rect.minY), rect.maxY)))
        }
        path.closeSubpath()
        return path
    }
}

struct PTPanelsMaskShape: Shape {
    var open: CGFloat

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let amount = PTProgress.clamp(open)
        let gapHalf = rect.width * 0.5 * amount
        let leftWidth = max(0, rect.midX - gapHalf - rect.minX)
        let rightStart = rect.midX + gapHalf
        let rightWidth = max(0, rect.maxX - rightStart)
        var path = Path()
        if leftWidth > 0 {
            path.addRect(CGRect(x: rect.minX, y: rect.minY, width: leftWidth, height: rect.height))
        }
        if rightWidth > 0 {
            path.addRect(CGRect(x: rightStart, y: rect.minY, width: rightWidth, height: rect.height))
        }
        return path
    }
}

private struct PTSurfaceColorField: View {
    let color: Color
    let strength: CGFloat

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [color.opacity(0.55), color.opacity(0.2), color.opacity(0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [color.opacity(0.5), .clear],
                center: .center,
                startRadius: 6,
                endRadius: 280
            )
        }
        .opacity(Double(PTProgress.clamp(strength)))
    }
}

private struct PTShimmerOverlay: View {
    let strength: CGFloat
    let progress: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let band = width * 0.44
            let travel = -band + (width + band * 2) * progress
            LinearGradient(
                colors: [.clear, .white.opacity(Double(0.32 * min(max(strength, 0), 1))), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: band, height: proxy.size.height * 1.7)
            .rotationEffect(.degrees(16))
            .offset(x: travel, y: -proxy.size.height * 0.35)
            .blendMode(.plusLighter)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
    }
}

private struct PTRippleOverlay: View {
    let ripple: PTRippleMotion
    let container: CGSize
    let color: Color

    var body: some View {
        let maxSide = max(container.width, container.height, 1)
        let radius = max(0, ripple.radius) * maxSide
        let center = CGPoint(x: ripple.origin.x * container.width, y: ripple.origin.y * container.height)
        let opacity = Double(PTProgress.clamp(ripple.opacity))
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(color.opacity(0.16 * opacity))
                .frame(width: radius * 1.25, height: radius * 1.25)
                .offset(x: center.x - radius * 0.625, y: center.y - radius * 0.625)
            Circle()
                .strokeBorder(color.opacity(0.55 * opacity), lineWidth: 3)
                .frame(width: radius * 2, height: radius * 2)
                .offset(x: center.x - radius, y: center.y - radius)
        }
        .frame(width: container.width, height: container.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

/// Modifier applied to the shared artwork layer so style-specific artwork
/// motion (scale, arc, rotation, circular morph) stays continuous through the
/// single collapsing artwork view.
struct PTArtworkMotionModifier: ViewModifier {
    let motion: PTArtworkMotion?

    func body(content: Content) -> some View {
        let scale = motion?.scale ?? 1
        let rotation = motion?.rotation ?? 0
        let offset = motion?.offset ?? .zero
        let opacity = motion?.opacity ?? 1
        content
            .scaleEffect(scale, anchor: .center)
            .rotationEffect(.degrees(Double(rotation)), anchor: .center)
            .offset(offset)
            .opacity(Double(PTProgress.clamp(opacity)))
    }
}
