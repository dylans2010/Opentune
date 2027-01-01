import OpenAuthKit
import SwiftUI

/// Settings → Your Plan → Patreon Membership. Patreon handles billing and
/// renewals. This section shows only server-verified state and provides
/// connect, refresh, optional external management and disconnect actions.
struct PKPatreonSectionView: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    @Environment(\.openURL) private var openURL
    @State private var manager = PKManager.shared
    @State private var webAuth = PKPatreonWebAuth()
    @State private var showDisconnectConfirm = false
    @State private var authTaskRunning = false

    var body: some View {
        if manager.hasKeyActivatedPlan {
            EmptyView()
        } else {
            content
        }
    }

    private var content: some View {
        Section {
            if !authManager.isAuthenticated {
                Text("Sign in to your Listenify account to connect Patreon.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                authenticatedContent
            }
        } header: {
            Text("Patreon Membership")
        } footer: {
            Text("Patreon manages payments, renewals and cancellation. Listenify checks your membership with Patreon and applies the mapped plan. Activation keys are not changed.")
        }
        .task {
            if authManager.isAuthenticated {
                await manager.loadPatreonStatusIfNeeded()
            }
        }
        .confirmationDialog(
            "Disconnect Patreon?",
            isPresented: $showDisconnectConfirm,
            titleVisibility: .visible
        ) {
            Button("Disconnect Patreon", role: .destructive) {
                Haptics.selection()
                Task { await manager.disconnectPatreon() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the Patreon membership from your Listenify account. Activation keys and other memberships are not changed.")
        }
    }

    @ViewBuilder
    private var authenticatedContent: some View {
        if let status = manager.patreonStatus {
            statusRows(status)

            if !status.configured && !status.isLinked {
                Label("Patreon linking is not available yet.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }

            if let notice = manager.patreonNotice {
                Label(notice, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = manager.patreonError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            actionButtons(status)
        } else if manager.isLoadingPatreon {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Checking Patreon connection…")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }
        } else if let error = manager.patreonError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
            Button {
                Haptics.selection()
                Task { await manager.loadPatreonStatus() }
            } label: {
                Label("Try Again", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("pk-patreon-retry-status")
        } else {
            Button {
                Haptics.selection()
                Task { await manager.loadPatreonStatus() }
            } label: {
                Label("Check Patreon Connection", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("pk-patreon-check")
        }
    }

    @ViewBuilder
    private func statusRows(_ status: PKPatreonStatus) -> some View {
        statusRow("Connection", connectionLabel(status))
        if let planID = status.verifiedPlanID {
            statusRow("Verified plan", manager.planName(for: planID))
        }
        if status.isLinked {
            statusRow("Patreon status", status.statusLabel)
            if let membership = status.membership {
                if status.status == "stale" || status.status == "pending_verification" || status.status == "error" {
                    Text("Membership status: \(displayMembershipStatus(membership.verificationStatus ?? status.status))")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if let verified = status.lastVerifiedDate {
                statusRow("Last verified", verified.formatted(date: .abbreviated, time: .shortened))
            } else {
                statusRow("Last verified", "Not yet verified")
            }
            if status.needsReauthorization {
                Label("Patreon needs you to reconnect. Your current access is kept until verification expires.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if status.status == "unknown_tier" {
                Label("Your Patreon tier is not mapped to a Listenify plan yet.", systemImage: "questionmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if status.status == "free_member" || status.status == "no_membership" || status.status == "cancelled" || status.status == "declined" {
                Text("Patreon did not confirm an active paid membership for this account. No Patreon plan is applied.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            } else if status.status == "stale" {
                Label("Verification is out of date. Refresh Membership to check again.", systemImage: "clock.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if status.status == "error" {
                Label("Could not verify with Patreon. Your existing access is kept until it expires.", systemImage: "wifi.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func actionButtons(_ status: PKPatreonStatus) -> some View {
        let busy = manager.isPatreonBusy || authTaskRunning

        if !status.isLinked || status.needsReauthorization {
            Button {
                Haptics.selection()
                connect()
            } label: {
                HStack(spacing: 10) {
                    Label(status.needsReauthorization ? "Reconnect Patreon" : "Connect Patreon", systemImage: "link")
                    if busy {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(busy || !status.configured)
            .accessibilityIdentifier("pk-patreon-connect")
        }

        if status.isLinked {
            Button {
                Haptics.selection()
                Task { await manager.refreshPatreonMembership() }
            } label: {
                HStack(spacing: 10) {
                    Label("Refresh Membership", systemImage: "arrow.clockwise")
                    if manager.isPatreonBusy || authTaskRunning {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(busy)
            .accessibilityIdentifier("pk-patreon-refresh")

            if let externalURL = externalManagementURL(status) {
                Button {
                    Haptics.selection()
                    openURL(externalURL)
                } label: {
                    Label("Manage Membership", systemImage: "safari")
                }
                .disabled(busy)
                .accessibilityIdentifier("pk-patreon-manage")
            }

            Button(role: .destructive) {
                Haptics.selection()
                showDisconnectConfirm = true
            } label: {
                Label("Disconnect Patreon", systemImage: "link.badge.plus")
            }
            .disabled(busy)
            .accessibilityIdentifier("pk-patreon-disconnect")
        }
    }

    private func statusRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(AppTheme.subtle)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(AppTheme.primaryText)
                .multilineTextAlignment(.trailing)
        }
        .font(.footnote)
    }

    private func connectionLabel(_ status: PKPatreonStatus) -> String {
        if status.needsReauthorization { return "Reconnect needed" }
        if status.isLinked { return "Connected" }
        return "Not connected"
    }

    private func displayMembershipStatus(_ raw: String) -> String {
        switch raw {
        case "verified": return "Verified"
        case "pending", "pending_verification": return "Pending verification"
        case "no_membership": return "No membership found"
        case "free_member": return "No paid membership"
        case "cancelled": return "Cancelled"
        case "declined": return "Payment declined"
        case "unknown_tier": return "Tier not mapped"
        case "reauthorization_required": return "Reconnect needed"
        case "error": return "Verification error"
        case "stale": return "Verification out of date"
        default: return raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// External management opens only when the build flag allows it and the
    /// admin-configured creator URL is an HTTPS Patreon creator page.
    private func externalManagementURL(_ status: PKPatreonStatus) -> URL? {
        guard PKConfiguration.shared.patreonManagementEnabled,
              let raw = status.creatorUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "patreon.com" || host == "www.patreon.com",
              url.path.count > 1 else { return nil }
        return url
    }

    private func connect() {
        guard !manager.isPatreonBusy, !authTaskRunning else { return }
        authTaskRunning = true
        Task { @MainActor in
            defer { authTaskRunning = false }
            guard let authorizeURL = await manager.startPatreonConnect() else { return }
            guard let callbackURL = URL(string: "listenify://patreon/complete") else {
                manager.handlePatreonAuthFailed()
                return
            }
            do {
                let callback = try await webAuth.authenticate(url: authorizeURL, callbackURL: callbackURL)
                await manager.handlePatreonCallback(url: callback)
            } catch PKPatreonAuthSessionError.cancelled {
                manager.handlePatreonAuthCancelled()
            } catch {
                manager.handlePatreonAuthFailed()
            }
        }
    }
}
