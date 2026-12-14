import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct SocialInvitationsView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var tokenInput = ""
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var invitationService: InvitationService { socialCenter.ecosystem.invitationService }

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if let statusMessage {
                Section {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.textAccent)
                }
            }

            Section("Redeem Invite Token") {
                HStack {
                    TextField("Paste invite token", text: $tokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Redeem") {
                        redeem(invitationId: nil, token: tokenInput.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            let incoming = invitationService.filterActive(invitationService.incomingInvitations)
            Section("Incoming Invitations (\(incoming.count))") {
                if incoming.isEmpty {
                    ContentUnavailableView {
                        Label("No Pending Invitations", systemImage: "envelope.open")
                    } description: {
                        Text("Invitations to Shared Playlists, Blends, Collaborative Playlists, and Music Rooms appear here.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(incoming) { invite in
                        VStack(alignment: .leading, spacing: AppSpacing.xs) {
                            Text(invite.targetTitle).font(.body.weight(.semibold))
                            Text("\(inviteKindTitle(invite.kind)) · From \(invite.inviterUserId)")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                            HStack(spacing: AppSpacing.sm) {
                                Button("Accept") {
                                    redeem(invitationId: invite.id, token: invite.token)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("Decline", role: .destructive) {
                                    Task {
                                        do {
                                            try await invitationService.declineInvitation(invitationId: invite.id)
                                        } catch {
                                            errorMessage = SocialErrorMessage.localized(error)
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            let outgoing = invitationService.filterActive(invitationService.outgoingInvitations)
            if !outgoing.isEmpty {
                Section("Sent Invitations (\(outgoing.count))") {
                    ForEach(outgoing) { invite in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(invite.targetTitle).font(.body.weight(.medium))
                                Text("\(inviteKindTitle(invite.kind)) · \(invite.status.rawValue.capitalized)")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Spacer()
                            if let link = invitationService.universalLink(for: invite) {
                                ShareLink(item: link) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                            Button("Revoke", role: .destructive) {
                                Task {
                                    do {
                                        try await invitationService.revokeInvitation(invitationId: invite.id)
                                    } catch {
                                        errorMessage = SocialErrorMessage.localized(error)
                                    }
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .navigationTitle("Invitations")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func redeem(invitationId: String?, token: String?) {
        errorMessage = nil
        Task {
            do {
                let result = try await invitationService.redeemInvitation(invitationId: invitationId, token: token)
                tokenInput = ""
                statusMessage = "Joined \(result.targetTitle)."
                switch result.kind {
                case .listeningSession:
                    openSocial?(.sharedPlaylistSession(id: result.targetId))
                case .collaborativePlaylist:
                    openSocial?(.collaborativePlaylist(id: result.targetId))
                case .musicRoom:
                    openSocial?(.musicRoomDetail(id: result.targetId))
                case .blend:
                    openSocial?(.blendDetail(id: result.targetId))
                case .groupDiscovery:
                    openSocial?(.groupDiscoverySession(id: result.targetId))
                }
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func inviteKindTitle(_ kind: InvitationKind) -> String {
        switch kind {
        case .listeningSession: return String(localized: "Shared Playlist")
        case .collaborativePlaylist: return String(localized: "Collaborative Playlist")
        case .musicRoom: return String(localized: "Music Room")
        case .blend: return String(localized: "Blend")
        case .groupDiscovery: return String(localized: "Group Discovery")
        }
    }
}

struct SocialNotificationsView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var errorMessage: String?

    private var notificationService: SocialNotificationService { socialCenter.ecosystem.notificationService }

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if notificationService.notifications.isEmpty {
                ContentUnavailableView {
                    Label("No Notifications", systemImage: "bell.slash")
                } description: {
                    Text("Friend requests, messages, playlist updates, and session invites will appear here.")
                }
                .listRowBackground(Color.clear)
            } else {
                ForEach(notificationService.notifications) { item in
                    Button {
                        handleTap(item)
                    } label: {
                        HStack(alignment: .top, spacing: AppSpacing.sm) {
                            Circle()
                                .fill(item.isRead ? Color.clear : AppTheme.accent)
                                .frame(width: 8, height: 8)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.subheadline.weight(item.isRead ? .regular : .semibold))
                                    .foregroundStyle(AppTheme.primaryText)
                                Text(item.body)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                Text(item.createdAt, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if notificationService.unreadCount > 0 {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Mark All Read") {
                        Task {
                            do {
                                try await notificationService.markAllAsRead()
                            } catch {
                                errorMessage = SocialErrorMessage.localized(error)
                            }
                        }
                    }
                }
            }
        }
    }

    private func handleTap(_ item: SocialNotificationItem) {
        Task { try? await notificationService.markAsRead(notificationId: item.id) }
        let link = notificationService.deepLink(for: item)
        if let url = socialCenter.ecosystem.deepLinkParser.customSchemeURL(for: link) {
            _ = socialCenter.handle(url: url)
        } else {
            openSocial?(.hub)
        }
    }
}
