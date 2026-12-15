import SwiftUI

struct STNColor: Codable, Hashable, Sendable {
    let hue: Double
    let saturation: Double
    let brightness: Double

    var family: String {
        let names = ["red", "orange", "yellow", "lime", "green", "mint", "cyan", "blue", "indigo", "purple", "pink", "rose"]
        return names[Int((hue * 12).rounded()) % names.count]
    }

    private var rgb: [Double] {
        let v = brightness
        let chroma = v * saturation
        return [5.0, 3.0, 1.0].map { offset in
            let k = (offset + hue * 6).truncatingRemainder(dividingBy: 6)
            return v - chroma * max(0, min(k, 4 - k, 1))
        }
    }

    var hex: String { "#" + rgb.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined() }
    var tint: Color { Color(red: rgb[0], green: rgb[1], blue: rgb[2]) }
    var ink: Color {
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let luminance = linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        return luminance > 0.179 ? .black : .white
    }
}

enum STNColorEngine {
    static func artwork(_ thumbnail: String?) async -> STNColor? {
        guard let thumbnail else { return nil }
        var color = ArtworkCache.shared.cachedPaletteUIColor(for: thumbnail)
        if color == nil, let image = await ArtworkCache.shared.cachedArtwork(for: thumbnail) {
            color = ArtworkColorExtractor.blendedTint([image])
        }
        var h = CGFloat.zero, s = CGFloat.zero, b = CGFloat.zero, a = CGFloat.zero
        guard color?.getHue(&h, saturation: &s, brightness: &b, alpha: &a) == true else { return nil }
        return STNColor(hue: h, saturation: s, brightness: b)
    }

    // Fixed set sampled from Instagram's published June 2025 Notes picker.
    static let supported: [STNColor] = [
        STNColor(hue: 0.726389, saturation: 0.470588, brightness: 1),
        STNColor(hue: 0.725694, saturation: 0.783673, brightness: 0.960784),
        STNColor(hue: 0.733516, saturation: 0.983784, brightness: 0.725490),
        STNColor(hue: 0.839793, saturation: 0.505882, brightness: 1),
        STNColor(hue: 0.867089, saturation: 1, brightness: 0.929412),
        STNColor(hue: 0.826437, saturation: 0.966667, brightness: 0.588235)
    ]

    static func palette(for segment: STNSongSegment, artwork: STNColor?,
                        profile: STNSocialMusicProfile) -> [STNColor] {
        let warm = segment.mood == .romantic || segment.mood == .energetic || segment.mood == .confident
        let dark = segment.mood == .mysterious || segment.mood == .melancholic
        func score(_ color: STNColor) -> Double {
            let distance = abs(color.hue - (artwork?.hue ?? color.hue))
            let harmony = 1 - min(distance, 1 - distance)
            let affinity = profile.value("swatch:" + color.hex) + 0.15 * profile.value("color:" + color.family)
            let tone = (color.family == "pink") == warm ? 0.15 : 0
            let light = abs(color.brightness - (dark ? 0.65 : 1))
            return affinity + tone + harmony * 0.3 - light * 0.35 - abs(color.saturation - (segment.intensity ?? 0.55)) * 0.25
        }
        return supported.sorted { score($0) > score($1) }
    }
}
