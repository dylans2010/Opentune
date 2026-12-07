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

struct RootView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var openShare: OpenShareCenter
    @EnvironmentObject private var localSync: LocalSyncManager
    @AppStorage("transfer.onboardingShown") private var transferOnboardingShown = false
    @AppStorage("general.restoreSession") private var restoreSession = true
    @AppStorage("appearance.colorScheme") private var colorSchemeSetting = "system"
    @AppStorage(AppearanceStore.showTabLabelsKey) private var showTabLabels = true
    @State private var selectedTab: AppTab
    @State private var searchFocusToken = 0
    @State private var didRestoreSession = false
    @State private var activeSheet: RootSheet?
    @State private var playerCover: PlayerCover?
    @State private var playerDismissal = PlayerDismissalCoordinator()
    @State private var showsOnboarding = !OnLaunchBoardState.hasSeenOnboarding
    @State private var connection = ConnectionStatusMonitor.shared

    private enum PlayerCover: String, Identifiable {
        case nowPlaying, lyrics

        var id: String { rawValue }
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
                if playerCover == nil { playerCover = .nowPlaying }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneShowLyrics)) { _ in
                if playerCover == nil { playerCover = .lyrics }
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
                playerCover = nil
                showsOnboarding = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .openTuneFocusSearch)) { note in
                focusSearch(query: note.userInfo?["query"] as? String)
            }
            .task {
                connection.start()
                await performInitialSetup()
            }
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
        .background {
            PlayerCoverBridge(
                presentation: $playerCover,
                pairingPresentation: playerPairingPresentation,
                dismissal: playerDismissal,
                sheetContent: { sheet in AnyView(rootSheet(sheet)) }
            )
            .frame(width: 0, height: 0)
        }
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
                openPlayer: { if playerCover == nil { playerCover = .nowPlaying } },
                openRadio: { station in activeSheet = .radio(station) }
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

    private var isVisible: Bool {
        radio.station != nil || status.currentId != nil
    }

    var body: some View {
        Group {
            if let station = radio.station {
                RadioMiniPlayer(station: station) {
                    openRadio(station)
                }
                .liquidGlass(in: Capsule(style: .continuous))
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if status.currentId != nil {
                MiniPlayer(open: openPlayer)
                    .liquidGlass(in: Capsule(style: .continuous))
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: isVisible)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        // A fixed-height strip that sits directly on top of the tab bar.
        // Without it the capsule grows with Dynamic Type and its glass merges
        // into the tab bar, hiding Home/Search/Library underneath the player.
        .frame(height: min(accessoryHeight, 72))
        .padding(.horizontal, AppSpacing.xxs)
        .padding(.bottom, 2)
        .clipped()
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
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let open: () -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var slideEdge: Edge = .trailing

    var body: some View {
        if let song = player.current {
            let isLiked = library.isLiked(song)
            ZStack(alignment: .bottom) {
                HStack(spacing: AppSpacing.sm) {
                    ZStack(alignment: .leading) {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: song.thumbnailUrl, size: Art.row, corner: 9)
                                .frame(width: 38, height: 38)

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
                .padding(.leading, 8)
                .padding(.trailing, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 54)

                ProgressReader { progress in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: max(0, geo.size.width * CGFloat(progress.fraction)), height: 2.5, alignment: .leading)
                    }
                    .frame(height: 2.5)
                    .accessibilityHidden(true)
                }
            }
            .clipShape(Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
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

@Observable
@MainActor
final class PlayerDismissalCoordinator {
    var translation: CGFloat = 0
    var containerHeight: CGFloat = 0
    @ObservationIgnored private var isDismissing = false
    @ObservationIgnored private var dismissalGeneration = 0
    @ObservationIgnored private weak var host: PlayerCoverHostController?

    func attachHost(_ host: PlayerCoverHostController?) {
        self.host = host
    }

    func updateDrag(_ translation: CGFloat) {
        guard !isDismissing else { return }
        self.translation = translation
    }

    func cancelDrag() {
        guard !isDismissing else { return }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
            translation = 0
        }
    }

    func requestCoordinatedDismiss() {
        guard !isDismissing else { return }
        isDismissing = true
        dismissalGeneration += 1
        let generation = dismissalGeneration
        let distance = containerHeight > 0 ? containerHeight : 1600
        withAnimation(.spring(response: 0.38, dampingFraction: 0.9), completionCriteria: .logicallyComplete) {
            translation = distance
        } completion: {
            self.completeDismissal(generation: generation)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            self.completeDismissal(generation: generation)
        }
    }

    func resetForPresentation() {
        dismissalGeneration += 1
        isDismissing = false
        translation = 0
    }

    private func completeDismissal(generation: Int) {
        guard generation == dismissalGeneration, isDismissing else { return }
        isDismissing = false
        host?.finishCoordinatedDismiss()
    }
}

private struct PlayerCoverBridge: UIViewControllerRepresentable {
    @Binding var presentation: PlayerCover?
    var pairingPresentation: Binding<RootSheet?>
    var dismissal: PlayerDismissalCoordinator
    var sheetContent: (RootSheet) -> AnyView

    func makeUIViewController(context: Context) -> PlayerCoverHostController {
        PlayerCoverHostController(
            dismissal: dismissal,
            pairingPresentation: pairingPresentation,
            sheetContent: sheetContent
        )
    }

    func updateUIViewController(_ host: PlayerCoverHostController, context: Context) {
        host.presentationBinding = $presentation
        dismissal.attachHost(host)
        if let presentation {
            host.presentPlayer(initialPane: presentation == .lyrics ? .lyrics : .cover)
        } else if host.presentedViewController != nil {
            let animated = !host.dismissWithoutAnimation
            host.dismissWithoutAnimation = false
            host.dismissPlayer(animated: animated)
        }
    }
}

private final class PlayerCoverHostController: UIViewController, UIViewControllerTransitioningDelegate {
    private let dismissal: PlayerDismissalCoordinator
    private let pairingPresentation: Binding<RootSheet?>
    private let sheetContent: (RootSheet) -> AnyView
    private var hosting: UIHostingController<AnyView>?
    var presentationBinding: Binding<PlayerCover?>?
    var dismissWithoutAnimation = false

    init(
        dismissal: PlayerDismissalCoordinator,
        pairingPresentation: Binding<RootSheet?>,
        sheetContent: @escaping (RootSheet) -> AnyView
    ) {
        self.dismissal = dismissal
        self.pairingPresentation = pairingPresentation
        self.sheetContent = sheetContent
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func presentPlayer(initialPane: PlayerView.Pane) {
        guard presentedViewController == nil else { return }
        dismissal.resetForPresentation()
        let player = PlayerView(initialPane: initialPane, dismissal: dismissal)
            .sheet(item: pairingPresentation) { sheet in sheetContent(sheet) }
            .shuffleModeSheet()
        let hosting = UIHostingController(rootView: AnyView(player))
        hosting.view.backgroundColor = .clear
        hosting.modalPresentationStyle = .custom
        hosting.transitioningDelegate = self
        self.hosting = hosting
        present(hosting, animated: true)
    }

    func dismissPlayer(animated: Bool) {
        guard presentedViewController != nil else { return }
        let dismissed = hosting
        dismiss(animated: animated) { [weak self] in
            if self?.hosting === dismissed { self?.hosting = nil }
        }
    }

    func finishCoordinatedDismiss() {
        dismissWithoutAnimation = true
        presentationBinding?.wrappedValue = nil
    }

    func presentationController(forPresented presented: UIViewController, presenting: UIViewController?, source: UIViewController) -> UIPresentationController? {
        PlayerPresentationController(presentedViewController: presented, presenting: presenting)
    }

    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        PlayerCoverAnimator(isPresenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        PlayerCoverAnimator(isPresenting: false)
    }
}

private final class PlayerPresentationController: UIPresentationController {
    override var shouldRemovePresentersView: Bool { false }

    override var frameOfPresentedViewInContainerView: CGRect {
        containerView?.bounds ?? .zero
    }

    override func presentationTransitionWillBegin() {
        super.presentationTransitionWillBegin()
        presentedView?.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    override func containerViewDidLayoutSubviews() {
        super.containerViewDidLayoutSubviews()
        guard presentedViewController.transitionCoordinator == nil else { return }
        presentedView?.frame = frameOfPresentedViewInContainerView
    }
}

private final class PlayerCoverAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let isPresenting: Bool

    init(isPresenting: Bool) {
        self.isPresenting = isPresenting
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        UIAccessibility.isReduceMotion ? 0.22 : 0.45
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        if isPresenting {
            present(using: transitionContext)
        } else {
            dismiss(using: transitionContext)
        }
    }

    private func present(using transitionContext: UIViewControllerContextTransitioning) {
        guard let toView = transitionContext.view(forKey: .to),
              let toViewController = transitionContext.viewController(forKey: .to) else {
            transitionContext.completeTransition(false)
            return
        }
        let container = transitionContext.containerView
        let finalFrame = transitionContext.finalFrame(for: toViewController)
        container.addSubview(toView)
        toView.frame = finalFrame
        if UIAccessibility.isReduceMotion {
            toView.alpha = 0
            let animator = UIViewPropertyAnimator(duration: transitionDuration(using: transitionContext), curve: .easeOut) {
                toView.alpha = 1
            }
            animator.addCompletion { _ in
                transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
            }
            animator.startAnimation()
            return
        }
        toView.transform = CGAffineTransform(translationX: 0, y: finalFrame.height)
        toView.layer.cornerRadius = 28
        toView.clipsToBounds = true
        let animator = UIViewPropertyAnimator(duration: transitionDuration(using: transitionContext), dampingRatio: 0.88) {
            toView.transform = .identity
            toView.layer.cornerRadius = 0
        }
        animator.addCompletion { _ in
            toView.clipsToBounds = false
            transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
        }
        animator.startAnimation()
    }

    private func dismiss(using transitionContext: UIViewControllerContextTransitioning) {
        guard let fromView = transitionContext.view(forKey: .from) else {
            transitionContext.completeTransition(false)
            return
        }
        let container = transitionContext.containerView
        if UIAccessibility.isReduceMotion {
            let animator = UIViewPropertyAnimator(duration: transitionDuration(using: transitionContext), curve: .easeOut) {
                fromView.alpha = 0
            }
            animator.addCompletion { _ in
                transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
            }
            animator.startAnimation()
            return
        }
        fromView.clipsToBounds = true
        let animator = UIViewPropertyAnimator(duration: transitionDuration(using: transitionContext), dampingRatio: 0.88) {
            fromView.transform = CGAffineTransform(translationX: 0, y: container.bounds.height).scaledBy(x: 0.94, y: 0.94)
            fromView.layer.cornerRadius = 28
        }
        animator.addCompletion { _ in
            transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
        }
        animator.startAnimation()
    }
}
