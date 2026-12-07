import ImagePlayground
import OpenSocialKit
import OpenTuneCore
import Photos
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var openShare: OpenShareCenter
    @ObservedObject private var downloadObserver = DownloadProgressObserver.shared
    @ObservedObject private var offlineMixes = OfflineMixStore.shared
    @Environment(\.openRoute) private var openRoute
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openLibraryDestination) private var openLibraryDestination

    var initialSection: Tab? = nil

    @AppStorage("library.tab") private var tabRaw = Tab.playlists.rawValue
    @AppStorage("library.layoutGrid") private var isGrid = false
    @AppStorage("library.sortField") private var sortFieldRaw = SortField.title.rawValue
    @AppStorage("library.sortAscending") private var sortAscending = true

    @State private var searchText = ""
    @State private var allTopID: String?
    @State private var allScrolling = false
    @State private var isSelecting = false
    @State private var selectedIds: Set<String> = []
    @State private var pendingPlaylistDeletion: LocalPlaylist?
    @State private var appliedInitialSection = false

    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var activeSheet: LibrarySheet?

    @State private var showAudioImporter = false
    @State private var showBackupExporter = false
    @State private var showBackupImporter = false
    @State private var backupDocument = LibraryBackupDocument(data: Data())
    @State private var statusBanner: String?
    @State private var errorMessage: String?
    @State private var renamingFolder: PlaylistFolder?
    @State private var folderName = ""
    @State private var songListMemo = SongListMemo()
    @State private var groupMemo = LibraryGroupMemo()

    private final class SongListMemo {
        var key = ""
        var songs: [Song] = []
    }

    private final class LibraryGroupMemo {
        var albumsKey = ""
        var albumGroups: [String: [Song]] = [:]
        var albumKeys: [String] = []
        var savedAlbums: [SavedCollection] = []

        var artistsKey = ""
        var artistGroups: [String: [Song]] = [:]
        var artistKeys: [String] = []
    }

    private func memoizedSongs(_ kind: String, _ build: () -> [Song]) -> [Song] {
        let key = "\(kind)|\(library.revision)|\(sortFieldRaw)|\(sortAscending)|\(searchText)"
        if songListMemo.key == key { return songListMemo.songs }
        let songs = build()
        songListMemo.key = key
        songListMemo.songs = songs
        return songs
    }

    private struct ExportingPlaylist: Identifiable {
        let id: String
    }

    private struct EditingTrack: Identifiable {
        let id: String
    }

    enum Tab: String, CaseIterable, Identifiable {
        case all = "All"
        case playlists = "Playlists"
        case liked = "Liked Songs"
        case songs = "Songs"
        case albums = "Albums"
        case artists = "Artists"
        case favorites = "Favorites"
        case downloads = "Downloads"
        case recents = "Recents"
        case statistics = "Statistics"
        case recentlyPlayed = "Recently Played"

        var id: String { rawValue }

        static var displayedTabs: [Tab] {
            [.all, .playlists, .liked, .songs, .albums, .artists, .downloads, .recents, .statistics]
        }

        /// Display name. The raw value stays "Statistics" so a tab persisted
        /// by an older build still resolves to the same screen.
        var title: String {
            switch self {
            case .statistics: return "Rewind"
            default: return rawValue
            }
        }

        /// SF Symbol shown in the chip for the sections that are visually set
        /// apart from the rest of the library.
        var chipSymbol: String? {
            switch self {
            case .all: return "square.stack.3d.up.fill"
            case .liked: return "heart.fill"
            case .downloads: return "arrow.down.circle.fill"
            case .statistics: return "chart.bar.fill"
            default: return nil
            }
        }

        var chipTint: Color? {
            switch self {
            case .all: return AppTheme.accent
            case .liked: return Color(red: 0.93, green: 0.29, blue: 0.48)
            case .downloads: return Color(red: 0.16, green: 0.50, blue: 0.94)
            case .statistics: return Color(red: 0.55, green: 0.35, blue: 0.92)
            default: return nil
            }
        }

        var supportsSongSelection: Bool {
            switch self {
            case .liked, .songs, .favorites, .downloads, .recents, .recentlyPlayed:
                return true
            default:
                return false
            }
        }
    }

    private enum LibrarySheet: Identifiable {
        case createPlaylist
        case generatePlaylist
        case djConfig
        case bulkPlaylistPicker
        case duplicates
        case storage
        case editingTrack(EditingTrack)
        case exportingPlaylist(ExportingPlaylist)
        case recentCollection(RecentAlbumCollection)

        var id: String {
            switch self {
            case .createPlaylist: return "createPlaylist"
            case .generatePlaylist: return "generatePlaylist"
            case .djConfig: return "djConfig"
            case .bulkPlaylistPicker: return "bulkPlaylistPicker"
            case .duplicates: return "duplicates"
            case .storage: return "storage"
            case .editingTrack(let track): return "editingTrack-\(track.id)"
            case .exportingPlaylist(let item): return "exportingPlaylist-\(item.id)"
            case .recentCollection(let collection): return "recentCollection-\(collection.id)"
            }
        }
    }

    enum SortField: String, CaseIterable, Identifiable {
        case title = "Title"
        case artist = "Artist"
        case album = "Album"
        case dateAdded = "Date Added"
        case playCount = "Play Count"
        var id: String { rawValue }
    }

    private var currentTab: Tab {
        let storedTab = Tab(rawValue: tabRaw) ?? .playlists
        switch storedTab {
        case .favorites: return .liked
        case .recentlyPlayed: return .recents
        default: return storedTab
        }
    }
    private var sortField: SortField { SortField(rawValue: sortFieldRaw) ?? .title }

    private var sortAppliesToCurrentTab: Bool {
        switch currentTab {
        case .liked, .songs, .favorites, .downloads: return true
        default: return false
        }
    }

    private var supportedAudioTypes: [UTType] {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .zip]
        if let flac = UTType(filenameExtension: "flac") { types.append(flac) }
        if let aac = UTType(filenameExtension: "aac") { types.append(aac) }
        return types
    }

    var body: some View {
        VStack(spacing: 0) {
            tabChips
                .background(AppTheme.background)
                .overlay(alignment: .bottom) {
                    Divider().opacity(0.35)
                }

            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppTheme.background)
        .navigationTitle("Library")
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your library")
        .toolbar { toolbarContent }
        .onChange(of: tabRaw) {
            isSelecting = false
            selectedIds.removeAll()
        }
        .onAppear {
            if !appliedInitialSection, let initialSection {
                appliedInitialSection = true
                if initialSection == .favorites {
                    tabRaw = Tab.liked.rawValue
                } else if initialSection == .recentlyPlayed {
                    tabRaw = Tab.recents.rawValue
                } else {
                    tabRaw = initialSection.rawValue
                }
            }
        }
        .alert("New Folder", isPresented: $showNewFolderAlert) {
            TextField("Folder Name", text: $newFolderName)
            Button("Create") {
                library.createFolder(newFolderName)
                newFolderName = ""
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        }
        .alert("Couldn't Complete That", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(
            "Delete Playlist?",
            isPresented: Binding(
                get: { pendingPlaylistDeletion != nil },
                set: { if !$0 { pendingPlaylistDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Playlist", role: .destructive) {
                if let playlist = pendingPlaylistDeletion {
                    library.deletePlaylist(playlist.id)
                }
                pendingPlaylistDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingPlaylistDeletion = nil }
        } message: {
            if let playlist = pendingPlaylistDeletion {
                Text("Delete \(playlist.name)? Its songs will remain in your library.")
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .createPlaylist:
                CreatePlaylistView()
            case .generatePlaylist:
                GeneratePlaylistView()
            case .djConfig:
                DJControlSheet()
            case .bulkPlaylistPicker:
                BulkPlaylistPicker(songs: selectedSongsForCurrentTab) {
                    isSelecting = false
                    selectedIds.removeAll()
                }
            case .duplicates:
                LibraryDuplicatesSheet()
            case .storage:
                LibraryStorageSheet()
            case .editingTrack(let track):
                TrackMetadataEditor(videoId: track.id)
            case .exportingPlaylist(let item):
                NavigationStack {
                    TransferExportView(preselected: [item.id], showsDoneButton: true)
                }
            case .recentCollection(let collection):
                RecentCollectionSheet(collection: collection)
            }
        }
        .fileImporter(
            isPresented: $showAudioImporter,
            allowedContentTypes: supportedAudioTypes,
            allowsMultipleSelection: true
        ) { result in
            handleAudioImport(result)
        }
        .fileExporter(
            isPresented: $showBackupExporter,
            document: backupDocument,
            contentType: .json,
            defaultFilename: "OpenTune-Library-Backup"
        ) { result in
            if case .success = result {
                Haptics.notification(.success)
                statusBanner = "Library backup exported."
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting, currentTab.supportsSongSelection {
                bulkActionBar
            }
        }
        .transientToast(message: $statusBanner)
        .sheet(isPresented: Binding(
            get: { library.zipImportProgress != nil },
            set: { if !$0 { library.clearZipImportProgress() } }
        )) {
            if let progress = library.zipImportProgress {
                ZipImportProgressSheet(
                    progress: progress,
                    onCancel: { library.cancelZipImport() },
                    onDone: { library.clearZipImportProgress() }
                )
            }
        }
        .alert("Rename Folder", isPresented: Binding(
            get: { renamingFolder != nil },
            set: { if !$0 { renamingFolder = nil } }
        )) {
            TextField("Folder Name", text: $folderName)
            Button("Save") {
                if let folder = renamingFolder { library.renameFolder(folder.id, to: folderName) }
                renamingFolder = nil
            }
            Button("Cancel", role: .cancel) { renamingFolder = nil }
        }
        .fileImporter(
            isPresented: $showBackupImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleBackupImport(result)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            Button {
                Haptics.selection()
                activeSheet = .djConfig
            } label: {
                Image(systemName: "sparkles")
                    .accessibilityLabel("DJ")
                    .accessibilityHint("Opens DJ controls")
            }
            .accessibilityIdentifier("library-dj")

            if currentTab.supportsSongSelection {
                Button {
                    Haptics.selection()
                    isSelecting.toggle()
                    if !isSelecting { selectedIds.removeAll() }
                } label: {
                    Text(isSelecting ? "Done" : "Select")
                        .font(.subheadline.weight(.medium))
                }
            }

            if sortAppliesToCurrentTab || currentTab == .playlists {
                Menu {
                    if sortAppliesToCurrentTab {
                        SortBySection(sortFieldRaw: $sortFieldRaw, sortAscending: $sortAscending)
                    }

                    Section("Layout") {
                        Button {
                            Haptics.selection()
                            isGrid.toggle()
                        } label: {
                            Label(isGrid ? "List View" : "Grid View", systemImage: isGrid ? "list.bullet" : "square.grid.2x2")
                        }
                        .accessibilityIdentifier("library-layout-toggle")
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .accessibilityLabel(sortAppliesToCurrentTab ? "Sort and layout" : "Playlist layout")
                }
            }

            Menu {
                Menu {
                    Button {
                        activeSheet = .createPlaylist
                    } label: {
                        Label("New Playlist", systemImage: "music.note.list")
                    }
                    Button {
                        activeSheet = .generatePlaylist
                    } label: {
                        Label("Generate Playlist", systemImage: "apple.intelligence")
                    }
                    Button {
                        showNewFolderAlert = true
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Label("Create", systemImage: "plus.circle")
                }

                Menu {
                    Button {
                        openShare.present()
                    } label: {
                        Label(OpenShareEntry.title, systemImage: OpenShareEntry.symbol)
                    }
                    Button {
                        openLibraryDestination?(.collections)
                    } label: {
                        Label("Collections", systemImage: "square.stack.3d.up.fill")
                    }
                    Button {
                        openLibraryDestination?(.imported)
                    } label: {
                        Label("Imported", systemImage: "square.and.arrow.down.fill")
                    }
                    Button {
                        showAudioImporter = true
                    } label: {
                        Label("Import Audio Files or ZIP", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Label("Browse & Import", systemImage: "square.and.arrow.down")
                }

                Menu {
                    Button {
                        backupDocument = LibraryBackupDocument(data: library.exportBackup())
                        showBackupExporter = true
                    } label: {
                        Label("Export Backup", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        showBackupImporter = true
                    } label: {
                        Label("Import Backup", systemImage: "arrow.down.doc")
                    }
                    Button {
                        activeSheet = .duplicates
                    } label: {
                        Label("Find Duplicates", systemImage: "square.on.square")
                    }
                    Button {
                        activeSheet = .storage
                    } label: {
                        Label("Storage Usage", systemImage: "internaldrive")
                    }
                } label: {
                    Label("Manage Library", systemImage: "slider.horizontal.3")
                }

                Button {
                    openSettings?()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .accessibilityLabel("Library options")
            }
        }
    }


    private var tabChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    ForEach(Tab.displayedTabs) { tab in
                        FilterChip(
                            title: tab.title,
                            systemImage: tab.chipSymbol,
                            tint: tab.chipTint,
                            isSelected: currentTab == tab || (tab == .recents && currentTab == .recentlyPlayed)
                        ) {
                            tabRaw = tab.rawValue
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(tab.id, anchor: .center)
                            }
                        }
                        .id(tab.id)
                    }
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.vertical, AppSpacing.xs)
                .onAppear {
                    // A persisted tab (e.g. Statistics) can start off-screen;
                    // bring the selected chip into view on launch.
                    proxy.scrollTo(currentTab.id, anchor: .center)
                }
            }
        }
    }

    /// One item in the "All" tab: a song or a playlist, with the date it was
    /// added to the library.
    private enum AllEntry: Identifiable {
        case song(Song, Date)
        case playlist(LocalPlaylist)

        var id: String {
            switch self {
            case .song(let song, _): return "song-\(song.videoId)"
            case .playlist(let playlist): return "playlist-\(playlist.id)"
            }
        }

        var date: Date {
            switch self {
            case .song(_, let date): return date
            case .playlist(let playlist): return playlist.createdAt
            }
        }
    }

    /// Everything in the library except Liked Songs, newest first.
    private var allEntries: [AllEntry] {
        let liked = library.likedIds
        var entries: [AllEntry] = library.allLibrarySongs
            .filter { !liked.contains($0.videoId) }
            .map { AllEntry.song($0, library.dateAdded(for: $0.videoId) ?? .distantPast) }
        entries.append(contentsOf: library.playlists.map(AllEntry.playlist))
        return entries.sorted { lhs, rhs in
            lhs.date == rhs.date ? lhs.id < rhs.id : lhs.date > rhs.date
        }
    }

    private var allView: some View {
        let entries = allEntries
        let songs = entries.compactMap { entry -> Song? in
            if case .song(let song, _) = entry { return song }
            return nil
        }
        return Group {
            if entries.isEmpty {
                ScrollView {
                    EmptyState(
                        systemImage: "square.stack.3d.up",
                        title: "Your library is empty",
                        message: "Songs and playlists you add show up here, newest first."
                    )
                    .padding(.top, AppSpacing.xxl)
                }
                .bottomScrollClearance()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(entries) { entry in
                            switch entry {
                            case .song(let song, _):
                                SongRow(song: song) {
                                    if let index = songs.firstIndex(where: { $0.videoId == song.videoId }) {
                                        player.play(songs, from: index)
                                    } else {
                                        player.play([song])
                                    }
                                }
                            case .playlist(let playlist):
                                Button {
                                    Haptics.selection()
                                    openRoute?(.playlist(id: playlist.id))
                                } label: {
                                    HStack(spacing: AppSpacing.sm) {
                                        PlaylistCover(playlist: playlist)
                                            .frame(width: 50, height: 50)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(playlist.name)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(AppTheme.primaryText)
                                                .lineLimit(1)
                                            Text(songCount(playlist.covers.count))
                                                .font(.subheadline)
                                                .foregroundStyle(AppTheme.subtle)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.forward")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(AppTheme.subtle)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, AppSpacing.sm)
                }
                .scrollPosition(id: $allTopID, anchor: .top)
                .onScrollPhaseChange { _, phase in
                    withAnimation(.easeInOut(duration: 0.18)) { allScrolling = phase.isScrolling }
                }
                .overlay(alignment: .topTrailing) {
                    if allScrolling, let text = allTopDateText {
                        Text(text)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AppTheme.primaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .liquidGlass(in: Capsule())
                            .padding(.top, AppSpacing.xs)
                            .padding(.trailing, AppSpacing.md)
                            .transition(.opacity)
                            .accessibilityLabel("Added in \(text)")
                    }
                }
                .bottomScrollClearance()
            }
        }
    }

    /// The month and year of the row at the top of the "All" list, e.g.
    /// "Jun 2019". Playlists use their creation date.
    private var allTopDateText: String? {
        guard let allTopID, let entry = allEntries.first(where: { $0.id == allTopID }) else { return nil }
        guard entry.date != .distantPast else { return nil }
        return entry.date.formatted(.dateTime.month(.abbreviated).year())
    }

    @ViewBuilder
    private var contentArea: some View {
        switch currentTab {
        case .all:
            allView
        case .statistics:
            VStack(spacing: 0) {
                LibraryTabBanner(
                    title: "Rewind",
                    subtitle: "Your listening, in review",
                    systemImage: "chart.bar.fill",
                    colors: [Color(red: 0.45, green: 0.29, blue: 0.86), Color(red: 0.28, green: 0.16, blue: 0.55)]
                )
                StatisticsView()
            }
        case .playlists:
            playlistsView
        case .songs:
            songSectionView(
                songs: memoizedSongs("songs") { filteredAndSorted(library.allLibrarySongs) },
                emptyTitle: "No songs in library",
                emptyMessage: "Like songs, save playlists, download tracks, or import local audio to build your library."
            )
        case .albums:
            albumsView
        case .artists:
            artistsView
        case .liked, .favorites:
            VStack(spacing: 0) {
                LibraryTabBanner(
                    title: "Liked Songs",
                    subtitle: songCount(library.liked.count) + " you keep close",
                    systemImage: "heart.fill",
                    colors: [Color(red: 0.88, green: 0.24, blue: 0.45), Color(red: 0.55, green: 0.10, blue: 0.34)]
                )
                songSectionView(
                    songs: memoizedSongs("liked") { filteredAndSorted(library.liked) },
                    emptySystemImage: searchText.isEmpty ? "heart" : "magnifyingglass",
                    emptyTitle: searchText.isEmpty ? "No liked songs yet" : "No matching liked songs",
                    emptyMessage: searchText.isEmpty
                        ? "Tap the heart in the player to keep a song here."
                        : "Try a different song, artist, or album."
                )
            }
        case .downloads:
            VStack(spacing: 0) {
                LibraryTabBanner(
                    title: "Downloads",
                    subtitle: songCount(library.downloads.count) + " available offline",
                    systemImage: "arrow.down.circle.fill",
                    colors: [Color(red: 0.13, green: 0.45, blue: 0.88), Color(red: 0.07, green: 0.24, blue: 0.55)]
                )
                downloadsView
            }
        case .recents, .recentlyPlayed:
            recentlyPlayedView
        }
    }

    private var playlistsView: some View {
        let filteredPlaylists = self.filteredPlaylists
        // Pinned playlists surface at the top regardless of their folder.
        let pinnedPlaylists = filteredPlaylists.filter(\.isPinned)
        let rootPlaylists = filteredPlaylists.filter { playlist in
            !playlist.isPinned && (playlist.folderId == nil || !library.folders.contains(where: { $0.id == playlist.folderId }))
        }
        let visibleFolders = library.folders.filter { folder in
            searchText.isEmpty
                || FuzzyMatcher.matches(query: searchText, in: [folder.name])
                || filteredPlaylists.contains { $0.folderId == folder.id }
        }

        return Group {
            if isGrid {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: AppSpacing.md) {
                        if !pinnedPlaylists.isEmpty {
                            playlistGridSection("Pinned", playlists: pinnedPlaylists)
                        }

                        ForEach(visibleFolders) { folder in
                            let folderPlaylists = filteredPlaylists.filter { $0.folderId == folder.id && !$0.isPinned }
                            DisclosureGroup {
                                if folderPlaylists.isEmpty {
                                    Text("No unpinned playlists in this folder")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .padding(.vertical, AppSpacing.xs)
                                } else {
                                    playlistGrid(folderPlaylists)
                                        .padding(.top, AppSpacing.xs)
                                }
                            } label: {
                                folderLabel(folder, playlistCount: folderPlaylists.count)
                            }
                            .padding(AppSpacing.sm)
                            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                            .padding(.horizontal, AppSpacing.md)
                        }

                        if !rootPlaylists.isEmpty {
                            playlistGridSection("Playlists", playlists: rootPlaylists)
                        }

                        if !searchText.isEmpty && filteredPlaylists.isEmpty && visibleFolders.isEmpty {
                            EmptyState(
                                systemImage: "magnifyingglass",
                                title: "No matching playlists",
                                message: "Try a different playlist or folder name."
                            )
                            .padding(.horizontal, AppSpacing.md)
                        }

                        if library.playlists.isEmpty && library.folders.isEmpty {
                            EmptyState(
                                systemImage: "music.note.list",
                                title: "No playlists yet",
                                message: "Create a playlist here or add songs from any track's menu.",
                                actionTitle: "New Playlist"
                            ) {
                                activeSheet = .createPlaylist
                            }
                            .padding(.horizontal, AppSpacing.md)
                        }
                    }
                    .padding(.vertical, AppSpacing.sm)
                }
                .bottomScrollClearance()
            } else {
                List {
                    if !pinnedPlaylists.isEmpty {
                        Section {
                            ForEach(pinnedPlaylists) { playlist in
                                playlistRow(playlist)
                            }
                        } header: {
                            librarySectionHeader("Pinned", count: pinnedPlaylists.count)
                        }
                    }

                    if !visibleFolders.isEmpty {
                        Section {
                            ForEach(visibleFolders) { folder in
                                let folderPlaylists = filteredPlaylists.filter { $0.folderId == folder.id && !$0.isPinned }
                                DisclosureGroup {
                                    if folderPlaylists.isEmpty {
                                        Text("No unpinned playlists in this folder")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.subtle)
                                    } else {
                                        ForEach(folderPlaylists) { playlist in
                                            playlistRow(playlist)
                                        }
                                    }
                                } label: {
                                    folderLabel(folder, playlistCount: folderPlaylists.count)
                                }
                                .listRowBackground(Color.clear)
                                .swipeActions {
                                    Button(role: .destructive) {
                                        library.deleteFolder(folder.id)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    Button {
                                        folderName = folder.name
                                        renamingFolder = folder
                                    } label: {
                                        Label("Rename", systemImage: "pencil")
                                    }
                                    .tint(.blue)
                                }
                                .contextMenu {
                                    Button {
                                        folderName = folder.name
                                        renamingFolder = folder
                                    } label: {
                                        Label("Rename Folder", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        library.deleteFolder(folder.id)
                                    } label: {
                                        Label("Delete Folder", systemImage: "trash")
                                    }
                                }
                            }
                        } header: {
                            librarySectionHeader("Folders", count: visibleFolders.count)
                        }
                    }

                    if !rootPlaylists.isEmpty {
                        Section {
                            ForEach(rootPlaylists) { playlist in
                                playlistRow(playlist)
                            }
                        }
                    }

                    if !searchText.isEmpty && filteredPlaylists.isEmpty && visibleFolders.isEmpty {
                        EmptyState(
                            systemImage: "magnifyingglass",
                            title: "No matching playlists",
                            message: "Try a different playlist or folder name."
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }

                    if library.playlists.isEmpty && library.folders.isEmpty {
                        EmptyState(
                            systemImage: "music.note.list",
                            title: "No playlists yet",
                            message: "Create a playlist here or add songs from any track's menu.",
                            actionTitle: "New Playlist"
                        ) {
                            activeSheet = .createPlaylist
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .bottomScrollClearance()
            }
        }
    }

    private func librarySectionHeader(_ title: LocalizedStringKey, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(AppTheme.primaryText)
            Spacer()
            Text("\(count)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(AppTheme.subtle)
        }
        .textCase(nil)
        .padding(.vertical, AppSpacing.xxs)
    }

    private func playlistGridSection(_ title: LocalizedStringKey, playlists: [LocalPlaylist]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            librarySectionHeader(title, count: playlists.count)
                .padding(.horizontal, AppSpacing.md)
            playlistGrid(playlists)
                .padding(.horizontal, AppSpacing.md)
        }
    }

    private func playlistGrid(_ playlists: [LocalPlaylist]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: AppSpacing.md)], spacing: AppSpacing.md) {
            ForEach(playlists) { playlist in
                playlistGridCard(playlist)
            }
        }
    }

    private func playlistGridCard(_ playlist: LocalPlaylist) -> some View {
        Button {
            openRoute?(.playlist(id: playlist.id))
        } label: {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                PlaylistCover(playlist: playlist, corner: AppRadius.md)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if playlist.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(7)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(7)
                        }
                    }
                Text(playlist.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Text(songCount(playlist.songs.count))
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { playlistContextMenu(playlist) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(playlist.name), \(songCount(playlist.songs.count))\(playlist.isPinned ? ", pinned" : "")")
    }

    private func folderLabel(_ folder: PlaylistFolder, playlistCount: Int) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: "folder.fill")
                .font(.title3)
                .foregroundStyle(AppTheme.textAccent)
                .frame(width: 56, height: 56)
                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Text(String(localized: "\(playlistCount) playlists"))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
    }

    private func playlistRow(_ playlist: LocalPlaylist) -> some View {
        Button {
            openRoute?(.playlist(id: playlist.id))
        } label: {
            HStack(spacing: AppSpacing.sm) {
                PlaylistCover(playlist: playlist)
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Text(songCount(playlist.songs.count))
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
                if playlist.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                        .accessibilityLabel("Pinned")
                }
                Image(systemName: "chevron.forward")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .contextMenu { playlistContextMenu(playlist) }
        .swipeActions {
            Button {
                requestPlaylistDeletion(playlist)
            } label: {
                Label(playlist.isPinned ? "Unpin" : "Pin", systemImage: playlist.isPinned ? "pin.slash" : "pin.fill")
            }
            .tint(AppTheme.accent)
            Button(role: .destructive) {
                library.deletePlaylist(playlist.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func playlistContextMenu(_ playlist: LocalPlaylist) -> some View {
        Button {
            togglePlaylistPin(playlist)
        } label: {
            Label(playlist.isPinned ? "Unpin Playlist" : "Pin Playlist", systemImage: playlist.isPinned ? "pin.slash" : "pin.fill")
        }
        Button {
            library.duplicatePlaylist(playlist.id)
        } label: {
            Label("Duplicate", systemImage: "doc.on.doc")
        }
        Button {
            activeSheet = .exportingPlaylist(ExportingPlaylist(id: playlist.id))
        } label: {
            Label("Export…", systemImage: "square.and.arrow.up")
        }
        if !library.folders.isEmpty {
            Menu("Move to Folder") {
                if playlist.folderId != nil {
                    Button("Remove from Folder", role: .destructive) {
                        library.movePlaylist(playlist.id, toFolder: nil)
                    }
                }
                ForEach(library.folders) { folder in
                    Button(folder.name) {
                        library.movePlaylist(playlist.id, toFolder: folder.id)
                    }
                }
            }
        }
        Button(role: .destructive) {
            requestPlaylistDeletion(playlist)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func togglePlaylistPin(_ playlist: LocalPlaylist) {
        library.setPlaylistPinned(playlist.id, isPinned: !playlist.isPinned)
        Haptics.selection()
    }

    private func requestPlaylistDeletion(_ playlist: LocalPlaylist) {
        pendingPlaylistDeletion = playlist
    }

    @ViewBuilder
    private var recentlyPlayedView: some View {
        let songs = filteredSongs(library.recent)
        let entries = RecentlyPlayedEntry.group(songs)

        Group {
            if entries.isEmpty {
                ScrollView {
                    EmptyState(
                        systemImage: "music.note",
                        title: "Nothing played recently",
                        message: "Your recent listening activity appears here."
                    )
                    .padding(.top, AppSpacing.xl)
                }
            } else if isGrid {
                ScrollView {
                    VStack(spacing: AppSpacing.md) {
                        playShuffleHeader(songs)
                            .padding(.horizontal, AppSpacing.md)

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 150), spacing: AppSpacing.md)],
                            spacing: AppSpacing.md
                        ) {
                            ForEach(entries) { entry in
                                switch entry {
                                case .song(let song):
                                    Button {
                                        if isSelecting {
                                            toggleSelection(song.videoId)
                                        } else {
                                            Haptics.selection()
                                            if let index = songs.firstIndex(where: { $0.videoId == song.videoId }) {
                                                player.play(songs, from: index)
                                            } else {
                                                player.play([song])
                                            }
                                        }
                                    } label: {
                                        ZStack(alignment: .topTrailing) {
                                            MediaCard(
                                                title: song.title,
                                                subtitle: song.artist,
                                                thumbnailUrl: song.thumbnailUrl,
                                                explicit: song.isExplicit == true,
                                                width: nil
                                            )
                                            .padding(.top, 6)
                                            if isSelecting {
                                                SelectionCheckmark(isSelected: selectedIds.contains(song.videoId))
                                            }
                                        }
                                    }
                                    .modifier(SelectedAccessibility(selected: isSelecting && selectedIds.contains(song.videoId), title: song.title))
                                    .buttonStyle(.plain)

                                case .album(let collection):
                                    Button {
                                        if isSelecting {
                                            toggleAlbumSelection(collection)
                                        } else {
                                            Haptics.selection()
                                            if let albumId = collection.albumId {
                                                openRoute?(.collection(browseId: albumId, title: collection.title))
                                            } else {
                                                activeSheet = .recentCollection(collection)
                                            }
                                        }
                                    } label: {
                                        ZStack(alignment: .topTrailing) {
                                            RecentCollectionCard(collection: collection, width: nil)
                                            if isSelecting {
                                                SelectionCheckmark(isSelected: albumSongsSelected(collection))
                                            }
                                        }
                                    }
                                    .modifier(SelectedAccessibility(selected: isSelecting && albumSongsSelected(collection), title: collection.title))
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        if let albumId = collection.albumId {
                                            Button {
                                                openRoute?(.collection(browseId: albumId, title: collection.title))
                                            } label: {
                                                Label("Open Album", systemImage: "rectangle.stack")
                                            }
                                        }
                                        Button {
                                            activeSheet = .recentCollection(collection)
                                        } label: {
                                            Label("View Played Tracks", systemImage: "list.bullet")
                                        }
                                        Button {
                                            player.play(collection.songs, from: 0)
                                        } label: {
                                            Label("Play Recent Tracks", systemImage: "play.fill")
                                        }
                                        Button {
                                            ShuffleModePresenter.shared.activate(for: player, songs: collection.songs)
                                        } label: {
                                            Label("Shuffle Recent Tracks", systemImage: "shuffle")
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, AppSpacing.md)
                    }
                    .padding(.vertical, AppSpacing.sm)
                }
                .bottomScrollClearance()
            } else {
                List {
                    playShuffleHeader(songs)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)

                    ForEach(entries) { entry in
                        switch entry {
                        case .song(let song):
                            SongRow(song: song, isSelected: isSelecting ? selectedIds.contains(song.videoId) : nil) {
                                if isSelecting {
                                    toggleSelection(song.videoId)
                                } else if let index = songs.firstIndex(where: { $0.videoId == song.videoId }) {
                                    player.play(songs, from: index)
                                } else {
                                    player.play([song])
                                }
                            }
                            .listRowBackground(Color.clear)

                        case .album(let collection):
                            DisclosureGroup {
                                ForEach(collection.songs.indexed) { entry in
                                    let index = entry.index
                                    let song = entry.song
                                    SongRow(song: song, isSelected: isSelecting ? selectedIds.contains(song.videoId) : nil) {
                                        if isSelecting {
                                            toggleSelection(song.videoId)
                                        } else {
                                            player.play(collection.songs, from: index)
                                        }
                                    }
                                    .listRowBackground(Color.clear)
                                }
                            } label: {
                                let trackCount = String(localized: "\(collection.songs.count) tracks")
                                HStack(spacing: AppSpacing.sm) {
                                    ZStack(alignment: .bottomTrailing) {
                                        Artwork(url: collection.thumbnailUrl)
                                            .frame(width: 56, height: 56)

                                        Text("\(collection.songs.count)")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(.black.opacity(0.45), in: Capsule())
                                            .padding(3)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(collection.title)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(AppTheme.primaryText)
                                            .lineLimit(1)
                                        Text("\(collection.artist) · \(trackCount)")
                                            .font(.subheadline)
                                            .foregroundStyle(AppTheme.subtle)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    if let albumId = collection.albumId {
                                        Button {
                                            Haptics.selection()
                                            openRoute?(.collection(browseId: albumId, title: collection.title))
                                        } label: {
                                            Image(systemName: "arrow.up.forward.square")
                                                .font(.body)
                                                .foregroundStyle(AppTheme.textAccent)
                                                .frame(width: 44, height: 44)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Open \(collection.title)")
                                    }
                                }
                            }
                            .listRowBackground(Color.clear)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .bottomScrollClearance()
            }
        }
    }

    @ViewBuilder
    private func songSectionView(songs: [Song], emptySystemImage: String = "music.note", emptyTitle: String, emptyMessage: String) -> some View {
        if songs.isEmpty {
            ScrollView {
                EmptyState(systemImage: emptySystemImage, title: emptyTitle, message: emptyMessage)
                    .padding(.top, AppSpacing.xl)
            }
        } else if isGrid {
            ScrollView {
                VStack(spacing: AppSpacing.md) {
                    playShuffleHeader(songs)
                        .padding(.horizontal, AppSpacing.md)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 150), spacing: AppSpacing.md)],
                        spacing: AppSpacing.md
                    ) {
                        ForEach(songs.indexed) { entry in
                            let index = entry.index
                            let song = entry.song
                            Button {
                                if isSelecting {
                                    toggleSelection(song.videoId)
                                } else {
                                    Haptics.selection()
                                    player.play(songs, from: index)
                                }
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    MediaCard(
                                        title: song.title,
                                        subtitle: song.artist,
                                        thumbnailUrl: song.thumbnailUrl,
                                        explicit: song.isExplicit == true,
                                        width: nil
                                    )
                                    if isSelecting {
                                        SelectionCheckmark(isSelected: selectedIds.contains(song.videoId))
                                    }
                                }
                            }
                            .modifier(SelectedAccessibility(selected: isSelecting && selectedIds.contains(song.videoId), title: song.title))
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, AppSpacing.md)
                }
                .padding(.vertical, AppSpacing.sm)
            }
            .bottomScrollClearance()
        } else {
            List {
                playShuffleHeader(songs)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                ForEach(songs.indexed) { entry in
                    let index = entry.index
                    let song = entry.song
                    SongRow(
                        song: song,
                        isSelected: isSelecting ? selectedIds.contains(song.videoId) : nil
                    ) {
                        if isSelecting {
                            toggleSelection(song.videoId)
                        } else {
                            player.play(songs, from: index)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .bottomScrollClearance()
        }
    }

    private func resolvedAlbumsData() -> (grouped: [String: [Song]], keys: [String], saved: [SavedCollection]) {
        let key = "\(library.revision)|\(searchText)"
        if groupMemo.albumsKey == key {
            return (groupMemo.albumGroups, groupMemo.albumKeys, groupMemo.savedAlbums)
        }
        let grouped = Dictionary(grouping: library.allLibrarySongs.filter { ($0.albumName ?? "").isEmpty == false }) {
            $0.albumId ?? "name:\($0.albumName ?? "")"
        }
        let albumKeys = grouped.keys.sorted {
            (grouped[$0]?.first?.albumName ?? "") < (grouped[$1]?.first?.albumName ?? "")
        }.filter {
            let name = grouped[$0]?.first?.albumName ?? ""
            return searchText.isEmpty || FuzzyMatcher.matches(query: searchText, in: [name])
        }
        let savedFiltered = library.saved.filter {
            searchText.isEmpty || FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.subtitle])
        }
        groupMemo.albumsKey = key
        groupMemo.albumGroups = grouped
        groupMemo.albumKeys = albumKeys
        groupMemo.savedAlbums = savedFiltered
        return (grouped, albumKeys, savedFiltered)
    }

    private var albumsView: some View {
        let resolved = resolvedAlbumsData()
        let grouped = resolved.grouped
        let albumKeys = resolved.keys
        let savedFiltered = resolved.saved

        return List {
            if !savedFiltered.isEmpty {
                Section("Saved Albums & Collections") {
                    ForEach(savedFiltered) { item in
                        Button {
                            openRoute?(.collection(browseId: item.browseId, title: item.title))
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                Artwork(url: item.thumbnailUrl)
                                    .frame(width: 56, height: 56)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                                    Text(item.subtitle).font(.subheadline).foregroundStyle(AppTheme.subtle).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .swipeActions {
                            Button(role: .destructive) { library.toggleSaved(item) } label: {
                                Label("Remove", systemImage: "heart.slash")
                            }
                        }
                    }
                }
            }

            if !albumKeys.isEmpty {
                Section("Library Albums") {
                    ForEach(albumKeys, id: \.self) { key in
                        let tracks = grouped[key] ?? []
                        let album = tracks.first?.albumName ?? ""
                        Group {
                            if let albumId = tracks.first?.albumId {
                                NavigationLink(value: Route.collection(browseId: albumId, title: album)) {
                                    albumRow(tracks: tracks, title: album)
                                }
                            } else {
                                NavigationLink(value: LibraryDestination.localCollection(title: album, subtitle: tracks.first?.artist ?? "Various Artists", songs: tracks)) {
                                    albumRow(tracks: tracks, title: album)
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }

            if savedFiltered.isEmpty && albumKeys.isEmpty {
                EmptyState(
                    systemImage: "square.stack",
                    title: "No albums yet",
                    message: "Save albums or add tracks to your library to see them grouped here."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomScrollClearance()
    }

    private func albumRow(tracks: [Song], title: String) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Artwork(url: tracks.first?.thumbnailUrl)
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                Text("\(tracks.first?.artist ?? "Various Artists") • \(songCount(tracks.count))")
                    .font(.subheadline).foregroundStyle(AppTheme.subtle).lineLimit(1)
            }
        }
    }

    private func resolvedArtistsData() -> (grouped: [String: [Song]], keys: [String]) {
        let key = "\(library.revision)|\(searchText)"
        if groupMemo.artistsKey == key {
            return (groupMemo.artistGroups, groupMemo.artistKeys)
        }
        let grouped = Dictionary(grouping: library.allLibrarySongs.filter { !$0.artist.isEmpty }) {
            $0.artistId ?? "name:\($0.artist)"
        }
        let artistKeys = grouped.keys.sorted {
            (grouped[$0]?.first?.artist ?? "") < (grouped[$1]?.first?.artist ?? "")
        }.filter {
            let name = grouped[$0]?.first?.artist ?? ""
            return searchText.isEmpty || FuzzyMatcher.matches(query: searchText, in: [name])
        }
        groupMemo.artistsKey = key
        groupMemo.artistGroups = grouped
        groupMemo.artistKeys = artistKeys
        return (grouped, artistKeys)
    }

    private var artistsView: some View {
        let resolved = resolvedArtistsData()
        let grouped = resolved.grouped
        let artistKeys = resolved.keys

        return List {
            if !library.savedArtists.isEmpty {
                Section("Artists in Library") {
                    ForEach(library.savedArtists) { artist in
                        NavigationLink(value: Route.artist(browseId: artist.browseId)) {
                            HStack(spacing: AppSpacing.sm) {
                                Artwork(url: artist.thumbnailUrl, circle: true)
                                    .frame(width: 52, height: 52)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(artist.name).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                                    let trackCount = grouped[artist.browseId]?.count ?? 0
                                    if trackCount > 0 {
                                        Text(songCount(trackCount)).font(.subheadline).foregroundStyle(AppTheme.subtle)
                                    }
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }

            if artistKeys.isEmpty && library.savedArtists.isEmpty {
                EmptyState(
                    systemImage: "person.2",
                    title: "No artists yet",
                    message: "Songs in your library will be grouped by artist here."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(artistKeys, id: \.self) { key in
                    let tracks = grouped[key] ?? []
                    let artist = tracks.first?.artist ?? ""
                    Group {
                        if let artistId = tracks.first?.artistId {
                            NavigationLink(value: Route.artist(browseId: artistId)) {
                                artistRow(tracks: tracks, name: artist)
                            }
                        } else {
                            NavigationLink(value: LibraryDestination.localCollection(title: artist, subtitle: songCount(tracks.count), songs: tracks)) {
                                artistRow(tracks: tracks, name: artist)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomScrollClearance()
    }

    private func artistRow(tracks: [Song], name: String) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Artwork(url: tracks.first?.thumbnailUrl, circle: true)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                Text(songCount(tracks.count)).font(.subheadline).foregroundStyle(AppTheme.subtle)
            }
        }
    }

    private var downloadsView: some View {
        let songs = memoizedSongs("downloads") { filteredAndSorted(library.downloads.map(\.song)) }
        let activeJobs = downloadObserver.activeJobs
        let queuedJobs = downloadObserver.queuedJobs
        let pausedJobs = downloadObserver.pausedJobs
        let failedJobs = downloadObserver.failedJobs
        let batches = downloadObserver.batches
        let hasQueueItems = !activeJobs.isEmpty || !queuedJobs.isEmpty || !pausedJobs.isEmpty || !failedJobs.isEmpty

        return List {
            if songs.isEmpty && !hasQueueItems {
                EmptyState(
                    systemImage: "arrow.down.circle",
                    title: "Nothing downloaded",
                    message: "Choose Download in a song, album, or playlist menu to listen offline."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                if !batches.isEmpty {
                    Section("Batches") {
                        ForEach(batches) { batch in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(batch.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.primaryText)
                                    Spacer()
                                    Text("\(batch.completedTracks) of \(batch.totalTracks)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(AppTheme.subtle)
                                }
                                if let fraction = batch.byteFraction {
                                    ProgressView(value: fraction)
                                        .tint(AppTheme.accent)
                                } else {
                                    ProgressView(value: Double(batch.completedTracks), total: Double(max(1, batch.totalTracks)))
                                        .tint(AppTheme.accent)
                                }
                            }
                            .listRowBackground(Color.clear)
                        }
                    }
                }

                if !activeJobs.isEmpty {
                    Section {
                        ForEach(activeJobs) { job in
                            downloadJobRow(job)
                        }
                    } header: {
                        HStack {
                            Text("Downloading")
                            Spacer()
                            Button("Pause All") { downloadObserver.pauseAll() }
                                .font(.caption.weight(.semibold))
                        }
                    }
                }

                if !queuedJobs.isEmpty {
                    Section {
                        ForEach(queuedJobs) { job in
                            downloadJobRow(job)
                        }
                    } header: {
                        HStack {
                            Text("Queued (\(queuedJobs.count))")
                            Spacer()
                            Button("Cancel All", role: .destructive) { downloadObserver.cancelAll() }
                                .font(.caption.weight(.semibold))
                        }
                    }
                }

                if !pausedJobs.isEmpty {
                    Section {
                        ForEach(pausedJobs) { job in
                            downloadJobRow(job)
                        }
                    } header: {
                        HStack {
                            Text("Paused")
                            Spacer()
                            Button("Resume All") { downloadObserver.resumeAll() }
                                .font(.caption.weight(.semibold))
                        }
                    }
                }

                if !failedJobs.isEmpty {
                    Section {
                        ForEach(failedJobs) { job in
                            downloadJobRow(job)
                        }
                        Button {
                            downloadObserver.retryFailed()
                        } label: {
                            Label("Retry All Failed", systemImage: "arrow.clockwise")
                        }
                        .listRowBackground(Color.clear)
                    } header: {
                        Text("Failed")
                    }
                }

                if !songs.isEmpty {
                    Section {
                        if !isSelecting, !offlineMixes.mixes.isEmpty {
                            NavigationLink(value: OfflineDestination.mixes) {
                                OfflineMixesRow(mixes: offlineMixes.mixes)
                            }
                            .listRowBackground(Color.clear)
                        }

                        playShuffleHeader(songs)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)

                        ForEach(songs.indexed) { entry in
                            let index = entry.index
                            let song = entry.song
                            SongRow(
                                song: song,
                                isSelected: isSelecting ? selectedIds.contains(song.videoId) : nil
                            ) {
                                if isSelecting {
                                    toggleSelection(song.videoId)
                                } else {
                                    player.play(songs, from: index)
                                }
                            }
                            .overlay(alignment: .bottomLeading) {
                                if !isSelecting {
                                    AutomaticDownloadMark(videoId: song.videoId)
                                }
                            }
                            .listRowBackground(Color.clear)
                            .swipeActions {
                                Button(role: .destructive) {
                                    library.removeDownload(song.videoId)
                                } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        if hasQueueItems {
                            Text("Downloaded")
                        }
                    } footer: {
                        Text("\(songCount(songs.count)) • \(ByteCountFormatter.string(fromByteCount: library.downloadedBytes, countStyle: .file)) stored offline")
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomScrollClearance()
        .task {
            await downloadObserver.reload()
            offlineMixes.activate()
            await IntelligentDownloadCoordinator.shared.loadIfNeeded()
        }
    }

    private func downloadJobRow(_ job: DownloadJob) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Artwork(url: job.song.thumbnailUrl)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.song.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Text(downloadJobSubtitle(job))
                    .font(.caption)
                    .foregroundStyle(job.state == .failed ? AppTheme.destructive : AppTheme.subtle)
                    .lineLimit(2)
                if job.state == .downloading {
                    if let expected = job.expectedBytes, expected > 0 {
                        ProgressView(value: job.progress)
                            .tint(AppTheme.accent)
                            .accessibilityLabel("Download progress \(Int(job.progress * 100)) percent")
                    } else {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityLabel("Downloading")
                    }
                }
            }
            Spacer(minLength: 4)
            Menu {
                if job.state == .paused {
                    Button { downloadObserver.resume(job.videoId) } label: {
                        Label("Resume", systemImage: "play.fill")
                    }
                } else if job.state.isActiveOrQueued {
                    Button { downloadObserver.pause(job.videoId) } label: {
                        Label("Pause", systemImage: "pause.fill")
                    }
                }
                if job.state == .queued && job.priority < .high {
                    Button { downloadObserver.prioritize(job.videoId) } label: {
                        Label("Prioritize", systemImage: "arrow.up.to.line")
                    }
                }
                if job.state == .failed {
                    Button { downloadObserver.retry(job.videoId) } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                }
                Button(role: .destructive) { downloadObserver.cancel(job.videoId) } label: {
                    Label("Cancel", systemImage: "xmark.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(AppTheme.subtle)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                downloadObserver.cancel(job.videoId)
            } label: {
                Label("Cancel", systemImage: "xmark")
            }
            if job.state == .paused {
                Button {
                    downloadObserver.resume(job.videoId)
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .tint(AppTheme.accent)
            } else if job.state == .failed {
                Button {
                    downloadObserver.retry(job.videoId)
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .tint(AppTheme.accent)
            } else if job.state.isActiveOrQueued {
                Button {
                    downloadObserver.pause(job.videoId)
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
            }
        }
    }

    private func downloadJobSubtitle(_ job: DownloadJob) -> String {
        let state: String = switch job.state {
        case .queued:
            job.priority == .high ? "\(job.song.artist) • High priority" : "\(job.song.artist) • Queued"
        case .resolving:
            "\(job.song.artist) • Resolving stream…"
        case .downloading:
            if let expected = job.expectedBytes, expected > 0 {
                "\(job.song.artist) • \(Int(job.progress * 100))% (\(ByteCountFormatter.string(fromByteCount: job.bytesWritten, countStyle: .file)))"
            } else if job.bytesWritten > 0 {
                "\(job.song.artist) • \(ByteCountFormatter.string(fromByteCount: job.bytesWritten, countStyle: .file))"
            } else {
                "\(job.song.artist) • Downloading…"
            }
        case .paused:
            job.pausedByUser
                ? "\(job.song.artist) • Paused"
                : (job.failureCategory?.userMessage ?? "Waiting for connection…")
        case .verifying:
            "\(job.song.artist) • Verifying audio…"
        case .failed:
            job.failureCategory?.userMessage ?? "Download failed"
        case .completed:
            "Downloaded"
        case .cancelled:
            "Cancelled"
        }
        if job.attempts > 1, job.state != .completed, job.state != .paused {
            return "\(state) • attempt \(job.attempts)"
        }
        return state
    }

struct CollectionsListView: View {
    @EnvironmentObject private var library: Library

    @State private var searchText = ""

    var body: some View {
        let collections = library.automaticCollections.filter {
            searchText.isEmpty || FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.subtitle])
        }

        List {
            if collections.isEmpty {
                EmptyState(
                    systemImage: "sparkles.rectangle.stack",
                    title: "No automatic collections yet",
                    message: "Listen to and like songs to generate Top Tracks, Forgotten Favorites, and more."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(collections) { collection in
                    NavigationLink(value: LibraryDestination.automaticCollection(collection)) {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: collection.songs.first?.thumbnailUrl)
                                .frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(collection.title)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(1)
                                Text("\(collection.subtitle) • \(songCount(collection.songs.count))")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomScrollClearance()
        .navigationTitle("Collections")
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search collections")
    }
}

struct ImportedListView: View {
    @EnvironmentObject private var library: Library
    @PlayerHandle private var player

    @AppStorage("library.sortField") private var sortFieldRaw = "Title"
    @AppStorage("library.sortAscending") private var sortAscending = true

    @State private var searchText = ""
    @State private var isSelecting = false
    @State private var selectedIds: Set<String> = []
    @State private var showAudioImporter = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private enum Sheet: Identifiable {
        case bulkPicker
        case editingTrack(String)
        var id: String {
            switch self {
            case .bulkPicker: return "bulkPicker"
            case .editingTrack(let id): return "editingTrack-\(id)"
            }
        }
    }
    @State private var activeSheet: Sheet?
    @State private var importedMemo = ImportedSortMemo()

    private final class ImportedSortMemo {
        var key = ""
        var songs: [Song] = []
    }

    private var sortedSongs: [Song] {
        let key = "\(library.revision)|\(sortFieldRaw)|\(sortAscending)|\(searchText)"
        if importedMemo.key == key {
            return importedMemo.songs
        }
        let filtered = searchText.isEmpty ? library.importedTracks : library.importedTracks.filter {
            FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.artist, $0.albumName ?? ""])
        }
        let sorted = filtered.sorted { lhs, rhs in
            let ordered: Bool
            switch sortFieldRaw {
            case "Artist":
                ordered = lhs.artist.localizedCaseInsensitiveCompare(rhs.artist) == .orderedAscending
            case "Album":
                ordered = (lhs.albumName ?? "").localizedCaseInsensitiveCompare(rhs.albumName ?? "") == .orderedAscending
            case "Date Added":
                ordered = (library.dateAdded(for: lhs.videoId) ?? .distantPast) < (library.dateAdded(for: rhs.videoId) ?? .distantPast)
            case "Play Count":
                ordered = library.playCount(for: lhs.videoId) < library.playCount(for: rhs.videoId)
            default:
                ordered = lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            return sortAscending ? ordered : !ordered
        }
        importedMemo.key = key
        importedMemo.songs = sorted
        return sorted
    }

    private var supportedAudioTypes: [UTType] {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .zip]
        if let flac = UTType(filenameExtension: "flac") { types.append(flac) }
        if let aac = UTType(filenameExtension: "aac") { types.append(aac) }
        return types
    }

    var body: some View {
        let songs = sortedSongs

        List {
            if songs.isEmpty {
                EmptyState(
                    systemImage: "waveform.badge.plus",
                    title: "No imported music",
                    message: "Import MP3, M4A, WAV, FLAC, or AAC files — or a ZIP archive of them — from the Files app to play them offline.",
                    actionTitle: "Import Audio Files"
                ) {
                    showAudioImporter = true
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                HStack(spacing: AppSpacing.sm) {
                    Button {
                        Haptics.impact(.light)
                        player.play(songs)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .liquidGlassButton(prominent: true)

                    Button {
                        Haptics.impact(.light)
                        ShuffleModePresenter.shared.activate(for: player, songs: songs)
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                            .frame(maxWidth: .infinity)
                    }
                    .liquidGlassButton(prominent: false)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                ForEach(songs.indexed) { entry in
                    let index = entry.index
                    let song = entry.song
                    SongRow(
                        song: song,
                        isSelected: isSelecting ? selectedIds.contains(song.videoId) : nil
                    ) {
                        if isSelecting {
                            Haptics.selection()
                            if selectedIds.contains(song.videoId) {
                                selectedIds.remove(song.videoId)
                            } else {
                                selectedIds.insert(song.videoId)
                            }
                        } else {
                            player.play(songs, from: index)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .swipeActions {
                        Button(role: .destructive) {
                            library.removeImportedTrack(song.videoId)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button {
                            activeSheet = .editingTrack(song.videoId)
                        } label: {
                            Label("Edit Info", systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        Button {
                            activeSheet = .editingTrack(song.videoId)
                        } label: {
                            Label("Edit Info", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            library.removeImportedTrack(song.videoId)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomScrollClearance()
        .navigationTitle("Imported")
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search imported")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isSelecting.toggle()
                    if !isSelecting { selectedIds.removeAll() }
                } label: {
                    Text(isSelecting ? "Done" : "Select")
                        .font(.subheadline.weight(.medium))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    SortBySection(sortFieldRaw: $sortFieldRaw, sortAscending: $sortAscending)
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .accessibilityLabel("Sort")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BulkActionBar(selectedCount: selectedIds.count) {
                    activeSheet = .bulkPicker
                } onRemove: {
                    for id in selectedIds {
                        library.removeImportedTrack(id)
                    }
                    selectedIds.removeAll()
                    isSelecting = false
                }
            }
        }
        .fileImporter(isPresented: $showAudioImporter, allowedContentTypes: supportedAudioTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task {
                    var importedCount = 0
                    for url in urls {
                        if url.pathExtension.lowercased() == "zip" {
                            if library.isZipImportActive {
                                statusMessage = "A ZIP import is already running."
                            } else {
                                library.importZipArchive(from: url)
                            }
                        } else if (try? await library.importLocalAudio(from: url)) != nil {
                            importedCount += 1
                        }
                    }
                    if importedCount > 0 {
                        Haptics.notification(.success)
                        statusMessage = "Imported \(importedCount) audio \(importedCount == 1 ? "file" : "files")."
                    }
                }
            case .failure(let error):
                errorMessage = "Import failed: \(error.localizedDescription)"
            }
        }
        .alert("Import", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .transientToast(message: $statusMessage)
        .sheet(isPresented: Binding(
            get: { library.zipImportProgress != nil },
            set: { if !$0 { library.clearZipImportProgress() } }
        )) {
            if let progress = library.zipImportProgress {
                ZipImportProgressSheet(
                    progress: progress,
                    onCancel: { library.cancelZipImport() },
                    onDone: { library.clearZipImportProgress() }
                )
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .bulkPicker:
                BulkPlaylistPicker(songs: library.importedTracks.filter { selectedIds.contains($0.videoId) }) {
                    isSelecting = false
                    selectedIds.removeAll()
                }
            case .editingTrack(let videoId):
                TrackMetadataEditor(videoId: videoId)
            }
        }
    }
}

    private var bulkActionBar: some View {
        BulkActionBar(
            selectedCount: selectedIds.count,
            showsRemove: currentTab == .liked || currentTab == .favorites || currentTab == .downloads
        ) {
            activeSheet = .bulkPlaylistPicker
        } onRemove: {
            bulkRemoveSelected()
        }
    }

    private func bulkRemoveSelected() {
        let targets = selectedSongsForCurrentTab
        switch currentTab {
        case .liked, .favorites: library.unlike(targets)
        case .downloads: library.removeDownloads(targets.map(\.videoId))
        default: break
        }
        Haptics.notification(.success)
        selectedIds.removeAll()
        isSelecting = false
    }

    private var filteredPlaylists: [LocalPlaylist] {
        library.playlists.filter {
            searchText.isEmpty || FuzzyMatcher.matches(query: searchText, in: [$0.name])
        }
    }

    private var selectedSongsForCurrentTab: [Song] {
        let pool: [Song]
        switch currentTab {
        case .songs: pool = library.allLibrarySongs
        case .liked, .favorites: pool = library.liked
        case .downloads: pool = library.downloads.map(\.song)
        case .recents, .recentlyPlayed: pool = library.recent
        default: pool = []
        }
        return pool.filter { selectedIds.contains($0.videoId) }
    }

    private func toggleSelection(_ id: String) {
        Haptics.selection()
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    private func albumSongsSelected(_ collection: RecentAlbumCollection) -> Bool {
        !collection.songs.isEmpty && collection.songs.allSatisfy { selectedIds.contains($0.videoId) }
    }

    private func toggleAlbumSelection(_ collection: RecentAlbumCollection) {
        Haptics.selection()
        let ids = collection.songs.map(\.videoId)
        if albumSongsSelected(collection) {
            selectedIds.subtract(ids)
        } else {
            selectedIds.formUnion(ids)
        }
    }

    private func filteredSongs(_ songs: [Song]) -> [Song] {
        guard !searchText.isEmpty else { return songs }
        return songs.filter {
            FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.artist, $0.albumName ?? ""])
        }
    }

    private func filteredAndSorted(_ songs: [Song]) -> [Song] {
        let filtered = filteredSongs(songs)
        return filtered.sorted { lhs, rhs in
            let ordered: Bool
            switch sortField {
            case .title:
                ordered = lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            case .artist:
                ordered = lhs.artist.localizedCaseInsensitiveCompare(rhs.artist) == .orderedAscending
            case .album:
                ordered = (lhs.albumName ?? "").localizedCaseInsensitiveCompare(rhs.albumName ?? "") == .orderedAscending
            case .dateAdded:
                ordered = (library.dateAdded(for: lhs.videoId) ?? .distantPast) < (library.dateAdded(for: rhs.videoId) ?? .distantPast)
            case .playCount:
                ordered = library.playCount(for: lhs.videoId) < library.playCount(for: rhs.videoId)
            }
            return sortAscending ? ordered : !ordered
        }
    }

    private func playShuffleHeader(_ songs: [Song]) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Button {
                Haptics.impact(.light)
                player.play(songs)
            } label: {
                Label("Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .liquidGlassButton(prominent: true)

            Button {
                Haptics.impact(.light)
                ShuffleModePresenter.shared.activate(for: player, songs: songs)
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .frame(maxWidth: .infinity)
            }
            .liquidGlassButton(prominent: false)
        }
    }

    private func handleAudioImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            Task {
                var importedCount = 0
                var startedZipImport = false
                for url in urls {
                    if url.pathExtension.lowercased() == "zip" {
                        if library.isZipImportActive {
                            statusBanner = "A ZIP import is already running."
                        } else {
                            library.importZipArchive(from: url)
                            startedZipImport = true
                        }
                    } else if (try? await library.importLocalAudio(from: url)) != nil {
                        importedCount += 1
                    }
                }
                if importedCount > 0 {
                    Haptics.notification(.success)
                    statusBanner = "Imported \(importedCount) audio \(importedCount == 1 ? "file" : "files")."
                } else if startedZipImport {
                    // The ZIP progress sheet is the feedback; no toast needed.
                }
            }
        case .failure(let error):
            errorMessage = "Import failed: \(error.localizedDescription)"
        }
    }

    private func handleBackupImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                try library.importBackup(data)
                Haptics.notification(.success)
                statusBanner = "Library backup restored."
            } catch {
                errorMessage = "Couldn't restore backup: \(error.localizedDescription)"
            }
        case .failure(let error):
            errorMessage = "Couldn't open backup file: \(error.localizedDescription)"
        }
    }
}

struct AutomaticDownloadMark: View {
    @ObservedObject private var index = IntelligentDownloadCoordinator.shared.index
    let videoId: String

    var body: some View {
        if index.ids.contains(videoId) {
            Image(systemName: "sparkles")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppTheme.onAccentGlyph)
                .padding(3)
                .background(AppTheme.accent, in: Circle())
                .offset(x: -4, y: 2)
                .accessibilityLabel("Downloaded automatically")
        }
    }
}

struct OfflineMixesRow: View {
    let mixes: [OfflineMix]

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            MixCover(songs: mixes.first?.songs ?? [])
                .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text("Offline Mixes")
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                Text(mixes.map(\.title).prefix(3).joined(separator: " • "))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Offline Mixes, \(mixes.count) built from your downloads")
    }
}

struct BulkActionBar: View {
    var selectedCount: Int
    var showsRemove: Bool = true
    var onAddToPlaylist: () -> Void
    var onRemove: (() -> Void)? = nil

    var body: some View {
        LiquidGlassContainer {
            HStack(spacing: AppSpacing.sm) {
                Text("\(selectedCount) selected")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)

                Spacer()

                Button(action: onAddToPlaylist) {
                    Label("Add to Playlist", systemImage: "text.badge.plus")
                        .lineLimit(1)
                }
                .liquidGlassButton(prominent: true)
                .disabled(selectedCount == 0)

                if showsRemove, let onRemove {
                    Button(role: .destructive, action: onRemove) {
                        Label("Remove", systemImage: "trash")
                            .lineLimit(1)
                    }
                    .liquidGlassButton(prominent: false, tint: AppTheme.destructive)
                    .disabled(selectedCount == 0)
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, AppSpacing.sm)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.bottom, AppSpacing.xs)
    }
}

struct TransientToast: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let message {
                    HStack(spacing: AppSpacing.xs) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.textAccent)
                        Text(message)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(2)
                        Button {
                            self.message = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        .accessibilityLabel("Dismiss")
                    }
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, AppSpacing.xs)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                    .padding(.top, AppSpacing.sm)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: message)
            .task(id: message) {
                guard let message else { return }
                UIAccessibility.post(notification: .announcement, argument: message)
                try? await Task.sleep(for: .seconds(3.5))
                guard !Task.isCancelled else { return }
                withAnimation { self.message = nil }
            }
    }
}

extension View {
    func transientToast(message: Binding<String?>) -> some View {
        modifier(TransientToast(message: message))
    }
}

struct SortBySection: View {
    @Binding var sortFieldRaw: String
    @Binding var sortAscending: Bool

    var body: some View {
        Section("Sort By") {
            ForEach(LibraryView.SortField.allCases) { field in
                Button {
                    Haptics.selection()
                    if sortFieldRaw == field.rawValue {
                        sortAscending.toggle()
                    } else {
                        sortFieldRaw = field.rawValue
                        sortAscending = true
                    }
                } label: {
                    HStack {
                        Text(LocalizedStringKey(field.rawValue))
                        if sortFieldRaw == field.rawValue {
                            Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                                .foregroundStyle(AppTheme.textAccent)
                        }
                    }
                }
            }
        }
    }
}

private struct SelectionCheckmark: View {
    var isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(isSelected ? AppTheme.accent : .white)
            .background(Circle().fill(.black.opacity(0.45)))
            .padding(AppSpacing.xs)
            .accessibilityHidden(true)
    }
}

private struct SelectedAccessibility: ViewModifier {
    var selected: Bool
    var title: String

    func body(content: Content) -> some View {
        if selected {
            content
                .accessibilityAddTraits(.isSelected)
                .accessibilityLabel(Text("Selected, \(title)"))
        } else {
            content
        }
    }
}

struct DetailHeader<Cover: View>: View {
    @ViewBuilder var cover: () -> Cover
    var title: String? = nil
    var subtitle: String?
    var countText: String
    var durationText: String
    var isExplicit: Bool = false
    var showsDownload: Bool = true
    var allDownloaded: Bool = false
    var isEmpty: Bool = false
    var playTint: Color? = nil
    var onPlay: () -> Void
    var onShuffle: () -> Void
    var onDownload: (() -> Void)? = nil
    var onRemoveDownloads: (() -> Void)? = nil

    @State private var confirmRemoveDownloads = false

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            cover()
                .frame(maxWidth: 220)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.3), radius: 18, y: 10)

            VStack(spacing: AppSpacing.xxs) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(AppTheme.primaryText)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                }

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }

                HStack(spacing: 5) {
                    if isExplicit { ExplicitBadge() }
                    Text([countText, durationText].filter { !$0.isEmpty }.joined(separator: " • "))
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            HStack(spacing: AppSpacing.lg) {
                IconActionButton(title: "Shuffle", systemImage: "shuffle", action: onShuffle)

                IconActionButton(title: "Play", systemImage: "play.fill", prominent: true, tint: playTint, action: onPlay)

                if showsDownload, let onDownload {
                    IconActionButton(
                        title: allDownloaded ? "Downloaded" : "Download",
                        systemImage: allDownloaded ? "checkmark" : "arrow.down",
                        action: {
                            if allDownloaded, onRemoveDownloads != nil {
                                confirmRemoveDownloads = true
                            } else {
                                onDownload()
                            }
                        }
                    )
                    .accessibilityHint(allDownloaded && onRemoveDownloads != nil ? "Removes this playlist's downloads from this device" : "")
                } else {
                    Color.clear
                        .frame(width: IconActionButton.regularSize, height: IconActionButton.regularSize)
                        .accessibilityHidden(true)
                }
            }
            .disabled(isEmpty)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.sm)
        .alert("Remove Downloaded Playlist?", isPresented: $confirmRemoveDownloads) {
            Button("Remove Downloads", role: .destructive) { onRemoveDownloads?() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Downloaded songs from this playlist will be removed from this device. The playlist will remain in your library.")
        }
    }
}

struct IconActionButton: View {
    static let regularSize: CGFloat = 50
    static let prominentSize: CGFloat = 66
    static let compactSize: CGFloat = 40

    let title: LocalizedStringKey
    let systemImage: String
    var prominent = false
    var compact = false
    var tint: Color? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let size = prominent ? Self.prominentSize : (compact ? Self.compactSize : Self.regularSize)
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            Image(systemName: systemImage)
                .font(prominent ? .title2.weight(.bold) : .body.weight(.semibold))
                .foregroundStyle(prominent ? Color.white : AppTheme.primaryText)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .liquidGlass(in: Circle(), tint: prominent ? (tint ?? AppTheme.accent) : nil, interactive: true)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(Text(title))
    }
}

/// Playlist-only backdrop boost (Library slice F+G).
///
/// `ArtworkBackdrop` in `LiquidGlass.swift` is shared by every detail view
/// and is intentionally restrained (max 50% opacity, fading to 8%); that file
/// is outside this slice, so the playlist prominence lives here instead: an
/// extra artwork-tinted gradient layered *in front of* the shared backdrop
/// (applied as a background before `.artworkBackdrop`, so it composites over
/// it), running from the top behind the header/artwork/metadata/primary
/// controls down into the upper track list and blending gradually to zero —
/// no abrupt small-colored-header-to-black transition.
///
/// The tint comes from the same cached `ArtworkColorExtractor` the shared
/// backdrop uses (in-memory + persisted palette), so this adds no extra
/// image analysis during rendering; when artwork changes, the custom cover,
/// generated cover or collage changes, the `task(id:)` below re-extracts.
/// Missing artwork (or artwork colours off) yields no tint and both layers
/// fall back to the plain app background.
struct PlaylistBackdropBoost: View {
    let tint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let tint, !reduceTransparency {
            let strength = colorScheme == .dark ? 1.0 : 0.68
            LinearGradient(
                stops: [
                    .init(color: tint.opacity(0.42 * strength), location: 0),
                    .init(color: tint.opacity(0.30 * strength), location: 0.28),
                    .init(color: tint.opacity(0.16 * strength), location: 0.55),
                    .init(color: tint.opacity(0.06 * strength), location: 0.8),
                    .init(color: tint.opacity(0), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }
}

private struct PlaylistBackdropModifier: ViewModifier {
    let artworkURL: String?

    @AppStorage("appearance.artworkColors") private var artworkColors = true
    @State private var tint: Color?

    func body(content: Content) -> some View {
        content
            .background { PlaylistBackdropBoost(tint: artworkColors ? tint : nil) }
            .artworkBackdrop(artworkURL)
            .task(id: artworkURL) { tint = await ArtworkColorExtractor.shared.dominantColor(forArtwork: artworkURL) }
    }
}

extension View {
    /// Playlist-detail backdrop: the shared `ArtworkBackdrop` plus the
    /// playlist-only prominence boost above. Use in playlist/collection
    /// detail views instead of `.artworkBackdrop` directly.
    func playlistBackdrop(_ artworkURL: String?) -> some View {
        modifier(PlaylistBackdropModifier(artworkURL: artworkURL))
    }
}

/// Progress + summary sheet for a ZIP archive import, driven by
/// `Library.zipImportProgress`. Stays on screen (no swipe dismiss) while the
/// import runs; the Done button only appears once it is finished, cancelled
/// or failed.
struct ZipImportProgressSheet: View {
    let progress: Library.ZipImportProgress
    var onCancel: () -> Void
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                Text(phaseTitle)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(2)

                if progress.isTerminal {
                    if let message = progress.message {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                    }
                } else {
                    ProgressView(value: progress.fraction) {
                        Text(progress.currentFile ?? progress.message ?? "Working…")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                }

                VStack(spacing: AppSpacing.xs) {
                    countRow("Found in archive", value: progress.discovered)
                    countRow("Imported", value: progress.succeeded)
                    countRow("Already in library", value: progress.skippedDuplicates)
                    countRow("Failed", value: progress.failed)
                }

                if !progress.isTerminal {
                    Text("Tracks are added to Imported when the import finishes.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                }

                Spacer()
            }
            .padding(AppSpacing.md)
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if progress.isTerminal {
                        Button("Done", action: onDone)
                    } else {
                        Button("Cancel", action: onCancel)
                    }
                }
            }
            .interactiveDismissDisabled(!progress.isTerminal)
        }
        .presentationDetents([.medium])
    }

    private var sheetTitle: String {
        switch progress.phase {
        case .finished: return "Import Finished"
        case .cancelled: return "Import Cancelled"
        case .failed: return "Import Failed"
        default: return "Importing ZIP"
        }
    }

    private var phaseTitle: String {
        switch progress.phase {
        case .inspecting: return "Preparing import…"
        case .extracting: return "Reading archive…"
        case .importing: return "Importing \(progress.archiveName)"
        case .finished: return "Import finished"
        case .cancelled: return "Import cancelled"
        case .failed: return "Import failed"
        }
    }

    private func countRow(_ label: String, value: Int) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(AppTheme.primaryText)
            Spacer()
            Text("\(value)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(AppTheme.subtle)
        }
    }
}

private func totalLengthText(_ songs: [Song]) -> String {
    let totalMs = songs.reduce(Int64(0)) { $0 + $1.durationMs }
    guard totalMs > 0 else { return "" }
    return formatTime(Double(totalMs) / 1000)
}

/// Edit a playlist's details and its song list.
///
/// The song list is edited against a local draft (`draftSongs`): reordering,
/// single/bulk deletes and bulk moves only mutate the draft, and the store is
/// written exactly once on Save (`Library.setSongs`, one write + one refresh);
/// Cancel discards the draft without touching the library. Row taps never
/// play — they toggle selection — and no `SongMenu` is shown, so editing
/// cannot touch `Player` state. Selection and reorder are index-based
/// (`songs.indexed` per-occurrence ids) so duplicated songs are handled
/// occurrence-by-occurrence instead of all occurrences at once.
struct PlaylistEditSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    let playlist: LocalPlaylist

    @State private var name: String
    @State private var descriptionText: String
    @State private var folderId: String?
    @State private var draftSongs: [Song]
    @State private var selectedIndices: Set<Int> = []
    @State private var undoStack: [[Song]] = []
    @State private var redoStack: [[Song]] = []

    /// Snapshot cap, mirroring the queue-undo pattern (`Player.saveUndoSnapshot`).
    private static let undoLimit = 50

    init(playlist: LocalPlaylist) {
        self.playlist = playlist
        _name = State(initialValue: playlist.name)
        _descriptionText = State(initialValue: playlist.description ?? "")
        _folderId = State(initialValue: playlist.folderId)
        _draftSongs = State(initialValue: playlist.songs)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Details") {
                    TextField("Name", text: $name)
                    TextField("Description", text: $descriptionText, axis: .vertical)
                        .lineLimit(1...3)
                }
                Section("Cover") {
                    PlaylistArtworkMenu(playlist: playlist)
                }
                if !library.folders.isEmpty {
                    Section("Folder") {
                        Picker("Folder", selection: $folderId) {
                            Text("No Folder").tag(nil as String?)
                            ForEach(library.folders) { folder in
                                Text(folder.name).tag(folder.id as String?)
                            }
                        }
                    }
                }
                Section {
                    if draftSongs.isEmpty {
                        Text("No songs yet — add songs from any song's menu: Add to playlist.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    ForEach(draftSongs.indexed) { entry in
                        SongRow(song: entry.song, isSelected: selectedIndices.contains(entry.index)) {
                            toggleSelection(entry.index)
                        }
                    }
                    .onDelete(perform: deleteSongs)
                    .onMove(perform: moveSongs)
                } header: {
                    songsHeader
                } footer: {
                    if !draftSongs.isEmpty {
                        Text("Drag the handles to reorder. Tap a song to select it for bulk actions.")
                            .font(.footnote)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        library.renamePlaylist(playlist.id, to: name.trimmingCharacters(in: .whitespacesAndNewlines))
                        library.setPlaylistDescription(playlist.id, description: descriptionText)
                        library.movePlaylist(playlist.id, toFolder: folderId)
                        if draftSongs != playlist.songs {
                            library.setSongs(draftSongs, forPlaylist: playlist.id)
                        }
                        Haptics.notification(.success)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !selectedIndices.isEmpty {
                    PlaylistEditBulkBar(
                        selectedCount: selectedIndices.count,
                        onMoveToTop: { moveSelected(toTop: true) },
                        onMoveToBottom: { moveSelected(toTop: false) },
                        onRemove: deleteSelected
                    )
                }
            }
        }
    }

    private var songsHeader: some View {
        HStack {
            Text("Songs")
            Spacer()
            if !draftSongs.isEmpty, selectedIndices.count < draftSongs.count {
                Button("Select All") {
                    selectedIndices = Set(draftSongs.indices)
                }
                .font(.subheadline)
            }
            Button {
                undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(undoStack.isEmpty)
            .accessibilityLabel("Undo")
            Button {
                redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(redoStack.isEmpty)
            .accessibilityLabel("Redo")
        }
    }

    private func toggleSelection(_ index: Int) {
        Haptics.selection()
        if selectedIndices.contains(index) {
            selectedIndices.remove(index)
        } else {
            selectedIndices.insert(index)
        }
    }

    /// Snapshot the draft before a mutation and clear the redo stack, mirroring
    /// the queue-undo snapshot pattern. No `UndoManager`: the stacks hold plain
    /// `[Song]` snapshots and both are discarded with the draft on Save/Cancel.
    private func recordUndo() {
        undoStack.append(draftSongs)
        if undoStack.count > Self.undoLimit {
            undoStack.removeFirst(undoStack.count - Self.undoLimit)
        }
        redoStack.removeAll()
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(draftSongs)
        if redoStack.count > Self.undoLimit {
            redoStack.removeFirst(redoStack.count - Self.undoLimit)
        }
        draftSongs = previous
        selectedIndices.removeAll()
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(draftSongs)
        if undoStack.count > Self.undoLimit {
            undoStack.removeFirst(undoStack.count - Self.undoLimit)
        }
        draftSongs = next
        selectedIndices.removeAll()
    }

    private func moveSongs(from source: IndexSet, to destination: Int) {
        guard !source.isEmpty else { return }
        recordUndo()
        draftSongs.move(fromOffsets: source, toOffset: destination)
        selectedIndices.removeAll()
    }

    private func deleteSongs(at offsets: IndexSet) {
        guard !offsets.isEmpty else { return }
        recordUndo()
        draftSongs.remove(atOffsets: offsets)
        selectedIndices.removeAll()
    }

    private func deleteSelected() {
        guard !selectedIndices.isEmpty else { return }
        recordUndo()
        draftSongs = draftSongs.enumerated().filter { !selectedIndices.contains($0.offset) }.map(\.element)
        selectedIndices.removeAll()
    }

    /// Move every selected song as one block to the top (or bottom), computed
    /// by index math on the draft and applied as a single full-array change —
    /// never a loop of single moves, so `reorderPlaylist`'s same-set/count
    /// guard stays satisfied at Save time.
    private func moveSelected(toTop: Bool) {
        guard !selectedIndices.isEmpty else { return }
        recordUndo()
        let selected = draftSongs.enumerated().filter { selectedIndices.contains($0.offset) }.map(\.element)
        let rest = draftSongs.enumerated().filter { !selectedIndices.contains($0.offset) }.map(\.element)
        if toTop {
            draftSongs = selected + rest
            selectedIndices = Set(selected.indices)
        } else {
            draftSongs = rest + selected
            selectedIndices = Set(rest.count..<(rest.count + selected.count))
        }
    }
}

/// Bulk bar for the Edit Playlist sheet: move the selection as a block to the
/// top or bottom, or remove it. Same Liquid Glass treatment as
/// `BulkActionBar`; the bar only appears while a selection exists.
private struct PlaylistEditBulkBar: View {
    var selectedCount: Int
    var onMoveToTop: () -> Void
    var onMoveToBottom: () -> Void
    var onRemove: () -> Void

    var body: some View {
        LiquidGlassContainer {
            HStack(spacing: AppSpacing.sm) {
                Text("\(selectedCount) selected")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)

                Spacer()

                Button(action: onMoveToTop) {
                    Label("Top", systemImage: "arrow.up.to.line")
                        .lineLimit(1)
                }
                .liquidGlassButton(prominent: false)
                .disabled(selectedCount == 0)
                .accessibilityLabel("Move selected songs to top")

                Button(action: onMoveToBottom) {
                    Label("Bottom", systemImage: "arrow.down.to.line")
                        .lineLimit(1)
                }
                .liquidGlassButton(prominent: false)
                .disabled(selectedCount == 0)
                .accessibilityLabel("Move selected songs to bottom")

                Button(role: .destructive, action: onRemove) {
                    Label("Remove", systemImage: "trash")
                        .lineLimit(1)
                }
                .liquidGlassButton(prominent: false, tint: AppTheme.destructive)
                .disabled(selectedCount == 0)
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, AppSpacing.sm)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.bottom, AppSpacing.xs)
    }
}

struct LocalCollectionDetailView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library

    let title: String
    let subtitle: String
    let songs: [Song]

    @State private var searchText = ""

    private var visibleSongs: [Song] {
        guard !searchText.isEmpty else { return songs }
        return songs.filter {
            FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.artist, $0.albumName ?? ""])
        }
    }

    var body: some View {
        List {
            DetailHeader(
                cover: { Artwork(url: songs.first?.thumbnailUrl, size: Art.card, corner: AppRadius.md) },
                title: title,
                subtitle: subtitle,
                countText: songCount(songs.count),
                durationText: totalLengthText(songs),
                isExplicit: songs.contains { $0.isExplicit == true },
                showsDownload: true,
                allDownloaded: !songs.isEmpty && songs.allSatisfy { library.isDownloaded($0) },
                isEmpty: songs.isEmpty,
                onPlay: { player.play(songs) },
                onShuffle: { ShuffleModePresenter.shared.activate(for: player, songs: songs) },
                onDownload: { library.downloadAll(songs) }
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if songs.isEmpty {
                EmptyState(
                    systemImage: "music.note",
                    title: "No songs here",
                    message: "Songs in this collection will appear here."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if visibleSongs.isEmpty && !searchText.isEmpty && !songs.isEmpty {
                EmptyState(
                    systemImage: "magnifyingglass",
                    title: "No matching songs",
                    message: "Try a different title or artist."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            ForEach(visibleSongs.indexed) { entry in
                let index = entry.index
                let song = entry.song
                SongRow(song: song) {
                    player.play(visibleSongs, from: index)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomScrollClearance()
        .searchable(text: $searchText, prompt: Text("Search \(title)"))
        .playlistBackdrop(songs.first?.thumbnailUrl)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LocalPlaylistView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial
    @Environment(\.dismiss) private var dismiss

    let id: String
    @State private var confirmDelete = false
    @State private var isSelecting = false
    @State private var selectedIds: Set<String> = []
    @State private var searchText = ""

    private enum Sheet: Identifiable {
        case export
        case edit
        case bulkPicker
        case duplicates
        var id: String {
            switch self {
            case .export: return "export"
            case .edit: return "edit"
            case .bulkPicker: return "bulkPicker"
            case .duplicates: return "duplicates"
            }
        }
    }
    @State private var activeSheet: Sheet?

    var body: some View {
        Group {
            if let p = library.playlist(id) {
                let duplicates = library.duplicateTracks(in: id)
                let visibleSongs = filteredSongs(p.songs)
                List {
                    DetailHeader(
                        cover: { PlaylistCover(playlist: p, corner: AppRadius.md) },
                        title: p.name,
                        subtitle: p.description,
                        countText: songCount(p.songs.count),
                        durationText: totalLengthText(p.songs),
                        isExplicit: p.songs.contains { $0.isExplicit == true },
                        showsDownload: true,
                        allDownloaded: !p.songs.isEmpty && p.songs.allSatisfy { library.isDownloaded($0) },
                        isEmpty: p.songs.isEmpty,
                        onPlay: { player.play(p.songs) },
                        onShuffle: { ShuffleModePresenter.shared.activate(for: player, songs: p.songs) },
                        onDownload: { library.downloadPlaylist(p) },
                        onRemoveDownloads: { library.removeDownloads(forPlaylist: p.id, excluding: player.current.map { [$0.videoId] } ?? []) }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    if !duplicates.isEmpty {
                        Button {
                            activeSheet = .duplicates
                        } label: {
                            HStack(spacing: AppSpacing.xs) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.yellow)
                                Text("Duplicates found")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.primaryText)
                                Text("\(duplicates.count)")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.subtle)
                                Spacer()
                                Text("Review")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textAccent)
                                Image(systemName: "chevron.forward")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }

                    if visibleSongs.isEmpty && !searchText.isEmpty && !p.songs.isEmpty {
                        EmptyState(
                            systemImage: "magnifyingglass",
                            title: "No matching songs",
                            message: "Try a different title or artist."
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }

                    ForEach(visibleSongs.indexed) { entry in
                        let i = entry.index
                        let song = entry.song
                        SongRow(song: song, inPlaylist: id, isSelected: isSelecting ? selectedIds.contains(song.videoId) : nil) {
                            if isSelecting {
                                Haptics.selection()
                                if selectedIds.contains(song.videoId) {
                                    selectedIds.remove(song.videoId)
                                } else {
                                    selectedIds.insert(song.videoId)
                                }
                            } else {
                                player.play(visibleSongs, from: i)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    .onDelete { offsets in
                        library.remove(offsets.map { visibleSongs[$0].videoId }, from: id)
                    }
                    .onMove(perform: searchText.isEmpty ? { from, to in
                        var songs = p.songs
                        songs.move(fromOffsets: from, toOffset: to)
                        library.reorder(id, songs)
                    } : nil)

                    if !p.songs.isEmpty {
                        PlaylistExpansionSection(playlistId: id)
                    }

                    if p.songs.isEmpty {
                        EmptyState(
                            systemImage: "music.note",
                            title: "Playlist is empty",
                            message: "Add songs from any song's menu: Add to playlist."
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .bottomScrollClearance()
                .searchable(text: $searchText, prompt: Text("Search \(p.name)"))
                .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Button {
                            isSelecting.toggle()
                            if !isSelecting { selectedIds.removeAll() }
                        } label: {
                            Image(systemName: isSelecting ? "checkmark" : "checkmark.circle")
                        }
                        .accessibilityLabel(isSelecting ? "Done selecting" : "Select songs")
                        Menu {
                            Button {
                                activeSheet = .edit
                            } label: {
                                Label("Edit Playlist", systemImage: "pencil")
                            }
                            Button {
                                library.duplicatePlaylist(id)
                                Haptics.notification(.success)
                            } label: {
                                Label("Duplicate Playlist", systemImage: "doc.on.doc")
                            }
                            Button {
                                activeSheet = .export
                            } label: {
                                Label("Export…", systemImage: "square.and.arrow.up")
                            }
                            Section("Social") {
                                Button {
                                    Task {
                                        if let shared = try? await socialCenter.ecosystem.playlistSharingService.shareLocalPlaylist(localPlaylistId: id),
                                           let url = socialCenter.ecosystem.playlistSharingService.universalLink(for: shared) {
                                            UIPasteboard.general.url = url
                                            Haptics.notification(.success)
                                        }
                                    }
                                } label: {
                                    Label("Share Playlist Link", systemImage: "link")
                                }
                                Button {
                                    Task {
                                        let options = SharedPlaylistSessionOptions(name: p.name)
                                        let tracks = p.songs.map { $0.toSocialTrackRef() }
                                        if let session = try? await socialCenter.ecosystem.sharedPlaylistService.createSession(
                                            options: options,
                                            initialTrack: tracks.first,
                                            initialQueue: Array(tracks.dropFirst())
                                        ) {
                                            openSocial?(.sharedPlaylistSession(id: session.id))
                                        } else {
                                            openSocial?(.sharedPlaylists)
                                        }
                                    }
                                } label: {
                                    Label("Start Shared Playlists", systemImage: "waveform.badge.plus")
                                }
                                Button {
                                    Task {
                                        if let collab = try? await socialCenter.ecosystem.collaborativePlaylistService.convertLocalPlaylist(localPlaylistId: id) {
                                            openSocial?(.collaborativePlaylist(id: collab.id))
                                        } else {
                                            openSocial?(.collaborativePlaylists)
                                        }
                                    }
                                } label: {
                                    Label("Make Collaborative", systemImage: "rectangle.stack.badge.person.crop")
                                }
                                Button {
                                    openSocial?(.messages)
                                } label: {
                                    Label("Send in Messages", systemImage: "bubble.left.and.bubble.right")
                                }
                                Button {
                                    openSocial?(.musicDrop)
                                } label: {
                                    Label("Music Drop", systemImage: "dot.radiowaves.left.and.right")
                                }
                                Button {
                                    openSocial?(.blend)
                                } label: {
                                    Label("Create Blend", systemImage: "circle.lefthalf.filled.righthalf.striped.horizontal")
                                }
                            }
                            if !library.folders.isEmpty {
                                Menu("Move to Folder") {
                                    if p.folderId != nil {
                                        Button("Remove from Folder") {
                                            library.movePlaylist(id, toFolder: nil)
                                        }
                                    }
                                    ForEach(library.folders) { folder in
                                        Button(folder.name) {
                                            library.movePlaylist(id, toFolder: folder.id)
                                        }
                                    }
                                }
                            }
                            Button(role: .destructive) {
                                confirmDelete = true
                            } label: {
                                Label("Delete Playlist", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("Playlist options")
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if isSelecting {
                        BulkActionBar(selectedCount: selectedIds.count) {
                            activeSheet = .bulkPicker
                        } onRemove: {
                            library.remove(selectedIds, from: id)
                            selectedIds.removeAll()
                            isSelecting = false
                        }
                    }
                }
            } else {
                EmptyState(
                    systemImage: "music.note.list",
                    title: "Playlist deleted",
                    message: "This playlist is no longer in your library."
                )
            }
        }
        .playlistBackdrop(library.playlist(id).flatMap(Self.backdropArtwork))
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .export:
                NavigationStack {
                    TransferExportView(preselected: [id], showsDoneButton: true)
                }
            case .edit:
                if let p = library.playlist(id) {
                    PlaylistEditSheet(playlist: p)
                }
            case .bulkPicker:
                if let p = library.playlist(id) {
                    BulkPlaylistPicker(songs: p.songs.filter { selectedIds.contains($0.videoId) }) {
                        isSelecting = false
                        selectedIds.removeAll()
                    }
                }
            case .duplicates:
                LibraryDuplicatesSheet()
            }
        }
        .confirmationDialog("Delete this playlist?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                library.deletePlaylist(id)
                dismiss()
            }
        }
    }

    private func filteredSongs(_ songs: [Song]) -> [Song] {
        guard !searchText.isEmpty else { return songs }
        return songs.filter {
            FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.artist, $0.albumName ?? ""])
        }
    }

    private static func backdropArtwork(_ playlist: LocalPlaylist) -> String? {
        Library.customArtworkURL(for: playlist)?.absoluteString ?? playlist.covers.first
    }

}

struct AutomaticCollectionDetailView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    let collection: AutomaticCollection

    @State private var searchText = ""

    private var visibleSongs: [Song] {
        guard !searchText.isEmpty else { return collection.songs }
        return collection.songs.filter {
            FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.artist, $0.albumName ?? ""])
        }
    }

    var body: some View {
        List {
            DetailHeader(
                cover: { Artwork(url: collection.songs.first?.thumbnailUrl, size: Art.card, corner: AppRadius.md) },
                title: collection.title,
                subtitle: collection.subtitle,
                countText: songCount(collection.songs.count),
                durationText: totalLengthText(collection.songs),
                isExplicit: collection.songs.contains { $0.isExplicit == true },
                showsDownload: true,
                allDownloaded: !collection.songs.isEmpty && collection.songs.allSatisfy { library.isDownloaded($0) },
                isEmpty: collection.songs.isEmpty,
                onPlay: { player.play(collection.songs) },
                onShuffle: { ShuffleModePresenter.shared.activate(for: player, songs: collection.songs) },
                onDownload: { library.downloadAll(collection.songs, batchTitle: collection.title) }
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if visibleSongs.isEmpty && !searchText.isEmpty && !collection.songs.isEmpty {
                EmptyState(
                    systemImage: "magnifyingglass",
                    title: "No matching songs",
                    message: "Try a different title or artist."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if collection.songs.isEmpty {
                EmptyState(
                    systemImage: "music.note",
                    title: "No songs here",
                    message: "Songs in this collection will appear here."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            ForEach(visibleSongs.indexed) { entry in
                let index = entry.index
                let song = entry.song
                SongRow(song: song) { player.play(visibleSongs, from: index) }
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomScrollClearance()
        .searchable(text: $searchText, prompt: Text("Search \(collection.title)"))
        .playlistBackdrop(collection.songs.first?.thumbnailUrl)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BulkPlaylistPicker: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    let songs: [Song]
    let onComplete: () -> Void
    @State private var showNew = false

    var body: some View {
        NavigationStack {
            List {
                Button {
                    showNew = true
                } label: {
                    Label("New Playlist", systemImage: "plus")
                }

                ForEach(library.playlists) { playlist in
                    Button {
                        // One write + one refresh for the whole selection, not
                        // one write per song.
                        library.add(songs, to: playlist.id)
                        Haptics.notification(.success)
                        onComplete()
                        dismiss()
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            PlaylistCover(playlist: playlist).frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                                Text(songCount(playlist.songs.count)).font(.caption).foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add \(songCount(songs.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showNew) {
                CreatePlaylistView(initialSongs: songs) { _ in
                    Haptics.notification(.success)
                    onComplete()
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct LibraryBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct TrackMetadataEditor: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    let videoId: String

    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var genre = ""
    @State private var year = ""
    @State private var newArtwork: Data?
    @State private var removeArtwork = false
    @State private var photoItem: PhotosPickerItem?
    @State private var importingImage = false
    @State private var errorMessage: String?
    @State private var loaded = false

    private var track: Song? { library.importedTracks.first { $0.videoId == videoId } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        artworkPreview
                            .frame(width: 140, height: 140)
                            .accessibilityLabel("Cover artwork")
                        Spacer()
                    }
                    .listRowBackground(Color.clear)

                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Choose from Photos", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        importingImage = true
                    } label: {
                        Label("Choose from Files", systemImage: "folder")
                    }
                    if newArtwork != nil || (!removeArtwork && track?.thumbnailUrl != nil) {
                        Button(role: .destructive) {
                            newArtwork = nil
                            removeArtwork = true
                        } label: {
                            Label("Remove Artwork", systemImage: "trash")
                        }
                    }
                } header: {
                    Text("Artwork")
                }

                Section {
                    TextField("Title", text: $title)
                    TextField("Artist", text: $artist)
                    TextField("Album", text: $album)
                    TextField("Genre", text: $genre)
                    TextField("Year", text: $year)
                        .keyboardType(.numberPad)
                } header: {
                    Text("Details")
                } footer: {
                    Text("Changes apply everywhere this track appears in your library. The audio file isn't modified.")
                }
            }
            .navigationTitle("Edit Info")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || track == nil)
                }
            }
            .onAppear(perform: loadIfNeeded)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    do {
                        if let data = try await item.loadTransferable(type: Data.self) {
                            setArtwork(data)
                        }
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            .fileImporter(isPresented: $importingImage, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
                switch result {
                case let .success(urls):
                    guard let url = urls.first else { return }
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    do { setArtwork(try Data(contentsOf: url)) } catch { errorMessage = error.localizedDescription }
                case let .failure(error):
                    errorMessage = error.localizedDescription
                }
            }
            .alert("Couldn't Update Track", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    @ViewBuilder
    private var artworkPreview: some View {
        if let newArtwork, let image = UIImage(data: newArtwork) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
        } else {
            Artwork(url: removeArtwork ? nil : track?.thumbnailUrl, size: Art.card, corner: AppRadius.md)
        }
    }

    private func loadIfNeeded() {
        guard !loaded, let track else { return }
        loaded = true
        title = track.title
        artist = track.artist
        album = track.albumName ?? ""
        genre = track.genre ?? ""
        year = track.releaseYear.map(String.init) ?? ""
    }

    private func setArtwork(_ data: Data) {
        guard let normalized = normalizedCoverJPEG(data) else {
            errorMessage = String(localized: "The selected file isn't an image.")
            return
        }
        newArtwork = normalized
        removeArtwork = false
    }

    private func save() {
        do {
            try library.updateImportedTrack(
                videoId,
                title: title,
                artist: artist,
                album: album,
                genre: genre,
                releaseYear: Int(year.trimmingCharacters(in: .whitespaces)),
                artworkData: newArtwork,
                removeArtwork: removeArtwork
            )
            Haptics.notification(.success)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct PlaylistArtworkMenu: View {
    @EnvironmentObject private var library: Library
    @Environment(\.supportsImagePlayground) private var supportsImagePlayground
    let playlist: LocalPlaylist

    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotos = false
    @State private var importingImage = false
    @State private var showCamera = false
    @State private var showArtworkCustomizer = false
    @State private var showImagePlayground = false
    @State private var errorMessage: String?

    var body: some View {
        Menu {
            Button {
                showPhotos = true
            } label: {
                Label("Choose from Photos", systemImage: "photo.on.rectangle")
            }
            Button {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    showCamera = true
                } else {
                    errorMessage = String(localized: "Camera is not available on this device.")
                }
            } label: {
                Label("Take Photo", systemImage: "camera")
            }
            Button {
                showArtworkCustomizer = true
            } label: {
                Label("Customize Artwork", systemImage: "paintbrush.pointed")
            }
            if supportsImagePlayground {
                Button {
                    showImagePlayground = true
                } label: {
                    Label("Create with Image Playground", systemImage: "apple.intelligence")
                }
            }
            Button {
                importingImage = true
            } label: {
                Label("Choose from Files", systemImage: "folder")
            }
            if playlist.customArtworkPath != nil {
                Button(role: .destructive) {
                    try? library.setPlaylistArtwork(playlist.id, imageData: nil)
                } label: {
                    Label("Use Automatic Cover", systemImage: "square.grid.2x2")
                }
            }
        } label: {
            Label("Change Cover", systemImage: "photo")
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .sheet(isPresented: $showCamera) {
            CameraImagePicker { image in
                if let data = image.jpegData(compressionQuality: 0.9) { apply(data) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showArtworkCustomizer) {
            ArtworkCustomizerView { image in
                if let data = image.jpegData(compressionQuality: 0.9) { apply(data) }
            }
        }
        .imagePlaygroundSheet(isPresented: $showImagePlayground) { url in
            if let data = try? Data(contentsOf: url) { apply(data) }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self) { apply(data) }
                } catch {
                    errorMessage = error.localizedDescription
                }
                photoItem = nil
            }
        }
        .fileImporter(isPresented: $importingImage, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first else { return }
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                do { apply(try Data(contentsOf: url)) } catch { errorMessage = error.localizedDescription }
            case let .failure(error):
                errorMessage = error.localizedDescription
            }
        }
        .alert("Couldn't Change Cover", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func apply(_ data: Data) {
        guard let normalized = normalizedCoverJPEG(data) else {
            errorMessage = String(localized: "The selected file isn't an image.")
            return
        }
        do {
            try library.setPlaylistArtwork(playlist.id, imageData: normalized)
            Haptics.notification(.success)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct LibraryDuplicatesSheet: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let groups = library.duplicateSongGroups
        NavigationStack {
            List {
                if groups.isEmpty {
                    EmptyState(
                        systemImage: "checkmark.seal",
                        title: "No duplicates found",
                        message: "Every song in your library appears only once."
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(groups, id: \.first?.videoId) { group in
                        Section {
                            ForEach(group, id: \.videoId) { song in
                                SongRow(song: song) { player.play(group, from: group.firstIndex(of: song) ?? 0) }
                                    .swipeActions {
                                        removalButtons(for: song)
                                    }
                                    .contextMenu {
                                        removalButtons(for: song)
                                    }
                            }
                        } header: {
                            Text(group.first.map { "\($0.title) — \($0.artist)" } ?? "")
                        } footer: {
                            Text(sourceSummary(group))
                        }
                    }
                }
            }
            .navigationTitle("Duplicates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func removalButtons(for song: Song) -> some View {
        if song.isLocalTrack, library.importedTracks.contains(where: { $0.videoId == song.videoId }) {
            Button(role: .destructive) { library.removeImportedTrack(song.videoId) } label: {
                Label("Delete Imported File", systemImage: "trash")
            }
        }
        if library.isDownloaded(song) {
            Button(role: .destructive) { library.removeDownload(song.videoId) } label: {
                Label("Remove Download", systemImage: "arrow.down.circle.dotted")
            }
        }
        if library.isLiked(song) {
            Button(role: .destructive) { library.toggleLike(song) } label: {
                Label("Remove from Liked", systemImage: "heart.slash")
            }
            .tint(AppTheme.destructive)
        }
        ForEach(library.playlists.filter { $0.songs.contains { $0.videoId == song.videoId } }) { playlist in
            Button(role: .destructive) { library.remove(song.videoId, from: playlist.id) } label: {
                Label("Remove from \(playlist.name)", systemImage: "minus.circle")
            }
            .tint(AppTheme.destructive)
        }
    }

    private func sourceSummary(_ group: [Song]) -> String {
        group.map { song -> String in
            if song.isLocalTrack { return String(localized: "Imported") }
            if library.isDownloaded(song) { return String(localized: "Downloaded") }
            if library.isLiked(song) { return String(localized: "Liked") }
            return String(localized: "Streaming")
        }
        .joined(separator: " • ")
    }
}

struct LibraryStorageSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var cleaned = false
    @State private var confirmCleanup = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Downloads", bytes: library.downloadedBytes, detail: songCount(library.downloads.count))
                    row("Imported Music", bytes: library.importedBytes, detail: songCount(library.importedTracks.count))
                    row("Playlist Covers", bytes: library.playlistArtworkBytes, detail: nil)
                } header: {
                    Text("On This Device")
                } footer: {
                    Text("Total: \(ByteCountFormatter.string(fromByteCount: library.storageUsageBytes, countStyle: .file))")
                }

                Section {
                    Button(role: .destructive) {
                        confirmCleanup = true
                    } label: {
                        Label("Remove Orphaned Files", systemImage: "trash")
                    }
                    if !library.downloads.isEmpty {
                        Button(role: .destructive) {
                            library.removeDownloads(library.downloads.map(\.song.videoId))
                        } label: {
                            Label("Remove All Downloads", systemImage: "trash")
                        }
                    }
                } footer: {
                    if cleaned {
                        Text("Files no longer referenced by your library were removed.")
                    }
                }
            }
            .navigationTitle("Storage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Remove orphaned files?", isPresented: $confirmCleanup, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    library.cleanupStorage()
                    Haptics.notification(.success)
                    cleaned = true
                }
            } message: {
                Text("Files no longer referenced by your library will be removed.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: LocalizedStringKey, bytes: Int64, detail: String?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(AppTheme.subtle)
                }
            }
            Spacer()
            Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                .monospacedDigit()
                .foregroundStyle(AppTheme.subtle)
        }
        .accessibilityElement(children: .combine)
    }
}


struct LikedSongsView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library

    private var songs: [Song] { library.liked }

    var body: some View {
        let songs = self.songs
        List {
            DetailHeader(
                cover: {
                    ZStack {
                        LinearGradient(colors: [AppTheme.accent, AppTheme.accent.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "heart.fill")
                            .font(.system(size: 72, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                },
                title: "Liked Songs",
                subtitle: "Songs you have liked",
                countText: songCount(songs.count),
                durationText: Self.duration(of: songs),
                showsDownload: false,
                isEmpty: songs.isEmpty,
                onPlay: { player.play(songs) },
                onShuffle: { ShuffleModePresenter.shared.activate(for: player, songs: songs) }
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if songs.isEmpty {
                EmptyState(
                    systemImage: "heart",
                    title: "No liked songs yet",
                    message: "Choose Favorite in a song's menu to add it here."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(songs.indexed) { entry in
                    SongRow(song: entry.song) {
                        player.play(songs, from: entry.index)
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomScrollClearance()
        .artworkBackdrop(songs.first?.thumbnailUrl)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func duration(of songs: [Song]) -> String {
        let total = songs.reduce(Int64(0)) { $0 + $1.durationMs }
        return total > 0 ? formatTime(Double(total) / 1_000) : ""
    }
}

/// Header card that sets the themed sections (Liked Songs, Downloads,
/// Statistics) apart from the plain list tabs.
private struct LibraryTabBanner: View {
    let title: LocalizedStringKey
    let subtitle: String
    let systemImage: String
    let colors: [Color]

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.sm)
        .background(
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous)
        )
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, AppSpacing.xs)
        .padding(.bottom, AppSpacing.xxs)
    }
}
