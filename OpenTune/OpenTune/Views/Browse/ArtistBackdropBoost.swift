import OpenTuneCore
import SwiftUI

struct ArtistBackdropBoost: View {
    let tint: Color?
    let secondaryTint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            AppTheme.background
            if !reduceTransparency {
                let strength = colorScheme == .dark ? 1.0 : 0.68
                if let secondaryTint {
                    RadialGradient(
                        colors: [secondaryTint.opacity(0.38 * strength), .clear],
                        center: .topTrailing,
                        startRadius: 0,
                        endRadius: 480
                    )
                }
                if let tint {
                    LinearGradient(
                        stops: [
                            .init(color: tint.opacity(0.50 * strength), location: 0),
                            .init(color: tint.opacity(0.32 * strength), location: 0.3),
                            .init(color: tint.opacity(0.16 * strength), location: 0.6),
                            .init(color: tint.opacity(0.05 * strength), location: 0.85),
                            .init(color: tint.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.45), value: tint)
    }
}
