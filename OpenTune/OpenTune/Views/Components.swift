import OpenTuneCore
import SwiftUI
import UIKit

enum Theme {
    static var accent: Color { AppTheme.accent }
    static var background: Color { AppTheme.background }
    static var card: Color { AppTheme.card }
    static var subtle: Color { AppTheme.subtle }
}

extension AppTheme {
    static var onAccentGlyph: Color {
        let ui = UIColor(accent)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        func linearized(_ c: CGFloat) -> CGFloat {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linearized(r) + 0.7152 * linearized(g) + 0.0722 * linearized(b)
        return luminance > 0.30 ? .black : .white
    }
}

enum Route: Hashable {
    case collection(browseId: String, title: String?)
    case artist(browseId: String)
    case playlist(id: String)
    case radio
    case radioStation(RadioStation)
    case concerts(artistName: String, artistId: String?)
    case artistSongs(name: String, browseId: String, artistBrowseId: String? = nil)
    case shelf(browseId: String, title: String)

    static func of(browseId: String, title: String? = nil) -> Route {
        BrowseType.of(browseId) == .artist ? .artist(browseId: browseId) : .collection(browseId: browseId, title: title)
    }
}

enum ArtworkImageCache {
    static let shared = ArtworkCache.shared

    static func downsampled(data: Data, url: URL, maxPixelSize: Int? = nil) -> UIImage? {
        ArtworkCache.downsampled(data: data, url: url, maxPixelSize: maxPixelSize)
    }
}

struct Artwork: View {
    let url: String?
    var size: Int = Art.row
    var corner: CGFloat = AppRadius.sm
    var circle = false
    /// Second image tried when the first URL fails to load, so a cover never
    /// falls back to a placeholder while another source has the image.
    var fallbackURL: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loadedImage: UIImage?
    @State private var didFadeIn = false

    private var resolvedURL: URL? {
        url.artworkAt(size)
    }

    private var resolvedFallbackURL: URL? {
        fallbackURL.artworkAt(size)
    }

    var body: some View {
        let displayed = loadedImage
            ?? resolvedURL.flatMap { ArtworkImageCache.shared.cachedImage(for: $0, maxPixelSize: size) }
            ?? resolvedFallbackURL.flatMap { ArtworkImageCache.shared.cachedImage(for: $0, maxPixelSize: size) }

        ZStack {
            placeholder
            if let displayed {
                Image(uiImage: displayed)
                    .resizable()
                    .scaledToFill()
                    .opacity(didFadeIn || loadedImage == nil ? 1 : 0)
            }
        }
        .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: corner, style: .continuous)))
        .task(id: "\(url ?? "")|\(fallbackURL ?? "")") {
            guard let primary = resolvedURL ?? resolvedFallbackURL else {
                loadedImage = nil
                return
            }
            if let cached = ArtworkImageCache.shared.cachedImage(for: primary, maxPixelSize: size) {
                loadedImage = cached
                didFadeIn = true
                return
            }
            didFadeIn = false
            var fetched = await ArtworkImageCache.shared.image(for: primary, maxPixelSize: size)
            if fetched == nil, !Task.isCancelled, primary != resolvedFallbackURL, let fallback = resolvedFallbackURL {
                fetched = await ArtworkImageCache.shared.image(for: fallback, maxPixelSize: size)
            }
            guard !Task.isCancelled else { return }
            loadedImage = fetched
            if reduceMotion {
                didFadeIn = true
            } else {
                withAnimation(.easeOut(duration: 0.22)) {
                    didFadeIn = true
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            AppTheme.card
            Image(systemName: "music.note")
                .font(.body)
                .foregroundStyle(AppTheme.tertiaryText)
        }
    }
}

struct ExplicitBadge: View {
    @ScaledMetric(relativeTo: .caption2) private var badgeSize: CGFloat = 14

    var body: some View {
        Text("E")
            .font(.system(size: max(9, badgeSize * 0.64), weight: .bold))
            .foregroundStyle(AppTheme.subtle)
            .frame(width: badgeSize, height: badgeSize)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(AppTheme.separator))
            .accessibilityLabel("Explicit")
    }
}

struct SubtitleLine: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let text: String
    var explicit = false
    var font: Font = .subheadline
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: 5) {
            if explicit { ExplicitBadge() }
            Text(text)
                .font(font)
                .foregroundStyle(tint ?? AppTheme.subtle)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
    }
}

struct IndexedSong: Identifiable {
    let id: String
    let index: Int
    let song: Song
}

extension Array where Element == Song {
    var indexed: [IndexedSong] {
        var seen: [String: Int] = [:]
        seen.reserveCapacity(count)
        return enumerated().map { index, song in
            let occurrence = seen[song.videoId, default: 0]
            seen[song.videoId] = occurrence + 1
            return IndexedSong(id: occurrence == 0 ? song.videoId : "\(song.videoId)#\(occurrence)", index: index, song: song)
        }
    }
}

struct SongRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var status: NowPlayingStatus
    @EnvironmentObject private var library: Library
    @State private var creditsRevision = 0
    @ScaledMetric(relativeTo: .body) private var artworkSize: CGFloat = 50

    let song: Song
    var number: Int?
    var subtitle: String?
    var trailingText: String?
    var showsArtworkWithNumber = false
    var inPlaylist: String?
    var isSelected: Bool?
    var artworkURLOverride: String?
    var onTap: () -> Void

    init(
        song: Song,
        number: Int? = nil,
        subtitle: String? = nil,
        trailingText: String? = nil,
        showsArtworkWithNumber: Bool = false,
        inPlaylist: String? = nil,
        isSelected: Bool? = nil,
        artworkURLOverride: String? = nil,
        onTap: @escaping () -> Void
    ) {
        self.song = song
        self.number = number
        self.subtitle = subtitle
        self.trailingText = trailingText
        self.showsArtworkWithNumber = showsArtworkWithNumber
        self.inPlaylist = inPlaylist
        self.isSelected = isSelected
        self.artworkURLOverride = artworkURLOverride
        self.onTap = onTap
    }

    private var isPlaying: Bool {
        status.currentId == song.videoId
    }

    private var subtitleText: String {
        subtitle ?? [song.artistLine, song.durationText].compactMap { $0 }.joined(separator: " • ")
    }

    var body: some View {
        let _ = creditsRevision
        HStack(spacing: AppSpacing.sm) {
            Button {
                Haptics.selection()
                onTap()
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    if let isSelected {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? AppTheme.textAccent : AppTheme.subtle)
                            .accessibilityHidden(true)
                    }

                    if let number {
                        Text("\(number)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(isPlaying ? AppTheme.textAccent : AppTheme.subtle)
                            .frame(minWidth: 28)
                        if showsArtworkWithNumber {
                            artworkThumbnail
                        }
                    } else {
                        artworkThumbnail
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.body.weight(.medium))
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .foregroundStyle(isPlaying ? AppTheme.textAccent : AppTheme.primaryText)

                        HStack(spacing: 5) {
                            if library.isDownloaded(song) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textAccent)
                                    .accessibilityLabel("Downloaded")
                            }
                            SubtitleLine(text: subtitleText, explicit: song.isExplicit == true)
                        }
                    }

                    Spacer(minLength: 0)

                    if let trailingText {
                        Text(trailingText)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(AppTheme.subtle)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(AppTheme.elevatedSurface.opacity(0.85), in: Capsule())
                            .accessibilityHidden(true)
                    }

                    SongDownloadStatusBadge(videoId: song.videoId)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilitySummary)
            .accessibilityHint(isSelected != nil ? "Double tap to toggle selection" : "Double tap to play")
            .onAppear { ArtistCreditsObserver.request(song) }
            .onReceive(NotificationCenter.default.publisher(for: .songArtistCreditsDidChange)) { note in
                if let ids = note.userInfo?["videoIds"] as? [String] {
                    if ids.contains(song.videoId) { creditsRevision &+= 1 }
                } else {
                    creditsRevision &+= 1
                }
            }
            .accessibilityAddTraits(isSelected == true ? [.isSelected] : [])

            if isSelected == nil {
                SongLibraryButton(song: song)
                SongMenu(song: song, inPlaylist: inPlaylist)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .contextMenu {
            SongMenuContent(song: song, inPlaylist: inPlaylist)
        }
    }

    private var artworkThumbnail: some View {
        ZStack {
            Artwork(url: artworkURLOverride ?? song.thumbnailUrl)
                .frame(width: artworkSize, height: artworkSize)
            if isPlaying {
                RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous)
                    .fill(.black.opacity(0.45))
                    .frame(width: artworkSize, height: artworkSize)
                NowPlayingBars(playing: status.isPlaying)
            }
        }
    }

    private var accessibilitySummary: String {
        var parts = [song.title, song.artist]
        if song.isExplicit == true { parts.append("Explicit") }
        if isPlaying { parts.append(status.isPlaying ? "Playing" : "Paused") }
        if library.isDownloaded(song) { parts.append("Downloaded") }
        if let duration = song.durationText, !duration.isEmpty { parts.append(duration) }
        return parts.joined(separator: ", ")
    }
}

struct SongDownloadStatusBadge: View {
    @ObservedObject private var observer = DownloadProgressObserver.shared
    let videoId: String

    var body: some View {
        if let job = observer.job(for: videoId) {
            switch job.state {
            case .queued:
                Image(systemName: "clock")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .accessibilityLabel("Queued for download")
            case .resolving, .verifying:
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Preparing download")
            case .downloading:
                if let expected = job.expectedBytes, expected > 0 {
                    ZStack {
                        Circle().stroke(AppTheme.separator, lineWidth: 2.2)
                        Circle().trim(from: 0, to: max(0.04, job.progress))
                            .stroke(AppTheme.accent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 18, height: 18)
                    .accessibilityLabel("Downloading, \(Int(job.progress * 100)) percent")
                } else {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityLabel("Downloading")
                }
            case .paused:
                Image(systemName: "pause.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .accessibilityLabel("Download paused")
            case .failed:
                Image(systemName: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.destructive)
                    .accessibilityLabel("Download failed")
            case .completed, .cancelled:
                EmptyView()
            }
        }
    }
}

@MainActor
@Observable
final class SongActionCoordinator {
    static let shared = SongActionCoordinator()

    struct PlaylistRequest: Identifiable {
        let id: String
        let song: Song
    }

    struct EditRequest: Identifiable {
        let id: String
    }

    var playlistRequest: PlaylistRequest?
    var editRequest: EditRequest?

    func presentAddToPlaylist(_ song: Song) {
        playlistRequest = PlaylistRequest(id: song.videoId, song: song)
    }

    func presentEditInfo(_ videoId: String) {
        editRequest = EditRequest(id: videoId)
    }
}

/// One shared sheet host for Add to Playlist and Edit Info, so song rows do
/// not each carry their own sheet modifiers while scrolling.
struct SongActionSheets: ViewModifier {
    @State private var coordinator = SongActionCoordinator.shared

    func body(content: Content) -> some View {
        @Bindable var coordinator = coordinator
        content
            .sheet(item: $coordinator.playlistRequest) { request in
                PlaylistPicker(song: request.song)
            }
            .sheet(item: $coordinator.editRequest) { request in
                TrackMetadataEditor(videoId: request.id)
            }
    }
}

extension View {
    func songActionSheets() -> some View {
        modifier(SongActionSheets())
    }

    @ViewBuilder
    func songContextMenu(_ song: Song?, inPlaylist: String? = nil) -> some View {
        if let song {
            contextMenu {
                SongMenuContent(song: song, inPlaylist: inPlaylist)
            }
        } else {
            self
        }
    }
}

struct SongMenuContent: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @Environment(\.openRoute) private var openRoute
    let song: Song
    var inPlaylist: String?

    private var shareURL: URL {
        URL(string: "https://music.youtube.com/watch?v=\(song.videoId)")!
    }

    var body: some View {
        Section {
            Button {
                Haptics.impact(.light)
                SongActionCoordinator.shared.presentAddToPlaylist(song)
            } label: {
                Label("Add to Playlist", systemImage: "text.badge.plus")
            }
            .tint(AppTheme.accent)
        }

        Section("Playback") {
                Button {
                    Haptics.impact(.light)
                    player.playNext(song)
                } label: {
                    Label("Play next", systemImage: "text.insert")
                }

                Button {
                    Haptics.impact(.light)
                    player.addToQueue(song)
                } label: {
                    Label("Add to queue", systemImage: "text.append")
                }

                Button {
                    Haptics.impact(.light)
                    player.play([song])
                } label: {
                    if song.isLocalTrack {
                        Label("Play", systemImage: "play")
                    } else {
                        Label("Start radio", systemImage: "dot.radiowaves.left.and.right")
                    }
                }

                if !song.isLocalTrack {
                    Button {
                        Haptics.impact(.light)
                        player.play([song])
                        NotificationCenter.default.post(name: .openTuneShowLyrics, object: nil)
                    } label: {
                        Label("View Lyrics", systemImage: "music.note")
                    }
                }
            }

            Section("Library") {
                Button(role: library.isSavedSong(song) ? .destructive : nil) {
                    Haptics.impact(.light)
                    library.toggleSavedSong(song)
                } label: {
                    Label(
                        library.isSavedSong(song) ? "Remove from Library" : "Add to Library",
                        systemImage: "music.pages"
                    )
                }
                .tint(library.isSavedSong(song) ? AppTheme.destructive : AppTheme.accent)

                Button(role: library.isLiked(song) ? .destructive : nil) {
                    Haptics.impact(.light)
                    library.toggleLike(song)
                } label: {
                    library.isLiked(song)
                        ? Label("Remove from Favorites", systemImage: "heart.slash")
                        : Label("Favorite", systemImage: "heart")
                }
                .tint(library.isLiked(song) ? AppTheme.destructive : AppTheme.accent)

                if let inPlaylist {
                    Button(role: .destructive) {
                        library.remove(song.videoId, from: inPlaylist)
                    } label: {
                        Label("Remove from playlist", systemImage: "minus.circle")
                    }
                }

                if library.isSavedSong(song) || library.isLiked(song) || library.isDownloaded(song) {
                    Button(role: .destructive) {
                        if library.isSavedSong(song) { library.toggleSavedSong(song) }
                        if library.isLiked(song) { library.toggleLike(song) }
                        if library.isDownloaded(song) { library.removeDownload(song.videoId) }
                    } label: {
                        Label("Remove from Library", systemImage: "trash")
                    }
                    .tint(AppTheme.destructive)
                }
            }

            Section("Offline") {
                SongOfflineMenuItems(song: song) {
                    SongActionCoordinator.shared.presentEditInfo(song.videoId)
                }
            }

            Section("Navigate") {
                if let openRoute, let artistId = song.artistId {
                    Button { openRoute(.artist(browseId: artistId)) } label: {
                        Label("Go to artist", systemImage: "person")
                    }
                }

                if let openRoute, let albumId = song.albumId {
                    Button { openRoute(.collection(browseId: albumId, title: song.albumName)) } label: {
                        Label("Go to album", systemImage: "square.stack")
                    }
                }
            }

            if !song.isLocalTrack {
                Section("Share") {
                    ShareLink(item: shareURL, subject: Text(song.title), message: Text(verbatim: "\(song.title) — \(song.artist)")) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
            }
    }
}

struct SongMenu: View {
    let song: Song
    var inPlaylist: String?

    var body: some View {
        Menu {
            SongMenuContent(song: song, inPlaylist: inPlaylist)
        } label: {
            Image(systemName: "ellipsis")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("More options for \(song.title)"))
    }
}

struct SongLibraryButton: View {
    @EnvironmentObject private var library: Library
    let song: Song

    var body: some View {
        let isSaved = library.isSavedSong(song)
        Button(role: isSaved ? .destructive : nil) {
            Haptics.selection()
            library.toggleSavedSong(song)
        } label: {
            Image(systemName: "music.pages")
                .font(.body.weight(.medium))
                .foregroundStyle(isSaved ? AppTheme.destructive : AppTheme.subtle)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(isSaved ? AppTheme.destructive : AppTheme.accent)
        .accessibilityLabel(isSaved ? "Remove \(song.title) from Library" : "Add \(song.title) to Library")
        .accessibilityIdentifier("save-song-\(song.videoId)")
    }
}

struct SongOfflineMenuItems: View {
    @EnvironmentObject private var library: Library
    @ObservedObject private var downloadObserver = DownloadProgressObserver.shared
    let song: Song
    var onEditInfo: () -> Void

    var body: some View {
        if song.isLocalTrack {
            Button { onEditInfo() } label: {
                Label("Edit Info", systemImage: "pencil")
            }
        } else if library.isDownloaded(song) {
            Button(role: .destructive) {
                library.removeDownload(song.videoId)
            } label: {
                Label("Remove Download", systemImage: "trash")
            }
        } else if let state = downloadObserver.state(for: song.videoId),
                  [.queued, .resolving, .downloading, .verifying].contains(state) {
            Button {
                library.pauseDownload(song.videoId)
            } label: {
                Label("Pause Download", systemImage: "pause.circle")
            }
            Button(role: .destructive) {
                library.cancelDownload(song.videoId)
            } label: {
                Label("Cancel Download", systemImage: "xmark.circle")
            }
        } else if downloadObserver.state(for: song.videoId) == .paused {
            Button {
                library.resumeDownload(song.videoId)
            } label: {
                Label("Resume Download", systemImage: "play.circle")
            }
            Button(role: .destructive) {
                library.cancelDownload(song.videoId)
            } label: {
                Label("Cancel Download", systemImage: "xmark.circle")
            }
        } else if downloadObserver.state(for: song.videoId) == .failed {
            Button {
                library.retryDownload(song.videoId)
            } label: {
                Label("Retry Download", systemImage: "arrow.clockwise.circle")
            }
        } else {
            Button {
                library.download(song)
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
        }
    }
}

extension Array where Element == LocalPlaylist {
    /// Order for Add to Playlist pickers: playlists changed since creation come
    /// first, most recently changed at the top; untouched playlists follow,
    /// newest first, leaving the oldest untouched playlist last.
    func orderedForAddingToPlaylist() -> [LocalPlaylist] {
        sorted { lhs, rhs in
            let lhsChanged = lhs.updatedAt.timeIntervalSince(lhs.createdAt) > 0.001
            let rhsChanged = rhs.updatedAt.timeIntervalSince(rhs.createdAt) > 0.001
            if lhsChanged != rhsChanged { return lhsChanged }
            if lhsChanged {
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            } else if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id < rhs.id
        }
    }
}

struct PlaylistPicker: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    let song: Song
    @State private var naming = false

    private var playlistsContainingSong: [LocalPlaylist] {
        library.playlists.filter { playlist in
            playlist.songs.contains { $0.videoId == song.videoId }
        }
        .orderedForAddingToPlaylist()
    }

    private var otherPlaylists: [LocalPlaylist] {
        let containingIds = Set(playlistsContainingSong.map(\.id))
        return library.playlists.filter { !containingIds.contains($0.id) }
            .orderedForAddingToPlaylist()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    songCard
                    if !playlistsContainingSong.isEmpty {
                        sectionHeader("Currently in:")
                        VStack(spacing: 10) {
                            ForEach(playlistsContainingSong) { playlist in
                                playlistRow(playlist, alreadyContainsSong: true)
                            }
                        }
                    }
                    sectionHeader(playlistsContainingSong.isEmpty ? "Playlists" : "Other Playlists")
                    if otherPlaylists.isEmpty {
                        Text(playlistsContainingSong.isEmpty ? "Create a playlist to add this song." : "This song is already in every playlist.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                    } else {
                        VStack(spacing: 10) {
                            ForEach(otherPlaylists) { playlist in
                                playlistRow(playlist, alreadyContainsSong: false)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background(
                LinearGradient(
                    colors: [AppTheme.accent.opacity(0.10), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        naming = true
                    } label: {
                        Label("New Playlist", systemImage: "plus")
                    }
                    .accessibilityIdentifier("add-to-playlist-new")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $naming) {
                CreatePlaylistView(initialSongs: [song]) { _ in dismiss() }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var songCard: some View {
        HStack(spacing: AppSpacing.md) {
            Artwork(url: song.thumbnailUrl, size: Art.card)
                .frame(width: 68, height: 68)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(song.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(2)
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.sm)
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous),
            tint: AppTheme.accent.opacity(0.08)
        )
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(LocalizedStringKey(title))
            .font(.title3.weight(.bold))
            .foregroundStyle(AppTheme.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func playlistRow(_ playlist: LocalPlaylist, alreadyContainsSong: Bool) -> some View {
        Button {
            guard !alreadyContainsSong else { return }
            Haptics.impact(.light)
            if library.add(song, to: playlist.id) {
                dismiss()
            }
        } label: {
            HStack(spacing: AppSpacing.sm) {
                PlaylistCover(playlist: playlist).frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .foregroundStyle(AppTheme.primaryText)
                    Text(songCount(playlist.songs.count))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
                if alreadyContainsSong {
                    Label("Added", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textAccent)
                } else {
                    Image(systemName: "plus.circle")
                        .foregroundStyle(AppTheme.textAccent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous),
                tint: alreadyContainsSong ? AppTheme.accent.opacity(0.12) : nil,
                interactive: !alreadyContainsSong
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if alreadyContainsSong {
                Button(role: .destructive) {
                    Haptics.impact(.medium)
                    library.remove(song.videoId, from: playlist.id)
                } label: {
                    Label("Remove from Playlist", systemImage: "trash")
                }
            }
        }
        .disabled(alreadyContainsSong)
        .accessibilityValue(alreadyContainsSong ? Text("Already contains this song") : Text(""))
        .accessibilityHint(alreadyContainsSong ? "Press and hold to remove from this playlist" : "")
    }
}

struct EmptyCoverFallback: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [AppTheme.accent.opacity(0.55), AppTheme.card], startPoint: .topLeading, endPoint: .bottomTrailing)
            Color.black.opacity(0.35)
            Image(systemName: "music.note.list")
                .font(.system(size: 100, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
        }
    }
}

struct PreviewButton: View {
    let song: Song
    @ObservedObject var previews: PreviewCoordinator
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library

    var body: some View {
        if previews.supportsPreview(song) {
            Button {
                previews.preview(song, player: player, localURL: library.offline(song.videoId)?.url)
            } label: {
                ZStack {
                    if previews.isPreviewing(song) {
                        Circle()
                            .trim(from: 0, to: max(0.03, previews.progress))
                            .stroke(AppTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 28, height: 28)
                    }
                    Image(systemName: previews.isPreviewing(song) ? "stop.fill" : "play.fill")
                        .font(.caption)
                        .foregroundStyle(AppTheme.primaryText)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(previews.isPreviewing(song) ? "Stop preview of \(song.title)" : "Preview \(song.title), 15 seconds")
        }
    }
}

struct PlaylistCover: View {
    let playlist: LocalPlaylist
    var corner: CGFloat = AppRadius.sm

    var body: some View {
        let covers = playlist.covers
        let custom = Library.customArtworkURL(for: playlist)
        Group {
            if playlist.id == LocalPlaylist.likedSongsID {
                Image("LikedSongs")
                    .resizable()
                    .scaledToFill()
            } else if let custom {
                Artwork(url: custom.absoluteString, size: Art.card, corner: 0)
            } else if covers.count >= 4 {
                MosaicGridLayout {
                    ForEach(Array(covers.prefix(4).enumerated()), id: \.offset) { _, url in
                        Artwork(url: url, size: Art.row, corner: 0)
                    }
                }
            } else if let first = covers.first {
                Artwork(url: first, size: Art.card, corner: 0)
            } else {
                EmptyCoverFallback()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct MosaicGridLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let half = CGSize(width: bounds.width / 2, height: bounds.height / 2)
        for (index, subview) in subviews.enumerated() {
            let origin = CGPoint(
                x: bounds.minX + (index % 2 == 1 ? half.width : 0),
                y: bounds.minY + (index >= 2 ? half.height : 0)
            )
            subview.place(at: origin, proposal: ProposedViewSize(half))
        }
    }
}

struct FilterChip: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color? = nil
    var isSelected: Bool
    var action: () -> Void

    private var highlight: Color { tint ?? AppTheme.accent }

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                if let systemImage {
                    Image.symbol(systemImage)
                        .font(.caption.weight(.bold))
                }
                Text(LocalizedStringKey(title))
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(isSelected ? highlight : AppTheme.primaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .frame(minHeight: 44)
            .liquidGlass(
                in: Capsule(),
                tint: isSelected ? highlight.opacity(0.24) : nil,
                interactive: true
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

func normalizedCoverJPEG(_ data: Data) -> Data? {
    guard let image = UIImage(data: data) else { return nil }
    let maxSide: CGFloat = 1200
    let scale = min(1, maxSide / max(image.size.width, image.size.height))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let resized = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    return resized.jpegData(compressionQuality: 0.88)
}

func songCount(_ n: Int) -> String { String(localized: "\(n) songs", comment: "Number of songs; pluralized in the string catalog") }

struct ShelfCard: View {
    let item: ShelfItem
    var width: CGFloat? = nil
    @ScaledMetric(relativeTo: .subheadline) private var scaledWidth: CGFloat = 150

    var body: some View {
        MediaCard(
            title: item.title,
            subtitle: item.subtitle,
            thumbnailUrl: item.thumbnailUrl,
            explicit: item.explicit,
            isCircle: item.type == .artist,
            width: width ?? scaledWidth
        )
    }
}

struct MediaCard: View {
    let title: String
    var subtitle: String = ""
    var thumbnailUrl: String?
    var explicit: Bool = false
    var isCircle: Bool = false
    var width: CGFloat? = 150
    var corner: CGFloat = 10

    var body: some View {
        VStack(alignment: isCircle ? .center : .leading, spacing: 6) {
            Group {
                if let width {
                    Artwork(url: thumbnailUrl, size: Art.card, corner: corner, circle: isCircle)
                        .frame(width: width, height: width)
                } else {
                    Artwork(url: thumbnailUrl, size: Art.card, corner: corner, circle: isCircle)
                        .aspectRatio(1, contentMode: .fit)
                }
            }

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(isCircle ? .center : .leading)
                .frame(maxWidth: width ?? .infinity, alignment: isCircle ? .center : .leading)

            if !subtitle.isEmpty || explicit {
                SubtitleLine(text: subtitle, explicit: explicit, font: .caption)
                    .frame(maxWidth: width ?? .infinity, alignment: isCircle ? .center : .leading)
            }
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([title, explicit ? "Explicit" : nil, subtitle.isEmpty ? nil : subtitle].compactMap { $0 }.joined(separator: ", "))
    }
}

struct NowPlayingBars: View {
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.renderingPolicy) private var renderingPolicy
    @State private var phase = false

    private var animates: Bool { playing && !reduceMotion && renderingPolicy.animatesDecorations }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(.white)
                    .frame(width: 3, height: playing ? (phase && animates ? [14, 8, 11][i] : [6, 14, 8][i]) : 4)
            }
        }
        .frame(height: 16)
        .animation(animates ? .easeInOut(duration: 0.45).repeatForever(autoreverses: true) : .default, value: phase)
        .onAppear {
            if animates { phase = true }
        }
        .onChange(of: animates) { _, active in
            phase = active
        }
        .accessibilityHidden(true)
    }
}

struct SectionTitle: View {
    let title: String
    var strapline: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if !strapline.isEmpty {
                Text(LocalizedStringKey(strapline))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
            Text(LocalizedStringKey(title))
                .font(.title3.weight(.bold))
                .foregroundStyle(AppTheme.primaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}

struct ShelfSection<Content: View>: View {
    let title: String
    var strapline: String = ""
    var seeAll: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    @Environment(\.skCompiled) private var skTokens

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm * CGFloat(skTokens.spacing.densityScale)) {
            HStack(alignment: .center, spacing: AppSpacing.sm) {
                SectionTitle(title: title, strapline: strapline)
                if let seeAll {
                    Button("See All") { seeAll() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityLabel("See all \(title)")
                }
            }
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: AppSpacing.md) {
                    content()
                }
                .padding(.horizontal)
            }
        }
    }
}

struct ShelfItemSection: View {
    let title: String
    var strapline: String = ""
    let items: [ShelfItem]
    var seeAll: (() -> Void)? = nil
    /// Called when a card really scrolls into view. The row is a `LazyHStack`,
    /// so this fires per visible card, not for the whole list.
    var onAppear: ((ShelfItem) -> Void)? = nil
    var onSelect: (ShelfItem) -> Void

    var body: some View {
        ShelfSection(title: title, strapline: strapline, seeAll: seeAll) {
            ForEach(items) { item in
                Button {
                    Haptics.selection()
                    onSelect(item)
                } label: {
                    ShelfCard(item: item)
                }
                .buttonStyle(.plain)
                .songContextMenu(item.song)
                .onAppear { onAppear?(item) }
            }
        }
    }
}

struct ShelfFullListView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let items: [ShelfItem]
    var onSelect: (ShelfItem) -> Void

    var body: some View {
        NavigationStack {
            List(items) { item in
                Button {
                    onSelect(item)
                    dismiss()
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        Artwork(url: item.thumbnailUrl)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(2)
                            SubtitleLine(text: item.subtitle, explicit: item.explicit)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward")
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                .buttonStyle(.plain)
                .songContextMenu(item.song)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var excludedActivityTypes: [UIActivity.ActivityType]? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.excludedActivityTypes = excludedActivityTypes
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct OpenRouteKey: EnvironmentKey {
    static var defaultValue: ((Route) -> Void)? { nil }
}

private struct OpenLibraryDestinationKey: EnvironmentKey {
    static var defaultValue: ((LibraryDestination) -> Void)? { nil }
}

private struct OpenSettingsKey: EnvironmentKey {
    static var defaultValue: (() -> Void)? { nil }
}

private struct OpenSocialKey: EnvironmentKey {
    static var defaultValue: ((SocialDestination) -> Void)? { nil }
}

private struct OpenMusicBrainzKey: EnvironmentKey {
    static var defaultValue: ((MusicBrainzDestination) -> Void)? { nil }
}

extension EnvironmentValues {
    var openRoute: ((Route) -> Void)? {
        get { self[OpenRouteKey.self] }
        set { self[OpenRouteKey.self] = newValue }
    }

    var openLibraryDestination: ((LibraryDestination) -> Void)? {
        get { self[OpenLibraryDestinationKey.self] }
        set { self[OpenLibraryDestinationKey.self] = newValue }
    }

    var openSettings: (() -> Void)? {
        get { self[OpenSettingsKey.self] }
        set { self[OpenSettingsKey.self] = newValue }
    }

    var openSocial: ((SocialDestination) -> Void)? {
        get { self[OpenSocialKey.self] }
        set { self[OpenSocialKey.self] = newValue }
    }

    var openMusicBrainz: ((MusicBrainzDestination) -> Void)? {
        get { self[OpenMusicBrainzKey.self] }
        set { self[OpenMusicBrainzKey.self] = newValue }
    }
}

enum LibraryDestination: Hashable {
    case collections
    case imported
    case likedSongs
    case playlist(id: String)
    case automaticCollection(AutomaticCollection)
    case localCollection(title: String, subtitle: String, songs: [Song])
}

// MARK: - Add to Library / Playlist toast

/// One compact "{song} Added To {destination}" toast. Tapping it opens the
/// Library tab at the destination instead of presenting a sheet.
struct SongAddToast: Identifiable, Equatable {
    enum Destination: Equatable {
        case library(collection: String)
        case playlist(id: String, songID: String)
    }

    let id = UUID()
    let songTitle: String
    let artworkURL: String?
    let destinationName: String
    let destination: Destination

    var message: String { "\(songTitle) Added To \(destinationName)" }
}

@MainActor
final class SongAddToastCenter: ObservableObject {
    static let shared = SongAddToastCenter()

    @Published private(set) var toast: SongAddToast?
    @Published private(set) var highlightedSongID: String?
    @Published private(set) var highlightPlaylistID: String?

    private var dismissTask: Task<Void, Never>?
    private var highlightTask: Task<Void, Never>?

    private init() {}

    func addedToLibrary(_ song: Song, collectionName: String = "Library") {
        show(SongAddToast(
            songTitle: song.title,
            artworkURL: song.thumbnailUrl,
            destinationName: collectionName,
            destination: .library(collection: collectionName)
        ))
    }

    func addedToPlaylist(_ song: Song, playlistID: String, playlistName: String) {
        show(SongAddToast(
            songTitle: song.title,
            artworkURL: song.thumbnailUrl,
            destinationName: playlistName,
            destination: .playlist(id: playlistID, songID: song.videoId)
        ))
    }

    func addedSongsToPlaylist(_ songs: [Song], playlistID: String, playlistName: String) {
        guard let first = songs.first else { return }
        addedToPlaylist(first, playlistID: playlistID, playlistName: playlistName)
    }

    func show(_ newToast: SongAddToast) {
        dismissTask?.cancel()
        withAnimation(.spring(duration: 0.32, bounce: 0.12)) {
            toast = newToast
        }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.dismissToast()
        }
    }

    func dismissToast() {
        dismissTask?.cancel()
        dismissTask = nil
        withAnimation(.easeOut(duration: 0.2)) {
            toast = nil
        }
    }

    func focus(playlistID: String, songID: String) {
        highlightTask?.cancel()
        highlightPlaylistID = playlistID
        highlightedSongID = songID
        highlightTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            guard self?.highlightedSongID == songID else { return }
            self?.clearHighlight()
        }
    }

    func clearHighlight() {
        highlightTask?.cancel()
        highlightTask = nil
        highlightedSongID = nil
        highlightPlaylistID = nil
    }
}

/// Asks the Library tab's `RoutedStack` to push a destination. Used by the
/// toast so a tap lands in the real Library navigation instead of a sheet.
struct LibraryNavigationRequest: Equatable {
    let id = UUID()
    let destination: LibraryDestination
}

@MainActor
final class LibraryNavigationCenter: ObservableObject {
    static let shared = LibraryNavigationCenter()

    @Published private(set) var request: LibraryNavigationRequest?

    private init() {}

    func open(_ destination: LibraryDestination) {
        request = LibraryNavigationRequest(destination: destination)
    }

    func consume(_ request: LibraryNavigationRequest) {
        if self.request?.id == request.id { self.request = nil }
    }
}

struct SongAddToastBanner: View {
    let toast: SongAddToast
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 9) {
                Artwork(url: toast.artworkURL, size: Art.row, corner: 9)
                    .frame(width: 32, height: 32)

                (Text(toast.songTitle).fontWeight(.semibold)
                    + Text(" Added To \(toast.destinationName)").fontWeight(.regular))
                    .font(.footnote)
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(toast.message)
        .accessibilityHint("Opens it in your Library")
    }
}

/// Keeps the UIKit edge-swipe back gesture alive inside `NavigationStack`: any pushed
/// page that hides the navigation bar (`.navigationBarBackButtonHidden(true)` with a
/// custom back control) would otherwise disable `interactivePopGestureRecognizer`
/// for the whole stack.
private struct InteractivePopGestureEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        PopGestureController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    final class PopGestureController: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // UIKit's internal delegate returns false once a page hides its back
            // button; keeping our own delegate installed for the stack's lifetime
            // (the recognizer holds it weakly) restores the edge swipe everywhere.
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

/// UIKit top-overscroll clamp: finds the enclosing UIScrollView and prevents
/// its contentOffset from ever rising above the resting top — pull-down
/// rubber-banding is disabled while bottom bounce stays untouched. SwiftUI
/// exposes no per-edge bounce control, so a KVO observer clamps the offset.
struct TopOverscrollClamp: UIViewRepresentable {
    func makeUIView(context: Context) -> ClampView { ClampView() }
    func updateUIView(_ uiView: ClampView, context: Context) {}

    final class ClampView: UIView {
        private var observation: NSKeyValueObservation?
        private weak var scrollView: UIScrollView?
        private var applying = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        private func attach() {
            observation?.invalidate()
            observation = nil
            scrollView = nil
            var node = superview
            while let view = node, !(view is UIScrollView) {
                node = view.superview
            }
            guard let scrollView = node as? UIScrollView else { return }
            self.scrollView = scrollView
            observation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] view, _ in
                // KVO posts on the scrolling thread (always main here), but
                // the closure is Sendable — bridge to the actor formally.
                MainActor.assumeIsolated {
                    guard let self, !self.applying else { return }
                    let floor = -view.adjustedContentInset.top
                    guard view.contentOffset.y < floor else { return }
                    self.applying = true
                    view.contentOffset.y = floor
                    self.applying = false
                }
            }
        }

        deinit {
            observation?.invalidate()
        }
    }
}

extension View {
    /// Disables pull-down overscroll on the nearest enclosing scroll view;
    /// bottom bounce is unaffected.
    func topOverscrollClamped() -> some View {
        background(TopOverscrollClamp().frame(width: 0, height: 0))
    }
}

struct RoutedStack<Content: View>: View {
    @State private var path = NavigationPath()
    @ObservedObject private var libraryNavigation = LibraryNavigationCenter.shared
    var tab: AppTab? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack(path: $path) {
            content()
                .background {
                    InteractivePopGestureEnabler()
                        .frame(width: 0, height: 0)
                }
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case let .collection(id, title): SongAlbumView(browseId: id, initialTitle: title)
                    case let .artist(id): ArtistView(browseId: id).siriOnscreenEntity(.artistPage(browseId: id))
                    case let .playlist(id): LocalPlaylistView(id: id).siriOnscreenEntity(.playlist(id: id))
                    case .radio: RadioBrowseView().whatsNew(.radio)
                    case let .radioStation(station):
                        RadioNowPlayingView(station: station).siriOnscreenEntity(.radioStation(id: station.id))
                    case let .concerts(artistName, artistId): ConcertsView(artistName: artistName, artistId: artistId)
                    case let .artistSongs(name, browseId, artistBrowseId): ArtistSongsView(name: name, browseId: browseId, artistBrowseId: artistBrowseId)
                    case let .shelf(browseId, title): CollectionShelfView(browseId: browseId, initialTitle: title)
                    }
                }
                .navigationDestination(for: SettingsDestination.self) { destination in
                    SettingsDestinationView(destination: destination)
                }
                .styleKitNavigationRegistration()
                .navigationDestination(for: IntelligenceDestination.self) { IntelligenceDestinationView(destination: $0) }
                .navigationDestination(for: AudioDestination.self) { AudioDestinationView(destination: $0) }
                .navigationDestination(for: StatisticsDestination.self) { StatisticsDestinationView(destination: $0) }
                .navigationDestination(for: OfflineDestination.self) { OfflineDestinationView(destination: $0) }
                .navigationDestination(for: SocialDestination.self) { SocialDestinationView(destination: $0) }
                .navigationDestination(for: SearchBrowseDestination.self) { SearchBrowseDestinationView(destination: $0) }
                .musicBrainzNavigationRegistration()
                .navigationDestination(for: SiriToolsDestination.self) { SiriToolsDestinationView(destination: $0) }
                .navigationDestination(for: CleanMusicSettingsDestination.self) { CleanMusicSettingsDestinationView(destination: $0) }
                .navigationDestination(for: LibraryDestination.self) { destination in
                    switch destination {
                    case .collections: LibraryView.CollectionsListView()
                    case .imported: LibraryView.ImportedListView()
                    case .likedSongs: LocalPlaylistView(id: LocalPlaylist.likedSongsID).siriOnscreenEntity(.playlist(id: LocalPlaylist.likedSongsID))
                    case let .playlist(id): LocalPlaylistView(id: id).siriOnscreenEntity(.playlist(id: id))
                    case let .automaticCollection(collection): AutomaticCollectionDetailView(collection: collection)
                    case let .localCollection(title, subtitle, songs):
                        LocalCollectionDetailView(title: title, subtitle: subtitle, songs: songs)
                            .siriOnscreenEntity(.libraryCollection(title: title))
                    }
                }
        }
        .openTuneScrollEdgeEffects()
        .environment(\.openRoute) { path.append($0) }
        .environment(\.openSettings) { path.append(SettingsDestination.hub) }
        .environment(\.openLibraryDestination) { path.append($0) }
        .environment(\.openSocial) { path.append($0) }
        .environment(\.openMusicBrainz) { path.append($0) }
        .onChange(of: SiriNavigator.shared.pending?.id, initial: true) { _, _ in
            guard let tab else { return }
            SiriNavigator.shared.consume(for: tab, into: &path)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneResetTabNavigation)) { note in
            guard let tab, note.userInfo?["tab"] as? String == tab.rawValue else { return }
            path = NavigationPath()
        }
        .onChange(of: libraryNavigation.request) { _, request in
            guard tab == .library, let request else { return }
            openLibraryRequest(request)
        }
        .onAppear {
            guard tab == .library, let request = libraryNavigation.request else { return }
            openLibraryRequest(request)
        }
    }

    private func openLibraryRequest(_ request: LibraryNavigationRequest) {
        var next = NavigationPath()
        next.append(request.destination)
        path = next
        libraryNavigation.consume(request)
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

extension View {
    func symbolEffectBounce(_ value: Bool) -> some View {
        self.symbolEffect(.bounce, value: value)
    }
}
