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

    static func palette(for segment: STNSongSegment, artwork: STNColor?,
                        profile: STNSocialMusicProfile) -> [STNColor] {
        let intensity = segment.intensity ?? 0.5
        let emotionalHue: Double = switch segment.mood {
        case .romantic: 0.96
        case .nostalgic: 0.09
        case .confident: 0.04
        case .mysterious: 0.75
        case .energetic: 0.12
        case .melancholic: 0.62
        case .calm: 0.46
        case nil: 0.65 - intensity * 0.6
        }
        let base = artwork.flatMap { $0.saturation > 0.08 ? $0.hue : nil } ?? emotionalHue
        let saturation = min(0.88, 0.32 + intensity * 0.32 + (artwork?.saturation ?? 0) * 0.25)
        let hues = [base, emotionalHue, base + 1.12, base + 0.88, base + 0.5, base + 0.33]
        var seen = Set<String>()
        var choices: [(STNColor, Double)] = []
        for (i, hue) in hues.enumerated() {
            let color = STNColor(hue: hue.truncatingRemainder(dividingBy: 1),
                                 saturation: saturation * (i == 2 ? 0.7 : 1),
                                 brightness: i == 3 ? 0.68 : 0.93)
            guard seen.insert(color.family).inserted else { continue }
            let affinity = profile.value("color:" + color.family)
            choices.append((color, affinity - Double(i) * 0.05))
        }
        return choices.sorted { $0.1 > $1.1 }.prefix(5).map(\.0)
    }
}
