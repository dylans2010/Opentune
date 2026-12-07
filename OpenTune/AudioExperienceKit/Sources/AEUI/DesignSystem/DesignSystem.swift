#if canImport(SwiftUI)
import SwiftUI
import Foundation
import AEFoundation

// MARK: - Colour math

/// An sRGB colour with the components needed for WCAG contrast work.
public struct AEColorComponents: Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    public static let black = AEColorComponents(red: 0, green: 0, blue: 0)
    public static let white = AEColorComponents(red: 1, green: 1, blue: 1)

    /// WCAG 2.x relative luminance (linearised sRGB).
    public var relativeLuminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public init(color: Color) {
        #if canImport(AppKit)
        let resolved = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(
            red: Double(resolved.redComponent),
            green: Double(resolved.greenComponent),
            blue: Double(resolved.blueComponent),
            alpha: Double(resolved.alphaComponent)
        )
        #elseif canImport(UIKit)
        let resolved = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
        #else
        self.init(red: 0, green: 0, blue: 0)
        #endif
    }

    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// Picks a readable foreground for text drawn over artwork.
public enum ArtworkContrastResolver {
    public static func contrastRatio(_ first: AEColorComponents, _ second: AEColorComponents) -> Double {
        let a = first.relativeLuminance
        let b = second.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public static func foreground(for background: AEColorComponents) -> AEColorComponents {
        contrastRatio(.black, background) >= contrastRatio(.white, background) ? .black : .white
    }

    public static func foreground(for luminance: Double) -> AEColorComponents {
        let background = AEColorComponents(red: luminance, green: luminance, blue: luminance)
        return foreground(for: background)
    }

    public static func meetsWCAG(
        foreground: AEColorComponents,
        background: AEColorComponents,
        level: Double = 4.5
    ) -> Bool {
        contrastRatio(foreground, background) >= level
    }
}

// MARK: - Verified badge gate

/// The single source of truth for whether the verified badge may appear.
public enum AESupportedLabelGate {
    public static let text = "OpenTunes Optimized"

    /// `.partiallySupported` is included only because the verification policy can disclose a
    /// verified subset; every unverified state is excluded.
    public static func isVisible(_ state: AEOptimizationState, policyAllowsPartial: Bool = true) -> Bool {
        if case .optimized = state { return true }
        if case .partiallySupported = state { return policyAllowsPartial }
        return false
    }

    public static func accessibilityDescription(_ state: AEOptimizationState) -> String {
        isVisible(state)
            ? "\(text). Tap to inspect the verified audio signal path."
            : "This track has not passed Audio Experience verification."
    }
}

// MARK: - Feature copy

/// Honest feature copy shared by the marketing surface and its tests.
public struct AudioExperienceFeature: Identifiable, Sendable, Hashable {
    public var id: String { title }
    public var title: String
    public var symbol: String
    public var detail: String

    public init(title: String, symbol: String, detail: String) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
    }

    public static let all: [AudioExperienceFeature] = [
        .init(
            title: "Immersive Listening",
            symbol: "person.wave.2",
            detail: "Higher-order ambisonics with a binaural headphone decoder. Stereo up-mixes are labelled as derived from stereo."
        ),
        .init(
            title: "Original Audio",
            symbol: "checkmark.seal",
            detail: "A verified bypass that keeps decoded samples bit-identical to the source."
        ),
        .init(
            title: "Adaptive Sound",
            symbol: "slider.horizontal.3",
            detail: "A 32-band dynamic EQ, ISO 226 loudness contour and optional crossfeed computed on this device."
        ),
        .init(
            title: "Musical Intelligence",
            symbol: "waveform.badge.magnifyingglass",
            detail: "Tempo, key, structure and loudness analysis computed locally and cached by content."
        ),
        .init(
            title: "Interactive Studio",
            symbol: "music.note.list",
            detail: "Artist stems when they exist, clearly labelled estimated stems otherwise."
        ),
        .init(
            title: "Automatic Optimization",
            symbol: "bolt.badge.clock",
            detail: "Background analysis with a verified badge that appears only after every required check passes."
        ),
    ]
}

// MARK: - Shared modifiers & controls

/// Dims a section while Original Audio bypasses it and explains why.
public struct AEOriginalAudioBypassNote: View {
    public init() {}

    public var body: some View {
        Text("Bypassed by Original Audio. Decoded samples pass through unchanged.")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}

public extension View {
    func aeBypassed(by model: AudioExperienceSettingsModel) -> some View {
        opacity(model.isOriginalAudio ? 0.55 : 1)
    }
}

/// A byte quota control with a gigabyte scale.
public struct ByteQuotaSlider: View {
    var title: String
    @Binding var bytes: Int64
    var rangeGB: ClosedRange<Double>

    public init(title: String, bytes: Binding<Int64>, rangeGB: ClosedRange<Double>) {
        self.title = title
        _bytes = bytes
        self.rangeGB = rangeGB
    }

    public var body: some View {
        VStack(alignment: .leading) {
            Text("\(title): \(String(format: "%.1f GB", Double(bytes) / 1_073_741_824))")
                .font(.subheadline)
            Slider(
                value: Binding(
                    get: { Double(bytes) / 1_073_741_824 },
                    set: { bytes = Int64($0 * 1_073_741_824) }
                ),
                in: rangeGB
            )
        }
    }
}

public extension AEAccessibility {
    static func metricFont() -> Font {
        #if os(macOS)
        .system(.caption, design: .monospaced)
        #else
        .system(.caption2, design: .monospaced)
        #endif
    }
}
#endif
