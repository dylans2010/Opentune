import AppKit
import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialInvitationsView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter

    let onSelectSection: (MacSocialSection) -> Void

    @State private var tokenInput = ""

    private var invitationService: InvitationService { socialCenter.ecosystem.invitationService }
    private var notificationService: SocialNotificationService { socialCenter.ecosystem.notificationService }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                MacSocialHeader(
                    title: "Invitations & Inbox",
                    subtitle: "Accept invitations, approve Listen Along requests, and review social notifications."
                ) {
                    if notificationService.unreadCount > 0 {
                        Button("Mark All Read") {
                            Task {
                                do {
                                    try await notificationService.markAllAsRead()
                                } catch {
                                    socialCenter.presentError(error)
                                }
                            }
                        }
                        .buttonStyle(MacGlassButtonStyle())
                    }
                }

                // Redeem by Token
                HStack(spacing: MacSpacing.sm) {
                    TextField("Redeem invitation token…", text: $tokenInput)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await redeemByToken() } }
                    Button("Redeem") {
                        Task { await redeemByToken() }
                    }
                    .buttonStyle(MacGlassButtonStyle(prominent: true))
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                // Incoming Listen Along Requests
                if !socialCenter.incomingListenAlongRequests.isEmpty {
                    VStack(alignment: .leading, spacing: MacSpacing.sm) {
                        Text("Listen Along Requests")
                            .font(MacType.sectionHeading)

                        ForEach(socialCenter.incomingListenAlongRequests) { req in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(req.requesterDisplayName)
                                        .font(MacType.songTitle)
                                    Text("Requested to Listen Along (\(req.requestedMode == .collaborative ? "Collaborative" : "Read-Only"))")
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                                Spacer()
                                Button("Approve") {
                                    Task {
                                        do {
                                            _ = try await socialCenter.ecosystem.listenAlongService.approveRequest(requestId: req.id)
                                            socialCenter.showStatusBanner("Approved Listen Along request")
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                                .buttonStyle(MacGlassButtonStyle(prominent: true))

                                Button("Decline") {
                                    Task { try? await socialCenter.ecosystem.listenAlongService.declineRequest(requestId: req.id) }
                                }
                                .buttonStyle(MacGlassButtonStyle())
                            }
                            .padding(MacSpacing.sm)
                            .macGlassCard(cornerRadius: MacRadius.sm)
                        }
                    }
                }

                // Incoming Invitations
                VStack(alignment: .leading, spacing: MacSpacing.sm) {
                    Text("Incoming Invitations (\(invitationService.incomingInvitations.count))")
                        .font(MacType.sectionHeading)

                    if invitationService.incomingInvitations.isEmpty {
                        Text("No incoming invitations.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                            .padding(MacSpacing.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .macGlassCard(cornerRadius: MacRadius.md)
                    } else {
                        ForEach(invitationService.incomingInvitations) { inv in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(inv.targetTitle)
                                        .font(MacType.songTitle)
                                    Text("\(kindLabel(inv.kind)) · \(inv.status.rawValue.capitalized)")
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                                Spacer()
                                if inv.status == .pending {
                                    Button("Accept") {
                                        Task { await acceptInvitation(inv) }
                                    }
                                    .buttonStyle(MacGlassButtonStyle(prominent: true))

                                    Button("Decline") {
                                        Task {
                                            do {
                                                try await invitationService.declineInvitation(invitationId: inv.id)
                                            } catch {
                                                socialCenter.presentError(error)
                                            }
                                        }
                                    }
                                    .buttonStyle(MacGlassButtonStyle())
                                }
                            }
                            .padding(MacSpacing.sm)
                            .macGlassCard(cornerRadius: MacRadius.sm)
                        }
                    }
                }

                // Outgoing Invitations
                if !invitationService.outgoingInvitations.isEmpty {
                    VStack(alignment: .leading, spacing: MacSpacing.sm) {
                        Text("Sent Invitations (\(invitationService.outgoingInvitations.count))")
                            .font(MacType.sectionHeading)

                        ForEach(invitationService.outgoingInvitations) { inv in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(inv.targetTitle)
                                        .font(MacType.songTitle)
                                    Text("\(kindLabel(inv.kind)) · \(inv.status.rawValue.capitalized)")
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                                Spacer()
                                if let url = invitationService.universalLink(for: inv) {
                                    Button("Copy Link") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                        socialCenter.showStatusBanner("Invitation link copied")
                                    }
                                    .buttonStyle(MacGlassButtonStyle())
                                }
                                if inv.status == .pending {
                                    Button("Revoke", role: .destructive) {
                                        Task {
                                            do {
                                                try await invitationService.revokeInvitation(invitationId: inv.id)
                                            } catch {
                                                socialCenter.presentError(error)
                                            }
                                        }
                                    }
                                    .buttonStyle(MacGlassButtonStyle())
                                }
                            }
                            .padding(MacSpacing.sm)
                            .macGlassCard(cornerRadius: MacRadius.sm)
                        }
                    }
                }

                // Notifications Inbox
                VStack(alignment: .leading, spacing: MacSpacing.sm) {
                    Text("Notifications (\(notificationService.notifications.count))")
                        .font(MacType.sectionHeading)

                    if notificationService.notifications.isEmpty {
                        ContentUnavailableView(
                            "No Notifications",
                            systemImage: "bell",
                            description: Text("Friend requests, playlist updates, and Blend notifications will appear here.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 150)
                        .macGlassCard(cornerRadius: MacRadius.md)
                    } else {
                        LazyVStack(spacing: MacSpacing.xs) {
                            ForEach(notificationService.notifications) { item in
                                HStack(spacing: MacSpacing.sm) {
                                    Circle()
                                        .fill(item.isRead ? Color.clear : MacTheme.accent)
                                        .frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(MacType.songTitle)
                                        Text(item.body)
                                            .font(.caption)
                                            .foregroundStyle(MacTheme.subtle)
                                        Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption2)
                                            .foregroundStyle(MacTheme.tertiaryText)
                                    }
                                    Spacer()
                                    Button("Open") {
                                        Task {
                                            if !item.isRead {
                                                try? await notificationService.markAsRead(notificationId: item.id)
                                            }
                                        }
                                        let link = notificationService.deepLink(for: item)
                                        socialCenter.routeDeepLink(link)
                                        if let target = socialCenter.requestedSection {
                                            onSelectSection(target)
                                        }
                                    }
                                    .buttonStyle(MacGlassButtonStyle())
                                }
                                .padding(MacSpacing.sm)
                                .macGlassCard(cornerRadius: MacRadius.sm)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .onAppear { handlePendingDeepLinkIfNeeded() }
        .onChange(of: socialCenter.pendingDeepLink) { _, _ in handlePendingDeepLinkIfNeeded() }
    }

    private func handlePendingDeepLinkIfNeeded() {
        if case .invitation(let token) = socialCenter.pendingDeepLink {
            _ = socialCenter.consumeDeepLink()
            tokenInput = token
            Task { await redeemByToken() }
        }
    }

    private func acceptInvitation(_ inv: SocialInvitation) async {
        do {
            let result = try await invitationService.redeemInvitation(invitationId: inv.id, token: inv.token)
            routeRedeemed(result)
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func redeemByToken() async {
        let trimmed = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let result = try await invitationService.redeemInvitation(token: trimmed)
            tokenInput = ""
            routeRedeemed(result)
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func routeRedeemed(_ result: RedeemedInvitationResult) {
        socialCenter.showStatusBanner("Accepted invitation to \(result.targetTitle)")
        switch result.kind {
        case .listeningSession:
            socialCenter.routeDeepLink(.sharedSession(sessionId: result.targetId, joinCode: nil))
            onSelectSection(.sharedPlaylists)
        case .collaborativePlaylist:
            socialCenter.routeDeepLink(.collaborativePlaylist(playlistId: result.targetId))
            onSelectSection(.collaborativePlaylists)
        case .musicRoom:
            socialCenter.routeDeepLink(.musicRoom(roomId: result.targetId))
            onSelectSection(.musicRooms)
        case .blend:
            socialCenter.routeDeepLink(.blend(blendId: result.targetId))
            onSelectSection(.blend)
        case .groupDiscovery:
            socialCenter.routeDeepLink(.groupDiscovery(sessionId: result.targetId))
            onSelectSection(.groupDiscovery)
        }
    }

    private func kindLabel(_ kind: InvitationKind) -> String {
        switch kind {
        case .listeningSession: return "Shared Playlist"
        case .collaborativePlaylist: return "Collaborative Playlist"
        case .musicRoom: return "Music Room"
        case .blend: return "Blend"
        case .groupDiscovery: return "Group Discovery"
        }
    }
}
