import CoreImage
import OpenTuneCore
import SwiftUI
import UIKit

struct NowPlayingWash: Sendable {
    let image: UIImage
    let dim: Double
}

private actor NowPlayingWashCache {
    static let shared = NowPlayingWashCache()

    private var images: [String: NowPlayingWash] = [:]
    private var inFlight: [String: Task<NowPlayingWash?, Never>] = [:]

    func wash(for urlString: String) async -> NowPlayingWash? {
        if let hit = images[urlString] { return hit }
        if let running = inFlight[urlString] { return await running.value }
        let task = Task<NowPlayingWash?, Never> { [urlString] in
            guard let url = Optional(urlString).artworkAt(Art.player),
                  let source = await ArtworkCache.shared.image(for: url, maxPixelSize: 320, priority: .visibleContent) else {
                return nil
            }
            return Self.make(from: source)
        }
        inFlight[urlString] = task
        let wash = await task.value
        inFlight[urlString] = nil
        if let wash {
            if images.count >= 12 { images.removeAll(keepingCapacity: true) }
            images[urlString] = wash
        }
        return wash
    }

    private nonisolated static func make(from image: UIImage) -> NowPlayingWash? {
        guard let cgImage = image.cgImage else { return nil }
        let side = 220
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        var rendered: CGImage?
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: rect)
            rendered = context.makeImage()
        }
        guard let small = rendered else { return nil }

        var luminance = 0.0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            luminance += 0.2126 * Double(bytes[index])
                + 0.7152 * Double(bytes[index + 1])
                + 0.0722 * Double(bytes[index + 2])
        }
        let mean = luminance / (Double(side * side) * 255)

        let blurred = CIImage(cgImage: small)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 30)
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.55,
                kCIInputBrightnessKey: -0.03,
                kCIInputContrastKey: 1.08,
            ])
            .cropped(to: rect)
        guard let output = ArtworkCache.sharedCIContext.createCGImage(blurred, from: rect) else { return nil }
        return NowPlayingWash(
            image: UIImage(cgImage: output),
            dim: min(0.55, max(0.16, mean * 0.7))
        )
    }
}

struct NowPlayingBackdrop: View {
    let song: Song?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    @State private var wash: NowPlayingWash?

    private var artworkURL: String? { song?.thumbnailUrl }

    private var washOpacity: Double {
        if reduceTransparency { return 0.30 }
        if contrast == .increased { return 0.7 }
        return 0.94
    }

    private var skArtwork: SKArtworkStyle { ProductionStyleValues.artwork }

    private var dim: Double {
        guard let wash else { return 0 }
        return min(0.85, wash.dim + (contrast == .increased ? 0.12 : 0) + ProductionStyleValues.artworkExtraDimming)
    }

    var body: some View {
        ZStack {
            if let custom = ProductionStyleValues.customArtworkBackground {
                LinearGradient(colors: [custom.0, custom.1], startPoint: .top, endPoint: .bottom)
            } else {
                Color.black
            }

            if let wash {
                Image(uiImage: wash.image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .saturation(skArtwork.saturation)
                    .brightness(skArtwork.brightness)
                    .contrast(skArtwork.contrast)
                    .scaleEffect(1.25)
                    .opacity(washOpacity)
                    .clipped()
                    .allowsHitTesting(false)

                Color.black.opacity(dim)
                    .allowsHitTesting(false)
            }

            if skArtwork.gradientOverlay {
                LinearGradient(
                    colors: [
                        SKColorParser.color(from: skArtwork.gradientTopHex).opacity(0.5),
                        SKColorParser.color(from: skArtwork.gradientBottomHex).opacity(0.5)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .allowsHitTesting(false)
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.38), location: 0),
                    .init(color: .black.opacity(0.08), location: 0.2),
                    .init(color: .clear, location: 0.45),
                    .init(color: .black.opacity(0.12), location: 0.72),
                    .init(color: .black.opacity(0.42), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            if skArtwork.vignette.enabled {
                SKVignetteOverlay(intensity: skArtwork.vignette.intensity)
            }
            if skArtwork.grain.enabled {
                SKGrainOverlay(intensity: skArtwork.grain.intensity)
            }

            if StyleKitRuntimeGate.isEnabled {
                SKVisualEffectsEngine.shared.render(
                    content: AnyView(Color.clear),
                    quality: ProductionStyleValues.visualEffectsQualityBudget
                )
            }
        }
        .ignoresSafeArea()
        .task(id: artworkURL) {
            guard let artworkURL else {
                wash = nil
                return
            }
            let next = await NowPlayingWashCache.shared.wash(for: artworkURL)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                wash = next
            }
        }
    }
}
