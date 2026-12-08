#if canImport(SwiftUI)
import OpenShareCore
import SwiftUI

/// Open Share's motion language: short springs, entrances that rise a few points while fading in,
/// staggered by position, and nothing that moves when Reduce Motion is on.
enum OSMotion {
    static let entrance = Animation.spring(response: 0.5, dampingFraction: 0.86)
    static let press = Animation.spring(response: 0.25, dampingFraction: 0.7)
    static let content = Animation.smooth(duration: 0.35)
    static func stagger(_ index: Int) -> Double { min(Double(index), 12) * 0.035 }
}

private struct OSAppear: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .scaleEffect(shown || reduceMotion ? 1 : 0.985)
            .onAppear {
                guard !shown else { return }
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : OSMotion.entrance.delay(OSMotion.stagger(index))) { shown = true }
            }
    }
}

private struct OSShimmer: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if active && !reduceMotion {
            content
                .redacted(reason: .placeholder)
                .overlay {
                    TimelineView(.animation) { timeline in
                        let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        GeometryReader { geometry in
                            LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: geometry.size.width * 0.5)
                                .offset(x: geometry.size.width * (phase * 1.5 - 0.5))
                        }
                    }
                    .mask(content.redacted(reason: .placeholder))
                    .allowsHitTesting(false)
                }
        } else if active {
            content.redacted(reason: .placeholder)
        } else {
            content
        }
    }
}

struct OSPressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(OSMotion.press, value: configuration.isPressed)
    }
}

extension View {
    func osAppear(_ index: Int = 0) -> some View { modifier(OSAppear(index: index)) }
    func osShimmer(_ active: Bool) -> some View { modifier(OSShimmer(active: active)) }
}

extension Color {
    init(osHex hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
        )
    }
}

extension OpenShareProviderID {
    var osService: OpenShareService? { OpenShareServiceCatalog.service(for: self) }
    var osBrandColor: Color {
        guard let hex = osService?.brandHex else { return .secondary }
        return hex == 0x000000 || hex == 0x111111 ? .primary : Color(osHex: hex)
    }
    var osSymbol: String {
        if self == .file { return "doc" }
        if self == .web { return "globe" }
        return osService?.symbol ?? "music.note.list"
    }
}

/// A service's mark: its symbol on a soft disc of its brand colour.
struct OSServiceBadge: View {
    let provider: OpenShareProviderID
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: provider.osSymbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(provider.osBrandColor)
            .frame(width: size, height: size)
            .background(provider.osBrandColor.opacity(0.14), in: Circle())
            .overlay(Circle().strokeBorder(provider.osBrandColor.opacity(0.22), lineWidth: 0.5))
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

/// A soft, slowly drifting wash of the accent behind headers. Colour only, no imagery.
struct OSAuroraBackground: View {
    @Environment(\.osBrandAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geometry in
                let w = geometry.size.width
                let h = geometry.size.height
                ZStack {
                    Circle().fill(accent.opacity(0.32))
                        .frame(width: w * 0.9).offset(x: CGFloat(sin(t / 5)) * w * 0.18 - w * 0.2, y: CGFloat(cos(t / 6)) * h * 0.12 - h * 0.2)
                    Circle().fill(Color.cyan.opacity(0.18))
                        .frame(width: w * 0.7).offset(x: CGFloat(cos(t / 7)) * w * 0.2 + w * 0.25, y: CGFloat(sin(t / 4.5)) * h * 0.1)
                    Circle().fill(Color.pink.opacity(0.14))
                        .frame(width: w * 0.6).offset(x: CGFloat(sin(t / 8)) * w * 0.15, y: h * 0.25)
                }
                .frame(width: w, height: h)
                .blur(radius: 50)
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A check that draws itself, for finished work.
struct OSSuccessMark: View {
    var size: CGFloat = 64
    var tint: Color = OSColor.done
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.14))
            Circle().trim(from: 0, to: drawn ? 1 : 0).stroke(tint, style: StrokeStyle(lineWidth: size * 0.06, lineCap: .round)).rotationEffect(.degrees(-90))
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(tint)
                .scaleEffect(drawn ? 1 : 0.4)
                .opacity(drawn ? 1 : 0)
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.6, dampingFraction: 0.7)) { drawn = true }
        }
        .accessibilityHidden(true)
    }
}

/// A large tappable tile with a symbol, a title and a caption.
struct OSFeatureTile: View {
    let title: String
    let caption: String
    let symbol: String
    var tint: Color?
    @Environment(\.osBrandAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: OSMetrics.spacingS) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint ?? accent)
                .frame(width: 36, height: 36)
                .background((tint ?? accent).opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .padding(OSMetrics.spacingM)
        .frame(maxWidth: .infinity, alignment: .leading)
        .osCardBackground(cornerRadius: OSMetrics.radiusM)
        .contentShape(RoundedRectangle(cornerRadius: OSMetrics.radiusM, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A big number with a label, counting up when it changes.
struct OSStatTile: View {
    let value: String
    let label: String
    var symbol: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(OSMetrics.spacingM)
        .frame(maxWidth: .infinity, alignment: .leading)
        .osCardBackground(cornerRadius: OSMetrics.radiusM)
        .accessibilityElement(children: .combine)
    }
}
#endif
