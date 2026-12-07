import SwiftUI
import AudioExperienceKit

/// Node-by-node view of the active signal path.
public struct SignalPathChainView: View {
    private let report: AESignalPathReport

    public init(report: AESignalPathReport) {
        self.report = report
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(report.fidelity.displayName, systemImage: fidelitySymbol)
                    .font(.footnote.weight(.semibold))
                Spacer()
                Text("\(report.outputSampleRate > 0 ? "\(Int(report.outputSampleRate)) Hz" : "Unknown rate")")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            ForEach(report.nodes) { node in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: symbol(for: node.role))
                        .frame(width: 18)
                        .foregroundStyle(node.isBypassed ? .secondary : .primary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(node.title)
                            .font(.caption.weight(.medium))
                            .strikethrough(node.isBypassed)
                        Text(node.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if !node.isBypassed, node.latencyFrames > 0 || node.gainDB != 0 {
                            Text(
                                "\(AEAccessibility.latencyDescription(frames: node.latencyFrames, sampleRate: report.outputSampleRate))"
                                    + (node.gainDB == 0 ? "" : String(format: " · %+.1f dB", node.gainDB))
                            )
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 0)
                    if node.isBypassed {
                        Text("Bypassed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !report.limitations.isEmpty {
                Divider()
                ForEach(report.limitations, id: \.self) { limitation in
                    Label(limitation, systemImage: "exclamationmark.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var fidelitySymbol: String {
        switch report.fidelity {
        case .bitPerfectHardwarePath, .bitPerfectDecoding: "checkmark.seal"
        case .unprocessedApplicationOutput: "arrow.right.circle"
        case .enhancedAudioExperience: "waveform.path.ecg"
        }
    }

    private func symbol(for role: AESignalPathNode.Role) -> String {
        switch role {
        case .source: "opticaldisc"
        case .integrity: "checkmark.shield"
        case .decoder: "square.stack.3d.down.right"
        case .analysis: "waveform.badge.magnifyingglass"
        case .processing: "slider.horizontal.3"
        case .spatial: "person.wave.2"
        case .resampling: "arrow.triangle.2.circlepath"
        case .dithering: "dottedline"
        case .volume: "speaker.wave.2"
        case .transport: "antenna.radiowaves.left.and.right"
        case .hardware: "hifispeaker"
        }
    }
}
