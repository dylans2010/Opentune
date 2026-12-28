import SwiftUI

extension View {
    func openTuneScrollEdgeEffects() -> some View {
        modifier(OpenTuneScrollEdgeEffectsModifier())
    }
}

/// Keeps the system tab bar always expanded. Older systems have no minimize
/// behaviour, so the modifier does nothing there.
struct TabBarMinimizeDisabled: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.never)
        } else {
            content
        }
    }
}

private struct OpenTuneScrollEdgeEffectsModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}
