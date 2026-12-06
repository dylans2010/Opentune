import OpenSocialKit
import OpenTuneCore
import SwiftUI
import UIKit

// MARK: - Shared Social UI Helpers

struct SocialErrorBanner: View {
    let message: String
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
                .foregroundStyle(AppTheme.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(AppTheme.subtle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss error")
        }
        .padding(AppSpacing.sm)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
    }
}

struct SocialQRCodeView: View {
    let url: URL
    var size: CGFloat = 200

    var body: some View {
        Group {
            if let cgImage = QRCodeGenerator.generate(from: url) {
                Image(uiImage: UIImage(cgImage: cgImage))
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .padding(AppSpacing.sm)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                    .accessibilityLabel("QR code for \(url.absoluteString)")
            } else {
                ContentUnavailableView("QR Code Unavailable", systemImage: "qrcode")
            }
        }
    }
}

struct SocialAvatarView: View {
    let url: URL?
    let initials: String
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let url {
                Artwork(url: url.absoluteString, size: Int(size * 2), circle: true)
                    .frame(width: size, height: size)
            } else {
                ZStack {
                    Circle().fill(AppTheme.accent.opacity(0.18))
                    Text(initials.prefix(2).uppercased())
                        .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                        .foregroundStyle(AppTheme.textAccent)
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Social Hub

struct SocialHubView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var errorMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var profile: SocialUserProfile? { ecosystem.profileService.currentProfile }
    private var friendships: [Friendship] { ecosystem.friendshipService.friendships }
    private var unreadNotifications: Int { ecosystem.notificationService.unreadCount }
    private var incomingInvitesCount: Int {
        ecosystem.invitationService.filterActive(ecosystem.invitationService.incomingInvitations).count
    }
    private var unreadMessagesCount: Int {
        ecosystem.messagingService.conversations.reduce(0) { $0 + $1.unreadCount }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AppSpacing.lg) {
                if let errorMessage {
                    SocialErrorBanner(message: errorMessage) {
                        self.errorMessage = nil
                    }
                    .padding(.horizontal)
                }

                accountHeaderCard
                    .padding(.horizontal)

                if let session = socialCenter.activeSharedSession {
                    activeSessionBanner(session)
                        .padding(.horizontal)
                } else if ecosystem.sharePlayService.isSharePlayActive {
                    sharePlayBanner
                        .padding(.horizontal)
                }

                liveFriendsSection

                quickNavigationGrid
                    .padding(.horizontal)
            }
            .padding(.vertical, AppSpacing.md)
        }
        .background(AppTheme.background)
        .navigationTitle("Social")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    Haptics.selection()
                    openSocial?(.notifications)
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "bell")
                            .font(.body.weight(.semibold))
                        if unreadNotifications > 0 {
                            Circle()
                                .fill(AppTheme.accent)
                                .frame(width: 8, height: 8)
                                .offset(x: 3, y: -3)
                        }
                    }
                }
                .accessibilityLabel(unreadNotifications > 0 ? "Notifications, \(unreadNotifications) unread" : "Notifications")

                Button {
                    Haptics.selection()
                    openSocial?(.settings)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("Social Settings")
            }
        }
    }

    private var accountHeaderCard: some View {
        NavigationLink(value: SocialDestination.account) {
            HStack(spacing: AppSpacing.md) {
                if let user = socialCenter.currentUser {
                    let display = profile?.displayName.isEmpty == false
                        ? (profile?.displayName ?? "")
                        : (user.displayName ?? (user.isAnonymous ? "Guest Listener" : "OpenTune Listener"))
                    SocialAvatarView(url: profile?.avatarURL ?? user.photoURL, initials: display, size: 54)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(display)
                            .font(.headline)
                            .foregroundStyle(AppTheme.primaryText)
                        if let username = profile?.username, !username.isEmpty {
                            Text("@\(username)")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textAccent)
                        } else if user.isAnonymous {
                            Text("Guest Session · Tap to upgrade account")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        } else {
                            Text(user.email ?? "Manage account & profile")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                } else {
                    ZStack {
                        Circle().fill(AppTheme.accent.opacity(0.16))
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.title2)
                            .foregroundStyle(AppTheme.textAccent)
                    }
                    .frame(width: 54, height: 54)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sign In to OpenTune Social")
                            .font(.headline)
                            .foregroundStyle(AppTheme.primaryText)
                        Text("Sign in with Apple, Email, or join as a Guest for Shared Playlists, Friends, Blend & Rooms.")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
            }
            .padding(AppSpacing.md)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func activeSessionBanner(_ session: SharedPlaylistSession) -> some View {
        NavigationLink(value: SocialDestination.sharedPlaylistSession(id: session.id)) {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: "waveform.circle.fill")
                    .font(.title2)
                    .foregroundStyle(AppTheme.textAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Shared Playlist")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                    Text(session.title)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                    Text("\(session.participants.filter(\.isConnected).count) listening · Code \(session.joinCode)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
            }
            .padding(AppSpacing.md)
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous),
                tint: AppTheme.accent.opacity(0.18),
                interactive: true
            )
        }
        .buttonStyle(.plain)
    }

    private var sharePlayBanner: some View {
        NavigationLink(value: SocialDestination.sharedPlaylists) {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: "shareplay")
                    .font(.title2)
                    .foregroundStyle(AppTheme.textAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("SharePlay Active")
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                    Text("\(ecosystem.sharePlayService.activeParticipantIds.count) participants synced via FaceTime")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
            }
            .padding(AppSpacing.md)
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous),
                tint: AppTheme.accent.opacity(0.18),
                interactive: true
            )
        }
        .buttonStyle(.plain)
    }

    private var liveFriendsSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                SectionTitle(title: "Friends & Listening Activity")
                NavigationLink(value: SocialDestination.friends) {
                    Text("See All")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                }
            }
            .padding(.horizontal)

            let activeFriends = friendships.compactMap { friendship -> (Friendship, ListeningStatusSnapshot)? in
                guard let status = socialCenter.friendListeningStatuses[friendship.friendUserId],
                      status.track != nil else { return nil }
                return (friendship, status)
            }

            if activeFriends.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(friendships.isEmpty ? "No friends connected yet" : "No friends currently broadcasting")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                    Text("Add friends to see what they're playing in real time and tap Listen Along to tune in together.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(AppSpacing.md)
                .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                .padding(.horizontal)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: AppSpacing.md) {
                        ForEach(activeFriends, id: \.0.id) { friendship, status in
                            liveFriendCard(friendship: friendship, status: status)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    private func liveFriendCard(friendship: Friendship, status: ListeningStatusSnapshot) -> some View {
        let friendProfile = ecosystem.profileService.observedProfiles[friendship.friendUserId]
        let name = friendship.nickname ?? friendProfile?.displayName ?? friendship.friendUserId
        return VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xs) {
                SocialAvatarView(url: friendProfile?.avatarURL, initials: name, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Text(status.isPlaying ? "Listening now" : "Paused")
                        .font(.caption2)
                        .foregroundStyle(status.isPlaying ? AppTheme.textAccent : AppTheme.subtle)
                }
            }
            if let track = status.track {
                Text(track.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(1)
            }
            Button {
                Haptics.impact(.light)
                Task {
                    do {
                        _ = try await ecosystem.listenAlongService.requestListenAlong(
                            hostUserId: friendship.friendUserId,
                            statusSnapshot: status
                        )
                        if let sessionId = status.activeSessionId {
                            openSocial?(.sharedPlaylistSession(id: sessionId))
                        }
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            } label: {
                Label("Listen Along", systemImage: "headphones")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(width: 190)
        .padding(AppSpacing.sm)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
    }

    private var quickNavigationGrid: some View {
        let columns = [GridItem(.flexible(), spacing: AppSpacing.sm), GridItem(.flexible(), spacing: AppSpacing.sm)]
        return VStack(alignment: .leading, spacing: AppSpacing.sm) {
            SectionTitle(title: "Explore Social")

            LazyVGrid(columns: columns, spacing: AppSpacing.sm) {
                hubTile(
                    title: "Friends",
                    subtitle: "\(friendships.count) connected",
                    icon: "person.2.fill",
                    badge: ecosystem.friendshipService.incomingRequests.count,
                    destination: .friends
                )
                hubTile(
                    title: "Messages",
                    subtitle: "Direct & group chat",
                    icon: "bubble.left.and.bubble.right.fill",
                    badge: unreadMessagesCount,
                    destination: .messages
                )
                hubTile(
                    title: "Shared Playlists",
                    subtitle: "Live synced listening",
                    icon: "music.note.list",
                    badge: socialCenter.activeSharedSession != nil ? 1 : 0,
                    destination: .sharedPlaylists
                )
                hubTile(
                    title: "Blend",
                    subtitle: "Taste compatibility",
                    icon: "circle.lefthalf.filled.righthalf.striped.horizontal",
                    badge: ecosystem.blendService.pendingInvitations.count,
                    destination: .blend
                )
                hubTile(
                    title: "Collaborative",
                    subtitle: "Co-edited playlists",
                    icon: "rectangle.stack.badge.person.crop",
                    badge: 0,
                    destination: .collaborativePlaylists
                )
                hubTile(
                    title: "Music Rooms",
                    subtitle: "Persistent hangouts",
                    icon: "hifispeaker.2.fill",
                    badge: 0,
                    destination: .musicRooms
                )
                hubTile(
                    title: "Group Discovery",
                    subtitle: "Vote on fresh picks",
                    icon: "sparkles.rectangle.stack.fill",
                    badge: 0,
                    destination: .groupDiscovery
                )
                hubTile(
                    title: "Music Drop",
                    subtitle: "Nearby sharing",
                    icon: "dot.radiowaves.left.and.right",
                    badge: ecosystem.musicDropService.pendingIncomingTransfers.count,
                    destination: .musicDrop
                )
                hubTile(
                    title: "Invitations",
                    subtitle: "Links & invites",
                    icon: "envelope.open.fill",
                    badge: incomingInvitesCount,
                    destination: .invitations
                )
                hubTile(
                    title: "Notifications",
                    subtitle: "Activity inbox",
                    icon: "bell.badge.fill",
                    badge: unreadNotifications,
                    destination: .notifications
                )
            }
        }
    }

    private func hubTile(
        title: String,
        subtitle: String,
        icon: String,
        badge: Int,
        destination: SocialDestination
    ) -> some View {
        NavigationLink(value: destination) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                    Spacer()
                    if badge > 0 {
                        Text("\(badge)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AppTheme.onAccentGlyph)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AppTheme.accent, in: Capsule())
                    }
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.md)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(badge > 0 ? "\(title), \(subtitle), \(badge) new" : "\(title), \(subtitle)")
    }
}
