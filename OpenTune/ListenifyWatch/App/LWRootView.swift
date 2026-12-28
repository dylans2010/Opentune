import SwiftUI

/// Chooses between launch, setup, sync, the main app and recovery. Every branch
/// is driven by the coordinator's persisted state machine, never by a screen
/// chain that only lives in memory.
struct LWRootView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        Group {
            switch app.appState {
            case .launching:
                LWLaunchView()
            case .needsSetup:
                setupFlow
            case .waitingForDevice:
                LWWaitingForiPhoneView()
            case .ready:
                LWMainView()
            case .recovery:
                LWSetupRecoveryView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.appState)
    }

    @ViewBuilder
    private var setupFlow: some View {
        switch app.pairingState {
        case .notConfigured, .waitingForWatch, .watchNotPaired, .watchAppNotInstalled, .revoked:
            LWEnterCodeView()
        case .handshakeStarted:
            LWWaitingForiPhoneView()
        case .awaitingConfirmation:
            LWPairingConfirmationView()
        case .authorizingAccount, .registeringDevice, .configuringPlayback,
             .selectingMusic, .configuringAutomaticSync, .configuringStorage, .preparingSync:
            LWAccountSetupView()
        case .syncing, .verifying:
            LWSyncProgressView()
        case .paired, .pairedWithPendingSync:
            LWSetupFinishedView()
        case .revoked, .authorizationExpired, .recoverableFailure:
            LWSetupRecoveryView()
        default:
            LWSetupWelcomeView()
        }
    }
}

/// Shown for the first moment while the document and capabilities load.
struct LWLaunchView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.green)
            Text("Listenify")
                .font(.headline)
            ProgressView()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Listenify is starting")
    }
}
