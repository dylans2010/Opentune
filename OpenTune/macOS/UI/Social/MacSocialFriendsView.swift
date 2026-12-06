import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialFriendsView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter

    let onSelectSection: (MacSocialSection) -> Void

    @State private var searchQuery = ""
    @State private var searchResults: [SocialUserProfile] = []
    @State private var isSearching = false
    @State private var requestNote = ""

    @State private var editingNicknameFriend: Friendship?
    @State private var nicknameDraft = ""
    @State private var pendingRemoveFriend: Friendship?
    @State private var pendingBlockUserId: String?
    @State private var pendingReportUserId: String?
    @State private var reportReason: ModerationReport.Reason = .spam
    @State private var reportDetails = ""

    private var friendshipService: FriendshipService { socialCenter.ecosystem.friendshipService }
    private var profileService: UserProfileService { socialCenter.ecosystem.profileService }
    private var presenceService: PresenceService { socialCenter.ecosystem.presenceService }
    private var moderationService: ModerationService { socialCenter.ecosystem.moderationService }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                MacSocialHeader(
                    title: "Friends",
                    subtitle: "Manage friends, see live presence and Listening Status, and find listeners by username."
                )

                userSearchSection

                if !friendshipService.incomingRequests.isEmpty || !friendshipService.outgoingRequests.isEmpty {
                    friendRequestsSection
                }

                friendsListSection
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .alert("Set Friend Nickname", isPresented: Binding(
            get: { editingNicknameFriend != nil },
            set: { if !$0 { editingNicknameFriend = nil } }
        )) {
            TextField("Nickname", text: $nicknameDraft)
            Button("Cancel", role: .cancel) { editingNicknameFriend = nil }
            Button("Save") {
                guard let friend = editingNicknameFriend else { return }
                let trimmed = nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    do {
                        try await friendshipService.updateFriendshipMetadata(
                            friendUserId: friend.friendUserId,
                            nickname: trimmed.isEmpty ? nil : trimmed
                        )
                        socialCenter.showStatusBanner("Updated nickname")
                    } catch {
                        socialCenter.presentError(error)
                    }
                    editingNicknameFriend = nil
                }
            }
        }
        .confirmationDialog(
            "Remove Friend?",
            isPresented: Binding(
                get: { pendingRemoveFriend != nil },
                set: { if !$0 { pendingRemoveFriend = nil } }
            ),
            presenting: pendingRemoveFriend
        ) { friend in
            Button("Remove Friend", role: .destructive) {
                Task {
                    do {
                        try await friendshipService.removeFriendship(with: friend.friendUserId)
                        socialCenter.showStatusBanner("Friend removed")
                    } catch {
                        socialCenter.presentError(error)
                    }
                    pendingRemoveFriend = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingRemoveFriend = nil }
        } message: { _ in
            Text("You will no longer see each other's friends-only listening activity or presence.")
        }
        .confirmationDialog(
            "Block User?",
            isPresented: Binding(
                get: { pendingBlockUserId != nil },
                set: { if !$0 { pendingBlockUserId = nil } }
            ),
            presenting: pendingBlockUserId
        ) { uid in
            Button("Block User", role: .destructive) {
                Task {
                    do {
                        try await moderationService.blockUser(uid)
                        socialCenter.showStatusBanner("User blocked")
                    } catch {
                        socialCenter.presentError(error)
                    }
                    pendingBlockUserId = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingBlockUserId = nil }
        } message: { _ in
            Text("Blocked users cannot send you messages, friend requests, or invitations.")
        }
        .sheet(isPresented: Binding(
            get: { pendingReportUserId != nil },
            set: { if !$0 { pendingReportUserId = nil } }
        )) {
            reportUserSheet
        }
    }

    // MARK: - User Search

    private var userSearchSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Find Listeners")
                .font(MacType.sectionHeading)

            HStack(spacing: MacSpacing.sm) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(MacTheme.subtle)
                    TextField("Search by @username…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            Task { await performUserSearch() }
                        }
                }
                .padding(.horizontal, MacSpacing.sm)
                .padding(.vertical, 7)
                .macGlassCard(cornerRadius: MacRadius.sm, interactive: true)

                Button("Search") {
                    Task { await performUserSearch() }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
            }

            if isSearching {
                ProgressView("Searching…")
                    .controlSize(.small)
            } else if !searchResults.isEmpty {
                VStack(spacing: MacSpacing.xs) {
                    ForEach(searchResults) { profile in
                        HStack(spacing: MacSpacing.sm) {
                            MacSocialAvatarView(url: profile.avatarURL, name: profile.displayName, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.displayName)
                                    .font(MacType.songTitle)
                                Text("@\(profile.username)")
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.textAccent)
                            }
                            Spacer()

                            if friendshipService.isFriend(profile.id) {
                                Label("Friends", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.success)
                            } else if profile.id != socialCenter.currentUser?.uid {
                                Button("Add Friend") {
                                    Task {
                                        do {
                                            _ = try await friendshipService.sendFriendRequest(
                                                to: profile.id,
                                                message: requestNote.isEmpty ? nil : requestNote
                                            )
                                            socialCenter.showStatusBanner("Friend request sent to @\(profile.username)")
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                                .buttonStyle(MacGlassButtonStyle(prominent: true))
                            }
                        }
                        .padding(MacSpacing.sm)
                        .macGlassCard(cornerRadius: MacRadius.sm)
                        .contextMenu {
                            Button("Block User", role: .destructive) {
                                pendingBlockUserId = profile.id
                            }
                            Button("Report User") {
                                pendingReportUserId = profile.id
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Friend Requests

    private var friendRequestsSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Friend Requests")
                .font(MacType.sectionHeading)

            if !friendshipService.incomingRequests.isEmpty {
                Text("Incoming")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacTheme.subtle)

                ForEach(friendshipService.incomingRequests) { request in
                    HStack(spacing: MacSpacing.sm) {
                        MacSocialAvatarView(
                            url: profileService.observedProfiles[request.fromUserId]?.avatarURL,
                            name: profileService.observedProfiles[request.fromUserId]?.displayName ?? request.fromUserId,
                            size: 36
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profileService.observedProfiles[request.fromUserId]?.displayName ?? request.fromUserId)
                                .font(MacType.songTitle)
                            if let msg = request.message, !msg.isEmpty {
                                Text(msg)
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.subtle)
                            }
                        }
                        Spacer()
                        Button("Accept") {
                            Task {
                                do {
                                    try await friendshipService.acceptFriendRequest(requestId: request.id)
                                    socialCenter.showStatusBanner("Friend request accepted")
                                } catch {
                                    socialCenter.presentError(error)
                                }
                            }
                        }
                        .buttonStyle(MacGlassButtonStyle(prominent: true))

                        Button("Decline") {
                            Task {
                                do {
                                    try await friendshipService.declineFriendRequest(requestId: request.id)
                                } catch {
                                    socialCenter.presentError(error)
                                }
                            }
                        }
                        .buttonStyle(MacGlassButtonStyle())
                    }
                    .padding(MacSpacing.sm)
                    .macGlassCard(cornerRadius: MacRadius.sm)
                }
            }

            if !friendshipService.outgoingRequests.isEmpty {
                Text("Sent")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacTheme.subtle)
                    .padding(.top, MacSpacing.xs)

                ForEach(friendshipService.outgoingRequests) { request in
                    HStack(spacing: MacSpacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profileService.observedProfiles[request.toUserId]?.displayName ?? request.toUserId)
                                .font(MacType.songTitle)
                            Text("Pending · \(request.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(MacTheme.subtle)
                        }
                        Spacer()
                        Button("Cancel Request") {
                            Task {
                                do {
                                    try await friendshipService.cancelFriendRequest(requestId: request.id)
                                } catch {
                                    socialCenter.presentError(error)
                                }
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

    // MARK: - Friends List

    private var friendsListSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Your Friends (\(friendshipService.friendships.count))")
                .font(MacType.sectionHeading)

            if friendshipService.friendships.isEmpty {
                ContentUnavailableView(
                    "No Friends Yet",
                    systemImage: "person.2",
                    description: Text("Search for a username above to send your first friend request.")
                )
                .frame(maxWidth: .infinity, minHeight: 180)
                .macGlassCard(cornerRadius: MacRadius.md)
            } else {
                LazyVStack(spacing: MacSpacing.xs) {
                    ForEach(friendshipService.friendships) { friendship in
                        friendRow(friendship)
                    }
                }
            }
        }
    }

    private func friendRow(_ friendship: Friendship) -> some View {
        let profile = profileService.observedProfiles[friendship.friendUserId]
        let presence = presenceService.friendPresences[friendship.friendUserId]
        let listening = socialCenter.friendListeningStatuses[friendship.friendUserId] ?? presence?.listeningStatus
        let displayName = friendship.nickname ?? profile?.displayName ?? friendship.friendUserId

        return HStack(spacing: MacSpacing.sm) {
            ZStack(alignment: .bottomTrailing) {
                MacSocialAvatarView(url: profile?.avatarURL, name: displayName, size: 42)
                Circle()
                    .fill(presenceColor(presence?.state ?? .offline))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(MacTheme.background, lineWidth: 2))
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .font(MacType.songTitle)
                    if friendship.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                    }
                    if let username = profile?.username, !username.isEmpty {
                        Text("@\(username)")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    }
                }

                if let track = listening?.track {
                    HStack(spacing: 5) {
                        if listening?.isPlaying == true {
                            MacLiveEqualizerView(isAnimating: true, color: MacTheme.accent, barWidth: 2, maxHeight: 10)
                        } else {
                            Image(systemName: "pause.fill")
                                .font(.caption2)
                                .foregroundStyle(MacTheme.subtle)
                        }
                        Text("\(track.title) — \(track.artist)")
                            .font(.caption)
                            .foregroundStyle(MacTheme.textAccent)
                            .lineLimit(1)
                    }
                } else {
                    Text(presenceLabel(presence?.state ?? .offline))
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                }
            }

            Spacer()

            HStack(spacing: MacSpacing.xs) {
                if let listening, listening.track != nil {
                    Menu("Listen Along") {
                        Button("Listen Along (Read-Only)") {
                            Task { await startListenAlong(friendId: friendship.friendUserId, status: listening, mode: .readOnlyListener) }
                        }
                        Button("Listen Along (Collaborative)") {
                            Task { await startListenAlong(friendId: friendship.friendUserId, status: listening, mode: .collaborative) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .padding(.horizontal, MacSpacing.sm)
                    .padding(.vertical, 6)
                    .macGlassCapsule(tint: MacTheme.accent.opacity(0.14), interactive: true)
                }

                Button("Message") {
                    Task {
                        do {
                            let conv = try await socialCenter.ecosystem.messagingService.createOrGetDirectConversation(with: friendship.friendUserId)
                            socialCenter.routeDeepLink(.conversation(conversationId: conv.id, messageId: nil))
                            onSelectSection(.messages)
                        } catch {
                            socialCenter.presentError(error)
                        }
                    }
                }
                .buttonStyle(MacGlassButtonStyle())
            }
        }
        .padding(MacSpacing.sm)
        .macGlassCard(cornerRadius: MacRadius.md)
        .contextMenu {
            Button(friendship.isFavorite ? "Remove from Favorites" : "Mark as Favorite") {
                Task {
                    do {
                        try await friendshipService.updateFriendshipMetadata(
                            friendUserId: friendship.friendUserId,
                            isFavorite: !friendship.isFavorite
                        )
                    } catch {
                        socialCenter.presentError(error)
                    }
                }
            }
            Button("Set Nickname…") {
                nicknameDraft = friendship.nickname ?? ""
                editingNicknameFriend = friendship
            }
            Divider()
            Button("Remove Friend", role: .destructive) {
                pendingRemoveFriend = friendship
            }
            Button("Block User", role: .destructive) {
                pendingBlockUserId = friendship.friendUserId
            }
            Button("Report User") {
                pendingReportUserId = friendship.friendUserId
            }
        }
    }

    private var reportUserSheet: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("Report User")
                .font(MacType.sectionHeading)

            Picker("Reason", selection: $reportReason) {
                ForEach(ModerationReport.Reason.allCases, id: \.self) { reason in
                    Text(reason.rawValue.capitalized).tag(reason)
                }
            }

            TextField("Additional details (optional)", text: $reportDetails)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("Cancel") { pendingReportUserId = nil }
                Button("Submit Report", role: .destructive) {
                    guard let uid = pendingReportUserId else { return }
                    Task {
                        do {
                            _ = try await moderationService.submitReport(
                                targetType: .user,
                                targetId: uid,
                                reason: reportReason,
                                details: reportDetails.isEmpty ? nil : reportDetails
                            )
                            socialCenter.showStatusBanner("Report submitted")
                        } catch {
                            socialCenter.presentError(error)
                        }
                        reportDetails = ""
                        pendingReportUserId = nil
                    }
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 400)
    }

    private func presenceColor(_ state: UserPresence.OnlineState) -> Color {
        switch state {
        case .online: return MacTheme.success
        case .away: return .orange
        case .offline: return MacTheme.subtle.opacity(0.6)
        }
    }

    private func presenceLabel(_ state: UserPresence.OnlineState) -> String {
        switch state {
        case .online: return "Online"
        case .away: return "Away"
        case .offline: return "Offline"
        }
    }

    private func performUserSearch() async {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            searchResults = try await socialCenter.ecosystem.userDiscoveryService.searchUsers(query: trimmed)
        } catch {
            socialCenter.presentError(error)
        }
    }

    private func startListenAlong(
        friendId: String,
        status: ListeningStatusSnapshot,
        mode: ListenAlongMode
    ) async {
        do {
            _ = try await socialCenter.ecosystem.listenAlongService.requestListenAlong(
                hostUserId: friendId,
                statusSnapshot: status,
                mode: mode
            )
            socialCenter.showStatusBanner("Listen Along active")
        } catch {
            socialCenter.presentError(error)
        }
    }
}
