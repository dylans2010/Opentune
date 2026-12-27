import OpenTuneCore
import SwiftUI

struct SearchTopResultCard: View, Equatable {
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute
    @ScaledMetric(relativeTo: .headline) private var artworkSize: CGFloat = 56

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
            HStack(spacing: AppSpacing.sm) {
                SearchEntityArtwork(entity: entity, size: Art.card, corner: AppRadius.sm)
                    .frame(width: artworkSize, height: artworkSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entity.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                    SubtitleLine(text: entity.typeLine, explicit: entity.isExplicit, font: .caption)
                }
                Spacer(minLength: 0)
                Image(systemName: entity.startsPlayback ? "play.fill" : "chevron.forward")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(entity.startsPlayback ? AppTheme.textAccent : AppTheme.subtle)
                    .frame(width: 30, height: 30)
                    .background(
                        entity.startsPlayback ? AppTheme.accent.opacity(0.14) : Color.clear,
                        in: Circle()
                    )
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, AppSpacing.sm)
            .padding(.vertical, AppSpacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous), tint: AppTheme.accent.opacity(0.055), interactive: true)
        }
        .buttonStyle(.plain)
        .songContextMenu(entity.song)
        .accessibilityLabel("Top result: \(entity.title), \(entity.typeLine)")
        .accessibilityIdentifier("search-top-result")
    }
}
