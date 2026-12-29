import CoreGraphics
import Foundation
import OpenTuneCore

/// The motion of every one of the 32 styles, expressed as a pure function of
/// normalized progress (0 = expanded, 1 = collapsed). Each style has its own
/// geometry or effect signature; no two differ only by timing. Every delta
/// vanishes at both endpoints, so expansion and collapse are exact inverses
/// and reversing mid-flight never jumps.
enum PTTransitionCatalog {

    static func sample(
        for style: PTTransitionStyle,
        progress: CGFloat,
        context: PTTransitionContext,
        base: PTSample
    ) -> PTSample {
        let p = PTProgress.clamp(progress)
        guard p > 0.0001, p < 0.9999 else { return base }
        var s = base
        let arc = PTProgress.bell(p)

        switch style {

        // MARK: Native & Fluid

        case .fluid:
            s.cornerRadius = base.cornerRadius + 6 * arc
            s.artwork.scale = 1 + 0.05 * arc
            s.expandedScale = 1 + 0.015 * arc
            s.compactContentOpacity = PTProgress.smoothstep(0.72, 0.95, p)

        case .continuous:
            s.glassOpacity = 0
            let capsule = min(base.surfaceFrame.width, base.surfaceFrame.height) / 2
            s.cornerRadius = PTProgress.lerp(
                PlayerCollapseGeometry.floatingCornerRadius,
                capsule,
                PTProgress.smoothstep(0.05, 0.88, p)
            )
            s.contentReveal = PTProgress.fall(p, from: 0.16, to: 0.58)
            s.compactContentOpacity = PTProgress.rise(p, from: 0.70, to: 0.90)

        case .canvas:
            s.colorField = window(p, in: 0.35, out: 0.92)
            s.revealMask = .iris(radius: 1.35 * (1 - PTProgress.smoothstep(0.04, 0.96, p)))
            s.cornerRadius = base.cornerRadius + 14 * arc
            s.backdropScale = 1 + 0.05 * arc

        case .elevate:
            s.expandedScale = 1 + 0.05 * arc
            s.shadowLift = 1 + 2.6 * arc
            s.cornerRadius = base.cornerRadius + 10 * arc
            s.artwork.scale = 1 + 0.06 * arc

        case .adaptive:
            if context.usesCompactAccessory, context.miniFrame.width > context.container.width * 0.62 {
                // Wide accessory: travel straight up with a light artwork lift.
                s.expandedOffset = CGSize(width: 0, height: -26 * arc)
                s.artwork.scale = 1 + 0.04 * arc
                s.cornerRadius = base.cornerRadius + 6 * arc
            } else {
                // Floating mini player: grow from its own horizontal position.
                let dx = context.container.width / 2 - context.miniFrame.midX
                s.expandedScale = 1 + 0.06 * arc
                s.expandedOffset = CGSize(width: dx * 0.25 * arc, height: -18 * arc)
                s.artwork.offset = CGSize(width: -dx * 0.18 * arc, height: 0)
                s.shadowLift = 1 + 1.6 * arc
            }

        case .liquid:
            s.glassOpacity = min(1, max(base.glassOpacity, 0.85 * arc))
            s.surfaceFrame = base.surfaceFrame.insetBy(dx: -7 * arc, dy: -12 * arc)
            s.cornerRadius = base.cornerRadius + 12 * arc
            s.artwork.scale = 1 + 0.03 * arc
            s.shimmer = 0.35 * arc

        // MARK: Cinematic

        case .cinematic:
            s.artwork.scale = 1 + 0.16 * arc
            s.backdropScale = 1 + 0.09 * arc
            s.backdropOpacity = 1 - 0.28 * arc
            s.expandedOffset = CGSize(width: 0, height: 18 * arc)
            s.shadowLift = 1 + 1.2 * arc
            s.contentReveal = PTProgress.fall(p, from: 0.14, to: 0.52)
            s.compactContentOpacity = PTProgress.rise(p, from: 0.76, to: 0.96)

        case .spotlight:
            s.scrimOpacity = base.scrimOpacity + 0.32 * arc
            s.revealMask = .radial(
                center: CGPoint(x: 0.5, y: 0.38),
                radius: 1.5 * (1 - PTProgress.smoothstep(0.05, 0.98, p))
            )
            s.artwork.scale = 1 + 0.08 * arc
            s.backdropOpacity = 1 - 0.45 * arc
            s.cornerRadius = base.cornerRadius + 6 * arc

        case .horizon:
            s.revealMask = .horizontal(fraction: 1 - PTProgress.smoothstep(0.05, 0.95, p))
            s.artwork.offset = CGSize(width: -40 * arc, height: 0)
            s.backdropScale = 1 + 0.05 * arc
            s.expandedScale = 1 + 0.02 * arc
            s.cornerRadius = base.cornerRadius + 4 * arc

        case .parallax:
            s.artwork.offset = CGSize(width: 0, height: -54 * arc)
            s.artwork.scale = 1 + 0.06 * arc
            s.expandedOffset = CGSize(width: 0, height: 26 * arc)
            s.backdropScale = 1 + 0.14 * arc
            s.backdropOpacity = 1 - 0.2 * arc
            s.contentReveal = PTProgress.fall(p, from: 0.2, to: 0.58)
            s.cornerRadius = base.cornerRadius + 6 * arc

        case .focus:
            s.backdropBlur = 10 * arc
            s.backdropScale = 1 + 0.07 * arc
            s.scrimOpacity = base.scrimOpacity + 0.12 * arc
            s.expandedScale = 1 + 0.035 * arc
            s.artwork.scale = 1 + 0.05 * arc
            s.cornerRadius = base.cornerRadius + 8 * arc

        case .kenBurns:
            s.artwork.scale = 1 + 0.12 * arc
            s.artwork.offset = CGSize(width: 18 * arc, height: -10 * arc)
            s.backdropScale = 1 + 0.03 * arc
            s.cornerRadius = base.cornerRadius + 4 * arc

        // MARK: Geometry & Motion

        case .morph:
            s.artwork.circleMorph = arc
            s.artwork.scale = 1 + 0.03 * arc
            s.cornerRadius = base.cornerRadius + 18 * arc
            s.glassOpacity = base.glassOpacity

        case .elastic:
            let e = PTProgress.springBell(p, resistance: 1)
            s.expandedScale = 1 + 0.055 * e
            s.artwork.scale = 1 + 0.07 * e
            s.cornerRadius = base.cornerRadius + 8 * abs(e)
            s.surfaceFrame = base.surfaceFrame.insetBy(dx: 0, dy: -6 * abs(e))

        case .arc:
            let side: CGFloat = context.miniFrame.midX < context.container.width / 2 ? -1 : 1
            s.artwork.offset = CGSize(width: 84 * arc * side, height: -48 * arc)
            s.artwork.rotation = 12 * arc * side
            s.artwork.scale = 1 + 0.03 * arc
            s.cornerRadius = base.cornerRadius + 6 * arc

        case .cascade:
            let early = (1 - p) * (1 - PTProgress.smoothstep(0.0, 0.45, p))
            s.contentReveal = PTProgress.fall(p, from: 0.12, to: 0.46)
            s.expandedOffset = CGSize(width: 0, height: 26 * arc)
            s.artwork.scale = 1 + 0.08 * early
            s.artwork.offset = CGSize(width: 0, height: -20 * early)
            s.cornerRadius = base.cornerRadius + 5 * arc

        case .unfold:
            s.revealMask = .vertical(fraction: 1 - PTProgress.smoothstep(0.04, 0.96, p))
            s.cornerRadius = base.cornerRadius + 10 * arc
            s.artwork.scale = 1 + 0.02 * arc
            s.expandedOffset = CGSize(width: 0, height: 14 * arc)

        case .orbit:
            let side: CGFloat = context.miniFrame.midX < context.container.width / 2 ? 1 : -1
            s.artwork.offset = CGSize(width: -46 * arc * side, height: 26 * arc)
            s.artwork.rotation = 6 * arc * side
            s.artwork.scale = 1 - 0.03 * arc
            s.cornerRadius = base.cornerRadius + 12 * arc

        case .magnetic:
            let pull = arc
            s.expandedOffset = CGSize(width: 0, height: -30 * pull)
            s.expandedScale = 1 - 0.06 * pull
            s.artwork.scale = 1 + 0.10 * pull
            s.artwork.offset = CGSize(
                width: (context.container.width / 2 - context.miniFrame.midX) * 0.12 * pull,
                height: -16 * pull
            )
            s.cornerRadius = base.cornerRadius + 8 * pull

        case .momentum:
            let direction: CGFloat = context.velocity >= 0 ? 1 : -1
            let energy = 1 + min(1, abs(context.velocity))
            s.expandedOffset = CGSize(width: 36 * arc * direction * min(1.6, energy), height: 0)
            s.artwork.offset = CGSize(width: 22 * arc * direction, height: 0)
            s.artwork.rotation = 3 * arc * direction
            s.expandedScale = 1 + 0.02 * arc * energy

        // MARK: Glass & Material

        case .glassBloom:
            s.glassOpacity = min(1, base.glassOpacity * 1.4 + 0.6 * arc)
            s.colorField = window(p, in: 0.32, out: 0.95)
            s.surfaceFrame = base.surfaceFrame.insetBy(dx: -4 * arc, dy: -7 * arc)
            s.cornerRadius = base.cornerRadius + 6 * arc

        case .refraction:
            s.shimmer = arc
            s.artwork.scale = 1 + 0.03 * arc
            s.expandedScale = 1 + 0.02 * arc
            s.cornerRadius = base.cornerRadius + 4 * arc
            s.glassOpacity = base.glassOpacity

        case .prism:
            s.colorField = window(p, in: 0.28, out: 0.92)
            s.backdropRotation = 8 * arc
            s.backdropScale = 1 + 0.10 * arc
            s.artwork.rotation = -4 * arc
            s.expandedScale = 1 + 0.02 * arc

        case .aurora:
            s.colorField = window(p, in: 0.45, out: 0.98) * 0.9
            s.backdropScale = 1 + 0.08 * arc
            s.expandedOffset = CGSize(width: 0, height: 12 * arc)
            s.artwork.scale = 1 + 0.04 * arc
            s.cornerRadius = base.cornerRadius + 6 * arc

        case .frost:
            let frost = PTProgress.smoothstep(0.18, 0.88, p) * (1 - PTProgress.smoothstep(0.94, 1.0, p))
            s.glassOpacity = min(1, max(base.glassOpacity, 0.78 * frost))
            s.expandedScale = 1 - 0.03 * arc
            s.backdropScale = 1 + 0.03 * arc
            s.cornerRadius = base.cornerRadius + 4 * arc

        case .ripple:
            s.ripple = PTRippleMotion(
                origin: context.normalizedInteractionPoint,
                radius: PTProgress.lerp(0.05, 1.15, PTProgress.easeOut(p)),
                opacity: 0.8 * arc
            )
            s.cornerRadius = base.cornerRadius + 22 * arc
            s.artwork.scale = 1 - 0.02 * arc
            s.scrimOpacity = base.scrimOpacity + 0.1 * arc

        // MARK: Expressive

        case .pulse:
            // A short impulse right after the expansion starts, then settle.
            let impulse = sin(p * PTProgress.pi) * exp(-3.2 * p) * 2.4
            s.expandedScale = 1 + 0.05 * impulse
            s.artwork.scale = 1 + 0.10 * impulse
            s.cornerRadius = base.cornerRadius + 5 * impulse
            s.shadowLift = 1 + 1.5 * impulse

        case .wave:
            s.revealMask = .wave(fraction: 1 - PTProgress.smoothstep(0.04, 0.94, p))
            s.artwork.offset = CGSize(width: 0, height: 16 * arc)
            s.expandedOffset = CGSize(width: 12 * arc, height: 0)
            s.cornerRadius = base.cornerRadius + 8 * arc

        case .float:
            s.expandedOffset = CGSize(width: 0, height: -24 * arc)
            s.expandedScale = 1 - 0.04 * arc
            s.shadowLift = 1 + 2.0 * arc
            s.artwork.offset = CGSize(width: 0, height: -12 * arc)

        case .gravity:
            let drop = p * p * (1 - p) * 4
            s.expandedOffset = CGSize(width: 0, height: 60 * drop)
            s.artwork.offset = CGSize(width: 0, height: -36 * drop)
            s.artwork.scale = 1 + 0.06 * drop
            s.shadowLift = 1 + 3 * drop
            s.cornerRadius = base.cornerRadius + 6 * drop

        case .shutter:
            s.revealMask = .panels(open: 1 - PTProgress.smoothstep(0.04, 0.94, p))
            s.artwork.scale = 1 + 0.05 * arc
            s.cornerRadius = base.cornerRadius + 8 * arc
            s.scrimOpacity = base.scrimOpacity

        case .dissolve:
            s.contentReveal = PTProgress.fall(p, from: 0.14, to: 0.56)
            s.backdropOpacity = 1 - 0.85 * arc
            s.compactContentOpacity = PTProgress.smoothstep(0.58, 0.90, p)
            s.artwork.scale = 1 + 0.02 * arc
        }

        return s
    }

    /// 0 at p = 0, rises quickly, holds, then fades to 0 at `out`. Used for
    /// colors and fields that must not tint either resting state.
    private static func window(_ p: CGFloat, in fadeIn: CGFloat, out fadeOut: CGFloat) -> CGFloat {
        PTProgress.smoothstep(0, 0.10, p) * (1 - PTProgress.smoothstep(fadeIn, fadeOut, p))
    }
}
