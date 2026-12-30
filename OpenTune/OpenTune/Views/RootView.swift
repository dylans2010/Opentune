import AppIntents
import OpenTuneCore
import OpenShare
import AdKit
import SwiftUI
import UIKit

extension Notification.Name {
    /// DEBUG automation: opens the real pairing screen after songs are loaded.
    static let wseOpenPairing = Notification.Name("wse.openPairing")
}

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
        case .library: return InternalSymbol.library.name
        }
    }
}

private enum RootSheet: Identifiable {
    case radio(RadioStation)
    case playlist(id: String)
    case transfer(OpenShareCenter.Presentation)
    case onboarding
    case recommendationPicker
    case pairing(requestID: String)
    case crashDiagnostics

    var id: String {
        switch self {
        case .radio(let station): return "radio-\(station.id)"
        case .playlist(let id): return "playlist-\(id)"
        case .transfer(let presentation): return "transfer-\(presentation.id.uuidString)"
        case .onboarding: return "onboarding"
        case .recommendationPicker: return "recommendationPicker"
        case .pairing(let requestID): return "pairing-\(requestID)"
        case .crashDiagnostics: return "crash-diagnostics"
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
    @AppStorage("general.launchPlayerOnLaunch") private var launchPlayerOnLaunch = true
    @AppStorage("appearance.colorScheme") private var colorSchemeSetting = "system"
    @AppStorage("library.tab") private var libraryTab = ""
    @AppStorage(AppearanceStore.showTabLabelsKey) private var showTabLabels = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedTab: AppTab
    @State private var lastTabActivationAt = Date.distantPast
    @State private var lastActivatedTab: AppTab?
    @State private var lastHandledDoubleTapAt = Date.distantPast
    @State private var lastHandledDoubleTap: AppTab?
    @State private var tabContentSize = CGSize.zero
    @State private var ios18TabBarClearance: CGFloat = 0
    @State private var searchFocusToken = 0
    @State private var didRestoreSession = false
    @State private var activeSheet: RootSheet?
    private var playerCover: PlayerTransitionCoordinator.Cover? {
        PlayerTransitionCoordinator.shared.cover
    }
    @State private var showsOnboarding = !OnLaunchBoardState.hasSeenOnboarding
    #if DEBUG
    @State private var debugPairingOpen = ProcessInfo.processInfo.arguments.contains("-WSEOpenPairing") && !ProcessInfo.processInfo.arguments.contains("-WSERealSongs")
    #endif
    @State private var connection = ConnectionStatusMonitor.shared
    @State private var videoPlayback = VideoPlayback.shared
    @EnvironmentObject private var rootPlayer: Player
    @EnvironmentObject private var nowPlayingStatus: NowPlayingStatus
    @ObservedObject private var radioPlayback = RadioPlaybackManager.shared
    @ObservedObject private var addToastCenter = SongAddToastCenter.shared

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
        #if DEBUG
        .fullScreenCover(isPresented: $debugPairingOpen) {
            LCWPairingSetupView(accountID: nil).environmentObject(library)
        }
        .onChange(of: WSEEngineCoordinator.shared.isPaired) { _, paired in
            if paired { debugPairingOpen = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .wseOpenPairing)) { _ in
            debugPairingOpen = true
        }
        #endif
        .appCrashAlert { _ in activeSheet = .crashDiagnostics }
        .cleanMusicUnsupportedAlert(player: player)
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
                if FeatureFlags.isEnabled(FeatureFlags.songToNote) {
                    STNBackgroundManager()
                }
            }
            .preferredColorScheme(resolvedColorScheme)
            .onReceive(NotificationCenter.default.publisher(for: .openTuneShowNowPlaying)) { _ in
                openPlayer(.nowPlaying)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneShowLyrics)) { _ in
                openPlayer(.lyrics)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneShowQueue)) { _ in
                openPlayer(.nowPlaying)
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
            .onReceive(NotificationCenter.default.publisher(for: .openTuneShowRecommendationPicker)) { _ in
                guard !UserRecommendationProfileStore.shared.hasCompleted else { return }
                activeSheet = .recommendationPicker
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneFocusSearch)) { note in
                focusSearch(query: note.userInfo?["query"] as? String)
            }
            .onChange(of: library.revision) { _, _ in
                SearchKitHost.libraryDidChange()
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    let songs = MIEArtworkDiscoveryService.discoverableSongs(library: library)
                    if !songs.isEmpty {
                        await MIEArtworkCacheManager.shared.register(songs: songs)
                    }
                }
            }
            .onChange(of: SiriNavigator.shared.pending?.tab, initial: true) { _, tab in
                guard let tab else { return }
                activeSheet = nil
                selectedTab = tab
            }
            .sheet(item: Bindable(SiriNavigator.shared).sheet) { sheet in
                switch sheet {
                case .stn:
                    if FeatureFlags.isEnabled(FeatureFlags.songToNote) { STNMainView().presentationDragIndicator(.visible) }
                case .dj: DJControlSheet().whatsNew(.dj)
                }
            }
            .task {
                if !FeatureFlags.isEnabled(FeatureFlags.songToNote) {
                    STNWidgetSnapshot.publish(nil)
                    STNNotificationManager.cancel()
                }
                connection.start()
                SongColorAccent.shared.start(with: player)
                if FeatureFlags.isEnabled(FeatureFlags.stylesConfig) {
                    SKStyleKitHost.shared.start(player: player)
                }
                await performInitialSetup()
            }
    }

    private func openPlayer(_ cover: PlayerTransitionCoordinator.Cover) {
        PlayerTransitionCoordinator.shared.open(cover)
    }

    /// Tapping the toast opens the Library tab, then the Playlists section and
    /// the playlist the song went to — never a sheet. Library adds land in the
    /// matching Library section.
    private func openToast(_ toast: SongAddToast) {
        addToastCenter.dismissToast()
        if playerCover != nil {
            PlayerTransitionCoordinator.shared.dismissImmediately()
        }
        activeSheet = nil
        libraryTab = LibraryView.Tab.playlists.rawValue
        selectedTab = .library
        switch toast.destination {
        case let .playlist(playlistID, songID):
            addToastCenter.focus(playlistID: playlistID, songID: songID)
            LibraryNavigationCenter.shared.open(.playlist(id: playlistID))
        case let .library(collection):
            if collection == "Liked Songs" {
                LibraryNavigationCenter.shared.open(.likedSongs)
            } else {
                libraryTab = LibraryView.Tab.songs.rawValue
            }
        }
    }

    /// "View Offline Options" on the offline banner — Library, straight to Downloads.
    private func showOfflineOptions() {
        libraryTab = LibraryView.Tab.downloads.rawValue
        selectedTab = .library
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { tab in
                let now = Date()
                let repeatedTap = tab == selectedTab
                    && lastActivatedTab == tab
                    && now.timeIntervalSince(lastTabActivationAt) < 0.6
                if repeatedTap {
                    lastTabActivationAt = .distantPast
                    handleTabDoubleTap(tab)
                } else {
                    lastTabActivationAt = now
                }
                lastActivatedTab = tab
                selectedTab = tab
            }
        )
    }

    private var rootPresentedContent: some View {
        OnLaunchBoard(isPresented: $showsOnboarding) {
            tabContent
        }
        .openTuneScrollEdgeEffects()
        .styleKitEnvironment()
        .skThemedRoot()
        .motionArtworkCovered(showsOnboarding || activeSheet != nil || playerCover != nil)
        .sheet(item: rootSheetPresentation) { sheet in rootSheet(sheet) }
        .songActionSheets()
        .whatsNewHost()
        .shuffleModeSheet(suppressed: playerCover != nil)
        .overlay {
            ZStack {
                PlayerPresentationHost()
                AdKitPresentationHostView()
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = addToastCenter.toast {
                SongAddToastBanner(toast: toast) { openToast(toast) }
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.bottom, showsBottomAccessory ? 124 : 76)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.15), value: addToastCenter.toast?.id)
        .sheet(item: playerPairingPresentation) { sheet in rootSheet(sheet) }
        .onChange(of: openShare.presentation?.id) { _, newID in
            if newID != nil, let presentation = openShare.presentation {
                guard activeSheet == nil || isPairingSheet(activeSheet) == false else { return }
                activeSheet = .transfer(presentation)
            }
        }
        .onReceive(localSync.$pairingSessions) { sessions in
            presentActivePairingRequest(in: sessions)
        }
        .onChange(of: activeSheetID) { oldID, _ in
            if oldID?.hasPrefix("transfer-") == true {
                openShare.presentation = nil
            }
        }
        .onChange(of: rootPlayer.videoSurface != nil) { _, hasVideo in
            videoPlayback.update(hasVideo: hasVideo)
            if hasVideo { PlayerTransitionCoordinator.shared.close() }
        }
        .fullScreenCover(isPresented: $videoPlayback.isPresented) {
            VideoPlayerView()
                .environmentObject(rootPlayer)
        }
        .screenshotSharing()
        .onChange(of: selectedTab) { _, _ in
            Haptics.selection()
        }
        .animation(.snappy(duration: 0.32), value: connection.phase)
    }

    private var showsBottomAccessory: Bool {
        radioPlayback.station != nil || nowPlayingStatus.hasActivePlaybackSession
    }

    @ViewBuilder
    private var tabContent: some View {
        if #available(iOS 26.0, *) {
            tabContentWithAccessory
        } else {
            // iOS 18 has no Liquid Glass and no tabViewBottomAccessory. Use a
            // UIKit tab bar probe only on that layout to lift the SwiftUI mini
            // player directly above the native tab bar instead of over it.
            baseTabContent
                .background {
                    IOS18TabBarClearanceBridge { clearance in
                        if abs(ios18TabBarClearance - clearance) > 0.5 {
                            ios18TabBarClearance = clearance
                        }
                    }
                    .frame(width: 0, height: 0)
                }
                .overlay(alignment: .bottom) {
                    if showsBottomAccessory {
                        FloatingMiniPlayer(
                            openPlayer: { openPlayer(.nowPlaying) },
                            openRadio: { station in activeSheet = .radio(station) },
                            isHidden: playerCover != nil
                        )
                        .padding(.bottom, ios18TabBarClearance)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
        }
    }

    @available(iOS 26.0, *)
    @ViewBuilder
    private var tabContentWithAccessory: some View {
        if #available(iOS 26.1, *) {
            baseTabContent
                .tabViewBottomAccessory(isEnabled: showsBottomAccessory) {
                    FloatingMiniPlayer(
                        openPlayer: { openPlayer(.nowPlaying) },
                        openRadio: { station in activeSheet = .radio(station) },
                        isHidden: playerCover != nil
                    )
                }
        } else if showsBottomAccessory {
            baseTabContent
                .tabViewBottomAccessory {
                    FloatingMiniPlayer(
                        openPlayer: { openPlayer(.nowPlaying) },
                        openRadio: { station in activeSheet = .radio(station) },
                        isHidden: playerCover != nil
                    )
                }
        } else {
            baseTabContent
        }
    }

    private var baseTabContent: some View {
        TabView(selection: tabSelection) {
            Tab(value: AppTab.home) {
                RoutedStack(tab: .home) { HomeView() }
            } label: {
                OpenTuneTabLabel(tab: .home, showsTitle: showTabLabels)
            }
            Tab(value: AppTab.search) {
                RoutedStack(tab: .search) {
                    SearchView(focusToken: searchFocusToken, isActive: selectedTab == .search)
                }
            } label: {
                OpenTuneTabLabel(tab: .search, showsTitle: showTabLabels)
            }
            Tab(value: AppTab.library) {
                RoutedStack(tab: .library) { LibraryView().whatsNew(.library, isActive: selectedTab == .library) }
            } label: {
                OpenTuneTabLabel(tab: .library, showsTitle: showTabLabels)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .modifier(TabBarMinimizeDisabled())
        .tint(AppTheme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if connection.showsStatus {
                ConnectionStatusAlert(phase: connection.phase) {
                    showOfflineOptions()
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background {
            TabBarTitleBridge(showsTitle: showTabLabels)
                .frame(width: 0, height: 0)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { tabContentSize = $0 }
        .simultaneousGesture(
            SpatialTapGesture(count: 2).onEnded { event in
                handleTabBarSpatialDoubleTap(event.location)
            }
        )
    }

    private func performInitialSetup() async {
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
                if launchPlayerOnLaunch && player.hasPublishedNowPlayingSession {
                    NotificationCenter.default.post(name: .openTuneShowNowPlaying, object: nil)
                }
            }
        }
        let artworkSongs = MIEArtworkDiscoveryService.discoverableSongs(library: library)
        if !artworkSongs.isEmpty {
            Task(priority: .utility) {
                await MIEArtworkCacheManager.shared.register(songs: artworkSongs)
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
                    .siriOnscreenEntity(.playlist(id: id))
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
        case .recommendationPicker:
            UserRecommendationPickerUI()
                .openTuneScrollEdgeEffects()
                .presentationDragIndicator(.visible)
        case .pairing(let requestID):
            DevicePairRequestView(requestID: requestID)
                .environmentObject(localSync)
        case .crashDiagnostics:
            RoutedStack {
                DiagnosticsSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { activeSheet = nil }
                        }
                    }
            }
            .presentationDragIndicator(.visible)
        }
    }

    private func isPairingSheet(_ sheet: RootSheet?) -> Bool {
        if case .pairing = sheet { return true }
        return false
    }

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

    private func handleTabBarSpatialDoubleTap(_ location: CGPoint) {
        guard horizontalSizeClass == .compact, tabContentSize.width > 0, tabContentSize.height > 0 else { return }
        let tabs = AppTab.primary
        let capsuleWidth = tabContentSize.width * 0.68
        let minX = (tabContentSize.width - capsuleWidth) / 2
        guard location.x >= minX, location.x <= minX + capsuleWidth,
              location.y >= tabContentSize.height - 96 else { return }
        let index = min(max(Int((location.x - minX) / capsuleWidth * CGFloat(tabs.count)), 0), tabs.count - 1)
        handleTabDoubleTap(tabs[index])
    }

    private func handleTabDoubleTap(_ tab: AppTab) {
        let now = Date()
        guard lastHandledDoubleTap != tab || now.timeIntervalSince(lastHandledDoubleTapAt) > 0.7 else { return }
        lastHandledDoubleTap = tab
        lastHandledDoubleTapAt = now
        selectedTab = tab
        NotificationCenter.default.post(
            name: .openTuneResetTabNavigation,
            object: nil,
            userInfo: ["tab": tab.rawValue]
        )
        switch tab {
        case .library:
            libraryTab = LibraryView.Tab.playlists.rawValue
        case .search:
            PendingSearchQuery.set(nil)
            // The tab selection is a SwiftUI state write: give Search one runloop
            // turn to become active before clearing it, so the reset is not missed
            // when double-tapping Search from another tab.
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .openTuneResetSearch, object: nil)
            }
            searchFocusToken += 1
        case .home:
            break
        }
    }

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

private struct OpenTuneTabLabel: View {
    let tab: AppTab
    let showsTitle: Bool

    var body: some View {
        if showsTitle {
            Label {
                Text(tab.title)
            } icon: {
                Image.symbol(tab.systemImage)
            }
        } else {
            Image.symbol(tab.systemImage)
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
        if #available(iOS 26.0, *) {
            applyCompactMetrics(to: tabBarController.tabBar)
        } else if !tabBarController.tabBar.transform.isIdentity {
            // Restore the untouched native iOS 18 tab bar.
            tabBarController.tabBar.transform = .identity
            tabBarController.tabBar.layer.sublayerTransform = CATransform3DIdentity
            tabBarController.tabBar.bounds.size.width = tabBarController.tabBar.superview?.bounds.width ?? tabBarController.tabBar.bounds.width
        }
    }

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
        let inset = max(0, (tabBar.bounds.width - capsule) / 2)
        let narrowed = available * Self.capsuleWidthFraction + inset * 2
        guard narrowed < available else { return }
        let scale = available / narrowed
        if abs(tabBar.transform.a - scale) > 0.001 {
            tabBar.transform = CGAffineTransform(scaleX: scale, y: 1)
            tabBar.layer.sublayerTransform = CATransform3DMakeScale(1 / scale, 1, 1)
        }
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

/// iOS 18-only UIKit probe. It observes the real UITabBar layout and reports
/// the distance from the top of the tab bar to the bottom of the window, so the
/// SwiftUI mini player sits directly above the native tab bar. The iOS 26 path
/// uses tabViewBottomAccessory and never creates this bridge.
private struct IOS18TabBarClearanceBridge: UIViewControllerRepresentable {
    var onChange: (CGFloat) -> Void

    func makeUIViewController(context: Context) -> IOS18TabBarProbeController {
        let controller = IOS18TabBarProbeController()
        controller.onChange = onChange
        return controller
    }

    func updateUIViewController(_ uiViewController: IOS18TabBarProbeController, context: Context) {
        uiViewController.onChange = onChange
        uiViewController.refresh()
    }
}

private final class IOS18TabBarLayoutTrackerView: UIView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onLayout?()
    }
}

private final class IOS18TabBarProbeController: UIViewController {
    var onChange: ((CGFloat) -> Void)?
    private weak var trackedTabBar: UITabBar?
    private var tracker: IOS18TabBarLayoutTrackerView?
    private var lastReported: CGFloat = -1

    override func loadView() {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        self.view = view
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        attachIfNeeded()
        measure()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        attachIfNeeded()
        measure()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.attachIfNeeded()
            self?.measure()
        }
    }

    func refresh() {
        attachIfNeeded()
        measure()
    }

    private func attachIfNeeded() {
        guard #unavailable(iOS 26.0) else { return }
        if let tracker, tracker.superview != nil { return }
        guard let tabBar = trackedTabBar ?? findTabBar() else { return }
        let trackerView = IOS18TabBarLayoutTrackerView()
        trackerView.backgroundColor = .clear
        trackerView.isUserInteractionEnabled = false
        trackerView.frame = tabBar.bounds
        trackerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        trackerView.onLayout = { [weak self] in
            self?.measure()
        }
        tabBar.insertSubview(trackerView, at: 0)
        trackedTabBar = tabBar
        tracker = trackerView
    }

    private func measure() {
        guard #unavailable(iOS 26.0) else { return }
        guard let tabBar = trackedTabBar ?? findTabBar(), let window = tabBar.window else { return }
        let tabBarFrame = tabBar.convert(tabBar.bounds, to: window)
        let clearance = max(0, window.bounds.maxY - tabBarFrame.minY)
        guard abs(clearance - lastReported) > 0.5 else { return }
        lastReported = clearance
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(clearance)
        }
    }

    private func findTabBar() -> UITabBar? {
        let root = view.window?.rootViewController ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }?
            .rootViewController
        return findTabBarController(in: root)?.tabBar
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
        radio.station != nil || status.hasActivePlaybackSession
    }

    var body: some View {
        Group {
            if let station = radio.station {
                RadioMiniPlayer(station: station) {
                    openRadio(station)
                }
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if status.hasActivePlaybackSession {
                MiniPlayer(open: openPlayer)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: isVisible)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, MiniPlayerMetrics.horizontalMargin)
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        .frame(height: isVisible ? min(accessoryHeight, 56) : 0)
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
                if #available(iOS 27.3, *), FeatureFlags.isEnabled(FeatureFlags.appIntents) {
                    activity.appEntityIdentifier = EntityIdentifier(for: ListenifySong.self, identifier: song.videoId)
                }
            }
    }
}

struct MiniPlayer: View {
    enum Role {
        case live
        case transitionRow
        case transitionRowWithArtwork
    }

    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @ObservedObject private var cleanMusic = CleanMusicEngine.shared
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
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                if role == .live { PlayerTransitionCoordinator.shared.miniFrame = frame }
            }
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
                        .fill(AppTheme.accent)
                        .frame(width: 24, height: 24)
                        .overlay {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.black.opacity(0.78))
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

    private var isPreparingCleanMusic: Bool {
        guard cleanMusic.configuration.enabled, let song = player.current else { return false }
        return cleanMusic.state.isPreparing(trackID: song.videoId)
    }

    private var playPauseButton: some View {
        Button {
            Haptics.impact(.light)
            player.toggle()
        } label: {
            Group {
                if player.isBuffering && !player.isPlaying {
                    if isPreparingCleanMusic {
                        CleanMusicPreparingSpinner(tint: AppTheme.primaryText, size: 15)
                    } else {
                        ProgressView()
                            .scaleEffect(0.7)
                    }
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
