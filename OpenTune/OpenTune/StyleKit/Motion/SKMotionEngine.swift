import SwiftUI

// MARK: - Motion engine
//
// Centralizes animation parameters. `animation(_:)` and `spring()` produce the
// tuned values; every StyleKit-driven animation (lyrics transitions, gallery
// previews, artwork effects) consumes them, and consumers can ask whether
// decorative motion is permitted.

@MainActor
@Observable
final class SKMotionEngine {
    static let shared = SKMotionEngine()

    private(set) var current = SKMotionStyle()
    private var lastApplied: SKMotionStyle?

    private init() {}

    func apply(_ style: SKMotionStyle) {
        guard style != lastApplied else { return }
        lastApplied = style
        current = style
    }

    // MARK: Derived animation values

    /// Whether decorative/optional motion is allowed right now. `systemReduce`
    /// is the view's `accessibilityReduceMotion` environment value.
    func allowsDecorativeMotion(systemReduce: Bool) -> Bool {
        if systemReduce || current.reducedAnimationMode || current.disableOptionalAnimations {
            return false
        }
        return current.preset != .static
    }

    /// Scales a base duration by preset + user speed.
    func duration(_ base: Double) -> Double {
        base * presetDurationFactor * current.transitionDuration / max(0.2, current.speedMultiplier)
    }

    private var presetDurationFactor: Double {
        switch current.preset {
        case .system: return 1.0
        case .smooth: return 1.1
        case .snappy: return 0.65
        case .fluid: return 0.9
        case .cinematic: return 1.6
        case .elastic: return 1.2
        case .minimal: return 0.4
        case .static: return 0.001
        }
    }

    func animation(easing: SKAnimationEasing = .easeOut, base: Double = 0.35) -> Animation {
        let d = duration(base)
        switch easing {
        case .linear: return .linear(duration: d)
        case .easeIn: return .easeIn(duration: d)
        case .easeOut: return .easeOut(duration: d)
        case .easeInOut: return .easeInOut(duration: d)
        case .smooth: return .smooth(duration: d)
        case .spring: return spring()
        }
    }

    func spring() -> Animation {
        .spring(response: springResponse, dampingFraction: current.springDamping)
    }

    var springResponse: Double {
        current.springResponse * presetDurationFactor / max(0.2, current.speedMultiplier)
    }

    /// Returns nil when motion should be suppressed entirely.
    func animationOrNil(easing: SKAnimationEasing = .easeOut, base: Double = 0.35, systemReduce: Bool) -> Animation? {
        allowsDecorativeMotion(systemReduce: systemReduce) ? animation(easing: easing, base: base) : nil
    }
}

// MARK: - Lyrics animation engine

/// Turns `SKLyricsAnimation` into concrete timing/curves synchronized with the
/// playback clock. Never fabricates word timing — when a line has no words,
/// word-driven styles degrade to a line-level reveal.
@MainActor
final class SKLyricsAnimationEngine {
    static let shared = SKLyricsAnimationEngine()

    private init() {}

    struct LineTransition: Sendable {
        var duration: Double
        var animation: Animation
        var movementDistance: CGFloat
        var blurRadius: CGFloat
        var scale: CGFloat
    }

    func transition(for style: SKLyricsAnimation, motion: SKMotionStyle) -> LineTransition {
        let engine = SKMotionEngine.shared
        let base = style.duration
        let distance = CGFloat(style.movementDistance * style.intensity)
        switch style.style {
        case .fade:
            return LineTransition(duration: engine.duration(base), animation: engine.animation(easing: style.easing, base: base), movementDistance: 0, blurRadius: 0, scale: 1)
        case .blurTransition:
            return LineTransition(duration: engine.duration(base), animation: engine.animation(easing: style.easing, base: base), movementDistance: 0, blurRadius: 8 * style.intensity, scale: 1)
        case .scale:
            return LineTransition(duration: engine.duration(base), animation: engine.animation(easing: style.easing, base: base), movementDistance: 0, blurRadius: 0, scale: 0.94)
        case .spring, .bounce, .elastic:
            return LineTransition(duration: engine.duration(base), animation: .spring(response: engine.springResponse, dampingFraction: style.damping), movementDistance: distance, blurRadius: 0, scale: 0.96)
        case .slide:
            return LineTransition(duration: engine.duration(base), animation: engine.animation(easing: style.easing, base: base), movementDistance: distance, blurRadius: 0, scale: 1)
        case .floating:
            return LineTransition(duration: engine.duration(base * 1.4), animation: engine.animation(easing: .smooth, base: base * 1.4), movementDistance: distance * 1.5, blurRadius: 0, scale: 1)
        case .cinematic:
            return LineTransition(duration: engine.duration(base * 1.6), animation: engine.animation(easing: .easeInOut, base: base * 1.6), movementDistance: distance, blurRadius: 3 * style.intensity, scale: 0.98)
        case .typewriter, .characterReveal:
            return LineTransition(duration: engine.duration(base), animation: .linear(duration: engine.duration(base)), movementDistance: 0, blurRadius: 0, scale: 1)
        case .spotlight:
            return LineTransition(duration: engine.duration(base), animation: engine.animation(easing: style.easing, base: base), movementDistance: 0, blurRadius: 0, scale: 1.02)
        case .wave:
            return LineTransition(duration: engine.duration(base), animation: engine.animation(easing: style.easing, base: base), movementDistance: distance, blurRadius: 0, scale: 1)
        case .beatReactive:
            return LineTransition(duration: engine.duration(base * 0.6), animation: engine.animation(easing: .spring, base: base * 0.6), movementDistance: distance * 0.5, blurRadius: 0, scale: 0.97)
        case .smoothReveal, .wordHighlight, .syllableHighlight, .karaoke,
             .gradientProgression, .glowPulse, .wordEmphasis:
            return LineTransition(duration: engine.duration(base), animation: engine.animation(easing: style.easing, base: base), movementDistance: distance, blurRadius: 0, scale: 1)
        }
    }

    /// Fraction of the *line* to reveal for progressive styles when only
    /// line-level timing exists. Returns 1 when the line has ended or the
    /// style is not progressive.
    func revealFraction(style: SKLyricsAnimation, lineStartMs: Int64, lineEndMs: Int64, positionMs: Int64) -> CGFloat {
        guard positionMs >= lineStartMs, positionMs < lineEndMs else {
            return positionMs >= lineEndMs ? 1 : 0
        }
        switch style.style {
        case .typewriter, .characterReveal, .karaoke, .gradientProgression:
            let span = max(1, lineEndMs - lineStartMs)
            return CGFloat(min(1, max(0, Double(positionMs - lineStartMs) / Double(span))))
        default:
            return 1
        }
    }
}
