import CoreGraphics
import Foundation

/// Pure curve helpers shared by every transition style. Progress is always
/// 0 (expanded, Now Playing) to 1 (collapsed, Mini Player), so every style is
/// deterministic and reversal keeps the exact current visual state.
enum PTProgress {
    static let pi = CGFloat(Double.pi)

    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * clamp(t)
    }

    static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
        let t = clamp((x - edge0) / (edge1 - edge0))
        return t * t * (3 - 2 * t)
    }

    static func easeIn(_ x: CGFloat) -> CGFloat {
        let t = clamp(x)
        return t * t * t
    }

    static func easeOut(_ x: CGFloat) -> CGFloat {
        let t = clamp(x)
        return 1 - (1 - t) * (1 - t) * (1 - t)
    }

    static func easeInOut(_ x: CGFloat) -> CGFloat {
        let t = clamp(x)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// 0 at both endpoints, 1 at the midpoint — a bell envelope for effects
    /// that must leave both resting states untouched.
    static func bell(_ x: CGFloat) -> CGFloat {
        let t = clamp(x)
        return 4 * t * (1 - t)
    }

    /// Damped spring bump: 0 at both endpoints, overshoots slightly past 1.
    static func springBell(_ x: CGFloat, resistance: CGFloat = 1) -> CGFloat {
        let t = clamp(x)
        let decay = exp(-2.2 * t)
        return sin(pi * 3 * t) * (1 - t) * resistance
    }

    /// Windowed curve: 0 before `start`, rises to 1 at `end`.
    static func rise(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        smoothstep(start, end, value)
    }

    /// Windowed curve: 1 before `start`, falls to 0 at `end`.
    static func fall(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        1 - smoothstep(start, end, value)
    }
}
