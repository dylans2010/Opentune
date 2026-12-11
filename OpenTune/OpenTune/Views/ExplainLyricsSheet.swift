import OpenTuneCore
import SwiftUI

struct ExplainLyricsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library

    let song: Song
    let lines: [String]
    let translatedLines: [String]?

    private enum Phase: Equatable {
        case loading
        case ready(LyricsExplanation)
        case unavailable(String)
    }

    @State private var phase = Phase.loading
    @State private var generation = 0
    @State private var loadedTranslation: [String]?
    @State private var isInLibrary = true
    @State private var suggestion: Bool?

    private var request: LyricsExplanationRequest {
        LyricsExplanationRequest(
            videoId: song.videoId, title: song.title, artist: song.artistLine, lines: lines,
            translatedLines: translatedLines ?? loadedTranslation
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    header
                    switch phase {
                    case .loading:
                        loadingCard
                    case let .ready(explanation):
                        explanationCards(explanation)
                    case let .unavailable(message):
                        unavailableCard(message)
                    }
                }
                .padding(AppSpacing.lg)
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.background)
            .navigationTitle("Explain Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if case .ready = phase {
                        Button {
                            Haptics.selection()
                            generation += 1
                        } label: {
                            Label("Explain Again", systemImage: "arrow.clockwise")
                        }
                        .accessibilityIdentifier("explain-lyrics-again")
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task(id: generation) {
            await load(regenerate: generation > 0)
        }
    }

    private struct LyricsFacts {
        var lines = 0
        var words = 0
        var uniqueShare = 0
        var hook: String?
        var hookCount = 0
    }

    private var facts: LyricsFacts {
        var result = LyricsFacts()
        var counts: [String: (text: String, count: Int)] = [:]
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            result.lines += 1
            result.words += line.split(whereSeparator: \.isWhitespace).count
            counts[line.lowercased(), default: (line, 0)].count += 1
        }
        if result.lines > 0 { result.uniqueShare = Int((Double(counts.count) / Double(result.lines) * 100).rounded()) }
        if let top = counts.values.max(by: { $0.count < $1.count }), top.count >= 2 {
            result.hook = top.text
            result.hookCount = top.count
        }
        return result
    }

    private var header: some View {
        HStack(spacing: AppSpacing.md) {
            Artwork(url: song.thumbnailUrl, size: Art.card, corner: AppRadius.lg)
                .frame(width: 88, height: 88)
                .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(2)
                SubtitleLine(text: song.artistLine, explicit: song.isExplicit == true, font: .subheadline)
                Label("Apple Intelligence", systemImage: "apple.intelligence")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AppTheme.intelligenceGradient, in: Capsule())
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private static let loadingSteps: [LocalizedStringKey] = [
        "Reading the lyrics…",
        "Finding themes…",
        "Composing the story…",
        "Finishing touches…"
    ]

    private var loadingCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(spacing: AppSpacing.md) {
                ZStack {
                    Circle()
                        .fill(AppTheme.intelligenceGradient)
                        .frame(width: 46, height: 46)
                        .phaseAnimator([false, true]) { circle, pulse in
                            circle
                                .scaleEffect(pulse ? 1.12 : 0.94)
                                .opacity(pulse ? 0.85 : 1)
                        } animation: { _ in
                            .easeInOut(duration: 1.1)
                        }
                    Image(systemName: "apple.intelligence")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    TimelineView(.periodic(from: .now, by: 1.8)) { context in
                        let step = Int(context.date.timeIntervalSinceReferenceDate / 1.8) % Self.loadingSteps.count
                        Text(Self.loadingSteps[step])
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.intelligenceGradient)
                            .contentTransition(.numericText())
                            .animation(.easeInOut(duration: 0.3), value: step)
                    }
                    Text("Written on this device — can take a few seconds.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 9) {
                ForEach(0..<3, id: \.self) { row in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(AppTheme.subtle.opacity(0.18))
                        .frame(width: [0.92, 0.68, 0.8][row] * 320)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 10)
                        .phaseAnimator([false, true]) { bar, shimmer in
                            bar.opacity(shimmer ? 0.45 : 1)
                        } animation: { _ in
                            .easeInOut(duration: 1.0).delay(Double(row) * 0.18)
                        }
                }
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.md)
        .intelligenceCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Explaining the lyrics")
    }

    private func unavailableCard(_ message: String) -> some View {
        VStack(spacing: AppSpacing.md) {
            Image(systemName: "text.badge.xmark")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(AppTheme.intelligenceGradient)
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppTheme.primaryText)
                .multilineTextAlignment(.center)
            if LyricsExplainer.isModelAvailable {
                Button("Try Again") { generation += 1 }
                    .liquidGlassButton()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(AppSpacing.lg)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .liquidGlass(in: Capsule(), tint: tint.opacity(0.16))
    }

    private func factTile(_ value: String, _ label: String, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(value)
                .font(.title3.bold())
                .foregroundStyle(AppTheme.primaryText)
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.sm)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous), tint: tint.opacity(0.08))
        .accessibilityElement(children: .combine)
    }

    private func suggestButton(more: Bool) -> some View {
        let chosen = suggestion == more
        return Button {
            Haptics.impact(.light)
            suggestion = more
            let song = song
            Task {
                await UserMusicRecommendationManager.shared.recordPreference(
                    for: song, event: more ? .recommendationAccepted : .recommendationRejected
                )
            }
        } label: {
            Label(
                more ? String(localized: "Suggest More") : String(localized: "Suggest Less"),
                systemImage: more
                    ? (chosen ? "hand.thumbsup.fill" : "hand.thumbsup")
                    : (chosen ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(chosen ? AppTheme.textAccent : AppTheme.primaryText)
            .padding(.horizontal, 11)
            .frame(minHeight: 36)
            .liquidGlass(in: Capsule(), tint: chosen ? AppTheme.accent.opacity(0.2) : nil, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier(more ? "explain-lyrics-suggest-more" : "explain-lyrics-suggest-less")
    }

    private func sectionHeader(_ title: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: systemImage)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryText)
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func shareText(_ explanation: LyricsExplanation) -> String {
        var parts = ["\(song.title) — \(song.artistLine)"]
        if let tagline = explanation.tagline { parts.append(tagline) }
        parts.append(explanation.summary)
        if let message = explanation.message { parts.append(message) }
        return parts.joined(separator: "\n\n")
    }

    @ViewBuilder
    private func explanationCards(_ explanation: LyricsExplanation) -> some View {
        let palette = WhatsNewPalette.colors
        let facts = facts

        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            if let tagline = explanation.tagline, !tagline.isEmpty {
                Text(tagline)
                    .font(.title2.bold())
                    .foregroundStyle(AppTheme.intelligenceGradient)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(explanation.summary)
                .font(.body)
                .foregroundStyle(AppTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    if let mood = explanation.mood, !mood.isEmpty { chip(mood, tint: palette[2]) }
                    ForEach(Array((explanation.keywords ?? []).enumerated()), id: \.offset) { position, word in
                        chip(word, tint: palette[(position + 3) % palette.count])
                    }
                }
                .padding(.vertical, 2)
            }
            if !isInLibrary {
                HStack(spacing: AppSpacing.xs) {
                    suggestButton(more: true)
                    suggestButton(more: false)
                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.md)
        .intelligenceCard()

        HStack(spacing: AppSpacing.xs) {
            factTile(facts.lines.formatted(), String(localized: "Lines"), systemImage: "text.alignleft", tint: palette[3])
            factTile(facts.words.formatted(), String(localized: "Words"), systemImage: "textformat.abc", tint: palette[5])
            factTile("\(facts.uniqueShare)%", String(localized: "Unique lines"), systemImage: "sparkle", tint: palette[0])
            factTile(facts.hookCount > 0 ? "×\(facts.hookCount)" : "–", String(localized: "Hook repeats"), systemImage: "repeat", tint: palette[1])
        }

        if let start = explanation.arcStart, let end = explanation.arcEnd {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                sectionHeader(String(localized: "Emotional arc"), systemImage: "waveform.path", tint: palette[1])
                HStack(spacing: AppSpacing.sm) {
                    chip(start, tint: palette[3])
                    Image(systemName: "arrow.right")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(AppTheme.subtle)
                        .accessibilityLabel("to")
                    chip(end, tint: palette[0])
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.md)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            .accessibilityElement(children: .combine)
        }

        detailCard(String(localized: "How it unfolds"), systemImage: "arrow.right.circle.fill", tint: palette[3], text: explanation.story)
        detailCard(String(localized: "Who is speaking"), systemImage: "person.wave.2.fill", tint: palette[4], text: explanation.perspective)
        detailCard(String(localized: "The takeaway"), systemImage: "lightbulb.fill", tint: palette[6], text: explanation.message)

        if !explanation.themes.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                sectionHeader(String(localized: "Themes"), systemImage: "square.grid.2x2.fill", tint: palette[2])
                ForEach(Array(explanation.themes.enumerated()), id: \.offset) { position, theme in
                    HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
                        Text("\(position + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette[(position + 2) % palette.count])
                            .frame(width: 18)
                        Text(theme)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.md)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        }

        if let imagery = explanation.imagery, !imagery.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                sectionHeader(String(localized: "Imagery"), systemImage: "photo.artframe", tint: palette[7])
                ForEach(imagery) { image in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(image.line)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                        Text(image.meaning)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.md)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        }

        if !explanation.notes.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                sectionHeader(String(localized: "Key lines"), systemImage: "quote.opening", tint: palette[0])
                ForEach(Array(explanation.notes.enumerated()), id: \.offset) { position, note in
                    HStack(alignment: .top, spacing: AppSpacing.sm) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(palette[position % palette.count].gradient)
                            .frame(width: 4)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("“\(note.line)”")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.primaryText)
                            Text(note.meaning)
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.md)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        }

        if let hook = facts.hook {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                sectionHeader(String(localized: "The hook"), systemImage: "repeat", tint: palette[5])
                Text("“\(hook)”")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The most repeated line, sung \(facts.hookCount) times. Counted from the lyrics, not written by Apple Intelligence.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.md)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            .accessibilityElement(children: .combine)
        }

        detailCard(String(localized: "Lost in translation"), systemImage: "translate", tint: palette[4], text: explanation.languageNote)

        ShareLink(item: shareText(explanation)) {
            Label("Share Explanation", systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity)
        }
        .liquidGlassButton()
        .controlSize(.large)
        .accessibilityIdentifier("explain-lyrics-share")

        VStack(alignment: .leading, spacing: 4) {
            Text("Written on this device by Apple Intelligence from the lyrics alone. It is an interpretation and can be wrong.")
            if explanation.usedTranslation {
                Text("It read the original words together with the translation.")
            }
            if !explanation.coveredWholeSong {
                Text("This song is long, so only the first part of the lyrics was read.")
            }
        }
        .font(.caption)
        .foregroundStyle(AppTheme.subtle)
    }

    @ViewBuilder
    private func detailCard(_ title: String, systemImage: String, tint: Color, text: String?) -> some View {
        if let text, !text.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                sectionHeader(title, systemImage: systemImage, tint: tint)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.md)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        }
    }

    private func load(regenerate: Bool) async {
        isInLibrary = song.isLocalTrack || library.allLibrarySongs.contains { $0.videoId == song.videoId }
        if translatedLines == nil, loadedTranslation == nil {
            let manager = LyricsTranslationManager.shared
            if manager.translationMode != .original,
               let cached = await manager.cachedTranslation(for: song, target: manager.effectiveTargetLanguage()) {
                loadedTranslation = cached.lines.map(\.translated)
            }
        }
        if !regenerate, let cached = await LyricsExplainer.shared.cached(for: request) {
            phase = .ready(cached)
            return
        }
        phase = .loading
        do {
            let explanation = try await LyricsExplainer.shared.explanation(for: request, regenerate: regenerate)
            guard !Task.isCancelled else { return }
            Haptics.notification(.success)
            phase = .ready(explanation)
        } catch is CancellationError {
            return
        } catch let error as LyricsExplainerError {
            guard !Task.isCancelled else { return }
            phase = .unavailable(Self.message(for: error))
        } catch {
            guard !Task.isCancelled else { return }
            phase = .unavailable(Self.message(for: .failed))
        }
    }

    private static func message(for error: LyricsExplainerError) -> String {
        switch error {
        case .noLyrics:
            return String(localized: "There aren't enough lyrics to explain this song.")
        case .modelUnavailable:
            return String(localized: "Explain Lyrics needs Apple Intelligence, which isn't available on this device right now.")
        case .declined:
            return String(localized: "Apple Intelligence declined to explain these lyrics.")
        case .failed:
            return String(localized: "The lyrics couldn't be explained this time.")
        }
    }
}
