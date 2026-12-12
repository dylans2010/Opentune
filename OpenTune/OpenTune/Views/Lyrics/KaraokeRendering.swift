import OpenTuneCore
import SwiftUI

@MainActor
final class LyricCustomizationStore: ObservableObject {
    static let shared = LyricCustomizationStore()
    static let storageKey = "lyrics.customization.v1"

    @Published private(set) var value: LyricCustomization

    private init() {
        value = Self.load()
    }

    static func load() -> LyricCustomization {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let customization = try? JSONDecoder().decode(LyricCustomization.self, from: data) else {
            return .standard
        }
        return customization
    }

    func update(_ mutate: (inout LyricCustomization) -> Void) {
        var next = value
        mutate(&next)
        value = next
        persist()
    }

    func apply(_ preset: LyricStylePreset) {
        update { $0.apply(preset) }
    }

    func reset() {
        update { $0.reset() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct LyricWordsLayout: Layout {
    var horizontalSpacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let gap = x > 0 ? horizontalSpacing : 0
            if x > 0, x + gap + size.width > maxWidth {
                y += rowHeight + lineSpacing
                x = 0
                rowHeight = 0
            }
            if x > 0 { x += horizontalSpacing }
            x += size.width
            usedWidth = max(usedWidth, x)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let gap = x > bounds.minX ? horizontalSpacing : 0
            if x > bounds.minX, x + gap + size.width > bounds.maxX {
                y += rowHeight + lineSpacing
                x = bounds.minX
                rowHeight = 0
            }
            if x > bounds.minX { x += horizontalSpacing }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: size.width, height: size.height))
            x += size.width
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct KaraokeFocusState: Equatable {
    let isActive: Bool
    let isPast: Bool
    let distanceBucket: Int
}

struct KaraokeAmbientGlow: View {
    let tint: Color
    let customization: LyricCustomization

    var body: some View {
        let size = max(0.2, customization.backgroundSize)
        let brightness = max(0, min(customization.backgroundBrightness, 1.5))
        RadialGradient(
            colors: [
                tint.opacity(0.32 * brightness),
                tint.opacity(0.14 * brightness),
                .clear
            ],
            center: .leading,
            startRadius: 8,
            endRadius: 220 * size
        )
        .blur(radius: 14)
        .allowsHitTesting(false)
    }
}

struct KaraokeWordsView: View {
    let words: [LyricWord]
    let positionMs: Int64
    let customization: LyricCustomization
    let tint: Color
    let reduceMotion: Bool
    /// Colour the sung portion fills with — StyleKit's word-highlight colour.
    var sungColor: Color = .white
    /// When true every word reveals letter-by-letter (character-reveal
    /// styles) instead of using the gradient sweep on the whole word.
    var letterReveal = false

    private var fillDuration: Double {
        0.2 + customization.smoothness * 0.55
    }

    /// Width of the soft leading edge of the sung sweep, as a fraction of
    /// the word — the modern "bloom" head instead of a hard clip.
    private var edge: Double {
        0.06 + customization.fillSoftness * 0.3
    }

    private func fill(for word: LyricWord) -> CGFloat {
        guard positionMs >= word.startMs else { return 0 }
        guard positionMs < word.endMs else { return 1 }
        let span = max(1, word.endMs - word.startMs)
        return CGFloat(min(1, max(0, Double(positionMs - word.startMs) / Double(span))))
    }

    var body: some View {
        LyricWordsLayout(horizontalSpacing: 5, lineSpacing: 5 * customization.lineSpacing) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                let fill = fill(for: word)
                let singing = fill > 0 && fill < 1
                let unsung = max(0.05, min(1, customization.unsungBrightness))
                // Peaks mid-word, eases to 0 at both ends — drives the lift,
                // the scale pop and the bloom so a word rises with the
                // singer and settles as it finishes.
                let arc = sin(.pi * min(1, Double(fill)))
                Group {
                    if letterReveal || (singing && customization.letterWave > 0.05) {
                        KaraokeLetterWaveView(
                            word: word,
                            positionMs: positionMs,
                            customization: customization,
                            reduceMotion: reduceMotion,
                            sungColor: sungColor
                        )
                    } else {
                        ZStack(alignment: .leading) {
                            Text(word.text)
                                .foregroundStyle(Color.white.opacity(unsung))
                            Text(word.text)
                                .foregroundStyle(sungColor)
                                .mask(alignment: .leading) {
                                    LinearGradient(
                                        stops: [
                                            .init(color: .black, location: 0),
                                            .init(color: .black, location: max(0, min(1, Double(fill) - edge))),
                                            .init(color: .clear, location: min(1, Double(fill)))
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                }
                        }
                    }
                }
                .fixedSize()
                .offset(y: singing && !reduceMotion ? -customization.wordLift * 0.6 * arc : 0)
                .scaleEffect(singing && !reduceMotion ? 1 + 0.045 * arc : 1, anchor: .bottom)
                .shadow(
                    color: sungColor.opacity(singing ? customization.glow * 0.5 * (0.35 + 0.65 * arc) : 0),
                    radius: singing ? customization.glowSpread * (0.3 + 0.7 * arc) : 0
                )
                .adaptiveAnimation(.linear(duration: fillDuration), value: fill, reduceMotion: reduceMotion)
            }
        }
    }
}

struct KaraokeLetterWaveView: View {
    let word: LyricWord
    let positionMs: Int64
    let customization: LyricCustomization
    let reduceMotion: Bool
    var sungColor: Color = .white

    private var fill: Double {
        guard positionMs >= word.startMs else { return 0 }
        guard positionMs < word.endMs else { return 1 }
        let span = max(1, word.endMs - word.startMs)
        return min(1, max(0, Double(positionMs - word.startMs) / Double(span)))
    }

    var body: some View {
        let letters = Array(word.text)
        let count = max(1, letters.count)
        let wave = customization.letterWave
        HStack(spacing: 0) {
            ForEach(Array(letters.enumerated()), id: \.offset) { index, letter in
                let phase = (fill * Double(count) - Double(index))
                // Eased 0→1 ramp per letter; the sin arc gives a soft
                // overshoot-free hop and the scale pop sells the reveal.
                let ramp = min(max(phase, 0), 1)
                let hop = sin(ramp * .pi)
                let lift = wave * 4 * hop
                Text(String(letter))
                    .foregroundStyle(sungColor)
                    .offset(y: reduceMotion ? 0 : -lift)
                    .scaleEffect(reduceMotion ? 1 : 1 + 0.08 * wave * hop, anchor: .bottom)
                    .opacity(letterOpacity(phase: phase))
            }
        }
        .fixedSize()
    }

    private func letterOpacity(phase: Double) -> Double {
        let unsung = max(0.05, min(1, customization.unsungBrightness))
        let edge = max(0.05, customization.fillSoftness)
        if phase <= 0 { return unsung }
        if phase >= 1 { return 1 }
        let t = min(1, phase / max(edge * 3, 0.15))
        return unsung + (1 - unsung) * t * t * (3 - 2 * t)
    }
}

struct KaraokeLineEffects: ViewModifier {
    let isActive: Bool
    let isPast: Bool
    let distanceFromActive: Int
    let customization: LyricCustomization
    let reduceMotion: Bool
    let increasedContrast: Bool
    let isUserScrolling: Bool
    let tint: Color

    private var dimmed: Double {
        if isActive { return 1 }
        if increasedContrast { return isPast ? 0.6 : 0.78 }
        if isUserScrolling { return isPast ? 0.5 : 0.72 }
        let fade = max(0, min(1.5, customization.fadeWithDistance))
        let step = Double(min(distanceFromActive - 1, 4))
        let pastFloor = max(0.05, 0.2 - fade * 0.1)
        let nextFloor = max(0.1, 0.34 - fade * 0.2)
        return isPast
            ? max(pastFloor, (0.2 + 0.14 * (1 - fade)) - step * 0.025 * (0.6 + fade))
            : max(nextFloor, (0.34 + 0.18 * (1 - fade)) - step * 0.045 * (0.6 + fade))
    }

    private var lineScale: CGFloat {
        guard !reduceMotion, !isUserScrolling, !isActive else { return 1 }
        return max(0.8, min(1.05, customization.otherLineSizes))
    }

    private var lineOffsetY: CGFloat {
        guard !reduceMotion, !isUserScrolling, !isActive, lineScale < 1 else { return 0 }
        return 8
    }

    private var blurRadius: CGFloat {
        guard !reduceMotion, !isUserScrolling, !isActive else { return 0 }
        return min(9, customization.blur * 1.8 * Double(distanceFromActive))
    }

    private var cascadeDelay: Double {
        guard !reduceMotion, !isActive, !isPast else { return 0 }
        return customization.cascade * 0.09 * Double(min(distanceFromActive, 6))
    }

    private var springResponse: Double {
        0.34 + customization.smoothness * 0.5
    }

    private var focusState: KaraokeFocusState {
        KaraokeFocusState(isActive: isActive, isPast: isPast, distanceBucket: min(distanceFromActive, 3))
    }

    func body(content: Content) -> some View {
        content
            .background(alignment: .leading) {
                if isActive {
                    KaraokeAmbientGlow(tint: tint, customization: customization)
                        .padding(-30)
                }
            }
            .opacity(dimmed)
            .shadow(
                color: .white.opacity(isActive && !isUserScrolling ? customization.glow * 0.5 : 0),
                radius: isActive ? customization.glowSpread : 0
            )
            .scaleEffect(lineScale, anchor: .leading)
            .offset(y: lineOffsetY)
            .blur(radius: blurRadius)
            .adaptiveAnimation(
                .spring(response: springResponse, dampingFraction: 0.82).delay(cascadeDelay),
                value: focusState,
                reduceMotion: reduceMotion
            )
            .adaptiveAnimation(.easeOut(duration: 0.22 + customization.smoothness * 0.2), value: dimmed, reduceMotion: reduceMotion)
    }
}
