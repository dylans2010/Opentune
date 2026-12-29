import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UIKit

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
    static let neutralArtwork = Color(red: 0.30, green: 0.28, blue: 0.40)
}

/// Chooses readable title and indicator colours from the colour behind them.
/// Dark artwork gets white text; bright artwork gets near-black text, so a
/// title or scroll bar never disappears into the background.
enum LWContrast {
    struct RGB {
        var r: Double
        var g: Double
        var b: Double
        var a: Double
    }

    static func components(_ color: Color) -> RGB {
        let ui = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if ui.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return RGB(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
        }
        var white: CGFloat = 0
        if ui.getWhite(&white, alpha: &a) {
            return RGB(r: Double(white), g: Double(white), b: Double(white), a: Double(a))
        }
        return RGB(r: 0.2, g: 0.2, b: 0.2, a: 1)
    }

    static func linear(_ value: Double) -> Double {
        let clamped = min(1, max(0, value))
        return clamped <= 0.03928 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
    }

    static func luminance(_ color: Color) -> Double {
        let c = components(color)
        return luminance(r: c.r, g: c.g, b: c.b)
    }

    static func luminance(r: Double, g: Double, b: Double) -> Double {
        0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    static func contrastRatio(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Effective colour of a tint drawn at `alpha` over the dark watch base.
    static func blendedLuminance(onTint tint: Color, alpha: Double, base: Color = LWPalette.background) -> Double {
        let t = components(tint)
        let b = components(base)
        let a = min(1, max(0, alpha))
        let r = t.r * a + b.r * (1 - a)
        let g = t.g * a + b.g * (1 - a)
        let bl = t.b * a + b.b * (1 - a)
        return luminance(r: r, g: g, b: bl)
    }

    static func prefersDarkText(onTint tint: Color, alpha: Double) -> Bool {
        let bg = blendedLuminance(onTint: tint, alpha: alpha)
        let whiteContrast = contrastRatio(1.0, bg)
        let darkContrast = contrastRatio(0.04, bg)
        return darkContrast > whiteContrast
    }

    static func foreground(on tint: Color, alpha: Double = 0.7) -> Color {
        prefersDarkText(onTint: tint, alpha: alpha)
            ? Color(red: 0.04, green: 0.04, blue: 0.05)
            : .white
    }

    static func secondaryForeground(on tint: Color, alpha: Double = 0.7) -> Color {
        prefersDarkText(onTint: tint, alpha: alpha)
            ? Color(red: 0.04, green: 0.04, blue: 0.05).opacity(0.72)
            : .white.opacity(0.72)
    }
}

/// Title that switches colour from the colour behind it and carries a faint
/// contrasting capsule, so it stays readable over artwork and gradients.
struct LWScreenTitle: View {
    let title: String
    var tint: Color = LWPalette.neutralArtwork
    var alpha: Double = 0.65
    var compact: Bool = false

    var body: some View {
        let dark = LWContrast.prefersDarkText(onTint: tint, alpha: alpha)
        let foreground = dark ? Color(red: 0.04, green: 0.04, blue: 0.05) : Color.white
        Text(title)
            .font(.system(compact ? .footnote : .headline, design: .rounded).weight(.bold))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 3 : 4)
            .lkLiquidGlassCapsule(tint: dark ? Color.white.opacity(0.42) : Color.black.opacity(0.26))
            .accessibilityAddTraits(.isHeader)
    }
}

private struct LWScrollFrameKey: PreferenceKey {
    static var defaultValue: CGRect { .zero }
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// Scroll container with a contrast-aware scroll indicator. The system
/// indicator is hidden because it can vanish on bright artwork.
struct LWAdaptiveScrollView<Content: View>: View {
    var tint: Color = LWPalette.neutralArtwork
    var indicatorAlpha: Double = 0.65
    @ViewBuilder var content: () -> Content

    @State private var frame: CGRect = .zero

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content()
                    .background(
                        GeometryReader { inner in
                            Color.clear.preference(
                                key: LWScrollFrameKey.self,
                                value: inner.frame(in: .named("LWAdaptiveScroll"))
                            )
                        }
                    )
            }
            .coordinateSpace(name: "LWAdaptiveScroll")
            .scrollIndicators(.hidden)
            .onPreferenceChange(LWScrollFrameKey.self) { newFrame in
                frame = newFrame
            }
            .overlay(alignment: .trailing) {
                scrollIndicator(viewportHeight: proxy.size.height)
            }
        }
    }

    @ViewBuilder
    private func scrollIndicator(viewportHeight: CGFloat) -> some View {
        let contentHeight = frame.height
        if contentHeight > viewportHeight + 12, viewportHeight > 0 {
            let dark = LWContrast.prefersDarkText(onTint: tint, alpha: indicatorAlpha)
            let fg = dark ? Color(red: 0.04, green: 0.04, blue: 0.05) : Color.white
            let trackHeight = max(44, viewportHeight - 34)
            let thumbHeight = max(22, min(trackHeight, trackHeight * viewportHeight / max(contentHeight, 1)))
            let scrollable = max(1, contentHeight - viewportHeight)
            let progress = min(1, max(0, -frame.minY / scrollable))
            ZStack(alignment: .top) {
                Capsule()
                    .fill(fg.opacity(0.22))
                    .frame(width: 3.5, height: trackHeight)
                Capsule()
                    .fill(fg.opacity(0.92))
                    .frame(width: 3.5, height: thumbHeight)
                    .offset(y: (trackHeight - thumbHeight) * progress)
            }
            .frame(height: trackHeight)
            .padding(.trailing, 10)
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.18), value: progress)
            .accessibilityHidden(true)
        }
    }
}

/// Full-screen colour wash built from an artwork colour. Gives every page a
/// lively backdrop instead of a plain black field.
struct LWGradientBackground: View {
    var tint: Color = LWPalette.neutralArtwork

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [tint.opacity(0.42), tint.opacity(0.14), .clear],
                startPoint: .topLeading,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [tint.opacity(0.34), .clear],
                center: .topTrailing,
                startRadius: 4,
                endRadius: 200
            )
            LinearGradient(
                colors: [.clear, .black.opacity(0.20)],
                startPoint: .center,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// A rounded colour card tinted by album artwork. Used across Home, Library
/// and Now Playing so the watch UI reads as colour cards, not grey boxes.
struct LWColorCard<Content: View>: View {
    var tint: Color = LWPalette.neutralArtwork
    var cornerRadius: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .lkLiquidGlass(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                tint: tint.opacity(0.58),
                interactive: true
            )
    }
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

    func bitmap(for artworkID: String?, pixelSize: Int = 200) -> LWBitmapBox? {
        guard let artworkID, !artworkID.isEmpty else { return nil }
        let key = LWArtworkCache.cacheKey(for: artworkID, pixelSize: pixelSize)
        if let cached = images.object(forKey: key as NSString) { return cached }
        if let data = LWArtworkCache.shared.data(for: artworkID, pixelSize: pixelSize),
           let image = LWArtworkCache.decode(data) {
            let box = LWBitmapBox(image: image, color: Self.averageColor(of: image))
            images.setObject(box, forKey: key as NSString)
            return box
        }
        if let recovered = LSSongworkElement.shared.cachedData(forArtworkKey: artworkID),
           let image = LWArtworkCache.decode(recovered) {
            let box = LWBitmapBox(image: image, color: Self.averageColor(of: image))
            images.setObject(box, forKey: key as NSString)
            return box
        }
        // Cover art can show the cached thumbnail while its high-resolution
        // copy downloads, but that small image is never stored in the cover slot.
        if pixelSize >= 400,
           let small = LWArtworkCache.shared.data(for: artworkID),
           let image = LWArtworkCache.decode(small) {
            return LWBitmapBox(image: image, color: Self.averageColor(of: image))
        }
        return nil
    }

    /// Colour for a card. Neutral purple when the artwork is absent.
    func color(for artworkID: String?) -> Color {
        guard let artworkID, !artworkID.isEmpty else { return LWPalette.neutralArtwork }
        return bitmap(for: artworkID)?.color ?? LWPalette.neutralArtwork
    }

    static func fileURL(for artworkID: String) -> URL? {
        guard LWArtworkCache.shared.has(artworkID: artworkID) else { return nil }
        return LWStorage.cacheRoot().appendingPathComponent(LWArtworkCache.fileName(for: artworkID))
    }

    func clear() {
        images.removeAllObjects()
    }

    static func averageColor(of image: CGImage) -> Color {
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
        // Push the artwork colour toward a richer, more saturated tint so
        // cards and backgrounds read clearly as album colours.
        let mean = (red + green + blue) / 3
        let saturationBoost = 1.45
        red = min(1, max(0, mean + (red - mean) * saturationBoost))
        green = min(1, max(0, mean + (green - mean) * saturationBoost))
        blue = min(1, max(0, mean + (blue - mean) * saturationBoost))
        let peak = max(red, max(green, blue))
        let lift = 0.78 / peak
        func lifted(_ value: Double) -> Double {
            min(0.96, max(0.06, value * lift))
        }
        return Color(red: lifted(red), green: lifted(green), blue: lifted(blue))
    }
}

struct LWArtworkView: View {
    @ObservedObject private var cache = LWArtworkCache.shared
    let artworkID: String?
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 8

    var body: some View {
        let _ = cache.updateToken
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
        .onAppear { requestIfNeeded() }
        .onChange(of: artworkID) { _ in requestIfNeeded() }
    }

    private func requestIfNeeded() {
        if let artworkID, !artworkID.isEmpty {
            cache.request(artworkID)
        }
    }
}

/// Artwork tile used by Library and Playlist buttons. One song shows its cover;
/// two to four songs show a 2×2 mosaic, like the iPhone app.
struct LWArtworkMosaic: View {
    @ObservedObject private var cache = LWArtworkCache.shared
    let artworkIDs: [String?]
    var size: CGFloat = 30
    var cornerRadius: CGFloat = 7
    var fallbackSymbol: String = "music.note"

    private var ids: [String] {
        Array(artworkIDs.compactMap { id -> String? in
            guard let id, !id.isEmpty else { return nil }
            return id
        }.prefix(4))
    }

    var body: some View {
        let _ = cache.updateToken
        Group {
            if ids.isEmpty {
                ZStack {
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), Color.black.opacity(0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: max(11, size * 0.40), weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .frame(width: size, height: size)
            } else if ids.count == 1 {
                tile(ids[0], width: size, height: size)
            } else if ids.count == 2 {
                HStack(spacing: gap) {
                    tile(ids[0], width: half, height: size)
                    tile(ids[1], width: half, height: size)
                }
            } else {
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        tile(ids[0], width: half, height: half)
                        tile(ids[1], width: half, height: half)
                    }
                    HStack(spacing: gap) {
                        tile(ids[2], width: half, height: half)
                        if ids.count > 3 {
                            tile(ids[3], width: half, height: half)
                        } else {
                            Color.black.opacity(0.22).frame(width: half, height: half)
                        }
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
        .onAppear { requestArtwork() }
        .onChange(of: artworkIDs) { _ in requestArtwork() }
    }

    private var gap: CGFloat { 0.8 }
    private var half: CGFloat { (size - gap) / 2 }

    @ViewBuilder
    private func tile(_ id: String, width: CGFloat, height: CGFloat) -> some View {
        if let bitmap = LWArtworkStore.shared.bitmap(for: id) {
            Image(decorative: bitmap.image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: width, height: height)
                .clipped()
        } else {
            LWPalette.neutralArtwork.frame(width: width, height: height)
        }
    }

    private func requestArtwork() {
        for id in ids { cache.request(id) }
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
        .lkLiquidGlassCapsule(tint: Color.black.opacity(0.22))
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
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .lkLiquidGlassCapsule(tint: LWPalette.accent.opacity(0.55), interactive: true)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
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
        let tint = LWArtworkStore.shared.color(for: track.artworkID)
        Button {
            LWHaptics.tap()
            app.playSong(songID: track.id, queueIDs: queueSongIDs)
        } label: {
            LWColorCard(tint: tint, cornerRadius: 14) {
                HStack(spacing: 8) {
                    if showsArtwork {
                        LWArtworkView(artworkID: track.artworkID, size: 34, cornerRadius: 7)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(.footnote, design: .rounded).weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(.white)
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
                        .foregroundStyle(.white.opacity(0.78))
                    }
                    Spacer(minLength: 2)
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.caption2)
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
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
