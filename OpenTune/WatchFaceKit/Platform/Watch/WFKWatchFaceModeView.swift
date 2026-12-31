import ImageIO
import SwiftUI
import WatchFaceKitCore
import WatchKit

/// Watch Face Mode: a full-screen Listenify face drawn by the watch app,
/// with the clock, chosen artwork, colors, assigned complications and
/// playback controls. It is an app screen, not a system watch face, and works
/// on Apple Watch SE models without Always-On Display (where
/// `isLuminanceReduced` simply stays false).
struct WFKWatchFaceModeView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @EnvironmentObject private var playback: LWPlaybackManager
    @ObservedObject private var manager = WFKManager.shared
    @ObservedObject private var integration = WFKWatchIntegration.shared
    @ObservedObject private var artworkCache = LWArtworkCache.shared
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    @State private var selectedDesignID: String?
    @State private var showFacesSheet = false
    @State private var showInstallSheet = false
    @State private var designImage: CGImage?
    @State private var loadedImageKey: String?
    @State private var didRequestArtwork = false

    private var activeDesign: WFKWatchFace? {
        if let selectedDesignID, let picked = manager.design(id: selectedDesignID) { return picked }
        return manager.designs.first(where: { $0.isFavorite }) ?? manager.designs.first
    }

    private var template: WFKFaceTemplate? {
        activeDesign.flatMap { manager.template(id: $0.templateID) }
    }

    var body: some View {
        Group {
            if !integration.isFeatureEnabled {
                unavailableState(
                    symbol: "applewatch.slash",
                    title: "Watch Face Mode Is Off",
                    message: "Create Watch Face is turned off on your iPhone. Saved designs and installed watch faces stay as they are."
                )
            } else if manager.designs.isEmpty {
                VStack(spacing: 8) {
                    unavailableState(
                        symbol: "applewatch",
                        title: "No Saved Watch Faces",
                        message: "Create and save a face on your iPhone, then sync it to Apple Watch."
                    )
                    Button("Add Watch Face") { showInstallSheet = true }
                        .font(.caption2)
                }
                .padding(.horizontal, 6)
            } else if let design = activeDesign, let template {
                faceContent(design: design, template: template)
            } else {
                unavailableState(
                    symbol: "exclamationmark.triangle",
                    title: "Design Unavailable",
                    message: "This design uses a template that is not available in this version of Listenify."
                )
            }
        }
        .navigationTitle("Watch Face")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            consumeRoute()
            reloadDesignImageIfNeeded()
            requestCurrentArtworkIfNeeded()
        }
        .wfkOnChange(of: selectedDesignID) { _ in
            reloadDesignImageIfNeeded()
        }
        .wfkOnChange(of: activeDesign?.id) { _ in
            reloadDesignImageIfNeeded()
        }
        .wfkOnChange(of: artworkCache.updateToken) { _ in
            reloadDesignImageIfNeeded()
        }
        .wfkOnChange(of: isLuminanceReduced) { reduced in
            if !reduced { reloadDesignImageIfNeeded() }
        }
        .sheet(isPresented: $showFacesSheet) {
            NavigationStack {
                WFKWatchFacesListView(selectedID: $selectedDesignID)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showFacesSheet = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showInstallSheet) {
            NavigationStack {
                WFKWatchInstallView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showInstallSheet = false }
                        }
                    }
            }
        }
    }

    // MARK: Content

    private func unavailableState(symbol: String, title: String, message: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(LWPalette.accent)
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white)
            Text(message)
                .font(.caption2)
                .foregroundStyle(LWPalette.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private func faceContent(design: WFKWatchFace, template: WFKFaceTemplate) -> some View {
        let style = design.style
        let palette = style.palette
        let snapshot = WFKSharedSnapshotStore.load()
        ScrollView {
            VStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    WFKWatchCanvas(
                        template: template,
                        style: style,
                        complications: design.complications,
                        designImage: designImage,
                        liveImage: currentArtworkImage,
                        date: context.date,
                        isDimmed: isLuminanceReduced,
                        snapshot: snapshot
                    )
                }
                .frame(height: 166)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Watch Face Mode, \(design.name)")

                playbackPanel(palette: palette)
                    .opacity(isLuminanceReduced ? 0.4 : 1)

                quickActions(design: design)
                statisticsSection(snapshot: snapshot)
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
        }
    }

    private func playbackPanel(palette: WFKColorPalette) -> some View {
        VStack(spacing: 4) {
            if let track = playback.currentTrack {
                Text(track.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
                    .lineLimit(1)
                ProgressView(value: min(max(playback.progress, 0), 1))
                    .tint(palette.accent.colorWatch)
                    .accessibilityLabel("Playback progress")
            } else {
                Text("Nothing Playing").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                Text("Tap play to start your library").font(.system(size: 11, design: .rounded)).foregroundStyle(LWPalette.secondaryText)
            }
            HStack(spacing: 14) {
                Button {
                    LWHaptics.tap()
                    playback.previous()
                } label: {
                    Image(systemName: "backward.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous song")

                Button {
                    LWHaptics.tap()
                    playback.toggle()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(palette.accent.colorWatch)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")

                Button {
                    LWHaptics.tap()
                    playback.next()
                } label: {
                    Image(systemName: "forward.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next song")

                Button {
                    LWHaptics.tap()
                    playback.setShuffle(!playback.shuffleEnabled)
                } label: {
                    Image(systemName: "shuffle")
                        .foregroundStyle(playback.shuffleEnabled ? palette.accent.colorWatch : .white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Shuffle")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(LWPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func quickActions(design: WFKWatchFace) -> some View {
        VStack(spacing: 5) {
            Button {
                showFacesSheet = true
            } label: {
                Label("My Watch Faces (\(manager.designs.count))", systemImage: "square.stack.3d.up.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .font(.system(size: 11, weight: .semibold, design: .rounded))

            Button {
                showInstallSheet = true
            } label: {
                Label("Add Watch Face", systemImage: "applewatch.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .font(.system(size: 11, weight: .semibold, design: .rounded))

            NavigationLink(value: LWPage.dj) {
                Label("Open DJ", systemImage: "dot.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .font(.system(size: 11, weight: .semibold, design: .rounded))

            Text(design.compatibility.renderingMode == .nativeSystemFace
                 ? "Saved design · validated native template available"
                 : "Saved Listenify design · in-app Watch Face Mode")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
                .multilineTextAlignment(.center)
        }
        .opacity(isLuminanceReduced ? 0.4 : 1)
    }

    @ViewBuilder
    private func statisticsSection(snapshot: WFKSharedSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("LISTENING")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
            if snapshot.privacy == .hidden {
                Text("Listening details are hidden in Watch Face Settings.")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            } else if let stats = snapshot.statistics {
                HStack(spacing: 6) {
                    statTile(value: WFKTimelinePlanner.minutesText(stats.listenedMinutes), label: "Listened")
                    statTile(value: "\(stats.songsPlayed)", label: "Plays")
                    statTile(value: "\(stats.currentStreakDays)d", label: "Streak")
                }
                if let artist = stats.topArtist, !artist.isEmpty {
                    Text("Top artist: \(artist)")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                        .lineLimit(1)
                }
            } else {
                Text("Statistics sync from your iPhone. Open Listenify on iPhone to refresh them.")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }
            HStack(spacing: 4) {
                Image(systemName: app.isPaired ? (app.isReachable ? "iphone.radiowaves.left.and.right" : "iphone.slash") : "iphone")
                Text(app.isPaired ? (app.isReachable ? "iPhone connected" : "iPhone away · offline data") : "Standalone Apple Watch")
            }
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(LWPalette.secondaryText)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LWPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(.footnote, design: .rounded).weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Data

    private var currentArtworkImage: CGImage? {
        guard let artworkID = playback.currentTrack?.artworkID, !artworkID.isEmpty else { return nil }
        return artworkCache.cgImage(for: artworkID, pixelSize: 400)
            ?? artworkCache.cgImage(for: artworkID, pixelSize: 200)
    }

    private func requestCurrentArtworkIfNeeded() {
        guard let design = activeDesign, design.style.artwork.dynamicArtwork else { return }
        guard let artworkID = playback.currentTrack?.artworkID, !artworkID.isEmpty else { return }
        guard !artworkCache.has(artworkID: artworkID, pixelSize: 400) else { return }
        artworkCache.request(artworkID, pixelSize: 400)
    }

    private func reloadDesignImageIfNeeded() {
        guard let design = activeDesign else {
            designImage = nil
            loadedImageKey = nil
            return
        }
        let key = "\(design.id)|\(design.modifiedAt.timeIntervalSince1970)|\(design.style.artwork.dynamicArtwork ? (playback.currentTrack?.artworkID ?? "-") : "-")"
        guard key != loadedImageKey else { return }
        loadedImageKey = key

        if design.style.artwork.dynamicArtwork, let live = currentArtworkImage {
            designImage = live
            return
        }
        guard let fileName = design.style.artwork.reference?.localFileName,
              let url = manager.storage.artworkURL(fileName: fileName),
              let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            designImage = nil
            return
        }
        designImage = image
    }

    private func consumeRoute() {
        guard let route = integration.takeSecondaryRoute() else { return }
        switch route {
        case .install:
            showInstallSheet = true
        case .list, .favorites, .recents, .playlists:
            showFacesSheet = true
        case .quickPicks:
            quickPicksAction()
        case .mode, .statistics, .connection, .radio:
            break
        }
    }

    private func quickPicksAction() {
        guard let first = app.library.tracks.first(where: { $0.favorite })?.track.id
            ?? app.library.tracks.first?.track.id else { return }
        playback.setShuffle(true)
        app.playSong(songID: first)
    }
}

// MARK: - Saved faces list

/// Read-only list of saved Listenify designs synced to Apple Watch. Selecting
/// one shows it in Watch Face Mode. This never lists or changes real system
/// watch faces.
struct WFKWatchFacesListView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedID: String?
    @ObservedObject private var manager = WFKManager.shared

    var body: some View {
        List {
            if manager.designs.isEmpty {
                Text("No saved watch faces yet. Save one on your iPhone and sync it to Apple Watch.")
                    .font(.caption)
                    .foregroundStyle(LWPalette.secondaryText)
            } else {
                ForEach(manager.designs) { design in
                    Button {
                        selectedID = design.id
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            design.style.palette.primary.colorWatch,
                                            design.style.palette.background.colorWatch,
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 30, height: 36)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(design.name)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(design.displayTemplateName)
                                    .font(.system(size: 10, design: .rounded))
                                    .foregroundStyle(LWPalette.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if design.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.yellow)
                                    .accessibilityLabel("Favorite")
                            }
                            if isSelected(design) {
                                Image(systemName: "checkmark")
                                    .font(.caption2)
                                    .foregroundStyle(LWPalette.accent)
                            }
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(design.name), \(design.displayTemplateName)")
                }
            }
        }
        .navigationTitle("My Watch Faces")
        .safeAreaInset(edge: .bottom) {
            Text("Listenify designs, not installed system faces.")
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
                .padding(.vertical, 2)
        }
    }

    private func isSelected(_ design: WFKWatchFace) -> Bool {
        if let selectedID { return selectedID == design.id }
        let active = manager.designs.first(where: { $0.isFavorite }) ?? manager.designs.first
        return active?.id == design.id
    }
}

// MARK: - Watch face canvas

/// Listenify's watch-side face renderer for Watch Face Mode. Drawn with
/// SwiftUI and ImageIO only (no UIKit), so it works on every watchOS 9+ model
/// including Apple Watch SE.
private struct WFKWatchCanvas: View {
    let template: WFKFaceTemplate
    let style: WFKFaceStyle
    let complications: [WFKComplicationAssignment]
    let designImage: CGImage?
    let liveImage: CGImage?
    let date: Date
    let isDimmed: Bool
    let snapshot: WFKSharedSnapshot

    private var palette: WFKColorPalette { style.palette }

    private var displayedArtwork: CGImage? {
        if style.artwork.dynamicArtwork, let liveImage { return liveImage }
        return designImage
    }

    private var verticalFraction: CGFloat {
        switch style.clockPosition {
        case .top: return 0.24
        case .center: return 0.46
        case .bottom: return 0.68
        case .topLeading, .topTrailing: return 0.26
        case .bottomLeading, .bottomTrailing: return 0.64
        }
    }

    private var horizontalOffset: CGFloat {
        switch style.clockPosition {
        case .topLeading, .bottomLeading: return -0.2
        case .topTrailing, .bottomTrailing: return 0.2
        default: return 0
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                background
                if let displayedArtwork {
                    Image(decorative: displayedArtwork, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: w * 1.12, height: w * 1.12)
                        .offset(
                            x: (style.artwork.position.x - 0.5) * w * 0.45,
                            y: (style.artwork.position.y - 0.5) * h * 0.45
                        )
                        .frame(width: w, height: h)
                        .clipped()
                        .accessibilityHidden(true)
                } else if template.artworkCapabilities.requiresArtwork || template.preview.needsArtwork {
                    Image(systemName: "music.note")
                        .font(.system(size: w * 0.28, weight: .semibold))
                        .foregroundStyle(palette.text.colorWatch.opacity(0.5))
                        .accessibilityHidden(true)
                }
                overlay
                if style.showsClock {
                    clock(width: w)
                        .offset(x: w * horizontalOffset)
                        .position(x: w * 0.5, y: h * verticalFraction)
                }
                if style.showsComplications && !complications.isEmpty {
                    complicationStrip(width: w)
                        .position(x: w * 0.5, y: h * 0.9)
                }
                if isDimmed {
                    Color.black.opacity(0.55)
                }
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: max(6, w * 0.18), style: .continuous))
        }
        .aspectRatio(0.86, contentMode: .fit)
    }

    @ViewBuilder
    private var background: some View {
        ZStack {
            palette.background.colorWatch
            switch style.artwork.gradient {
            case .none:
                EmptyView()
            case .linearVertical:
                LinearGradient(
                    colors: [palette.primary.colorWatch.opacity(0.9), palette.secondary.colorWatch.opacity(0.95)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            case .linearDiagonal:
                LinearGradient(
                    colors: [palette.primary.colorWatch, palette.secondary.colorWatch, palette.accent.colorWatch.opacity(0.85)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .radial:
                RadialGradient(
                    colors: [palette.primary.colorWatch.opacity(0.95), palette.background.colorWatch],
                    center: .center,
                    startRadius: 4,
                    endRadius: 200
                )
            }
        }
    }

    @ViewBuilder
    private var overlay: some View {
        switch style.artwork.overlay {
        case .none:
            EmptyView()
        case .softDark:
            Color.black.opacity(0.28)
        case .softLight:
            Color.white.opacity(0.16)
        case .vignette:
            RadialGradient(
                colors: [.clear, .black.opacity(0.55)],
                center: .center,
                startRadius: 20,
                endRadius: 150
            )
        case .bottomScrim:
            LinearGradient(colors: [.clear, .black.opacity(0.68)], startPoint: .center, endPoint: .bottom)
        case .artworkTint:
            palette.primary.colorWatch.opacity(0.2).blendMode(.plusLighter)
        }
    }

    @ViewBuilder
    private func clock(width: CGFloat) -> some View {
        let color = palette.text.colorWatch
        if style.clockStyle == .analog {
            WFKWatchAnalogClock(date: date, handColor: color, accentColor: palette.accent.colorWatch)
                .frame(width: width * 0.52, height: width * 0.52)
        } else {
            let text: String = {
                switch style.clockStyle {
                case .minimalDigital, .numeric:
                    return date.formatted(.dateTime.hour().minute())
                default:
                    return date.formatted(date: .omitted, time: .shortened)
                }
            }()
            Text(text)
                .font(.system(
                    size: width * (style.clockStyle == .minimalDigital ? 0.19 : 0.23),
                    weight: style.clockStyle == .minimalDigital ? .light : style.typography.watchWeight,
                    design: style.typography.watchDesign
                ))
                .monospacedDigit()
                .foregroundStyle(color)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        }
    }

    private func complicationStrip(width: CGFloat) -> some View {
        HStack(spacing: 4) {
            ForEach(complications.prefix(2)) { assignment in
                let content = WFKTimelinePlanner.content(for: assignment.kind, snapshot: snapshot)
                HStack(spacing: 3) {
                    Image(systemName: content.symbol)
                        .font(.system(size: 8, weight: .semibold))
                    Text(content.title)
                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                }
                .foregroundStyle(palette.text.colorWatch)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.black.opacity(0.36), in: Capsule())
            }
        }
        .frame(maxWidth: width)
    }
}

/// Analog clock drawn with SwiftUI shapes for Watch Face Mode.
private struct WFKWatchAnalogClock: View {
    let date: Date
    let handColor: Color
    let accentColor: Color

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let components = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
            let hour = Double(components.hour ?? 0)
            let minute = Double(components.minute ?? 0)
            let second = Double(components.second ?? 0)
            let seconds = hour * 3600 + minute * 60 + second
            ZStack {
                ForEach(0..<12, id: \.self) { index in
                    Capsule()
                        .fill(handColor.opacity(index % 3 == 0 ? 0.9 : 0.35))
                        .frame(
                            width: index % 3 == 0 ? s * 0.034 : s * 0.016,
                            height: index % 3 == 0 ? s * 0.085 : s * 0.05
                        )
                        .offset(y: -s * 0.40)
                        .rotationEffect(.degrees(Double(index) * 30))
                }
                Capsule()
                    .fill(handColor)
                    .frame(width: s * 0.048, height: s * 0.26)
                    .offset(y: -s * 0.09)
                    .rotationEffect(.degrees(seconds / 120))
                Capsule()
                    .fill(handColor)
                    .frame(width: s * 0.032, height: s * 0.35)
                    .offset(y: -s * 0.125)
                    .rotationEffect(.degrees(seconds / 10))
                Capsule()
                    .fill(accentColor)
                    .frame(width: s * 0.014, height: s * 0.38)
                    .offset(y: -s * 0.14)
                    .rotationEffect(.degrees(seconds * 6))
                Circle()
                    .fill(accentColor)
                    .frame(width: s * 0.065, height: s * 0.065)
            }
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Watch-side palette helpers

private extension View {
    @ViewBuilder
    func wfkOnChange<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(watchOS 10.0, *) {
            onChange(of: value) { _, newValue in action(newValue) }
        } else {
            onChange(of: value) { newValue in action(newValue) }
        }
    }
}

private extension WFKColorComponents {
    var colorWatch: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

private extension WFKTypographyPreset {
    var watchDesign: Font.Design {
        switch self {
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        default: return .default
        }
    }

    var watchWeight: Font.Weight {
        switch self {
        case .light: return .light
        case .bold: return .bold
        case .system: return .medium
        default: return .semibold
        }
    }
}
