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
    @Environment(\.openURL) private var openURL

    var onDismissLyrics: (() -> Void)? = nil
    var artworkTint: Color = .white
    var chromeVisible: Bool = true
    var onInteraction: (() -> Void)? = nil

    @AppStorage("lyrics.fontSize") private var fontSizeRaw: String = LyricsFontSize.medium.rawValue
    @ScaledMetric(relativeTo: .title2) private var dynamicScale: CGFloat = 1.0
    @ObservedObject private var lyricStyle = LyricCustomizationStore.shared

    @State private var isUserScrolling = false
    @State private var isImportingLRC = false
    @State private var importErrorMessage: String?
    @State private var showReportDialog = false
    @State private var showReportConfirmation = false
    @State private var reportMessage = ""
    @State private var showSingSheet = false
    @State private var showAddToPlaylist = false
    @State private var entered = false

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
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { translationOffered = offered }
        }
        guard translationDisplayMode != .original else {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                translated = nil
                translationStatus = .idle
            }
            return
        }
        let target = manager.effectiveTargetLanguage()
        if let cached = await manager.cachedTranslation(for: song, target: target) {
            guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.88)) {
                translated = cached
                translationStatus = .done
            }
            return
        }
        translationStatus = .translating
        if let result = await manager.translatedLyrics(for: song, target: target) {
            guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.88)) {
                translated = result
                translationStatus = .done
            }
            return
        }
        guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
        translated = nil
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { translationOffered = false }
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

    private func syncedFont(weight: Font.Weight) -> Font {
        .system(size: fontSize.syncedBaseSize * dynamicScale, weight: weight, design: .default)
    }

    private func translationFont(weight: Font.Weight = .medium) -> Font {
        .system(size: max(14, (fontSize.syncedBaseSize - 9) * dynamicScale), weight: weight, design: .default)
    }

    private var plainFont: Font {
        .system(size: fontSize.plainBaseSize * dynamicScale, weight: .semibold, design: .default)
    }

    private var plainTranslationFont: Font {
        .system(size: max(13, (fontSize.plainBaseSize - 3) * dynamicScale), weight: .regular, design: .default)
    }

    // MARK: StyleKit (Core Customization — Lyrics)

    private var skLyrics: SKLyricsEngine { .shared }
    private var skTypography: SKLyricsTypography { skLyrics.current.typography }
    private var skTextShadow: SKShadowSpec {
        skLyrics.hasCustomColoring ? skLyrics.current.colors.textShadow : SKShadowSpec()
    }

    private func skLineFont(size: CGFloat, isActive: Bool) -> Font {
        guard skLyrics.hasCustomTypography else {
            return .system(size: size, weight: isActive ? .bold : .semibold)
        }
        return skTypography.primary.font(size: size)
    }

    private func skLineFill(isActive: Bool, isPast: Bool) -> AnyShapeStyle {
        let engine = skLyrics
        guard engine.hasCustomColoring else { return AnyShapeStyle(Color.white) }
        let spec = engine.current.colorSpec(for: isActive ? .active : (isPast ? .previous : .upcoming))
        switch spec.kind {
        case .gradient:
            return AnyShapeStyle(LinearGradient(colors: spec.gradientColors, startPoint: .leading, endPoint: .trailing))
        case .solid, .artworkAdaptive:
            return AnyShapeStyle(spec.resolved(artwork: engine.artworkColor))
        }
    }

    private func skTranslationColor(isActive: Bool) -> Color {
        let engine = skLyrics
        guard engine.hasCustomColoring else { return .white.opacity(isActive ? 0.8 : 0.6) }
        return engine.current.colors.translation.resolved(artwork: engine.artworkColor)
    }

    /// How word-timing lyrics render for the active line, driven live by the
    /// user's animation-style pick in Core Customization.
    private enum LyricWordMode {
        case karaoke, characters, line
    }

    private var lyricWordMode: LyricWordMode {
        switch skLyrics.current.animation.style {
        case .characterReveal, .typewriter: return .characters
        case .fade, .blurTransition: return .line
        default: return .karaoke
        }
    }

    /// The sung fill colour — StyleKit's word-highlight spec, white by
    /// default so the stock look is unchanged.
    private var skSungColor: Color {
        skLyrics.current.colors.wordHighlight.resolved(artwork: skLyrics.artworkColor)
    }

    var body: some View {
        VStack(spacing: 0) {
            if chromeVisible, player.current != nil {
                compactHeader
                    .opacity(entered ? 1 : 0)
                    .offset(y: entered ? 0 : -14)
                    .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.85).delay(0.06), value: entered)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
            }

            lyricsContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(entered ? 1 : 0)
                .offset(y: entered ? 0 : 18)
                .blur(radius: entered ? 0 : 7)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86), value: entered)
                .overlay(alignment: .bottomTrailing) {
                    if chromeVisible {
                        HStack(spacing: 8) {
                            if showSingControl {
                                SingVocalLevelControl(onOpenSingSettings: { showSingSheet = true })
                                    .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                            }
                        }
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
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
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                    }
                }
        }
        .fontDesign(.default)
        .overlay(alignment: .top) {
            if showReportConfirmation {
                reportConfirmationBanner
                    .padding(.top, AppSpacing.sm)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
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
            translated = nil
            translationStatus = .idle
            translationOffered = false
            candidates = []
            candidateError = nil
            appliedCandidate = nil
            refreshTranslation()
        }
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

    private func seekToLine(_ line: LyricLine) {
        guard chromeVisible else {
            onInteraction?()
            return
        }
        Haptics.selection()
        isUserScrolling = false
        player.seek(to: Double(line.startMs) / 1000)
        if !player.isPlaying {
            player.toggle()
        }
    }

    @ViewBuilder
    private var lyricsContent: some View {
        switch player.lyrics {
        case let .synced(lines, source)?:
            syncedLyricsView(lines: lines, source: source)
        case let .plain(text, source)?:
            plainLyricsView(text: text, source: source)
        case nil:
            if player.lyricsLoading {
                loadingView
            } else {
                emptyView
            }
        }
    }

    private var lyricAlignment: HorizontalAlignment {
        switch lyricStyle.value.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private var lyricFrameAlignment: Alignment {
        switch lyricStyle.value.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private var lyricTextAlignment: TextAlignment {
        switch lyricStyle.value.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func syncedLyricsView(lines: [LyricLine], source: String) -> some View {
        ProgressReader { progress in
            let positionMs = Int64(progress.position * 1000)
            let active = lines.activeIndex(positionMs)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: lyricAlignment, spacing: 20 * lyricStyle.value.lineSpacing) {
                        if let first = lines.first, first.startMs > Self.instrumentalGapThresholdMs {
                            InstrumentalBreakView(isActive: positionMs < first.startMs, reduceMotion: reduceMotion)
                                .id("instrumental-intro")
                        }

                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            if index > 0 {
                                let prevLine = lines[index - 1]
                                let prevEnd = prevLine.words?.last?.endMs ?? prevLine.endMs
                                if line.startMs - prevEnd > Self.instrumentalGapThresholdMs {
                                    InstrumentalBreakView(
                                        isActive: positionMs >= prevEnd && positionMs < line.startMs,
                                        reduceMotion: reduceMotion
                                    )
                                    .id("instrumental-\(index)")
                                }
                            }

                            syncedLineRow(
                                line: line,
                                index: index,
                                isActive: index == active,
                                isPast: index < active,
                                distanceFromActive: abs(index - active),
                                positionMs: positionMs
                            )
                            .id(index)
                        }

                        attributionFooter()
                            .padding(.top, AppSpacing.md)
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 112)
                    .frame(maxWidth: .infinity, alignment: lyricFrameAlignment)
                }
                .scrollIndicators(.hidden)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.06),
                            .init(color: .black, location: 0.84),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { _ in
                            if !isUserScrolling { isUserScrolling = true }
                            if !chromeVisible { onInteraction?() }
                        }
                )
                .onChange(of: active) { _, newActive in
                    guard !isUserScrolling else { return }
                    scrollToLine(max(newActive, 0), with: proxy)
                }
                .onAppear {
                    if active >= 0 {
                        proxy.scrollTo(active, anchor: .center)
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
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                        .accessibilityLabel("Return to current lyric line")
                        .accessibilityHint("Resumes automatic scrolling to the active lyric")
                    }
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
        positionMs: Int64
    ) -> some View {
        let baseSize = fontSize.syncedBaseSize * dynamicScale * lyricStyle.value.textSize
        let lineTranslation = translationActive ? translationText(at: index) : nil
        let mainText = translationDisplayMode == .translatedOnly ? (lineTranslation ?? line.text) : line.text
        let wordMode = lyricWordMode
        let showWordSync = isActive && mainText == line.text && wordMode != .line
        // Line-level reveal for progressive styles when the source provides
        // only line timing — mirrors SKLyricsAnimationEngine.revealFraction.
        let lineReveal: CGFloat = {
            guard isActive, !showWordSync else { return 1 }
            return SKLyricsAnimationEngine.shared.revealFraction(
                style: skLyrics.current.animation,
                lineStartMs: line.startMs, lineEndMs: line.endMs, positionMs: positionMs
            )
        }()

        Button {
            seekToLine(line)
        } label: {
            VStack(alignment: lyricAlignment, spacing: 5) {
                Group {
                    if showWordSync, let words = line.words, !words.isEmpty {
                        KaraokeWordsView(
                            words: words,
                            positionMs: positionMs,
                            customization: lyricStyle.value,
                            tint: artworkTint,
                            reduceMotion: reduceMotion,
                            sungColor: skSungColor,
                            letterReveal: wordMode == .characters
                        )
                        .font(.system(size: baseSize, weight: .bold))
                    } else {
                        Text(mainText)
                            .font(skLineFont(size: baseSize, isActive: isActive))
                            .tracking(skTypography.primary.tracking - 0.3)
                            .foregroundStyle(skLineFill(isActive: isActive, isPast: isPast))
                            .shadow(
                                color: skTextShadow.color,
                                radius: skTextShadow.enabled ? skTextShadow.radius : 0,
                                x: skTextShadow.x, y: skTextShadow.y
                            )
                            .multilineTextAlignment(lyricTextAlignment)
                            .contentTransition(.opacity)
                            .mask(alignment: .leading) {
                                if lineReveal < 1 {
                                    GeometryReader { geo in
                                        Rectangle().frame(width: geo.size.width * lineReveal)
                                    }
                                }
                            }
                            .background {
                                if isActive, skLyrics.current.effects.highlightCapsule.enabled {
                                    Capsule()
                                        .fill(skLyrics.current.colors.highlightBackground.resolved(artwork: skLyrics.artworkColor))
                                        .padding(.horizontal, -10)
                                        .padding(.vertical, -6)
                                }
                            }
                    }
                }
                .tracking(-0.3)
                .lineSpacing(4 * lyricStyle.value.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)

                if translationDisplayMode == .originalAndTranslated, let lineTranslation {
                    Text(lineTranslation)
                        .font(translationFont(weight: .medium))
                        .foregroundStyle(skTranslationColor(isActive: isActive))
                        .multilineTextAlignment(lyricTextAlignment)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: lyricFrameAlignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(KaraokeLineEffects(
            isActive: isActive,
            isPast: isPast,
            distanceFromActive: distanceFromActive,
            customization: lyricStyle.value,
            reduceMotion: reduceMotion,
            increasedContrast: accessibilityContrast == .increased,
            isUserScrolling: isUserScrolling,
            tint: artworkTint
        ))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [mainText, translationDisplayMode == .originalAndTranslated ? lineTranslation : nil].compactMap { $0 }.joined(separator: ". ")))
        .accessibilityHint("Plays the song from this line")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityAction(named: "Play from here") { seekToLine(line) }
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
                        let delay = reduceMotion ? 0 : min(Double(index), 10) * 0.02
                        return Text(lineTranslation ?? line)
                            .font(plainFont)
                            .tracking(-0.2)
                            .lineSpacing(5)
                            .foregroundStyle(AppTheme.primaryText)
                            .contentTransition(.opacity)
                            .adaptiveAnimation(
                                .easeOut(duration: 0.32).delay(delay),
                                value: lineTranslation,
                                reduceMotion: reduceMotion
                            )
                    }
                    .textSelection(.enabled)
                } else if translationActive {
                    plainLyricsRows(lines) { line, index in
                        let delay = reduceMotion ? 0 : min(Double(index), 10) * 0.02
                        return Text(line)
                            .font(plainFont)
                            .tracking(-0.2)
                            .lineSpacing(5)
                            .foregroundStyle(AppTheme.primaryText)
                            .modifier(TranslatedLineModifier(
                                translation: translationText(at: index),
                                font: plainTranslationFont,
                                reduceMotion: reduceMotion,
                                staggerDelay: delay
                            ))
                    }
                    .textSelection(.enabled)
                } else {
                    Text(text)
                        .font(plainFont)
                        .foregroundStyle(AppTheme.primaryText)
                        .tracking(-0.2)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                }

                attributionFooter()
                    .padding(.top, AppSpacing.md)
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
        if reduceMotion {
            proxy.scrollTo(target, anchor: .center)
        } else {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.92)) {
                proxy.scrollTo(target, anchor: .center)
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
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            showReportConfirmation = true
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                showReportConfirmation = false
            }
        }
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
