import OpenTuneCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum LyricsFontSize: String, CaseIterable, Identifiable, Sendable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .small: return String(localized: "Small")
        case .medium: return String(localized: "Medium")
        case .large: return String(localized: "Large")
        }
    }

    var syncedBaseSize: CGFloat {
        switch self {
        case .small: return 25
        case .medium: return 29
        case .large: return 33
        }
    }

    var plainBaseSize: CGFloat {
        switch self {
        case .small: return 20
        case .medium: return 24
        case .large: return 28
        }
    }
}

struct LyricsPane: View {
    @EnvironmentObject private var player: Player
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.renderingPolicy) private var renderingPolicy
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    var onDismissLyrics: (() -> Void)? = nil
    var artworkTint: Color = .white
    var chromeVisible: Bool = true
    var onInteraction: (() -> Void)? = nil

    @AppStorage("lyrics.fontSize") private var fontSizeRaw: String = LyricsFontSize.medium.rawValue
    @ScaledMetric(relativeTo: .title2) private var dynamicScale: CGFloat = 1.0
    @ObservedObject private var lyricStyle = LyricCustomizationStore.shared

    @State private var isUserScrolling = false
    @State private var scrollReturnTask: Task<Void, Never>?
    @State private var lastScrollActivity = Date.distantPast
    @State private var isImportingLRC = false

    private var reduceDecorativeMotion: Bool {
        reduceMotion || !renderingPolicy.animatesDecorations
    }
    @State private var importErrorMessage: String?
    @State private var showReportDialog = false
    @State private var showReportConfirmation = false
    @State private var reportMessage = ""
    @State private var showSingSheet = false
    @State private var showAddToPlaylist = false
    @State private var entered = false
    @State private var preciseActiveLine = -1

    @State private var translated: TranslatedLyrics?
    @State private var translationStatus: TranslationStatus = .idle
    @State private var translationTask: Task<Void, Never>?
    @State private var translationOffered = false

    private var manager: LyricsTranslationManager { LyricsTranslationManager.shared }

    private var translationDisplayMode: LyricsTranslationMode { manager.translationMode }

    private var translationActive: Bool {
        translationDisplayMode != .original && player.lyrics != nil
    }

    private func translationText(at index: Int) -> String? {
        guard let translated, translated.lines.indices.contains(index) else { return nil }
        let line = translated.lines[index]
        let text = line.translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              text.caseInsensitiveCompare(line.original.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame else {
            return nil
        }
        return CleanMusicEngine.shared.filterTranslatedText(line.translated)
    }

    private static let translationLanguageCodes = [
        "", "en", "es", "fr", "de", "it", "pt", "nl", "ja", "ko",
        "zh", "ru", "ar", "hi", "sv", "pl", "tr", "uk"
    ]

    private func translationLanguageName(for code: String) -> String {
        if code.isEmpty { return String(localized: "System Language") }
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    private func translationModeName(_ mode: LyricsTranslationMode) -> String {
        switch mode {
        case .original: return String(localized: "Original Only")
        case .originalAndTranslated: return String(localized: "Original + Translation")
        case .translatedOnly: return String(localized: "Translation Only")
        }
    }

    private func loadTranslation() async {
        guard let song = player.current, let lyrics = player.lyrics else {
            translated = nil
            translationStatus = .idle
            translationOffered = false
            return
        }
        let offered = await manager.canDisplayTranslation(of: lyrics, for: song, target: manager.effectiveTargetLanguage())
        guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
        if offered != translationOffered {
            withAnimation(reduceDecorativeMotion ? nil : .easeOut(duration: 0.2)) { translationOffered = offered }
        }
        guard translationDisplayMode != .original else {
            withAnimation(reduceDecorativeMotion ? nil : .easeOut(duration: 0.22)) {
                translated = nil
                translationStatus = .idle
            }
            return
        }
        let target = manager.effectiveTargetLanguage()
        if let cached = await manager.cachedTranslation(for: song, target: target) {
            guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
            withAnimation(reduceDecorativeMotion ? nil : .spring(response: 0.44, dampingFraction: 0.88)) {
                translated = cached
                translationStatus = .done
            }
            return
        }
        translationStatus = .translating
        if let result = await manager.translatedLyrics(for: song, target: target) {
            guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
            withAnimation(reduceDecorativeMotion ? nil : .spring(response: 0.44, dampingFraction: 0.88)) {
                translated = result
                translationStatus = .done
            }
            return
        }
        guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
        translated = nil
        withAnimation(reduceDecorativeMotion ? nil : .easeOut(duration: 0.2)) { translationOffered = false }
        let sample = lyrics.lineTexts.prefix(8).joined(separator: "\n")
        switch await manager.availability(for: nil, target: target, sample: sample) {
        case .unsupported:
            translationStatus = .failed(String(localized: "Translation isn't available for this language."))
        case .unavailable:
            translationStatus = .failed(String(localized: "Translation isn't available on this device."))
        case .supported:
            translationStatus = .failed(String(localized: "These lyrics are already in your language."))
        }
    }

    private func refreshTranslation() {
        translationTask?.cancel()
        translationTask = Task { await loadTranslation() }
    }

    @State private var showVersionPicker = false
    @State private var showLyricsInfoSheet = false
    @State private var candidates: [LyricsCandidate] = []
    @State private var loadingCandidates = false
    @State private var candidateError: String?
    @State private var appliedCandidate: LyricsCandidate?

    enum TranslationStatus: Equatable {
        case idle
        case translating
        case done
        case failed(String)
    }

    private static let instrumentalGapThresholdMs: Int64 = 4_000

    private var fontSize: LyricsFontSize {
        LyricsFontSize(rawValue: fontSizeRaw) ?? .medium
    }

    private var plainFont: Font {
        .system(size: fontSize.plainBaseSize * dynamicScale * cfg.textSize, weight: typo.inactiveWeight.swiftUI, design: typo.design.swiftUI)
    }

    private var plainTranslationFont: Font {
        .system(size: max(13, (fontSize.plainBaseSize - 3) * dynamicScale), weight: typo.translationWeight.swiftUI, design: typo.design.swiftUI)
    }

    /// Unsynced text uses the "upcoming" spec so a custom color scheme still
    /// reaches plain lyrics; `automatic` keeps the stock theme color.
    private var plainTextFill: AnyShapeStyle {
        LyricColorResolver.fill(cfg.colors.active, artwork: artworkTint, fallback: AnyShapeStyle(AppTheme.primaryText))
    }

    private var plainTranslationFill: AnyShapeStyle {
        LyricColorResolver.fill(cfg.colors.translation, artwork: artworkTint, fallback: AnyShapeStyle(AppTheme.primaryText))
    }

    // MARK: Lyric style (lightweight customization)

    private var cfg: LyricCustomization { lyricStyle.value }
    private var typo: LyricTypography { cfg.typography }
    private var renderStyle: LyricRenderStyle {
        LyricRenderStyle(cfg: cfg, tint: artworkTint)
    }
    private var motion: LyricLineMotion {
        LyricMotionResolver.transition(for: cfg.animation, reduceMotion: reduceDecorativeMotion)
    }

    private func lyricFont(size: CGFloat, isActive: Bool, vocal: Bool = false) -> Font {
        renderStyle.font(size: size, isActive: isActive, vocal: vocal)
    }

    private func lineFill(isActive: Bool, isPast: Bool, vocal: Bool = false) -> AnyShapeStyle {
        renderStyle.fill(isActive: isActive, isPast: isPast, vocal: vocal)
    }

    private var sungFill: AnyShapeStyle { renderStyle.sungFill }

    private func translationFill(isActive: Bool) -> AnyShapeStyle {
        renderStyle.translationFill(isActive: isActive)
    }

    /// The mask glyph applied to lyric text (capitalization etc.).
    private func decorated(_ text: String) -> String {
        renderStyle.decorated(text)
    }

    /// How word-timing lyrics render for the active line.
    private enum LyricWordMode {
        case karaoke, characters, line
    }

    private var lyricWordMode: LyricWordMode {
        guard cfg.sync.wordTiming else { return .line }
        switch cfg.animation.style {
        case .typewriter, .sequentialReveal: return .characters
        case .fade, .blurTransition, .none: return .line
        default: return .karaoke
        }
    }

    /// Parenthesised lines are background vocals by lyric convention.
    private func isVocalLine(_ line: LyricLine) -> Bool {
        renderStyle.isVocal(line)
    }

    // MARK: - Lyrics content

    var body: some View {
        VStack(spacing: 0) {
            if chromeVisible, player.current != nil {
                compactHeader
                    .opacity(entered ? 1 : 0)
                    .offset(y: entered ? 0 : -14)
                    .animation(reduceDecorativeMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.85).delay(0.06), value: entered)
                    .transition(reduceDecorativeMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
            }

            lyricsContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(entered ? 1 : 0)
                .offset(y: entered ? 0 : 18)
                .blur(radius: entered ? 0 : 7)
                .animation(reduceDecorativeMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86), value: entered)
                .overlay(alignment: .bottomTrailing) {
                    if chromeVisible {
                        HStack(spacing: 8) {
                            if showSingControl {
                                SingVocalLevelControl(onOpenSingSettings: { showSingSheet = true })
                                    .transition(reduceDecorativeMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                            }
                        }
                        .transition(reduceDecorativeMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if chromeVisible, player.lyrics != nil {
                        HStack(spacing: 8) {
                            if translationOffered {
                                translateButton
                            }
                        }
                        .padding(.leading, 2)
                        .padding(.bottom, 4)
                        .transition(reduceDecorativeMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                    }
                }
        }
        .fontDesign(.default)
        .background {
            if cfg.background.kind != .default {
                LyricBackgroundView(config: cfg.background, tint: artworkTint, reduceMotion: reduceDecorativeMotion)
                    .transition(.opacity)
            } else {
                lyricSurfaceScrim
            }
        }
        .overlay {
            if cfg.effects.scanlines > 0.01 {
                LyricScanlinesOverlay(opacity: cfg.effects.scanlines * 0.22)
            }
        }
        .overlay {
            if cfg.effects.particles > 0.01 {
                LyricParticlesOverlay(density: cfg.effects.particles, tint: artworkTint, reduceMotion: reduceDecorativeMotion)
            }
        }
        .overlay(alignment: .top) {
            if showReportConfirmation {
                reportConfirmationBanner
                    .padding(.top, AppSpacing.sm)
                    .transition(reduceDecorativeMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                guard !chromeVisible else { return }
                Haptics.selection()
                onInteraction?()
            }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 8).onChanged { _ in
                if !chromeVisible { onInteraction?() }
            }
        )
        .accessibilityAction(named: "Show playback controls") { onInteraction?() }
        .fileImporter(
            isPresented: $isImportingLRC,
            allowedContentTypes: [.plainText],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .alert("Unable to Import Lyrics", isPresented: Binding(
            get: { importErrorMessage != nil },
            set: { if !$0 { importErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { importErrorMessage = nil }
        } message: {
            Text(importErrorMessage ?? "The selected file could not be read.")
        }
        .confirmationDialog(
            "Report Incorrect Lyrics",
            isPresented: $showReportDialog,
            titleVisibility: .visible
        ) {
            Button("Wrong Song or Artist") { openVersionPicker() }
            Button("Missing or Incomplete Lyrics") {
                if let url = URL(string: "https://lrclib.net") { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Lyrics come from LRCLIB, a free community database. Pick another version or correct the lyrics on LRCLIB.")
        }
        .onChange(of: player.current?.videoId) {
            isUserScrolling = false
            preciseActiveLine = -1
            translated = nil
            translationStatus = .idle
            translationOffered = false
            candidates = []
            candidateError = nil
            appliedCandidate = nil
            refreshTranslation()
            resolveAdaptiveStyle()
        }
        .onChange(of: colorScheme) { _, _ in resolveAdaptiveStyle() }
        .task { resolveAdaptiveStyle() }
        .onChange(of: player.lyrics) {
            translated = nil
            translationStatus = .idle
            translationOffered = false
            refreshTranslation()
        }
        .onReceive(NotificationCenter.default.publisher(for: LyricsTranslationManager.didUpdateTranslationNotification)) { note in
            guard let recordingId = note.userInfo?[LyricsTranslationManager.notificationRecordingIdKey] as? String,
                  recordingId == player.current?.videoId else { return }
            refreshTranslation()
        }
        .onReceive(NotificationCenter.default.publisher(for: LyricsTranslationManager.didChangeTargetLanguageNotification)) { _ in
            refreshTranslation()
        }
        .task {
            refreshTranslation()
        }
        .whatsNew(.lyrics, isActive: FeatureFlags.isEnabled(FeatureFlags.explainLyrics))
        .sheet(isPresented: $showVersionPicker) {
            versionPicker
        }
        .sheet(isPresented: $showLyricsInfoSheet) {
            lyricsInfoSheet
        }
        .sheet(isPresented: $showSingSheet) {
            SingView()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAddToPlaylist) {
            if let song = player.current {
                PlaylistPicker(song: song)
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            entered = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// Neutral dark lyric surface. Every song renders lyrics on the same
    /// near-black backdrop, so dimmed white text never takes on the artwork
    /// tint (a red cover used to turn every line muddy red). A user-picked
    /// lyric background replaces this scrim.
    private var lyricSurfaceScrim: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.74), location: 0),
                .init(color: .black.opacity(0.46), location: 0.42),
                .init(color: .black.opacity(0.78), location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var compactHeader: some View {
        HStack(spacing: 10) {
            if let song = player.current {
                Button {
                    Haptics.selection()
                    onDismissLyrics?()
                } label: {
                    HStack(spacing: 14) {
                        let side: CGFloat = verticalSizeClass == .compact ? 44 : 72
                        Artwork(url: song.thumbnailUrl, size: Art.card, corner: 5)
                            .frame(width: side, height: side)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .shadow(color: .black.opacity(0.28), radius: 6, y: 3)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.title)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: .callout)
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(song.title) by \(song.artist)"))
                .accessibilityHint("Returns to Now Playing")

                PlayerCheckButton(song: song) {
                    showAddToPlaylist = true
                }
            } else {
                Spacer()
            }
        }
        .padding(.top, verticalSizeClass == .compact ? 0 : 4)
        .padding(.bottom, verticalSizeClass == .compact ? 4 : 10)
    }

    private var showSingControl: Bool {
        switch player.singState {
        case .notSeparated:
            return player.singEligibility == .eligible
        default:
            return true
        }
    }

    private var translateButton: some View {
        Button {
            Haptics.selection()
            if translationDisplayMode == .original {
                manager.translationMode = .originalAndTranslated
            } else {
                manager.translationMode = .original
            }
            refreshTranslation()
        } label: {
            Image(systemName: "translate")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(translationDisplayMode == .original ? Color.white.opacity(0.55) : Color.white)
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .liquidGlass(in: Circle(), interactive: true)
        .accessibilityLabel(translationDisplayMode == .original ? "Show translation" : "Hide translation")
        .accessibilityIdentifier("lyrics-translate")
    }

    private func resolveAdaptiveStyle() {
        lyricStyle.resolveAdaptive(
            songId: player.current?.videoId,
            artist: player.current?.artist,
            album: player.current?.albumName,
            playlist: player.playbackSource?.title,
            genre: player.current?.genre,
            dark: colorScheme == .dark
        )
    }

    private func seekToLine(_ line: LyricLine) {
        guard chromeVisible else {
            onInteraction?()
            return
        }
        guard cfg.interactions.tapToSeek else {
            onInteraction?()
            return
        }
        if cfg.interactions.haptics { Haptics.selection() }
        isUserScrolling = false
        player.seek(to: Double(line.startMs) / 1000)
        if !player.isPlaying {
            player.toggle()
        }
    }

    @ViewBuilder
    private var lyricsContent: some View {
        switch player.lyrics {
        case let .synced(lines, source)? where !lines.isEmpty:
            syncedContainer(lines: lines, source: source)
        case let .plain(text, source)? where !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            plainLyricsView(text: text, source: source)
        case nil where player.lyricsLoading:
            loadingView
        default:
            emptyView
        }
    }

    @ViewBuilder
    private func syncedContainer(lines: [LyricLine], source: String) -> some View {
        switch cfg.layout.mode {
        case .focus:
            focusLyricsView(lines: lines)
        case .reading:
            readingLyricsView(lines: lines)
        default:
            syncedLyricsView(lines: lines, source: source)
        }
    }

    private var lyricAlignment: HorizontalAlignment {
        switch cfg.layout.mode {
        case .centered, .subtitle, .focus, .reading:
            return .center
        default:
            switch lyricStyle.value.alignment {
            case .leading: return .leading
            case .center: return .center
            case .trailing: return .trailing
            }
        }
    }

    /// Per-row alignment — duet / alternating-vocal layouts put background
    /// vocals on the opposite edge.
    private func rowAlignment(_ line: LyricLine) -> HorizontalAlignment {
        var base = lyricAlignment
        if base == .leading, containsRightToLeftScript(line.text) {
            base = .trailing
        }
        guard cfg.layout.alternateVocalAlignment || cfg.layout.mode == .duet else { return base }
        return isVocalLine(line) ? .trailing : .leading
    }

    private func containsRightToLeftScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0590...0x05FF).contains(scalar.value)
                || (0x0600...0x06FF).contains(scalar.value)
                || (0x0750...0x077F).contains(scalar.value)
                || (0x08A0...0x08FF).contains(scalar.value)
                || (0xFB50...0xFDFF).contains(scalar.value)
                || (0xFE70...0xFEFF).contains(scalar.value)
        }
    }

    private func frameAlignment(for horizontal: HorizontalAlignment) -> Alignment {
        switch horizontal {
        case .center: return .center
        case .trailing: return .trailing
        default: return .leading
        }
    }

    private func textAlignment(for horizontal: HorizontalAlignment) -> TextAlignment {
        switch horizontal {
        case .center: return .center
        case .trailing: return .trailing
        default: return .leading
        }
    }

    private var lyricScrollAnchor: UnitPoint {
        let y: Double = switch cfg.layout.mode {
        case .subtitle: 0.72
        default: cfg.layout.scrollAnchor
        }
        return UnitPoint(x: 0.5, y: min(0.9, max(0.1, y)))
    }

    /// Top/bottom content fade — always a full gradient so the mask can
    /// never clip everything (the blank-lyrics bug class).
    private var edgeFadeMask: LinearGradient {
        let fade = max(0, min(1.5, cfg.layout.edgeFade))
        if fade <= 0.05 {
            return LinearGradient(colors: [.black], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: min(0.45, 0.07 * fade)),
                .init(color: .black, location: max(0.55, 1 - 0.17 * fade)),
                .init(color: .clear, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var lineSpacingMultiplier: Double {
        switch cfg.layout.mode {
        case .compact: return 0.62
        case .subtitle: return 0.8
        default: return 1.0
        }
    }

    private func syncedLyricsView(lines: [LyricLine], source: String) -> some View {
        // No ProgressReader here: `preciseActiveLine` only republishes on
        // line-boundary changes (ActiveLineClock), so this body rebuilds once
        // per lyric line instead of at the 4 Hz progress cadence — previously
        // the whole LazyVStack re-rendered every tick. The live clock is read
        // only where it matters: the active row (player.precisePosition) and
        // the rare instrumental-break views (their own ProgressReader).
        let active = preciseActiveLine
        // Background-vocal lines are filtered before indexing so the
        // original indices (and scroll anchors) stay intact.
        let rendered: [(index: Int, line: LyricLine)] = lines.enumerated().compactMap { i, line in
            (!cfg.vocals.showBackgroundVocals && isVocalLine(line)) ? nil : (i, line)
        }

        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: lyricAlignment, spacing: 20 * lyricStyle.value.lineSpacing * lineSpacingMultiplier) {
                    if cfg.layout.showInstrumentalBreaks,
                       let first = lines.first, first.startMs > Self.instrumentalGapThresholdMs {
                        ProgressReader { progress in
                            InstrumentalBreakView(isActive: Int64(progress.position * 1000) < first.startMs, reduceMotion: reduceDecorativeMotion)
                                .id("instrumental-intro")
                        }
                    }

                    ForEach(rendered, id: \.index) { item in
                        let index = item.index
                        let line = item.line
                        if cfg.layout.showInstrumentalBreaks, index > 0 {
                            let prevLine = lines[index - 1]
                            let prevEnd = prevLine.words?.last?.endMs ?? prevLine.endMs
                            if line.startMs - prevEnd > Self.instrumentalGapThresholdMs {
                                ProgressReader { progress in
                                    let positionMs = Int64(progress.position * 1000)
                                    InstrumentalBreakView(
                                        isActive: positionMs >= prevEnd && positionMs < line.startMs,
                                        reduceMotion: reduceDecorativeMotion
                                    )
                                    .id("instrumental-\(index)")
                                }
                            }
                        }

                        // Every row keeps ONE view identity: the TimelineView is
                        // always present, and only the active row ticks. When a
                        // row becomes active the schedule unparks — the view
                        // itself is never recreated, so the isActive transition
                        // animates instead of snapping. The schedule also pauses
                        // while playback is paused; seeks still use the exact
                        // media position.
                        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: index != active || !player.isPlaying)) { _ in
                            syncedLineRow(
                                line: line,
                                index: index,
                                isActive: index == active,
                                isPast: index < active,
                                distanceFromActive: abs(index - active),
                                positionMs: Int64(player.precisePosition * 1000),
                                alignment: rowAlignment(line)
                            )
                        }
                        .id(index)
                    }

                        if cfg.interactions.showAttribution {
                            attributionFooter()
                                .padding(.top, AppSpacing.md)
                        }
                    }
                    .padding(.top, cfg.layout.topPadding)
                    .padding(.bottom, cfg.layout.bottomPadding)
                    .padding(.horizontal, cfg.layout.horizontalPadding)
                    .frame(maxWidth: .infinity, alignment: frameAlignment(for: lyricAlignment))
                }
                .scrollIndicators(.hidden)
                .background {
                    ActiveLineClock(lines: lines, activeIndex: $preciseActiveLine)
                }
                .mask(edgeFadeMask)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { _ in
                            lastScrollActivity = Date()
                            if !isUserScrolling { isUserScrolling = true }
                            if !chromeVisible { onInteraction?() }
                        }
                )
                .onChange(of: active) { _, newActive in
                    guard !isUserScrolling, cfg.sync.autoScroll else { return }
                    scrollToLine(max(newActive, 0), with: proxy)
                }
                .onChange(of: isUserScrolling) { _, scrolling in
                    scheduleScrollReturn(scrolling: scrolling, active: active, proxy: proxy)
                }
                .onAppear {
                    if active >= 0 {
                        proxy.scrollTo(active, anchor: lyricScrollAnchor)
                    }
                }
                .overlay(alignment: .bottom) {
                    if isUserScrolling, active >= 0 {
                        Button {
                            Haptics.selection()
                            isUserScrolling = false
                            scrollToLine(active, with: proxy)
                        } label: {
                            Image(systemName: "arrow.up.to.line")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .frame(width: 46, height: 46)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .liquidGlass(in: Circle(), tint: artworkTint.opacity(0.28), interactive: true)
                        .padding(.bottom, 66)
                        .transition(reduceDecorativeMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                        .accessibilityLabel("Return to current lyric line")
                        .accessibilityHint("Resumes automatic scrolling to the active lyric")
                    }
                }
            }
        }
    /// After a manual scroll, optionally auto-return to the active line once
    /// the user has been idle for `sync.returnAfterSeconds` (0 = off).
    private func scheduleScrollReturn(scrolling: Bool, active: Int, proxy: ScrollViewProxy) {
        scrollReturnTask?.cancel()
        scrollReturnTask = nil
        let timeout = cfg.sync.returnAfterSeconds
        guard scrolling, timeout > 0 else { return }
        scrollReturnTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                if isUserScrolling, Date().timeIntervalSince(lastScrollActivity) >= timeout {
                    isUserScrolling = false
                    if cfg.sync.autoScroll { scrollToLine(max(active, 0), with: proxy) }
                    return
                }
            }
        }
    }

    @ViewBuilder
    private func syncedLineRow(
        line: LyricLine,
        index: Int,
        isActive: Bool,
        isPast: Bool,
        distanceFromActive: Int,
        positionMs: Int64,
        alignment: HorizontalAlignment
    ) -> some View {
        let vocal = isVocalLine(line)
        let baseSize = fontSize.syncedBaseSize * dynamicScale * lyricStyle.value.textSize
        let lineTranslation = translationActive ? translationText(at: index) : nil
        let mainText = translationDisplayMode == .translatedOnly ? (lineTranslation ?? line.text) : line.text
        let wordMode = lyricWordMode
        let showWordSync = isActive && mainText == line.text && wordMode != .line && !vocal
        // Line-level reveal for progressive styles when the source provides
        // only line timing — never fabricates word timing.
        let lineReveal: CGFloat = {
            guard isActive, !showWordSync else { return 1 }
            return LyricReveal.fraction(
                style: cfg.animation.style,
                lineStartMs: line.startMs, lineEndMs: line.endMs, positionMs: positionMs
            )
        }()

        Button {
            seekToLine(line)
        } label: {
            VStack(alignment: alignment, spacing: 5 * cfg.translation.spacing) {
                if translationDisplayMode == .originalAndTranslated, let lineTranslation,
                   cfg.translation.placement == .above {
                    translationLine(lineTranslation, isActive: isActive, baseSize: baseSize, alignment: alignment)
                }

                Group {
                    if showWordSync, let words = line.words, !words.isEmpty {
                        KaraokeWordsView(
                            words: words,
                            positionMs: positionMs,
                            customization: lyricStyle.value,
                            tint: artworkTint,
                            reduceMotion: reduceDecorativeMotion,
                            sungStyle: sungFill,
                            letterReveal: wordMode == .characters
                        )
                        .font(lyricFont(size: baseSize, isActive: true, vocal: vocal))
                    } else {
                        lyricMainText(
                            decorated(mainText),
                            vocal: vocal,
                            isActive: isActive,
                            isPast: isPast,
                            baseSize: baseSize,
                            lineReveal: lineReveal,
                            alignment: alignment
                        )
                    }
                }
                .tracking(typo.tracking)
                .lineSpacing(4 * lyricStyle.value.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)

                if translationDisplayMode == .originalAndTranslated, let lineTranslation,
                   cfg.translation.placement == .below {
                    translationLine(lineTranslation, isActive: isActive, baseSize: baseSize, alignment: alignment)
                }
            }
            .frame(maxWidth: .infinity, alignment: frameAlignment(for: alignment))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(KaraokeLineEffects(
            isActive: isActive,
            isPast: isPast,
            distanceFromActive: distanceFromActive,
            customization: lyricStyle.value,
            reduceMotion: reduceDecorativeMotion,
            increasedContrast: accessibilityContrast == .increased,
            isUserScrolling: isUserScrolling,
            tint: artworkTint
        ))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [mainText, translationDisplayMode == .originalAndTranslated ? lineTranslation : nil].compactMap { $0 }.joined(separator: ". ")))
        .accessibilityHint(cfg.interactions.tapToSeek ? "Plays the song from this line" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityAction(named: "Play from here") { seekToLine(line) }
    }

    /// The main lyric line for non-word-synced rows: fill colour, text
    /// shadow, outline, chromatic ghosts, highlight capsule and the sung
    /// sweep — a dim base under a full-brightness overlay clipped to the sung
    /// fraction, so the unsung tail stays readable (Apple Music behavior).
    /// Hard-reveal styles keep the hide-the-tail mask: letters appear only
    /// as they are sung.
    @ViewBuilder
    private func lyricMainText(
        _ text: String,
        vocal: Bool,
        isActive: Bool,
        isPast: Bool,
        baseSize: CGFloat,
        lineReveal: CGFloat,
        alignment: HorizontalAlignment
    ) -> some View {
        let font = lyricFont(size: baseSize, isActive: isActive, vocal: vocal)
        let reveal = max(0, min(1, lineReveal))
        let sweepActive = isActive && reveal < 1
        let rtl = KaraokeWordsView.isRightToLeftScript(text)
        Group {
            if sweepActive && !cfg.animation.style.hidesUnrevealedTail {
                ZStack(alignment: rtl ? .trailing : .leading) {
                    Text(text)
                        .font(font)
                        .foregroundStyle(lineFill(isActive: isActive, isPast: isPast, vocal: vocal))
                        .opacity(max(0.05, cfg.unsungBrightness))
                    Text(text)
                        .font(font)
                        .foregroundStyle(lineFill(isActive: isActive, isPast: isPast, vocal: vocal))
                        .mask(alignment: rtl ? .trailing : .leading) {
                            GeometryReader { geo in
                                Rectangle()
                                    .frame(width: geo.size.width * reveal)
                            }
                        }
                        .accessibilityHidden(true)
                }
            } else {
                Text(text)
                    .font(font)
                    .foregroundStyle(lineFill(isActive: isActive, isPast: isPast, vocal: vocal))
                    .mask(alignment: rtl ? .trailing : .leading) {
                        GeometryReader { geo in
                            Rectangle()
                                .frame(width: geo.size.width * reveal)
                        }
                    }
            }
        }
        .multilineTextAlignment(textAlignment(for: alignment))
        .contentTransition(.opacity)
        .background {
            if isActive, cfg.effects.chromatic > 0.02 {
                ZStack {
                    Text(text)
                        .font(font)
                        .foregroundStyle(Color.red.opacity(0.42 * cfg.effects.chromatic))
                        .offset(x: -1.6 * cfg.effects.chromatic, y: -0.6 * cfg.effects.chromatic)
                    Text(text)
                        .font(font)
                        .foregroundStyle(Color.cyan.opacity(0.42 * cfg.effects.chromatic))
                        .offset(x: 1.6 * cfg.effects.chromatic, y: 0.6 * cfg.effects.chromatic)
                }
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .modifier(LyricTextEffects(effects: cfg.effects, colors: cfg.colors, tint: artworkTint, isActive: isActive))
        .background {
            if isActive, cfg.effects.highlightCapsule {
                Capsule()
                    .fill(LyricColorResolver.fill(
                        cfg.colors.capsule,
                        artwork: artworkTint,
                        fallback: Color.white.opacity(0.16)
                    ))
                    .padding(.horizontal, -12)
                    .padding(.vertical, -7)
            }
        }
    }

    private func translationLine(_ text: String, isActive: Bool, baseSize: CGFloat, alignment: HorizontalAlignment) -> some View {
        Text(decorated(text))
            .font(translationFont(size: max(12, baseSize * typo.translationScale)))
            .foregroundStyle(translationFill(isActive: isActive))
            .multilineTextAlignment(textAlignment(for: alignment))
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
    }

    private func translationFont(size: CGFloat) -> Font {
        var font = Font.system(size: size, weight: typo.translationWeight.swiftUI, design: typo.design.swiftUI)
        if typo.translationItalic { font = font.italic() }
        return font
    }

    // MARK: Focus mode — only the active line, centred

    private func focusLyricsView(lines: [LyricLine]) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { _ in
            let positionMs = Int64(player.precisePosition * 1000)
            let active = lines.activeIndex(positionMs)

            VStack(spacing: 10) {
                Spacer(minLength: 0)
                if active >= 0 {
                    let line = lines[active]
                    let vocal = isVocalLine(line)
                    let baseSize = fontSize.syncedBaseSize * dynamicScale * lyricStyle.value.textSize * 1.12
                    Group {
                        if lyricWordMode != .line, !vocal,
                           let words = line.words, !words.isEmpty {
                            KaraokeWordsView(
                                words: words,
                                positionMs: positionMs,
                                customization: lyricStyle.value,
                                tint: artworkTint,
                                reduceMotion: reduceDecorativeMotion,
                                sungStyle: sungFill,
                                letterReveal: lyricWordMode == .characters
                            )
                            .font(lyricFont(size: baseSize, isActive: true, vocal: vocal))
                        } else {
                            Text(decorated(line.text))
                                .font(lyricFont(size: baseSize, isActive: true, vocal: vocal))
                                .foregroundStyle(lineFill(isActive: true, isPast: false, vocal: vocal))
                        }
                    }
                    .tracking(typo.tracking)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(active)
                    .transition(reduceDecorativeMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))

                    if translationDisplayMode == .originalAndTranslated,
                       let t = translationText(at: active) {
                        Text(decorated(t))
                            .font(translationFont(size: max(13, baseSize * typo.translationScale)))
                            .foregroundStyle(translationFill(isActive: true))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    InstrumentalBreakView(isActive: true, reduceMotion: reduceDecorativeMotion)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22 + cfg.layout.horizontalPadding)
            .adaptiveAnimation(motion.animation, value: active, reduceMotion: reduceDecorativeMotion)
            .contentShape(Rectangle())
            .onTapGesture {
                if active >= 0, cfg.interactions.tapToSeek {
                    seekToLine(lines[active])
                } else {
                    onInteraction?()
                }
            }
        }
    }

    // MARK: Reading mode — every line uniformly readable, free scrolling

    private func readingLyricsView(lines: [LyricLine]) -> some View {
        let baseSize = fontSize.syncedBaseSize * dynamicScale * lyricStyle.value.textSize * 0.78
        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 12 * lyricStyle.value.lineSpacing) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    let vocal = isVocalLine(line)
                    if cfg.vocals.showBackgroundVocals || !vocal {
                        Button {
                            seekToLine(line)
                        } label: {
                            Text(decorated(line.text))
                                .font(lyricFont(size: baseSize, isActive: false, vocal: vocal))
                                .tracking(typo.tracking)
                                .foregroundStyle(lineFill(isActive: false, isPast: false, vocal: vocal))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(cfg.interactions.tapToSeek ? "Plays the song from this line" : "")
                    }
                }
                if cfg.interactions.showAttribution {
                    attributionFooter()
                        .padding(.top, AppSpacing.md)
                }
            }
            .padding(.horizontal, AppSpacing.md + cfg.layout.horizontalPadding)
            .padding(.vertical, AppSpacing.md)
        }
    }

    private func plainLyricsRows(_ lines: [String], row: @escaping (String, Int) -> some View) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                row(line, index)
            }
        }
    }

    private func plainLyricsView(text: String, source: String) -> some View {
        let lines = text.components(separatedBy: .newlines)

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                if translationDisplayMode == .translatedOnly && translationActive {
                    plainLyricsRows(lines) { line, index in
                        let lineTranslation = translationText(at: index)
                        let delay = reduceDecorativeMotion ? 0 : min(Double(index), 10) * 0.02
                        return Text(decorated(lineTranslation ?? line))
                            .font(plainFont)
                            .tracking(typo.tracking)
                            .lineSpacing(5 * lyricStyle.value.lineSpacing)
                            .foregroundStyle(lineTranslation != nil ? plainTranslationFill : plainTextFill)
                            .contentTransition(.opacity)
                            .adaptiveAnimation(
                                .easeOut(duration: 0.32).delay(delay),
                                value: lineTranslation,
                                reduceMotion: reduceDecorativeMotion
                            )
                    }
                    .textSelection(.enabled)
                } else if translationActive {
                    plainLyricsRows(lines) { line, index in
                        let delay = reduceDecorativeMotion ? 0 : min(Double(index), 10) * 0.02
                        return Text(decorated(line))
                            .font(plainFont)
                            .tracking(typo.tracking)
                            .lineSpacing(5 * lyricStyle.value.lineSpacing)
                            .foregroundStyle(plainTextFill)
                            .modifier(TranslatedLineModifier(
                                translation: translationText(at: index),
                                font: plainTranslationFont,
                                reduceMotion: reduceDecorativeMotion,
                                staggerDelay: delay
                            ))
                    }
                    .textSelection(.enabled)
                } else {
                    Text(decorated(text))
                        .font(plainFont)
                        .foregroundStyle(plainTextFill)
                        .tracking(typo.tracking)
                        .lineSpacing(5 * lyricStyle.value.lineSpacing)
                        .textSelection(.enabled)
                }

                if cfg.interactions.showAttribution {
                    attributionFooter()
                        .padding(.top, AppSpacing.md)
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, AppSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var loadingView: some View {
        VStack(spacing: AppSpacing.sm) {
            ProgressView()
                .tint(AppTheme.accent)
            Text("Loading lyrics…")
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading lyrics")
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label("No lyrics available", systemImage: "quote.bubble")
        } description: {
            Text("Lyrics couldn't be found for this track.")
        } actions: {
            Button {
                Haptics.selection()
                isImportingLRC = true
            } label: {
                Label("Import .lrc File", systemImage: "doc.badge.plus")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Import LRC lyrics file")

            if player.current != nil {
                Button {
                    openVersionPicker()
                } label: {
                    Label("Browse LRCLIB Versions", systemImage: "rectangle.stack")
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func attributionFooter() -> some View {
        HStack(spacing: AppSpacing.sm) {
            if let source = player.lyrics?.source, !source.isEmpty,
               source != "Custom", source != "Custom LRC" {
                Text("Lyrics from \(source)")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
                    .accessibilityLabel("Lyrics provided by \(source)")
            }
            Spacer()

            Button {
                Haptics.selection()
                showReportDialog = true
            } label: {
                Image(systemName: "flag")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.subtle)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Report a Problem")
            .accessibilityHint("Submit feedback about inaccurate or out-of-sync lyrics")
        }
        .padding(.bottom, AppSpacing.md)
    }

    private var reportConfirmationBanner: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(AppTheme.success)
            Text(reportMessage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.primaryText)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.xs)
        .background(AppTheme.card, in: Capsule())
        .accessibilityAddTraits(.isStaticText)
    }

    private func openVersionPicker() {
        showVersionPicker = true
        guard let song = player.current, candidates.isEmpty, !loadingCandidates else { return }
        loadingCandidates = true
        candidateError = nil
        Task {
            do {
                let found = try await Lrclib.candidates(title: song.title, artist: song.artist, durationMs: song.durationMs)
                guard player.current?.videoId == song.videoId else { return }
                candidates = found
            } catch is CancellationError {
            } catch {
                candidateError = error.localizedDescription
            }
            loadingCandidates = false
        }
    }

    private func apply(_ candidate: LyricsCandidate) {
        guard let text = candidate.lrcText, !text.isEmpty else { return }
        player.applyLyrics(text, source: "LRCLIB")
        appliedCandidate = candidate
        Haptics.notification(.success)
        showVersionPicker = false
    }

    private var versionPicker: some View {
        NavigationStack {
            List {
                if loadingCandidates {
                    ContentUnavailableView {
                        Label("Searching LRCLIB…", systemImage: "magnifyingglass")
                    } description: {
                        ProgressView()
                    }
                    .listRowBackground(Color.clear)
                } else if let candidateError {
                    ContentUnavailableView {
                        Label("Couldn't load versions", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(candidateError)
                    } actions: {
                        Button("Try Again") {
                            candidates = []
                            openVersionPicker()
                        }
                    }
                    .listRowBackground(Color.clear)
                } else if candidates.isEmpty {
                    ContentUnavailableView(
                        "No other versions",
                        systemImage: "quote.bubble",
                        description: Text("LRCLIB has no other lyrics for this track.")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(candidates) { candidate in
                            Button {
                                apply(candidate)
                            } label: {
                                candidateRow(candidate)
                            }
                            .disabled(candidate.lrcText?.isEmpty ?? true)
                        }
                    } footer: {
                        Text("Your choice applies until the song is played again or you choose Search Again.")
                    }
                }
            }
            .navigationTitle("Lyrics Versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showVersionPicker = false }
                }
                if appliedCandidate != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Automatic") {
                            appliedCandidate = nil
                            player.refreshLyrics()
                            showVersionPicker = false
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var translationEngineName: String {
        switch manager.translationEngine {
        case .appleTranslation: return String(localized: "Apple Translation")
        case .onDeviceModels: return String(localized: "On Device Models")
        case .fastest: return String(localized: "Fastest")
        }
    }

    private var lyricsInfoSheet: some View {
        NavigationStack {
            List {
                if let lyrics = player.lyrics {
                    Section("Source") {
                        LabeledContent("Lyrics from", value: lyrics.source)
                        if let appliedCandidate, lyrics.source == "LRCLIB" {
                            LabeledContent("Version", value: "\(appliedCandidate.trackName) — \(appliedCandidate.artistName)")
                        }
                        if lyrics.source == "LRCLIB" {
                            Button {
                                if let url = URL(string: "https://lrclib.net") { openURL(url) }
                            } label: {
                                Label("Open LRCLIB", systemImage: "arrow.up.forward.app")
                            }
                        }
                    }
                }

                Section {
                    if translationActive {
                        LabeledContent("Translate with", value: translationEngineName)
                        LabeledContent(
                            "Translate to",
                            value: translationLanguageName(for: manager.preferredTargetLanguage?.minimalIdentifier ?? "")
                        )
                        switch translationStatus {
                        case .done:
                            Label("Translated on device", systemImage: "checkmark.circle")
                                .foregroundStyle(AppTheme.subtle)
                        case .translating:
                            Label("Translating…", systemImage: "hourglass")
                                .foregroundStyle(AppTheme.subtle)
                        case let .failed(reason):
                            Label(reason, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        case .idle:
                            Text("Translation hasn't run for this song yet.")
                                .foregroundStyle(AppTheme.subtle)
                        }
                    } else if translationDisplayMode == .original {
                        Text("Translation is off for this view. Turn it on in the lyrics options menu.")
                            .foregroundStyle(AppTheme.subtle)
                    } else {
                        Text("No translation is available for this song.")
                            .foregroundStyle(AppTheme.subtle)
                    }
                } header: {
                    Text("Translation")
                } footer: {
                    Text("Lyrics remain the property of their respective rights holders and are shown for personal use only.")
                }
            }
            .navigationTitle("About These Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showLyricsInfoSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func candidateRow(_ c: LyricsCandidate) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(c.trackName.isEmpty ? String(localized: "Untitled") : c.trackName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                Text([c.artistName, c.albumName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • "))
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                HStack(spacing: AppSpacing.xs) {
                    if c.isInstrumental {
                        Text("Instrumental")
                    } else if c.hasSyncedLyrics {
                        Text("Synced")
                    } else {
                        Text("Plain text")
                    }
                    if let d = c.durationS {
                        Text(verbatim: formatTime(d))
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
            }
            Spacer()
            if appliedCandidate?.id == c.id {
                Image(systemName: "checkmark").foregroundStyle(AppTheme.textAccent)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Lyrics from \(c.trackName.isEmpty ? "Untitled" : c.trackName) by \(c.artistName)")
        .accessibilityAddTraits(.isButton)
    }

    private func scrollToLine(_ target: Int, with proxy: ScrollViewProxy) {
        if reduceDecorativeMotion {
            proxy.scrollTo(target, anchor: lyricScrollAnchor)
        } else {
            // Fast-out / smooth-settle curve: the column glides into place
            // without a perceptible bounce or a slow drift.
            withAnimation(.timingCurve(0.2, 0.65, 0.25, 1.0, duration: max(0.15, cfg.sync.scrollDuration))) {
                proxy.scrollTo(target, anchor: lyricScrollAnchor)
            }
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                let content = try String(contentsOf: url, encoding: .utf8)
                player.importCustomLyrics(content)
                Haptics.notification(.success)
            } catch {
                importErrorMessage = error.localizedDescription
                Haptics.notification(.error)
            }
        case let .failure(error):
            importErrorMessage = error.localizedDescription
            Haptics.notification(.error)
        }
    }

    private func showBanner(_ message: String) {
        reportMessage = message
        Haptics.notification(.success)
        withAnimation(reduceDecorativeMotion ? nil : .easeInOut(duration: 0.25)) {
            showReportConfirmation = true
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation(reduceDecorativeMotion ? nil : .easeInOut(duration: 0.25)) {
                showReportConfirmation = false
            }
        }
    }
}

/// Tiny display-cadence observer whose only job is to publish active-line
/// boundaries. The expensive lyric rows are not dependent on the timeline;
/// SwiftUI invalidates the container only when the integer line index changes.
private struct ActiveLineClock: View {
    @EnvironmentObject private var player: Player
    let lines: [LyricLine]
    @Binding var activeIndex: Int

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !player.isPlaying)) { context in
            Color.clear
                .frame(width: 0, height: 0)
                .onChange(of: context.date) { _, _ in
                    updateActiveLine()
                }
        }
        .onChange(of: player.position) { _, _ in
            // Tapping a lyric or scrubbing while paused must re-evaluate the
            // active line immediately even though the display-cadence timeline
            // is intentionally frozen.
            updateActiveLine()
        }
        .task { updateActiveLine() }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @MainActor
    private func updateActiveLine() {
        let next = lines.activeIndex(Int64(player.precisePosition * 1000))
        if next != activeIndex { activeIndex = next }
    }
}

private struct InstrumentalBreakView: View {
    let isActive: Bool
    let reduceMotion: Bool

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { dot in
                Circle()
                    .frame(width: 8, height: 8)
                    .opacity(isActive ? 0.9 - Double(dot) * 0.15 : 0.35)
            }
        }
        .foregroundStyle(isActive ? AppTheme.primaryText : AppTheme.subtle)
        .padding(.vertical, AppSpacing.xxs)
        .scaleEffect(isActive && !reduceMotion ? 1.06 : 1.0, anchor: .leading)
        .adaptiveAnimation(.easeInOut(duration: 0.3), value: isActive, reduceMotion: reduceMotion)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Instrumental break")
    }
}

private struct TranslatedLineModifier: ViewModifier {
    let translation: String?
    let font: Font
    var isActive: Bool = true
    var isPast: Bool = false
    var reduceMotion: Bool = false
    var staggerDelay: Double = 0

    private var translationOpacity: Double {
        if isActive { return 0.78 }
        return isPast ? 0.48 : 0.60
    }

    private var translationTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .offset(y: 6))
                .combined(with: .scale(scale: 0.97, anchor: .topLeading)),
            removal: .opacity
        )
    }

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            content
            if let translation, !translation.isEmpty {
                Text(translation)
                    .font(font)
                    .foregroundStyle(AppTheme.primaryText.opacity(translationOpacity))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .transition(translationTransition)
                    .id(translation)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .adaptiveAnimation(
            .spring(response: 0.44, dampingFraction: 0.88).delay(staggerDelay),
            value: translation,
            reduceMotion: reduceMotion
        )
    }
}
