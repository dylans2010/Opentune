import SwiftUI
import AudioExperienceKit

struct AudioExperienceDiagnosticsSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            if let path = model.signalPath {
                SignalPathChainView(report: path)
            } else {
                Text("No active playback session.")
                    .foregroundStyle(.secondary)
            }

            RealtimeHeadroomMeterView(telemetry: model.telemetry)

            Text(model.versionSummary)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)

            DisclosureGroup("Capabilities") {
                ForEach(model.capabilityRows) { row in
                    HStack {
                        Text(row.label)
                        Spacer()
                        Image(systemName: row.isAvailable ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(row.isAvailable ? .green : .secondary)
                    }
                    .font(.caption)
                }
            }

            Button {
                model.exportDiagnostics?()
            } label: {
                Label("Export Privacy-Safe Diagnostics", systemImage: "square.and.arrow.up")
            }
            .disabled(model.exportDiagnostics == nil)

            Text(
                "Diagnostic bundles contain versions, measured telemetry and redacted events. They never contain "
                    + "audio, audiograms or file names by default."
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        } header: {
            Text("Diagnostics")
        }
    }
}
