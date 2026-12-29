import CoreGraphics
import Foundation

/// A transition implementation. Every style conforms to this protocol so the
/// real player and the settings preview run the exact same code.
protocol PTTransitionAnimating: Sendable {
    var style: PTTransitionStyle { get }
    /// Computes one frame. Must be a pure function of its inputs, return the
    /// resting `base` sample at progress 0 (expanded) and leave the endpoints
    /// exact so cancellation and reversal never jump.
    func sample(progress: CGFloat, context: PTTransitionContext, base: PTSample) -> PTSample
}

/// The built-in animator: one stateless evaluator per style from the catalog.
struct PTBuiltInAnimator: PTTransitionAnimating {
    let style: PTTransitionStyle

    func sample(progress: CGFloat, context: PTTransitionContext, base: PTSample) -> PTSample {
        PTTransitionCatalog.sample(for: style, progress: progress, context: context, base: base)
    }
}

/// Resolves the animator for a style and handles unsupported combinations.
enum PTTransitionRegistry {
    static let allStyles: [PTTransitionStyle] = PTTransitionStyle.allCases

    static func animator(for style: PTTransitionStyle, customization: PTTransitionCustomization? = nil) -> any PTTransitionAnimating {
        let effective: PTTransitionStyle
        if let customization {
            effective = resolvedStyle(style, customization: customization)
        } else {
            effective = style
        }
        return PTBuiltInAnimator(style: effective)
    }

    /// Some styles depend on an effect the user can turn off. Rather than
    /// playing a weaker copy, they fall back to a complete style that shares
    /// their motion idea.
    static func resolvedStyle(_ style: PTTransitionStyle, customization: PTTransitionCustomization) -> PTTransitionStyle {
        switch style {
        case .liquid, .glassBloom:
            return customization.glassEffects ? style : .fluid
        case .frost:
            return customization.glassEffects ? style : .dissolve
        case .refraction:
            return customization.glassEffects ? style : .kenBurns
        default:
            return style
        }
    }

    static func isAvailable(_ style: PTTransitionStyle) -> Bool {
        // Every style ships for iOS 18+. Metal-free fallbacks (shape and
        // gradient layers) are used for Ripple, Wave and Refraction, so no
        // shader or newer OS is required.
        true
    }

    static func search(_ query: String, in styles: [PTTransitionStyle] = allStyles) -> [PTTransitionStyle] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return styles }
        return styles.filter { style in
            style.title.lowercased().contains(trimmed)
                || style.detail.lowercased().contains(trimmed)
                || style.category.title.lowercased().contains(trimmed)
                || style.rawValue.lowercased().contains(trimmed)
        }
    }
}
