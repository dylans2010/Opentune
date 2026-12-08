import OpenTuneCore
import Photos
import SwiftUI
import UIKit

enum ScreenshotShareContext: Equatable {
    case song(Song)
    case lyrics(Song, lines: [String], focus: Int, startsInLyrics: Bool = true)
    case playlist(title: String, owner: String, coverURL: String?, customCover: URL?, songs: [Song])
    case artist(name: String, imageURL: String?, songs: [Song])
}

@MainActor
@Observable
final class ScreenshotShareCenter {
    static let shared = ScreenshotShareCenter()

    private var stack: [(id: UUID, context: ScreenshotShareContext)] = []
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {}

    var current: ScreenshotShareContext? { stack.last?.context }

    func push(_ context: ScreenshotShareContext, id: UUID) {
        stack.removeAll { $0.id == id }
        stack.append((id, context))
    }

    func pop(_ id: UUID) {
        stack.removeAll { $0.id == id }
    }

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { ScreenshotShareCenter.shared.screenshotTaken() }
        }
    }

    private func screenshotTaken() {
        guard let context = current, let top = Self.topViewController(),
              !(top is UISharePlaylistData), !(top is UIShareLyricsData) else { return }
        let controller: UIViewController
        switch context {
        case .song, .lyrics:
            controller = UIShareLyricsData(context: context)
        case .playlist, .artist:
            controller = UISharePlaylistData(context: context)
        }
        controller.modalPresentationStyle = .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 32
        }
        Haptics.impact(.light)
        top.present(controller, animated: true)
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

private struct ScreenshotShareContextModifier: ViewModifier {
    let context: ScreenshotShareContext?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { update() }
            .onChange(of: context) { _, _ in update() }
            .onDisappear { ScreenshotShareCenter.shared.pop(id) }
    }

    private func update() {
        if let context { ScreenshotShareCenter.shared.push(context, id: id) } else { ScreenshotShareCenter.shared.pop(id) }
    }
}

extension View {
    func screenshotShareContext(_ context: ScreenshotShareContext?) -> some View {
        modifier(ScreenshotShareContextModifier(context: context))
    }

    func screenshotSharing() -> some View {
        onAppear { ScreenshotShareCenter.shared.start() }
    }
}

final class UIShareLyricsData: UIHostingController<ShareLyricsDataView> {
    init(context: ScreenshotShareContext) {
        super.init(rootView: ShareLyricsDataView(context: context))
        overrideUserInterfaceStyle = .dark
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) { fatalError() }
}

final class UISharePlaylistData: UIHostingController<SharePlaylistDataView> {
    init(context: ScreenshotShareContext) {
        super.init(rootView: SharePlaylistDataView(context: context))
        overrideUserInterfaceStyle = .dark
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) { fatalError() }
}

enum ShareCardPalette: Hashable {
    case artwork, gradient, black, custom

    func fill(base: Color, custom: Color) -> AnyShapeStyle {
        switch self {
        case .artwork: return AnyShapeStyle(base)
        case .gradient: return AnyShapeStyle(LinearGradient(colors: [base, base.mix(with: .black, by: 0.7)], startPoint: .top, endPoint: .bottom))
        case .black: return AnyShapeStyle(Color(white: 0.06))
        case .custom: return AnyShapeStyle(custom)
        }
    }
}

struct ShareCardImages {
    var main: UIImage?
    var rows: [String: UIImage] = [:]

    static func load(main: String?, customMain: URL? = nil, rows: [String]) async -> ShareCardImages {
        var result = ShareCardImages()
        if let customMain, let image = UIImage(contentsOfFile: customMain.path) {
            result.main = image
        } else if let main, let url = Optional(main).artworkAt(Art.player) {
            result.main = await ArtworkImageCache.shared.image(for: url, maxPixelSize: Art.player)
        }
        for string in rows {
            guard result.rows[string] == nil, let url = Optional(string).artworkAt(Art.row) else { continue }
            result.rows[string] = await ArtworkImageCache.shared.image(for: url, maxPixelSize: Art.row)
        }
        return result
    }
}

struct ShareCardSwatches: View {
    @Binding var palette: ShareCardPalette
    @Binding var custom: Color
    let base: Color

    var body: some View {
        HStack(spacing: 14) {
            swatch(.artwork, fill: AnyShapeStyle(base))
            swatch(.gradient, fill: AnyShapeStyle(LinearGradient(colors: [base, .black], startPoint: .top, endPoint: .bottom)))
            swatch(.black, fill: AnyShapeStyle(Color.black))
            ZStack {
                ColorPicker("", selection: $custom, supportsOpacity: false)
                    .labelsHidden()
                    .opacity(0.015)
                Image(systemName: "eyedropper.halffull")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(palette == .custom ? custom : Color.white.opacity(0.1), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(palette == .custom ? 1 : 0.5), lineWidth: palette == .custom ? 2.5 : 1.5))
                    .allowsHitTesting(false)
            }
            .frame(width: 40, height: 40)
            .onChange(of: custom) { _, _ in palette = .custom }
            .accessibilityLabel("Custom color")
        }
    }

    private func swatch(_ value: ShareCardPalette, fill: AnyShapeStyle) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.snappy(duration: 0.22)) { palette = value }
        } label: {
            Circle()
                .fill(fill)
                .frame(width: 34, height: 34)
                .padding(3)
                .overlay(Circle().strokeBorder(.white, lineWidth: palette == value ? 2.5 : 0))
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: palette == value ? 0 : 1).padding(3))
        }
        .buttonStyle(.plain)
    }
}

struct ShareCardActions: View {
    let render: @MainActor () -> UIImage?
    @State private var saved = false
    @State private var copied = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    save()
                } label: {
                    Label(saved ? "Saved" : "Save Image", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .contentTransition(.symbolEffect(.replace))
                }
                .liquidGlassButton(prominent: true)
                Button {
                    guard let image = render() else { return }
                    UIPasteboard.general.image = image
                    copied = true
                    Haptics.notification(.success)
                } label: {
                    Label(copied ? "Copied" : "Copy Image", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .contentTransition(.symbolEffect(.replace))
                }
                .liquidGlassButton(prominent: false)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func save() {
        guard let image = render() else { return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            Task { @MainActor in
                guard status == .authorized || status == .limited else {
                    error = String(localized: "Allow Listenify to add photos in Settings to save cards.")
                    return
                }
                UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                saved = true
                Haptics.notification(.success)
            }
        }
    }
}

@MainActor
func renderShareCard<V: View>(_ view: V, width: CGFloat) -> UIImage? {
    let renderer = ImageRenderer(content: view.frame(width: width).environment(\.colorScheme, .dark))
    renderer.scale = 3
    return renderer.uiImage
}

private struct ShareBrand: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "music.note")
                .font(.system(size: 11, weight: .bold))
            Text("Listenify")
                .font(.system(size: 13, weight: .bold))
        }
        .foregroundStyle(.white)
    }
}

private struct CardArtwork: View {
    let image: UIImage?
    var corner: CGFloat = 8

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(.white.opacity(0.12)).overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.5)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct ShareLyricsDataView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case song = "Song", lyrics = "Lyrics"
        var id: String { rawValue }
    }

    let context: ScreenshotShareContext
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode
    @State private var palette: ShareCardPalette = .artwork
    @State private var custom = Color.purple
    @State private var base = Color(white: 0.2)
    @State private var images = ShareCardImages()
    @State private var selected: Set<Int>
    @State private var lyricSize: CGFloat = 26
    @State private var lyricAlignment: TextAlignment = .leading

    init(context: ScreenshotShareContext) {
        self.context = context
        if case let .lyrics(_, lines, focus, startsInLyrics) = context {
            _mode = State(initialValue: startsInLyrics ? .lyrics : .song)
            let start = max(0, min(focus, max(0, lines.count - 1)))
            _selected = State(initialValue: Set((start..<min(lines.count, start + 3)).filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }))
        } else {
            _mode = State(initialValue: .song)
            _selected = State(initialValue: [])
        }
    }

    private var song: Song {
        switch context {
        case let .song(song), let .lyrics(song, _, _, _): return song
        default: return Song(videoId: "", title: "", artist: "")
        }
    }

    private var lines: [String] {
        if case let .lyrics(_, lines, _, _) = context { return lines }
        return []
    }

    private var chosenLines: [String] {
        selected.sorted().compactMap { lines.indices.contains($0) ? lines[$0] : nil }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text(mode == .song ? "Style Your Song" : "Style Your Lyrics")
                    .font(.headline)
                    .padding(.top, 22)
                card
                    .frame(width: 300)
                    .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
                    .id(mode)
                    .transition(.asymmetric(insertion: .scale(scale: 0.96).combined(with: .opacity), removal: .opacity))
                if !lines.isEmpty {
                    Picker("Card", selection: $mode.animation(.snappy(duration: 0.28))) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
                ShareCardSwatches(palette: $palette, custom: $custom, base: base)
                if mode == .lyrics { lyricEditor }
                ShareCardActions { renderShareCard(card, width: 300) }
                    .padding(.horizontal, 20)
            }
            .padding(.bottom, 30)
        }
        .background(Color(white: 0.08).ignoresSafeArea())
        .task {
            images = await ShareCardImages.load(main: song.thumbnailUrl, rows: [])
            if let color = await ArtworkColorExtractor.shared.dominantColor(forArtwork: song.thumbnailUrl) {
                withAnimation { base = color }
            }
        }
    }

    @ViewBuilder
    private var card: some View {
        switch mode {
        case .song: songCard
        case .lyrics: lyricsCard
        }
    }

    private var songCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardArtwork(image: images.main, corner: 6)
                .aspectRatio(1, contentMode: .fit)
            Text(song.title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
            Text(song.artist)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            ShareBrand().padding(.top, 6)
        }
        .padding(16)
        .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(18)
        .background(palette.fill(base: base, custom: custom), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var lyricsCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                CardArtwork(image: images.main, corner: 4)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Text(song.artist).font(.system(size: 12)).opacity(0.8).lineLimit(1)
                }
            }
            Text(chosenLines.isEmpty ? song.title : chosenLines.joined(separator: "\n"))
                .font(.system(size: lyricSize, weight: .heavy))
                .multilineTextAlignment(lyricAlignment)
                .frame(maxWidth: .infinity, alignment: lyricAlignment == .center ? .center : (lyricAlignment == .trailing ? .trailing : .leading))
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(0.5)
            ShareBrand()
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(minHeight: 380, alignment: .topLeading)
        .background(palette.fill(base: base, custom: custom), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var lyricEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose up to 6 lines").font(.subheadline.weight(.semibold))
                Spacer()
                Picker("Alignment", selection: $lyricAlignment) {
                    Image(systemName: "text.alignleft").tag(TextAlignment.leading)
                    Image(systemName: "text.aligncenter").tag(TextAlignment.center)
                    Image(systemName: "text.alignright").tag(TextAlignment.trailing)
                }
                .pickerStyle(.segmented)
                .frame(width: 130)
            }
            HStack {
                Image(systemName: "textformat.size.smaller")
                Slider(value: $lyricSize, in: 16...36)
                Image(systemName: "textformat.size.larger")
            }
            .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button {
                            Haptics.selection()
                            withAnimation(.snappy(duration: 0.2)) {
                                if selected.contains(index) {
                                    selected.remove(index)
                                } else if selected.count < 6 {
                                    selected.insert(index)
                                }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected.contains(index) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(index) ? AppTheme.accent : .secondary)
                                Text(line)
                                    .font(.callout)
                                    .foregroundStyle(selected.contains(index) ? .primary : .secondary)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(.horizontal, 20)
    }
}

struct SharePlaylistDataView: View {
    enum Template: Int, CaseIterable, Identifiable {
        case list, poster, mosaic
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .list: return String(localized: "List")
            case .poster: return String(localized: "Poster")
            case .mosaic: return String(localized: "Mosaic")
            }
        }
    }

    let context: ScreenshotShareContext
    @State private var template: Template = .list
    @State private var palette: ShareCardPalette = .artwork
    @State private var custom = Color.indigo
    @State private var base = Color(white: 0.2)
    @State private var images = ShareCardImages()
    @State private var rowCount = 4

    private var title: String {
        switch context {
        case let .playlist(title, _, _, _, _): return title
        case let .artist(name, _, _): return name
        default: return ""
        }
    }

    private var subtitle: String {
        switch context {
        case let .playlist(_, owner, _, _, _): return String(localized: "Playlist by \(owner)")
        case .artist: return String(localized: "Artist")
        default: return ""
        }
    }

    private var songs: [Song] {
        switch context {
        case let .playlist(_, _, _, _, songs), let .artist(_, _, songs): return songs
        default: return []
        }
    }

    private var coverURL: String? {
        switch context {
        case let .playlist(_, _, cover, _, _): return cover
        case let .artist(_, image, _): return image
        default: return nil
        }
    }

    private var customCover: URL? {
        if case let .playlist(_, _, _, custom, _) = context { return custom }
        return nil
    }

    private var isArtist: Bool {
        if case .artist = context { return true }
        return false
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text(isArtist ? "Style Your Artist Card" : "Style Your Playlist Card")
                    .font(.headline)
                    .padding(.top, 22)
                TabView(selection: $template) {
                    ForEach(Template.allCases) { template in
                        card(template)
                            .frame(width: 320)
                            .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
                            .tag(template)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 440)
                HStack(spacing: 8) {
                    ForEach(Template.allCases) { item in
                        Button {
                            withAnimation(.snappy(duration: 0.3)) { template = item }
                        } label: {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .foregroundStyle(template == item ? .black : .white)
                                .background(template == item ? Color.white : Color.white.opacity(0.1), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                ShareCardSwatches(palette: $palette, custom: $custom, base: base)
                if template == .list, songs.count > 3 {
                    Stepper("Songs on card: \(rowCount)", value: $rowCount, in: 3...min(6, songs.count))
                        .padding(.horizontal, 24)
                }
                ShareCardActions { renderShareCard(card(template), width: 320) }
                    .padding(.horizontal, 20)
            }
            .padding(.bottom, 30)
        }
        .background(Color(white: 0.08).ignoresSafeArea())
        .task {
            images = await ShareCardImages.load(main: coverURL, customMain: customCover, rows: songs.prefix(6).compactMap(\.thumbnailUrl) + mosaicTiles)
            if let customCover, let color = await ArtworkColorExtractor.shared.playlistCoverColor(fileURL: customCover) {
                withAnimation { base = color }
            } else if let color = await ArtworkColorExtractor.shared.colorPlaylistViewBackdrop(songs.prefix(4).compactMap(\.thumbnailUrl).isEmpty ? [coverURL].compactMap { $0 } : Array(songs.prefix(4).compactMap(\.thumbnailUrl))) {
                withAnimation { base = color }
            }
        }
    }

    @ViewBuilder
    private func card(_ template: Template) -> some View {
        switch template {
        case .list: listCard
        case .poster: posterCard
        case .mosaic: mosaicCard
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            CardArtwork(image: images.main ?? songs.first?.thumbnailUrl.flatMap { images.rows[$0] }, corner: isArtist ? 60 : 6)
                .frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 20, weight: .bold)).lineLimit(2)
                Text(subtitle).font(.system(size: 13)).opacity(0.8)
            }
            Spacer(minLength: 0)
        }
    }

    private var listCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(songs.prefix(rowCount).enumerated()), id: \.offset) { _, song in
                    HStack(spacing: 10) {
                        CardArtwork(image: song.thumbnailUrl.flatMap { images.rows[$0] }, corner: 3)
                            .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Text(song.artist).font(.system(size: 12)).opacity(0.7).lineLimit(1)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                ShareBrand()
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .padding(10)
        .background(palette.fill(base: base, custom: custom), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var posterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardArtwork(image: images.main ?? songs.first?.thumbnailUrl.flatMap { images.rows[$0] }, corner: isArtist ? 150 : 8)
                .aspectRatio(1, contentMode: .fit)
            Text(title).font(.system(size: 24, weight: .heavy)).lineLimit(2)
            Text(isArtist ? subtitle : "\(subtitle) · \(songs.count) songs").font(.system(size: 13)).opacity(0.8)
            ShareBrand()
        }
        .foregroundStyle(.white)
        .padding(20)
        .background(palette.fill(base: base, custom: custom), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var mosaicTiles: [String] {
        var seenAlbums = Set<String>()
        var seenArtwork = Set<String>()
        var tiles: [String] = []
        for song in songs {
            guard let url = song.thumbnailUrl, !url.isEmpty else { continue }
            let artworkKey = Optional(url).artworkAt(Art.row)?.absoluteString ?? url
            guard !seenArtwork.contains(artworkKey) else { continue }
            if let album = (song.albumId ?? song.albumName)?.lowercased(), !album.isEmpty {
                guard seenAlbums.insert(album).inserted else { continue }
            }
            seenArtwork.insert(artworkKey)
            tiles.append(url)
            if tiles.count == 4 { break }
        }
        return tiles
    }

    private var mosaicCard: some View {
        let tiles = mosaicTiles
        return VStack(alignment: .leading, spacing: 14) {
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    CardArtwork(image: tiles.indices.contains(0) ? images.rows[tiles[0]] : nil, corner: 0)
                    CardArtwork(image: tiles.indices.contains(1) ? images.rows[tiles[1]] : nil, corner: 0)
                }
                GridRow {
                    CardArtwork(image: tiles.indices.contains(2) ? images.rows[tiles[2]] : nil, corner: 0)
                    CardArtwork(image: tiles.indices.contains(3) ? images.rows[tiles[3]] : nil, corner: 0)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 12)).opacity(0.75)
                }
                Spacer()
                ShareBrand()
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(palette.fill(base: base, custom: custom), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
