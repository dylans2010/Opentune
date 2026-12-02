import AppKit
import OpenTuneCore
import SwiftUI

// MARK: - Spacing & Radius Tokens

enum MacSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
}

enum MacRadius {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let pill: CGFloat = 999
}

// MARK: - Accent Store & Theme

@MainActor
@Observable
final class MacAccentStore {
    static let shared = MacAccentStore()

    private(set) var preset: MacTheme.AccentPreset

    private init() {
        let defaults = UserDefaults.standard
        let raw = defaults.string(forKey: MacTheme.accentStorageKey)
            ?? defaults.string(forKey: MacTheme.legacyAccentStorageKey)
        preset = raw.flatMap(MacTheme.AccentPreset.init(rawValue:)) ?? .crimson
    }

    func select(_ preset: MacTheme.AccentPreset) {
        guard self.preset != preset else { return }
        self.preset = preset
        UserDefaults.standard.set(preset.rawValue, forKey: MacTheme.accentStorageKey)
        UserDefaults.standard.set(preset.rawValue, forKey: MacTheme.legacyAccentStorageKey)
        NotificationCenter.default.post(name: .openTuneMacAccentChanged, object: nil)
    }

    func reloadFromDefaults() {
        let defaults = UserDefaults.standard
        let raw = defaults.string(forKey: MacTheme.accentStorageKey)
            ?? defaults.string(forKey: MacTheme.legacyAccentStorageKey)
        let resolved = raw.flatMap(MacTheme.AccentPreset.init(rawValue:)) ?? .crimson
        if resolved != preset {
            preset = resolved
        }
    }
}

extension Notification.Name {
    static let openTuneMacAccentChanged = Notification.Name("openTuneMacAccentChanged")
    static let openTuneMacFocusSearch = Notification.Name("openTuneMacFocusSearch")
}

enum MacTheme {
    enum AccentPreset: String, CaseIterable, Identifiable, Codable, Sendable {
        case crimson
        case rose
        case coral
        case orange
        case amber
        case gold
        case lime
        case emerald
        case mint
        case teal
        case cyan
        case sky
        case blue
        case indigo
        case violet
        case purple
        case magenta
        case graphite

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .crimson: return "Crimson"
            case .rose: return "Rose"
            case .coral: return "Coral"
            case .orange: return "Orange"
            case .amber: return "Amber"
            case .gold: return "Gold"
            case .lime: return "Lime"
            case .emerald: return "Emerald"
            case .mint: return "Mint"
            case .teal: return "Teal"
            case .cyan: return "Cyan"
            case .sky: return "Sky"
            case .blue: return "Blue"
            case .indigo: return "Indigo"
            case .violet: return "Violet"
            case .purple: return "Purple"
            case .magenta: return "Magenta"
            case .graphite: return "Graphite"
            }
        }

        private var rgb: (red: CGFloat, green: CGFloat, blue: CGFloat) {
            switch self {
            case .crimson: return (1.0, 0.353, 0.396)
            case .rose: return (0.957, 0.247, 0.369)
            case .coral: return (1.0, 0.478, 0.380)
            case .orange: return (0.976, 0.451, 0.086)
            case .amber: return (0.961, 0.620, 0.043)
            case .gold: return (0.918, 0.702, 0.031)
            case .lime: return (0.518, 0.800, 0.086)
            case .emerald: return (0.133, 0.773, 0.490)
            case .mint: return (0.204, 0.827, 0.651)
            case .teal: return (0.078, 0.722, 0.651)
            case .cyan: return (0.024, 0.714, 0.831)
            case .sky: return (0.220, 0.741, 0.973)
            case .blue: return (0.231, 0.510, 0.965)
            case .indigo: return (0.388, 0.400, 0.945)
            case .violet: return (0.659, 0.333, 0.969)
            case .purple: return (0.576, 0.200, 0.918)
            case .magenta: return (0.851, 0.275, 0.937)
            case .graphite: return (0.557, 0.584, 0.627)
            }
        }

        var color: Color {
            Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
        }

        var nsColor: NSColor {
            NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1.0)
        }

        var textColor: Color {
            Color(nsColor: textNSColor)
        }

        var textNSColor: NSColor {
            let rgb = self.rgb
            return NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                if isDark {
                    return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1.0)
                }
                let k: CGFloat = 0.65
                return NSColor(srgbRed: rgb.red * k, green: rgb.green * k, blue: rgb.blue * k, alpha: 1.0)
            }
        }
    }

    static let accentStorageKey = "appearance.accent"
    static let legacyAccentStorageKey = "appearance.accentPreset"

    @MainActor
    static var currentPreset: AccentPreset {
        MacAccentStore.shared.preset
    }

    @MainActor
    static var accent: Color {
        currentPreset.color
    }

    @MainActor
    static var textAccent: Color {
        currentPreset.textColor
    }

    static let intelligenceColors: [Color] = [
        Color(red: 0.98, green: 0.58, blue: 0.24),
        Color(red: 0.94, green: 0.33, blue: 0.53),
        Color(red: 0.58, green: 0.42, blue: 0.96),
        Color(red: 0.26, green: 0.62, blue: 0.98),
    ]

    static var intelligenceGradient: LinearGradient {
        LinearGradient(colors: intelligenceColors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static let background = Color(nsColor: .windowBackgroundColor)
    static let secondaryBackground = Color(nsColor: .underPageBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let elevatedSurface = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor)
    static let primaryText = Color(nsColor: .labelColor)
    static let subtle = Color(nsColor: .secondaryLabelColor)
    static let tertiaryText = Color(nsColor: .tertiaryLabelColor)
    static let destructive = Color.red
    static let success = Color.green
}

enum MacType {
    static let pageTitle = Font.largeTitle.weight(.bold)
    static let sectionHeading = Font.title3.weight(.semibold)
    static let cardTitle = Font.headline
    static let songTitle = Font.body.weight(.medium)
    static let artist = Font.subheadline
    static let metadata = Font.caption
}

// MARK: - Liquid Glass Modifiers & Styles

struct MacGlassCardModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    var cornerRadius: CGFloat
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(tint ?? .clear, in: shape)
                .background(MacTheme.surface, in: shape)
                .overlay(
                    shape.stroke(
                        Color.primary.opacity(contrast == .increased ? 0.45 : 0.14),
                        lineWidth: 1
                    )
                )
        } else {
            content
                .glassEffect(resolvedGlass, in: shape)
        }
    }

    private var resolvedGlass: Glass {
        var glass = Glass.regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

struct MacGlassCapsule<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    var tint: Color?
    var interactive: Bool
    @ViewBuilder var content: () -> Content

    init(
        tint: Color? = nil,
        interactive: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.tint = tint
        self.interactive = interactive
        self.content = content
    }

    var body: some View {
        if reduceTransparency {
            content()
                .background(tint ?? .clear, in: Capsule())
                .background(MacTheme.surface, in: Capsule())
                .overlay(
                    Capsule().stroke(
                        Color.primary.opacity(contrast == .increased ? 0.45 : 0.14),
                        lineWidth: 1
                    )
                )
        } else {
            content()
                .glassEffect(resolvedGlass, in: Capsule())
        }
    }

    private var resolvedGlass: Glass {
        var glass = Glass.regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

struct MacGlassButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var tint: Color? = nil
    var cornerRadius: CGFloat = MacRadius.pill

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        configuration.label
            .padding(.horizontal, MacSpacing.sm)
            .padding(.vertical, MacSpacing.xs)
            .background {
                if prominent {
                    shape.fill((tint ?? MacTheme.accent).opacity(configuration.isPressed ? 0.82 : 0.95))
                }
            }
            .foregroundStyle(prominent ? Color.white : MacTheme.primaryText)
            .glassEffect(
                prominent
                    ? Glass.regular.tint(tint ?? MacTheme.accent).interactive()
                    : Glass.regular.interactive(),
                in: shape
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

extension View {
    func macGlassCard(
        cornerRadius: CGFloat = MacRadius.md,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(MacGlassCardModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }

    func macGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        MacGlassCapsule(tint: tint, interactive: interactive) { self }
    }
}

// MARK: - Artwork Image

struct MacArtworkImage: View {
    let urlString: String?
    var size: CGFloat = 48
    var cornerRadius: CGFloat = MacRadius.sm
    var pixelSize: Int? = nil

    @State private var image: NSImage?
    @State private var loadedKey: String?

    init(url: String?, size: CGFloat = 48, cornerRadius: CGFloat = MacRadius.sm, pixelSize: Int? = nil) {
        self.urlString = url
        self.size = size
        self.cornerRadius = cornerRadius
        self.pixelSize = pixelSize
    }

    private var targetURL: URL? {
        let px = pixelSize ?? (size <= 64 ? Art.row : size <= 240 ? Art.card : Art.header)
        return urlString.artworkAt(px)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(MacTheme.elevatedSurface)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity.animation(.easeInOut(duration: 0.18)))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: max(12, size * 0.34), weight: .medium))
                    .foregroundStyle(MacTheme.subtle)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(
            shape.stroke(MacTheme.hairline.opacity(0.5), lineWidth: 0.5)
        )
        .task(id: targetURL?.absoluteString ?? "") {
            guard let url = targetURL else {
                image = nil
                loadedKey = nil
                return
            }
            let key = url.absoluteString
            if loadedKey == key, image != nil { return }
            let px = pixelSize ?? (size <= 64 ? Art.row : size <= 240 ? Art.card : Art.header)
            let fetched = await MacArtworkCache.shared.image(for: url, maxPixelSize: px)
            if !Task.isCancelled {
                self.image = fetched
                self.loadedKey = key
            }
        }
    }
}

// MARK: - Live Equalizer Indicator

struct MacLiveEqualizerView: View {
    var isAnimating: Bool = true
    var color: Color = MacTheme.accent
    var barWidth: CGFloat = 3
    var maxHeight: CGFloat = 14

    @State private var phase = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            bar(minScale: 0.35, maxScale: 0.95, delay: 0.0)
            bar(minScale: 0.45, maxScale: 1.0, delay: 0.16)
            bar(minScale: 0.3, maxScale: 0.85, delay: 0.32)
        }
        .frame(height: maxHeight)
        .onAppear {
            if isAnimating {
                phase = true
            }
        }
        .onChange(of: isAnimating) { _, active in
            phase = active
        }
    }

    private func bar(minScale: CGFloat, maxScale: CGFloat, delay: Double) -> some View {
        RoundedRectangle(cornerRadius: barWidth / 2, style: .continuous)
            .fill(color)
            .frame(
                width: barWidth,
                height: maxHeight * (isAnimating ? (phase ? maxScale : minScale) : 0.35)
            )
            .animation(
                isAnimating
                    ? .easeInOut(duration: 0.45).repeatForever(autoreverses: true).delay(delay)
                    : .default,
                value: phase
            )
    }
}

// MARK: - Mac Song Row

struct MacSongRow: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    let song: Song
    var index: Int? = nil
    var isPlaying: Bool = false
    var showArtwork: Bool = true
    var subtitleOverride: String? = nil
    var onPlay: (() -> Void)? = nil
    var trailingAccessory: AnyView? = nil

    @State private var isHovered = false

    private var isCurrentTrack: Bool {
        isPlaying || player.currentSong?.videoId == song.videoId
    }

    private var isActivelyPlaying: Bool {
        isCurrentTrack && player.isPlaying
    }

    private var isLiked: Bool {
        library.isLiked(song)
    }

    private var isDownloaded: Bool {
        library.isDownloaded(song)
    }

    var body: some View {
        HStack(spacing: MacSpacing.sm) {
            if let index {
                ZStack {
                    if isHovered {
                        Button(action: triggerPlay) {
                            Image(systemName: isActivelyPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MacTheme.accent)
                        }
                        .buttonStyle(.plain)
                    } else if isCurrentTrack {
                        MacLiveEqualizerView(isAnimating: isActivelyPlaying, color: MacTheme.accent)
                    } else {
                        Text("\(index + 1)")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(MacTheme.subtle)
                    }
                }
                .frame(width: 28, alignment: .center)
            }

            if showArtwork {
                ZStack {
                    MacArtworkImage(url: song.thumbnailUrl, size: 42, cornerRadius: MacRadius.xs)
                    if index == nil && (isHovered || isCurrentTrack) {
                        RoundedRectangle(cornerRadius: MacRadius.xs, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                        if isActivelyPlaying && !isHovered {
                            MacLiveEqualizerView(isAnimating: true, color: .white, barWidth: 2.5, maxHeight: 12)
                        } else {
                            Button(action: triggerPlay) {
                                Image(systemName: isActivelyPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(width: 42, height: 42)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: MacSpacing.xxs) {
                    Text(song.title)
                        .font(MacType.songTitle)
                        .foregroundStyle(isCurrentTrack ? MacTheme.textAccent : MacTheme.primaryText)
                        .lineLimit(1)

                    if song.isExplicit == true {
                        Text("E")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(MacTheme.subtle)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(MacTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 3))
                    }
                }

                Text(subtitleOverride ?? song.artist)
                    .font(MacType.artist)
                    .foregroundStyle(MacTheme.subtle)
                    .lineLimit(1)
            }

            Spacer(minLength: MacSpacing.sm)

            if isDownloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
                    .help("Downloaded")
            }

            Button {
                library.toggleLike(song)
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isLiked ? MacTheme.accent : MacTheme.subtle)
                    .opacity(isLiked || isHovered ? 1 : 0)
            }
            .buttonStyle(.plain)
            .help(isLiked ? "Unlike" : "Like")

            if let durationText = song.durationText, !durationText.isEmpty {
                Text(durationText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacTheme.subtle)
                    .frame(minWidth: 38, alignment: .trailing)
            }

            if let trailingAccessory {
                trailingAccessory
            }
        }
        .padding(.horizontal, MacSpacing.sm)
        .padding(.vertical, MacSpacing.xs)
        .background(
            RoundedRectangle(cornerRadius: MacRadius.sm, style: .continuous)
                .fill(isHovered ? MacTheme.elevatedSurface.opacity(0.75) : (isCurrentTrack ? MacTheme.accent.opacity(0.08) : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2) {
            triggerPlay()
        }
        .contextMenu {
            songContextMenu
        }
    }

    private func triggerPlay() {
        if isCurrentTrack {
            player.togglePlayPause()
        } else if let onPlay {
            onPlay()
        } else {
            player.play(song)
        }
    }

    @ViewBuilder
    private var songContextMenu: some View {
        Button {
            if let onPlay {
                onPlay()
            } else {
                player.play(song)
            }
        } label: {
            Label("Play Now", systemImage: "play.fill")
        }

        Button {
            player.playNext(song)
        } label: {
            Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }

        Button {
            player.enqueue(song)
        } label: {
            Label("Add to Queue", systemImage: "text.badge.plus")
        }

        Divider()

        Button {
            library.toggleLike(song)
        } label: {
            Label(isLiked ? "Unlike" : "Like", systemImage: isLiked ? "heart.slash" : "heart")
        }

        Menu {
            if library.playlists.isEmpty {
                Text("No Playlists")
            } else {
                ForEach(library.playlists) { playlist in
                    Button(playlist.name) {
                        library.add([song], to: playlist)
                    }
                }
            }
        } label: {
            Label("Add to Playlist", systemImage: "music.note.list")
        }

        Divider()

        if isDownloaded {
            Button(role: .destructive) {
                library.removeDownload(song)
            } label: {
                Label("Remove Download", systemImage: "trash")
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
