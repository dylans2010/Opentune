import OpenTuneCore
import SwiftUI

struct PairingSheetRoute: Identifiable, Equatable {
    let id: String
}

/// The single, window-level pairing sheet. It is presented from the app root,
/// not from Device Sync, so requests are never lost when the user is browsing
/// another destination. The sheet keeps its identity while the session moves
/// through verification, connection, success, or failure.
struct DevicePairRequestView: View {
    @EnvironmentObject private var syncManager: MacLocalSyncManager
    @Environment(\.dismiss) private var dismiss

    let requestID: String
    /// Supplied by the AppKit sheet presenter; SwiftUI's dismiss action only
    /// works for SwiftUI-presented sheets.
    var onClose: (() -> Void)?
    /// Opens the native Settings window without disturbing this request.
    var onOpenSettings: (() -> Void)?
    @State private var activeRequestID: String

    init(
        requestID: String,
        onClose: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.requestID = requestID
        self.onClose = onClose
        self.onOpenSettings = onOpenSettings
        _activeRequestID = State(initialValue: requestID)
    }

    private var session: PairingSession? {
        syncManager.pairingSession(id: activeRequestID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.lg) {
            header
            if let session {
                statusRow(session)
                if session.state == .awaitingApproval {
                    verificationCode(session)
                }
                if let error = session.error, !error.isEmpty {
                    errorBanner(error)
                }
                actions(session)
            } else {
                Text("This pairing request is no longer available.")
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
                HStack {
                    Spacer()
                    Button("Done") { close() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(MacSpacing.xl)
        .frame(width: 430)
        .background(MacTheme.background)
        .interactiveDismissDisabled()
    }

    private var header: some View {
        HStack(alignment: .top, spacing: MacSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(MacTheme.accent.opacity(0.14))
                Image(systemName: symbolName)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
            }
            .frame(width: 58, height: 58)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(MacTheme.primaryText)
                Text("\(deviceType) • Device Sync")
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
            }
            Spacer()
        }
    }

    private var title: String {
        guard let session else { return "Pairing" }
        switch session.direction {
        case .incoming:
            return "Pair with \(session.peerName)?"
        case .outgoing:
            return "Pair with \(session.peerName)"
        }
    }

    private var symbolName: String {
        switch session?.platform {
        case .iOS: return "iphone"
        case .macOS: return "laptopcomputer"
        case .none: return "rectangle.connected.to.line.below"
        }
    }

    private var deviceType: String {
        switch session?.platform {
        case .iOS: return "iPhone or iPad"
        case .macOS: return "Mac"
        case .none: return "Device"
        }
    }

    private func statusRow(_ session: PairingSession) -> some View {
        HStack(spacing: MacSpacing.sm) {
            switch session.state {
            case .paired, .connected:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .failed, .rejected, .expired, .cancelled:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(MacTheme.destructive)
            case .awaitingApproval:
                Image(systemName: "lock.shield")
                    .foregroundStyle(MacTheme.accent)
            default:
                ProgressView()
                    .controlSize(.small)
            }
            Text(session.state.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(MacTheme.primaryText)
            Spacer()
        }
    }

    private func verificationCode(_ session: PairingSession) -> some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Verification Code")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MacTheme.subtle)
                .textCase(.uppercase)

            Text(session.verificationCode.isEmpty ? "------" : session.verificationCode)
                .font(.system(size: 38, weight: .semibold, design: .monospaced))
                .tracking(8)
                .foregroundStyle(MacTheme.primaryText)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, MacSpacing.md)
                .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: MacRadius.md, style: .continuous))

            Text(session.direction == .incoming
                 ? "Confirm this code matches the one shown on \(session.peerName) before you pair."
                 : "Make sure \(session.peerName) shows this same code, then approve there.")
                .font(.caption)
                .foregroundStyle(MacTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func openSettings() {
        if let onOpenSettings {
            onOpenSettings()
        } else {
            MacSettingsRouter.open(.deviceSync)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: MacSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(MacTheme.destructive)
            Text(message)
                .font(.caption)
                .foregroundStyle(MacTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(MacSpacing.sm)
        .background(MacTheme.destructive.opacity(0.10), in: RoundedRectangle(cornerRadius: MacRadius.sm, style: .continuous))
    }

    @ViewBuilder
    private func actions(_ session: PairingSession) -> some View {
        switch session.state {
        case .awaitingApproval:
            if session.direction == .incoming {
                HStack {
                    Button("Decline", role: .cancel) {
                        syncManager.rejectPairing(activeRequestID)
                    }
                    Spacer()
                    Button("Open Device Sync") { openSettings() }
                    Button("Pair") {
                        syncManager.approvePairing(activeRequestID)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MacTheme.accent)
                }
            } else {
                HStack {
                    Button("Cancel", role: .cancel) {
                        syncManager.cancelPairing(activeRequestID)
                    }
                    Spacer()
                    Button("Open Device Sync") { openSettings() }
                    ProgressView()
                        .controlSize(.small)
                    Text("Waiting for \(session.peerName)")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                }
            }

        case .paired, .connected:
            HStack {
                Button("Open Device Sync") { openSettings() }
                Spacer()
                Button("Done") { close() }
                    .buttonStyle(.borderedProminent)
                    .tint(MacTheme.accent)
            }

        case .rejected, .failed, .expired, .cancelled:
            HStack {
                if session.direction == .outgoing {
                    Button("Retry") { retry(session) }
                }
                Spacer()
                Button("Open Device Sync") { openSettings() }
                Button("Done") { close() }
                    .buttonStyle(.borderedProminent)
            }

        default:
            HStack {
                Button("Cancel", role: .cancel) {
                    syncManager.cancelPairing(activeRequestID)
                }
                Spacer()
                Button("Open Device Sync") { openSettings() }
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func close() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func retry(_ session: PairingSession) {
        let peer = DiscoveredSyncPeer(
            id: session.peerID,
            deviceID: session.peerID,
            name: session.peerName,
            platform: session.platform
        )
        let newID = syncManager.requestPair(with: peer)
        activeRequestID = newID
    }
}
