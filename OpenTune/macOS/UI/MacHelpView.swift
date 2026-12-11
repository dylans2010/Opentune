import OpenTuneCore
import SwiftUI

enum MacHelpTopic: String, CaseIterable, Identifiable {
    case gettingStarted
    case library
    case playback
    case lyricsAndQueue
    case connect
    case social
    case shortcuts
    case about

    static let storageKey = "help.selectedTopic"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gettingStarted: return "Getting Started"
        case .library: return "Your Library"
        case .playback: return "Playback Controls"
        case .lyricsAndQueue: return "Lyrics & Queue"
        case .connect: return "Listenify Connect"
        case .social: return "Social & Sharing"
        case .shortcuts: return "Keyboard Shortcuts"
        case .about: return "About Listenify"
        }
    }

    var systemImage: String {
        switch self {
        case .gettingStarted: return "sparkles"
        case .library: return "music.note.list"
        case .playback: return "play.circle"
        case .lyricsAndQueue: return "quote.bubble"
        case .connect: return "laptopcomputer.and.iphone"
        case .social: return "person.2"
        case .shortcuts: return "keyboard"
        case .about: return "info.circle"
        }
    }
}

struct MacHelpView: View {
    @AppStorage(MacHelpTopic.storageKey) private var storedTopic = MacHelpTopic.gettingStarted.rawValue
    @State private var selection: MacHelpTopic = .gettingStarted

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Help") {
                    ForEach(MacHelpTopic.allCases) { topic in
                        Label(topic.title, systemImage: topic.systemImage)
                            .tag(topic)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 240)
        } detail: {
            MacHelpDetailView(topic: selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MacTheme.background)
        }
        .frame(minWidth: 620, minHeight: 460)
        .onAppear {
            selection = MacHelpTopic(rawValue: storedTopic) ?? .gettingStarted
        }
        .onChange(of: storedTopic) { _, newValue in
            if let topic = MacHelpTopic(rawValue: newValue) {
                selection = topic
            }
        }
        .onChange(of: selection) { _, newValue in
            storedTopic = newValue.rawValue
        }
    }
}

private struct MacHelpDetailView: View {
    let topic: MacHelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                HStack(spacing: MacSpacing.sm) {
                    Image(systemName: topic.systemImage)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(MacTheme.accent)
                    Text(topic.title)
                        .font(.title.weight(.bold))
                        .foregroundStyle(MacTheme.primaryText)
                }

                switch topic {
                case .gettingStarted:
                    MacHelpFeatureRow(
                        icon: "house",
                        title: "Home",
                        detail: "Your starting point — jump back into recent plays, playlists and picks built from your listening."
                    )
                    MacHelpFeatureRow(
                        icon: "magnifyingglass",
                        title: "Search",
                        detail: "Press ⌘F or choose Search in the sidebar to search your library by song, artist or album. Top results and sections update as you type."
                    )
                    MacHelpFeatureRow(
                        icon: "music.note.list",
                        title: "Library",
                        detail: "Songs, Liked, Playlists, Downloads and Recently Played live in the Library section of the sidebar."
                    )
                    MacHelpFeatureRow(
                        icon: "arrow.up.right.square",
                        title: "Now Playing",
                        detail: "Open Now Playing from the bottom player bar or with ⌘0. It's its own window — keep it open, pin it above other apps, and close the main window; your music keeps going."
                    )

                case .library:
                    MacHelpFeatureRow(
                        icon: "heart",
                        title: "Liked songs",
                        detail: "Tap the heart on any row, in the bottom bar, or in Now Playing to like a song. Liked songs are collected in Library → Liked."
                    )
                    MacHelpFeatureRow(
                        icon: "music.note.list",
                        title: "Playlists",
                        detail: "Your playlists appear in the sidebar. Drag songs with the context menu to add, reorder, or remove tracks."
                    )
                    MacHelpFeatureRow(
                        icon: "arrow.down.circle",
                        title: "Downloads",
                        detail: "Downloaded songs play offline and stream instantly. Find them under Library → Downloads."
                    )
                    MacHelpFeatureRow(
                        icon: "clock",
                        title: "Recently Played",
                        detail: "Everything you've played, in order — replay anything with a double-click."
                    )

                case .playback:
                    MacHelpFeatureRow(
                        icon: "playpause",
                        title: "Play / Pause",
                        detail: "Press the Space bar anywhere in the app to toggle playback, or use your keyboard's media keys — Listenify is the system Now Playing source."
                    )
                    MacHelpFeatureRow(
                        icon: "forward.fill",
                        title: "Skip",
                        detail: "⌘→ skips ahead, ⌘← restarts the track or goes back. The transport buttons do the same."
                    )
                    MacHelpFeatureRow(
                        icon: "speaker.wave.2",
                        title: "Volume",
                        detail: "⌘↑ and ⌘↓ nudge the volume; the slider is in the bottom player bar and in Now Playing."
                    )
                    MacHelpFeatureRow(
                        icon: "moon.zzz",
                        title: "Sleep Timer",
                        detail: "In Now Playing, the moon menu pauses playback after 15–60 minutes or at the end of the current track."
                    )
                    MacHelpFeatureRow(
                        icon: "gauge",
                        title: "Speed & Sound",
                        detail: "Change playback speed in Now Playing, and tune Lossless, Dolby Atmos, Spatial Audio and Audio Level in Settings → Playback."
                    )

                case .lyricsAndQueue:
                    MacHelpFeatureRow(
                        icon: "quote.bubble",
                        title: "Synced lyrics",
                        detail: "Open Now Playing and choose Lyrics. Lines highlight in time with the music and auto-scroll keeps the current line centered — turn it off any time."
                    )
                    MacHelpFeatureRow(
                        icon: "list.bullet",
                        title: "Up Next",
                        detail: "The Queue panel shows everything coming up. Drag to reorder, remove a track with the × on hover, or Clear the upcoming list."
                    )
                    MacHelpFeatureRow(
                        icon: "play.circle",
                        title: "Play from the queue",
                        detail: "Double-click any queued song to jump straight to it."
                    )

                case .connect:
                    MacHelpFeatureRow(
                        icon: "laptopcomputer.and.iphone",
                        title: "Pair your devices",
                        detail: "Open Listenify Connect in the sidebar and pick a nearby device. Confirm the 6-digit PIN on both devices — both must be on the same local network with Local Network access allowed."
                    )
                    MacHelpFeatureRow(
                        icon: "arrow.triangle.2.circlepath",
                        title: "Sync",
                        detail: "Paired devices sync your library and — optionally — settings like playback speed, autoplay and appearance."
                    )
                    MacHelpFeatureRow(
                        icon: "dot.radiowaves.left.and.right",
                        title: "Live presence",
                        detail: "See what's playing on your other devices from the sidebar or the Connect page, and hand playback off to this Mac."
                    )

                case .social:
                    MacHelpFeatureRow(
                        icon: "person.crop.circle.badge.plus",
                        title: "Listenify Account",
                        detail: "Sign in from Settings → General to unlock friends, shared playlists, messages and SharePlay. Local listening works without an account."
                    )
                    MacHelpFeatureRow(
                        icon: "waveform.badge.plus",
                        title: "Shared playlists",
                        detail: "Build a playlist live with friends. Start one from Now Playing's Social menu or the Social section."
                    )
                    MacHelpFeatureRow(
                        icon: "shareplay",
                        title: "SharePlay",
                        detail: "Listen together in real time — playback stays in sync for everyone in the session."
                    )
                    MacHelpFeatureRow(
                        icon: "dot.radiowaves.left.and.right",
                        title: "Music Drop",
                        detail: "Share the current song with nearby Listenify users over the local network."
                    )

                case .shortcuts:
                    MacHelpShortcutsTable()

                case .about:
                    MacHelpFeatureRow(
                        icon: "music.note",
                        title: Branding.appName,
                        detail: "\(Branding.tagline) Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))."
                    )
                    MacHelpLinkRow(
                        icon: "chevron.left.forwardslash.chevron.right",
                        title: "Source Code",
                        detail: "Listenify is developed in the open.",
                        url: Branding.repositoryURL
                    )
                }
            }
            .padding(MacSpacing.xl)
            .frame(maxWidth: 640, alignment: .leading)
        }
    }
}

private struct MacHelpFeatureRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some SwiftUI.View {
        HStack(alignment: .top, spacing: MacSpacing.md) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MacTheme.accent)
                .frame(width: 28, height: 28)
                .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(MacTheme.primaryText)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct MacHelpLinkRow: View {
    let icon: String
    let title: String
    let detail: String
    let url: URL

    @Environment(\.openURL) private var openURL

    var body: some SwiftUI.View {
        Button {
            openURL(url)
        } label: {
            HStack(alignment: .top, spacing: MacSpacing.md) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 28, height: 28)
                    .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(MacTheme.textAccent)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MacTheme.subtle)
                    }
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct MacHelpShortcutsTable: View {
    private struct Shortcut: Identifiable {
        let id = UUID()
        let keys: String
        let action: String
    }

    private let playback: [Shortcut] = [
        Shortcut(keys: "Space", action: "Play / Pause"),
        Shortcut(keys: "⌘→", action: "Next track"),
        Shortcut(keys: "⌘←", action: "Restart track / Previous"),
        Shortcut(keys: "⌘↑", action: "Volume up"),
        Shortcut(keys: "⌘↓", action: "Volume down"),
    ]

    private let app: [Shortcut] = [
        Shortcut(keys: "⌘F", action: "Search"),
        Shortcut(keys: "⌘0", action: "Show Now Playing"),
        Shortcut(keys: "⌘,", action: "Settings"),
        Shortcut(keys: "⌘W", action: "Close window"),
        Shortcut(keys: "⌘M", action: "Minimize"),
        Shortcut(keys: "⌘Q", action: "Quit Listenify"),
        Shortcut(keys: "⌘?", action: "Listenify Help"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            shortcutSection(title: "Playback", shortcuts: playback)
            shortcutSection(title: "App", shortcuts: app)

            Text("Media keys and the Now Playing controls in Control Center work even when every Listenify window is closed.")
                .font(.footnote)
                .foregroundStyle(MacTheme.subtle)
        }
    }

    private func shortcutSection(title: String, shortcuts: [Shortcut]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.headline)
                .foregroundStyle(MacTheme.primaryText)
                .padding(.bottom, MacSpacing.xs)

            ForEach(shortcuts) { shortcut in
                HStack {
                    Text(shortcut.action)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.primaryText)
                    Spacer()
                    Text(shortcut.keys)
                        .font(.subheadline.monospaced().weight(.medium))
                        .foregroundStyle(MacTheme.subtle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MacTheme.elevatedSurface.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .padding(.vertical, 5)

                if shortcut.id != shortcuts.last?.id {
                    Divider().opacity(0.35)
                }
            }
        }
        .padding(MacSpacing.md)
        .background(MacTheme.surface.opacity(0.5), in: RoundedRectangle(cornerRadius: MacRadius.md, style: .continuous))
    }
}
