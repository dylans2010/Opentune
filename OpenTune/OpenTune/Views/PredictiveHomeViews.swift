import OpenTuneCore
import SwiftUI

// MARK: - Shared card target

/// The destination a Home card opens or plays, derived from either a
/// predictive suggestion or a Frequently Accessed item.
struct HomeCardTarget: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case song
        case album
        case artist
        case playlist
        case mix
        case rediscover
        case dj
    }

    var id: String
    var kind: Kind
    var title: String
    var subtitle: String
    var reason: String?
    var thumbnailUrl: String?
    var videoId: String?
    var browseId: String?
    var playlistId: String?
    var mixId: String?
    var rediscoverKind: RediscoverCollectionKind?
    var songs: [Song]
}

/// The actions a Home card offers. Implemented by HomeView, which owns the
/// player, the library and navigation.
struct HomeCardActions {
    var play: (HomeCardTarget) -> Void
    var shuffle: (HomeCardTarget) -> Void
    var playNext: (HomeCardTarget) -> Void
    var addToLibrary: (HomeCardTarget) -> Void
    var download: (HomeCardTarget) -> Void
    var canAddToLibrary: (HomeCardTarget) -> Bool
}

extension PredictiveHomeSuggestion {
    var target: HomeCardTarget {
        HomeCardTarget(
            id: id,
            kind: HomeCardTarget.Kind(rawValue: kind.rawValue) ?? .song,
            title: title,
            subtitle: subtitle,
            reason: reason,
            thumbnailUrl: thumbnailUrl,
            videoId: videoId,
            browseId: browseId,
            playlistId: playlistId,
            mixId: mixId,
            rediscoverKind: rediscoverKind,
            songs: songs
        )
    }
}

extension FrequentHomeItem {
    var target: HomeCardTarget {
        HomeCardTarget(
            id: id,
            kind: HomeCardTarget.Kind(rawValue: kind.rawValue) ?? .song,
            title: title,
            subtitle: subtitle,
            reason: nil,
            thumbnailUrl: thumbnailUrl,
            videoId: videoId,
            browseId: browseId,
            playlistId: playlistId,
            mixId: mixId,
            rediscoverKind: nil,
            songs: songs
        )
    }
}

extension View {
    /// Play / Shuffle / Play Next / Add to Library / Download, limited to
    /// the actions that make sense for the target's kind.
    func homeCardContextMenu(target: HomeCardTarget, actions: HomeCardActions) -> some View {
        contextMenu {
            Button { actions.play(target) } label: {
                Label("Play", systemImage: "play.fill")
            }
            Button { actions.shuffle(target) } label: {
                Label("Shuffle", systemImage: "shuffle")
            }
            if target.kind != .dj {
                Button { actions.playNext(target) } label: {
                    Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
            }
            if actions.canAddToLibrary(target) {
                Button { actions.addToLibrary(target) } label: {
                    Label("Add to Library", systemImage: "plus")
                }
            }
            if target.kind != .dj {
                Button { actions.download(target) } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
            }
        }
    }
}

// MARK: - Predictive carousel

struct PredictiveSuggestionCard: View {
    let target: HomeCardTarget
    var actions: HomeCardActions
    var onSelect: (HomeCardTarget) -> Void
    var width: CGFloat = 272

    /// Card width that grows with Dynamic Type so headline text keeps room
    /// at accessibility sizes; capped so the carousel still peeks the next
    /// card on wide screens.
    @ScaledMetric(relativeTo: .headline) private var scaledWidth: CGFloat = 272
    private var cardWidth: CGFloat { min(max(width, scaledWidth), 340) }

    var body: some View {
        Button {
            Haptics.selection()
            onSelect(target)
        } label: {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if (target.kind == .mix || target.kind == .rediscover), target.songs.count >= 2 {
                            MixCover(songs: target.songs, corner: AppRadius.lg)
                                .frame(width: cardWidth, height: cardWidth)
                        } else {
                            Artwork(url: target.thumbnailUrl, size: Art.card, corner: AppRadius.lg)
                                .frame(width: cardWidth, height: cardWidth)
                        }
                    }

                    Button {
                        Haptics.selection()
                        actions.play(target)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.body.weight(.bold))
                            .foregroundStyle(AppTheme.onAccentGlyph)
                            .frame(width: 44, height: 44)
                            .background(AppTheme.accent, in: Circle())
                            .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(AppSpacing.sm)
                    .accessibilityLabel("Play \(target.title)")
                }

                Text(target.title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                    .frame(maxWidth: cardWidth, alignment: .leading)

                Text(target.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(1)
                    .frame(maxWidth: cardWidth, alignment: .leading)

                if let reason = target.reason, !reason.isEmpty {
                    Text(reason)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textAccent)
                        .lineLimit(1)
                        .frame(maxWidth: cardWidth, alignment: .leading)
                }
            }
            .frame(width: cardWidth, alignment: .leading)
        }
        .buttonStyle(.plain)
        .homeCardContextMenu(target: target, actions: actions)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(target.title), \(target.subtitle). \(target.reason ?? "")")
    }
}

struct PredictiveCarouselSection: View {
    let suggestions: [PredictiveHomeSuggestion]
    @Binding var prominentId: String?
    var actions: HomeCardActions
    var onSelect: (HomeCardTarget) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            SectionTitle(title: "For You Right Now", strapline: "Picked from your listening")
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: AppSpacing.md) {
                    ForEach(suggestions) { suggestion in
                        PredictiveSuggestionCard(target: suggestion.target, actions: actions, onSelect: onSelect)
                            .id(suggestion.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $prominentId)
        }
    }
}

// MARK: - Frequently Accessed grid

struct FrequentAccessCell: View {
    let target: HomeCardTarget
    var actions: HomeCardActions
    var onSelect: (HomeCardTarget) -> Void

    @State private var tint: Color?

    var body: some View {
        Button {
            Haptics.selection()
            onSelect(target)
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Artwork(url: target.thumbnailUrl, size: Art.row, corner: AppRadius.sm)
                    .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 2) {
                    Text(target.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Text(target.subtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(AppSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous),
                tint: tint.map { AppTheme.adaptiveTint(from: $0) }
            )
        }
        .buttonStyle(.plain)
        .homeCardContextMenu(target: target, actions: actions)
        .accessibilityLabel("\(target.title), \(target.subtitle)")
        .task(id: target.thumbnailUrl) {
            // Async, cached palette extraction only — never synchronous image
            // analysis, and never during scroll (the task runs once per URL).
            tint = await ArtworkColorExtractor.shared.dominantColor(forArtwork: target.thumbnailUrl)
        }
    }
}

struct FrequentAccessGrid: View {
    let items: [FrequentHomeItem]
    var actions: HomeCardActions
    var onSelect: (HomeCardTarget) -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Two columns on iPhone; three on iPad so cells don't stretch across
    /// the full regular-width content area.
    private var columns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: AppSpacing.sm), count: count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            SectionTitle(title: "Frequently Accessed Music", strapline: "Your most-played music")
                .padding(.horizontal)

            LazyVGrid(columns: columns, spacing: AppSpacing.sm) {
                ForEach(items) { item in
                    FrequentAccessCell(target: item.target, actions: actions, onSelect: onSelect)
                }
            }
            .padding(.horizontal)
        }
    }
}

// MARK: - Detail sheets for card destinations

/// A mix / album / collection opened from a Home card, shown as a sheet with
/// the shared track-collection detail view.
struct TrackCollectionSheet: View {
    @Environment(\.dismiss) private var dismiss

    let selection: TrackCollectionSelection

    var body: some View {
        NavigationStack {
            TrackCollectionDetailView(title: selection.title, subtitle: selection.subtitle, songs: selection.songs)
                .navigationTitle(selection.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

struct RediscoverSheet: View {
    @Environment(\.dismiss) private var dismiss

    let kind: RediscoverCollectionKind

    var body: some View {
        NavigationStack {
            RediscoverDetailView(kind: kind)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

struct DJSessionSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DJView()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
