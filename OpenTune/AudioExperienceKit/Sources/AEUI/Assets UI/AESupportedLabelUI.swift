#if canImport(SwiftUI)
import SwiftUI
import AEFoundation

/// The verified optimization badge.
///
/// The visible text is exactly **OpenTunes Optimized** and it is only ever rendered for a verified
/// state. No other state can produce it, regardless of caller configuration.
public struct AESupportedLabelUI: View {
    public static let badgeText = "OpenTunes Optimized"

    public enum Style: Sendable {
        case inline
        case compact
    }

    private let state: AEOptimizationState
    private let policyAllowsPartial: Bool
    private let style: Style
    private let artworkLuminance: Double?
    private let action: (() -> Void)?

    public init(
        state: AEOptimizationState,
        policyAllowsPartial: Bool = false,
        style: Style = .inline,
        artworkLuminance: Double? = nil,
        action: (() -> Void)? = nil
    ) {
        self.state = state
        self.policyAllowsPartial = policyAllowsPartial
        self.style = style
        self.artworkLuminance = artworkLuminance
        self.action = action
    }

    /// Pure visibility rule, exposed for testing and for hosts that gate their own layout.
    public static func isVisible(for state: AEOptimizationState, policyAllowsPartial: Bool = false) -> Bool {
        if case .optimized = state { return true }
        if case .partiallySupported = state { return policyAllowsPartial }
        return false
    }

    /// The badge text for a state, or nil when the badge must not appear.
    public static func text(for state: AEOptimizationState, policyAllowsPartial: Bool = false) -> String? {
        isVisible(for: state, policyAllowsPartial: policyAllowsPartial) ? badgeText : nil
    }

    public var body: some View {
        if Self.isVisible(for: state, policyAllowsPartial: policyAllowsPartial) {
            Group {
                if let action {
                    Button(action: action) { label }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the audio signal path and its verified provenance.")
                } else {
                    label
                }
            }
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.seal.fill")
                .imageScale(.small)
            Text(Self.badgeText)
                .font(style == .compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, style == .compact ? 6 : 8)
        .padding(.vertical, style == .compact ? 3 : 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(foreground.opacity(0.18), lineWidth: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.badgeText)
        .accessibilityAddTraits(.isStaticText)
    }

    private var foreground: Color {
        guard let artworkLuminance else { return .primary }
        return AEArtworkContrastResolver.preferredTextColor(artworkLuminance: artworkLuminance)
    }
}
#endif
