import OpenTuneCore
import SwiftUI

/// Window-level pairing sheet for iOS. Pairing requests are global, so they
/// survive tab changes and are never re-created by a Device Sync screen.
struct DevicePairRequestView: View {
    @EnvironmentObject private var localSync: LocalSyncManager
    @Environment(\.dismiss) private var dismiss

    let requestID: String
    @State private var activeRequestID: String

    init(requestID: String) {
        self.requestID = requestID
        _activeRequestID = State(initialValue: requestID)
    }

    private var session: PairingSession? {
        localSync.pairingSession(id: activeRequestID)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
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
                        .foregroundStyle(AppTheme.subtle)
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                Spacer(minLength: 0)
            }
            .padding(AppSpacing.lg)
            .background(AppTheme.background)
            .navigationTitle("Device Pairing")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if session?.state.isTerminal != false {
                        Button("Close") { dismiss() }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            Image(systemName: symbolName)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 58, height: 58)
                .background(AppTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text("\(deviceType) • Device Sync")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            }
            Spacer()
        }
    }

    private var title: String {
        guard let session else { return "Pairing" }
        return session.direction == .incoming
            ? "Pair with \(session.peerName)?"
            : "Pair with \(session.peerName)"
    }

    private var symbolName: String {
        session?.platform == .macOS ? "laptopcomputer" : "iphone"
    }

    private var deviceType: String {
        session?.platform == .macOS ? "Mac" : "iPhone or iPad"
    }

    private func statusRow(_ session: PairingSession) -> some View {
        HStack(spacing: AppSpacing.xs) {
            switch session.state {
            case .paired, .connected:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed, .rejected, .expired, .cancelled:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            case .awaitingApproval:
                Image(systemName: "lock.shield").foregroundStyle(AppTheme.accent)
            default:
                ProgressView().controlSize(.small)
            }
            Text(session.state.title)
                .font(.subheadline.weight(.medium))
            Spacer()
        }
    }

    private func verificationCode(_ session: PairingSession) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Verification Code")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.subtle)
                .textCase(.uppercase)
            Text(session.verificationCode.isEmpty ? "------" : session.verificationCode)
                .font(.system(size: 36, weight: .semibold, design: .monospaced))
                .tracking(8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, AppSpacing.md)
                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
            Text(session.direction == .incoming
                 ? "Confirm this code matches the one shown on \(session.peerName) before you pair."
                 : "Make sure \(session.peerName) shows this same code, then approve there.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.sm)
        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
    }

    @ViewBuilder
    private func actions(_ session: PairingSession) -> some View {
        switch session.state {
        case .awaitingApproval:
            if session.direction == .incoming {
                HStack {
                    Button("Decline", role: .cancel) {
                        localSync.rejectPairing(activeRequestID)
                    }
                    Spacer()
                    Button("Pair") {
                        localSync.approvePairing(activeRequestID)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.accent)
                }
            } else {
                HStack {
                    Button("Cancel", role: .cancel) {
                        localSync.cancelPairing(activeRequestID)
                    }
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text("Waiting for \(session.peerName)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

        case .paired, .connected:
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.accent)
            }

        case .rejected, .failed, .expired, .cancelled:
            HStack {
                if session.direction == .outgoing {
                    Button("Retry") { retry(session) }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }

        default:
            HStack {
                Button("Cancel", role: .cancel) {
                    localSync.cancelPairing(activeRequestID)
                }
                Spacer()
                ProgressView().controlSize(.small)
            }
        }
    }

    private func retry(_ session: PairingSession) {
        let peer = DiscoveredSyncPeer(
            id: session.peerID,
            deviceID: session.peerID,
            name: session.peerName,
            platform: session.platform
        )
        activeRequestID = localSync.requestPair(with: peer)
    }
}
