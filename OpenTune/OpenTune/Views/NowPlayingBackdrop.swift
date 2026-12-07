import OpenTuneCore
import SwiftUI
import UIKit

/// The Now Playing background: the album artwork itself, edge to edge.
///
/// The screen never falls back to a generated colour palette. A cached blurred
/// copy of the artwork carries its colour into the lower half, the artwork is
/// drawn at full size on top so its shapes stay recognisable, and a graduated
/// black scrim keeps titles, lyrics and controls legible. When genuine motion
/// artwork is available the clip plays full bleed in place of the still and
/// fades into the same scrim.
struct NowPlayingBackdrop: View {
    let song: Song?
    let artworkURL: String?
    let animated: Bool
    @Binding var motionActive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var wash: UIImage?
    @State private var washURL: String?

    var body: some View {
        ZStack {
            Color.black

            if let artworkURL {
                if let wash, washURL == artworkURL, !reduceTransparency {
                    Image(uiImage: wash)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .saturation(1.30)
                        .opacity(animated ? 0.80 : 0.16)
                        .clipped()
                        .transition(.opacity)
                }

                // The artwork at full size, so the listener keeps the real
                // image (and its detail) rather than an extracted colour.
                if animated {
                    Artwork(url: artworkURL, size: Art.player, corner: 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .scaleEffect(1.04)
                        .opacity(reduceTransparency ? 0 : washURL == artworkURL ? 0.55 : 1)
                        .transition(.opacity)
                }
            }

            if animated, !reduceTransparency {
                MotionArtworkBackground(song: song, active: $motionActive)
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.18), location: 0),
                    .init(color: .black.opacity(0.04), location: 0.22),
                    .init(color: .black.opacity(0.20), location: 0.50),
                    .init(color: .black.opacity(0.62), location: 0.76),
                    .init(color: .black.opacity(0.90), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: artworkURL)
        .task(id: artworkURL) {
            guard let artworkURL else {
                wash = nil
                washURL = nil
                return
            }
            let blurred = await BlurredArtworkCache.shared.image(for: artworkURL)
            guard !Task.isCancelled else { return }
            wash = blurred
            washURL = artworkURL
        }
    }
}
