import OpenTuneCore
import SwiftUI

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

        phase = status.isConstrained ? .slow : .online
    }
}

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

    static let reservedHeight: CGFloat = 40

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(tint.gradient, in: Circle())
                .symbolEffect(.pulse, options: .repeating, isActive: phase == .offline || phase == .slow)
                .symbolEffect(.bounce, value: phase == .restored)
                .contentTransition(.symbolEffect(.replace))
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .contentTransition(.opacity)
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .padding(.vertical, 6)
        .glassEffect(.regular.tint(tint.opacity(0.18)), in: Capsule(style: .continuous))
        .shadow(color: tint.opacity(0.25), radius: 12, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("connection-status-alert")
    }
}

extension View {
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
