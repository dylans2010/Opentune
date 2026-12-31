import Foundation
import WatchFaceKitCore
import CoreGraphics
import ImageIO

/// Colours sampled from an image. Every field is optional-safe: an image that
/// cannot be decoded returns `.empty` and the caller falls back to the
/// Listenify palette.
public struct WFKExtractedColors: Codable, Hashable, Sendable {
    public var dominant: WFKColorComponents?
    public var secondary: WFKColorComponents?
    public var accent: WFKColorComponents?
    public var averageLuminance: Double
    public var isDark: Bool
    public var sampleCount: Int

    public init(
        dominant: WFKColorComponents? = nil,
        secondary: WFKColorComponents? = nil,
        accent: WFKColorComponents? = nil,
        averageLuminance: Double = 0,
        isDark: Bool = true,
        sampleCount: Int = 0
    ) {
        self.dominant = dominant
        self.secondary = secondary
        self.accent = accent
        self.averageLuminance = averageLuminance
        self.isDark = isDark
        self.sampleCount = sampleCount
    }

    public static let empty = WFKExtractedColors()

    public var hasColors: Bool { dominant != nil }
}

/// Downsampled histogram colour extraction. Runs off the main actor (called
/// from background tasks in WFKArtworkEngine) and never keeps decoded image
/// data beyond one small RGBA buffer.
public enum WFKColorExtractionEngine {
    private struct Bucket {
        var weight: Double = 0
        var red: Double = 0
        var green: Double = 0
        var blue: Double = 0
        var count: Double = 0

        var color: WFKColorComponents {
            guard weight > 0 else { return .black }
            return WFKColorComponents(red: red / weight, green: green / weight, blue: blue / weight)
        }
    }

    private static let bucketCount = 4 * 4 * 4

    /// Decodes `imageData`, downsamples it to at most `sampleSize`×`sampleSize`
    /// and returns dominant, secondary and accent colours with an average
    /// luminance. Safe to call with any image bytes.
    public static func extractColors(from imageData: Data, sampleSize: Int = 32) -> WFKExtractedColors {
        let side = max(8, min(sampleSize, 64))
        guard let pixels = rgbaPixels(from: imageData, side: side) else { return .empty }
        var buckets = [Bucket](repeating: Bucket(), count: bucketCount)
        var validPixels = 0
        var luminanceSum = 0.0
        let pixelCount = side * side
        let shift = 8 - 2 // 4 buckets per channel → top two bits

        for index in 0..<pixelCount {
            let offset = index * 4
            let r = Double(pixels[offset]) / 255
            let g = Double(pixels[offset + 1]) / 255
            let b = Double(pixels[offset + 2]) / 255
            let a = Double(pixels[offset + 3]) / 255
            guard a > 0.12 else { continue }
            validPixels += 1
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            luminanceSum += lum
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let saturation = maxC <= 0 ? 0 : (maxC - minC) / maxC
            // Mid tones and saturated pixels describe artwork colour better
            // than near-black shadows or blown-out highlights.
            let weight = 0.18 + saturation * 0.62 + (1 - abs(lum - 0.5) * 2) * 0.20
            let bi = ((Int(pixels[offset]) >> shift) * 16) + ((Int(pixels[offset + 1]) >> shift) * 4) + (Int(pixels[offset + 2]) >> shift)
            buckets[bi].weight += weight
            buckets[bi].red += r * weight
            buckets[bi].green += g * weight
            buckets[bi].blue += b * weight
            buckets[bi].count += 1
        }
        guard validPixels > 0 else { return .empty }
        let averageLuminance = luminanceSum / Double(validPixels)
        let sorted = buckets.enumerated()
            .filter { $0.element.weight > 0 }
            .sorted { lhs, rhs in
                if lhs.element.weight != rhs.element.weight { return lhs.element.weight > rhs.element.weight }
                return lhs.offset < rhs.offset
            }
        guard let top = sorted.first else { return .empty }
        let dominant = top.element.color
        var secondary: WFKColorComponents?
        for candidate in sorted.dropFirst() {
            let color = candidate.element.color
            if colorDistance(dominant, color) >= 0.28 {
                secondary = color
                break
            }
        }
        let accentBase = secondary ?? dominant
        let accent = accentBase
            .rotatedHue(by: 0.06)
            .withSaturation(min(max(accentBase.hsb.saturation, 0.55), 0.95))
            .withBrightness(0.95)
        return WFKExtractedColors(
            dominant: dominant,
            secondary: secondary,
            accent: accent,
            averageLuminance: averageLuminance,
            isDark: averageLuminance < 0.45,
            sampleCount: validPixels
        )
    }

    /// Generates a contrast-checked palette from artwork bytes. Returns nil
    /// when the image cannot be decoded so callers can keep the current colors.
    public static func palette(from imageData: Data, preferDarkBackground: Bool = true) -> WFKColorPalette? {
        let colors = extractColors(from: imageData)
        guard let dominant = colors.dominant else { return nil }
        return WFKColorPalette.generated(
            dominant: dominant,
            secondary: colors.secondary ?? colors.accent,
            preferDarkBackground: preferDarkBackground,
            isAutomatic: true
        )
    }

    private static func colorDistance(_ lhs: WFKColorComponents, _ rhs: WFKColorComponents) -> Double {
        let dr = lhs.red - rhs.red
        let dg = lhs.green - rhs.green
        let db = lhs.blue - rhs.blue
        return (dr * dr + dg * dg + db * db).squareRoot()
    }

    private static func rgbaPixels(from data: Data, side: Int) -> [UInt8]? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        var buffer = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                      data: base,
                      width: side,
                      height: side,
                      bitsPerComponent: 8,
                      bytesPerRow: side * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? buffer : nil
    }
}
