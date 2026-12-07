import OpenTuneCore
import SwiftUI

/// The equalizer drawn as a piece of hardware: a dark faceplate with a power
/// lamp, a preamp fader and one fader per band, each riding a slotted track
/// with a dB scale behind it.
///
/// Nothing on it is decorative data. The lamp is lit only while the player is
/// really processing audio with the equalizer, and the lit part of each slot is
/// that band's own gain, from the 0 dB line to the cap.
struct HardwareEqualizerPanel: View {
    @Binding var preamp: Float
    let bandLabels: [String]
    let bandValue: (Int) -> Float
    let setBand: (Int, Float) -> Void
    let range: ClosedRange<Float>
    /// Whether the equalizer is really processing the current track.
    let isProcessing: Bool

    private let faderHeight: CGFloat = 176

    var body: some View {
        VStack(spacing: 10) {
            faceplateHeader

            HStack(alignment: .top, spacing: 0) {
                scale
                    .frame(width: 26)

                HardwareFader(
                    label: String(localized: "PRE"),
                    spokenLabel: String(localized: "Preamp"),
                    value: $preamp,
                    range: range,
                    height: faderHeight,
                    tint: Color(red: 1, green: 0.72, blue: 0.2)
                )
                .frame(maxWidth: .infinity)

                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 1, height: faderHeight + 34)
                    .padding(.horizontal, 3)

                ForEach(bandLabels.indices, id: \.self) { index in
                    HardwareFader(
                        label: Self.short(bandLabels[index]),
                        spokenLabel: bandLabels[index],
                        value: Binding(get: { bandValue(index) }, set: { setBand(index, $0) }),
                        range: range,
                        height: faderHeight,
                        tint: AppTheme.accent
                    )
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.17), Color(white: 0.09), Color(white: 0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.22), Color.white.opacity(0.03)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
        }
        .environment(\.colorScheme, .dark)
    }

    private var faceplateHeader: some View {
        HStack(spacing: 8) {
            screw
            Text("10-BAND GRAPHIC EQUALIZER")
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .tracking(1.4)
                .foregroundStyle(Color.white.opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                Circle()
                    .fill(isProcessing ? Color(red: 0.25, green: 1, blue: 0.45) : Color(white: 0.25))
                    .frame(width: 7, height: 7)
                    .shadow(color: isProcessing ? Color(red: 0.25, green: 1, blue: 0.45).opacity(0.9) : .clear, radius: 4)
                Text(isProcessing ? "ACTIVE" : "STANDBY")
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .tracking(1)
                    .foregroundStyle(Color.white.opacity(isProcessing ? 0.85 : 0.4))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isProcessing ? "Equalizer is processing this track" : "Equalizer is not processing this track")
            screw
        }
    }

    private var screw: some View {
        Circle()
            .fill(
                RadialGradient(colors: [Color(white: 0.55), Color(white: 0.2)], center: .topLeading, startRadius: 0, endRadius: 7)
            )
            .frame(width: 8, height: 8)
            .overlay {
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: 6, height: 1)
                    .rotationEffect(.degrees(35))
            }
            .accessibilityHidden(true)
    }

    /// The dB scale the faders are read against.
    private var scale: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 16)
            ZStack(alignment: .trailing) {
                ForEach([range.upperBound, range.upperBound / 2, 0, range.lowerBound / 2, range.lowerBound], id: \.self) { mark in
                    Text(mark > 0 ? "+\(Int(mark))" : "\(Int(mark))")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(mark == 0 ? 0.75 : 0.4))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .position(x: 11, y: HardwareFader.offset(for: mark, in: range, height: faderHeight))
                }
            }
            .frame(height: faderHeight)
        }
        .accessibilityHidden(true)
    }

    private static func short(_ label: String) -> String {
        label
            .replacingOccurrences(of: " kHz", with: "k")
            .replacingOccurrences(of: " Hz", with: "")
    }
}

/// One vertical fader: readout, slotted track with tick marks, a lit run from
/// the 0 dB line to the cap, and the cap itself.
private struct HardwareFader: View {
    let label: String
    let spokenLabel: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let height: CGFloat
    let tint: Color

    @State private var isDragging = false

    private static let capHeight: CGFloat = 22
    private static let step: Float = 0.5

    /// Vertical position of a gain inside the track; the cap never leaves it.
    static func offset(for gain: Float, in range: ClosedRange<Float>, height: CGFloat) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return height / 2 }
        let fraction = CGFloat((range.upperBound - min(max(gain, range.lowerBound), range.upperBound)) / span)
        return capHeight / 2 + fraction * (height - capHeight)
    }

    private func gain(at y: CGFloat) -> Float {
        let fraction = Float(min(max((y - Self.capHeight / 2) / (height - Self.capHeight), 0), 1))
        let raw = range.upperBound - fraction * (range.upperBound - range.lowerBound)
        return (raw / Self.step).rounded() * Self.step
    }

    private var readout: String {
        let rounded = (value / Self.step).rounded() * Self.step
        if rounded == 0 { return "0" }
        return rounded > 0 ? String(format: "+%g", rounded) : String(format: "%g", rounded)
    }

    var body: some View {
        let capY = Self.offset(for: value, in: range, height: height)
        let zeroY = Self.offset(for: 0, in: range, height: height)

        VStack(spacing: 4) {
            Text(readout)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(value == 0 ? Color.white.opacity(0.45) : tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: 12)

            ZStack(alignment: .top) {
                // Tick marks either side of the slot.
                ForEach(0..<9, id: \.self) { tick in
                    let y = Self.capHeight / 2 + CGFloat(tick) / 8 * (height - Self.capHeight)
                    Rectangle()
                        .fill(Color.white.opacity(tick == 4 ? 0.5 : 0.16))
                        .frame(width: tick == 4 ? 16 : 10, height: 1)
                        .position(x: 12, y: y)
                }

                // The slot.
                Capsule()
                    .fill(Color.black.opacity(0.85))
                    .frame(width: 4, height: height - Self.capHeight + 6)
                    .overlay {
                        Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    }
                    .position(x: 12, y: height / 2)

                // Lit from the 0 dB line to the cap: this band's gain.
                Capsule()
                    .fill(tint)
                    .frame(width: 2, height: max(abs(capY - zeroY), 0.001))
                    .shadow(color: tint.opacity(0.8), radius: 3)
                    .position(x: 12, y: (capY + zeroY) / 2)
                    .opacity(value == 0 ? 0 : 1)

                cap
                    .position(x: 12, y: capY)
            }
            .frame(width: 24, height: height)
            .contentShape(Rectangle().inset(by: -4))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        isDragging = true
                        let next = gain(at: drag.location.y)
                        guard next != value else { return }
                        // The 0 dB line has a detent you can feel.
                        if next == 0 { Haptics.impact(.light) } else { Haptics.selection() }
                        value = next
                    }
                    .onEnded { _ in isDragging = false }
            )
            .onTapGesture(count: 2) {
                Haptics.impact(.light)
                value = 0
            }

            Text(label)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: 12)
        }
        .animation(isDragging ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityValue("\(readout) decibels")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + Self.step)
            case .decrement: value = max(range.lowerBound, value - Self.step)
            @unknown default: break
            }
        }
    }

    private var cap: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(white: 0.82), Color(white: 0.42), Color(white: 0.62)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 20, height: Self.capHeight)
            .overlay {
                Rectangle()
                    .fill(tint)
                    .frame(height: 2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.5), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.6), radius: isDragging ? 5 : 2, y: isDragging ? 3 : 1)
            .scaleEffect(isDragging ? 1.08 : 1)
    }
}

/// The colour and symbol a preset is shown with. Built-in presets each have
/// their own; a listener's own presets share one.
struct EqualizerPresetStyle {
    let symbol: String
    let color: Color

    init(_ preset: EqualizerPreset) {
        switch preset.id {
        case "eq-flat": self.init("equal", Color(white: 0.62))
        case "eq-bass-boost": self.init("speaker.wave.3.fill", Color(red: 0.95, green: 0.3, blue: 0.3))
        case "eq-bass-reducer": self.init("speaker.wave.1.fill", Color(red: 0.55, green: 0.6, blue: 0.7))
        case "eq-treble-boost": self.init("bell.fill", Color(red: 0.3, green: 0.8, blue: 0.95))
        case "eq-vocal": self.init("music.mic", Color(red: 0.98, green: 0.45, blue: 0.7))
        case "eq-acoustic": self.init("guitars.fill", Color(red: 0.8, green: 0.58, blue: 0.32))
        case "eq-electronic": self.init("bolt.fill", Color(red: 0.55, green: 0.4, blue: 1))
        case "eq-classical": self.init("pianokeys", Color(red: 0.86, green: 0.76, blue: 0.5))
        case "eq-jazz": self.init("music.quarternote.3", Color(red: 0.98, green: 0.68, blue: 0.2))
        case "eq-hip-hop": self.init("headphones", Color(red: 1, green: 0.55, blue: 0.15))
        case "eq-rock": self.init("flame.fill", Color(red: 0.92, green: 0.22, blue: 0.2))
        case "eq-pop": self.init("star.fill", Color(red: 1, green: 0.4, blue: 0.62))
        case "eq-dance": self.init("figure.dance", Color(red: 0.2, green: 0.85, blue: 0.6))
        case "eq-podcast": self.init("waveform.badge.mic", Color(red: 0.4, green: 0.62, blue: 1))
        case "eq-late-night": self.init("moon.stars.fill", Color(red: 0.45, green: 0.45, blue: 0.9))
        default: self.init("person.fill", AppTheme.accent)
        }
    }

    private init(_ symbol: String, _ color: Color) {
        self.symbol = symbol
        self.color = color
    }
}
