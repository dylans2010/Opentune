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
        case .library: return "Library"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "square.stack.fill"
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
    @State private var selectedTab: AppTab
    @State private var searchFocusToken = 0
    @State private var didRestoreSession = false
    @State private var activeSheet: RootSheet?
    @State private var playerCover: PlayerCover?
    @State private var showsOnboarding = !OnLaunchBoardState.hasSeenOnboarding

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
                await performInitialSetup()
            }
    }

    private var rootPresentedContent: some View {
        OnLaunchBoard(isPresented: $showsOnboarding) {
            tabContent
        }
        .motionArtworkCovered(showsOnboarding || activeSheet != nil || playerCover != nil)
        .sheet(item: rootSheetPresentation) { sheet in rootSheet(sheet) }
        .fullScreenCover(item: $playerCover) { presentation in
            PlayerView(initialPane: presentation == .lyrics ? .lyrics : .cover)
                .sheet(item: playerPairingPresentation) { sheet in rootSheet(sheet) }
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
    }

    private var tabContent: some View {
        // Genuine native navigation: a system TabView replaces the custom
        // Liquid Glass capsule + separate circular Library control. The
        // system owns the tab bar, selection animation, safe-area reserve
        // and (on regular size class) the sidebar; per-tab navigation
        // state lives in each tab's own RoutedStack, kept alive by the tab
        // bar controller once visited.
        TabView(selection: $selectedTab) {
            Tab(AppTab.home.title, systemImage: AppTab.home.systemImage, value: .home) {
                RoutedStack { HomeView() }
            }
            Tab(AppTab.search.title, systemImage: AppTab.search.systemImage, value: .search) {
                RoutedStack {
                    SearchView(focusToken: searchFocusToken, isActive: selectedTab == .search)
                }
            }
            Tab(AppTab.library.title, systemImage: AppTab.library.systemImage, value: .library) {
                RoutedStack { LibraryView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewBottomAccessory {
            FloatingMiniPlayer(
                openPlayer: { if playerCover == nil { playerCover = .nowPlaying } },
                openRadio: { station in activeSheet = .radio(station) }
            )
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(AppTheme.accent)
    }

    private func performInitialSetup() async {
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
                .presentationDragIndicator(.visible)
        case .onboarding:
            TransferOnboardingSheet {
                activeSheet = nil
                openShare.present()
            }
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

private struct FloatingMiniPlayer: View {
    @EnvironmentObject private var status: NowPlayingStatus
    @ObservedObject private var radio = RadioPlaybackManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if status.currentId != nil {
                MiniPlayer(open: openPlayer)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: isVisible)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appearance.artworkColors") private var artworkColors = true
    let open: () -> Void

    @State private var artworkTint: Color?
    @State private var dragOffset: CGFloat = 0
    @State private var slideEdge: Edge = .trailing

    var body: some View {
        if let song = player.current {
            VStack(spacing: 0) {
                HStack(spacing: AppSpacing.sm) {
                    ZStack(alignment: .leading) {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: song.thumbnailUrl, size: Art.row, corner: AppRadius.sm)
                                .frame(width: 36, height: 36)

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

                    HStack(spacing: AppSpacing.xxs) {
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
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(AppTheme.primaryText)
                                }
                            }
                            .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                        .accessibilityIdentifier("mini-player-play-pause")

                        Button {
                            slideEdge = .trailing
                            Haptics.impact(.light)
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3, extraBounce: 0.04)) {
                                dragOffset = 0
                                player.next()
                            }
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.primaryText)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Next track")
                        .accessibilityIdentifier("mini-player-next-track")
                    }
                }
                .padding(.horizontal, AppSpacing.sm)
                .padding(.vertical, 6)
                .frame(minHeight: 44)

                ProgressReader { progress in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(AppTheme.adaptiveTint(from: artworkTint))
                            .frame(width: max(0, geo.size.width * CGFloat(progress.fraction)), height: 2, alignment: .leading)
                    }
                    .frame(height: 2)
                    .accessibilityHidden(true)
                }
            }
            .clipped()
            .contentShape(Rectangle())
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
            .task(id: song.thumbnailUrl) {
                await refreshTint(for: song)
            }
        }
    }

    private func refreshTint(for song: Song) async {
        guard artworkColors else {
            artworkTint = nil
            return
        }
        artworkTint = await ArtworkColorExtractor.shared.dominantColor(forArtwork: song.thumbnailUrl)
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
