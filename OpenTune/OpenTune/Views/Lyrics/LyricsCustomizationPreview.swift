import OpenTuneCore
import SwiftUI

enum SolarEclipsePreviewLyrics {
    static let startMs: Int64 = 42_000
    static let endMs: Int64 = 50_400

    static let lines: [LyricLine] = [
        line(36_000, 40_600, "She's from Texas, I can tell, baby"),
        line(42_000, 44_350, "Big wooden wheel, where should I go?"),
        line(44_600, 46_900, "Johnny Manziel with hits that I throw"),
        line(47_100, 49_400, "College Station nights you used to know"),
        line(49_800, 52_400, "Now you're getting fried down in River Oaks, I already know"),
        line(54_500, 57_500, "Sugar Land, Pearland, Woodlands, you just need a good man, oh, yeah"),
    ]

    private static func line(_ start: Int64, _ end: Int64, _ text: String) -> LyricLine {
        let parts = text.split(separator: " ").map(String.init)
        guard !parts.isEmpty else {
            return LyricLine(startMs: start, endMs: end, text: text)
        }
        let span = max(1, end - start)
        let perWord = max(120, span / Int64(parts.count))
        var words: [LyricWord] = []
        words.reserveCapacity(parts.count)
        for (index, part) in parts.enumerated() {
            let wStart = min(end, start + Int64(index) * perWord)
            let wEnd = index + 1 < parts.count ? min(end, wStart + perWord) : end
            words.append(LyricWord(startMs: wStart, endMs: max(wEnd, wStart), text: part))
        }
        return LyricLine(startMs: start, endMs: end, text: text, words: words)
    }
}

struct LyricsCustomizationPreview: View {
    var tint: Color = Color(red: 1.0, green: 0.62, blue: 0.24)

    @ObservedObject private var store = LyricCustomizationStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @ScaledMetric(relativeTo: .title2) private var dynamicScale: CGFloat = 1.0

    private static let referenceDate = Date()

    private func positionMs(at date: Date) -> Int64 {
        let elapsed = date.timeIntervalSince(Self.referenceDate)
        let span = Double(SolarEclipsePreviewLyrics.endMs - SolarEclipsePreviewLyrics.startMs)
        let offset = elapsed.truncatingRemainder(dividingBy: span / 1000)
        return SolarEclipsePreviewLyrics.startMs + Int64(offset * 1000)
    }

    private var horizontalAlignment: HorizontalAlignment {
        switch store.value.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private var frameAlignment: Alignment {
        switch store.value.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private var textAlignment: TextAlignment {
        switch store.value.alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let positionMs = positionMs(at: context.date)
            let lines = SolarEclipsePreviewLyrics.lines
            let active = lines.activeIndex(positionMs)

            VStack(alignment: horizontalAlignment, spacing: 20 * store.value.lineSpacing) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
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
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lyrics customization preview")
    }

    @ViewBuilder
    private func previewRow(line: LyricLine, index: Int, active: Int, positionMs: Int64) -> some View {
        let isActive = index == active
        let isPast = index < active
        let distance = abs(index - active)
        let baseSize = 24 * dynamicScale * store.value.textSize

        VStack(alignment: horizontalAlignment, spacing: 5) {
            Group {
                if isActive, let words = line.words, !words.isEmpty {
                    KaraokeWordsView(
                        words: words,
                        positionMs: positionMs,
                        customization: store.value,
                        tint: tint,
                        reduceMotion: reduceMotion
                    )
                    .font(.system(size: baseSize, weight: .bold))
                } else {
                    Text(line.text)
                        .font(.system(size: baseSize, weight: isActive ? .bold : .semibold))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(textAlignment)
                }
            }
            .tracking(-0.3)
            .lineSpacing(4 * store.value.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .modifier(KaraokeLineEffects(
            isActive: isActive,
            isPast: isPast,
            distanceFromActive: distance,
            customization: store.value,
            reduceMotion: reduceMotion,
            increasedContrast: accessibilityContrast == .increased,
            isUserScrolling: false,
            tint: tint
        ))
    }
}
