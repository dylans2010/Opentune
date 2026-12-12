import OpenTuneCore
import SwiftUI

/// Settings → General → Background Tasks: what Listenify schedules while the app is
/// away and when each piece runs. The master switch lives in General; this page is
/// the breakdown.
struct BackgroundTasksSettingsView: View {
    @AppStorage(BackgroundTaskPolicy.enabledKey) private var backgroundTasks = true

    var body: some View {
        Form {
            Section {
                Toggle("Allow Background Tasks", isOn: $backgroundTasks)
            } footer: {
                Text("Off means none of the work below is scheduled or run — even a task iOS already queued exits immediately. Low Power Mode, a hot device, memory pressure and a constrained network can also defer individual jobs.")
            }

            Section("Scheduled Work") {
                ForEach(BackgroundTaskManager.dedicatedTasks) { info in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.title)
                            .font(.body.weight(.medium))
                        Text(info.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 0) {
                            Text("When: ")
                            Text(info.cadence)
                        }
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Inside the Maintenance Pass") {
                ForEach(BackgroundTaskManager.maintenanceJobs) { info in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.title)
                            .font(.body.weight(.medium))
                        Text(info.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 0) {
                            Text("When: ")
                            Text(info.cadence)
                        }
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
            } footer: {
                Text("The maintenance pass bundles these jobs into one scheduled run at most every 4 hours. Everything listed here pauses while “Allow Background Tasks” is off.")
            }
        }
        .navigationTitle("Background Tasks")
        .navigationBarTitleDisplayMode(.inline)
    }
}
