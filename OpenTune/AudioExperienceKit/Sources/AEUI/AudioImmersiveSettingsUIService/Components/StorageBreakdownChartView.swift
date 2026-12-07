import SwiftUI
import AudioExperienceKit

#if canImport(Charts)
import Charts
#endif

/// Storage usage for each derived class, clearly separated from protected assets.
public struct StorageBreakdownChartView: View {
    private let report: AEStorageReport?

    public init(report: AEStorageReport?) {
        self.report = report
    }

    private struct Slice: Identifiable, Hashable {
        let id: String
        let label: String
        let bytes: Int64
        let isProtected: Bool
    }

    private var slices: [Slice] {
        guard let report else { return [] }
        return [
            Slice(id: "analysis", label: "Analysis", bytes: report.analysisBytes, isProtected: false),
            Slice(id: "profiles", label: "Profiles", bytes: report.profileBytes, isProtected: false),
            Slice(id: "waveforms", label: "Waveforms", bytes: report.waveformBytes, isProtected: false),
            Slice(id: "stems", label: "Estimated Stems", bytes: report.stemBytes, isProtected: false),
            Slice(id: "containers", label: "Containers", bytes: report.containerBytes, isProtected: true),
            Slice(id: "models", label: "Models", bytes: report.modelBytes, isProtected: false),
            Slice(id: "range", label: "Stream Cache", bytes: report.rangeCacheBytes, isProtected: false),
        ]
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let report {
                #if canImport(Charts)
                Chart(slices) { slice in
                    BarMark(
                        x: .value("Bytes", slice.bytes),
                        y: .value("Class", slice.label)
                    )
                    .foregroundStyle(slice.isProtected ? Color.green : Color.accentColor)
                }
                .chartXAxis(.hidden)
                .frame(height: 150)
                .accessibilityLabel("Storage breakdown chart")
                #endif

                ForEach(slices) { slice in
                    HStack {
                        Text(slice.label)
                            .font(.caption)
                        if slice.isProtected {
                            Text("Protected")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.green.opacity(0.15), in: Capsule())
                        }
                        Spacer()
                        Text(Self.format(slice.bytes))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                LabeledContent("Total", value: Self.format(report.totalBytes))
                    .font(.caption)
            } else {
                Text("Storage usage is measured once the engine is running.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: max(0, bytes))
    }
}
