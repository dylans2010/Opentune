import SwiftUI

/// Chooses between launch, pairing, the synchronization progress screen and the
/// main app. Every branch is driven by the persisted WatchSyncEngine state.
struct LWRootView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        Group {
            switch app.appState {
            case .launching:
                LWLaunchView()
            case .onboarding:
                LWOnboardingView()
            case .waitingForDevice:
                LWSyncProgressView()
            case .ready:
                LWMainView()
            case .recovery:
                LWSetupRecoveryView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.appState)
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
