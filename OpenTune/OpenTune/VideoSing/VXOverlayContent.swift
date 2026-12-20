import CoreImage
import OpenTuneCore
import UIKit

struct VXLyricWord: @unchecked Sendable {
    let startMs: Int64
    let endMs: Int64
    let text: String
}

struct VXLyricLine: @unchecked Sendable {
    let startMs: Int64
    let endMs: Int64
    let text: String
    let words: [VXLyricWord]
}

struct VXOverlayContent: @unchecked Sendable {
    var songTitle: String
    var artistName: String
    var artwork: UIImage?
    var lines: [VXLyricLine]
    var hasTiming: Bool
    var tint: UIColor

    static let fallbackTint = UIColor(red: 0.78, green: 0.24, blue: 0.22, alpha: 1)
}

enum VXOverlayContentBuilder {
    static func make(song: Song, lyrics: Lyrics?, artwork: UIImage?, tint: UIColor?) -> VXOverlayContent {
        var lines: [VXLyricLine] = []
        var hasTiming = false
        if let lyrics {
            switch lyrics {
            case let .synced(synced, _):
                let cleaned = synced
                    .map { (line: $0, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { !$0.text.isEmpty }
                lines = cleaned.enumerated().map { index, entry in
                    let nextStart = index + 1 < cleaned.count ? cleaned[index + 1].line.startMs : nil
                    var endMs = entry.line.endMs
                    if endMs <= entry.line.startMs {
                        endMs = nextStart ?? (entry.line.startMs + 5_000)
                    }
                    if let nextStart, nextStart > entry.line.startMs, endMs > nextStart {
                        endMs = nextStart
                    }
                    let words = (entry.line.words ?? []).map { word in
                        VXLyricWord(
                            startMs: word.startMs,
                            endMs: max(word.endMs, word.startMs + 1),
                            text: word.text
                        )
                    }
                    return VXLyricLine(
                        startMs: entry.line.startMs,
                        endMs: max(endMs, entry.line.startMs + 1),
                        text: entry.text,
                        words: words
                    )
                }
                hasTiming = true
            case let .plain(text, _):
                let texts = text
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let count = max(texts.count, 1)
                let durationMs = max(Int64(song.durationMs), Int64(count) * 1_000)
                lines = texts.enumerated().map { index, lineText in
                    let start = Int64(Double(durationMs) * Double(index) / Double(count))
                    let end = Int64(Double(durationMs) * Double(index + 1) / Double(count))
                    return VXLyricLine(startMs: start, endMs: max(end, start + 1), text: lineText, words: [])
                }
                hasTiming = false
            }
        }
        return VXOverlayContent(
            songTitle: song.title,
            artistName: song.artistLine,
            artwork: artwork,
            lines: lines,
            hasTiming: hasTiming,
            tint: tint ?? VXOverlayContent.fallbackTint
        )
    }
}

enum VXOverlayMetrics {
    static let referenceWidth: CGFloat = 393
    static let referenceHeight: CGFloat = 852
    static let horizontalPadding: CGFloat = 22
    static let artworkSide: CGFloat = 56
    static let artworkCorner: CGFloat = 8
    static let timerTopFraction: CGFloat = 0.06
    static let songRowTopFraction: CGFloat = 0.455
    static let lyricFontSize: CGFloat = 33
    static let lyricLineSpacing: CGFloat = 3
    static let lyricMaxLines = 3
    static let recordButtonSide: CGFloat = 68
    static let bottomControlFraction: CGFloat = 0.07
}

enum VXOverlayState {
    static func activeIndex(content: VXOverlayContent, positionMs: Int64, durationMs: Int64) -> Int {
        guard !content.lines.isEmpty else { return 0 }
        if content.hasTiming {
            var lo = 0
            var hi = content.lines.count - 1
            var found = -1
            while lo <= hi {
                let mid = (lo + hi) / 2
                if content.lines[mid].startMs <= positionMs {
                    found = mid
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            return min(max(found, 0), content.lines.count - 1)
        }
        guard durationMs > 0 else { return 0 }
        let fraction = min(max(Double(positionMs) / Double(durationMs), 0), 0.9999)
        return min(content.lines.count - 1, Int(fraction * Double(content.lines.count)))
    }

    /// Sung fraction of one lyric line, using word timings when present and
    /// linear line timing otherwise. The same value drives the live overlay
    /// and the burned-in saved video.
    static func revealProgress(content: VXOverlayContent, index: Int, positionMs: Int64) -> CGFloat {
        guard content.lines.indices.contains(index) else { return 0 }
        let line = content.lines[index]
        if positionMs >= line.endMs { return 1 }
        if positionMs <= line.startMs { return 0 }
        if !line.words.isEmpty {
            let total = line.words.reduce(0.0) { $0 + Double(max(1, $1.text.count)) }
            guard total > 0 else { return 0 }
            var sung = 0.0
            for word in line.words {
                let weight = Double(max(1, word.text.count))
                let start = max(word.startMs, line.startMs)
                let end = max(word.endMs, start + 1)
                if positionMs >= end {
                    sung += weight
                    continue
                }
                if positionMs > start {
                    sung += weight * Double(positionMs - start) / Double(end - start)
                }
                break
            }
            return CGFloat(min(1, max(0, sung / total)))
        }
        let span = Double(max(1, line.endMs - line.startMs))
        return CGFloat(min(1, max(0, Double(positionMs - line.startMs) / span)))
    }

    static func timerText(_ elapsed: TimeInterval) -> String {
        let total = max(0, Int(elapsed.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Draws the camera frame and the Sing overlay into one pixel buffer so the
/// saved video matches what the user sees on screen.
enum VXOverlayRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()

    static func render(
        cameraFrame: CVPixelBuffer,
        overlay: (content: VXOverlayContent, elapsed: TimeInterval?, positionMs: Int64, durationMs: Int64),
        into output: CVPixelBuffer
    ) {
        let width = CVPixelBufferGetWidth(output)
        let height = CVPixelBufferGetHeight(output)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let ciImage = CIImage(cvPixelBuffer: cameraFrame)
        ciContext.render(ciImage, to: output, bounds: bounds, colorSpace: colorSpace)

        CVPixelBufferLockBaseAddress(output, [])
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let base = CVPixelBufferGetBaseAddress(output),
              let context = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(output),
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
              ) else { return }

        UIGraphicsPushContext(context)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        defer { UIGraphicsPopContext() }

        let size = CGSize(width: width, height: height)
        // Fit the reference layout into both axes so portrait and landscape buffers
        // keep the lyrics inside the frame instead of pushing them past the bottom.
        let scale = min(
            size.width / VXOverlayMetrics.referenceWidth,
            size.height / VXOverlayMetrics.referenceHeight
        )
        drawOverlay(
            in: context,
            size: size,
            scale: scale,
            content: overlay.content,
            elapsed: overlay.elapsed,
            positionMs: overlay.positionMs,
            durationMs: overlay.durationMs
        )
    }

    private static func drawOverlay(
        in context: CGContext,
        size: CGSize,
        scale: CGFloat,
        content: VXOverlayContent,
        elapsed: TimeInterval?,
        positionMs: Int64,
        durationMs: Int64
    ) {
        let horizontal = VXOverlayMetrics.horizontalPadding * scale

        // Bottom wash: clear above the song row, tinted dark toward the bottom.
        let washTop = size.height * 0.40
        let washRect = CGRect(x: 0, y: washTop, width: size.width, height: size.height - washTop)
        context.saveGState()
        context.clip(to: washRect)
        let colors = [
            content.tint.withAlphaComponent(0).cgColor,
            content.tint.withAlphaComponent(0.32).cgColor,
            UIColor.black.withAlphaComponent(0.52).cgColor,
            UIColor.black.withAlphaComponent(0.82).cgColor,
        ] as CFArray
        let locations: [CGFloat] = [0, 0.30, 0.66, 1]
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: washTop),
                end: CGPoint(x: 0, y: size.height),
                options: []
            )
        }
        context.restoreGState()

        // Recording timer capsule.
        if let elapsed {
            let capsuleSize = CGSize(width: 84 * scale, height: 30 * scale)
            let capsuleRect = CGRect(
                x: (size.width - capsuleSize.width) / 2,
                y: size.height * VXOverlayMetrics.timerTopFraction,
                width: capsuleSize.width,
                height: capsuleSize.height
            )
            let capsulePath = UIBezierPath(roundedRect: capsuleRect, cornerRadius: capsuleSize.height / 2)
            UIColor.black.withAlphaComponent(0.34).setFill()
            capsulePath.fill()

            let dotSide = 9 * scale
            let dotRect = CGRect(
                x: capsuleRect.minX + 16 * scale,
                y: capsuleRect.midY - dotSide / 2,
                width: dotSide,
                height: dotSide
            )
            UIColor(red: 0.98, green: 0.22, blue: 0.24, alpha: 1).setFill()
            UIBezierPath(ovalIn: dotRect).fill()

            let timeAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 15 * scale, weight: .semibold),
                .foregroundColor: UIColor.white,
            ]
            let timeString = VXOverlayState.timerText(elapsed) as NSString
            let timeSize = timeString.size(withAttributes: timeAttributes)
            timeString.draw(
                at: CGPoint(
                    x: dotRect.maxX + 7 * scale,
                    y: capsuleRect.midY - timeSize.height / 2
                ),
                withAttributes: timeAttributes
            )
        }

        // Song identity row.
        let rowTop = size.height * VXOverlayMetrics.songRowTopFraction
        let artworkSide = VXOverlayMetrics.artworkSide * scale
        let artworkRect = CGRect(x: horizontal, y: rowTop, width: artworkSide, height: artworkSide)
        let artworkPath = UIBezierPath(
            roundedRect: artworkRect,
            cornerRadius: VXOverlayMetrics.artworkCorner * scale
        )
        context.saveGState()
        artworkPath.addClip()
        if let artwork = content.artwork {
            let imageSize = artwork.size
            let aspect = max(artworkSide / max(imageSize.width, 1), artworkSide / max(imageSize.height, 1))
            let drawSize = CGSize(width: imageSize.width * aspect, height: imageSize.height * aspect)
            let drawRect = CGRect(
                x: artworkRect.midX - drawSize.width / 2,
                y: artworkRect.midY - drawSize.height / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            artwork.draw(in: drawRect)
        } else {
            UIColor.white.withAlphaComponent(0.16).setFill()
            artworkPath.fill()
        }
        context.restoreGState()

        let textX = artworkRect.maxX + 12 * scale
        let textWidth = max(0, size.width - textX - horizontal)
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 16 * scale, weight: .semibold),
            .foregroundColor: UIColor.white,
        ]
        let artistAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 14 * scale, weight: .regular),
            .foregroundColor: UIColor.white.withAlphaComponent(0.72),
        ]
        let titleString = content.songTitle as NSString
        let titleSize = titleString.size(withAttributes: titleAttributes)
        let artistString = content.artistName as NSString
        let artistSize = artistString.size(withAttributes: artistAttributes)
        let combinedHeight = titleSize.height + artistSize.height + 1 * scale
        let titleY = artworkRect.midY - combinedHeight / 2
        titleString.draw(
            with: CGRect(x: textX, y: titleY, width: textWidth, height: titleSize.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: titleAttributes,
            context: nil
        )
        artistString.draw(
            with: CGRect(x: textX, y: titleY + titleSize.height + 1 * scale, width: textWidth, height: artistSize.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: artistAttributes,
            context: nil
        )

        // Lyrics stack below the song row.
        guard !content.lines.isEmpty else { return }
        let active = VXOverlayState.activeIndex(content: content, positionMs: positionMs, durationMs: durationMs)
        let maxWidth = size.width - horizontal * 2
        var y = artworkRect.maxY + 24 * scale
        let bottomLimit = size.height * (1 - VXOverlayMetrics.bottomControlFraction) - 44 * scale
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = VXOverlayMetrics.lyricLineSpacing * scale
        paragraph.lineBreakMode = .byWordWrapping

        let opacities: [CGFloat] = [1.0, 0.62, 0.36]
        let end = min(content.lines.count, active + VXOverlayMetrics.lyricMaxLines)
        for index in active..<end {
            let line = content.lines[index]
            let alpha = opacities[min(index - active, opacities.count - 1)]
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: VXOverlayMetrics.lyricFontSize * scale, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(alpha),
                .paragraphStyle: paragraph,
            ]
            let string = line.text as NSString
            let bounding = string.boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attributes,
                context: nil
            )
            let height = ceil(bounding.height) + 2 * scale
            guard y + height <= bottomLimit else { break }
            let drawRect = CGRect(x: horizontal, y: y, width: maxWidth, height: height)
            if index == active {
                let reveal = VXOverlayState.revealProgress(content: content, index: index, positionMs: positionMs)
                let dimAttributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: VXOverlayMetrics.lyricFontSize * scale, weight: .bold),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.38),
                    .paragraphStyle: paragraph,
                ]
                string.draw(
                    with: drawRect,
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: dimAttributes,
                    context: nil
                )
                if reveal > 0.001 {
                    context.saveGState()
                    context.clip(to: CGRect(
                        x: horizontal,
                        y: y - 2 * scale,
                        width: maxWidth * reveal,
                        height: height + 4 * scale
                    ))
                    string.draw(
                        with: drawRect,
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: attributes,
                        context: nil
                    )
                    context.restoreGState()
                }
            } else {
                string.draw(
                    with: drawRect,
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes,
                    context: nil
                )
            }
            y += height + 10 * scale
        }
    }
}
