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
    /// Offline only — jumps to Library → Downloads so the user can get at what's
    /// already on the device.
    var offlineAction: (() -> Void)? = nil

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

    static let reservedHeight: CGFloat = 34

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .bold))
                .symbolEffect(.pulse, options: .repeating, isActive: phase == .offline || phase == .slow)
                .symbolEffect(.bounce, value: phase == .restored)
                .contentTransition(.symbolEffect(.replace))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .contentTransition(.opacity)
            if phase == .offline, let offlineAction {
                Spacer(minLength: 8)
                Button("View Offline Options", action: offlineAction)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.white)
                    .accessibilityHint("Opens Downloads in your library")
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, phase == .offline ? 12 : 0)
        .frame(height: Self.reservedHeight)
        .background(alignment: .bottom) {
            // Full-width status bar covering the entire bottom edge of the app, reaching
            // under the home indicator so no gap shows beneath it.
            ZStack {
                Rectangle().fill(tint.gradient)
                Rectangle().fill(.ultraThinMaterial).opacity(0.25)
            }
            .ignoresSafeArea(edges: [.bottom, .horizontal])
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("connection-status-alert")
    }
}

extension View {
    func offlinePlaybackAlert(player: Player) -> some View {
        modifier(OfflinePlaybackNoticeModifier(player: player))
    }
}

private struct OfflinePlaybackNoticeModifier: ViewModifier {
    @ObservedObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if let song = player.offlineBlockedSong {
                ZStack {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { player.offlineBlockedSong = nil }
                    VStack(spacing: AppSpacing.md) {
                        Image(internalSymbol: .musicUnavailable)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(AppTheme.textAccent)
                            .accessibilityHidden(true)
                        VStack(spacing: 6) {
                            Text("No Internet")
                                .font(.headline)
                                .foregroundStyle(AppTheme.primaryText)
                            Text("“\(song.title)” isn't downloaded, and this device is offline. Try again when you have a connection.")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.subtle)
                                .multilineTextAlignment(.center)
                        }
                        Button {
                            Haptics.selection()
                            player.offlineBlockedSong = nil
                        } label: {
                            Text("OK")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 30)
                        }
                        .liquidGlassButton(prominent: true, tint: AppTheme.accent)
                        .accessibilityIdentifier("offline-playback-ok")
                    }
                    .padding(AppSpacing.lg)
                    .frame(maxWidth: 320)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
                    .padding(AppSpacing.lg)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: player.offlineBlockedSong?.videoId)
    }
}

extension View {
    func cleanMusicUnsupportedAlert(player: Player) -> some View {
        modifier(CleanMusicUnsupportedNoticeModifier(player: player))
    }
}

private struct CleanMusicUnsupportedNoticeModifier: ViewModifier {
    @ObservedObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if let prompt = player.cleanMusicPrompt {
                ZStack {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { player.dismissCleanMusicPrompt() }
                    VStack(spacing: AppSpacing.md) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(AppTheme.textAccent)
                            .accessibilityHidden(true)
                        VStack(spacing: 6) {
                            Text("Clean Music Unavailable")
                                .font(.headline)
                                .foregroundStyle(AppTheme.primaryText)
                            Text("“\(prompt.song.title)” can't be filtered reliably. \(prompt.reason)")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.subtle)
                                .multilineTextAlignment(.center)
                        }
                        Button {
                            Haptics.selection()
                            player.answerCleanMusicPrompt(playUnfiltered: false)
                        } label: {
                            Text("Skip Song")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 30)
                        }
                        .liquidGlassButton(prominent: true, tint: AppTheme.accent)
                        Button {
                            Haptics.selection()
                            player.answerCleanMusicPrompt(playUnfiltered: true)
                        } label: {
                            Text("Play Unfiltered Once")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 30)
                        }
                        .liquidGlassButton(tint: AppTheme.subtle)
                        Button("Cancel", role: .cancel) {
                            player.dismissCleanMusicPrompt()
                        }
                        .foregroundStyle(AppTheme.subtle)
                    }
                    .padding(AppSpacing.lg)
                    .frame(maxWidth: 330)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
                    .padding(AppSpacing.lg)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: player.cleanMusicPrompt?.id)
    }
}
