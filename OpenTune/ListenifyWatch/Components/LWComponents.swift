import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

// MARK: - Palette

/// The watch keeps its own small palette so it never imports iOS design code.
enum LWPalette {
    static let background = Color(red: 0.035, green: 0.035, blue: 0.045)
    static let card = Color.white.opacity(0.085)
    static let accent = Color(red: 0.24, green: 0.86, blue: 0.45)
    static let primaryText = Color.white
    static let secondaryText = Color.white.opacity(0.62)
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.28)
    static let negative = Color(red: 1.0, green: 0.38, blue: 0.38)
    static let neutralArtwork = Color(red: 0.22, green: 0.22, blue: 0.24)
}

// MARK: - Formatting

enum LWFormat {
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func signedTime(_ seconds: Double) -> String {
        "-" + time(max(0, seconds))
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, count), countStyle: .file)
    }

    static func relative(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named))
    }
}

// MARK: - Artwork

/// A decoded artwork thumbnail plus the colour it is made of.
final class LWBitmapBox: @unchecked Sendable {
    let image: CGImage
    /// Dominant colour, lightly lifted so text stays readable on it.
    let color: Color

    init(image: CGImage, color: Color) {
        self.image = image
        self.color = color
    }
}

/// Reads artwork the iPhone prepared for the watch. Nothing is downloaded here;
/// a missing file shows a neutral placeholder, never a guessed colour.
@MainActor
final class LWArtworkStore {
    static let shared = LWArtworkStore()

    private let images = NSCache<NSString, LWBitmapBox>()

    private init() {
        images.countLimit = 48
    }

    func bitmap(for artworkID: String?) -> LWBitmapBox? {
        guard let artworkID, !artworkID.isEmpty else { return nil }
        if let cached = images.object(forKey: artworkID as NSString) { return cached }
        guard let url = Self.fileURL(for: artworkID), let box = Self.decode(url: url) else { return nil }
        images.setObject(box, forKey: artworkID as NSString)
        return box
    }

    /// Colour for a Quick Pick tile. Neutral gray when the artwork is absent.
    func color(for artworkID: String?) -> Color {
        guard let artworkID, !artworkID.isEmpty else { return LWPalette.neutralArtwork }
        return bitmap(for: artworkID)?.color ?? LWPalette.neutralArtwork
    }

    static func fileURL(for artworkID: String) -> URL? {
        let safe = artworkID.replacingOccurrences(of: "/", with: "_")
        let manager = FileManager.default
        var candidates: [URL] = []
        if let caches = manager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            candidates.append(caches.appendingPathComponent("LWArtwork", isDirectory: true).appendingPathComponent(safe + ".jpg"))
            candidates.append(caches.appendingPathComponent("OpenTune/WatchArtwork", isDirectory: true).appendingPathComponent(safe + ".jpg"))
        }
        if let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidates.append(support.appendingPathComponent("OpenTune/WatchArtwork", isDirectory: true).appendingPathComponent(safe + ".jpg"))
        }
        return candidates.first { manager.fileExists(atPath: $0.path) }
    }

    private static func decode(url: URL) -> LWBitmapBox? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 360,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return LWBitmapBox(image: image, color: averageColor(of: image))
    }

    private static func averageColor(of image: CGImage) -> Color {
        let width = 6
        let height = 6
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return LWPalette.neutralArtwork }

        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var samples = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255
            guard alpha > 0.2 else { continue }
            red += Double(pixels[index]) / 255
            green += Double(pixels[index + 1]) / 255
            blue += Double(pixels[index + 2]) / 255
            samples += 1
        }
        guard samples > 0 else { return LWPalette.neutralArtwork }
        red /= samples
        green /= samples
        blue /= samples

        let maximum = max(red, max(green, blue))
        let minimum = min(red, min(green, blue))
        // A near-flat average means the cover is essentially grey. Keep it grey
        // rather than inventing saturation that is not in the artwork.
        guard maximum - minimum > 0.05, maximum > 0.02 else {
            let level = min(0.42, max(0.16, maximum))
            return Color(red: level, green: level, blue: level)
        }
        let lift = 0.92 / maximum
        func lifted(_ value: Double) -> Double {
            min(1, max(0.08, value * lift))
        }
        return Color(red: lifted(red), green: lifted(green), blue: lifted(blue))
    }
}

struct LWArtworkView: View {
    let artworkID: String?
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 8

    var body: some View {
        Group {
            if let bitmap = LWArtworkStore.shared.bitmap(for: artworkID) {
                Image(decorative: bitmap.image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LWPalette.neutralArtwork
                    Image(systemName: "music.note")
                        .font(.system(size: max(11, size * 0.3), weight: .medium))
                        .foregroundStyle(LWPalette.secondaryText)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Shared pieces

struct LWSectionHeader: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.system(.footnote, design: .rounded).weight(.semibold))
            .foregroundStyle(LWPalette.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

struct LWStatusDot: View {
    let isOn: Bool
    let onLabel: String
    let offLabel: String

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isOn ? LWPalette.accent : LWPalette.secondaryText)
                .frame(width: 6, height: 6)
            Text(isOn ? onLabel : offLabel)
                .font(.system(.caption2, design: .rounded).weight(.medium))
                .foregroundStyle(isOn ? LWPalette.primaryText : LWPalette.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOn ? onLabel : offLabel)
    }
}

struct LWRemoteStateBanner: View {
    let isReachable: Bool
    let isIndependent: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isReachable || isIndependent ? "iphone.radiowaves.left.and.right" : "iphone.slash")
                .font(.system(size: 9))
            Text(label)
                .font(.system(.caption2, design: .rounded).weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(isReachable || isIndependent ? LWPalette.secondaryText : LWPalette.warning)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(LWPalette.card, in: Capsule())
        .accessibilityLabel(label)
    }

    private var label: String {
        if isIndependent { return "On this Apple Watch" }
        return isReachable ? "On iPhone" : "iPhone not available"
    }
}

struct LWPrimaryButton: View {
    let title: String
    var systemImage: String?
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.footnote.weight(.semibold))
                }
                Text(title)
                    .font(.system(.body, design: .rounded).weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(LWPalette.accent)
        .foregroundStyle(.black)
        .disabled(isDisabled)
        .accessibilityLabel(title)
    }
}

struct LWEmptyState: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(LWPalette.secondaryText)
            Text(title)
                .font(.system(.body, design: .rounded).weight(.semibold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .accessibilityElement(children: .combine)
    }
}

struct LWProgressRing: View {
    let progress: Double
    var size: CGFloat = 44

    private var clamped: Double { min(max(progress, 0), 1) }

    var body: some View {
        Gauge(value: clamped) {
            EmptyView()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(LWPalette.accent)
        .frame(width: size, height: size)
        .accessibilityLabel("Sync progress")
        .accessibilityValue("\(Int(clamped * 100)) percent")
    }
}

/// A song row. Tapping plays on the watch when the audio is downloaded and
/// falls back to the paired iPhone otherwise.
struct LWTrackRow: View {
    @EnvironmentObject private var app: LWAppCoordinator
    let track: LCWTrackSnapshot
    var showsArtwork: Bool = true
    var showsAvailability: Bool = true
    /// Ordered context for local playback (playlist/album/queue order).
    /// Nil plays within the whole library order.
    var queueSongIDs: [String]? = nil

    var body: some View {
        Button {
            LWHaptics.tap()
            app.playSong(songID: track.id, queueIDs: queueSongIDs)
        } label: {
            HStack(spacing: 8) {
                if showsArtwork {
                    LWArtworkView(artworkID: track.artworkID, size: 32, cornerRadius: 6)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.system(.footnote, design: .rounded).weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(LWPalette.primaryText)
                    HStack(spacing: 3) {
                        Text(track.artist)
                            .lineLimit(1)
                        if showsAvailability {
                            Text("·")
                            Image(systemName: track.isAvailableOffline ? "arrow.down.circle.fill" : "iphone")
                                .font(.system(size: 8))
                        }
                    }
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
                }
                Spacer(minLength: 2)
                if isCurrent {
                    Image(systemName: "waveform")
                        .font(.caption2)
                        .foregroundStyle(LWPalette.accent)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(track.title), \(track.artist)")
        .accessibilityHint(track.isAvailableOffline ? "Plays on this Apple Watch" : "Plays on your iPhone")
    }

    private var isCurrent: Bool {
        app.playback.snapshot?.track?.id == track.id
    }
}

/// Small pill showing a transfer state, with a word — never colour alone.
struct LWTransferStatePill: View {
    let state: LCWTransferState

    var body: some View {
        Text(label)
            .font(.system(.caption2, design: .rounded).weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(LWPalette.card, in: Capsule())
            .foregroundStyle(color)
            .accessibilityLabel(label)
    }

    private var label: String {
        switch state {
        case .pending: return "Pending"
        case .queued: return "Queued"
        case .transferring: return "Transferring"
        case .verifying: return "Verifying"
        case .complete: return "Done"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .unsupported: return "Not available"
        }
    }

    private var color: Color {
        switch state {
        case .complete: return LWPalette.accent
        case .failed, .unsupported: return LWPalette.negative
        case .transferring, .verifying: return LWPalette.warning
        default: return LWPalette.secondaryText
        }
    }
}
