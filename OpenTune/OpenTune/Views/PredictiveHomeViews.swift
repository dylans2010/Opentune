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
    var isInLibrary: (HomeCardTarget) -> Bool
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
                let isSaved = actions.isInLibrary(target)
                Button(role: isSaved ? .destructive : nil) {
                    actions.addToLibrary(target)
                } label: {
                    Label(isSaved ? "Remove from Library" : "Add to Library", systemImage: "music.pages")
                }
                .tint(isSaved ? AppTheme.destructive : AppTheme.accent)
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
    var isProminent: Bool = true
    var width: CGFloat = 272

    /// Card width that grows with Dynamic Type so headline text keeps room
    /// at accessibility sizes; capped so the carousel still peeks the next
    /// card on wide screens.
    @ScaledMetric(relativeTo: .headline) private var scaledWidth: CGFloat = 272
    private var cardWidth: CGFloat { min(max(width, scaledWidth), 340) }
    @State private var tint: Color?

    private var artworkURLForTint: String? {
        target.thumbnailUrl ?? target.songs.first?.thumbnailUrl
    }

    private var motionTarget: MotionArtworkTarget? {
        switch target.kind {
        case .song:
            if let song = target.songs.first {
                return .song(song)
            }
            if let videoId = target.videoId, let key = MotionArtworkPolicy.songKey(videoId) {
                return MotionArtworkTarget(keys: [key], title: target.title)
            }
            return nil
        case .album:
            let motion = MotionArtworkTarget.album(
                browseId: target.browseId ?? target.playlistId ?? "",
                title: target.title,
                songs: target.songs
            )
            return motion.keys.isEmpty ? nil : motion
        case .playlist:
            guard let id = target.playlistId ?? target.browseId,
                  let key = MotionArtworkPolicy.albumKey(albumId: id) else { return nil }
            return MotionArtworkTarget(keys: [key], title: target.title)
        case .artist:
            let keys = MotionArtworkPolicy.artistKeys(browseId: target.browseId, name: target.title)
            return keys.isEmpty ? nil : MotionArtworkTarget(keys: keys, title: target.title)
        case .mix, .rediscover, .dj:
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                Button {
                    Haptics.selection()
                    onSelect(target)
                } label: {
                    Group {
                        if (target.kind == .mix || target.kind == .rediscover), target.songs.count >= 2 {
                            MixCover(songs: target.songs, corner: 0)
                                .frame(width: cardWidth, height: cardWidth)
                        } else if target.kind == .song, let song = target.songs.first {
                            MotionArtworkView(song: song, staticURL: target.thumbnailUrl, size: Art.card, corner: 0)
                                .frame(width: cardWidth, height: cardWidth)
                                .motionArtworkCovered(!isProminent)
                        } else if let motionTarget {
                            if target.kind == .artist {
                                MotionArtworkView(artistKeys: motionTarget.keys, staticURL: target.thumbnailUrl, size: Art.card, corner: 0)
                                    .frame(width: cardWidth, height: cardWidth)
                                    .motionArtworkCovered(!isProminent)
                            } else {
                                MotionArtworkView(
                                    albumKeys: motionTarget.keys,
                                    albumTitle: target.kind == .album ? target.title : nil,
                                    artist: target.songs.first?.artist,
                                    staticURL: target.thumbnailUrl,
                                    size: Art.card,
                                    corner: 0
                                )
                                    .frame(width: cardWidth, height: cardWidth)
                                    .motionArtworkCovered(!isProminent)
                            }
                        } else {
                            Artwork(url: target.thumbnailUrl, size: Art.card, corner: 0)
                                .frame(width: cardWidth, height: cardWidth)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(target.title)")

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

                if actions.canAddToLibrary(target) {
                    HomeCardLibraryButton(target: target, actions: actions)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(AppSpacing.sm)
                }
            }

            Button {
                Haptics.selection()
                onSelect(target)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.title)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)

                    Text(target.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.vertical, AppSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .frame(width: cardWidth, alignment: .leading)
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous),
            tint: tint.map { AppTheme.adaptiveTint(from: $0).opacity(0.25) }
        )
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        .homeCardContextMenu(target: target, actions: actions)
        .accessibilityElement(children: .contain)
        .task(id: artworkURLForTint) {
            tint = await ArtworkColorExtractor.shared.dominantColor(forArtwork: artworkURLForTint)
        }
    }
}

struct PredictiveCarouselSection: View {
    let suggestions: [PredictiveHomeSuggestion]
    @Binding var prominentId: String?
    var actions: HomeCardActions
    var onSelect: (HomeCardTarget) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            SectionTitle(title: "For You Right Now")
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: AppSpacing.md) {
                    ForEach(suggestions) { suggestion in
                        PredictiveSuggestionCard(
                            target: suggestion.target,
                            actions: actions,
                            onSelect: onSelect,
                            isProminent: (prominentId ?? suggestions.first?.id) == suggestion.id
                        )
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

// MARK: - Quick Picks grid

struct FrequentAccessCell: View {
    let target: HomeCardTarget
    var actions: HomeCardActions
    var onSelect: (HomeCardTarget) -> Void

    @State private var artworkPalette: (url: String, color: Color)?

    private var artworkURL: String? { target.thumbnailUrl ?? target.songs.first?.thumbnailUrl }

    private var artworkTint: Color? {
        guard artworkPalette?.url == artworkURL else { return nil }
        return artworkPalette?.color
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
    }

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Button {
                Haptics.selection()
                onSelect(target)
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Artwork(url: artworkURL, size: Art.row, corner: 6)
                        .frame(width: 38, height: 38)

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
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)

            if actions.canAddToLibrary(target) {
                HomeCardLibraryButton(target: target, actions: actions)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            cardShape.fill((artworkTint ?? .gray).opacity(artworkTint == nil ? 0.12 : 0.36))
        }
        .liquidGlass(in: cardShape, tint: artworkTint?.opacity(0.46))
        .homeCardContextMenu(target: target, actions: actions)
        .accessibilityElement(children: .contain)
        .task(id: artworkURL) {
            guard let url = artworkURL,
                  let color = await ArtworkColorExtractor.shared.dominantColor(forArtwork: url),
                  !Task.isCancelled else { return }
            artworkPalette = (url, color)
        }
    }
}

private struct HomeCardLibraryButton: View {
    let target: HomeCardTarget
    let actions: HomeCardActions

    var body: some View {
        let isSaved = actions.isInLibrary(target)
        Button(role: isSaved ? .destructive : nil) {
            Haptics.selection()
            actions.addToLibrary(target)
        } label: {
            Image(systemName: "music.pages")
                .font(.body.weight(.semibold))
                .foregroundStyle(isSaved ? AppTheme.destructive : AppTheme.primaryText)
                .frame(width: 44, height: 44)
                .background(AppTheme.card.opacity(0.85), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .tint(isSaved ? AppTheme.destructive : AppTheme.accent)
        .accessibilityLabel(isSaved ? "Remove \(target.title) from Library" : "Add \(target.title) to Library")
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
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    /// Quick Picks shows albums and artists only, with at most one slot per artist.
    private var displayedItems: [FrequentHomeItem] {
        var seenArtists = Set<String>()
        return items.filter { item in
            guard item.kind == .album || item.kind == .artist else { return false }
            let key = item.artistKey
            return key.isEmpty || seenArtists.insert(key).inserted
        }
    }

    var body: some View {
        let visibleItems = displayedItems
        if !visibleItems.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "Quick Picks")
                    .padding(.horizontal)

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(visibleItems) { item in
                        FrequentAccessCell(target: item.target, actions: actions, onSelect: onSelect)
                    }
                }
                .padding(.horizontal)
            }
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

