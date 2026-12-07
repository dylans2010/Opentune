import SwiftUI
import AudioExperienceKit

/// The sheet opened by tapping **OpenTunes Optimized**.
///
/// Everything shown here is either measured or explicitly reported as unknown/unavailable.
public struct AESignalPathSheet: View {
    private let report: AESignalPathReport
    private let provenance: AESourceProvenance?
    private let immersiveProvenance: AEImmersiveProvenance
    private let stemOrigin: AEStemOrigin
    private let analysisSummary: String?

    @Environment(\.dismiss) private var dismiss

    public init(
        report: AESignalPathReport,
        provenance: AESourceProvenance? = nil,
        immersiveProvenance: AEImmersiveProvenance = .originalStereo,
        stemOrigin: AEStemOrigin = .unavailable,
        analysisSummary: String? = nil
    ) {
        self.report = report
        self.provenance = provenance ?? report.source
        self.immersiveProvenance = immersiveProvenance
        self.stemOrigin = stemOrigin
        self.analysisSummary = analysisSummary
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    summary
                    SignalPathChainView(report: report)
                    details
                    limitations
                }
                .padding(20)
            }
            .navigationTitle("Signal Path")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                Text(AESupportedLabelGate.text)
                    .font(.headline)
            }
            .foregroundStyle(.tint)
            Text(report.fidelity.displayName)
                .font(.subheadline.weight(.medium))
            Text(report.chainDescription)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aeGlassSurface(cornerRadius: 16)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Decoder", report.decoderName)
            if let provenance {
                row("Source", provenance.summary)
                row("Provenance", provenance.qualityTier.displayName)
                row("Lossy origin", provenance.isLossyOrigin ? "Yes" : "No")
                row("Native container", provenance.isNativeContainer ? "Yes" : "No")
                if !provenance.sourceDigest.isEmpty {
                    row("Content digest", String(provenance.sourceDigest.prefix(16)) + "…")
                }
                if !provenance.notes.isEmpty {
                    ForEach(provenance.notes, id: \.self) { note in
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            row("Immersive", immersiveProvenance.displayName)
            row("Stems", stemOrigin.displayName)
            if let analysisSummary {
                row("Analysis", analysisSummary)
            }
            row("Output rate", report.outputSampleRate > 0 ? "\(Int(report.outputSampleRate)) Hz" : "Unknown")
            if let hardwareRoute = report.hardwareRoute {
                row("Output", hardwareRoute)
            }
            row(
                "Added latency",
                AEAccessibility.latencyDescription(
                    frames: report.totalLatencyFrames,
                    sampleRate: report.outputSampleRate
                )
            )
        }
        .font(.caption)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
        }
    }

    private var limitations: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Limitations")
                .font(.footnote.weight(.semibold))
            if report.limitations.isEmpty {
                Text("No limitations reported for this session.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(report.limitations, id: \.self) { limitation in
                    Label(limitation, systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
