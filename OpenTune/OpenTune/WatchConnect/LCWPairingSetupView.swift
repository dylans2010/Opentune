import OpenTuneCore
import SwiftUI

/// Full-screen Apple Watch pairing. The iPhone shows a secure six-digit code;
/// the person types it in Listenify on the watch. Pairing starts the initial
/// library bootstrap automatically.
struct LCWPairingSetupView: View {
    let accountID: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var engine = WSEEngineCoordinator.shared
    @State private var code: String = "------"
    @State private var showInstallGuidance = false

    var body: some View {
        NavigationStack {
            LCWSetupPage(
                stage: .connect,
                title: "Pair with a code",
                subtitle: "Type this code in Listenify on your Apple Watch."
            ) {
                codeCard
                statusCard
                if engine.session.isWatchPaired && !engine.session.isWatchAppInstalled {
                    LCWInstallationView()
                }
                if let message = engine.pairing.errorMessage ?? engine.lastError {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("The code works once, for five minutes, and only connects the two Listenify apps. It never changes Apple's own watch pairing.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
            } footer: {
                Button("New Code") {
                    code = engine.generatePairingCode()
                }
                .buttonStyle(LCWProminentButtonStyle())

                Button("Cancel") {
                    engine.cancelPairing()
                    dismiss()
                }
                .buttonStyle(LCWQuietButtonStyle())
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        engine.cancelPairing()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AppTheme.subtle)
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
        .task {
            engine.setAccountID(accountID)
            engine.start(library: library)
            if engine.isPaired {
                dismiss()
                return
            }
            code = engine.generatePairingCode()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-WSEOpenPairing") {
                NSLog("WSE_TESTKIT pairingScreenCode=%@", code)
            }
            #endif
        }
    }

    private var codeCard: some View {
        VStack(spacing: AppSpacing.xs) {
            Text("Pairing code")
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(AppTheme.subtle)

            if let activeCode = engine.pairing.confirmationCode, activeCode != code {
                Text(activeCode)
                    .font(.system(size: 40, weight: .semibold, design: .monospaced))
                    .tracking(8)
                    .foregroundStyle(AppTheme.primaryText)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            } else {
                Text(code)
                    .font(.system(size: 40, weight: .semibold, design: .monospaced))
                    .tracking(8)
                    .foregroundStyle(AppTheme.primaryText)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }

            if let expiresAt = engine.pairing.codeExpiresAt {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    let remaining = max(0, Int(expiresAt.timeIntervalSince(context.date).rounded(.up)))
                    Label(remaining > 0 ? "Expires in \(remaining)s · single use" : "Code expired. Tap New Code.", systemImage: remaining > 0 ? "timer" : "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(remaining > 0 ? AppTheme.subtle : .orange)
                }
            } else {
                Label("Open Listenify on your Apple Watch and tap Enter Pairing Code.", systemImage: "applewatch")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .lcwCard()
    }

    private var statusCard: some View {
        VStack(spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: engine.session.isWatchPaired ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(engine.session.isWatchPaired ? AppTheme.accent : AppTheme.subtle)
                Text(engine.session.connectionSummary)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }
            if let expiresAt = engine.pairing.codeExpiresAt, engine.pairing.confirmationCode != nil {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    if context.date >= expiresAt {
                        Text("This code expired. Generate a new one.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Text("Waiting for the code from your Apple Watch…")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
            } else {
                Text(engine.isPaired ? "Paired. Starting the library transfer." : "Generate a code, then type it on the watch.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lcwCard()
    }
}

/// Explains how to install Listenify on the watch through Apple's Watch app.
struct LCWInstallationView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                LCWIconTile(symbol: "square.and.arrow.down", size: 34)
                Text("Install Listenify on Apple Watch")
                    .font(.subheadline.weight(.semibold))
            }
            VStack(alignment: .leading, spacing: 6) {
                instruction(1, "Open the Apple Watch app on this iPhone.")
                instruction(2, "Tap Available Apps, then Install next to Listenify.")
                instruction(3, "Keep the watch on its charger until the install finishes.")
            }
        }
        .lcwCard()
    }

    private func instruction(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.xs) {
            Text("\(number)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 18, height: 18)
                .background(AppTheme.accent.opacity(0.14), in: Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
