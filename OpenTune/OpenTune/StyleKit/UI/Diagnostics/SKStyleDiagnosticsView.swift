import SwiftUI

// MARK: - Style diagnostics
//
// Shows what the runtime applied, which production surfaces consume each
// property, and what those surfaces report back. A property is only marked
// verified when the applied value matches the compiled token.

struct SKStyleDiagnosticsView: View {
    @State private var report: SKDiagnosticsReport?
    @State private var showRecoveryConfirm = false
    @State private var recoveryMessage: String?

    var body: some View {
        List {
            if let report {
                runtimeSection(report)
                capabilitiesSection(report)
                coverageSections(report)
                toolsSection(report)
            } else {
                Section {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Style Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .refreshable { reload() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh diagnostics")
            }
        }
        .confirmationDialog(
            "Restore the last known good style?",
            isPresented: $showRecoveryConfirm,
            titleVisibility: .visible
        ) {
            Button("Restore", role: .destructive) {
                let restored = SKRuntimeRecoveryManager.shared.recoverFromLastKnownGood()
                recoveryMessage = restored
                    ? String(localized: "The last known good style is active.")
                    : String(localized: "No last known good style was found.")
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every category goes back to the last style that applied cleanly.")
        }
        .alert("Recovery", isPresented: Binding(
            get: { recoveryMessage != nil },
            set: { if !$0 { recoveryMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(recoveryMessage ?? "")
        }
    }

    private func reload() {
        report = SKDiagnosticsEngine.shared.buildReport()
    }

    // MARK: Sections

    private func runtimeSection(_ report: SKDiagnosticsReport) -> some View {
        Section("Runtime") {
            LabeledContent("Style", value: report.profileName.isEmpty ? String(localized: "Default") : report.profileName)
            LabeledContent("Revision", value: "\(report.revision)")
            LabeledContent("Compiled hash", value: "\(report.contentHash)")
            LabeledContent("Compilations", value: "\(report.compileCount)")
            LabeledContent("Last apply", value: String(format: "%.2f ms", report.lastApplyDuration * 1000))
            if let invalidation = report.lastInvalidation {
                LabeledContent("Last invalidation", value: invalidation.reason.displayName)
                LabeledContent("Categories", value: invalidation.categories.isEmpty
                    ? String(localized: "None")
                    : invalidation.categories.map(\.displayName).sorted().joined(separator: ", "))
            }
            LabeledContent("Recoveries", value: "\(report.recoveryCount)")
            if !report.appliedConsumers.isEmpty {
                LabeledContent("Consumers run", value: "\(report.appliedConsumers.count)")
            }
            LabeledContent("Verified properties", value: "\(report.verifiedCount) / \(report.entries.count)")
            LabeledContent("Open issues", value: "\(report.issueCount)")
        }
    }

    private func capabilitiesSection(_ report: SKDiagnosticsReport) -> some View {
        Section("Capabilities") {
            ForEach(report.capabilities) { capability in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(capability.title)
                        Spacer()
                        Text(capability.isSupported ? String(localized: "Supported") : String(localized: "Unavailable"))
                            .font(.caption)
                            .foregroundStyle(capability.isSupported ? AppTheme.accent : AppTheme.subtle)
                    }
                    Text(capability.detail)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            if !report.conflicts.isEmpty {
                ForEach(report.conflicts, id: \.self) { conflict in
                    Label(conflict, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                }
            }
            if !report.unsupportedEffects.isEmpty {
                Text(String(localized: "Unsupported effect layers: \(report.unsupportedEffects.map(\.displayName).joined(separator: ", "))"))
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
    }

    @ViewBuilder
    private func coverageSections(_ report: SKDiagnosticsReport) -> some View {
        ForEach(SKStyleCategory.allCases) { category in
            let rows = report.entries(in: category)
            if !rows.isEmpty {
                Section(category.displayName) {
                    ForEach(rows) { row in
                        NavigationLink(value: SKDestination.styleInspector(category: category.rawValue)) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(row.name)
                                    Spacer()
                                    SKCoverageBadge(status: row.status)
                                }
                                if let expected = row.expected {
                                    Text(expectedText(row, expected: expected))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func expectedText(_ row: SKDiagnosticEntry, expected: String) -> String {
        if let applied = row.applied {
            return String(localized: "Expected \(expected) · applied \(applied)")
        }
        return String(localized: "Expected \(expected) · not measured")
    }

    private func toolsSection(_ report: SKDiagnosticsReport) -> some View {
        Section("Tools") {
            ShareLink(item: report.exportText) {
                Label("Share Report", systemImage: "square.and.arrow.up")
            }
            Button {
                showRecoveryConfirm = true
            } label: {
                Label("Restore Last Known Good", systemImage: "arrow.counterclockwise.icloud")
            }
        } footer: {
            Text("The report holds style values only. It never includes listening history, account data or credentials.")
        }
    }
}

struct SKCoverageBadge: View {
    let status: SKCoverageStatus

    var body: some View {
        Label(status.displayName, systemImage: status.symbol)
            .labelStyle(.iconOnly)
            .font(.caption)
            .foregroundStyle(color)
            .accessibilityLabel(status.displayName)
    }

    private var color: Color {
        switch status {
        case .verified: return .green
        case .partiallyIntegrated: return .orange
        case .previewOnly, .missingProductionConsumer: return .yellow
        case .unverified: return AppTheme.subtle
        }
    }
}

// MARK: - Inspector

struct SKStyleInspectorView: View {
    let category: SKStyleCategory

    @State private var report: SKStyleInspectorReport?

    private var coverage: SKStyleCoverageEngine { .shared }

    var body: some View {
        List {
            if let report {
                if let row = report.row(for: category) {
                    Section("Resolution") {
                        LabeledContent("Source style", value: row.sourceProfileName)
                        ForEach(Array(row.steps.enumerated()), id: \.offset) { _, step in
                            Text(step)
                                .font(.callout)
                        }
                    }
                }
                if !report.notes.isEmpty {
                    Section("Notes") {
                        ForEach(Array(report.notes.enumerated()), id: \.offset) { _, note in
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }
                Section("Properties") {
                    ForEach(coverage.properties(for: category)) { property in
                        propertyRow(property)
                    }
                }
            } else {
                Section { ProgressView() }
            }
        }
        .navigationTitle(category.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task { report = SKStyleInspector.shared.inspect() }
        .refreshable { report = SKStyleInspector.shared.inspect() }
    }

    private func propertyRow(_ property: SKPropertyCoverage) -> some View {
        let status = coverage.status(for: property)
        let check = coverage.checks[property.id]
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(property.name)
                Spacer()
                SKCoverageBadge(status: status)
            }
            ForEach(property.consumers, id: \.id) { consumer in
                Text("\(consumer.kind.displayName): \(consumer.surface)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            if let check {
                Text(check.matches
                     ? String(localized: "Applied value matches: \(check.expected)")
                     : String(localized: "Expected \(check.expected), applied \(check.applied ?? "—")"))
                    .font(.caption)
                    .foregroundStyle(check.matches ? AppTheme.subtle : .yellow)
            }
            if status == .previewOnly {
                Text("This value changes the preview only. It is not used by any production surface yet.")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            }
            if status == .missingProductionConsumer {
                Text("No interface reads this value yet.")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            }
        }
    }
}
