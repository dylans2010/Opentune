import OpenTuneCore
import SwiftUI

enum SolarEclipsePreviewLyrics {
    static let startMs: Int64 = 42_000
    static let endMs: Int64 = 50_400

    static let lines: [LyricLine] = [
        line(36_000, 40_600, "She's from Texas, I can tell, baby"),
        line(42_000, 44_350, "Big wooden wheel, where should I go?"),
        line(44_600, 46_900, "(Johnny Manziel with hits that I throw)"),
        line(47_100, 49_400, "College Station nights you used to know"),
        line(49_800, 52_400, "Now you're getting fried down in River Oaks, I already know"),
        line(54_500, 57_500, "Sugar Land, Pearland, Woodlands, you just need a good man, oh, yeah"),
    ]

    private static func line(_ start: Int64, _ end: Int64, _ text: String) -> LyricLine {
        // No word array is synthesized here. Word-by-word rendering is shown
        // only when the caller supplies lyrics with genuine word timings.
        LyricLine(startMs: start, endMs: end, text: text)
    }
}

/// The shared lyrics preview — driven by the same `LyricRenderStyle`,
/// `KaraokeWordsView` and `KaraokeLineEffects` the production LyricsPane uses.
/// Pass `style` to preview a draft/different style without touching the store;
/// `animated: false` renders a fixed mid-line frame for gallery cards.
struct LyricsCustomizationPreview: View {
    var tint: Color = Color(red: 1.0, green: 0.62, blue: 0.24)
    /// nil = the live store value.
    var style: LyricCustomization? = nil
    /// Actual lyrics to render (e.g. the currently playing song). nil =
    /// the built-in Solar Eclipse sample.
    var lines: [LyricLine]? = nil
    /// Gallery cards pass false — a static frame, no per-frame cost.
    var animated: Bool = true
    /// Preview line font size (points before textSize scaling).
    var pointSize: CGFloat = 24
    /// Optional number of lines around the active row. Gallery cards use a
    /// small window instead of squeezing/cropping the whole song.
    var lineWindow: Int? = nil

    @ObservedObject private var store = LyricCustomizationStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @ScaledMetric(relativeTo: .title2) private var dynamicScale: CGFloat = 1.0

    private static let referenceDate = Date()

    private var cfg: LyricCustomization { style ?? store.value }
    private var renderStyle: LyricRenderStyle { LyricRenderStyle(cfg: cfg, tint: tint) }

    private var previewLines: [LyricLine] {
        if let lines, !lines.isEmpty { return lines }
        return SolarEclipsePreviewLyrics.lines
    }

    private var previewStartMs: Int64 { previewLines.first?.startMs ?? 0 }
    private var previewEndMs: Int64 { previewLines.last?.endMs ?? 10_000 }

    /// Mid-point of the third line — a representative static frame.
    private var staticPositionMs: Int64 {
        let lines = previewLines
        let index = min(2, lines.count - 1)
        let line = lines[max(0, index)]
        return line.startMs + (line.endMs - line.startMs) * 2 / 5
    }

    private func positionMs(at date: Date) -> Int64 {
        if !animated { return staticPositionMs }
        let elapsed = date.timeIntervalSince(Self.referenceDate)
        let span = max(1.0, Double(previewEndMs - previewStartMs) / 1000)
        let offset = elapsed.truncatingRemainder(dividingBy: span)
        return previewStartMs + Int64(offset * 1000)
    }

    private var horizontalAlignment: HorizontalAlignment {
        switch cfg.layout.mode {
        case .centered, .subtitle, .focus, .reading:
            return .center
        default:
            switch cfg.alignment {
            case .leading: return .leading
            case .center: return .center
            case .trailing: return .trailing
            }
        }
    }

    private var frameAlignment: Alignment {
        switch horizontalAlignment {
        case .center: return .center
        case .trailing: return .trailing
        default: return .leading
        }
    }

    private var wordMode: LyricPreviewWordMode {
        guard cfg.sync.wordTiming else { return .line }
        switch cfg.animation.style {
        case .typewriter, .sequentialReveal: return .characters
        case .fade, .blurTransition, .none: return .line
        default: return .karaoke
        }
    }

    private enum LyricPreviewWordMode { case karaoke, characters, line }

    var body: some View {
        Group {
            if animated {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
                    rows(positionMs: positionMs(at: context.date))
                }
            } else {
                rows(positionMs: staticPositionMs)
            }
        }
        .padding(.horizontal, 4)
        .background {
            if cfg.background.kind != .default {
                LyricBackgroundView(config: cfg.background, tint: tint, reduceMotion: reduceMotion)
            }
        }
        .overlay {
            if cfg.effects.scanlines > 0.01 {
                LyricScanlinesOverlay(opacity: cfg.effects.scanlines * 0.22)
            }
        }
        .overlay {
            if cfg.effects.particles > 0.01 {
                LyricParticlesOverlay(density: cfg.effects.particles, tint: tint, reduceMotion: reduceMotion)
            }
        }
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lyrics customization preview")
    }

    private func rows(positionMs: Int64) -> some View {
        let lines = previewLines
        let active = lines.activeIndex(positionMs)

        let enumerated = Array(lines.enumerated())
        let visible: [(offset: Int, element: LyricLine)]
        if let lineWindow, lineWindow > 0, enumerated.count > lineWindow {
            let half = lineWindow / 2
            let lower = max(0, min(active - half, enumerated.count - lineWindow))
            visible = Array(enumerated[lower..<(lower + lineWindow)])
        } else {
            visible = enumerated
        }

        return VStack(alignment: horizontalAlignment, spacing: 20 * cfg.lineSpacing) {
            ForEach(visible, id: \.offset) { index, line in
                previewRow(line: line, index: index, active: active, positionMs: positionMs)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.86),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    @ViewBuilder
    private func previewRow(line: LyricLine, index: Int, active: Int, positionMs: Int64) -> some View {
        let isActive = index == active
        let isPast = index < active
        let distance = abs(index - active)
        let baseSize = pointSize * dynamicScale * cfg.textSize
        let vocal = renderStyle.isVocal(line)
        let rowAlignment: HorizontalAlignment = (cfg.layout.alternateVocalAlignment || cfg.layout.mode == .duet) && vocal
            ? .trailing : horizontalAlignment

        if cfg.vocals.showBackgroundVocals || !vocal {
            VStack(alignment: rowAlignment, spacing: 5) {
                Group {
                    if isActive, wordMode != .line, !vocal, let words = line.words, !words.isEmpty {
                        KaraokeWordsView(
                            words: words,
                            positionMs: positionMs,
                            customization: cfg,
                            tint: tint,
                            reduceMotion: reduceMotion,
                            sungStyle: renderStyle.sungFill,
                            letterReveal: wordMode == .characters
                        )
                        .font(renderStyle.font(size: baseSize, isActive: true, vocal: vocal))
                    } else {
                        let decorated = renderStyle.decorated(line.text)
                        let showWordSync = isActive && wordMode != .line && !vocal
                        let lineReveal: CGFloat = {
                            guard isActive, !showWordSync else { return 1 }
                            return LyricReveal.fraction(
                                style: cfg.animation.style,
                                lineStartMs: line.startMs, lineEndMs: line.endMs, positionMs: positionMs
                            )
                        }()
                        let reveal = max(0, min(1, lineReveal))
                        let font = renderStyle.font(size: baseSize, isActive: isActive, vocal: vocal)
                        let fill = renderStyle.fill(isActive: isActive, isPast: isPast, vocal: vocal)
                        let rtl = KaraokeWordsView.isRightToLeftScript(decorated)
                        Group {
                            if isActive && reveal < 1 && !cfg.animation.style.hidesUnrevealedTail {
                                ZStack(alignment: rtl ? .trailing : .leading) {
                                    Text(decorated).font(font).foregroundStyle(fill)
                                        .opacity(max(0.05, cfg.unsungBrightness))
                                    Text(decorated).font(font).foregroundStyle(fill)
                                        .mask(alignment: rtl ? .trailing : .leading) {
                                            GeometryReader { geo in
                                                Rectangle().frame(width: geo.size.width * reveal)
                                            }
                                        }
                                        .accessibilityHidden(true)
                                }
                            } else {
                                Text(decorated).font(font).foregroundStyle(fill)
                                    .mask(alignment: rtl ? .trailing : .leading) {
                                        GeometryReader { geo in
                                            Rectangle().frame(width: geo.size.width * reveal)
                                        }
                                    }
                            }
                        }
                        .multilineTextAlignment(rowAlignment == .center ? .center : (rowAlignment == .trailing ? .trailing : .leading))
                        .modifier(LyricTextEffects(effects: cfg.effects, colors: cfg.colors, tint: tint, isActive: isActive))
                        .background {
                            if isActive, cfg.effects.highlightCapsule {
                                Capsule()
                                    .fill(LyricColorResolver.fill(cfg.colors.capsule, artwork: tint, fallback: Color.white.opacity(0.16)))
                                    .padding(.horizontal, -12)
                                    .padding(.vertical, -7)
                            }
                        }
                    }
                }
                .tracking(cfg.typography.tracking)
                .lineSpacing(4 * cfg.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: rowAlignment == .center ? .center : (rowAlignment == .trailing ? .trailing : .leading))
            .modifier(KaraokeLineEffects(
                isActive: isActive,
                isPast: isPast,
                distanceFromActive: distance,
                customization: cfg,
                reduceMotion: reduceMotion,
                increasedContrast: accessibilityContrast == .increased,
                isUserScrolling: false,
                tint: tint
            ))
        }
    }
}
