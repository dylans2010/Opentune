import OpenTuneCore
import SwiftUI

struct SearchTopResultCard: View, Equatable {
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute
    @ScaledMetric(relativeTo: .headline) private var artworkSize: CGFloat = 72

    let entity: SearchEntity
    let session: SearchSession

    nonisolated static func == (lhs: SearchTopResultCard, rhs: SearchTopResultCard) -> Bool {
        lhs.entity == rhs.entity
    }

    var body: some View {
        Button {
            Haptics.selection()
            SearchEntityOpener.open(entity, session: session, player: player, openRoute: openRoute)
        } label: {
            HStack(spacing: AppSpacing.md) {
                SearchEntityArtwork(entity: entity, size: Art.card, corner: AppRadius.md)
                    .frame(width: artworkSize, height: artworkSize)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Top Result")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                    Text(entity.title)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    SubtitleLine(text: entity.typeLine, explicit: entity.isExplicit)
                }
                Spacer(minLength: 0)
                Image(systemName: entity.startsPlayback ? "play.circle.fill" : "chevron.forward")
                    .font(entity.startsPlayback ? .system(size: 32) : .body.weight(.semibold))
                    .foregroundStyle(entity.startsPlayback ? AppTheme.textAccent : AppTheme.subtle)
                    .accessibilityHidden(true)
            }
            .padding(AppSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Top result: \(entity.title), \(entity.typeLine)")
        .accessibilityIdentifier("search-top-result")
    }
}
