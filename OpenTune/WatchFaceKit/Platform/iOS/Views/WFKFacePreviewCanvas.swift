import SwiftUI
import WatchFaceKitCore
import UIKit

/// Deterministic sample data used by previews until real data is available.
enum WFKPreviewSample {
    static let snapshot = WFKSharedSnapshot(
        featureEnabled: true,
        privacy: .showDetails,
        playback: WFKPlaybackSnapshotData(
            title: "Midnight City",
            artist: "M83",
            album: "Hurry Up, We're Dreaming",
            artworkID: "sample-artwork",
            isPlaying: true,
            position: 74,
            duration: 243,
            capturedAt: Date(),
            isAvailableOffline: true
        ),
        library: WFKLibrarySnapshotData(
            songCount: 128,
            playlistCount: 9,
            favoriteCount: 42,
            downloadedCount: 36,
            recentlyPlayedTitle: "Midnight City",
            recentlyAddedTitle: "New Gold",
            favoritePlaylistName: "Night Drive",
            lastSyncAt: Date()
        ),
        statistics: WFKStatisticsSnapshotData(
            listenedMinutes: 4820,
            songsPlayed: 1340,
            currentStreakDays: 6,
            topArtist: "M83",
            topSongTitle: "Midnight City",
            topSongArtist: "M83",
            listenedTodayMinutes: 48,
            playsToday: 14,
            dailyMinutes: [20, 35, 42, 15, 60, 48, 48],
            updatedAt: Date()
        ),
        device: WFKDeviceSnapshotData(
            downloadActiveCount: 0,
            downloadedCount: 36,
            pendingTransfers: 0,
            isPhoneReachable: true,
            isPaired: true,
            isOfflineReady: true,
            syncStatusLabel: "Synced"
        ),
        activeFaceID: nil,
        activeFaceName: nil,
        favoriteTemplateIDs: []
    )
}

/// Draws a Listenify watch face. This is always a Listenify-drawn simulation:
/// it never claims to be pixel-identical to what watchOS renders for a native
/// Apple Watch face.
struct WFKFaceCanvasView: View {
    let template: WFKFaceTemplate
    let style: WFKFaceStyle
    let complications: [WFKComplicationAssignment]
    var artworkImage: UIImage? = nil
    var appearance: WFKPreviewAppearance = .dark
    var isDimmed: Bool = false
    var useSampleData: Bool = true
    var liveSnapshot: WFKSharedSnapshot? = nil
    var frozenDate: Date? = nil

    private var palette: WFKColorPalette { style.palette }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                background
                artworkLayer(width: w, height: h)
                overlayLayer(width: w, height: h)
                if style.showsClock {
                    clockLayer(width: w)
                        .position(x: w * 0.5, y: h * clockVerticalFraction)
                }
                if style.showsComplications && !complications.isEmpty {
                    complicationLayer(width: w, height: h)
                }
                if isDimmed {
                    Color.black.opacity(0.58)
                }
                if appearance == .light && !isDimmed {
                    Color.white.opacity(0.04)
                }
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: max(6, w * 0.2), style: .continuous))
        }
        .aspectRatio(0.82, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Watch face preview, \(template.displayName), \(style.clockStyle.title) clock")
    }

    private var clockVerticalFraction: CGFloat {
        switch style.clockPosition {
        case .top: return 0.24
        case .center: return 0.46
        case .bottom: return 0.68
        case .topLeading, .topTrailing: return 0.26
        case .bottomLeading, .bottomTrailing: return 0.64
        }
    }

    private var clockHorizontalOffset: CGFloat {
        switch style.clockPosition {
        case .topLeading, .bottomLeading: return -0.2
        case .topTrailing, .bottomTrailing: return 0.2
        default: return 0
        }
    }

    // MARK: Background

    @ViewBuilder
    private var background: some View {
        ZStack {
            palette.background.color
            switch style.artwork.gradient {
            case .none:
                EmptyView()
            case .linearVertical:
                LinearGradient(
                    colors: [palette.primary.color.opacity(0.9), palette.secondary.color.opacity(0.95)],
                    startPoint: .top, endPoint: .bottom
                )
            case .linearDiagonal:
                LinearGradient(
                    colors: [palette.primary.color, palette.secondary.color, palette.accent.color.opacity(0.85)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            case .radial:
                RadialGradient(
                    colors: [palette.primary.color.opacity(0.95), palette.background.color],
                    center: .center, startRadius: 4, endRadius: 240
                )
            }
        }
    }

    @ViewBuilder
    private func artworkLayer(width: CGFloat, height: CGFloat) -> some View {
        if let artworkImage {
            Image(uiImage: artworkImage)
                .resizable()
                .scaledToFill()
                .frame(width: width * 1.14, height: width * 1.14)
                .offset(
                    x: (style.artwork.position.x - 0.5) * width * 0.55,
                    y: (style.artwork.position.y - 0.5) * height * 0.55
                )
                .frame(width: width, height: height)
                .clipped()
                .accessibilityHidden(true)
        } else if template.artworkCapabilities.requiresArtwork || template.preview.needsArtwork {
            ZStack {
                LinearGradient(
                    colors: [palette.primary.color.opacity(0.75), palette.secondary.color.opacity(0.75)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Image(systemName: "music.note")
                    .font(.system(size: width * 0.28, weight: .semibold))
                    .foregroundStyle(palette.text.color.opacity(0.55))
            }
            .frame(width: width, height: height)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func overlayLayer(width: CGFloat, height: CGFloat) -> some View {
        switch style.artwork.overlay {
        case .none:
            EmptyView()
        case .softDark:
            Color.black.opacity(0.28)
        case .softLight:
            Color.white.opacity(0.16)
        case .vignette:
            RadialGradient(
                colors: [.clear, .black.opacity(0.58)],
                center: .center,
                startRadius: width * 0.2,
                endRadius: width * 0.78
            )
        case .bottomScrim:
            LinearGradient(colors: [.clear, .black.opacity(0.68)], startPoint: .center, endPoint: .bottom)
        case .artworkTint:
            palette.artworkTintColor.opacity(0.22).blendMode(.plusLighter)
        }
    }

    // MARK: Clock

    @ViewBuilder
    private func clockLayer(width: CGFloat) -> some View {
        let color = palette.text.color
        Group {
            if let frozenDate {
                clock(date: frozenDate, width: width, color: color)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    clock(date: context.date, width: width, color: color)
                }
            }
        }
        .offset(x: width * clockHorizontalOffset)
    }

    @ViewBuilder
    private func clock(date: Date, width: CGFloat, color: Color) -> some View {
        if style.clockStyle == .analog {
            WFKAnalogClockView(date: date, handColor: color, accentColor: palette.accent.color)
                .frame(width: width * 0.56, height: width * 0.56)
        } else {
            let text: String = {
                switch style.clockStyle {
                case .minimalDigital, .numeric:
                    return date.formatted(.dateTime.hour().minute())
                default:
                    return date.formatted(date: .omitted, time: .shortened)
                }
            }()
            Text(text)
                .font(.system(
                    size: width * (style.clockStyle == .minimalDigital ? 0.19 : 0.23),
                    weight: style.clockStyle == .minimalDigital ? .light : style.typography.fontWeight,
                    design: style.typography.fontDesign
                ))
                .monospacedDigit()
                .foregroundStyle(color)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
        }
    }

    // MARK: Complications

    @ViewBuilder
    private func complicationLayer(width: CGFloat, height: CGFloat) -> some View {
        let snapshot = useSampleData ? WFKPreviewSample.snapshot : (liveSnapshot ?? WFKPreviewSample.snapshot)
        ForEach(complications) { assignment in
            let content = WFKTimelinePlanner.content(for: assignment.kind, snapshot: snapshot)
            let point = position(for: assignment.slot, width: width, height: height)
            switch assignment.slot.family {
            case .circular:
                WFKCicularComplicationBadge(content: content, width: width * 0.19, palette: palette)
                    .position(point)
            case .rectangular:
                WFKRoundedComplicationBadge(content: content, width: width * 0.62, palette: palette)
                    .position(point)
            case .inline:
                WFKCapsuleComplicationBadge(content: content, width: width * 0.5, palette: palette)
                    .position(point)
            case .corner:
                WFKCornerComplicationBadge(content: content, width: width * 0.26, palette: palette)
                    .position(point)
            }
        }
    }

    private func position(for slot: WFKComplicationSlot, width: CGFloat, height: CGFloat) -> CGPoint {
        switch slot {
        case .topLeft: return CGPoint(x: width * 0.21, y: height * 0.23)
        case .topRight: return CGPoint(x: width * 0.79, y: height * 0.23)
        case .bottomLeft: return CGPoint(x: width * 0.21, y: height * 0.79)
        case .bottomRight: return CGPoint(x: width * 0.79, y: height * 0.79)
        case .bottom: return CGPoint(x: width * 0.5, y: height * 0.82)
        case .center: return CGPoint(x: width * 0.5, y: height * 0.52)
        case .inline: return CGPoint(x: width * 0.5, y: height * 0.11)
        case .corner: return CGPoint(x: width * 0.8, y: height * 0.13)
        }
    }
}

extension WFKColorPalette {
    /// Tint overlay colour derived from the current palette.
    var artworkTintColor: Color {
        if primaryContrastRatio >= 3 {
            return primary.color
        }
        return accent.color
    }
}

private struct WFKCicularComplicationBadge: View {
    let content: WFKComplicationContent
    let width: CGFloat
    let palette: WFKColorPalette

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.32))
                .overlay(Circle().fill(palette.primary.color.opacity(0.55)))
                .overlay(Circle().strokeBorder(palette.text.color.opacity(0.18), lineWidth: 1))
            VStack(spacing: 0) {
                Image(systemName: content.symbol)
                    .font(.system(size: width * 0.26, weight: .semibold))
                Text(content.title)
                    .font(.system(size: width * 0.17, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .padding(width * 0.1)
            .foregroundStyle(palette.text.color)
        }
        .frame(width: width, height: width)
    }
}

private struct WFKRoundedComplicationBadge: View {
    let content: WFKComplicationContent
    let width: CGFloat
    let palette: WFKColorPalette

    var body: some View {
        HStack(spacing: width * 0.04) {
            Image(systemName: content.symbol)
                .font(.system(size: width * 0.1, weight: .semibold))
                .foregroundStyle(palette.accent.color)
            VStack(alignment: .leading, spacing: 0) {
                Text(content.header)
                    .font(.system(size: width * 0.065, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.text.color.opacity(0.7))
                Text(content.title)
                    .font(.system(size: width * 0.105, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.text.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, width * 0.06)
        .padding(.vertical, width * 0.045)
        .frame(width: width, alignment: .leading)
        .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: width * 0.07, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: width * 0.07, style: .continuous)
                .strokeBorder(palette.text.color.opacity(0.12), lineWidth: 0.8)
        )
    }
}

private struct WFKCapsuleComplicationBadge: View {
    let content: WFKComplicationContent
    let width: CGFloat
    let palette: WFKColorPalette

    var body: some View {
        HStack(spacing: width * 0.035) {
            Image(systemName: content.symbol)
                .font(.system(size: width * 0.085, weight: .semibold))
            Text(content.title)
                .font(.system(size: width * 0.085, weight: .medium, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(palette.text.color)
        .padding(.horizontal, width * 0.08)
        .padding(.vertical, width * 0.035)
        .frame(maxWidth: width)
        .background(Color.black.opacity(0.38), in: Capsule())
    }
}

private struct WFKCornerComplicationBadge: View {
    let content: WFKComplicationContent
    let width: CGFloat
    let palette: WFKColorPalette

    var body: some View {
        VStack(spacing: width * 0.02) {
            Image(systemName: content.symbol)
                .font(.system(size: width * 0.28, weight: .semibold))
                .foregroundStyle(palette.accent.color)
            Text(content.title)
                .font(.system(size: width * 0.15, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.text.color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(width: width)
    }
}

/// Analog clock drawn by Listenify (used in previews and Watch Face Mode).
struct WFKAnalogClockView: View {
    let date: Date
    let handColor: Color
    let accentColor: Color
    var showsTickMarks: Bool = true

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let components = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
            let hour = Double(components.hour ?? 0)
            let minute = Double(components.minute ?? 0)
            let second = Double(components.second ?? 0)
            let seconds = hour * 3600 + minute * 60 + second
            ZStack {
                if showsTickMarks {
                    ForEach(0..<12, id: \.self) { index in
                        Capsule()
                            .fill(handColor.opacity(index % 3 == 0 ? 0.9 : 0.35))
                            .frame(
                                width: index % 3 == 0 ? s * 0.034 : s * 0.016,
                                height: index % 3 == 0 ? s * 0.085 : s * 0.05
                            )
                            .offset(y: -s * 0.40)
                            .rotationEffect(.degrees(Double(index) * 30))
                    }
                }
                // Hour hand
                Capsule()
                    .fill(handColor)
                    .frame(width: s * 0.048, height: s * 0.26)
                    .offset(y: -s * 0.09)
                    .rotationEffect(.degrees(seconds / 120))
                // Minute hand
                Capsule()
                    .fill(handColor)
                    .frame(width: s * 0.032, height: s * 0.35)
                    .offset(y: -s * 0.125)
                    .rotationEffect(.degrees(seconds / 10))
                // Second hand
                Capsule()
                    .fill(accentColor)
                    .frame(width: s * 0.014, height: s * 0.38)
                    .offset(y: -s * 0.14)
                    .rotationEffect(.degrees(seconds * 6))
                Circle()
                    .fill(accentColor)
                    .frame(width: s * 0.065, height: s * 0.065)
            }
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Watch casing used around previews and Watch Face Mode artwork.
struct WFKWatchPreviewFrame<Content: View>: View {
    var size: CGSize = CGSize(width: 210, height: 252)
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: size.width * 0.29, style: .continuous)
                .fill(Color.black)
                .frame(width: size.width, height: size.height)
                .overlay(
                    RoundedRectangle(cornerRadius: size.width * 0.29, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 2)
                )
                .overlay(
                    content().padding(size.width * 0.06)
                )
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
            Capsule()
                .fill(Color(white: 0.22))
                .frame(width: 5, height: size.height * 0.12)
                .offset(x: 4)
            Capsule()
                .fill(Color(white: 0.16))
                .frame(width: 13, height: size.height * 0.07)
                .offset(x: 7, y: -size.height * 0.2)
        }
        .frame(width: size.width + 12, height: size.height)
        .accessibilityHidden(true)
    }
}
