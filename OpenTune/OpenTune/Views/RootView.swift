import OpenTuneCore
import OpenShare
import SwiftUI
import UIKit

enum AppTab: String, CaseIterable, Identifiable {
    case home
    case search
    case library
    case recentlyPlayed
    case downloads
    case statistics
    case settings

    var id: String { rawValue }

    static let primary: [AppTab] = [.home, .search, .library]
    static let secondary: [AppTab] = [.recentlyPlayed, .downloads, .statistics, .settings]

    var librarySection: LibraryView.Tab? {
        switch self {
        case .recentlyPlayed: return .recentlyPlayed
        case .downloads: return .downloads
        case .statistics: return .statistics
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .home: return "Home"
        case .search: return "Search"
        case .library: return "Library"
        case .recentlyPlayed: return "Recently Played"
        case .downloads: return "Downloads"
        case .statistics: return "Statistics"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "square.stack.fill"
        case .recentlyPlayed: return "clock.arrow.circlepath"
        case .downloads: return "arrow.down.circle.fill"
        case .statistics: return "chart.bar.xaxis"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var openShare: OpenShareCenter
    @AppStorage("transfer.onboardingShown") private var transferOnboardingShown = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("general.restoreSession") private var restoreSession = true
    @AppStorage("appearance.colorScheme") private var colorSchemeSetting = "system"
    @State private var selectedTab: AppTab
    @State private var mountedTabs: Set<AppTab>
    @State private var searchFocusToken = 0
    @State private var didRestoreSession = false
    @State private var activeSheet: RootSheet?

    private enum RootSheet: Identifiable {
        case player(lyrics: Bool)
        case playlist(id: String)
        case transfer(OpenShareCenter.Presentation)
        case onboarding

        var id: String {
            switch self {
            case .player: return "player"
            case .playlist(let id): return "playlist-\(id)"
            case .transfer(let presentation): return "transfer-\(presentation.id.uuidString)"
            case .onboarding: return "onboarding"
            }
        }
    }

    private var activeSheetID: String? { activeSheet?.id }

    init() {
        let raw = UserDefaults.standard.string(forKey: "general.startupTab") ?? AppTab.home.rawValue
        let saved = AppTab(rawValue: raw) ?? .home
        let initial = AppTab.primary.contains(saved) ? saved : .home
        _selectedTab = State(initialValue: initial)
        _mountedTabs = State(initialValue: [initial])
    }

    var body: some View {
        HStack(spacing: 0) {
            if horizontalSizeClass == .regular {
                sidebar
                Divider()
            }
            destinationContent
        }
        .motionArtworkCovered(activeSheet != nil)
        .sheet(item: $activeSheet) { sheet in rootSheet(sheet) }
        .onChange(of: openShare.presentation?.id) { _, newID in
            if newID != nil, let presentation = openShare.presentation {
                activeSheet = .transfer(presentation)
            }
        }
        .onChange(of: activeSheetID) { oldID, _ in
            if oldID?.hasPrefix("transfer-") == true {
                openShare.presentation = nil
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            mountedTabs.insert(newTab)
        }
        .onChange(of: horizontalSizeClass) { _, sizeClass in
            if sizeClass != .regular, AppTab.secondary.contains(selectedTab) {
                selectedTab = .home
            }
        }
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
            activeSheet = .player(lyrics: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneShowLyrics)) { _ in
            activeSheet = .player(lyrics: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneOpenPlaylist)) { note in
            guard let id = note.userInfo?["playlistId"] as? String else { return }
            activeSheet = .playlist(id: id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneOpenTransfer)) { _ in
            openShare.present()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneFocusSearch)) { note in
            focusSearch(query: note.userInfo?["query"] as? String)
        }
        .task {
            await performInitialSetup()
        }
    }

    private func performInitialSetup() async {
        await NetworkMonitor.shared.start()
        if !transferOnboardingShown {
            transferOnboardingShown = true
            if library.playlists.isEmpty && library.liked.isEmpty && openShare.presentation == nil {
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
        case .player(let lyrics):
            PlayerView(initialPane: lyrics ? .lyrics : .cover)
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
        }
    }

    /// The three primary destinations plus the regular-size-class secondary
    /// destinations. Every destination keeps its own mounted RoutedStack (and
    /// therefore its own NavigationPath and scroll position) once first
    /// visited, so switching destinations never loses navigation history.
    private var destinationContent: some View {
        ZStack {
            if mountedTabs.contains(.home) {
                RoutedStack { HomeView() }
                    .destinationVisibility(selectedTab == .home)
            }
            if mountedTabs.contains(.search) {
                RoutedStack {
                    SearchView(focusToken: searchFocusToken, isActive: selectedTab == .search)
                }
                .destinationVisibility(selectedTab == .search)
            }
            if mountedTabs.contains(.library) {
                RoutedStack { LibraryView() }
                    .destinationVisibility(selectedTab == .library)
            }
            if horizontalSizeClass == .regular {
                ForEach(AppTab.secondary) { tab in
                    if mountedTabs.contains(tab) {
                        secondaryDestination(tab)
                            .destinationVisibility(selectedTab == tab)
                    }
                }
            }
        }
        // The floating mini player + capsule nav reserve their own space via
        // the safe area, so every scroll root inside the stacks clears them
        // (on top of its own bottomScrollClearance breathing room).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            floatingBottomBar
        }
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            Section("Browse") {
                ForEach(AppTab.primary) { tab in
                    Label(tab.title, systemImage: tab.systemImage)
                        .tag(tab)
                }
            }
            Section("Your Music") {
                ForEach(AppTab.secondary) { tab in
                    Label(tab.title, systemImage: tab.systemImage)
                        .tag(tab)
                }
            }
        }
        .listStyle(.sidebar)
        .frame(minWidth: 240, idealWidth: 280, maxWidth: 320)
    }

    private var sidebarSelection: Binding<AppTab?> {
        Binding(
            get: { selectedTab },
            set: { if let tab = $0 { choose(tab) } }
        )
    }

    /// Floating controls: the mini player (when something is playing) sits
    /// immediately above the navigation capsule. On regular size class the
    /// sidebar is the navigation, so only the mini player floats there.
    private var floatingBottomBar: some View {
        VStack(spacing: AppSpacing.sm) {
            FloatingMiniPlayer(open: { activeSheet = .player(lyrics: false) })
            if horizontalSizeClass != .regular {
                PrimaryCapsuleNav(selectedTab: $selectedTab, onSelect: choose)
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.bottom, AppSpacing.xs)
    }

    private func choose(_ tab: AppTab) {
        guard tab != selectedTab else { return }
        Haptics.selection()
        selectedTab = tab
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

    @ViewBuilder
    private func secondaryDestination(_ tab: AppTab) -> some View {
        if tab == .settings {
            RoutedStack { AppearanceView() }
        } else {
            RoutedStack {
                LibraryView(initialSection: tab.librarySection)
            }
        }
    }
}

/// The primary navigation: one shared Liquid Glass capsule holding Home and
/// Search (labels + SF Symbols, sliding accent pill for the selected item),
/// with a separate circular Liquid Glass Library control beside it.
private struct PrimaryCapsuleNav: View {
    @Binding var selectedTab: AppTab
    var onSelect: (AppTab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            HStack(spacing: 2) {
                capsuleItem(.home)
                capsuleItem(.search)
            }
            .padding(4)
            .liquidGlass(in: Capsule(), interactive: true)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selectedTab)

            Button {
                onSelect(.library)
            } label: {
                Image(systemName: AppTab.library.systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(selectedTab == .library ? AppTheme.textAccent : AppTheme.primaryText)
                    .frame(width: 52, height: 52)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .liquidGlass(in: Circle(), tint: selectedTab == .library ? AppTheme.accent.opacity(0.20) : nil, interactive: true)
            .accessibilityLabel("Library")
            .accessibilityAddTraits(selectedTab == .library ? .isSelected : [])
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func capsuleItem(_ tab: AppTab) -> some View {
        Button {
            onSelect(tab)
        } label: {
            Label(tab.title, systemImage: tab.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selectedTab == tab ? AppTheme.textAccent : AppTheme.primaryText)
                .padding(.horizontal, AppSpacing.md)
                .frame(minHeight: 44)
                .background {
                    if selectedTab == tab {
                        Capsule()
                            .fill(AppTheme.accent.opacity(0.18))
                            .matchedGeometryEffect(id: "primary-nav-selection", in: selectionNamespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
    }
}

private struct FloatingMiniPlayer: View {
    @EnvironmentObject private var status: NowPlayingStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let open: () -> Void

    var body: some View {
        Group {
            if status.currentId != nil {
                MiniPlayer(open: open)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: status.currentId != nil)
    }
}

private struct DestinationVisibilityModifier: ViewModifier {
    let isVisible: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
            .disabled(!isVisible)
    }
}

private extension View {
    func destinationVisibility(_ isVisible: Bool) -> some View {
        modifier(DestinationVisibilityModifier(isVisible: isVisible))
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
    @AppStorage("appearance.artworkColors") private var artworkColors = true
    let open: () -> Void

    @State private var artworkTint: Color?

    var body: some View {
        if let song = player.current {
            VStack(spacing: 0) {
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

                    Spacer(minLength: 4)

                    HStack(spacing: AppSpacing.xxs) {
                        Button {
                            Haptics.impact(.light)
                            player.toggle()
                        } label: {
                            ZStack {
                                Circle()
                                    .stroke(AppTheme.separator, lineWidth: 2.5)
                                ProgressReader { progress in
                                    Circle()
                                        .trim(from: 0, to: progress.fraction)
                                        .stroke(AppTheme.adaptiveTint(from: artworkTint), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }
                                if player.isBuffering && !player.isPlaying {
                                    ProgressView()
                                        .scaleEffect(0.7)
                                } else {
                                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(AppTheme.primaryText)
                                }
                            }
                            .frame(width: 34, height: 34)
                            .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                        .accessibilityIdentifier("mini-player-play-pause")

                        Button {
                            Haptics.impact(.light)
                            player.next()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 13, weight: .semibold))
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
            .contentShape(Rectangle())
            .onTapGesture {
                Haptics.selection()
                open()
            }
            .gesture(
                DragGesture(minimumDistance: 20).onEnded { value in
                    if value.translation.height < -30 {
                        Haptics.selection()
                        open()
                    } else if value.translation.width < -60 {
                        Haptics.impact(.light)
                        player.next()
                    } else if value.translation.width > 60 {
                        Haptics.impact(.light)
                        player.previous()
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
