import SwiftUI

/// Pages reachable from the main watch app. Value-based, registered once here.
enum LWPage: String, Hashable, CaseIterable, Identifiable {
    case search
    case queue
    case lyrics
    case dj
    case radio
    case downloads
    case devices
    case watchFaces
    case watchFace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: return "Search"
        case .queue: return "Queue"
        case .lyrics: return "Lyrics"
        case .dj: return "DJ"
        case .radio: return "Radio"
        case .downloads: return "Downloads"
        case .devices: return "Devices"
        case .watchFaces: return "Watch Faces"
        case .watchFace: return "Watch Face"
        }
    }

    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .queue: return "list.bullet"
        case .lyrics: return "quote.bubble"
        case .dj: return "waveform"
        case .radio: return "dot.radiowaves.left.and.right"
        case .downloads: return "arrow.down.circle"
        case .devices: return "iphone"
        case .watchFaces: return "paintpalette.fill"
        case .watchFace: return "applewatch"
        }
    }
}

/// The main watch experience: a native vertical page tab view with Home, Now
/// Playing, Library and a menu. One NavigationStack sits at the root so every
/// pushed page is value based.
struct LWMainView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @State private var path = NavigationPath()
    @State private var selectedTab = 0

    var body: some View {
        NavigationStack(path: $path) {
            pagedTabs
                .navigationDestination(for: LWPage.self) { page in
                    LWPageView(page: page)
                }
                .navigationDestination(for: LWLibraryDestination.self) { destination in
                    LWLibraryDestinationView(destination: destination)
                }
        }
    }

    @ViewBuilder
    private var pagedTabs: some View {
        let tabs = TabView(selection: $selectedTab) {
            LWHomeView().tag(0)
            LWNowPlayingView().tag(1)
            LWLibraryView().tag(2)
            LWMenuView().tag(3)
        }
        .onReceive(NotificationCenter.default.publisher(for: .lwNowPlayingBack)) { _ in
            selectedTab = 0
        }
        .onReceive(NotificationCenter.default.publisher(for: .lwOpenWatchDestination)) { _ in
            openPendingWidgetDestination()
        }
        .onReceive(NotificationCenter.default.publisher(for: .wfkOpenWatchFaceDestination)) { _ in
            openWatchFaceRoute()
        }
        .onAppear {
            openPendingWidgetDestination()
            openWatchFaceRoute()
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            // Simulator validation hook: open the Now Playing page so the
            // playback progress can be recorded.
            if args.contains("-WSEOpenNowPlaying") {
                selectedTab = 1
            }
            if args.contains("-WSEOpenSearch") {
                path.append(LWPage.search)
            }
            if args.contains("-WSEOpenLibrary") {
                selectedTab = 2
            }
            if args.contains("-WSEOpenPlaylistDetail") {
                selectedTab = 2
                Task { @MainActor in
                    for _ in 0..<30 {
                        if !app.library.playlists.isEmpty { break }
                        try? await Task.sleep(for: .seconds(1))
                    }
                    if let first = app.library.playlists.first {
                        path.append(LWLibraryDestination.playlist(id: first.id))
                    }
                }
            }
            if args.contains("-WSEOpenPlaylists") {
                selectedTab = 2
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    path.append(LWLibraryDestination.playlists)
                }
            }
            if let index = args.firstIndex(of: "-WSECreatePlaylistDemo"), index + 1 < args.count {
                let name = args[index + 1]
                Task { @MainActor in
                    for _ in 0..<30 {
                        if !app.library.tracks.isEmpty { break }
                        try? await Task.sleep(for: .seconds(1))
                    }
                    let ids = app.library.tracks.prefix(3).map(\.track.id)
                    guard !ids.isEmpty else { return }
                    let id = app.createPlaylist(name: name, songIDs: Array(ids))
                    NSLog("WSE_TESTKIT playlistCreated id=%@ count=%d", id, ids.count)
                    try? await Task.sleep(for: .seconds(1))
                    selectedTab = 2
                    path.append(LWLibraryDestination.playlists)
                }
            }
            #endif
        }
        Group {
            if #available(watchOS 10.0, *) {
                tabs.tabViewStyle(.verticalPage)
            } else {
                tabs.tabViewStyle(.page)
            }
        }
        // Keeps the vertical page indicator readable over bright artwork.
        .overlay(alignment: .trailing) {
            LinearGradient(
                colors: [.clear, .black.opacity(0.16), .black.opacity(0.34)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 26)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Opens a screen requested by a watch-face complication or control.
    private func openPendingWidgetDestination() {
        guard let destination = app.takePendingWidgetDestination() else { return }
        path = NavigationPath()
        switch destination {
        case .nowPlaying:
            selectedTab = 1
        case .library:
            selectedTab = 2
        case .search:
            selectedTab = 0
            path.append(LWPage.search)
        case .downloads:
            path.append(LWPage.downloads)
        case .queue:
            path.append(LWPage.queue)
        case .dj:
            path.append(LWPage.dj)
        case .lyrics:
            path.append(LWPage.lyrics)
        case .favorites:
            selectedTab = 2
            path.append(LWLibraryDestination.favourites)
        case .recent:
            selectedTab = 2
            path.append(LWLibraryDestination.recent)
        case .radio:
            path.append(LWPage.radio)
        case .devices:
            path.append(LWPage.devices)
        }
    }

    /// Opens a Create Watch Face destination requested by a complication or
    /// deep link. Blocked while the feature is off.
    private func openWatchFaceRoute() {
        guard WFKWatchIntegration.shared.isFeatureEnabled else { return }
        guard let route = WFKWatchIntegration.shared.takePendingRoute() else { return }
        path = NavigationPath()
        switch route {
        case .radio:
            path.append(LWPage.radio)
        default:
            path.append(LWPage.watchFace)
        }
    }
}

/// Library destinations registered at the root so paths work from any tab.
struct LWLibraryDestinationView: View {
    let destination: LWLibraryDestination

    var body: some View {
        switch destination {
        case .playlists:
            LWPlaylistsView()
        case .albums:
            LWAlbumsView()
        case .artists:
            LWArtistsView()
        case .songs:
            LWSongsView()
        case .favourites:
            LWFavoriteSongsView()
        case .recent:
            LWRecentlyPlayedView()
        case .playlist(let id):
            LWPlaylistDetailView(id: id)
        case .album(let name, let artist):
            LWAlbumDetailView(album: name, artist: artist)
        case .artist(let name):
            LWArtistDetailView(artist: name)
        }
    }
}

/// Builds the zero-argument feature views. Kept in one place so the root has a
/// single destination registry.
struct LWPageView: View {
    let page: LWPage

    var body: some View {
        switch page {
        case .search: LWSearchView()
        case .queue: LWQueueView()
        case .lyrics: LWLyricsView()
        case .dj: LWDJView()
        case .radio: LWRadioView()
        case .downloads: LWDownloadsView()
        case .devices: LWDevicesView()
        case .watchFaces: LWWatchFacesView()
        case .watchFace: WFKWatchFaceModeView()
        }
    }
}

/// A clean grid of every page that does not get its own tab.
struct LWMenuView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @EnvironmentObject private var connection: LWConnectionStateStore
    @ObservedObject private var watchFace = WFKWatchIntegration.shared

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(LWPage.allCases.filter { $0 != .watchFace || watchFace.isFeatureEnabled }) { page in
                        NavigationLink(value: page) {
                            LWMenuTile(page: page)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 5) {
                    Image(systemName: connection.statusSymbol)
                        .font(.caption2)
                        .foregroundStyle(app.isReachable ? .green : .secondary)
                    Text(app.isPaired ? connection.statusText : "Not set up yet")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 6)
        }
        .navigationTitle("Listenify")
    }
}

private struct LWMenuTile: View {
    let page: LWPage

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: page.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LWPalette.accent)
            Text(page.title)
                .font(.system(.caption2, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LWPalette.card)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(page.title)
    }
}
