import CoreGraphics
import Foundation
import OpenTuneCore

/// A plain RGB triple so transition math stays free of SwiftUI types and
/// stays `Sendable`.
struct PTRGBColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let neutral = PTRGBColor(red: 0.32, green: 0.34, blue: 0.42)
}

/// Everything a style needs to evaluate one frame. Source and destination
/// frames are resolved in the same coordinate space before the transition
/// starts, and re-resolved whenever orientation, safe areas or the accessory
/// frame change.
struct PTTransitionContext: Equatable, Sendable {
    var container: CGSize
    var miniFrame: CGRect
    var miniArtworkFrame: CGRect
    /// Unit point (0...1 in the container) where the gesture or tap started.
    var interactionPoint: CGPoint? = nil
    /// Vertical dismissal velocity, normalized to travel (+ = toward collapse).
    var velocity: CGFloat = 0
    var reduceMotion: Bool = false
    var reduceTransparency: Bool = false
    var albumColor: PTRGBColor? = nil
    /// True when the mini player lives in the system bottom accessory (wide
    /// capsule). False for the older floating mini player.
    var usesCompactAccessory: Bool = true
    var isPad: Bool = false

    var normalizedInteractionPoint: CGPoint {
        if let interactionPoint { return interactionPoint }
        guard container.width > 1, container.height > 1 else { return CGPoint(x: 0.5, y: 0.85) }
        return CGPoint(
            x: min(max(miniFrame.midX / container.width, 0), 1),
            y: min(max(miniFrame.midY / container.height, 0), 1)
        )
    }
}

/// What the shared artwork layer should do on top of the base collapse
/// geometry: extra scale, rotation, offset, opacity and corner morph.
struct PTArtworkMotion: Equatable, Sendable {
    var scale: CGFloat = 1
    var rotation: CGFloat = 0
    var offset: CGSize = .zero
    var opacity: CGFloat = 1
    /// 0 = rounded rectangle, 1 = full circle (Morph).
    var circleMorph: CGFloat = 0
}

enum PTRevealMask: Equatable, Sendable {
    /// Circle at a unit point; radius is a fraction of the longest side.
    case radial(center: CGPoint, radius: CGFloat)
    case horizontal(fraction: CGFloat)
    case vertical(fraction: CGFloat)
    case wave(fraction: CGFloat)
    case iris(radius: CGFloat)
    /// Two shutter panels opening from the center; 0 = closed, 1 = open.
    case panels(open: CGFloat)
}

struct PTRippleMotion: Equatable, Sendable {
    var origin: CGPoint
    var radius: CGFloat
    var opacity: CGFloat
}

/// The complete deterministic description of one transition frame. The same
/// struct drives the real player surface and the settings preview.
struct PTSample: Equatable, Sendable {
    var surfaceFrame: CGRect
    var cornerRadius: CGFloat
    var scrimOpacity: CGFloat = 0
    var glassOpacity: CGFloat = 0
    var compactContentOpacity: CGFloat = 0
    var expandedScale: CGFloat = 1
    var expandedOffset: CGSize = .zero
    var expandedRotation: CGFloat = 0
    var expandedOpacity: CGFloat = 1
    /// Extra fade for the expanded content's controls (0...1).
    var contentReveal: CGFloat = 1
    var artwork: PTArtworkMotion = .init()
    var revealMask: PTRevealMask? = nil
    var ripple: PTRippleMotion? = nil
    /// Album color wash behind the surface (0...1).
    var colorField: CGFloat = 0
    /// Refraction highlight strength (0...1).
    var shimmer: CGFloat = 0
    /// Backdrop treatment used by the preview's own backdrop layer.
    var backdropScale: CGFloat = 1
    var backdropOpacity: CGFloat = 1
    var backdropRotation: CGFloat = 0
    var backdropBlur: CGFloat = 0
    /// Depth of the drop shadow under the surface (1 = default).
    var shadowLift: CGFloat = 1
    /// Base geometry outputs kept so the expanded player's collapse modifiers
    /// stay continuous: size fraction of the artwork and the lower lift.
    var artworkSizeFraction: CGFloat = 0
    var lowerContentLift: CGFloat = 0

    /// Baseline frame straight from `PlayerCollapseGeometry` (Fluid's shape).
    static func base(from geometry: PlayerCollapseGeometry) -> PTSample {
        PTSample(
            surfaceFrame: geometry.surfaceFrame,
            cornerRadius: geometry.surfaceCornerRadius,
            scrimOpacity: geometry.scrimOpacity,
            glassOpacity: geometry.glassOpacity,
            compactContentOpacity: geometry.compactContentOpacity,
            artworkSizeFraction: geometry.artworkSizeFraction,
            lowerContentLift: geometry.lowerContentLift
        )
    }

    /// Reduce Motion and the user's effect switches. Any disabled effect is
    /// removed completely rather than merely shortened.
    func tuned(with customization: PTTransitionCustomization, reduceMotion: Bool, reduceTransparency: Bool) -> PTSample {
        var s = self
        if reduceMotion {
            let baseShape = PTSample(
                surfaceFrame: s.surfaceFrame,
                cornerRadius: s.cornerRadius,
                scrimOpacity: s.scrimOpacity,
                glassOpacity: 0,
                compactContentOpacity: s.compactContentOpacity,
                contentReveal: 1,
                artworkSizeFraction: s.artworkSizeFraction,
                lowerContentLift: s.lowerContentLift
            )
            return baseShape
        }
        let motion = CGFloat(min(max(customization.motionIntensity, 0), 1))
        let spring = CGFloat(min(max(customization.springIntensity, 0), 1))
        s.expandedOffset = CGSize(width: s.expandedOffset.width * motion, height: s.expandedOffset.height * motion)
        s.expandedRotation *= motion
        s.expandedScale = 1 + (s.expandedScale - 1) * (0.5 + 0.5 * spring)
        s.artwork.offset = CGSize(width: s.artwork.offset.width * motion, height: s.artwork.offset.height * motion)
        s.artwork.rotation *= motion
        if !customization.artworkMovement {
            s.artwork = PTArtworkMotion(opacity: s.artwork.opacity, circleMorph: s.artwork.circleMorph)
        }
        if !customization.backgroundAnimation {
            s.colorField = 0
            s.shimmer = 0
            s.backdropScale = 1
            s.backdropRotation = 0
            s.backdropBlur = 0
        }
        if !customization.glassEffects || reduceTransparency {
            s.glassOpacity = 0
            s.shimmer = 0
        }
        if !customization.blurEffects || reduceTransparency {
            s.backdropBlur = 0
        }
        if reduceTransparency {
            s.glassOpacity = 0
        }
        return s
    }
}
