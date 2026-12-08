#if canImport(SwiftUI)
import SwiftUI

public enum AEAccessibility {
    public static func allowsMotion(reduceMotion: Bool) -> Bool { !reduceMotion }

    public static func tapTarget(for dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 52 : AELayout.minimumTapTarget
    }

    public static func descriptiveValue(_ value: Double, unit: String, decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f %@", value, unit)
    }

    public static func levelDescription(_ fraction: Double) -> String {
        let clamped = min(max(fraction, 0), 2)
        return String(format: "%.0f%% of the render budget", clamped * 100)
    }

    public static func latencyDescription(frames: Int, sampleRate: Double) -> String {
        guard sampleRate > 0 else { return "\(frames) frames" }
        let milliseconds = Double(frames) / sampleRate * 1_000
        return String(format: "%.1f ms (%d frames)", milliseconds, frames)
    }
}

public struct AELabeledValue: View {
    public var title: String
    public var value: String
    public var caption: String?

    public init(title: String, value: String, caption: String? = nil) {
        self.title = title
        self.value = value
        self.caption = caption
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
            Text(value)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }
}
#endif
