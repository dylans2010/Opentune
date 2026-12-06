import OpenSocialKit
import SwiftUI

/// Live, read-only report of the Firebase services OpenTune depends on.
///
/// Presented from Settings → Debug → “Check Firebase Connections”. Each run exercises the
/// real SDKs (Realtime Database socket, Firestore document read) with bounded timeouts, so
/// the screen can never hang and never claims a service is reachable without a reply.
struct SocialDebugView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var results: [FirebaseCheckResult] = []
    @State private var isRunning = false
    @State private var hasRun = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if isRunning && results.isEmpty {
                        HStack(spacing: AppSpacing.sm) {
                            ProgressView()
                            Text("Contacting Firebase…")
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }

                    ForEach(results) { result in
                        resultRow(result)
                    }
                } header: {
                    Text("Firebase Connections")
                } footer: {
                    Text("Runs a read-only probe of the services this app uses. Nothing is written to your account, and no keys or tokens are shown.")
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                guard !hasRun else { return }
                await runCheck()
            }
        }
    }

    private func resultRow(_ result: FirebaseCheckResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
            Image(systemName: symbol(for: result.status))
                .foregroundStyle(color(for: result.status))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(.subheadline.weight(.semibold))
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
