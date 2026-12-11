import MusicIntelligenceKit
import SwiftUI

/// Local-only personalisation controls. Every switch writes a local policy; no
/// behavioural data is visible here or anywhere else outside the device.
struct IntelligencePrivacyView: View {
    @StateObject private var runtime = MusicIntelligenceRuntime.shared
    @State private var policy = MusicIntelligenceRuntime.shared.loadPolicy()
    @State private var confirmClearAll = false

    private static let retentionOptions = [30, 90, 180, 365]

    var body: some View {
        Form {
            Section {
                Toggle("Personalise on this device", isOn: $policy.isPersonalizationEnabled)
                Toggle("Pause learning", isOn: $policy.isLearningPaused)
                Toggle("Private listening session", isOn: $policy.isPrivateSession)
            } header: {
                Text("Personalisation")
            } footer: {
                Text("Listenify learns from what you play, search and save. The learning stays on this device and is never sent to a server, an analytics service or the developer.")
            }

            Section {
                Toggle("Keep search text", isOn: $policy.recordSearchQueries)
            } header: {
                Text("Search")
            } footer: {
                Text("Turn this off to stop storing the words you type. Ranking still learns from what you pick, not from the text.")
            }

            Section("Retention") {
                Picker("Keep activity for", selection: $policy.retentionDays) {
                    ForEach(Self.retentionOptions, id: \.self) { days in
                        Text(days == 365 ? "1 year" : "\(days) days").tag(days)
                    }
                }
                LabeledContent("Stored events", value: "\(runtime.status?.eventCount ?? 0)")
                LabeledContent("Storage", value: storageText)
            }

            Section {
                if runtime.learnedPreferences.isEmpty {
                    Text("Nothing learned yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(runtime.learnedPreferences.prefix(20), id: \.key) { entry in
                        HStack(spacing: AppSpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(displayName(entry.key))
                                    .font(.subheadline)
                                Text("\(Int(entry.value * 100))% · confidence \(Int(entry.confidence * 100))%")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                runtime.forget(entry.key)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(displayName(entry.key))")
                        }
                    }
                }
            } header: {
                Text("What Listenify learned")
            } footer: {
                Text("These are the local preference values. Removing one takes it out of ranking immediately.")
            }

            Section("Clear data") {
                Button("Clear search intelligence") { runtime.clear(.search); runtime.refreshStatus() }
                Button("Clear recommendation intelligence") { runtime.clear(.recommendations); runtime.refreshStatus() }
                Button("Clear DJ intelligence") { runtime.clear(.dj); runtime.refreshStatus() }
                Button("Clear all intelligence", role: .destructive) { confirmClearAll = true }
            }

            Section {
                LabeledContent("Ranking", value: runtime.status?.isRunning == true ? "On device" : "Off")
                LabeledContent("Learned dimensions", value: "\(runtime.status?.preferenceDimensions ?? 0)")
                LabeledContent("Model updates", value: "\(runtime.status?.modelUpdates ?? 0)")
                LabeledContent("Taste model updates", value: "\(runtime.status?.tasteUpdates ?? 0)")
                LabeledContent("Learned facets", value: "\(runtime.status?.profileFacets ?? 0)")
                LabeledContent("Sequence links", value: "\(runtime.status?.sequenceEdges ?? 0)")
                if let drift = runtime.status?.drift, drift > 0 {
                    LabeledContent("Preference drift", value: String(format: "%.2f", drift))
                }
            } header: {
                Text("Status")
            } footer: {
                Text("Listenify stores this data in Application Support, excludes it from backups and encrypts the learned model with a device-only key.")
            }
        }
        .navigationTitle("Music Intelligence")
        .navigationBarTitleDisplayMode(.inline)
        .task { runtime.refreshStatus() }
        .onChange(of: policy) { _, newValue in
            runtime.updatePolicy(newValue)
        }
        .confirmationDialog(
            "Delete all learned intelligence?",
            isPresented: $confirmClearAll,
            titleVisibility: .visible
        ) {
            Button("Delete everything", role: .destructive) {
                runtime.clear(.all)
                runtime.refreshStatus()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes raw activity, learned preferences, the relationship graph and caches. Nothing is rebuilt from retained records.")
        }
    }

    private var storageText: String {
        let bytes = runtime.status?.storageBytes ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func displayName(_ key: String) -> String {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return key }
        let value = parts[1].replacingOccurrences(of: "-", with: " ").capitalized
        switch parts[0] {
        case "artist": return "Artist · \(value)"
        case "song": return "Song · \(value)"
        case "genre": return "Genre · \(value)"
        case "album": return "Album · \(value)"
        default: return key
        }
    }
}
