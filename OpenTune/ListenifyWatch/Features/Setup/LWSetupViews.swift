import SwiftUI

// Every screen here shows state that really exists: pairing answers and sync
// progress come from WSEWatchEngine. Nothing invents progress or percentages.

// MARK: - Stand-alone onboarding

/// First run on Apple Watch. Listenify is a music app on its own: the wearer
/// can start listening at once, or choose to connect an iPhone now. Pairing is
/// optional and can also be started later from Settings.
@MainActor
struct LWOnboardingView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @State private var showPairing = false

    var body: some View {
        NavigationStack {
            // The wearer picked "Sync with iPhone": show the six-digit code
            // screen. Pairing is also reachable later from Settings.
            if showPairing {
                LWEnterCodeView()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform")
                            .font(.title2)
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                        Text("Listenify")
                            .font(.headline)
                        Text("Use Apple Watch on its own, or sync your library from iPhone.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        Button {
                            LWHaptics.tap()
                            app.startListeningStandalone()
                        } label: {
                            Text("Start Listening")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .accessibilityIdentifier("watch.onboarding.start")

                        Button {
                            LWHaptics.tap()
                            showPairing = true
                        } label: {
                            Text("Sync with iPhone")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("watch.onboarding.sync")

                        Text("Syncing is optional. You can connect an iPhone later in Settings.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 4)
                }
                .navigationTitle("Listenify")
                .onAppear {
                    #if DEBUG
                    // Automation hook: `-WSEPairingCode` opens the real code
                    // entry screen directly for the validation run.
                    if ProcessInfo.processInfo.arguments.contains("-WSEPairingCode") {
                        showPairing = true
                    }
                    #endif
                }
            }
        }
    }
}

// MARK: - Enter pairing code

/// The only setup screen the watch needs: type the six-digit code the iPhone
/// shows. A wrong or expired code is reported by the iPhone and can be retried.
@MainActor
struct LWEnterCodeView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @State private var code = ""
    @FocusState private var codeFocused: Bool

    /// DEBUG automation hook: `-WSEPairingCode 123456` types the code shown on
    /// the paired iPhone Simulator. Never reads anything in release builds.
    private var launchPairingCode: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-WSEPairingCode"), index + 1 < args.count else { return nil }
        let value = args[index + 1]
        return value.count == 6 ? value : nil
        #else
        return nil
        #endif
    }

    private var digits: String { code.filter(\.isNumber) }
    private var canConnect: Bool { digits.count == 6 && !isVerifying }
    private var isVerifying: Bool { app.engine.syncState == .verifyingPairing }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                Text("Enter Pairing Code")
                    .font(.headline)
                    .multilineTextAlignment(.center)

                Text("On your iPhone, open Listenify, choose Listenify Connect and tap Pair Apple Watch. Type the six digits here.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                TextField("000000", text: $code)
                    .textContentType(.oneTimeCode)
                    .accessibilityIdentifier("watch.pairing.code")
                    .multilineTextAlignment(.center)
                    .font(.system(.title2, design: .rounded).monospacedDigit())
                    .focused($codeFocused)
                    .disabled(isVerifying)
                    .onChange(of: code) { newValue in
                        let filtered = newValue.filter(\.isNumber)
                        if filtered != newValue || filtered.count > 6 {
                            code = String(filtered.prefix(6))
                        }
                    }
                    .onSubmit { connect() }
                    .accessibilityLabel("Six-digit pairing code")

                Button {
                    connect()
                } label: {
                    HStack(spacing: 6) {
                        if isVerifying { ProgressView().controlSize(.mini) }
                        Text(isVerifying ? "Checking Code…" : "Connect")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(!canConnect)
                .accessibilityIdentifier("watch.pairing.connect")

                if isVerifying {
                    Text("Waiting for your iPhone to confirm the code.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Cancel") {
                        app.cancelPairingVerification()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                }

                if let error = app.engine.state.pairingError ?? app.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }

                Text("The code works once and expires in five minutes. It only connects the two Listenify apps. Apple's own watch pairing is not changed.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Listenify")
        .onAppear {
            codeFocused = true
            #if DEBUG
            if let launchCode = launchPairingCode, digits.isEmpty {
                code = launchCode
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.0))
                    connect()
                }
            }
            #endif
        }
    }

    private func connect() {
        guard canConnect else { return }
        codeFocused = false
        app.submitPairingCode(digits)
    }
}

// MARK: - Sync progress

/// Dedicated synchronization screen shown after pairing and during a
/// replacement snapshot. The underlying operation is persisted and keeps going
/// when the screen is left, the wrist drops or the app is suspended.
@MainActor
struct LWSyncProgressView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @State private var confirmRebuild = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: phaseSymbol)
                    .font(.title3)
                    .foregroundStyle(phaseColor)
                    .accessibilityHidden(true)

                Text("Syncing Your Apple Watch")
                    .font(.headline)
                    .multilineTextAlignment(.center)

                Text(app.phaseTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .multilineTextAlignment(.center)
                    .accessibilityLabel("Sync phase: \(app.phaseTitle)")

                if let fraction = app.progressFraction {
                    ProgressView(value: fraction)
                        .tint(.green)
                        .accessibilityLabel("Sync progress")
                        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
                } else {
                    ProgressView()
                        .tint(.green)
                        .accessibilityLabel("Sync progress")
                        .accessibilityValue(app.phaseTitle)
                }

                Text(app.phaseDetail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if !app.isReachable {
                    Label("Waiting for iPhone", systemImage: "iphone.slash")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text("Sync will continue when available. Your progress has been saved.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if let error = app.engine.state.lastError, app.engine.syncState == .failed {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                    Button("Try Again") {
                        app.requestRebuild()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                }

                if app.engine.state.snapshotProgress != nil {
                    Button("Send New Snapshot") {
                        confirmRebuild = true
                    }
                    .buttonStyle(.bordered)
                    .disabled(!app.isReachable)
                }

                Button("Continue to Library") {
                    app.dismissSyncScreen()
                }
                .buttonStyle(.bordered)
                .disabled(!app.engine.isPaired)

                Text("You can leave this screen. The import keeps going in the background and your progress is saved.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
        }
        .confirmationDialog("Send New Snapshot?", isPresented: $confirmRebuild, titleVisibility: .visible) {
            Button("Send New Snapshot") { app.requestRebuild() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Listenify asks your iPhone for a fresh library copy. The current library stays until the new copy is imported and checked.")
        }
    }

    private var phaseSymbol: String {
        if !app.isReachable { return "iphone.slash" }
        switch app.engine.syncState {
        case .synchronized: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle"
        case .importingSnapshot, .validatingSnapshot: return "square.and.arrow.down"
        default: return "arrow.down.circle"
        }
    }

    private var phaseColor: Color {
        if app.engine.syncState == .failed { return .orange }
        return app.isReachable ? .green : .orange
    }
}

// MARK: - Recovery

@MainActor
struct LWSetupRecoveryView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("Needs Attention")
                    .font(.headline)
                Text(app.engine.state.lastError ?? app.engine.state.pairingError ?? "The last sync step did not finish. Try again.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button("Try Again") {
                    app.refreshConnection()
                    app.requestSync()
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)

                if app.engine.isPaired {
                    Button("Send New Snapshot") {
                        app.requestRebuild()
                    }
                    .buttonStyle(.bordered)

                    Button("Unpair Apple Watch", role: .destructive) {
                        app.resetPairing()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Legacy placeholders kept for older screens

@MainActor
struct LWWaitingForiPhoneView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ProgressView()
                    .accessibilityLabel("Waiting for iPhone")
                Text("Waiting for iPhone")
                    .font(.headline)
                Text("Open Listenify on your iPhone, choose Listenify Connect and tap Pair Apple Watch.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Refresh") {
                    app.refreshConnection()
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 4)
        }
    }
}
