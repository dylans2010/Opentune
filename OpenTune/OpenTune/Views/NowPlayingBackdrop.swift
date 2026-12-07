import OpenTuneCore
import SwiftUI
import UIKit

/// The Now Playing background: a plain, dark surface.
///
/// The artwork is never drawn behind the interface — a blurred copy of a cover
/// is still the cover, and a busy one makes the title, lyrics and controls
/// unreadable. Only a genuine motion artwork (a real animated clip resolved
/// through `MotionArtworkManager`) plays here, at a heavily dimmed level under
/// a graduated scrim, so the interface keeps its contrast whatever the cover
/// looks like.
struct NowPlayingBackdrop: View {
    let song: Song?
    let animated: Bool
    @Binding var motionActive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let base = Color(red: 14 / 255, green: 14 / 255, blue: 16 / 255)

    var body: some View {
        ZStack {
            Self.base

            // A soft top light, so the header area separates from the dock
            // without ever becoming a picture.
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.07), location: 0),
                    .init(color: Color.white.opacity(0.02), location: 0.32),
                    .init(color: .clear, location: 0.6),
                    .init(color: Color.black.opacity(0.32), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            if animated, !reduceTransparency, !reduceMotion {
                MotionArtworkBackground(song: song, active: $motionActive)
                    .opacity(0.5)
                    .transition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: animated)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.9), location: 0),
                                .init(color: .black.opacity(0.55), location: 0.45),
                                .init(color: .clear, location: 0.82)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .allowsHitTesting(false)
            }

            // The legibility scrim the whole interface sits on.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.30), location: 0),
                    .init(color: .black.opacity(0.18), location: 0.34),
                    .init(color: .black.opacity(0.42), location: 0.62),
                    .init(color: .black.opacity(0.82), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}
