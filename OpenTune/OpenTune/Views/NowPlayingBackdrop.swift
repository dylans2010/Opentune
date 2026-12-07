import CoreImage
import OpenTuneCore
import SwiftUI
import UIKit

/// The artwork's colours, blurred far past the point of a picture.
///
/// The player sits on the cover: a small copy of the artwork is blurred and
/// stretched edge to edge, so the screen takes on its dominant colours — a
/// beige sleeve gives a warm sand wash, a red and purple one a red-to-purple
/// gradient — with a ghost of its shapes still visible. It is never the cover
/// itself, and the wash carries the dimming its own brightness requires, so a
/// pale sleeve darkens enough for white text while a dark one stays deep.
///
/// The background is only ever colour: animated artwork belongs to the artwork
/// tile (`MotionArtworkView`), never to the wash behind the controls.
struct NowPlayingWash: Sendable {
    let image: UIImage
    /// Black overlay the wash needs to keep the interface readable.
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

    /// Downscales, measures how bright the cover is, then blurs it with a
    /// generous sigma: large soft colour fields with the structure faintly
    /// legible, dimmed by its own luminance so every cover stays readable.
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
            .applyingGaussianBlur(sigma: 16)
            .cropped(to: rect)
        guard let output = ArtworkCache.sharedCIContext.createCGImage(blurred, from: rect) else { return nil }
        return NowPlayingWash(
            image: UIImage(cgImage: output),
            dim: min(0.58, max(0.12, mean * 0.72))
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

    private var dim: Double {
        guard let wash else { return 0 }
        return min(0.7, wash.dim + (contrast == .increased ? 0.12 : 0))
    }

    var body: some View {
        ZStack {
            Color.black

            if let wash {
                Image(uiImage: wash.image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .saturation(1.3)
                    .opacity(washOpacity)
                    .clipped()
                    .allowsHitTesting(false)

                Color.black.opacity(dim)
                    .allowsHitTesting(false)
            }

            // A soft top and bottom falloff, so the header and dock settle into
            // the wash instead of ending on a flat block of colour.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.18), location: 0),
                    .init(color: .clear, location: 0.24),
                    .init(color: .clear, location: 0.62),
                    .init(color: .black.opacity(0.16), location: 0.84),
                    .init(color: .black.opacity(0.34), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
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
