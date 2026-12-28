import SwiftUI

// Every screen here shows state that really exists: pairing state from
// LWPairingManager, authorization from LWAuthorizationManager and transfer
// counts from LWSyncController. None of them invents progress.

private let setupBenefits: [(symbol: String, title: String, detail: String)] = [
    ("iphone", "Control your music", "Play, pause and change songs on your iPhone."),
    ("music.note.list", "Browse your library", "Playlists, albums and favorites on your wrist."),
    ("text.alignleft", "See the lyrics", "Synchronized lyrics that follow the song."),
    ("sparkles", "AX DJ and Smart Shuffle", "Your listening, chosen for the moment."),
    ("arrow.down.circle", "Keep music offline", "Eligible songs stay on the watch."),
]

// MARK: - Welcome

@MainActor
struct LWSetupWelcomeView: View {
    @ObservedObject private var pairing = LWPairingManager.shared
    @State private var showLaterMessage = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "applewatch")
                        .font(.title2)
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Spacer()
                }

                Text("Listenify on Apple Watch")
                    .font(.headline)
                Text("Your music. Your wrist. Wherever you go.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                ForEach(setupBenefits, id: \.title) { benefit in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: benefit.symbol)
                            .font(.footnote)
                            .foregroundStyle(.green)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(benefit.title)
                                .font(.footnote.weight(.semibold))
                            Text(benefit.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }

                Button {
                    pairing.beginSetup()
                } label: {
                    Text(pairing.state == .checkingSystemPairing ? "Looking for iPhone…" : "Get Started")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(pairing.state == .checkingSystemPairing)
                .padding(.top, 4)

                Button("Not Now") {
                    showLaterMessage = true
                }
                .buttonStyle(.bordered)

                if showLaterMessage {
                    Text("You can set up your Apple Watch later in Listenify Connect on your iPhone.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if let error = pairing.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Listenify")
    }
}

// MARK: - Waiting

@MainActor
struct LWWaitingForiPhoneView: View {
    @ObservedObject private var pairing = LWPairingManager.shared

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

                if let device = pairing.deviceInfo {
                    VStack(spacing: 2) {
                        Text(device.displayDescription)
                            .font(.caption2)
                        Text("Last seen \(device.lastSeenAt?.formatted(date: .abbreviated, time: .shortened) ?? "not yet")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }

                Button("Ask iPhone Again") {
                    pairing.beginSetup()
                }
                .buttonStyle(.bordered)

                if let error = pairing.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Confirmation

@MainActor
struct LWPairingConfirmationView: View {
    @ObservedObject private var pairing = LWPairingManager.shared

    private var session: LCWPairingSession? { pairing.pendingSession }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                Text("Connect to Listenify on your iPhone?")
                    .font(.headline)
                    .multilineTextAlignment(.center)

                if let session {
                    if session.isExpired() {
                        Text("This code expired.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        Button("Ask iPhone Again") {
                            pairing.beginSetup()
                        }
                        .buttonStyle(.bordered)
                    } else {
                        VStack(spacing: 2) {
                            Text("Check this code on both screens")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(session.confirmationCode)
                                .font(.system(.title2, design: .rounded).monospacedDigit())
                                .accessibilityLabel("Confirmation code \(session.confirmationCode.map(String.init).joined(separator: " "))")
                        }
                        .padding(.vertical, 4)

                        Button {
                            pairing.acceptConfirmation()
                        } label: {
                            Text("Accept").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)

                        Button("Cancel") {
                            pairing.rejectConfirmation()
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    ProgressView()
                    Text("Waiting for the code from your iPhone.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Ask iPhone Again") {
                        pairing.beginSetup()
                    }
                    .buttonStyle(.bordered)
                }

                if let error = pairing.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Account

@MainActor
struct LWAccountSetupView: View {
    @ObservedObject private var authorization = LWAuthorizationManager.shared
    @ObservedObject private var pairing = LWPairingManager.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.title3)
                    .foregroundStyle(authorization.isAuthorized ? .green : .secondary)
                    .accessibilityHidden(true)

                Text("Connect Your Account")
                    .font(.headline)

                Text("Your iPhone authorizes this Apple Watch. Your password never comes to the watch.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if authorization.isAuthorized {
                    Label("Authorized", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    if let days = authorization.authorizationDaysRemaining {
                        Text("Renews in \(days) days")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if let error = authorization.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                } else {
                    ProgressView()
                    Text("Waiting for your iPhone to authorize this watch.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Button("Check Again") {
                    authorization.validateOnLaunch()
                }
                .buttonStyle(.bordered)

                if pairing.state == .recoverableFailure {
                    Button("Set Up Again") {
                        pairing.reset()
                        pairing.beginSetup()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Sync progress

@MainActor
struct LWSyncProgressView: View {
    @ObservedObject private var sync = LWSyncController.shared

    private var byteText: String {
        let done = ByteCountFormatter.string(fromByteCount: sync.transferredBytes, countStyle: .file)
        guard sync.expectedBytes > 0 else { return done }
        let total = ByteCountFormatter.string(fromByteCount: sync.expectedBytes, countStyle: .file)
        return "\(done) of \(total)"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Syncing Your Apple Watch")
                    .font(.headline)
                    .multilineTextAlignment(.center)

                Text(sync.phase.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if sync.expectedBytes > 0 {
                    ProgressView(value: sync.progress)
                        .tint(.green)
                        .accessibilityLabel("Sync progress")
                        .accessibilityValue("\(Int(sync.progress * 100)) percent, \(byteText)")
                    Text(byteText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView(value: sync.phase == .finished ? 1 : 0)
                        .tint(.green)
                        .accessibilityLabel("Sync progress")
                        .accessibilityValue(sync.phase.label)
                }

                if let title = sync.currentItemTitle {
                    Text(title)
                        .font(.caption2)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 8) {
                    Label("\(sync.completedCount)", systemImage: "checkmark")
                    Label("\(sync.pendingCount)", systemImage: "clock")
                    if sync.failedCount > 0 {
                        Label("\(sync.failedCount)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
                .accessibilityElement(children: .combine)

                if let error = sync.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }

                if sync.phase == .paused {
                    Button("Resume") { sync.resume() }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                } else if sync.failedCount > 0 {
                    Button("Retry Failed") { sync.retryFailed() }
                        .buttonStyle(.bordered)
                } else if sync.pendingCount > 0 {
                    Button("Pause") { sync.pause() }
                        .buttonStyle(.bordered)
                }

                if sync.pendingCount > 0 {
                    Button("Continue Later") { sync.pause() }
                        .buttonStyle(.plain)
                        .font(.caption2)
                }

                Text("Keep this screen open. The watch keeps syncing when the screen turns off.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
        }
        .onAppear {
            LWWakeKeeper.start()
        }
        .onDisappear {
            LWWakeKeeper.stop()
        }
        .onChange(of: sync.phase) { phase in
            if phase == .finished || phase == .failed {
                LWWakeKeeper.stop()
            } else {
                LWWakeKeeper.start()
            }
        }
    }
}

// MARK: - Finished

@MainActor
struct LWSetupFinishedView: View {
    @ObservedObject private var sync = LWSyncController.shared
    @ObservedObject private var pairing = LWPairingManager.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("You're Ready to Listen")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Your Apple Watch is now connected to Listenify.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(spacing: 2) {
                    if let device = pairing.deviceInfo {
                        Text(device.displayDescription)
                    }
                    Text("\(sync.completedCount) item(s) ready")
                    if sync.pendingCount > 0 {
                        Text("\(sync.pendingCount) still syncing")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)

                Button {
                    pairing.markSyncFinished()
                } label: {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Recovery

@MainActor
struct LWSetupRecoveryView: View {
    @ObservedObject private var pairing = LWPairingManager.shared

    private var explanation: String {
        switch pairing.state {
        case .watchNotPaired:
            return "Pair an Apple Watch with this iPhone in the Watch app first."
        case .watchAppNotInstalled:
            return "Install Listenify on the Apple Watch from the Watch app on the iPhone."
        case .authorizationExpired:
            return "The authorization expired. Open Listenify on your iPhone to renew it."
        case .revoked:
            return "This Apple Watch was removed from Listenify. Set it up again to use it."
        case .disconnected:
            return "The iPhone is not reachable right now. Cached music still plays."
        case .recoverableFailure:
            return "The last step did not finish. Try again."
        default:
            return "Listenify could not finish setup."
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(pairing.state.title)
                    .font(.headline)
                Text(explanation)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if let error = pairing.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }

                Button("Try Again") {
                    pairing.beginSetup()
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)

                if pairing.state.isPaired || pairing.state == .authorizationExpired {
                    Button("Set Up Again") {
                        pairing.reset()
                        pairing.beginSetup()
                    }
                    .buttonStyle(.bordered)

                    Button("Remove Apple Watch") {
                        pairing.revoke(reason: "Removed on the Apple Watch.")
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }

                Button("Refresh") {
                    LWAuthorizationManager.shared.validateOnLaunch()
                    LWSyncController.shared.resume()
                }
                .buttonStyle(.plain)
                .font(.caption2)
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Enter pairing code

/// The only setup screen the watch needs: type the code the iPhone shows.
@MainActor
struct LWEnterCodeView: View {
    @ObservedObject private var pairing = LWPairingManager.shared
    @State private var code = ""
    @FocusState private var codeFocused: Bool

    private var digits: String { code.filter(\.isNumber) }
    private var canConnect: Bool { digits.count == 6 }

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

                Text("On your iPhone, open Listenify, choose Listenify Connect and tap Generate Pairing Code. Type those six digits here.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                TextField("000000", text: $code)
                    .textContentType(.oneTimeCode)
                    .multilineTextAlignment(.center)
                    .font(.system(.title2, design: .rounded).monospacedDigit())
                    .focused($codeFocused)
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
                    Text("Connect").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(!canConnect)

                if let error = pairing.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Listenify")
        .onAppear { codeFocused = true }
    }

    private func connect() {
        guard canConnect else { return }
        pairing.submitPairingCode(digits)
        codeFocused = false
    }
}
