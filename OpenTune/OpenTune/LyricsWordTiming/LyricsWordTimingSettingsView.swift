import OpenTuneCore
import SwiftUI

struct LyricsWordTimingSettingsView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    @ObservedObject private var timing = LyricsWordTimingEngine.shared

    @State private var confirmClearCache = false
    @State private var isReanalyzing = false
    @State private var isLoadingEditor = false
    @State private var editorRecord: LWTTimingRecord?

    var body: some View {
        Form {
            synchronizationSection
            preparationSection
            currentSongSection
            preparedSongsSection
            storageSection
        }
        .navigationTitle("Word Timing")
        .navigationBarTitleDisplayMode(.inline)
        .task { await timing.refreshCacheMetrics() }
        .onChange(of: timing.settings.prepareDownloadedSongs) {
            guard timing.settings.prepareDownloadedSongs else { return }
            timing.prepareDownloadedMusic(library: library)
        }
        .sheet(isPresented: Binding(
            get: { editorRecord != nil },
            set: { if !$0 { editorRecord = nil } }
        )) {
            if let editorRecord {
                LyricsTimingEditorView(record: editorRecord) { corrected in
                    try? await timing.saveManualCorrection(corrected)
                    await player.reloadWordTimingFromCache()
                }
            }
        }
        .confirmationDialog("Clear generated word timing?", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("Clear Generated Timing", role: .destructive) {
                Task { await timing.clearGeneratedTimingCache() }
            }
        } message: {
            Text("Provider lyrics and line timing are not removed. Listenify will regenerate timing only when needed.")
        }
    }

    private var synchronizationSection: some View {
        Section {
            Toggle("Enhanced word synchronization", isOn: $timing.settings.enhancedSynchronization)
            Toggle("Generate missing word timing", isOn: $timing.settings.automaticallyGenerateMissing)
                .disabled(!timing.settings.enhancedSynchronization)
            Toggle("Repair invalid timing", isOn: $timing.settings.automaticallyRepairInvalidTiming)
            Toggle("Advanced vocal analysis", isOn: $timing.settings.advancedVocalAnalysis)

            Picker("Analysis quality", selection: $timing.settings.quality) {
                ForEach(LWTPreparationQuality.allCases) { quality in
                    Text(quality.displayName).tag(quality)
                }
            }
            .disabled(!timing.settings.enhancedSynchronization)
        } header: {
            Text("Synchronization")
        } footer: {
            Text("Generated timing is measured from accessible local audio. It is used only after validation; provider timing and line synchronization remain fallbacks.")
        }
    }

    private var preparationSection: some View {
        Section {
            Toggle("Prepare upcoming songs", isOn: $timing.settings.prepareUpcomingSongs)
            Toggle("Prepare downloaded music", isOn: $timing.settings.prepareDownloadedSongs)
            Toggle("Prioritize frequently played", isOn: $timing.settings.prepareFrequentlyPlayed)
            Toggle("Include eligible library", isOn: $timing.settings.prepareEligibleLibrary)
            Toggle("Prepare only while charging", isOn: $timing.settings.prepareWhileCharging)
            Toggle("Pause in Low Power Mode", isOn: $timing.settings.pauseInLowPowerMode)

            Picker("Preparation priority", selection: $timing.settings.priority) {
                ForEach(LWTPreparationPriority.allCases) { priority in
                    Text(priority.displayName).tag(priority)
                }
            }

            Button {
                Haptics.selection()
                timing.prepareDownloadedMusic(library: library)
            } label: {
                Label("Prepare Downloaded Music Now", systemImage: "arrow.down.circle")
            }
            .disabled(!timing.settings.enhancedSynchronization)

            Button {
                Haptics.selection()
                timing.prepareFrequentlyPlayed(library: library)
            } label: {
                Label("Prepare Frequently Played Now", systemImage: "star.circle")
            }
            .disabled(!timing.settings.enhancedSynchronization)

            Button {
                Haptics.selection()
                timing.prepareDownloadedMusic(library: library, limit: 80)
            } label: {
                Label("Prepare Eligible Library Now", systemImage: "music.note.house")
            }
            .disabled(!timing.settings.enhancedSynchronization)

            if timing.activePreparationCount > 0 {
                Button(role: .cancel) {
                    timing.cancelPreparation()
                } label: {
                    Label("Stop Preparation", systemImage: "stop.circle")
                }
            }
        } header: {
            Text("Preparation")
        } footer: {
            Text("Only downloaded or imported audio can be analyzed. Streaming-only songs keep the best synchronization already available.")
        }
    }

    @ViewBuilder
    private var currentSongSection: some View {
        Section("Current Song") {
            if let song = player.current {
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.title)
                        .font(.headline)
                    Text(song.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let status = timing.status(for: song.videoId) {
                    statusRows(status)
                } else {
                    Label("No word timing analysis has run for this song.", systemImage: "waveform.badge.magnifyingglass")
                        .foregroundStyle(.secondary)
                }

                Button {
                    Haptics.selection()
                    isReanalyzing = true
                    Task {
                        await player.reanalyzeCurrentWordTiming()
                        isReanalyzing = false
                    }
                } label: {
                    Label(isReanalyzing ? "Analyzing…" : "Reanalyze Song", systemImage: "arrow.clockwise.waveform")
                }
                .disabled(isReanalyzing || library.offline(song.videoId) == nil || !timing.settings.enhancedSynchronization)

                Button {
                    Haptics.selection()
                    isLoadingEditor = true
                    Task {
                        if let lyrics = player.rawLyrics {
                            editorRecord = await timing.editableRecord(
                                for: song,
                                lyrics: lyrics,
                                audioURL: library.offline(song.videoId)?.url,
                                durationMs: Int64(player.duration * 1000)
                            )
                        }
                        isLoadingEditor = false
                    }
                } label: {
                    Label(isLoadingEditor ? "Loading Editor…" : "Open Timing Editor", systemImage: "slider.horizontal.below.rectangle")
                }
                .disabled(isLoadingEditor || library.offline(song.videoId) == nil)

                if library.offline(song.videoId) == nil {
                    Text("Download or import this song to generate word timing from its audio.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Play a song to inspect or regenerate its timing.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var preparedSongsSection: some View {
        let statuses = timing.statusByRecordingID
            .filter { $0.value.confidence != nil || $0.value.phase == .providerTiming }
            .sorted { $0.value.updatedAt > $1.value.updatedAt }
        Section("Timing Results") {
            if statuses.isEmpty {
                Text("No validated timing results yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(statuses.prefix(12)), id: \.key) { recordingID, status in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(statusTitle(status))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            if let confidence = status.confidence {
                                Text("\(Int((confidence * 100).rounded()))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(confidence >= 0.75 ? .green : confidence >= 0.5 ? .orange : .red)
                            }
                        }
                        Text(recordingID)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                        Text(status.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            }

            let summary = timing.lastPreparationSummary
            if summary.eligible > 0 {
                Text("Last preparation: \(summary.prepared) generated, \(summary.alreadyReady) already ready, \(summary.pending) deferred, \(summary.unsupported) unsupported, \(summary.failed) failed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var storageSection: some View {
        Section {
            LabeledContent("Timing files") {
                Text("\(timing.cacheMetrics.entryCount)")
                    .monospacedDigit()
            }
            LabeledContent("Storage used") {
                Text(timing.storageUsageText())
                    .monospacedDigit()
            }
            LabeledContent("Validated") {
                Text("\(timing.cacheMetrics.validatedCount)")
                    .monospacedDigit()
            }
            LabeledContent("Estimated") {
                Text("\(timing.cacheMetrics.estimatedCount)")
                    .monospacedDigit()
            }
            LabeledContent("Corrected") {
                Text("\(timing.cacheMetrics.correctedCount)")
                    .monospacedDigit()
            }

            Button(role: .destructive) {
                confirmClearCache = true
            } label: {
                Label("Clear Generated Timing Cache", systemImage: "trash")
            }
        } header: {
            Text("Timing Cache")
        } footer: {
            Text("Timing files are recording-specific and are rejected automatically when lyrics or audio no longer match.")
        }
    }

    @ViewBuilder
    private func statusRows(_ status: LWTTrackStatus) -> some View {
        LabeledContent("Mode") {
            Text(statusTitle(status))
        }
        if let source = status.source {
            LabeledContent("Source") {
                Text(sourceTitle(source))
            }
        }
        if let granularity = status.granularity {
            LabeledContent("Granularity") {
                Text(granularity.rawValue.capitalized)
            }
        }
        if let confidence = status.confidence {
            LabeledContent("Confidence") {
                Text("\(Int((confidence * 100).rounded()))%")
                    .monospacedDigit()
            }
        }
        if let coverage = status.acousticCoverage {
            LabeledContent("Measured words") {
                Text("\(Int((coverage * 100).rounded()))%")
                    .monospacedDigit()
            }
        }
        if let validation = status.validationStatus {
            LabeledContent("Validation") {
                Text(validation.rawValue.capitalized)
            }
        }
        if !status.detail.isEmpty {
            Text(status.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func statusTitle(_ status: LWTTrackStatus) -> String {
        switch status.phase {
        case .providerTiming: return "Provider Word Timing"
        case .cachedTiming:
            return status.validationStatus == .estimated ? "Estimated Local Timing" : "Validated Local Timing"
        case .generatedTiming:
            return status.validationStatus == .estimated ? "Estimated On-Device Timing" : "Generated On Device"
        case .analyzing: return "Analyzing"
        case .missingAudio: return "Local Audio Needed"
        case .missingLyrics: return "Lyrics Missing"
        case .deferred: return "Deferred"
        case .unsupported: return "Unsupported"
        case .failed: return "Unavailable"
        }
    }

    private func sourceTitle(_ source: LWTTimingSource) -> String {
        switch source {
        case .provider: return "Lyrics Provider"
        case .generatedOnDevice: return "On-Device Analysis"
        case .manual: return "Manually Corrected"
        case .unknown: return "Unknown"
        }
    }
}
