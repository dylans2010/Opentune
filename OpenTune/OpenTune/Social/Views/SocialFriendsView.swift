import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct SocialFriendsView: View {
    @EnvironmentObject private var socialCenter: SocialCenter
    @Environment(\.openSocial) private var openSocial

    @State private var searchQuery = ""
    @State private var searchResults: [SocialUserProfile] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var ecosystem: SocialEcosystem { socialCenter.ecosystem }
    private var friendships: [Friendship] { ecosystem.friendshipService.friendships }
    private var incomingRequests: [FriendRequest] { ecosystem.friendshipService.incomingRequests }
    private var outgoingRequests: [FriendRequest] { ecosystem.friendshipService.outgoingRequests }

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
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textAccent)
                }
            }

            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResultsSection
            }

            if !incomingRequests.isEmpty {
                Section("Incoming Requests (\(incomingRequests.count))") {
                    ForEach(incomingRequests) { request in
                        HStack(spacing: AppSpacing.sm) {
                            let profile = ecosystem.profileService.observedProfiles[request.fromUserId]
                            let name = profile?.displayName ?? request.fromUserId
                            SocialAvatarView(url: profile?.avatarURL, initials: name, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name).font(.body.weight(.medium))
                                if let msg = request.message, !msg.isEmpty {
                                    Text(msg).font(.caption).foregroundStyle(AppTheme.subtle)
                                }
                            }
                            Spacer()
                            Button("Accept") {
                                acceptRequest(request.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("Decline") {
                                declineRequest(request.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }

            if !outgoingRequests.isEmpty {
                Section("Sent Requests (\(outgoingRequests.count))") {
                    ForEach(outgoingRequests) { request in
                        HStack {
                            let profile = ecosystem.profileService.observedProfiles[request.toUserId]
                            Text(profile?.displayName ?? request.toUserId)
                            Spacer()
                            Button("Cancel", role: .destructive) {
                                cancelRequest(request.id)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("Friends (\(friendships.count))") {
                if friendships.isEmpty {
                    ContentUnavailableView {
                        Label("No Friends Yet", systemImage: "person.2")
                    } description: {
                        Text("Search by username above to add friends and share music together.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(friendships) { friendship in
                        friendRow(friendship)
                    }
                }
            }
        }
        .navigationTitle("Friends")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchQuery, prompt: "Search by username")
        .onSubmit(of: .search) { performSearch() }
        .onChange(of: searchQuery) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResults = []
            }
        }
        .refreshable {
            await refreshFriends()
        }
    }

    @ViewBuilder
    private var searchResultsSection: some View {
        Section("Search Results") {
            if isSearching {
                ProgressView("Searching users…")
            } else if searchResults.isEmpty {
                Button {
                    performSearch()
                } label: {
                    Label("Search for \"\(searchQuery)\"", systemImage: "magnifyingglass")
                }
            } else {
                ForEach(searchResults) { user in
                    HStack(spacing: AppSpacing.sm) {
                        NavigationLink(value: SocialDestination.profile(userID: user.id)) {
                            HStack(spacing: AppSpacing.sm) {
                                SocialAvatarView(url: user.avatarURL, initials: user.displayName, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(user.displayName).font(.body.weight(.medium))
                                    if !user.username.isEmpty {
                                        Text("@\(user.username)").font(.caption).foregroundStyle(AppTheme.subtle)
                                    }
                                }
                            }
                        }
                        Spacer()
                        if !ecosystem.friendshipService.isFriend(user.id) && user.id != socialCenter.currentUser?.uid {
                            Button("Add") {
                                sendRequest(to: user.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private func friendRow(_ friendship: Friendship) -> some View {
        let profile = ecosystem.profileService.observedProfiles[friendship.friendUserId]
        let presence = ecosystem.presenceService.friendPresences[friendship.friendUserId]
        let status = socialCenter.friendListeningStatuses[friendship.friendUserId] ?? presence?.listeningStatus
        let name = friendship.nickname ?? profile?.displayName ?? friendship.friendUserId

        return HStack(spacing: AppSpacing.sm) {
            NavigationLink(value: SocialDestination.profile(userID: friendship.friendUserId)) {
                HStack(spacing: AppSpacing.sm) {
                    ZStack(alignment: .bottomTrailing) {
                        SocialAvatarView(url: profile?.avatarURL, initials: name, size: 44)
                        Circle()
                            .fill(presenceColor(presence?.state))
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(AppTheme.background, lineWidth: 2))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppTheme.primaryText)
                        if let track = status?.track {
                            Label("\(track.title) · \(track.artist)", systemImage: status?.isPlaying == true ? "waveform" : "pause.fill")
                                .font(.caption)
                                .foregroundStyle(status?.isPlaying == true ? AppTheme.textAccent : AppTheme.subtle)
                                .lineLimit(1)
                        } else {
                            Text(presenceLabel(presence?.state))
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }
            }

            if let status, status.track != nil {
                Button {
                    listenAlong(hostUserId: friendship.friendUserId, status: status)
                } label: {
                    Image(systemName: "headphones")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Listen along with \(name)")
            }
        }
        .contextMenu {
            Button {
                Task {
                    do {
                        let convo = try await ecosystem.messagingService.createOrGetDirectConversation(with: friendship.friendUserId)
                        openSocial?(.conversation(id: convo.id))
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            } label: {
                Label("Message", systemImage: "bubble.left")
            }

            Button(role: .destructive) {
                Task {
                    do {
                        try await ecosystem.friendshipService.removeFriendship(with: friendship.friendUserId)
                    } catch {
                        errorMessage = SocialErrorMessage.localized(error)
                    }
                }
            } label: {
                Label("Remove Friend", systemImage: "person.badge.minus")
            }
        }
    }

    private func presenceColor(_ state: UserPresence.OnlineState?) -> Color {
        switch state {
        case .online: return .green
        case .away: return .yellow
        default: return .gray.opacity(0.5)
        }
    }

    private func presenceLabel(_ state: UserPresence.OnlineState?) -> String {
        switch state {
        case .online: return "Online"
        case .away: return "Away"
        default: return "Offline"
        }
    }

    private func performSearch() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        Task {
            defer { isSearching = false }
            do {
                searchResults = try await ecosystem.userDiscoveryService.searchUsers(query: q)
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func sendRequest(to userId: String) {
        Task {
            do {
                _ = try await ecosystem.friendshipService.sendFriendRequest(to: userId)
                statusMessage = "Friend request sent."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func acceptRequest(_ id: String) {
        Task {
            do {
                try await ecosystem.friendshipService.acceptFriendRequest(requestId: id)
                statusMessage = "Friend request accepted."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func declineRequest(_ id: String) {
        Task {
            do {
                try await ecosystem.friendshipService.declineFriendRequest(requestId: id)
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func cancelRequest(_ id: String) {
        Task {
            do {
                try await ecosystem.friendshipService.cancelFriendRequest(requestId: id)
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func listenAlong(hostUserId: String, status: ListeningStatusSnapshot) {
        Task {
            do {
                _ = try await ecosystem.listenAlongService.requestListenAlong(
                    hostUserId: hostUserId,
                    statusSnapshot: status
                )
                if let sessionId = status.activeSessionId {
                    openSocial?(.sharedPlaylistSession(id: sessionId))
                } else {
                    statusMessage = "Listen Along request sent."
                }
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func refreshFriends() async {
        do {
            try await ecosystem.friendshipService.startObserving()
            let ids = Array(ecosystem.friendshipService.friendIds)
            if !ids.isEmpty {
                _ = try? await ecosystem.profileService.fetchProfiles(userIds: ids, friendIds: Set(ids))
                try? await ecosystem.presenceService.observeFriends(ids)
                await ecosystem.listeningStatusService.observeFriendsListeningStatus(friendUserIds: ids)
            }
        } catch {
            errorMessage = SocialErrorMessage.localized(error)
        }
    }
}
