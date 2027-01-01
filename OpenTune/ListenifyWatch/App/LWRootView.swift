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
        .lkSolarium(tint: app.watchFaceLook.accentColor)
        .overlay(alignment: .bottom) {
            if let notice = app.playbackNotice, !notice.isEmpty {
                Text(notice)
                    .font(.system(.caption2, design: .rounded).weight(.medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.72), in: Capsule())
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                    .transition(.opacity)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(4))
                        guard !Task.isCancelled else { return }
                        if app.playbackNotice == notice { app.playbackNotice = nil }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.appState)
        .animation(.easeInOut(duration: 0.2), value: app.playbackNotice)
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
