import OpenTuneCore
import SwiftUI

struct ArtistHeaderView: View {
    let page: ArtistPage
    let browseId: String
    let headerHeight: CGFloat
    let artworkColors: Bool
    let headerTint: Color?
    /// Hi-res provider photography when ArtistMetadataManager resolved one.
    var imageURLOverride: String? = nil
    /// Resolved metadata — supplies Spotify's monthly audience when the
    /// catalog page doesn't publish one.
    var metadata: ArtistMetadata? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollOffset: CGFloat = 0

    private var statsText: String? {
        let listeners = page.monthlyListenerCount?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let listeners, !listeners.isEmpty { return listeners }
        if FeatureFlags.isEnabled(FeatureFlags.spotifyArtistStats),
           let monthly = metadata?.spotifyMonthlyListeners {
            return "\(ArtistMetadata.formattedAudience(monthly)) Monthly Listeners"
        }
        let subscribers = page.subscriberCountText?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let subscribers, !subscribers.isEmpty { return subscribers }
        return nil
    }

    var body: some View {
        let tint = artworkColors ? AppTheme.adaptiveTint(from: headerTint) : AppTheme.accent
        let overscroll = max(0, -scrollOffset)
        let scrolled = max(0, scrollOffset)
        let fade = min(1, scrolled / max(1, headerHeight))

        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: headerHeight)
            .background {
                GeometryReader { geo in
                    MotionArtworkView(
                        artistKeys: MotionArtworkPolicy.artistKeys(browseId: browseId, name: page.name),
                        staticURL: imageURLOverride ?? page.thumbnailUrl,
                        size: Art.player,
                        corner: 0
                    )
                    .aspectRatio(contentMode: .fill)
                    // Faces sit in the top third of press photography — anchor
                    // the fill there so aspect-fill never crops them away.
                    .frame(width: geo.size.width, height: headerHeight + overscroll, alignment: .top)
                    .clipped()
                    .offset(y: reduceMotion ? 0 : (scrollOffset < 0 ? -overscroll : scrolled * 0.25))
                    .opacity(1 - fade * 0.35)
                }
            }
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [.black.opacity(0.42), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 120)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: tint.opacity(0.16), location: 0.35),
                        .init(color: AppTheme.background.opacity(0.72), location: 0.72),
                        .init(color: AppTheme.background, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: min(240, headerHeight * 0.6))
            }
            .overlay(alignment: .bottom) {
                if colorScheme == .light {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black.opacity(0.28), location: 0.45),
                            .init(color: .black.opacity(0.12), location: 0.85),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 160)
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 4) {
                    Text(page.name ?? "")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                        .shadow(color: .black.opacity(0.45), radius: 8, y: 2)

                    if let statsText {
                        Text(statsText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
            }
            .clipped()
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, newValue in
                scrollOffset = newValue
            }
    }
}
