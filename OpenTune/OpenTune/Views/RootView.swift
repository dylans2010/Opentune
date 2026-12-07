import OpenTuneCore
import OpenShare
import SwiftUI
import UIKit

enum AppTab: String, CaseIterable, Identifiable {
    case home
    case search
    case library

    var id: String { rawValue }

    static let primary: [AppTab] = [.home, .search, .library]

    var title: String {
        switch self {
        case .home: return "Home"
        case .search: return "Search"
        case .library: return "Your Library"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "books.vertical.fill"
        }
    }
}

private enum RootSheet: Identifiable {
    case radio(RadioStation)
    case playlist(id: String)
    case transfer(OpenShareCenter.Presentation)
    case onboarding
    case pairing(requestID: String)

    var id: String {
        switch self {
        case .radio(let station): return "radio-\(station.id)"
        case .playlist(let id): return "playlist-\(id)"
        case .transfer(let presentation): return "transfer-\(presentation.id.uuidString)"
        case .onboarding: return "onboarding"
        case .pairing(let requestID): return "pairing-\(requestID)"
        }
    }
}

struct RootView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var openShare: OpenShareCenter
    @EnvironmentObject private var localSync: LocalSyncManager
    @AppStorage("transfer.onboardingShown") private var transferOnboardingShown = false
    @AppStorage("general.restoreSession") private var restoreSession = true
    @AppStorage("appearance.colorScheme") private var colorSchemeSetting = "system"
    @AppStorage(AppearanceStore.showTabLabelsKey) private var showTabLabels = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedTab: AppTab
    @State private var searchFocusToken = 0
    @State private var didRestoreSession = false
    @State private var activeSheet: RootSheet?
    /// Whether the player is up. Only `cover` is read here, so the
    /// transition's per-frame progress never re-evaluates this view.
    private var playerCover: PlayerTransitionCoordinator.Cover? {
        PlayerTransitionCoordinator.shared.cover
    }
    @State private var showsOnboarding = !OnLaunchBoardState.hasSeenOnboarding
    @State private var connection = ConnectionStatusMonitor.shared

    private var activeSheetID: String? { activeSheet?.id }

    private var rootSheetPresentation: Binding<RootSheet?> {
        Binding(
            get: { playerCover == nil ? activeSheet : nil },
            set: { value in
                if playerCover == nil { activeSheet = value }
            }
        )
    }

    private var playerPairingPresentation: Binding<RootSheet?> {
        Binding(
            get: { isPairingSheet(activeSheet) ? activeSheet : nil },
            set: { value in
                if isPairingSheet(activeSheet) { activeSheet = value }
            }
        )
    }

    init() {
        let raw = UserDefaults.standard.string(forKey: "general.startupTab") ?? AppTab.home.rawValue
        let saved = AppTab(rawValue: raw) ?? .home
        let initial = AppTab.primary.contains(saved) ? saved : .home
        _selectedTab = State(initialValue: initial)
    }

    var body: some View {
        rootPresentedContent
        .animation(.snappy(duration: 0.28), value: connection.phase)
        .offlinePlaybackAlert(player: player)
            .background(AppTheme.background.ignoresSafeArea())
            .background {
                HardwareKeyboardBridge(
                    onTogglePlay: { player.toggle() },
                    onNextTrack: { player.next() },
                    onPreviousTrack: { player.previous() },
                    onFocusSearch: { focusSearch() }
                )
                .frame(width: 0, height: 0)
            }
            .background {
                NowPlayingActivityBridge()
            }
            .preferredColorScheme(resolvedColorScheme)
            .onReceive(NotificationCenter.default.publisher(for: .openTuneShowNowPlaying)) { _ in
                openPlayer(.nowPlaying)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneShowLyrics)) { _ in
                openPlayer(.lyrics)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneOpenPlaylist)) { note in
                guard let id = note.userInfo?["playlistId"] as? String else { return }
                activeSheet = .playlist(id: id)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneOpenTransfer)) { _ in
                openShare.present()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneOpenOnboarding)) { _ in
                activeSheet = nil
                PlayerTransitionCoordinator.shared.dismissImmediately()
                showsOnboarding = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneFocusSearch)) { note in
                focusSearch(query: note.userInfo?["query"] as? String)
            }
            .task {
                connection.start()
                SongColorAccent.shared.start(with: player)
                await performInitialSetup()
            }
    }

    private func openPlayer(_ cover: PlayerTransitionCoordinator.Cover) {
        PlayerTransitionCoordinator.shared.open(cover)
    }

    private var rootPresentedContent: some View {
        OnLaunchBoard(isPresented: $showsOnboarding) {
            tabContent
        }
        // One root setting for the whole app: no system top scroll edge blur in
        // any tab, pushed destination, sheet or full-screen cover.
        .openTuneScrollEdgeEffects()
        .motionArtworkCovered(showsOnboarding || activeSheet != nil || playerCover != nil)
        .sheet(item: rootSheetPresentation) { sheet in rootSheet(sheet) }
        .shuffleModeSheet(suppressed: playerCover != nil)
        // The player is an overlay inside this window, not a modal cover, so
        // the selected tab, its navigation stack and its scroll position keep
        // rendering (and stay alive) underneath while the player shrinks into
        // the Mini Player.
        .overlay { PlayerPresentationHost() }
        // Sheets the player itself hosts still come from the root, so a paired
        // device or a route opened from the player presents above it.
        .sheet(item: playerPairingPresentation) { sheet in rootSheet(sheet) }
        .onChange(of: openShare.presentation?.id) { _, newID in
            if newID != nil, let presentation = openShare.presentation {
                guard activeSheet == nil || isPairingSheet(activeSheet) == false else { return }
                activeSheet = .transfer(presentation)
            }
        }
        // Pairing is a window-level concern, not a Device Sync screen
        // concern. Observe the session list at the app root so a request
        // presents over Home, Search, Library, the player, or any other
        // sheet, and so one that arrived before RootView appeared is not
        // lost. Incoming requests outrank outgoing ones.
        .onReceive(localSync.$pairingSessions) { sessions in
            presentActivePairingRequest(in: sessions)
        }
        .onChange(of: activeSheetID) { oldID, _ in
            if oldID?.hasPrefix("transfer-") == true {
                openShare.presentation = nil
            }
        }
        .onChange(of: selectedTab) { _, _ in
            Haptics.selection()
        }
        .safeAreaInset(edge: .bottom) {
            if connection.showsStatus {
                HStack {
                    Spacer()
                    ConnectionStatusAlert(phase: connection.phase)
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    Spacer()
                }
                .padding(.top, 4)
            }
        }
    }

    private var tabContent: some View {
        // Genuine native navigation: a system TabView replaces the custom
        // Liquid Glass capsule + separate circular Library control. The
        // system owns the tab bar, selection animation, safe-area reserve
        // and (on regular size class) the sidebar; per-tab navigation
        // state lives in each tab's own RoutedStack, kept alive by the tab
        // bar controller once visited.
        TabView(selection: $selectedTab) {
            Tab(value: AppTab.home) {
                RoutedStack { HomeView() }
            } label: {
                OpenTuneTabLabel(tab: .home, showsTitle: showTabLabels)
            }
            Tab(value: AppTab.search) {
                RoutedStack {
                    SearchView(focusToken: searchFocusToken, isActive: selectedTab == .search)
                }
            } label: {
                OpenTuneTabLabel(tab: .search, showsTitle: showTabLabels)
            }
            Tab(value: AppTab.library) {
                RoutedStack { LibraryView() }
            } label: {
                OpenTuneTabLabel(tab: .library, showsTitle: showTabLabels)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewBottomAccessory {
            FloatingMiniPlayer(
                openPlayer: { openPlayer(.nowPlaying) },
                openRadio: { station in activeSheet = .radio(station) },
                isHidden: playerCover != nil
            )
        }
        // The bar keeps its full size. `.onScrollDown` collapsed the tab bar
        // on scroll and pulled the accessory down with it, which is what made
        // the mini player cover the tab labels. It must never shrink.
        .tabBarMinimizeBehavior(.never)
        .tint(AppTheme.accent)
        .background {
            TabBarTitleBridge(showsTitle: showTabLabels)
                .frame(width: 0, height: 0)
        }
    }

    private func performInitialSetup() async {
        // Repair a library that ended up with the same playlist more than
        // once (sync could insert a second copy of a playlist another device
        // had already created). Always runs on app start; cheap when clean.
        library.hasMultipleSamePlaylists()
        await NetworkMonitor.shared.start()
        if !transferOnboardingShown {
            transferOnboardingShown = true
            if !showsOnboarding && library.playlists.isEmpty && library.liked.isEmpty && openShare.presentation == nil {
                activeSheet = .onboarding
            }
        }
        if !didRestoreSession {
            didRestoreSession = true
            if restoreSession && player.current == nil {
                player.restoreSession()
            }
        }
    }

    @ViewBuilder
    private func rootSheet(_ sheet: RootSheet) -> some View {
        switch sheet {
        case .radio(let station):
            NavigationStack {
                RadioNowPlayingView(station: station)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { activeSheet = nil }
                        }
                    }
            }
            .presentationDragIndicator(.visible)
        case .playlist(let id):
            RoutedStack {
                LocalPlaylistView(id: id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { activeSheet = nil }
                        }
                    }
            }
            .presentationDragIndicator(.visible)
        case .transfer(let presentation):
            OpenShareTransferView(configuration: openShare.configuration, source: presentation.source)
                .openTuneScrollEdgeEffects()
                .presentationDragIndicator(.visible)
        case .onboarding:
            TransferOnboardingSheet {
                activeSheet = nil
                openShare.present()
            }
            .openTuneScrollEdgeEffects()
            .presentationDragIndicator(.visible)
        case .pairing(let requestID):
            DevicePairRequestView(requestID: requestID)
                .environmentObject(localSync)
        }
    }

    private func isPairingSheet(_ sheet: RootSheet?) -> Bool {
        if case .pairing = sheet { return true }
        return false
    }

    /// Keeps exactly one global pairing sheet alive for the request that
    /// currently needs attention. A terminal result stays until the user
    /// closes it; a newer request replaces it.
    private func presentActivePairingRequest(in sessions: [PairingSession]) {
        let pending = sessions.first {
            $0.direction == .incoming && !$0.state.isTerminal
        } ?? sessions.first {
            $0.direction == .outgoing && !$0.state.isTerminal
        }
        guard let pending else { return }
        if case .pairing(let shown)? = activeSheet, shown == pending.id {
            return
        }
        activeSheet = .pairing(requestID: pending.id)
    }

    /// Switches to the Search destination and asks it to focus its field.
    /// SearchView observes `searchFocusToken` and focuses only when it is the
    /// selected destination, so Cmd-F / deep links work even when Search has
    /// never been mounted. A presented sheet is dismissed first (with the
    /// same delay the old full-screen search used) so the keyboard does not
    /// appear underneath it.
    private func focusSearch(query: String? = nil) {
        if let query { PendingSearchQuery.set(query) }
        if activeSheet != nil {
            activeSheet = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                selectedTab = .search
                searchFocusToken += 1
            }
        } else {
            selectedTab = .search
            searchFocusToken += 1
        }
    }

    private var resolvedColorScheme: ColorScheme? {
        switch colorSchemeSetting {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

/// A native tab item label. With titles on, SwiftUI draws the icon and text as
/// the system tab bar does. With titles off, only the icon is drawn, but the
/// accessibility label keeps the destination's name for VoiceOver.
private struct OpenTuneTabLabel: View {
    let tab: AppTab
    let showsTitle: Bool

    var body: some View {
        if showsTitle {
            Label(tab.title, systemImage: tab.systemImage)
        } else {
            Image(systemName: tab.systemImage)
                .accessibilityLabel(Text(tab.title))
        }
    }
}

private struct TabBarTitleBridge: UIViewControllerRepresentable {
    var showsTitle: Bool

    func makeUIViewController(context: Context) -> TabBarTitleController {
        TabBarTitleController()
    }

    func updateUIViewController(_ uiViewController: TabBarTitleController, context: Context) {
        uiViewController.showsTitle = showsTitle
        uiViewController.applyTitles()
    }
}

private final class TabBarTitleController: UIViewController {
    var showsTitle = true
    /// Share of the screen width the tab bar's capsule takes.
    private static let capsuleWidthFraction: CGFloat = 0.68

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyTitles()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyTitles()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyTitles()
    }

    func applyTitles() {
        guard let tabBarController = findTabBarController() else { return }
        guard let items = tabBarController.tabBar.items else { return }
        let tabs = AppTab.primary
        for (index, item) in items.enumerated() {
            guard index < tabs.count else { break }
            item.title = showsTitle ? tabs[index].title : nil
        }
        applyCompactMetrics(to: tabBarController.tabBar)
    }

    /// Permanently compact metrics: the bar keeps the system's Liquid Glass
    /// material, but its labels and item spacing are reduced here, globally,
    /// so every destination and every navigation state gets the same size.
    private func applyCompactMetrics(to tabBar: UITabBar) {
        tabBar.itemSpacing = 24
        applyCapsuleWidth(to: tabBar)
        let appearance = tabBar.standardAppearance
        let small = UIFont.systemFont(ofSize: 9, weight: .medium)
        let smallSelected = UIFont.systemFont(ofSize: 9, weight: .semibold)
        let layouts = [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance
        ]
        for layout in layouts {
            layout.normal.titleTextAttributes = [.font: small]
            layout.selected.titleTextAttributes = [.font: smallSelected]
        }
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
    }

    /// Narrows the system's own glass capsule to `capsuleWidthFraction` of
    /// the screen, at its native height, so it reads as a compact floating
    /// capsule (about 4.5:1) instead of a strip across the bottom edge.
    ///
    /// The system owns the bar's frame (full width) and sizes the capsule
    /// from the bar's bounds, ignoring layout margins and item positioning.
    /// A horizontal scale on the bar makes UIKit give it proportionally
    /// narrower bounds for that same frame, so the capsule is laid out
    /// narrow by the system itself; the inverse scale on the bar's sublayers
    /// then draws it undistorted. Icons, the selection capsule, the glass and
    /// the height are all the system's, and the Mini Player accessory, a
    /// sibling of the bar, keeps its own width.
    private func applyCapsuleWidth(to tabBar: UITabBar) {
        let available = tabBar.superview?.bounds.width ?? 0
        let capsule = tabBar.subviews.map(\.frame.width).max() ?? 0
        guard traitCollection.horizontalSizeClass == .compact, available > 1, capsule > 1 else {
            if !tabBar.transform.isIdentity {
                tabBar.transform = .identity
                tabBar.layer.sublayerTransform = CATransform3DIdentity
                tabBar.bounds.size.width = available
            }
            return
        }
        // The system's inset on each side of the capsule, measured from the
        // live layout rather than assumed.
        let inset = max(0, (tabBar.bounds.width - capsule) / 2)
        let narrowed = available * Self.capsuleWidthFraction + inset * 2
        guard narrowed < available else { return }
        let scale = available / narrowed
        if abs(tabBar.transform.a - scale) > 0.001 {
            tabBar.transform = CGAffineTransform(scaleX: scale, y: 1)
            tabBar.layer.sublayerTransform = CATransform3DMakeScale(1 / scale, 1, 1)
        }
        // The same bounds the system derives when it next sets the bar's
        // frame; setting them here means the capsule does not wait for that.
        if abs(tabBar.bounds.width - narrowed) > 0.5 {
            tabBar.bounds.size.width = narrowed
            tabBar.setNeedsLayout()
        }
    }

    private func findTabBarController() -> UITabBarController? {
        findTabBarController(in: rootViewController())
    }

    private func rootViewController() -> UIViewController? {
        if let root = view.window?.rootViewController { return root }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow }?.rootViewController
    }

    private func findTabBarController(in controller: UIViewController?) -> UITabBarController? {
        guard let controller else { return nil }
        if let tabBarController = controller as? UITabBarController { return tabBarController }
        for child in controller.children {
            if let found = findTabBarController(in: child) { return found }
        }
        return nil
    }
}

private struct FloatingMiniPlayer: View {
    @EnvironmentObject private var status: NowPlayingStatus
    @ObservedObject private var radio = RadioPlaybackManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var accessoryHeight: CGFloat = 58
    let openPlayer: () -> Void
    let openRadio: (RadioStation) -> Void
    var isHidden = false

    private var isVisible: Bool {
        radio.station != nil || status.currentId != nil
    }

    var body: some View {
        Group {
            if let station = radio.station {
                RadioMiniPlayer(station: station) {
                    openRadio(station)
                }
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if status.currentId != nil {
                MiniPlayer(open: openPlayer)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: isVisible)
        .frame(maxWidth: .infinity)
        // A compact floating strip: the accessory content no longer stretches
        // to the screen edges, which is what made the row read as a large
        // transparent rectangle rather than a control.
        .padding(.horizontal, MiniPlayerMetrics.horizontalMargin)
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        // The tab bar's bottom accessory already draws its own glass pill, so
        // the row fills it edge to edge. A second glass capsule inside it (plus
        // a 480 pt width cap, horizontal padding and a clip) is what put a
        // smaller rounded end inside the system one and flattened the pill at
        // both ends.
        //
        // A fixed-height strip that sits directly on top of the tab bar.
        // Without it the row grows with Dynamic Type and covers
        // Home/Search/Library underneath the player.
        .frame(height: min(accessoryHeight, 56))
    }
}

private struct NowPlayingActivityBridge: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .userActivity("com.opentune.ios.playing", element: player.current) { song, activity in
                activity.title = "\(song.title) — \(song.artist)"
                activity.isEligibleForHandoff = true
                activity.isEligibleForSearch = true
                activity.userInfo = [
                    "videoId": song.videoId,
                    "title": song.title,
                    "artist": song.artist
                ]
                activity.webpageURL = URL(string: "https://music.youtube.com/watch?v=\(song.videoId)")
            }
    }
}

struct MiniPlayer: View {
    /// The row in the tab bar accessory is the live one. The player's
    /// transition draws the same row inside its contracting surface; there the
    /// artwork slot stays empty, because the player's own artwork is travelling
    /// into it — unless the player has no artwork on screen (Lyrics, Queue).
    enum Role {
        case live
        case transitionRow
        case transitionRowWithArtwork
    }

    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let open: () -> Void
    var role: Role = .live

    @State private var dragOffset: CGFloat = 0
    @State private var slideEdge: Edge = .trailing

    var body: some View {
        if let song = player.current {
            let isLiked = library.isLiked(song)
            ZStack(alignment: .bottom) {
                HStack(spacing: AppSpacing.sm) {
                    ZStack(alignment: .leading) {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: song.thumbnailUrl, size: Art.row, corner: MiniPlayerMetrics.artworkCorner)
                                .frame(width: MiniPlayerMetrics.artworkSide, height: MiniPlayerMetrics.artworkSide)
                                .clipShape(RoundedRectangle(cornerRadius: MiniPlayerMetrics.artworkCorner, style: .continuous))
                                .opacity(role == .transitionRow ? 0 : 1)
                                // The artwork the player lands on is this one:
                                // its own frame is the transition's target.
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                                    if role == .live { PlayerTransitionCoordinator.shared.miniArtworkFrame = frame }
                                }
                                .padding(.leading, MiniPlayerMetrics.leadingInset)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(AppType.songTitle)
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(1)
                                SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: AppType.artist)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(song.videoId)
                        .offset(x: dragOffset)
                        .opacity(1.0 - min(0.35, abs(dragOffset) / 160.0))
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .asymmetric(
                                    insertion: .move(edge: slideEdge).combined(with: .opacity),
                                    removal: .move(edge: slideEdge == .trailing ? .leading : .trailing).combined(with: .opacity)
                                )
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .contentShape(Rectangle())

                    HStack(spacing: 6) {
                        AirPlayButton(activeTint: UIColor(AppTheme.accent))
                            .frame(width: 34, height: 34)
                            .accessibilityLabel("AirPlay")

                        likeButton(for: song, isLiked: isLiked)
                        playPauseButton
                    }
                }
                // Symmetric insets: the row fills the accessory pill, so the
                // artwork and the trailing button sit the same distance from
                // each curved end.
                .padding(.trailing, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                ProgressReader { progress in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: max(0, geo.size.width * CGFloat(progress.fraction)), height: 2, alignment: .leading)
                    }
                    .frame(height: 2)
                    .accessibilityHidden(true)
                }
            }
            .clipShape(Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
            // The player's collapse target is this row's own rectangle, so the
            // hand-off at the end of the gesture is exact on every display.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                if role == .live { PlayerTransitionCoordinator.shared.miniFrame = frame }
            }
            // The expanded artwork is ready before the row is tapped, so the
            // artwork that grows out of the row never shows a placeholder.
            .task(id: song.thumbnailUrl) {
                guard role == .live, let url = song.thumbnailUrl.artworkAt(Art.player) else { return }
                _ = await ArtworkImageCache.shared.image(for: url, maxPixelSize: Art.player)
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.3, extraBounce: 0.04), value: song.videoId)
            .onChange(of: song.videoId) { _, _ in
                dragOffset = 0
            }
            .onTapGesture {
                Haptics.selection()
                open()
            }
            .gesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        let clamped = max(-110, min(110, value.translation.width * 0.6))
                        if reduceMotion {
                            dragOffset = clamped
                        } else {
                            withAnimation(.interactiveSpring(response: 0.2, dampingFraction: 0.88)) {
                                dragOffset = clamped
                            }
                        }
                    }
                    .onEnded { value in
                        let horizontal = value.translation.width
                        let vertical = value.translation.height
                        let predictedHorizontal = value.predictedEndTranslation.width

                        if vertical < -30 && abs(vertical) > abs(horizontal) {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                                dragOffset = 0
                            }
                            Haptics.selection()
                            open()
                        } else if horizontal < -45 || predictedHorizontal < -80 {
                            slideEdge = .trailing
                            Haptics.impact(.light)
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3, extraBounce: 0.04)) {
                                dragOffset = 0
                                player.next()
                            }
                        } else if horizontal > 45 || predictedHorizontal > 80 {
                            slideEdge = .leading
                            Haptics.impact(.light)
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3, extraBounce: 0.04)) {
                                dragOffset = 0
                                player.previous()
                            }
                        } else {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Now playing: \(song.title) by \(song.artist)")
            .accessibilityHint("Double-tap to open full player, or swipe left or right to change track")
            .accessibilityAction(named: player.isPlaying ? "Pause" : "Play") {
                player.toggle()
            }
            .accessibilityAction(named: "Next track") {
                player.next()
            }
            .accessibilityAction(named: "Previous track") {
                player.previous()
            }
        }
    }

    private func likeButton(for song: Song, isLiked: Bool) -> some View {
        Button {
            Haptics.impact(.light)
            library.toggleLike(song)
        } label: {
            Group {
                if isLiked {
                    Circle()
                        .fill(Color(red: 0.12, green: 0.84, blue: 0.38))
                        .frame(width: 24, height: 24)
                        .overlay {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.black)
                        }
                } else {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isLiked ? "Remove from Liked Songs" : "Add to Liked Songs")
        .accessibilityIdentifier("mini-player-like")
    }

    private var playPauseButton: some View {
        Button {
            Haptics.impact(.light)
            player.toggle()
        } label: {
            Group {
                if player.isBuffering && !player.isPlaying {
                    ProgressView()
                        .scaleEffect(0.7)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(AppTheme.primaryText)
                }
            }
            .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
        .accessibilityIdentifier("mini-player-play-pause")
    }
}

private struct HardwareKeyboardBridge: UIViewControllerRepresentable {
    var onTogglePlay: () -> Void
    var onNextTrack: () -> Void
    var onPreviousTrack: () -> Void
    var onFocusSearch: () -> Void

    func makeUIViewController(context: Context) -> KeyboardShortcutController {
        let controller = KeyboardShortcutController()
        controller.onTogglePlay = onTogglePlay
        controller.onNextTrack = onNextTrack
        controller.onPreviousTrack = onPreviousTrack
        controller.onFocusSearch = onFocusSearch
        return controller
    }

    func updateUIViewController(_ uiViewController: KeyboardShortcutController, context: Context) {
        uiViewController.onTogglePlay = onTogglePlay
        uiViewController.onNextTrack = onNextTrack
        uiViewController.onPreviousTrack = onPreviousTrack
        uiViewController.onFocusSearch = onFocusSearch
    }
}

private final class KeyboardShortcutController: UIViewController {
    var onTogglePlay: (() -> Void)?
    var onNextTrack: (() -> Void)?
    var onPreviousTrack: (() -> Void)?
    var onFocusSearch: (() -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        let space = UIKeyCommand(title: "Play / Pause", action: #selector(handleSpace), input: " ", modifierFlags: [])
        space.wantsPriorityOverSystemBehavior = false

        let toggleCmd = UIKeyCommand(title: "Play / Pause", action: #selector(handleToggleCommand), input: ".", modifierFlags: .command)
        let nextCmd = UIKeyCommand(title: "Next Track", action: #selector(handleNext), input: UIKeyCommand.inputRightArrow, modifierFlags: .command)
        let prevCmd = UIKeyCommand(title: "Previous Track", action: #selector(handlePrevious), input: UIKeyCommand.inputLeftArrow, modifierFlags: .command)
        let searchCmd = UIKeyCommand(title: "Search", action: #selector(handleSearch), input: "f", modifierFlags: .command)

        return [space, toggleCmd, nextCmd, prevCmd, searchCmd]
    }

    @objc private func handleSpace() {
        guard !UIResponder.isTextInputActive else { return }
        onTogglePlay?()
    }

    @objc private func handleToggleCommand() {
        onTogglePlay?()
    }

    @objc private func handleNext() {
        onNextTrack?()
    }

    @objc private func handlePrevious() {
        onPreviousTrack?()
    }

    @objc private func handleSearch() {
        onFocusSearch?()
    }
}

private extension UIResponder {
    private static weak var currentResponder: UIResponder?

    static var isTextInputActive: Bool {
        currentResponder = nil
        UIApplication.shared.sendAction(#selector(captureFirstResponder), to: nil, from: nil, for: nil)
        return currentResponder is UITextInput
    }

    @objc private func captureFirstResponder() {
        UIResponder.currentResponder = self
    }
}
