import SwiftUI

// MARK: - StyleKit environment
//
// The root injects the resolved style once. Every descendant can read the
// compiled tokens through `\.skCompiled`; views that read them are rebuilt when
// a customization changes the tokens. Inheritable values (tint, font design)
// reach views that do not read anything, so the whole interface follows the
// active style without a restart.

private struct SKCompiledStyleKey: EnvironmentKey {
    static let defaultValue = SKCompiledStyle.initial
}

extension EnvironmentValues {
    /// The compiled design tokens for the active style.
    var skCompiled: SKCompiledStyle {
        get { self[SKCompiledStyleKey.self] }
        set { self[SKCompiledStyleKey.self] = newValue }
    }
}

// MARK: - Root styling

struct SKThemedRootModifier: ViewModifier {
    @Environment(\.skStyle) private var style
    @Environment(\.skCompiled) private var tokens

    @ViewBuilder
    func body(content: Content) -> some View {
        if FeatureFlags.isEnabled(FeatureFlags.stylesConfig) {
            content
                .environment(\.skCompiled, tokens)
                .tint(SKThemeEngine.shared.accent(for: style.theme.darkMode == .light ? .light : .dark))
                .fontDesign(style.typography.base.design.design)
                .symbolRenderingMode(.hierarchical)
        } else {
            // Core Customization off: the interface keeps its shipped styling.
            content
        }
    }
}

extension View {
    /// Applies the inheritable part of the active style and publishes the
    /// compiled tokens to every descendant. Applied once, at the app root.
    func skThemedRoot() -> some View {
        modifier(SKThemedRootModifier())
    }
}

// MARK: - Token helpers

/// Corner radius scaled by the active style's theme and card settings.
struct SKTokenCornerRadius {
    @Environment(\.skCompiled) private var tokens
    @Environment(\.skStyle) private var style

    var card: CGFloat {
        CGFloat(tokens.sizes.componentCardCornerRadius)
    }

    var artwork: CGFloat {
        CGFloat(tokens.sizes.playerArtworkCornerRadius)
    }

    /// Scales a base radius by the theme's corner scale.
    func scaled(_ base: CGFloat) -> CGFloat {
        base * CGFloat(style.theme.tokens.cornerRadiusScale)
    }
}

/// Spacing that follows the style's density.
struct SKTokenSpacing {
    @Environment(\.skCompiled) private var tokens

    func scaled(_ base: CGFloat) -> CGFloat {
        base * CGFloat(tokens.spacing.densityScale)
    }

    var cardGap: CGFloat {
        CGFloat(tokens.spacing.cardGap)
    }
}

// MARK: - Shared surface

/// A card surface that follows the style's material and corner settings.
/// Used by shared components so one change reaches every list that shows cards.
struct SKCardSurfaceModifier: ViewModifier {
    var padding: CGFloat = 12

    @Environment(\.skCompiled) private var tokens
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let radius = CGFloat(tokens.sizes.componentCardCornerRadius)
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(AppTheme.card)
                    .opacity(reduceTransparency ? 1 : max(0.2, min(1, tokens.materials.transparency)))
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    /// Card surface that follows the active style.
    func skCardSurface(padding: CGFloat = 12) -> some View {
        modifier(SKCardSurfaceModifier(padding: padding))
    }
}

// MARK: - Dismissal safety

/// Every screen opened under the root keeps its own navigation state while
/// tokens change; this modifier only marks a surface as style-aware so the
/// inspector can name it. It does not change layout.
struct SKStyleAwareModifier: ViewModifier {
    let identifier: String
    @Environment(\.skCompiled) private var tokens

    func body(content: Content) -> some View {
        content
            .accessibilityIdentifier("stylekit-surface-\(identifier)")
            .animation(nil, value: tokens.contentHash)
    }
}

extension View {
    /// Marks a production surface as style-aware. The read of `\.skCompiled`
    /// makes the view rebuild when the active style changes.
    func skStyleAware(_ identifier: String) -> some View {
        modifier(SKStyleAwareModifier(identifier: identifier))
    }
}
