import SwiftUI

extension View {
    /// Removes the system's top scroll edge effect for every scrollable view
    /// inside this view.
    ///
    /// OpenTune paints its own surfaces (nav bars, headers, artwork backdrops)
    /// flush against the status bar, so the system blur that appears under the
    /// top safe area is never wanted. The setting is applied once at each
    /// presentation root — `RoutedStack`, `RootView` and `PlayerView` — and
    /// SwiftUI carries it down to descendant `List`, `ScrollView` and `Form`
    /// containers, including sheets and full-screen covers presented from
    /// those roots. The bottom edge keeps the system's behaviour.
    ///
    /// New scrolling screens inherit this automatically by being inside a
    /// `RoutedStack`; a screen presented in its own window or UIKit host
    /// should apply it directly to its scrolling container.
    func openTuneScrollEdgeEffects() -> some View {
        scrollEdgeEffectHidden(true, for: .top)
    }
}
