import SwiftUI
import AudioExperienceKit

// MARK: - Response math

/// Real biquad magnitude-response evaluation for the EQ curve.
///
/// Coefficients follow the RBJ audio cookbook forms and are evaluated at the requested frequency
/// through the transfer function H(z), so the drawn curve is the filter's actual response.
public enum AEEQCurveMath {
    public struct Coefficients: Sendable, Hashable {
        public var b0: Double
        public var b1: Double
        public var b2: Double
        public var a1: Double
        public var a2: Double
    }

    public static func coefficients(for band: AEEQBand, sampleRate: Double) -> Coefficients? {
        guard sampleRate > 0, band.frequency > 0, band.frequency < sampleRate / 2 else { return nil }
        let w0 = 2 * Double.pi * band.frequency / sampleRate
        let cosW = cos(w0)
        let sinW = sin(w0)
        let alpha = sinW / (2 * max(band.q, 0.01))
        let A = pow(10, band.gainDB / 40)

        switch band.type {
        case .peaking:
            let a0 = 1 + alpha / A
            return Coefficients(
                b0: (1 + alpha * A) / a0,
                b1: (-2 * cosW) / a0,
                b2: (1 - alpha * A) / a0,
                a1: (-2 * cosW) / a0,
                a2: (1 - alpha / A) / a0
            )
        case .lowShelf:
            let sqrtA = A.squareRoot()
            let a0 = (A + 1) + (A - 1) * cosW + 2 * sqrtA * alpha
            return Coefficients(
                b0: A * ((A + 1) - (A - 1) * cosW + 2 * sqrtA * alpha) / a0,
                b1: 2 * A * ((A - 1) - (A + 1) * cosW) / a0,
                b2: A * ((A + 1) - (A - 1) * cosW - 2 * sqrtA * alpha) / a0,
                a1: -2 * ((A - 1) + (A + 1) * cosW) / a0,
                a2: ((A + 1) + (A - 1) * cosW - 2 * sqrtA * alpha) / a0
            )
        case .highShelf:
            let sqrtA = A.squareRoot()
            let a0 = (A + 1) - (A - 1) * cosW + 2 * sqrtA * alpha
            return Coefficients(
                b0: A * ((A + 1) + (A - 1) * cosW + 2 * sqrtA * alpha) / a0,
                b1: -2 * A * ((A - 1) + (A + 1) * cosW) / a0,
                b2: A * ((A + 1) + (A - 1) * cosW - 2 * sqrtA * alpha) / a0,
                a1: 2 * ((A - 1) - (A + 1) * cosW) / a0,
                a2: ((A + 1) - (A - 1) * cosW - 2 * sqrtA * alpha) / a0
            )
        case .highPass, .lowPass:
            let a0 = 1 + alpha
            let sign = band.type == .highPass ? -1.0 : 1.0
            return Coefficients(
                b0: (1 - sign * cosW) / 2 / a0,
                b1: (sign - 1) * cosW / a0,
                b2: (1 - sign * cosW) / 2 / a0,
                a1: (-2 * cosW) / a0,
                a2: (1 - alpha) / a0
            )
        case .notch:
            let a0 = 1 + alpha
            return Coefficients(b0: 1 / a0, b1: (-2 * cosW) / a0, b2: 1 / a0, a1: (-2 * cosW) / a0, a2: (1 - alpha) / a0)
        case .allPass:
            let a0 = 1 + alpha
            return Coefficients(b0: (1 - alpha) / a0, b1: (-2 * cosW) / a0, b2: 1, a1: (-2 * cosW) / a0, a2: (1 - alpha) / a0)
        case .tiltShelf:
            // A tilt is a mirrored pair of shelves; evaluate it as a low shelf at -gain/2.
            var copy = band
            copy.type = .lowShelf
            copy.gainDB = -band.gainDB / 2
            return coefficients(for: copy, sampleRate: sampleRate)
        }
    }

    /// Magnitude in dB at one frequency.
    public static func magnitudeDB(band: AEEQBand, at frequency: Double, sampleRate: Double) -> Double {
        guard let c = coefficients(for: band, sampleRate: sampleRate) else { return 0 }
        let w = 2 * Double.pi * frequency / sampleRate
        let z1 = (cos(-w), sin(-w))
        let z2 = (cos(-2 * w), sin(-2 * w))
        let numerator = (c.b0 + c.b1 * z1.0 + c.b2 * z2.0, c.b1 * z1.1 + c.b2 * z2.1)
        let denominator = (1 + c.a1 * z1.0 + c.a2 * z2.0, c.a1 * z1.1 + c.a2 * z2.1)
        let numeratorMagnitude = (numerator.0 * numerator.0 + numerator.1 * numerator.1).squareRoot()
        let denominatorMagnitude = (denominator.0 * denominator.0 + denominator.1 * denominator.1).squareRoot()
        guard denominatorMagnitude > 1e-12 else { return 0 }
        return 20 * log10(max(numeratorMagnitude / denominatorMagnitude, 1e-12))
    }

    /// Combined response of all enabled bands.
    public static func responseDB(
        bands: [AEEQBand],
        frequencies: [Double],
        sampleRate: Double
    ) -> [Double] {
        frequencies.map { frequency in
            bands.filter(\.isEnabled).reduce(0) { sum, band in
                sum + magnitudeDB(band: band, at: frequency, sampleRate: sampleRate)
            }
        }
    }

    public static func logFrequencies(count: Int, minimum: Double = 20, maximum: Double = 20_000) -> [Double] {
        guard count > 1 else { return [minimum] }
        let logMin = log10(minimum)
        let logMax = log10(maximum)
        return (0..<count).map { index in
            pow(10, logMin + (logMax - logMin) * Double(index) / Double(count - 1))
        }
    }
}

// MARK: - Editor

/// Interactive multi-band EQ canvas with a real response curve.
///
/// The optional spectrum overlay is only drawn when the host supplies measured magnitudes; it is
/// never synthesised to look live.
public struct ParametricEQEditorView: View {
    @Binding private var bands: [AEEQBand]
    private let sampleRate: Double
    private let spectrumDB: [Double]?

    @State private var selectedBandID: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        bands: Binding<[AEEQBand]>,
        sampleRate: Double = 48_000,
        spectrumDB: [Double]? = nil
    ) {
        self._bands = bands
        self.sampleRate = sampleRate
        self.spectrumDB = spectrumDB
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            canvas
                .frame(height: 190)
                .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Equalizer response curve with \(bands.count) bands")

            if bands.isEmpty {
                Text("No EQ bands. Add a band to shape the response.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                bandPicker
                bandControls
            }

            HStack {
                Button {
                    addBand()
                } label: {
                    Label("Add Band", systemImage: "plus")
                }
                .disabled(bands.count >= 32)

                Spacer()

                Button(role: .destructive) {
                    if let selectedBandID {
                        bands.removeAll { $0.id == selectedBandID }
                        self.selectedBandID = bands.first?.id
                    }
                } label: {
                    Label("Remove", systemImage: "minus")
                }
                .disabled(selectedBandID == nil)
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
        .onAppear {
            if selectedBandID == nil { selectedBandID = bands.first?.id }
        }
    }

    private var canvas: some View {
        Canvas { context, size in
            let frequencies = AEEQCurveMath.logFrequencies(count: 240)
            let response = AEEQCurveMath.responseDB(bands: bands, frequencies: frequencies, sampleRate: sampleRate)
            let minimumDB = -18.0
            let maximumDB = 18.0

            func point(frequency: Double, dB: Double) -> CGPoint {
                let x = log10(frequency / 20) / log10(20_000 / 20) * size.width
                let y = (maximumDB - min(max(dB, minimumDB), maximumDB)) / (maximumDB - minimumDB) * size.height
                return CGPoint(x: x, y: y)
            }

            // Grid at octave centres.
            for frequency in [20.0, 100, 1_000, 10_000, 20_000] {
                var line = Path()
                line.move(to: CGPoint(x: point(frequency: frequency, dB: 0).x, y: 0))
                line.addLine(to: CGPoint(x: point(frequency: frequency, dB: 0).x, y: size.height))
                context.stroke(line, with: .color(.secondary.opacity(0.16)), lineWidth: 1)
            }
            var zero = Path()
            zero.move(to: CGPoint(x: 0, y: size.height / 2))
            zero.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(zero, with: .color(.secondary.opacity(0.25)), lineWidth: 1)

            if let spectrumDB, spectrumDB.count > 1 {
                var spectrum = Path()
                let step = Double(spectrumDB.count - 1)
                for (index, dB) in spectrumDB.enumerated() {
                    let frequency = pow(10, log10(20) + log10(1000) * Double(index) / step)
                    let p = point(frequency: frequency, dB: dB)
                    if index == 0 { spectrum.move(to: p) } else { spectrum.addLine(to: p) }
                }
                spectrum.addLine(to: CGPoint(x: size.width, y: size.height))
                spectrum.addLine(to: CGPoint(x: 0, y: size.height))
                spectrum.closeSubpath()
                context.fill(spectrum, with: .color(.accentColor.opacity(0.12)))
            }

            var path = Path()
            for (index, frequency) in frequencies.enumerated() {
                let p = point(frequency: frequency, dB: response[index])
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            context.stroke(path, with: .color(.accentColor), lineWidth: 2)

            for band in bands where band.isEnabled {
                let p = point(frequency: band.frequency, dB: band.gainDB)
                let selected = band.id == selectedBandID
                let radius: CGFloat = selected ? 6 : 4
                let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(selected ? .accentColor : .secondary))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: bands)
    }

    private var bandPicker: some View {
        Picker("Band", selection: $selectedBandID) {
            ForEach(bands) { band in
                Text("\(band.type.displayName) \(band.frequency >= 1_000 ? String(format: "%.1f kHz", band.frequency / 1_000) : String(format: "%.0f Hz", band.frequency))")
                    .tag(Optional(band.id))
            }
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder
    private var bandControls: some View {
        if let index = bands.firstIndex(where: { $0.id == selectedBandID }) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Type", selection: $bands[index].type) {
                    ForEach(AEEQBand.FilterType.allCases, id: \.self) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                LabeledSlider(
                    title: "Frequency",
                    value: Binding(
                        get: { bands[index].frequency },
                        set: { bands[index].frequency = $0 }
                    ),
                    range: 20...20_000
                )
                LabeledSlider(
                    title: "Gain",
                    value: Binding(
                        get: { bands[index].gainDB },
                        set: { bands[index].gainDB = $0 }
                    ),
                    range: -18...18
                )
                LabeledSlider(
                    title: "Q",
                    value: Binding(
                        get: { bands[index].q },
                        set: { bands[index].q = $0 }
                    ),
                    range: 0.1...12
                )
                Toggle("Enabled", isOn: $bands[index].isEnabled)
                Toggle("Dynamic", isOn: $bands[index].isDynamic)
            }
        }
    }

    private func addBand() {
        guard bands.count < 32 else { return }
        let frequencies: [Double] = [60, 120, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
        let frequency = frequencies[bands.count % frequencies.count]
        let band = AEEQBand(type: .peaking, frequency: frequency, gainDB: 0, q: 1)
        bands.append(band)
        selectedBandID = band.id
    }
}
