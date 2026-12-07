import OpenTuneCore
import SwiftUI

/// App-wide connection state for the bottom status chip and for playback
/// decisions. It observes `NetworkMonitor`, so there is exactly one source of
/// truth for "are we online".
@MainActor
@Observable
final class ConnectionStatusMonitor {
    static let shared = ConnectionStatusMonitor()

    enum Phase: Equatable {
        case online
        case offline
        case slow
        case restored
    }

    private(set) var phase: Phase = .online
    private(set) var isConnected = true

    private var observation: Task<Void, Never>?
    private var restoreTask: Task<Void, Never>?
    private var wasOffline = false

    /// True while the device has no usable network. Playback uses this to
    /// refuse a track that is not on disk instead of spinning forever.
    var isOffline: Bool { !isConnected }

    var showsStatus: Bool { phase != .online }

    func start() {
        guard observation == nil else { return }
        observation = Task { [weak self] in
            let updates = await NetworkMonitor.shared.updates()
            for await status in updates {
                guard !Task.isCancelled else { return }
                self?.apply(status)
            }
        }
    }

    private func apply(_ status: NetworkStatus) {
        if !status.isConnected {
            restoreTask?.cancel()
            restoreTask = nil
            wasOffline = true
            isConnected = false
            phase = .offline
            return
        }

        isConnected = true

        if wasOffline {
            wasOffline = false
            phase = .restored
            restoreTask?.cancel()
            restoreTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, self?.phase == .restored else { return }
                self?.phase = .online
            }
            return
        }

        // Low Data Mode is the system's own signal that the connection is
        // constrained; it is the only public indication of a path that is too
        // slow for reliable streaming.
        phase = status.isConstrained ? .slow : .online
    }
}

/// The small chip that sits at the bottom of the app, above the tab bar.
struct ConnectionStatusAlert: View {
    let phase: ConnectionStatusMonitor.Phase

    private var title: LocalizedStringKey {
        switch phase {
        case .offline: return "No Internet Connection"
        case .slow: return "Slow Internet Connection"
        case .restored: return "Back Online!"
        case .online: return ""
        }
    }

    private var systemImage: String {
        switch phase {
        case .offline: return "wifi.slash"
        case .slow: return "wifi.exclamationmark"
        case .restored: return "wifi"
        case .online: return "wifi"
        }
    }

    private var tint: Color {
        switch phase {
        case .offline: return Color(red: 0.72, green: 0.16, blue: 0.18)
        case .slow: return Color(red: 0.80, green: 0.47, blue: 0.05)
        case .restored: return Color(red: 0.10, green: 0.58, blue: 0.31)
        case .online: return .clear
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.bold))
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(tint, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(.white.opacity(0.20), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        .frame(minHeight: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("connection-status-alert")
    }
}

extension View {
    /// The "No Internet" alert shown when playback is asked to start a track
    /// that is not on disk while the device is offline.
    func offlinePlaybackAlert(player: Player) -> some View {
        alert(
            "No Internet",
            isPresented: Binding(
                get: { player.offlineBlockedSong != nil },
                set: { if !$0 { player.offlineBlockedSong = nil } }
            )
        ) {
            Button("OK", role: .cancel) { player.offlineBlockedSong = nil }
        } message: {
            Text("This device is not connected to the Internet to play this song. Please try again when you have a connection.")
        }
    }
}
