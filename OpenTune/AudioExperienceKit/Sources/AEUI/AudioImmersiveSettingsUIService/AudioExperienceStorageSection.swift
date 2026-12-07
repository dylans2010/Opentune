import SwiftUI
import AudioExperienceKit

struct AudioExperienceStorageSection: View {
    @ObservedObject var model: AudioExperienceSettingsModel

    var body: some View {
        Section {
            StorageBreakdownChartView(report: model.storageReport)

            ByteQuotaSlider(
                title: "Total Cache Quota",
                bytes: $model.configuration.storage.cacheQuotaBytes,
                rangeGB: 1...128
            )
            ByteQuotaSlider(
                title: "Analysis Quota",
                bytes: $model.configuration.storage.analysisQuotaBytes,
                rangeGB: 0.5...32
            )
            Toggle("Keep Native Containers", isOn: $model.configuration.storage.keepNativeContainers)

            Button(role: .destructive) {
                model.onClearAnalysisCache?()
            } label: {
                Label("Clear Disposable Analysis Cache", systemImage: "trash")
            }
            .disabled(model.onClearAnalysisCache == nil)

            Text(
                "Clearing removes derived analysis and estimated stems only. Your original recordings, downloads "
                    + "and exported containers are never touched."
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        } header: {
            Text("Storage")
        }
    }
}
