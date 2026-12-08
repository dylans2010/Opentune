#if canImport(SwiftUI)
import SwiftUI

public enum AEArtworkContrastResolver {
    public static func relativeLuminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ channel: Double) -> Double {
            let value = min(max(channel, 0), 1)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public static func contrastRatio(_ first: Double, _ second: Double) -> Double {
        let lighter = max(first, second)
        let darker = min(first, second)
        return (lighter + 0.05) / (darker + 0.05)
    }

    public static func preferredTextColor(artworkLuminance: Double, targetRatio: Double = 4.5) -> Color {
        let black = contrastRatio(0, artworkLuminance)
        let white = contrastRatio(1, artworkLuminance)
        if black >= targetRatio || black >= white { return .black }
        return .white
    }

    public static func ratio(artworkLuminance: Double, useWhiteText: Bool) -> Double {
        contrastRatio(useWhiteText ? 1 : 0, artworkLuminance)
    }

    public static func averageLuminance(samples: [(red: Double, green: Double, blue: Double)]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let total = samples.reduce(0.0) {
            $0 + relativeLuminance(red: $1.red, green: $1.green, blue: $1.blue)
        }
        return total / Double(samples.count)
    }
}
#endif
