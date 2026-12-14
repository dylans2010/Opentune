import SwiftUI

struct PerformanceSettingsView: View {
    @State private var snapshot: PerformanceSnapshot?
    @State private var observation: PerformanceObservation?

    var body: some View {
        List {
            if let snapshot {
                statusSection(snapshot)
                conditionsSection(snapshot)
                speedSection(snapshot)
                adaptationsSection(snapshot)
                deviceSection(snapshot)
                sessionSection(snapshot)
                activitySection(snapshot)
            } else {
                Section {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("Performance")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let system = AppPerformanceSystem.shared
            system.cpu.takeSample()
            observation = system.coordinator.observe { _, _ in
                Task { @MainActor in snapshot = await system.snapshot() }
            }
            while !Task.isCancelled {
                snapshot = await system.snapshot()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onDisappear {
            observation?.cancel()
            observation = nil
        }
    }

    @ViewBuilder
    private func statusSection(_ snapshot: PerformanceSnapshot) -> some View {
        let status = Status(snapshot.policy.profile)
        Section {
            HStack(alignment: .top, spacing: AppSpacing.md) {
                Image(systemName: status.symbol)
                    .font(.title)
                    .foregroundStyle(status.tint)
                    .frame(width: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.title)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                    Text(status.detail)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            if snapshot.isSafeStartup {
                Label("Optional features were skipped at launch after several launches ended early.", systemImage: "exclamationmark.shield")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
        } footer: {
            Text("Listenify adjusts background work, animation and caching to what your device reports. Playback always comes first.")
        }
    }

    @ViewBuilder
    private func conditionsSection(_ snapshot: PerformanceSnapshot) -> some View {
        Section {
            LabeledContent("Activity", value: activityName(snapshot.policy.lifecycle))
            LabeledContent("Thermal State") {
                valueText(snapshot.state.thermal == snapshot.reportedThermal
                    ? thermalName(snapshot.state.thermal)
                    : "\(thermalName(snapshot.state.thermal)), recovering")
            }
            LabeledContent("Low Power Mode", value: snapshot.state.isLowPowerMode ? "On" : "Off")
            LabeledContent("Power") { valueText(powerDescription(snapshot.state.battery)) }
            LabeledContent("Network") { valueText(networkDescription(snapshot.state.network)) }
            if let footprint = snapshot.footprintBytes {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Memory in Use") {
                        valueText("\(bytes(Int64(footprint)))")
                    }
                    ProgressView(
                        value: min(Double(footprint), Double(snapshot.memoryBudget.hardLimitBytes)),
                        total: Double(snapshot.memoryBudget.hardLimitBytes)
                    )
                    .tint(footprint >= snapshot.memoryBudget.softLimitBytes ? .orange : AppTheme.accent)
                    .accessibilityHidden(true)
                    Text("Listenify starts releasing cached images above \(bytes(Int64(snapshot.memoryBudget.softLimitBytes))) on this device.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            } else {
                LabeledContent("Memory in Use") { valueText(String(localized: "Unavailable")) }
            }
            LabeledContent("Processor Use") {
                valueText(snapshot.cpuPercent.map { String(format: "%.1f%% of one core", $0) } ?? String(localized: "Not sampled yet"))
            }
        } header: {
            Text("Right Now")
        } footer: {
            Text("Thermal state is the level iOS reports, not a temperature. After the device cools, Listenify restores work one step at a time. Processor use is averaged over the last \(Int(snapshot.cpuSampleInterval)) seconds or so.")
        }
    }

    @ViewBuilder
    private func speedSection(_ snapshot: PerformanceSnapshot) -> some View {
        Section {
            speedRow("App Launch", detail: "Process start to first screen", metric: .coldLaunch, snapshot)
            speedRow("Playback Start", detail: "Tap to sound, most recent song", metric: .playbackStartup, snapshot)
            speedRow("Library Save", detail: "Most recent write", metric: .persistenceWrite, snapshot)
            if let resume = snapshot.metrics[.warmLaunch], resume.count > 0 {
                LabeledContent {
                    valueText(String(format: "%.0f ms", resume.last))
                } label: {
                    rowLabel(String(localized: "Return to App"), detail: String(localized: "Includes the system's opening animation"))
                }
            }
        } header: {
            Text("Speed")
        } footer: {
            Text("Measured on this device since Listenify was last opened. Nothing here is estimated unless it says so, and nothing is sent anywhere.")
        }
    }

    @ViewBuilder
    private func speedRow(_ title: String, detail: String, metric: PerformanceMetric, _ snapshot: PerformanceSnapshot) -> some View {
        let summary = snapshot.metrics[metric]
        LabeledContent {
            if let summary, summary.count > 0 {
                HStack(spacing: 6) {
                    if let rating = Rating(metric: metric, value: summary.last) {
                        Image(systemName: rating.symbol)
                            .foregroundStyle(rating.tint)
                            .accessibilityLabel(rating.label)
                    }
                    valueText(String(format: "%.0f ms", summary.last) + (summary.provenance == .estimated ? " (estimate)" : ""))
                }
            } else {
                valueText(String(localized: "Not measured yet"))
            }
        } label: {
            rowLabel(title, detail: summary.map { $0.count > 1 ? "\(detail) · average \(String(format: "%.0f", $0.mean)) ms over \($0.count)" : detail } ?? detail)
        }
    }

    @ViewBuilder
    private func adaptationsSection(_ snapshot: PerformanceSnapshot) -> some View {
        let policy = snapshot.policy
        Section {
            adaptationRow("Animated Artwork", on: policy.allowsAnimatedArtwork, off: "Showing still artwork")
            adaptationRow("Decorative Animation", on: policy.allowsDecorativeAnimation, off: "Reduced")
            adaptationRow("Recommendations & Indexing", on: policy.intelligenceConcurrency > 0, off: "Waiting")
            adaptationRow("Lyrics Translation in Bulk", on: policy.allowsBulkTranslation, off: "Waiting")
            adaptationRow("Preloading", on: policy.allowsAutomaticPrefetch, off: "Paused")
            adaptationRow("Automatic Downloads", on: policy.allowsAutomaticDownloads, off: "Paused")
            adaptationRow("Cache Maintenance", on: policy.allowsMaintenance, off: "Waiting for a better moment")
            LabeledContent("Downloads at Once") { valueText("\(max(1, policy.downloadConcurrencyCap))") }
            LabeledContent("Artwork Kept in Memory") { valueText("Up to \(bytes(snapshot.cacheBudgets.artworkMemoryBytes))") }
            LabeledContent("Artwork Kept on Disk") { valueText("Up to \(bytes(snapshot.cacheBudgets.artworkDiskBytes))") }
            if snapshot.scheduler.totalRunning + snapshot.scheduler.totalQueued > 0 {
                LabeledContent("Background Tasks") {
                    valueText("\(snapshot.scheduler.totalRunning) running, \(snapshot.scheduler.totalQueued) waiting")
                }
            }
        } header: {
            Text("What Listenify Is Doing")
        } footer: {
            Text("Anything you ask for directly, such as playing a song, translating the current lyrics or starting a download, is never paused by these limits.")
        }
    }

    @ViewBuilder
    private func deviceSection(_ snapshot: PerformanceSnapshot) -> some View {
        let capabilities = snapshot.state.capabilities
        Section("This Device") {
            LabeledContent("Memory") { valueText(bytes(Int64(capabilities.physicalMemoryBytes))) }
            LabeledContent("Processor Cores") { valueText("\(capabilities.processorCount)") }
            LabeledContent("Display") { valueText("Up to \(capabilities.maximumFramesPerSecond) Hz") }
            LabeledContent("Free Storage") {
                valueText(snapshot.availableStorageBytes.map { bytes($0) } ?? String(localized: "Not checked yet"))
            }
            if snapshot.state.storage != .normal {
                Label("Storage is low, so Listenify is keeping smaller caches and has paused automatic downloads.", systemImage: "externaldrive.badge.exclamationmark")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
    }

    @ViewBuilder
    private func sessionSection(_ snapshot: PerformanceSnapshot) -> some View {
        Section {
            LabeledContent("Memory Warnings from iOS") { valueText("\(snapshot.memoryWarnings)") }
            LabeledContent("Times Memory Was Released") { valueText("\(snapshot.memoryReclaims)") }
            LabeledContent("Audio Interruptions") { valueText("\(snapshot.audio.interruptionsBegan)") }
            LabeledContent("Audio Output Changes") { valueText("\(snapshot.audio.routeChanges)") }
            if snapshot.audio.engineRecoveries + snapshot.audio.engineRecoveryFailures + snapshot.audio.mediaServicesResets > 0 {
                LabeledContent("Audio Recoveries") {
                    valueText("\(snapshot.audio.engineRecoveries) recovered, \(snapshot.audio.engineRecoveryFailures) failed")
                }
            }
            LabeledContent("Background Saves") {
                valueText(snapshot.backgroundTasksExpired == 0
                    ? "\(snapshot.backgroundTasksCompleted) completed"
                    : "\(snapshot.backgroundTasksCompleted) completed, \(snapshot.backgroundTasksExpired) cut short")
            }
            let finished = snapshot.startupTasks.filter { $0.outcome == .completed }.count
            if !snapshot.startupTasks.isEmpty {
                LabeledContent("Launch Setup") { valueText("\(finished) of \(snapshot.startupTasks.count) steps finished") }
            }
            LabeledContent("Adjustments Made") { valueText("\(snapshot.policyTransitions)") }
        } header: {
            Text("Since Opening Listenify")
        }
    }

    @ViewBuilder
    private func activitySection(_ snapshot: PerformanceSnapshot) -> some View {
        let recent = Array(snapshot.events.suffix(12).reversed())
        if !recent.isEmpty {
            Section {
                ForEach(Array(recent.enumerated()), id: \.offset) { _, event in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.message)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.primaryText)
                        Text("\(event.category.rawValue.capitalized) · \(event.date.formatted(date: .omitted, time: .standard))")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Recent Activity")
            } footer: {
                Text("A short technical log kept on this device. It never contains songs, searches or account details.")
            }
        }
    }

    private func adaptationRow(_ title: String, on: Bool, off: String) -> some View {
        LabeledContent(title) {
            Text(on ? "On" : off)
                .foregroundStyle(on ? AppTheme.subtle : Color.orange)
        }
    }

    private func rowLabel(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
        }
    }

    private func valueText(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(AppTheme.subtle)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
    }

    private func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .memory)
    }

    private func thermalName(_ level: ThermalLevel) -> String {
        switch level {
        case .nominal: "Normal"
        case .fair: "Slightly Warm"
        case .serious: "Warm"
        case .critical: "Very Warm"
        }
    }

    private func activityName(_ lifecycle: LifecycleCondition) -> String {
        switch lifecycle {
        case .launching: "Opening"
        case .foregroundInteractive: "In Use"
        case .foregroundIdle: "Idle"
        case .foregroundPlayback: "Playing"
        case .backgroundPlayback: "Playing in Background"
        case .backgroundIdle: "In Background"
        }
    }

    private func powerDescription(_ battery: BatteryStatus) -> String {
        let level = battery.level.map { " · about \(Int(($0 * 100).rounded()))%" } ?? ""
        switch battery.charge {
        case .charging: return "Charging" + level
        case .full: return "Fully Charged"
        case .unplugged: return "On Battery" + level
        case .unknown: return "Unknown"
        }
    }

    private func networkDescription(_ network: NetworkConditions) -> String {
        guard network.isOnline else { return "Offline" }
        if network.isConstrained { return "Online · Low Data Mode" }
        if network.isExpensive { return "Online · Metered" }
        return "Online"
    }

    private struct Status {
        let title: String
        let detail: String
        let symbol: String
        let tint: Color

        init(_ profile: ResourceProfile) {
            switch profile {
            case .maximumPerformance:
                title = "Running at Full Speed"
                detail = "Your device is on power and cool, so Listenify is free to prepare music and recommendations ahead of time."
                symbol = "bolt.fill"
                tint = .green
            case .balanced:
                title = "Running Smoothly"
                detail = "Everything is on. Background work is kept small so the app stays responsive."
                symbol = "checkmark.circle.fill"
                tint = .green
            case .energyEfficient:
                title = "Saving Energy"
                detail = "Listenify is doing less in the background to save battery or let your device settle. Playback is unaffected."
                symbol = "leaf.fill"
                tint = .yellow
            case .thermalProtection:
                title = "Easing Off While Your Device Is Warm"
                detail = "Optional work and animated artwork are paused until iOS reports the device has cooled. Playback continues."
                symbol = "thermometer.medium"
                tint = .orange
            case .essentialOperations:
                title = "Essentials Only"
                detail = "Your device is under heavy pressure, so Listenify is running playback and controls only. Everything else resumes on its own."
                symbol = "exclamationmark.triangle.fill"
                tint = .red
            }
        }
    }

    private struct Rating {
        let symbol: String
        let tint: Color
        let label: String

        init?(metric: PerformanceMetric, value: Double) {
            guard let target = PerformanceTargets.target(for: metric) else { return nil }
            if value <= target.target {
                symbol = "checkmark.circle.fill"
                tint = .green
                label = "Fast"
            } else if value <= target.upperBudget {
                symbol = "circle.fill"
                tint = .yellow
                label = "Acceptable"
            } else {
                symbol = "exclamationmark.circle.fill"
                tint = .orange
                label = "Slower than expected"
            }
        }
    }
}
