import SwiftUI
import UIKit

struct SiriAppToolDetailView: View {
    let action: SiriActionDescriptor

    @State private var copiedPhrase: String?
    @State private var previewResult: String?
    @State private var previewRunning = false

    private var experiences: [SiriSystemExperience] { SiriActionRegistry.experiences(for: action) }
    private var missing: [SiriFeatureRequirement] { SiriCapabilityManager.missingFeatures(for: action) }

    var body: some View {
        List {
            headerSection
            phrasesSection
            parametersSection
            if !action.contentTypes.isEmpty {
                Section("Works With") {
                    ForEach(Array(action.contentTypes.enumerated()), id: \.offset) { _, type in
                        Text(type)
                    }
                }
            }
            behaviourSection
            if !action.features.isEmpty { featuresSection }
            experiencesSection
            compatibilitySection
            if action.preview != nil { previewSection }
            activitySection
        }
        .navigationTitle(Text(action.title))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var headerSection: some View {
        Section {
            HStack(alignment: .top, spacing: AppSpacing.md) {
                Image(systemName: action.symbol)
                    .font(.title2)
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(action.title)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                    Text(action.summary)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            if !SiriCapabilityManager.isAvailable(action) {
                Label(unavailableText, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var unavailableText: String {
        if !SiriCapabilityManager.isIntegrationEnabled { return String(localized: "Siri integration is turned off in this build.") }
        if !action.isAvailableOnThisOS { return String(localized: "Requires iOS \(action.minimumOS) or later.") }
        let names = missing.map { String(localized: $0.name) }.formatted(.list(type: .and))
        return String(localized: "\(names) isn't available in this build.")
    }

    private var phrasesSection: some View {
        Section {
            ForEach(Array(action.examples.enumerated()), id: \.offset) { _, example in
                let phrase = String(localized: example)
                Button {
                    UIPasteboard.general.string = phrase
                    copiedPhrase = phrase
                    Haptics.selection()
                } label: {
                    HStack {
                        Text("“\(phrase)”")
                            .foregroundStyle(AppTheme.primaryText)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: AppSpacing.sm)
                        Image(systemName: copiedPhrase == phrase ? "checkmark" : "doc.on.doc")
                            .foregroundStyle(copiedPhrase == phrase ? AppTheme.accent : AppTheme.subtle)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .accessibilityLabel(Text(phrase))
                .accessibilityHint(Text("Copies this phrase"))
            }
        } header: {
            Text("Things to Say")
        } footer: {
            Text(phraseFooter)
        }
    }

    private var phraseFooter: LocalizedStringKey {
        if experiences.contains(.appShortcut) {
            return "Tap a phrase to copy it. This action has an App Shortcut, so its shortcut phrases work as soon as Listenify is installed. Siri decides how it understands other wording."
        }
        if experiences.contains(.siriTool) || experiences.contains(.appleSchema) {
            return "Tap a phrase to copy it. These are examples: Siri chooses actions from what you say, so naming Listenify helps. Results can vary."
        }
        return "Tap a phrase to copy it. This action is available in the Shortcuts app; add it to a shortcut to run it by voice with your own phrase."
    }

    @ViewBuilder
    private var parametersSection: some View {
        let required = action.parameters.filter(\.isRequired)
        let optional = action.parameters.filter { !$0.isRequired }
        if !required.isEmpty {
            Section("Needs") {
                ForEach(required) { parameterRow($0) }
            }
        }
        if !optional.isEmpty {
            Section("Optional") {
                ForEach(optional) { parameterRow($0) }
            }
        }
    }

    private func parameterRow(_ parameter: SiriActionParameter) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(parameter.name)
                .foregroundStyle(AppTheme.primaryText)
            Text(parameter.detail)
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
        }
        .accessibilityElement(children: .combine)
    }

    private var behaviourSection: some View {
        Section("How It Runs") {
            LabeledContent("Opens Listenify") {
                Text(action.execution == .foreground ? "Yes" : "No, runs in the background")
            }
            LabeledContent("Asks before acting") {
                Text(action.requiresConfirmation ? "Yes" : "No")
            }
            LabeledContent("Listenify account") {
                Text(action.requiresAccount ? "Sign-in required" : "Not needed")
            }
        }
    }

    private var featuresSection: some View {
        Section("Depends On") {
            ForEach(action.features) { feature in
                LabeledContent {
                    Text(FeatureFlags.isEnabled(feature.flag) ? "Available" : "Not available")
                        .foregroundStyle(FeatureFlags.isEnabled(feature.flag) ? AppTheme.subtle : .orange)
                } label: {
                    Text(feature.name)
                }
            }
        }
    }

    private var experiencesSection: some View {
        Section {
            ForEach(experiences) { experience in
                Label { Text(experience.title) } icon: { Image(systemName: experience.symbol) }
            }
        } header: {
            Text("Where It Works")
        } footer: {
            Text("This is where iOS can offer the action. Whether Siri uses it for a particular request is decided by iOS, not by Listenify.")
        }
    }

    private var compatibilitySection: some View {
        Section("Compatibility") {
            LabeledContent("Requires", value: "iOS \(action.minimumOS)")
            if let schema = action.schema {
                LabeledContent("Apple schema", value: schema)
            }
            LabeledContent("Identifier") {
                Text(action.id)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
        }
    }

    private var previewSection: some View {
        Section {
            Button {
                guard let preview = action.preview else { return }
                previewRunning = true
                Task {
                    previewResult = await SiriActionPreviewRunner.run(preview)
                    previewRunning = false
                }
            } label: {
                HStack {
                    Label { Text(action.preview?.title ?? "Try it") } icon: { Image(systemName: "play.circle") }
                    if previewRunning {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(previewRunning || !SiriCapabilityManager.isAvailable(action))
            if let previewResult {
                Text(previewResult)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.primaryText)
                    .textSelection(.enabled)
            }
        } header: {
            Text("Try in Listenify")
        } footer: {
            Text("This runs the same code inside Listenify and shows its answer. It is not a Siri request and doesn't show how Siri would respond.")
        }
    }

    @ViewBuilder
    private var activitySection: some View {
        if let record = SiriDiagnosticsManager.shared.lastRecord(for: action.id) {
            Section("Last Run") {
                LabeledContent("When", value: record.date.formatted(.relative(presentation: .named)))
                LabeledContent("Result") {
                    Text(record.outcome == .succeeded ? "Succeeded" : "Didn't finish")
                }
                LabeledContent("Duration", value: "\(record.durationMs) ms")
            }
        }
    }
}

/// Runs the safe, read-only previews offered in the directory. Each one calls the manager method its
/// intent calls. Nothing here goes through Siri.
@MainActor
enum SiriActionPreviewRunner {
    static func run(_ preview: SiriActionPreview) async -> String {
        guard let manager = SiriManager.current else { return String(localized: "Listenify is still starting.") }
        switch preview {
        case .nowPlayingStatus: return manager.playbackDescription()
        case .sleepTimerStatus: return manager.sleepTimerDescription()
        default: break
        }
        guard #available(iOS 27.3, *) else { return String(localized: "Requires iOS 27.3 or later.") }
        do {
            switch preview {
            case .nowPlayingStatus, .sleepTimerStatus: return ""
            case .audioStatus: return manager.audioStatus()
            case .featureStatus: return manager.featureStatus()
            case .downloadStatus:
                let status = await manager.downloadStatus()
                return String(localized: "\(status.downloadedCount) downloaded · \(status.activeCount) active · \(status.queuedCount) queued · \(status.pausedCount) paused · \(status.failedCount) failed · \(status.storageMegabytes) MB")
            case .libraryStatistics:
                let stats = manager.libraryStatistics()
                return String(localized: "\(stats.songs) songs · \(stats.liked) liked · \(stats.playlists) playlists · \(stats.albums) albums · \(stats.artists) artists · \(stats.downloads) downloads")
            case .listeningThisMonth:
                let summary = try await manager.statisticsSummary(.thisMonth).entity
                guard summary.plays > 0 else { return String(localized: "No listening recorded this month.") }
                return String(localized: "\(summary.listeningMinutes) minutes · \(summary.plays) plays · top artist: \(summary.topArtist ?? "—")")
            case .shuffleStatus:
                return String(localized: ListenifyShuffleSetting.caseDisplayRepresentations[manager.shuffleSetting]?.title ?? "Off")
            case .djStatus: return manager.djStatus
            case .lyricsAvailability: return try manager.lyricsAvailability()
            }
        } catch let error as SiriError {
            return String(localized: error.localizedStringResource)
        } catch {
            return error.localizedDescription
        }
    }
}
