import OpenSocialKit
import SwiftUI
import UniformTypeIdentifiers

/// Live, read-only-by-design report of the Firebase services OpenTune depends on.
///
/// Presented from Settings → Debug → “Check Firebase Connections”. Each run exercises the
/// real SDKs (Auth token refresh, App Check, Realtime Database, Firestore reads and one
/// temporary write) with bounded timeouts, so the screen can never hang and never claims a
/// service is reachable without a reply.
struct SocialDebugView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var results: [FirebaseCheckResult] = []
    @State private var isRunning = false
    @State private var hasRun = false
    @State private var isExporting = false
    @State private var exportDocument: FirebaseDebugReportDocument?
    @State private var exportError: String?

    private var failedCount: Int {
        results.filter { $0.status == .failed }.count
    }

    private var passedCount: Int {
        results.filter { $0.status == .passed }.count
    }

    private var skippedCount: Int {
        results.filter { $0.status == .skipped }.count
    }

    private var groups: [FirebaseCheckGroup] {
        FirebaseCheckGroup.allCases.filter { group in
            results.contains { $0.group == group }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    summaryRow
                } footer: {
                    Text("Checks every service the social features need. Reads stay read-only; the write check creates a temporary marker document under your account, reads it back and deletes it.")
                }

                ForEach(groups, id: \.rawValue) { group in
                    Section(group.title) {
                        if isRunning && results.isEmpty {
                            HStack(spacing: AppSpacing.sm) {
                                ProgressView()
                                Text("Contacting Firebase…")
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        ForEach(results.filter { $0.group == group }) { result in
                            resultRow(result)
                        }
                    }
                }

                Section {
                    Button {
                        Haptics.selection()
                        Task { await runCheck() }
                    } label: {
                        Label(isRunning ? "Checking…" : "Run Check Again", systemImage: "arrow.clockwise")
                    }
                    .disabled(isRunning)
                }
            }
            .navigationTitle("Firebase Debug")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Haptics.selection()
                        Task { await prepareExport() }
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(results.isEmpty || isRunning)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $isExporting,
                document: exportDocument,
                contentType: .json,
                defaultFilename: exportDocument == nil ? "OpenTune-Firebase-Debug" : nil
            ) { result in
                if case .failure(let error) = result {
                    exportError = SocialErrorMessage.localized(error)
                }
                exportDocument = nil
            }
            .alert("Couldn't Export", isPresented: exportErrorBinding) {
                Button("OK", role: .cancel) { exportError = nil }
            } message: {
                Text(exportError ?? "")
            }
            .task {
                guard !hasRun else { return }
                await runCheck()
            }
        }
    }

    private var summaryRow: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: summarySymbol)
                .font(.title2)
                .foregroundStyle(summaryColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(summaryTitle)
                    .font(.headline)
                Text(summaryDetail)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var summarySymbol: String {
        if isRunning && results.isEmpty { return "hourglass" }
        if failedCount > 0 { return "exclamationmark.triangle.fill" }
        return "checkmark.seal.fill"
    }

    private var summaryColor: Color {
        if isRunning && results.isEmpty { return AppTheme.subtle }
        return failedCount > 0 ? .orange : .green
    }

    private var summaryTitle: String {
        if isRunning && results.isEmpty { return String(localized: "Checking…") }
        if failedCount > 0 { return String(localized: "Backend not ready") }
        return String(localized: "Backend ready")
    }

    private var summaryDetail: String {
        if isRunning && results.isEmpty {
            return String(localized: "Running every probe. This takes a few seconds.")
        }
        var parts: [String] = []
        parts.append(String(localized: "\(passedCount) passed"))
        if failedCount > 0 {
            parts.append(String(localized: "\(failedCount) failed"))
        }
        if skippedCount > 0 {
            parts.append(String(localized: "\(skippedCount) skipped"))
        }
        return parts.joined(separator: " · ")
    }

    private func resultRow(_ result: FirebaseCheckResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
            Image(systemName: symbol(for: result.status))
                .foregroundStyle(color(for: result.status))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(result.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let duration = result.durationMs {
                        Text("\(duration) ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                Text(result.detail)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(statusLabel(for: result.status)))
    }

    private func runCheck() async {
        guard !isRunning else { return }
        isRunning = true
        defer {
            isRunning = false
            hasRun = true
        }
        results = await FirebaseConnectionCheck.run()
    }

    private func prepareExport() async {
        guard !results.isEmpty else { return }
        let snapshot = await SocialDiagnostics.shared.snapshot()
        let export = FirebaseDebugExport(results: results, diagnostics: snapshot)
        do {
            let data = try export.jsonData()
            exportDocument = FirebaseDebugReportDocument(data: data)
            isExporting = true
        } catch {
            exportError = SocialErrorMessage.localized(error)
        }
    }

    private var exportErrorBinding: Binding<Bool> {
        Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })
    }

    private func statusLabel(for status: FirebaseCheckStatus) -> String {
        switch status {
        case .passed: return String(localized: "Passed")
        case .failed: return String(localized: "Failed")
        case .skipped: return String(localized: "Skipped")
        }
    }

    private func symbol(for status: FirebaseCheckStatus) -> String {
        switch status {
        case .passed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .skipped: return "minus.circle"
        }
    }

    private func color(for status: FirebaseCheckStatus) -> Color {
        switch status {
        case .passed: return .green
        case .failed: return .red
        case .skipped: return AppTheme.subtle
        }
    }
}
