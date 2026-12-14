import OpenTuneCore
import SwiftUI
import UIKit

// MARK: - Lightweight style resolution
//
// Pure helpers shared by the production lyrics pane and every preview —
// one resolution path, so previews always match production.

enum LyricColorResolver {
    static func color(from hex: String, opacity: Double = 1) -> Color {
        guard let rgb = rgbComponents(from: hex) else { return Color.white.opacity(opacity) }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b).opacity(opacity)
    }

    static func rgbComponents(from hex: String) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        if cleaned.count == 3 { cleaned = cleaned.map { "\($0)\($0)" }.joined() }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        return (
            CGFloat((value >> 16) & 0xFF) / 255,
            CGFloat((value >> 8) & 0xFF) / 255,
            CGFloat(value & 0xFF) / 255
        )
    }

    /// Resolves a color spec to a concrete fill. `automatic` yields the
    /// fallback scaled by the spec's own opacity so the control always does
    /// something real (opacity is applied exactly once — here, never in the
    /// dim system).
    static func fill(_ spec: LyricColorSpec, artwork: Color, fallback: some ShapeStyle) -> AnyShapeStyle {
        switch spec.kind {
        case .automatic:
            return AnyShapeStyle(AnyShapeStyle(fallback).opacity(spec.opacity))
        case .solid:
            return AnyShapeStyle(color(from: spec.hex, opacity: spec.opacity))
        case .artwork:
            return AnyShapeStyle(artwork.opacity(spec.opacity))
        case .gradient:
            let angle = Angle(degrees: spec.angle)
            return AnyShapeStyle(LinearGradient(
                colors: [
                    color(from: spec.hex, opacity: spec.opacity),
                    color(from: spec.hex2, opacity: spec.opacity)
                ],
                startPoint: UnitPoint(x: 0.5 - cos(angle.radians) / 2, y: 0.5 - sin(angle.radians) / 2),
                endPoint: UnitPoint(x: 0.5 + cos(angle.radians) / 2, y: 0.5 + sin(angle.radians) / 2)
            ))
        }
    }

    static func baseColor(_ spec: LyricColorSpec, artwork: Color) -> Color {
        switch spec.kind {
        case .artwork: return artwork.opacity(spec.opacity)
        case .automatic, .solid, .gradient: return color(from: spec.hex, opacity: spec.opacity)
        }
    }

    /// Applies the customization model's readability promise to explicit
    /// colors. Automatic and artwork-derived colors already resolve against
    /// the surface fallback; solid and gradient colors are nudged toward the
    /// opposite surface tone only until they reach large-text contrast.
    static func readabilityAdjustedFill(
        _ spec: LyricColorSpec,
        artwork: Color,
        fallback: some ShapeStyle,
        surfaceIsDark: Bool
    ) -> AnyShapeStyle {
        switch spec.kind {
        case .automatic, .artwork:
            return fill(spec, artwork: artwork, fallback: fallback)
        case .solid:
            return AnyShapeStyle(color(
                from: readableHex(spec.hex, opacity: spec.opacity, surfaceIsDark: surfaceIsDark),
                opacity: spec.opacity
            ))
        case .gradient:
            let angle = Angle(degrees: spec.angle)
            return AnyShapeStyle(LinearGradient(
                colors: [
                    color(from: readableHex(spec.hex, opacity: spec.opacity, surfaceIsDark: surfaceIsDark), opacity: spec.opacity),
                    color(from: readableHex(spec.hex2, opacity: spec.opacity, surfaceIsDark: surfaceIsDark), opacity: spec.opacity)
                ],
                startPoint: UnitPoint(x: 0.5 - cos(angle.radians) / 2, y: 0.5 - sin(angle.radians) / 2),
                endPoint: UnitPoint(x: 0.5 + cos(angle.radians) / 2, y: 0.5 + sin(angle.radians) / 2)
            ))
        }
    }

    static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private static func readableHex(_ hex: String, opacity: Double, surfaceIsDark: Bool) -> String {
        guard let components = rgbComponents(from: hex) else { return hex }
        let original = (r: Double(components.r), g: Double(components.g), b: Double(components.b))
        let alpha = min(max(opacity, 0), 1)
        let target: (r: Double, g: Double, b: Double) = surfaceIsDark ? (1, 1, 1) : (0, 0, 0)
        var adjusted = original
        var blend = 0.0
        while blend < 0.9 && !hasLargeTextContrast(adjusted, opacity: alpha, surfaceIsDark: surfaceIsDark) {
            blend += 0.15
            adjusted = (
                original.r + (target.r - original.r) * blend,
                original.g + (target.g - original.g) * blend,
                original.b + (target.b - original.b) * blend
            )
        }
        guard blend > 0 else { return hex }
        return hexString(adjusted)
    }

    private static func hasLargeTextContrast(
        _ rgb: (r: Double, g: Double, b: Double),
        opacity: Double,
        surfaceIsDark: Bool
    ) -> Bool {
        let colorLuminance = relativeLuminance(r: rgb.r, g: rgb.g, b: rgb.b)
        let composited = surfaceIsDark
            ? colorLuminance * opacity
            : colorLuminance * opacity + (1 - opacity)
        let surfaceLuminance = surfaceIsDark ? 0.0 : 1.0
        let lighter = max(composited, surfaceLuminance)
        let darker = min(composited, surfaceLuminance)
        return (lighter + 0.05) / (darker + 0.05) >= 3
    }

    private static func hexString(_ rgb: (r: Double, g: Double, b: Double)) -> String {
        func byte(_ value: Double) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X", byte(rgb.r), byte(rgb.g), byte(rgb.b))
    }
}

/// Chooses player chrome that stays legible over a custom lyrics backdrop.
/// Unknown/image/artwork-derived surfaces conservatively keep the existing
/// light chrome; deterministic solid and gradient backgrounds adapt from
/// their actual configured colors.
enum LyricChromeContrast {
    static func foreground(for config: LyricBackground, opacity: Double = 1) -> Color {
        (prefersDarkForeground(for: config) ? Color.black : Color.white).opacity(opacity)
    }

    static func prefersDarkForeground(for config: LyricBackground) -> Bool {
        guard let luminance = baseLuminance(for: config) else { return false }
        let opacity = min(max(config.opacity, 0), 1)
        // The normal player backdrop is almost always dark. Composite
        // translucent lyric backgrounds over that conservative dark base,
        // then apply the style's own black dim layer.
        let composited = luminance * opacity + 0.08 * (1 - opacity)
        let dimmed = composited * (1 - min(max(config.dim, 0), 1))
        return dimmed > 0.42
    }

    private static func baseLuminance(for config: LyricBackground) -> Double? {
        switch config.kind {
        case .black:
            return 0
        case .solid:
            return luminance(hex: config.hex)
        case .gradient, .mesh, .animatedGradient:
            let parts = [config.hex, config.hex2, config.hex3].compactMap { luminance(hex: $0) }
            guard !parts.isEmpty else { return nil }
            return parts.reduce(0, +) / Double(parts.count)
        case .default, .artworkWash, .customImage:
            return nil
        }
    }

    private static func luminance(hex: String) -> Double? {
        guard let rgb = LyricColorResolver.rgbComponents(from: hex) else { return nil }
        return LyricColorResolver.relativeLuminance(r: Double(rgb.r), g: Double(rgb.g), b: Double(rgb.b))
    }
}

extension LyricFontWeight {
    var swiftUI: Font.Weight {
        switch self {
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        }
    }
}

extension LyricFontDesign {
    var swiftUI: Font.Design {
        switch self {
        case .default: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}

/// The single style-resolution path shared by the production LyricsPane and
/// every preview: fonts, fills, sung sweep, translation style, vocal lines,
/// capitalization. Previews render exactly what production renders.
struct LyricRenderStyle {
    let cfg: LyricCustomization
    let tint: Color
    let surfaceIsDark: Bool

    init(cfg: LyricCustomization, tint: Color, surfaceIsDark: Bool? = nil) {
        self.cfg = cfg
        self.tint = tint
        self.surfaceIsDark = surfaceIsDark ?? !LyricChromeContrast.prefersDarkForeground(for: cfg.background)
    }

    private var surfaceFallback: Color {
        surfaceIsDark ? .white : .black
    }

    private func readableFill(_ spec: LyricColorSpec, fallback: some ShapeStyle) -> AnyShapeStyle {
        guard cfg.colors.readabilitySafeguard else {
            return LyricColorResolver.fill(spec, artwork: tint, fallback: fallback)
        }
        return LyricColorResolver.readabilityAdjustedFill(
            spec,
            artwork: tint,
            fallback: fallback,
            surfaceIsDark: surfaceIsDark
        )
    }

    func font(size: CGFloat, isActive: Bool, vocal: Bool = false) -> Font {
        var font = Font.system(
            size: size * (isActive ? cfg.typography.activeScale : 1) * (vocal ? cfg.vocals.scale : 1),
            weight: (isActive ? cfg.typography.activeWeight : cfg.typography.inactiveWeight).swiftUI,
            design: cfg.typography.design.swiftUI
        )
        if cfg.typography.italic || (vocal && cfg.vocals.italic) { font = font.italic() }
        return font
    }

    func translationFont(size: CGFloat) -> Font {
        var font = Font.system(size: size, weight: cfg.typography.translationWeight.swiftUI, design: cfg.typography.design.swiftUI)
        if cfg.typography.translationItalic { font = font.italic() }
        return font
    }

    func fill(isActive: Bool, isPast: Bool, vocal: Bool = false) -> AnyShapeStyle {
        if vocal, cfg.vocals.showBackgroundVocals {
            return readableFill(cfg.colors.vocal, fallback: surfaceFallback)
        }
        let spec = isActive ? cfg.colors.active : (isPast ? cfg.colors.previous : cfg.colors.upcoming)
        return readableFill(spec, fallback: surfaceFallback)
    }

    var sungFill: AnyShapeStyle {
        readableFill(cfg.colors.sungWord, fallback: surfaceFallback)
    }

    func translationFill(isActive: Bool) -> AnyShapeStyle {
        let spec = cfg.colors.translation
        switch spec.kind {
        case .automatic:
            return AnyShapeStyle(surfaceFallback.opacity(isActive ? 0.8 * spec.opacity : 0.6 * spec.opacity))
        default:
            return readableFill(spec, fallback: surfaceFallback.opacity(0.8))
        }
    }

    func decorated(_ text: String) -> String {
        cfg.typography.capitalization.apply(to: text)
    }

    /// Parenthesised lines are background vocals by lyric convention.
    func isVocal(_ line: LyricLine) -> Bool {
        let trimmed = line.text.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("(") && trimmed.hasSuffix(")") && trimmed.count > 2
    }
}

// MARK: - Native lyric text primitive

/// The one non-word-synced lyric text primitive. Production rows, focus mode
/// and customization previews all use this view so fill progression, text
/// effects, outlines, shadows and the optional active-line capsule cannot
/// drift apart. `reveal` is the sung fraction supplied by the caller; it is
/// presentation-only and never fabricates timing.
struct NativeLyricLineText: View {
    let text: String
    let font: Font
    let fill: AnyShapeStyle
    let reveal: CGFloat
    let unsungBrightness: Double
    let effects: LyricEffects
    let colors: LyricColors
    let tint: Color
    let isActive: Bool
    let alignment: HorizontalAlignment
    let hidesUnrevealedTail: Bool

    private var clampedReveal: CGFloat { max(0, min(1, reveal)) }

    private var textAlignment: TextAlignment {
        switch alignment {
        case .center: return .center
        case .trailing: return .trailing
        default: return .leading
        }
    }

    var body: some View {
        let reveal = clampedReveal
        let sweepActive = isActive && reveal < 1
        let rtl = KaraokeWordsView.isRightToLeftScript(text)
        Group {
            if sweepActive && !hidesUnrevealedTail {
                ZStack(alignment: rtl ? .trailing : .leading) {
                    Text(text)
                        .font(font)
                        .foregroundStyle(fill)
                        .opacity(max(0.05, unsungBrightness))
                    Text(text)
                        .font(font)
                        .foregroundStyle(fill)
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
                    .foregroundStyle(fill)
                    .mask(alignment: rtl ? .trailing : .leading) {
                        GeometryReader { geo in
                            Rectangle()
                                .frame(width: geo.size.width * reveal)
                        }
                    }
            }
        }
        .multilineTextAlignment(textAlignment)
        .contentTransition(.opacity)
        .background {
            if isActive, effects.chromatic > 0.02 {
                ZStack {
                    Text(text)
                        .font(font)
                        .foregroundStyle(Color.red.opacity(0.42 * effects.chromatic))
                        .offset(x: -1.6 * effects.chromatic, y: -0.6 * effects.chromatic)
                    Text(text)
                        .font(font)
                        .foregroundStyle(Color.cyan.opacity(0.42 * effects.chromatic))
                        .offset(x: 1.6 * effects.chromatic, y: 0.6 * effects.chromatic)
                }
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .modifier(LyricTextEffects(effects: effects, colors: colors, tint: tint, isActive: isActive))
        .background {
            if isActive, effects.highlightCapsule {
                Capsule()
                    .fill(LyricColorResolver.fill(
                        colors.capsule,
                        artwork: tint,
                        fallback: Color.white.opacity(0.16)
                    ))
                    .padding(.horizontal, -12)
                    .padding(.vertical, -7)
            }
        }
    }
}

// MARK: - Line reveal + motion

enum LyricReveal {
    /// Fraction of the *line* to reveal for progressive animation styles when
    /// only line-level timing exists. 1 = fully shown, 0 = hidden.
    /// Never fabricates word timing.
    static func fraction(style: LyricAnimationStyle, lineStartMs: Int64, lineEndMs: Int64, positionMs: Int64) -> CGFloat {
        guard positionMs >= lineStartMs else { return 0 }
        guard positionMs < lineEndMs else { return 1 }
        guard style.isProgressive else { return 1 }
        let span = max(1, lineEndMs - lineStartMs)
        return CGFloat(min(1, Double(positionMs - lineStartMs) / Double(span)))
    }
}

struct LyricLineMotion {
    var duration: Double
    var animation: Animation
    var offset: CGFloat
    var blur: CGFloat
    var scale: CGFloat
    /// Continuous floating drift for the active line.
    var drifts: Bool
}

enum LyricMotionResolver {
    static func transition(for config: LyricAnimation, reduceMotion: Bool) -> LyricLineMotion {
        if reduceMotion || config.style == .none {
            return LyricLineMotion(duration: 0.15, animation: .easeOut(duration: 0.15), offset: 0, blur: 0, scale: 1, drifts: false)
        }
        let speed = max(0.25, config.speed)
        let base = (0.32 + config.intensity * 0.4) / speed
        let distance = CGFloat(14 * config.intensity) / CGFloat(speed)
        switch config.style {
        case .none:
            return LyricLineMotion(duration: 0.01, animation: .linear(duration: 0.01), offset: 0, blur: 0, scale: 1, drifts: false)
        case .fade:
            return LyricLineMotion(duration: base, animation: .easeOut(duration: base), offset: 0, blur: 0, scale: 1, drifts: false)
        case .smoothReveal:
            // Modern physical reveal: a short critically-damped settle with
            // enough lateral travel and scale to feel alive without turning
            // the active line into a bouncing banner.
            return LyricLineMotion(
                duration: base,
                animation: .spring(response: base * 1.35, dampingFraction: max(config.damping, 0.88)),
                offset: distance * 1.1,
                blur: 0,
                scale: 0.975,
                drifts: false
            )
        case .scale:
            return LyricLineMotion(duration: base, animation: .spring(response: base * 1.5, dampingFraction: config.damping), offset: 0, blur: 0, scale: 0.9 + 0.06 * (1 - config.intensity), drifts: false)
        case .spring:
            return LyricLineMotion(duration: base, animation: .spring(response: base * 1.45, dampingFraction: max(0.6, config.damping - 0.05)), offset: distance, blur: 0, scale: 0.96, drifts: false)
        case .bounce:
            return LyricLineMotion(duration: base, animation: .spring(response: base * 1.3, dampingFraction: 0.55), offset: distance * 1.3, blur: 0, scale: 0.95, drifts: false)
        case .elastic:
            return LyricLineMotion(duration: base, animation: .spring(response: base * 1.8, dampingFraction: 0.45), offset: distance, blur: 0, scale: 0.92, drifts: false)
        case .slide:
            return LyricLineMotion(duration: base, animation: .easeOut(duration: base), offset: distance * 1.6, blur: 0, scale: 1, drifts: false)
        case .float:
            return LyricLineMotion(duration: base * 1.4, animation: .easeInOut(duration: base * 1.4), offset: distance * 0.6, blur: 0, scale: 1, drifts: true)
        case .typewriter, .sequentialReveal:
            return LyricLineMotion(duration: 0.05, animation: .linear(duration: 0.05), offset: 0, blur: 0, scale: 1, drifts: false)
        case .wave:
            return LyricLineMotion(duration: base, animation: .easeOut(duration: base), offset: distance * 0.5, blur: 0, scale: 1, drifts: true)
        case .glowPulse:
            return LyricLineMotion(duration: base, animation: .easeInOut(duration: base), offset: 0, blur: 0, scale: 1, drifts: true)
        case .blurTransition:
            return LyricLineMotion(duration: base, animation: .easeOut(duration: base), offset: 0, blur: 8 * config.intensity, scale: 1, drifts: false)
        case .spotlight:
            return LyricLineMotion(duration: base, animation: .spring(response: base * 1.5, dampingFraction: config.damping), offset: 0, blur: 0, scale: 1.03, drifts: false)
        case .gradientProgression, .karaoke:
            return LyricLineMotion(duration: base, animation: .easeOut(duration: base), offset: distance * 0.4, blur: 0, scale: 1, drifts: false)
        case .cinematic:
            return LyricLineMotion(duration: base * 1.8, animation: .easeInOut(duration: base * 1.8), offset: distance, blur: 3 * config.intensity, scale: 0.98, drifts: false)
        case .ripple:
            return LyricLineMotion(duration: base * 1.2, animation: .spring(response: base * 1.7, dampingFraction: 0.68), offset: distance * 0.7, blur: 0, scale: 0.98, drifts: true)
        case .flip:
            return LyricLineMotion(duration: base, animation: .spring(response: base * 1.5, dampingFraction: max(0.52, config.damping - 0.1)), offset: distance * 0.3, blur: 0, scale: 0.97, drifts: false)
        case .laserSweep:
            return LyricLineMotion(duration: base * 0.8, animation: .easeOut(duration: base * 0.8), offset: 0, blur: 0, scale: 1, drifts: false)
        case .magnetic:
            return LyricLineMotion(duration: base, animation: .spring(response: base * 1.35, dampingFraction: 0.62), offset: distance * 0.5, blur: 0, scale: 0.99, drifts: false)
        case .prism:
            return LyricLineMotion(duration: base * 1.1, animation: .spring(response: base * 1.6, dampingFraction: config.damping), offset: distance, blur: 2 * config.intensity, scale: 0.98, drifts: false)
        case .orbit:
            return LyricLineMotion(duration: base * 1.35, animation: .spring(response: base * 1.8, dampingFraction: 0.7), offset: distance * 1.1, blur: 0, scale: 0.96, drifts: true)
        case .neonPulse:
            return LyricLineMotion(duration: base * 0.9, animation: .easeInOut(duration: base * 0.9), offset: 0, blur: 0, scale: 1.01, drifts: true)
        case .cascadeWords:
            return LyricLineMotion(duration: base, animation: .spring(response: base * 1.4, dampingFraction: config.damping), offset: distance * 0.8, blur: 0, scale: 1, drifts: false)
        }
    }
}

// MARK: - Layout primitives

struct LyricWordsLayout: Layout {
    var horizontalSpacing: CGFloat
    var lineSpacing: CGFloat
    var rightToLeft: Bool = false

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
        var x = rightToLeft ? bounds.maxX : bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rightToLeft {
                let gap = x < bounds.maxX ? horizontalSpacing : 0
                if x < bounds.maxX, x - gap - size.width < bounds.minX {
                    y += rowHeight + lineSpacing
                    x = bounds.maxX
                    rowHeight = 0
                }
                if x < bounds.maxX { x -= horizontalSpacing }
                x -= size.width
                subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: size.width, height: size.height))
            } else {
                let gap = x > bounds.minX ? horizontalSpacing : 0
                if x > bounds.minX, x + gap + size.width > bounds.maxX {
                    y += rowHeight + lineSpacing
                    x = bounds.minX
                    rowHeight = 0
                }
                if x > bounds.minX { x += horizontalSpacing }
                subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: size.width, height: size.height))
                x += size.width
            }
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct KaraokeFocusState: Equatable {
    let isActive: Bool
    let isPast: Bool
    let distanceBucket: Int
}

// MARK: - Ambient glow
//
// A radial wash behind the active line. The gradient itself fully reaches
// `.clear` before its bounds so no blur/rect edge is ever visible — this
// replaces the old blurred-gradient that produced the rectangular artifact.

struct KaraokeAmbientGlow: View {
    let tint: Color
    let customization: LyricCustomization

    var body: some View {
        let size = max(0.2, customization.backgroundSize)
        let brightness = max(0, min(customization.backgroundBrightness, 1.5))
        RadialGradient(
            colors: [
                tint.opacity(0.30 * brightness),
                tint.opacity(0.12 * brightness),
                .clear
            ],
            center: .leading,
            startRadius: 4,
            endRadius: 190 * size
        )
        .allowsHitTesting(false)
    }
}

// MARK: - Karaoke words

struct KaraokeWordsView: View {
    let words: [LyricWord]
    let positionMs: Int64
    let customization: LyricCustomization
    let tint: Color
    let reduceMotion: Bool
    /// Resolved sung-fill for the sweep (color or gradient).
    var sungStyle: AnyShapeStyle = AnyShapeStyle(Color.white)
    /// When true every word reveals letter-by-letter (typewriter /
    /// sequential styles) instead of the gradient sweep.
    var letterReveal = false

    private var edge: Double {
        0.04 + customization.fillSoftness * 0.26 + customization.smoothness * 0.08
    }

    private var lift: CGFloat {
        customization.wordLift * (0.4 + 0.6 * customization.animation.intensity)
    }

    private var glowAmount: Double {
        max(customization.glow, customization.effects.bloom * 0.7)
    }

    private func fill(for word: LyricWord) -> CGFloat {
        guard positionMs >= word.startMs else { return 0 }
        guard positionMs < word.endMs else { return 1 }
        let span = max(1, word.endMs - word.startMs)
        return CGFloat(min(1, max(0, Double(positionMs - word.startMs) / Double(span))))
    }

    private func wordVerticalOffset(fill: CGFloat, singing: Bool, arc: Double, measured: Bool) -> CGFloat {
        guard singing, !reduceMotion else { return 0 }
        let multiplier: Double = switch customization.animation.style {
        case .magnetic: 1.15
        case .neonPulse: 0.35 + 0.35 * arc
        case .ripple: 0.45
        default: 0.6
        }
        return -lift * multiplier * arc * (measured ? 1 : 0.25)
    }

    private func wordHorizontalOffset(index: Int, fill: CGFloat, singing: Bool, measured: Bool) -> CGFloat {
        guard singing, !reduceMotion, measured else { return 0 }
        switch customization.animation.style {
        case .ripple:
            return CGFloat(sin((Double(index) * 0.85) + Double(fill) * .pi) * 2.8 * customization.animation.intensity)
        case .orbit:
            return CGFloat(cos((Double(index) * 0.55) + Double(fill) * .pi) * 1.6 * customization.animation.intensity)
        case .magnetic:
            return CGFloat((index.isMultiple(of: 2) ? -1 : 1)) * CGFloat(1.2 * customization.animation.intensity) * (1 - fill)
        default:
            return 0
        }
    }

    private func wordRotation(index: Int, fill: CGFloat, singing: Bool, measured: Bool) -> Double {
        guard singing, !reduceMotion, measured else { return 0 }
        switch customization.animation.style {
        case .flip: return (1 - Double(fill)) * 5 * customization.animation.intensity
        case .orbit: return sin((Double(index) * 0.6) + Double(fill) * .pi) * 1.6 * customization.animation.intensity
        case .ripple: return sin(Double(fill) * .pi) * 1.2 * customization.animation.intensity
        default: return 0
        }
    }

    private func wordStyleScale(fill: CGFloat, singing: Bool, measured: Bool) -> CGFloat {
        guard singing, !reduceMotion, measured else { return 1 }
        switch customization.animation.style {
        case .magnetic: return 1 + 0.035 * (1 - fill) * customization.animation.intensity
        case .neonPulse: return 1 + 0.018 * sin(Double(fill) * .pi)
        case .flip: return 1 + 0.025 * (1 - fill)
        default: return 1
        }
    }

    private func wordGlowOpacity(arc: Double, measured: Bool) -> Double {
        let multiplier: Double = switch customization.animation.style {
        case .laserSweep: 1.35
        case .neonPulse: 1.55 + 0.3 * arc
        case .prism: 1.15
        default: 1.0
        }
        return min(1, glowAmount * 0.5 * (0.35 + 0.65 * arc) * multiplier * (measured ? 1 : 0.35))
    }

    /// Playback-synchronized gradient movement. The lyric color palette stays
    /// unchanged; only the gradient vector progresses with the measured sung
    /// fraction of the current word.
    private func dynamicSungStyle(fill: CGFloat) -> AnyShapeStyle {
        let spec = customization.colors.sungWord
        guard spec.kind == .gradient,
              [.gradientProgression, .laserSweep, .neonPulse, .prism].contains(customization.animation.style) else {
            return sungStyle
        }
        let speedMultiplier: Double = customization.animation.style == .gradientProgression ? 1.0 : 0.45
        let angle = Angle(degrees: spec.angle + Double(fill) * 180 * speedMultiplier)
        return AnyShapeStyle(LinearGradient(
            colors: [
                LyricColorResolver.color(from: spec.hex, opacity: spec.opacity),
                LyricColorResolver.color(from: spec.hex2, opacity: spec.opacity)
            ],
            startPoint: UnitPoint(x: 0.5 - cos(angle.radians) / 2, y: 0.5 - sin(angle.radians) / 2),
            endPoint: UnitPoint(x: 0.5 + cos(angle.radians) / 2, y: 0.5 + sin(angle.radians) / 2)
        ))
    }

    private func wordGlowRadiusMultiplier(arc: Double) -> CGFloat {
        switch customization.animation.style {
        case .laserSweep: return CGFloat(0.18 + 0.55 * arc)
        case .neonPulse: return CGFloat(0.45 + 0.85 * arc)
        default: return CGFloat(0.3 + 0.7 * arc)
        }
    }

    static func isRightToLeftScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0590...0x05FF).contains(scalar.value)
                || (0x0600...0x06FF).contains(scalar.value)
                || (0x0750...0x077F).contains(scalar.value)
                || (0x08A0...0x08FF).contains(scalar.value)
                || (0xFB50...0xFDFF).contains(scalar.value)
                || (0xFE70...0xFEFF).contains(scalar.value)
        }
    }

    private var containsRightToLeftScript: Bool {
        words.contains { Self.isRightToLeftScript($0.text) }
    }

    var body: some View {
        LyricWordsLayout(horizontalSpacing: customization.typography.wordSpacing, lineSpacing: 5 * customization.lineSpacing, rightToLeft: containsRightToLeftScript) {
            ForEach(Array(words.enumerated()), id: \.offset) { wordIndex, word in
                let fill = fill(for: word)
                let singing = fill > 0 && fill < 1
                let measured = word.acousticallyMeasured ?? true
                let unsung = max(0.05, min(1, customization.unsungBrightness))
                let arc = sin(.pi * min(1, Double(fill)))
                let wordStates = customization.textStates.words
                let stateScale = fill >= 1 ? wordStates.completedScale : (singing ? wordStates.activeScale : wordStates.upcomingScale)
                let stateOpacity = fill >= 1 ? wordStates.completedOpacity : (singing ? wordStates.activeOpacity : wordStates.upcomingOpacity)
                Group {
                    if letterReveal || (singing && customization.letterWave > 0.05) {
                        KaraokeLetterWaveView(
                            word: word,
                            positionMs: positionMs,
                            customization: customization,
                            reduceMotion: reduceMotion,
                            sungStyle: sungStyle,
                            tint: tint
                        )
                    } else {
                        ZStack(alignment: .leading) {
                            Text(word.text)
                                .foregroundStyle(LyricColorResolver.fill(
                                    customization.colors.active,
                                    artwork: tint,
                                    fallback: Color.white
                                ))
                                .opacity(unsung)
                            Text(word.text)
                                .foregroundStyle(dynamicSungStyle(fill: fill))
                                .mask(alignment: Self.isRightToLeftScript(word.text) ? .trailing : .leading) {
                                    LinearGradient(
                                        stops: [
                                            .init(color: .black, location: 0),
                                            .init(color: .black, location: max(0, min(1, Double(fill) - edge))),
                                            .init(color: .clear, location: min(1, Double(fill)))
                                        ],
                                        startPoint: Self.isRightToLeftScript(word.text) ? .trailing : .leading,
                                        endPoint: Self.isRightToLeftScript(word.text) ? .leading : .trailing
                                    )
                                }
                        }
                    }
                }
                .fixedSize()
                .offset(
                    x: wordHorizontalOffset(index: wordIndex, fill: fill, singing: singing, measured: measured),
                    y: wordVerticalOffset(fill: fill, singing: singing, arc: arc, measured: measured)
                )
                .rotationEffect(.degrees(wordRotation(index: wordIndex, fill: fill, singing: singing, measured: measured)))
                .scaleEffect((singing && !reduceMotion && measured ? 1 + 0.045 * arc : 1) * stateScale * wordStyleScale(fill: fill, singing: singing, measured: measured), anchor: .bottom)
                .opacity(stateOpacity * (measured ? 1 : 0.88))
                .shadow(
                    color: LyricColorResolver.baseColor(customization.colors.sungWord, artwork: tint)
                        .opacity(singing ? wordGlowOpacity(arc: arc, measured: measured) : 0),
                    radius: singing ? customization.glowSpread * wordGlowRadiusMultiplier(arc: arc) : 0
                )
                .shadow(
                    color: customization.animation.style == .prism && singing ? Color.cyan.opacity(0.22 * customization.animation.intensity) : .clear,
                    radius: 0,
                    x: singing && customization.animation.style == .prism ? 1.4 : 0,
                    y: 0
                )
                .shadow(
                    color: customization.animation.style == .prism && singing ? Color.pink.opacity(0.22 * customization.animation.intensity) : .clear,
                    radius: 0,
                    x: singing && customization.animation.style == .prism ? -1.4 : 0,
                    y: 0
                )
                // The clock itself supplies continuous intermediate states. A
                // one-frame transaction smooths rasterization without letting
                // animation duration become an independent timing source.
                .adaptiveAnimation(.linear(duration: 1.0 / 60.0), value: fill, reduceMotion: reduceMotion)
            }
        }
    }
}

struct KaraokeLetterWaveView: View {
    let word: LyricWord
    let positionMs: Int64
    let customization: LyricCustomization
    let reduceMotion: Bool
    var sungStyle: AnyShapeStyle = AnyShapeStyle(Color.white)
    var tint: Color = .white

    private var fill: Double {
        guard positionMs >= word.startMs else { return 0 }
        guard positionMs < word.endMs else { return 1 }
        let span = max(1, word.endMs - word.startMs)
        return min(1, max(0, Double(positionMs - word.startMs) / Double(span)))
    }

    private var requiresJoinedShaping: Bool {
        word.text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF,
                 0xFB50...0xFDFF, 0xFE70...0xFEFF,
                 0x0900...0x097F, 0x0980...0x09FF, 0x0A00...0x0A7F,
                 0x0A80...0x0AFF, 0x0B00...0x0B7F, 0x0B80...0x0BFF,
                 0x0C00...0x0C7F, 0x0C80...0x0CFF, 0x0D00...0x0D7F,
                 0x0E00...0x0E7F, 0x0E80...0x0EFF, 0x1780...0x17FF:
                return true
            default:
                return false
            }
        }
    }

    var body: some View {
        let letters = Array(word.text)
        let count = max(1, letters.count)
        let wave = max(customization.letterWave, customization.animation.style == .typewriter ? 0.25 : customization.animation.style == .sequentialReveal ? 0.4 : customization.letterWave)
        Group {
            if requiresJoinedShaping {
                // Arabic, Indic, Thai and similar scripts shape across character
                // boundaries. Never split them into isolated letters; the whole-word
                // renderer preserves joining, ligatures, marks and text direction.
                ZStack(alignment: .leading) {
                    Text(word.text)
                        .foregroundStyle(LyricColorResolver.fill(
                            customization.colors.active,
                            artwork: tint,
                            fallback: Color.white
                        ))
                        .opacity(max(0.05, min(1, customization.unsungBrightness)))
                    Text(word.text)
                        .foregroundStyle(sungStyle)
                        .mask(alignment: KaraokeWordsView.isRightToLeftScript(word.text) ? .trailing : .leading) {
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0),
                                    .init(color: .black, location: max(0, fill - max(0.05, customization.fillSoftness))),
                                    .init(color: .clear, location: min(1, fill))
                                ],
                                startPoint: KaraokeWordsView.isRightToLeftScript(word.text) ? .trailing : .leading,
                                endPoint: KaraokeWordsView.isRightToLeftScript(word.text) ? .leading : .trailing
                            )
                        }
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(letters.enumerated()), id: \.offset) { index, letter in
                        let phase = (fill * Double(count) - Double(index))
                        let ramp = min(max(phase, 0), 1)
                        let hop = sin(ramp * .pi)
                        let measurementScale = (word.acousticallyMeasured ?? true) ? 1.0 : 0.35
                        let lift = wave * 4 * hop * customization.animation.intensity * measurementScale
                        let reveal = revealAmount(phase: phase)
                        let unsung = max(0.05, min(1, customization.unsungBrightness))
                        Text(String(letter))
                            .foregroundStyle(LyricColorResolver.fill(
                                customization.colors.active,
                                artwork: tint,
                                fallback: Color.white
                            ))
                            .opacity(unsung * (1 - reveal))
                            .overlay {
                                Text(String(letter))
                                    .foregroundStyle(sungStyle)
                                    .opacity(reveal)
                                    .accessibilityHidden(true)
                            }
                            .offset(y: reduceMotion ? 0 : -lift)
                            .scaleEffect(reduceMotion ? 1 : 1 + 0.08 * wave * hop, anchor: .bottom)
                    }
                }
            }
        }
        .fixedSize()
    }

    private func revealAmount(phase: Double) -> Double {
        let edge = max(0.05, customization.fillSoftness)
        if phase <= 0 { return 0 }
        if phase >= 1 { return 1 }
        let t = min(1, phase / max(edge * 3, 0.15))
        return t * t * (3 - 2 * t)
    }
}

// MARK: - Line effects

struct KaraokeLineEffects: ViewModifier {
    let isActive: Bool
    let isPast: Bool
    let distanceFromActive: Int
    var activationProgress: CGFloat = 1
    let customization: LyricCustomization
    let reduceMotion: Bool
    let increasedContrast: Bool
    let isUserScrolling: Bool
    let tint: Color

    private var motion: LyricLineMotion {
        LyricMotionResolver.transition(for: customization.animation, reduceMotion: reduceMotion)
    }

    private var stateVisual: LyricLineStateVisual {
        customization.textStates.lineVisual(
            isActive: isActive,
            isPast: isPast,
            distanceFromActive: distanceFromActive
        )
    }

    private var dimmed: Double {
        let stateOpacity: Double = isPast
            ? customization.layout.previousVisibility
            : (isActive ? 1 : customization.layout.upcomingVisibility)
        let base: Double
        if isActive { base = 1 }
        else if increasedContrast { base = isPast ? 0.6 : 0.78 }
        else if isUserScrolling { base = isPast ? 0.5 : 0.72 }
        else {
            let fade = max(0, min(1.5, customization.fadeWithDistance))
            let step = Double(min(distanceFromActive - 1, 4))
            let pastFloor = max(0.05, 0.24 - fade * 0.08)
            let nextFloor = max(0.1, 0.38 - fade * 0.16)
            base = isPast
                ? max(pastFloor, (0.3 + 0.16 * (1 - fade)) - step * 0.03 * (0.6 + fade))
                : max(nextFloor, (0.4 + 0.16 * (1 - fade)) - step * 0.05 * (0.6 + fade))
        }
        return base * stateOpacity * stateVisual.opacity
    }

    private var lineScale: CGFloat {
        let automaticScale: CGFloat = (!reduceMotion && !isUserScrolling && !isActive)
            ? max(0.8, min(1.15, customization.otherLineSizes))
            : 1
        return automaticScale * stateVisual.scale * (isActive ? 1 : motion.scale)
    }

    private var lineOffsetY: CGFloat {
        let automaticOffset: CGFloat = (!reduceMotion && !isUserScrolling && !isActive && lineScale < 1) ? 8 : 0
        return automaticOffset + stateVisual.offsetY + (isActive ? 0 : motion.offset)
    }

    private var blurRadius: CGFloat {
        let automaticBlur: CGFloat
        if reduceMotion || isUserScrolling || isActive {
            automaticBlur = 0
        } else {
            let base = min(9, customization.blur * 1.8 * Double(distanceFromActive))
            automaticBlur = base + customization.effects.softFocus * 6 * CGFloat(min(distanceFromActive, 3))
        }
        return automaticBlur + stateVisual.blur + (isActive ? 0 : motion.blur * 0.35)
    }

    private var lineStyleOffsetX: CGFloat {
        guard !reduceMotion, !isUserScrolling else { return 0 }
        switch customization.animation.style {
        case .orbit: return isActive ? 0 : CGFloat(5 + distanceFromActive * 2) * customization.animation.intensity
        case .ripple: return isActive ? 0 : CGFloat(sin(Double(distanceFromActive) * 0.9) * 3) * customization.animation.intensity
        case .magnetic: return isPast ? -3 * customization.animation.intensity : 0
        default: return 0
        }
    }

    private var lineStyleTiltDegrees: Double {
        guard !reduceMotion, !isUserScrolling else { return 0 }
        switch customization.animation.style {
        case .flip: return isActive ? 0 : min(24, 10 + Double(distanceFromActive) * 4) * customization.animation.intensity
        case .orbit: return isActive ? 0 : 7 * customization.animation.intensity
        case .prism: return isActive ? 0 : 4 * customization.animation.intensity
        default: return 0
        }
    }

    private var lineStyleZRotation: Double {
        guard !reduceMotion, !isUserScrolling else { return 0 }
        switch customization.animation.style {
        case .orbit: return isActive ? 0 : (isPast ? -1.8 : 1.8) * customization.animation.intensity
        case .ripple: return isActive ? 0 : sin(Double(distanceFromActive) * 0.7) * 0.8 * customization.animation.intensity
        default: return 0
        }
    }

    private var lineStyleExtraBlur: CGFloat {
        guard !reduceMotion, !isUserScrolling, !isActive else { return 0 }
        switch customization.animation.style {
        case .prism: return CGFloat(0.7 * customization.animation.intensity)
        default: return 0
        }
    }

    private var cascadeDelay: Double {
        guard !reduceMotion, !isActive, !isPast else { return 0 }
        return customization.cascade * 0.09 * Double(min(distanceFromActive, 6))
            + customization.animation.delay
    }

    private var focusState: KaraokeFocusState {
        KaraokeFocusState(isActive: isActive, isPast: isPast, distanceBucket: min(distanceFromActive, 3))
    }

    private var glowColor: Color {
        LyricColorResolver.baseColor(customization.colors.sungWord, artwork: tint)
    }

    func body(content: Content) -> some View {
        content
            // Large whole-row shadow radii merge multiline glyphs into a
            // rectangular slab. Keep row-level glow tight; genuine word-synced
            // rendering gets its larger, glyph-following glow per word below.
            .opacity(dimmed * (isActive ? 0.62 + 0.38 * activationProgress : 1))
            .shadow(
                color: glowColor.opacity(isActive && !isUserScrolling ? customization.glow * 0.42 : 0),
                radius: isActive ? min(customization.glowSpread, 8) : 0
            )
            .shadow(
                color: glowColor.opacity(isActive && !isUserScrolling ? customization.effects.bloom * 0.22 : 0),
                radius: isActive ? min(customization.glowSpread * 0.6, 12) : 0
            )
            .scaleEffect(lineScale * (isActive ? 0.982 + 0.018 * activationProgress : 1), anchor: .leading)
            .offset(
                x: lineStyleOffsetX + (isActive && !reduceMotion ? (1 - activationProgress) * -9 : 0),
                y: lineOffsetY + (isActive ? (1 - activationProgress) * 7 : 0)
            )
            .rotation3DEffect(
                .degrees(lineStyleTiltDegrees),
                axis: (x: 1, y: customization.animation.style == .orbit ? 0.35 : 0, z: 0),
                anchor: .leading,
                perspective: 0.75
            )
            .rotationEffect(.degrees(lineStyleZRotation), anchor: .leading)
            .blur(radius: blurRadius + lineStyleExtraBlur + (isActive && !reduceMotion ? (1 - activationProgress) * 2.2 : 0))
            .adaptiveAnimation(
                motion.animation.delay(cascadeDelay),
                value: focusState,
                reduceMotion: reduceMotion
            )
            .adaptiveAnimation(.easeOut(duration: max(0.1, motion.duration) * 0.7), value: dimmed, reduceMotion: reduceMotion)
    }
}

/// Text-level effects for a lyric line: configured shadow plus a stroked
/// outline built from four directional zero-radius shadows (SwiftUI has no
/// text stroke; this approximates it without doubling draw cost).
struct LyricTextEffects: ViewModifier {
    let effects: LyricEffects
    let colors: LyricColors
    let tint: Color
    let isActive: Bool

    private var outlineColor: Color {
        LyricColorResolver.baseColor(colors.outline, artwork: tint)
    }

    func body(content: Content) -> some View {
        let width = isActive ? CGFloat(effects.outlineWidth) : 0
        content
            .shadow(
                color: LyricColorResolver.color(from: effects.shadow.hex, opacity: effects.shadow.opacity),
                radius: effects.shadow.enabled ? CGFloat(effects.shadow.radius) : 0,
                x: CGFloat(effects.shadow.x), y: CGFloat(effects.shadow.y)
            )
            .shadow(color: width > 0 ? outlineColor : .clear, radius: 0, x: width, y: 0)
            .shadow(color: width > 0 ? outlineColor : .clear, radius: 0, x: -width, y: 0)
            .shadow(color: width > 0 ? outlineColor : .clear, radius: 0, x: 0, y: width)
            .shadow(color: width > 0 ? outlineColor : .clear, radius: 0, x: 0, y: -width)
    }
}

// MARK: - Effect overlays
//
// Lightweight, view-level effects — every one is driven by the same
// customization and has a safe no-op when its parameter is ~0.

struct LyricScanlinesOverlay: View {
    let opacity: Double
    var body: some View {
        Canvas { context, size in
            var y: CGFloat = 0
            while y < size.height {
                let rect = CGRect(x: 0, y: y, width: size.width, height: 1)
                context.fill(Path(rect), with: .color(.black))
                y += 4
            }
        }
        .opacity(opacity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LyricParticlesOverlay: View {
    let density: Double
    let tint: Color
    let reduceMotion: Bool

    var body: some View {
        if reduceMotion {
            Canvas { context, size in
                draw(context: context, size: size, t: 0)
            }
            .opacity(density * 0.5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
                Canvas { ctx, size in
                    draw(context: ctx, size: size, t: context.date.timeIntervalSinceReferenceDate)
                }
            }
            .opacity(density * 0.6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func draw(context: GraphicsContext, size: CGSize, t: Double) {
        let count = Int(14 * max(0.1, density))
        for index in 0..<count {
            let seed = Double(index + 1)
            let x = (sin(seed * 12.9898) * 0.5 + 0.5) * size.width
            let drift = sin(t * (0.4 + seed * 0.13) + seed * 6.28)
            let base = (sin(seed * 78.233) * 0.5 + 0.5) * size.height
            let y = (base + drift * 22 + size.height).truncatingRemainder(dividingBy: size.height)
            let r = 1.2 + (sin(seed * 3.7) * 0.5 + 0.5) * 2.2
            let rect = CGRect(x: x, y: y, width: r, height: r)
            context.fill(Path(ellipseIn: rect), with: .color(tint.opacity(0.5)))
        }
    }
}

struct LyricVignetteOverlay: View {
    let intensity: Double
    var body: some View {
        RadialGradient(
            colors: [.clear, .black.opacity(0.55 * intensity)],
            center: .center,
            startRadius: 40,
            endRadius: 420
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LyricGrainOverlay: View {
    let intensity: Double
    var body: some View {
        Canvas { context, size in
            var rng = SeededGenerator(seed: 40_166)
            let dots = Int(600 * intensity)
            for _ in 0..<dots {
                let x = CGFloat(rng.nextDouble()) * size.width
                let y = CGFloat(rng.nextDouble()) * size.height
                context.fill(
                    Path(CGRect(x: x, y: y, width: 1, height: 1)),
                    with: .color(.white.opacity(0.5))
                )
            }
        }
        .opacity(0.18 * intensity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
    mutating func nextDouble() -> Double {
        Double(next() % 10_000) / 10_000
    }
}

// MARK: - Lyrics background

struct LyricBackgroundView: View {
    let config: LyricBackground
    let tint: Color
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            base
            if config.dim > 0.01 {
                Color.black.opacity(config.dim)
                    .allowsHitTesting(false)
            }
            if config.vignette > 0.01 {
                LyricVignetteOverlay(intensity: config.vignette)
            }
            if config.grain > 0.01 {
                LyricGrainOverlay(intensity: config.grain)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var base: some View {
        switch config.kind {
        case .default:
            EmptyView()
        case .black:
            Color.black.opacity(config.opacity)
        case .solid:
            LyricColorResolver.color(from: config.hex, opacity: config.opacity)
        case .gradient:
            LinearGradient(
                colors: [
                    LyricColorResolver.color(from: config.hex),
                    LyricColorResolver.color(from: config.hex2),
                    LyricColorResolver.color(from: config.hex3)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .opacity(config.opacity)
        case .mesh:
            meshFallback
        case .animatedGradient:
            animatedGradient
        case .artworkWash:
            RadialGradient(
                colors: [tint.opacity(0.5), tint.opacity(0.18), .black],
                center: .top,
                startRadius: 40,
                endRadius: 640
            )
            .opacity(config.opacity)
        case .customImage:
            if let file = config.customImageFile,
               let image = LyricBackgroundStore.shared.image(named: file) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .opacity(config.opacity)
            } else {
                Color.black.opacity(config.opacity)
            }
        }
    }

    @ViewBuilder
    private var meshFallback: some View {
        if #available(iOS 18.0, *) {
            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.5, 0.5], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1]
                ],
                colors: [
                    LyricColorResolver.color(from: config.hex),
                    LyricColorResolver.color(from: config.hex2),
                    LyricColorResolver.color(from: config.hex3),
                    LyricColorResolver.color(from: config.hex3),
                    LyricColorResolver.color(from: config.hex),
                    LyricColorResolver.color(from: config.hex2),
                    LyricColorResolver.color(from: config.hex2),
                    LyricColorResolver.color(from: config.hex3),
                    LyricColorResolver.color(from: config.hex)
                ]
            )
            .opacity(config.opacity)
        } else {
            LinearGradient(
                colors: [
                    LyricColorResolver.color(from: config.hex),
                    LyricColorResolver.color(from: config.hex2),
                    LyricColorResolver.color(from: config.hex3)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .opacity(config.opacity)
        }
    }

    private var animatedGradient: some View {
        if reduceMotion {
            return AnyView(
                LinearGradient(
                    colors: [
                        LyricColorResolver.color(from: config.hex),
                        LyricColorResolver.color(from: config.hex2),
                        LyricColorResolver.color(from: config.hex3)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .opacity(config.opacity)
            )
        }
        return AnyView(
            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate * config.animationSpeed
                let phase = (sin(t * 0.3) + 1) / 2
                LinearGradient(
                    colors: [
                        LyricColorResolver.color(from: config.hex).opacity(0.6 + 0.4 * phase),
                        LyricColorResolver.color(from: config.hex2).opacity(0.6 + 0.4 * (1 - phase)),
                        LyricColorResolver.color(from: config.hex3)
                    ],
                    startPoint: UnitPoint(x: 0.5 + 0.3 * sin(t * 0.22), y: 0),
                    endPoint: UnitPoint(x: 0.5 - 0.3 * sin(t * 0.22), y: 1)
                )
                .opacity(config.opacity)
            }
        )
    }
}

/// Stores user-imported lyric background images under Application Support —
/// same root the app uses everywhere else.
@MainActor
final class LyricBackgroundStore {
    static let shared = LyricBackgroundStore()

    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("OpenTune/LyricBackgrounds", isDirectory: true)
    }()

    private var cache: [String: UIImage] = [:]

    private init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func image(named file: String) -> UIImage? {
        if let hit = cache[file] { return hit }
        let url = folder.appendingPathComponent(file)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        if cache.count > 4 { cache.removeAll() }
        cache[file] = image
        return image
    }

    @discardableResult
    func importImage(from url: URL) -> String? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else { return nil }
        let name = "bg-\(UUID().uuidString.prefix(8)).jpg"
        let target = folder.appendingPathComponent(name)
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
        try? jpeg.write(to: target, options: .atomic)
        return name
    }
}
