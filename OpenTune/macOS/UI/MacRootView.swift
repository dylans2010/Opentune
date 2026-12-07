import OpenSocialKit
import OpenTuneCore
import SwiftUI

enum MacSidebarDestination: Hashable, Identifiable {
    case home
    case search
    case library(MacLibrarySection)
    case playlist(String)
    case social(MacSocialSection)
    case deviceSync

    var id: String {
        switch self {
        case .home: return "home"
        case .search: return "search"
        case let .library(section): return "library.\(section.rawValue)"
        case let .playlist(id): return "playlist.\(id)"
        case let .social(section): return "social.\(section.rawValue)"
        case .deviceSync: return "deviceSync"
        }
    }
}

enum MacLibrarySection: String, CaseIterable, Hashable, Identifiable {
    case songs = "Songs"
    case liked = "Liked"
    case playlists = "Playlists"
    case downloads = "Downloads"
    case recentlyPlayed = "Recently Played"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .songs: return "music.note"
        case .liked: return "heart"
        case .playlists: return "music.note.list"
        case .downloads: return "arrow.down.circle"
        case .recentlyPlayed: return "clock"
        }
    }
}

struct MacRootView: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var settings: MacSettingsStore
    @EnvironmentObject private var syncManager: MacLocalSyncManager
    @EnvironmentObject private var socialCenter: MacSocialCenter

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selection: MacSidebarDestination? = .home
    @State private var searchQuery: String = ""
    @FocusState private var isToolbarSearchFocused: Bool

    @State private var showPlayerView = false
    @State private var showQueuePopover = false
    @State private var showLyricsPopover = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 290)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MacTheme.background)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if player.currentSong != nil {
                        MacBottomPlayerBar(
                            onOpenPlayer: { showPlayerView = true },
                            onToggleQueue: { showQueuePopover.toggle() },
                            onToggleLyrics: { showLyricsPopover.toggle() },
                            showQueuePopover: $showQueuePopover,
                            showLyricsPopover: $showLyricsPopover
                        )
                        .padding(.horizontal, MacSpacing.md)
                        .padding(.bottom, MacSpacing.sm)
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .tint(MacTheme.accent)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                toolbarSearchField
                if socialCenter.hasActiveSharedSession {
                    activeSocialSessionBadgeButton
                }
                deviceSyncBadgeButton
            }
        }
        .sheet(isPresented: $showPlayerView) {
            MacPlayerView()
                .frame(minWidth: 760, minHeight: 540)
        }
        .onChange(of: socialCenter.requestedSection) { _, newSection in
            guard let newSection else { return }
            selection = .social(newSection)
            socialCenter.requestedSection = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneMacFocusSearch)) { _ in
            selection = .search
            isToolbarSearchFocused = true
        }
        .background {
            Button("") {
                selection = .search
                isToolbarSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .hidden()
        }
        .onAppear {
            MacSmartShuffleController.shared.attach(player: player, library: library)
            MacAccentStore.shared.reloadFromDefaults()
            MacPairingSheetPresenter.shared.start(syncManager: syncManager)
        }
        .macShuffleModeSheet()
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                Section("Discover") {
                    Label("Home", systemImage: "house")
                        .tag(MacSidebarDestination.home)
                    Label("Search", systemImage: "magnifyingglass")
                        .tag(MacSidebarDestination.search)
                }

                Section("Library") {
                    ForEach(MacLibrarySection.allCases) { section in
                        Label(section.rawValue, systemImage: section.systemImage)
                            .tag(MacSidebarDestination.library(section))
                    }
                }

                if !library.playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(library.playlists) { playlist in
                            Label {
                                Text(playlist.name)
                                    .lineLimit(1)
                            } icon: {
                                Image(systemName: "music.note.list")
                            }
                            .tag(MacSidebarDestination.playlist(playlist.id))
                        }
                    }
                }

                Section("Social") {
                    ForEach(MacSocialSection.allCases) { section in
                        Label {
                            HStack {
                                Text(section.rawValue)
                                    .lineLimit(1)
                                Spacer()
                                if let badge = socialBadgeText(for: section) {
                                    Text(badge)
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(section == .sharedPlaylists && socialCenter.hasActiveSharedSession ? Color.white : MacTheme.subtle)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            section == .sharedPlaylists && socialCenter.hasActiveSharedSession ? MacTheme.accent : MacTheme.elevatedSurface,
                                            in: Capsule()
                                        )
                                }
                            }
                        } icon: {
                            Image(systemName: section.systemImage)
                        }
                        .tag(MacSidebarDestination.social(section))
                    }
                }

                Section("Devices") {
                    Label {
                        HStack {
                            Text("Device Sync")
                            Spacer()
                            if !syncManager.pairedDevices.isEmpty {
                                Text("\(syncManager.pairedDevices.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(MacTheme.subtle)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(MacTheme.elevatedSurface, in: Capsule())
                            }
                        }
                    } icon: {
                        Image(systemName: "laptopcomputer.and.iphone")
                    }
                    .tag(MacSidebarDestination.deviceSync)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            if !activeRemotePresences.isEmpty {
                Divider()
                    .opacity(0.4)
                sidebarPresenceFooter
                    .padding(MacSpacing.sm)
            }
        }
    }

    private var activeRemotePresences: [RemotePlaybackPresence] {
        syncManager.remotePresences.values.filter { presence in
            presence.title != nil || presence.videoId != nil
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    private var sidebarPresenceFooter: some View {
        VStack(alignment: .leading, spacing: MacSpacing.xs) {
            ForEach(activeRemotePresences) { presence in
                Button {
                    selection = .deviceSync
                } label: {
                    HStack(spacing: MacSpacing.xs) {
                        MacArtworkImage(url: presence.thumbnailURL, size: 34, cornerRadius: MacRadius.xs)

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Image(systemName: presence.platform == .iOS ? "iphone" : "laptopcomputer")
                                    .font(.caption2)
                                    .foregroundStyle(MacTheme.accent)
                                Text("Playing on \(presence.deviceName)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(MacTheme.textAccent)
                                    .lineLimit(1)
                            }

                            if let title = presence.title {
                                Text(title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(MacTheme.primaryText)
                                    .lineLimit(1)
                            }

                            if let artist = presence.artist {
                                Text(artist)
                                    .font(.caption2)
                                    .foregroundStyle(MacTheme.subtle)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)

                        if presence.isPlaying {
                            MacLiveEqualizerView(isAnimating: true, color: MacTheme.accent, barWidth: 2, maxHeight: 11)
                        } else {
                            Image(systemName: "pause.fill")
                                .font(.caption2)
                                .foregroundStyle(MacTheme.subtle)
                        }
                    }
                    .padding(MacSpacing.xs)
                    .macGlassCard(cornerRadius: MacRadius.sm, interactive: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Detail Content

    @ViewBuilder
    private var detailContent: some View {
        switch selection ?? .home {
        case .home:
            MacHomeView(
                onSelectPlaylist: { playlist in
                    selection = .playlist(playlist.id)
                },
                onOpenSearch: {
                    selection = .search
                    isToolbarSearchFocused = true
                }
            )
        case .search:
            MacSearchView(query: $searchQuery)
        case let .library(section):
            MacLibraryView(
                selectedSection: section,
                onSelectPlaylist: { playlist in
                    selection = .playlist(playlist.id)
                }
            )
        case let .playlist(id):
            if let playlist = library.playlists.first(where: { $0.id == id }) {
                MacPlaylistDetailView(playlist: playlist)
            } else {
                MacLibraryView(
                    selectedSection: .playlists,
                    onSelectPlaylist: { playlist in
                        selection = .playlist(playlist.id)
                    }
                )
            }
        case let .social(section):
            MacSocialRootContainer(section: section) { nextSection in
                selection = .social(nextSection)
            }
        case .deviceSync:
            MacDeviceSyncView()
        }
    }

    // MARK: - Toolbar

    private var toolbarSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(MacTheme.subtle)

            TextField("Search songs, artists, albums", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .frame(width: 210)
                .focused($isToolbarSearchFocused)
                .onSubmit {
                    selection = .search
                }
                .onChange(of: searchQuery) { _, newValue in
                    if !newValue.isEmpty && selection != .search {
                        selection = .search
                    }
                }

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, MacSpacing.xs)
        .padding(.vertical, 5)
        .macGlassCapsule(interactive: true)
    }

    private var activeSocialSessionBadgeButton: some View {
        Button {
            selection = .social(.sharedPlaylists)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(MacTheme.success)
                    .frame(width: 7, height: 7)
                Image(systemName: socialCenter.ecosystem.sharePlayService.isSharePlayActive ? "shareplay" : "waveform.badge.plus")
                    .font(.subheadline)
                if let title = socialCenter.activeSessionTitle {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 120)
                }
            }
            .padding(.horizontal, MacSpacing.xs)
            .padding(.vertical, 4)
            .macGlassCapsule(tint: MacTheme.accent.opacity(0.18), interactive: true)
        }
        .buttonStyle(.plain)
        .help("Active Shared Playlist / SharePlay Session")
    }

    private func socialBadgeText(for section: MacSocialSection) -> String? {
        switch section {
        case .sharedPlaylists:
            return socialCenter.hasActiveSharedSession ? "Live" : nil
        case .invitations:
            let count = socialCenter.unreadSocialCount
            return count > 0 ? "\(count)" : nil
        case .musicDrop:
            let peers = socialCenter.ecosystem.musicDropService.nearbyPeers.count
            return peers > 0 ? "\(peers)" : nil
        default:
            return nil
        }
    }

    private var deviceSyncBadgeButton: some View {
        Button {
            selection = .deviceSync
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(syncStatusColor)
                    .frame(width: 7, height: 7)
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.subheadline)
                if !activeRemotePresences.isEmpty {
                    Text("\(activeRemotePresences.count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                }
            }
            .padding(.horizontal, MacSpacing.xs)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .help(syncStatusTooltip)
    }

    private var syncStatusColor: Color {
        if !activeRemotePresences.isEmpty {
            return MacTheme.success
        }
        if !syncManager.pairedDevices.isEmpty {
            return MacTheme.accent
        }
        return MacTheme.subtle
    }

    private var syncStatusTooltip: String {
        if let first = activeRemotePresences.first {
            return "Playing on \(first.deviceName)"
        }
        if !syncManager.pairedDevices.isEmpty {
            return "\(syncManager.pairedDevices.count) paired device(s)"
        }
        return "Device Sync"
    }
}

// MARK: - Bottom Player Bar

private struct MacBottomPlayerBar: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    let onOpenPlayer: () -> Void
    let onToggleQueue: () -> Void
    let onToggleLyrics: () -> Void
    @Binding var showQueuePopover: Bool
    @Binding var showLyricsPopover: Bool

    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    private var currentSong: Song? { player.currentSong }

    private var displayedTime: Double {
        isScrubbing ? scrubValue : player.position
    }

    private var duration: Double {
        max(player.duration, 0)
    }

    var body: some View {
        GlassEffectContainer(spacing: MacSpacing.sm) {
            HStack(spacing: MacSpacing.md) {
                // Left: Track Info
                trackInfoButton
                    .frame(minWidth: 200, maxWidth: 280, alignment: .leading)

                // Center: Transport + Scrubber
                VStack(spacing: 4) {
                    transportControls
                    scrubberRow
                }
                .frame(maxWidth: 460)

                // Right: Volume, Lyrics, Queue, Expand
                trailingControls
                    .frame(minWidth: 200, maxWidth: 260, alignment: .trailing)
            }
            .padding(.horizontal, MacSpacing.md)
            .padding(.vertical, MacSpacing.xs)
            .macGlassCard(cornerRadius: MacRadius.lg)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 16, y: 6)
    }

    private var trackInfoButton: some View {
        Button(action: onOpenPlayer) {
            HStack(spacing: MacSpacing.sm) {
                MacArtworkImage(url: currentSong?.thumbnailUrl, size: 46, cornerRadius: MacRadius.sm)

                VStack(alignment: .leading, spacing: 2) {
                    Text(currentSong?.title ?? "Not Playing")
                        .font(MacType.songTitle)
                        .foregroundStyle(MacTheme.primaryText)
                        .lineLimit(1)

                    Text(currentSong?.artist ?? "")
                        .font(MacType.artist)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }

                if let song = currentSong {
                    Button {
                        library.toggleLike(song)
                    } label: {
                        Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                            .font(.subheadline)
                            .foregroundStyle(library.isLiked(song) ? MacTheme.accent : MacTheme.subtle)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Now Playing")
    }

    private var transportControls: some View {
        HStack(spacing: MacSpacing.md) {
            Button {
                MacShuffleModePresenter.shared.activate(for: player)
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(player.isShuffled ? MacTheme.accent : MacTheme.subtle)
            }
            .buttonStyle(.plain)
            .help("Shuffle")

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MacTheme.primaryText)
            }
            .buttonStyle(.plain)
            .help("Previous")

            Button {
                player.togglePlayPause()
            } label: {
                if player.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 30, height: 30)
                } else {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(MacTheme.primaryText)
                }
            }
            .buttonStyle(.plain)
            .disabled(player.isLoading)
            .help(player.isPlaying ? "Pause" : "Play")

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MacTheme.primaryText)
            }
            .buttonStyle(.plain)
            .help("Next")

            Button {
                player.cycleRepeatMode()
            } label: {
                Image(systemName: repeatIcon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(player.repeatMode == .off ? MacTheme.subtle : MacTheme.accent)
            }
            .buttonStyle(.plain)
            .help("Repeat")
        }
    }

    private var repeatIcon: String {
        switch player.repeatMode {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    private var scrubberRow: some View {
        HStack(spacing: MacSpacing.xs) {
            Text(formatTime(displayedTime))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(MacTheme.subtle)
                .frame(width: 36, alignment: .trailing)

            Slider(
                value: Binding(
                    get: { displayedTime },
                    set: { newValue in
                        scrubValue = newValue
                    }
                ),
                in: 0...max(duration, 1),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        player.seek(to: scrubValue)
                    }
                }
            )
            .controlSize(.mini)
            .tint(MacTheme.accent)

            Text(formatTime(duration))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(MacTheme.subtle)
                .frame(width: 36, alignment: .leading)
        }
    }

    private var trailingControls: some View {
        HStack(spacing: MacSpacing.sm) {
            HStack(spacing: 4) {
                Image(systemName: volumeIcon)
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
                    .frame(width: 16)

                Slider(
                    value: Binding(
                        get: { Double(player.volume) },
                        set: { player.setVolume(Float($0)) }
                    ),
                    in: 0...1
                )
                .controlSize(.mini)
                .frame(width: 72)
                .tint(MacTheme.accent)
            }

            Button(action: onToggleLyrics) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(showLyricsPopover ? MacTheme.accent : MacTheme.subtle)
            }
            .buttonStyle(.plain)
            .help("Lyrics")
            .popover(isPresented: $showLyricsPopover, arrowEdge: .top) {
                MacMiniLyricsPopover()
                    .frame(width: 340, height: 400)
            }

            Button(action: onToggleQueue) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(showQueuePopover ? MacTheme.accent : MacTheme.subtle)
            }
            .buttonStyle(.plain)
            .help("Queue")
            .popover(isPresented: $showQueuePopover, arrowEdge: .top) {
                MacMiniQueuePopover()
                    .frame(width: 340, height: 420)
            }

            Button(action: onOpenPlayer) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MacTheme.subtle)
            }
            .buttonStyle(.plain)
            .help("Expand Player")
        }
    }

    private var volumeIcon: String {
        if player.volume <= 0.01 { return "speaker.slash.fill" }
        if player.volume < 0.4 { return "speaker.wave.1.fill" }
        if player.volume < 0.75 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

// MARK: - Lightweight Queue & Lyrics Popovers

private struct MacMiniQueuePopover: View {
    @EnvironmentObject private var player: MacPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Up Next")
                    .font(MacType.cardTitle)
                Spacer()
                Text("\(player.queue.count) tracks")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
            }
            .padding(MacSpacing.md)

            Divider()

            if player.queue.isEmpty {
                ContentUnavailableView("Queue is Empty", systemImage: "music.note.list")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(player.queue.enumerated()), id: \.offset) { idx, song in
                            MacSongRow(
                                song: song,
                                index: idx,
                                isPlaying: idx == player.queueIndex,
                                onPlay: {
                                    player.jumpToQueueIndex(idx)
                                }
                            )
                        }
                    }
                    .padding(MacSpacing.xs)
                }
            }
        }
    }
}

private struct MacMiniLyricsPopover: View {
    @EnvironmentObject private var player: MacPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            if let song = player.currentSong {
                HStack(spacing: MacSpacing.sm) {
                    MacArtworkImage(url: song.thumbnailUrl, size: 38, cornerRadius: MacRadius.xs)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(song.title)
                            .font(MacType.songTitle)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(MacType.artist)
                            .foregroundStyle(MacTheme.subtle)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, MacSpacing.md)
                .padding(.top, MacSpacing.md)

                Divider()

                if player.lyricsLines.isEmpty {
                    ContentUnavailableView("No Lyrics Available", systemImage: "quote.bubble")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: MacSpacing.sm) {
                            ForEach(Array(player.lyricsLines.enumerated()), id: \.offset) { _, line in
                                Text(line.text)
                                    .font(.body)
                                    .foregroundStyle(MacTheme.primaryText)
                            }
                        }
                        .padding(MacSpacing.md)
                    }
                }
            } else {
                ContentUnavailableView("Nothing Playing", systemImage: "music.note")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
