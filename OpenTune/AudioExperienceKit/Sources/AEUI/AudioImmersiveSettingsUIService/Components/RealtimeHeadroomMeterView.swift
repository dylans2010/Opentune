import SwiftUI
import AudioExperienceKit

/// Live render-budget, underrun and quality-shedding meter.
///
/// With no telemetry the view says it is idle instead of drawing invented numbers.
public struct RealtimeHeadroomMeterView: View {
    private let telemetry: AERealtimeTelemetry?

    public init(telemetry: AERealtimeTelemetry?) {
        self.telemetry = telemetry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Render Budget")
                    .font(.footnote.weight(.semibold))
                Spacer()
                if let telemetry {
                    Text("\(Int((telemetry.cpuFraction * 100).rounded()))%")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(color(for: telemetry.cpuFraction))
                } else {
                    Text("Idle")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    if let telemetry {
                        Capsule()
                            .fill(color(for: telemetry.peakFraction))
                            .frame(width: max(2, proxy.size.width * min(max(telemetry.peakFraction, 0), 1)))
                    }
                }
            }
            .frame(height: 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)

            if let telemetry {
                HStack(spacing: 14) {
                    metric("Quantum", String(format: "%.1f ms", telemetry.budgetMicroseconds / 1_000))
                    metric("Underruns", "\(telemetry.underrunCount)")
                    metric("Shed Level", "\(telemetry.qualityShedLevel)")
                }
            }
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.caption, design: .monospaced))
        }
    }

    private func color(for fraction: Double) -> Color {
        if fraction >= 0.7 { return .red }
        if fraction >= 0.4 { return .orange }
        return .green
    }

    private var accessibilityText: String {
        guard let telemetry else { return "No active playback telemetry." }
        return "Render budget \("\(Int((telemetry.peakFraction * 100).rounded())) percent"), "
            + "\(telemetry.underrunCount) underruns."
    }
}
